defmodule Spacestead.Secrets do
  @moduledoc """
  Per-app secrets: owner-scoped CRUD, AES-256-GCM encrypted at rest
  (same derivation pattern as the AI provider key in
  `Spacestead.AI.Config`, with a distinct domain-separation prefix),
  masked in the UI, never rendered back, never included in exports.

  Values are injected into the app's Bun worker environment at spawn
  time as `SPACESTEAD_SECRET_<NAME>` (see
  `Spacestead.Runtime.Worker`). Changing a secret stops the running
  worker so the next request respawns it with the new environment;
  the provider key / SECRET_KEY_BASE are never in a worker's env.

  Honest limitation (docs/security.md): a worker process can read its
  own environment, and process isolation is not a sandbox — secrets
  granted to an app are available to that app's generated code by
  design, and a hostile app could exfiltrate its own secrets.
  """

  import Ecto.Query
  alias Spacestead.Accounts.User
  alias Spacestead.Builder.AuditEntry
  alias Spacestead.Registry
  alias Spacestead.Registry.App
  alias Spacestead.Repo
  alias Spacestead.Secrets.AppSecret

  @max_secrets_per_app 50
  @max_value_bytes 8_192

  def max_secrets_per_app, do: @max_secrets_per_app

  @doc "Secrets for an owned app (metadata only is safe to render; values stay encrypted)."
  def list_secrets(%User{} = user, space_id, app_id) do
    case Registry.get_owned_app(user, space_id, app_id) do
      nil -> {:error, :not_found}
      {space, app} -> {:ok, space, app, list_for_app(app)}
    end
  end

  def list_for_app(%App{} = app) do
    Repo.all(from s in AppSecret, where: s.app_id == ^app.id, order_by: [asc: s.name])
  end

  @doc "All of the user's apps with their secret names, for the settings hub."
  def list_user_apps_with_secrets(%User{} = user) do
    apps =
      Repo.all(
        from a in App,
          join: sp in Spacestead.Spaces.Space,
          on: sp.id == a.space_id,
          where: sp.owner_id == ^user.id,
          order_by: [asc: sp.name, asc: a.name],
          preload: [:space]
      )

    counts =
      Repo.all(
        from s in AppSecret,
          where: s.app_id in ^Enum.map(apps, & &1.id),
          group_by: s.app_id,
          select: {s.app_id, count(s.id)}
      )
      |> Map.new()

    Enum.map(apps, &%{app: &1, secret_count: Map.get(counts, &1.id, 0)})
  end

  @doc """
  Create or replace (upsert by name) a secret. The value is
  write-only: it is encrypted immediately and never returned.
  """
  def put_secret(%User{} = user, space_id, app_id, %{"name" => name, "value" => value}) do
    case Registry.get_owned_app(user, space_id, app_id) do
      nil ->
        {:error, :not_found}

      {_space, app} ->
        cond do
          not is_binary(value) or String.trim(value) == "" ->
            {:error, :blank_value}

          byte_size(value) > @max_value_bytes ->
            {:error, :value_too_large}

          true ->
            upsert(user, app, name, value)
        end
    end
  end

  def put_secret(_user, _space_id, _app_id, _attrs), do: {:error, :invalid}

  defp upsert(user, app, name, value) do
    normalized = name |> to_string() |> String.trim() |> String.upcase()
    existing = Repo.one(from s in AppSecret, where: s.app_id == ^app.id and s.name == ^normalized)

    cond do
      is_nil(existing) and count_for_app(app) >= @max_secrets_per_app ->
        {:error, :secret_limit_reached}

      true ->
        attrs = %{name: normalized, value_ciphertext: encrypt(value)}

        result =
          case existing do
            nil -> %AppSecret{app_id: app.id} |> AppSecret.changeset(attrs) |> Repo.insert()
            secret -> secret |> AppSecret.changeset(attrs) |> Repo.update()
          end

        case result do
          {:ok, secret} ->
            audit(user, app, if(existing, do: "secret.updated", else: "secret.created"), %{
              name: secret.name
            })

            stop_worker(app)
            {:ok, secret}

          error ->
            error
        end
    end
  end

  def delete_secret(%User{} = user, space_id, app_id, secret_id) do
    with {_space, app} <- Registry.get_owned_app(user, space_id, app_id),
         %AppSecret{} = secret <-
           Repo.one(from s in AppSecret, where: s.id == ^secret_id and s.app_id == ^app.id),
         {:ok, secret} <- Repo.delete(secret) do
      audit(user, app, "secret.deleted", %{name: secret.name})
      stop_worker(app)
      {:ok, secret}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Worker environment entries for an app: `SPACESTEAD_SECRET_<NAME>`
  for each decryptable secret. Undecryptable entries (e.g. after a
  SECRET_KEY_BASE change) are skipped, never passed through as
  ciphertext. Called by the worker at spawn time only.
  """
  def worker_env(app_id) when is_binary(app_id) do
    from(s in AppSecret, where: s.app_id == ^app_id, order_by: [asc: s.name])
    |> Repo.all()
    |> Enum.flat_map(fn secret ->
      case decrypt(secret.value_ciphertext) do
        value when is_binary(value) -> [{"SPACESTEAD_SECRET_" <> secret.name, value}]
        _ -> []
      end
    end)
  rescue
    _ -> []
  end

  def masked(%AppSecret{}), do: "••••••••"

  defp count_for_app(app),
    do: Repo.one(from s in AppSecret, where: s.app_id == ^app.id, select: count(s.id))

  # Next request respawns the worker with the fresh environment.
  defp stop_worker(app) do
    Spacestead.Runtime.Worker.stop(app.id)
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  defp audit(user, app, action, details) do
    %AuditEntry{}
    |> AuditEntry.changeset(%{user_id: user.id, app_id: app.id, action: action, details: details})
    |> Repo.insert()
  end

  # --- AES-256-GCM at rest (mirrors Spacestead.AI.Config) -------------------

  defp encryption_key do
    secret =
      System.get_env("SECRET_KEY_BASE") ||
        Application.get_env(:spacestead, SpacesteadWeb.Endpoint)[:secret_key_base] ||
        raise "SECRET_KEY_BASE is required to encrypt app secrets"

    :crypto.hash(:sha256, "spacestead-app-secret-v1:" <> secret)
  end

  def encrypt(plaintext) do
    nonce = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, encryption_key(), nonce, plaintext, "", true)

    Base.encode64(nonce <> tag <> ciphertext)
  end

  def decrypt(encoded) do
    with {:ok, <<nonce::binary-12, tag::binary-16, ciphertext::binary>>} <-
           Base.decode64(encoded),
         plaintext when is_binary(plaintext) <-
           :crypto.crypto_one_time_aead(
             :aes_256_gcm,
             encryption_key(),
             nonce,
             ciphertext,
             "",
             tag,
             false
           ) do
      plaintext
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end
end
