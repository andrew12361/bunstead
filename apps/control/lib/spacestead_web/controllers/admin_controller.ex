defmodule SpacesteadWeb.AdminController do
  use SpacesteadWeb, :controller
  alias Spacestead.{Accounts, Settings}

  def index(conn, _params) do
    render(conn, :index,
      users: Accounts.list_users(),
      invites: Accounts.list_invites(),
      settings: Settings.get(),
      invite_link: nil,
      changeset: nil
    )
  end

  def create_invite(conn, %{"invite" => params}) do
    case Accounts.create_invite(conn.assigns.current_user, params) do
      {:ok, _invite, token} ->
        link = url(conn, ~p"/register/#{token}")

        render(conn, :index,
          users: Accounts.list_users(),
          invites: Accounts.list_invites(),
          settings: Settings.get(),
          invite_link: link,
          changeset: nil
        )

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:index,
          users: Accounts.list_users(),
          invites: Accounts.list_invites(),
          settings: Settings.get(),
          invite_link: nil,
          changeset: changeset
        )
    end
  end

  def revoke_invite(conn, %{"id" => id}) do
    case Accounts.revoke_invite(conn.assigns.current_user, id) do
      {:ok, _} ->
        conn |> put_flash(:info, "Invite revoked.") |> redirect(to: "/admin")

      {:error, _} ->
        conn |> put_flash(:error, "Invite could not be revoked.") |> redirect(to: "/admin")
    end
  end
end
