defmodule SpacesteadWeb.AdminSpaceAppControllerTest do
  use SpacesteadWeb.ConnCase

  alias Spacestead.{Accounts, Fixtures}

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  test "admin page creates invite link shown once and revokes invites", %{conn: conn} do
    %{user: admin} = Fixtures.setup_admin!()
    conn = conn |> log_in(admin) |> get("/admin")
    assert html_response(conn, 200) =~ "People"

    conn =
      conn
      |> recycle()
      |> log_in(admin)
      |> post("/admin/invites", %{
        "invite" => %{"email" => "new@example.com", "role" => "member", "expires_in_days" => "7"}
      })

    body = html_response(conn, 200)
    assert body =~ "shown only once"
    assert body =~ "/register/"

    [invite] = Accounts.list_invites()
    conn = build_conn() |> log_in(admin) |> post("/admin/invites/#{invite.id}/revoke")
    assert redirected_to(conn) == "/admin"
    assert Spacestead.Accounts.Invite.status(hd(Accounts.list_invites())) == :revoked
  end

  test "space and app CRUD through UI", %{conn: conn} do
    %{user: admin, space: space} = Fixtures.setup_admin!()

    conn =
      conn
      |> log_in(admin)
      |> post("/spaces/#{space.id}/apps", %{
        "app" => %{"name" => "Weather", "description" => "Forecast"}
      })

    assert redirected_to(conn) =~ "/spaces/#{space.id}/apps/"

    conn = build_conn() |> log_in(admin) |> get("/spaces/#{space.id}")
    body = html_response(conn, 200)
    assert body =~ "Weather"
    assert body =~ "New app"
    assert body =~ "Open"
    assert body =~ "Edit"
  end
end
