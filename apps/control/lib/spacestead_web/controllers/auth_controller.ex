defmodule SpacesteadWeb.AuthController do
  use SpacesteadWeb, :controller
  alias Spacestead.Accounts
  alias SpacesteadWeb.Plugs.UserAuth

  def setup(conn, _params) do
    if Accounts.setup_required?() do
      render(conn, :setup, changeset: nil, params: %{})
    else
      conn
      |> put_flash(:info, "Setup is already complete. Please log in.")
      |> redirect(to: "/login")
    end
  end

  def create_setup(conn, %{"user" => params}) do
    case Accounts.setup_admin(params) do
      {:ok, %{user: user}} ->
        conn
        |> UserAuth.log_in_user(user)
        |> put_flash(:info, "Welcome to Spacestead.")
        |> redirect(to: "/")

      {:error, :setup_closed} ->
        conn |> put_flash(:error, "Setup is already complete.") |> redirect(to: "/login")

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:setup, changeset: changeset, params: params)
    end
  end

  def login(conn, _params) do
    cond do
      Accounts.setup_required?() -> redirect(conn, to: "/setup")
      conn.assigns.current_user -> redirect(conn, to: "/")
      true -> render(conn, :login, error: nil)
    end
  end

  def create_login(conn, %{"user" => %{"email" => email, "password" => password}}) do
    ip = conn.remote_ip |> :inet.ntoa() |> to_string()

    case Accounts.authenticate(email, password, ip) do
      {:ok, user} ->
        conn
        |> UserAuth.log_in_user(user)
        |> put_flash(:info, "Welcome back.")
        |> redirect(to: "/")

      {:error, :rate_limited} ->
        conn
        |> put_status(:too_many_requests)
        |> render(:login, error: "Too many failed attempts. Try again in 15 minutes.")

      {:error, :locked} ->
        conn
        |> put_status(:too_many_requests)
        |> render(:login, error: "This account is temporarily locked. Try again in 15 minutes.")

      {:error, :invalid_credentials} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:login, error: "Invalid email or password.")
    end
  end

  def logout(conn, _params) do
    conn |> UserAuth.log_out_user() |> put_flash(:info, "Logged out.") |> redirect(to: "/login")
  end

  def register(conn, %{"token" => token}) do
    invite = Accounts.get_invite_by_token(token)

    if invite && Spacestead.Accounts.Invite.status(invite) == :pending do
      render(conn, :register,
        token: token,
        invite: invite,
        changeset: nil,
        params: %{"email" => invite.email}
      )
    else
      conn |> put_status(:not_found) |> render(:invalid_invite)
    end
  end

  def create_register(conn, %{"token" => token, "user" => params}) do
    case Accounts.register_with_invite(token, params) do
      {:ok, %{user: user}} ->
        conn
        |> UserAuth.log_in_user(user)
        |> put_flash(:info, "Your account and space are ready.")
        |> redirect(to: "/")

      {:error, :email_mismatch} ->
        invite = Accounts.get_invite_by_token(token)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:register,
          token: token,
          invite: invite,
          changeset: nil,
          params: params,
          error: "This invite is for a different email address."
        )

      {:error, %Ecto.Changeset{} = changeset} ->
        invite = Accounts.get_invite_by_token(token)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:register,
          token: token,
          invite: invite,
          changeset: changeset,
          params: params,
          error: nil
        )

      {:error, _} ->
        conn |> put_status(:not_found) |> render(:invalid_invite)
    end
  end
end
