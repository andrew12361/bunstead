defmodule SpacesteadWeb.Plugs.UserAuth do
  import Plug.Conn
  import Phoenix.Controller
  alias Spacestead.Accounts

  def init(action), do: action
  def call(conn, action), do: apply(__MODULE__, action, [conn, []])

  def fetch_current_user(conn, _opts) do
    user = conn |> get_session(:session_token) |> Accounts.get_user_by_session_token()
    assign(conn, :current_user, user)
  end

  def require_setup_or_auth(conn, _opts) do
    cond do
      Accounts.setup_required?() and conn.request_path != "/setup" ->
        conn |> redirect(to: "/setup") |> halt()

      true ->
        conn
    end
  end

  def require_authenticated_user(conn, _opts) do
    if conn.assigns[:current_user] do
      conn
    else
      conn
      |> put_flash(:error, "Please log in to continue.")
      |> redirect(to: "/login")
      |> halt()
    end
  end

  def require_admin(conn, _opts) do
    case conn.assigns[:current_user] do
      %{role: :admin} -> conn
      _ -> conn |> put_flash(:error, "Admin access required.") |> redirect(to: "/") |> halt()
    end
  end

  def log_in_user(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)

    conn
    |> configure_session(renew: true)
    |> put_session(:session_token, token)
    |> assign(:current_user, user)
  end

  def log_out_user(conn) do
    Accounts.delete_session(get_session(conn, :session_token))

    conn
    |> configure_session(drop: true)
    |> assign(:current_user, nil)
  end
end
