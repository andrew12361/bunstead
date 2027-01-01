defmodule Spacestead.Accounts do
  import Ecto.Query
  alias Spacestead.Accounts.{Invite, LoginLimiter, User, UserSession}
  alias Spacestead.{Repo, Settings}
  alias Spacestead.Spaces.Space

  @session_days 30
  @invite_days 7
  @lock_threshold 10
  @lock_minutes 15

  def setup_required?, do: not Repo.exists?(User)

  def setup_admin(attrs) do
    Repo.transaction(fn ->
      settings = Settings.ensure!()

      if settings.setup_completed_at || Repo.exists?(User) do
        Repo.rollback(:setup_closed)
      end

      with {:ok, user} <-
             %User{} |> User.registration_changeset(attrs, :admin) |> Repo.insert(),
           {:ok, space} <- create_first_space(user, attrs),
           {:ok, _settings} <-
             settings
             |> Ecto.Changeset.change(setup_completed_at: now())
             |> Repo.update() do
        %{user: user, space: space}
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
  end

  def create_invite(%User{role: :admin} = admin, attrs \\ %{}) do
    token = random_token()
    days = invite_days(attrs)

    invite_attrs =
      attrs
      |> Map.take(["email", "role", :email, :role])
      |> Map.new(fn {k, v} -> {to_string(k), v} end)

    changeset =
      %Invite{
        token_hash: token_hash(token),
        expires_at: DateTime.add(now(), days * 86_400, :second),
        created_by_id: admin.id
      }
      |> Invite.changeset(invite_attrs)

    case Repo.insert(changeset) do
      {:ok, invite} -> {:ok, invite, token}
      error -> error
    end
  end

  def get_invite_by_token(token) when is_binary(token) do
    Repo.get_by(Invite, token_hash: token_hash(token))
  end

  def register_with_invite(token, attrs) do
    Repo.transaction(fn ->
      invite = get_invite_by_token(token)

      cond do
        is_nil(invite) ->
          Repo.rollback(:invalid_invite)

        Invite.status(invite) != :pending ->
          Repo.rollback(:invalid_invite)

        invite.email && User.normalize_email(attrs["email"] || attrs[:email]) != invite.email ->
          Repo.rollback(:email_mismatch)

        true ->
          # Claim the invite first so concurrent registrations cannot both use it.
          {claimed, _} =
            from(i in Invite,
              where:
                i.id == ^invite.id and is_nil(i.accepted_at) and is_nil(i.revoked_at) and
                  i.expires_at > ^now()
            )
            |> Repo.update_all(set: [accepted_at: now(), updated_at: now()])

          if claimed != 1, do: Repo.rollback(:invalid_invite)

          with {:ok, user} <-
                 %User{} |> User.registration_changeset(attrs, invite.role) |> Repo.insert(),
               {:ok, space} <- create_first_space(user, attrs),
               {:ok, invite} <-
                 invite
                 |> Ecto.Changeset.change(accepted_by_id: user.id)
                 |> Repo.update() do
            %{user: user, space: space, invite: invite}
          else
            {:error, changeset} -> Repo.rollback(changeset)
          end
      end
    end)
  end

  def authenticate(email, password, ip \\ "unknown") do
    email = User.normalize_email(email || "")
    key = {email, to_string(ip)}

    cond do
      not LoginLimiter.allowed?(key) ->
        {:error, :rate_limited}

      true ->
        user = Repo.get_by(User, email: email)

        cond do
          user && locked?(user) ->
            {:error, :locked}

          user && Argon2.verify_pass(password || "", user.password_hash) ->
            LoginLimiter.reset(key)

            {:ok, user} =
              user
              |> Ecto.Changeset.change(
                failed_login_count: 0,
                locked_until: nil,
                last_login_at: now()
              )
              |> Repo.update()

            {:ok, user}

          true ->
            if is_nil(user), do: Argon2.no_user_verify()
            LoginLimiter.record_failure(key)
            if user, do: record_account_failure(user)
            {:error, :invalid_credentials}
        end
    end
  end

  def create_session(%User{} = user) do
    token = random_token()

    attrs = %{
      user_id: user.id,
      token_hash: token_hash(token),
      expires_at: DateTime.add(now(), @session_days * 86_400, :second),
      last_seen_at: now()
    }

    case Repo.insert(struct(UserSession, attrs)) do
      {:ok, session} -> {:ok, session, token}
      error -> error
    end
  end

  def get_user_by_session_token(token) when is_binary(token) and token != "" do
    query =
      from s in UserSession,
        join: u in User,
        on: u.id == s.user_id,
        where: s.token_hash == ^token_hash(token) and s.expires_at > ^now(),
        select: u

    Repo.one(query)
  end

  def get_user_by_session_token(_), do: nil

  def delete_session(token) when is_binary(token) do
    from(s in UserSession, where: s.token_hash == ^token_hash(token)) |> Repo.delete_all()
    :ok
  end

  def delete_session(_), do: :ok

  def list_users, do: Repo.all(from u in User, order_by: [asc: u.inserted_at])

  def list_invites,
    do:
      Repo.all(
        from i in Invite, order_by: [desc: i.inserted_at], preload: [:created_by, :accepted_by]
      )

  def revoke_invite(%User{role: :admin}, id) do
    case Repo.get(Invite, id) do
      nil -> {:error, :not_found}
      %Invite{accepted_at: accepted} when not is_nil(accepted) -> {:error, :already_accepted}
      invite -> invite |> Ecto.Changeset.change(revoked_at: now()) |> Repo.update()
    end
  end

  defp create_first_space(user, attrs) do
    name = attrs["space_name"] || attrs[:space_name] || "#{user.display_name}'s space"
    slug = attrs["space_slug"] || attrs[:space_slug]

    %Space{owner_id: user.id}
    |> Space.changeset(%{"name" => name, "slug" => slug})
    |> Repo.insert()
  end

  defp invite_days(attrs) do
    raw = attrs["expires_in_days"] || attrs[:expires_in_days] || @invite_days

    case Integer.parse(to_string(raw)) do
      {days, _} -> days |> max(1) |> min(30)
      :error -> @invite_days
    end
  end

  defp locked?(%User{locked_until: nil}), do: false
  defp locked?(%User{locked_until: until}), do: DateTime.compare(until, now()) == :gt

  defp record_account_failure(user) do
    count = user.failed_login_count + 1

    locked_until =
      if count >= @lock_threshold, do: DateTime.add(now(), @lock_minutes * 60, :second)

    user
    |> Ecto.Changeset.change(failed_login_count: count, locked_until: locked_until)
    |> Repo.update()
  end

  defp random_token, do: :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)
  defp token_hash(token), do: :crypto.hash(:sha256, token) |> Base.encode16(case: :lower)
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
