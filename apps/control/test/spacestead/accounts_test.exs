defmodule Spacestead.AccountsTest do
  use Spacestead.DataCase

  alias Spacestead.{Accounts, Fixtures, Repo}
  alias Spacestead.Accounts.Invite

  test "first-run setup creates admin and first space, then closes" do
    assert Accounts.setup_required?()
    %{user: admin, space: space} = Fixtures.setup_admin!()
    assert admin.role == :admin
    assert space.owner_id == admin.id
    assert space.slug == "home"
    refute Accounts.setup_required?()

    assert {:error, :setup_closed} =
             Accounts.setup_admin(Fixtures.admin_attrs(%{"email" => "second@example.com"}))
  end

  test "invite is hashed, single-use, and creates member with space" do
    %{user: admin} = Fixtures.setup_admin!()
    {:ok, invite, token} = Accounts.create_invite(admin, %{"email" => "member@example.com"})
    assert invite.token_hash != token
    assert String.length(invite.token_hash) == 64

    attrs = %{
      "display_name" => "Member",
      "email" => "member@example.com",
      "password" => "another correct password",
      "space_name" => "Member space"
    }

    assert {:ok, %{user: member, space: space}} = Accounts.register_with_invite(token, attrs)
    assert member.role == :member
    assert space.owner_id == member.id
    assert {:error, :invalid_invite} = Accounts.register_with_invite(token, attrs)
  end

  test "expired and revoked invites cannot register" do
    %{user: admin} = Fixtures.setup_admin!()
    {:ok, expired, expired_token} = Accounts.create_invite(admin, %{})

    expired
    |> Ecto.Changeset.change(
      expires_at: DateTime.add(DateTime.utc_now() |> DateTime.truncate(:second), -60, :second)
    )
    |> Repo.update!()

    attrs = %{
      "display_name" => "X",
      "email" => "x@example.com",
      "password" => "another correct password",
      "space_name" => "X"
    }

    assert {:error, :invalid_invite} = Accounts.register_with_invite(expired_token, attrs)

    {:ok, invite, token} = Accounts.create_invite(admin, %{})
    assert {:ok, _} = Accounts.revoke_invite(admin, invite.id)
    assert Invite.status(Repo.get!(Invite, invite.id)) == :revoked
    assert {:error, :invalid_invite} = Accounts.register_with_invite(token, attrs)
  end

  test "authenticate verifies argon2 password and session token is hashed/revocable" do
    %{user: admin} = Fixtures.setup_admin!()

    assert {:error, :invalid_credentials} =
             Accounts.authenticate(admin.email, "wrong password here", "127.0.0.1")

    assert {:ok, %{id: admin_id}} =
             Accounts.authenticate(admin.email, "correct horse battery staple", "127.0.0.1")

    assert admin_id == admin.id

    {:ok, session, token} = Accounts.create_session(admin)
    assert session.token_hash != token
    assert Accounts.get_user_by_session_token(token).id == admin.id
    assert :ok = Accounts.delete_session(token)
    assert Accounts.get_user_by_session_token(token) == nil
  end

  test "repeated failures lock the account" do
    %{user: admin} = Fixtures.setup_admin!()

    for i <- 1..10 do
      assert {:error, :invalid_credentials} =
               Accounts.authenticate(admin.email, "wrong password here", "10.0.0.#{i}")
    end

    assert {:error, :locked} =
             Accounts.authenticate(admin.email, "correct horse battery staple", "10.0.0.99")
  end
end
