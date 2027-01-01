defmodule SpacesteadWeb.AuthControllerTest do
  use SpacesteadWeb.ConnCase

  alias Spacestead.{Accounts, Fixtures}

  test "root redirects to setup before first admin, setup logs in and closes", %{conn: conn} do
    conn = get(conn, "/")
    assert redirected_to(conn) == "/setup"

    conn = get(conn, "/setup")
    assert html_response(conn, 200) =~ "Create your Spacestead home"

    conn = post(conn, "/setup", %{"user" => Fixtures.admin_attrs()})
    assert redirected_to(conn) == "/"

    conn = get(recycle(conn), "/")
    assert html_response(conn, 200) =~ "Home"
    assert html_response(conn, 200) =~ "Home"

    conn = get(build_conn(), "/setup")
    assert redirected_to(conn) == "/login"
  end

  test "login/logout and protected routes", %{conn: conn} do
    Fixtures.setup_admin!()

    conn = get(conn, "/")
    assert redirected_to(conn) == "/login"

    conn =
      post(conn, "/login", %{
        "user" => %{"email" => "admin@example.com", "password" => "wrong password here"}
      })

    assert html_response(conn, 422) =~ "Invalid email or password"

    conn =
      post(build_conn(), "/login", %{
        "user" => %{"email" => "admin@example.com", "password" => "correct horse battery staple"}
      })

    assert redirected_to(conn) == "/"
    conn = get(recycle(conn), "/spaces")
    assert html_response(conn, 200) =~ "My space"

    conn = post(recycle(conn), "/logout")
    assert redirected_to(conn) == "/login"
    conn = get(recycle(conn), "/")
    assert redirected_to(conn) == "/login"
  end

  test "admin invite link registers member; member cannot access admin or other space", %{
    conn: conn
  } do
    %{user: admin, space: admin_space} = Fixtures.setup_admin!()
    {:ok, _invite, token} = Accounts.create_invite(admin, %{"email" => "member@example.com"})

    conn = get(conn, "/register/#{token}")
    assert html_response(conn, 200) =~ "Join Spacestead"

    conn =
      post(conn, "/register/#{token}", %{
        "user" => %{
          "display_name" => "Member",
          "email" => "member@example.com",
          "password" => "another correct password",
          "space_name" => "Member space"
        }
      })

    assert redirected_to(conn) == "/"
    conn = get(recycle(conn), "/admin")
    assert redirected_to(conn) == "/"
    conn = get(recycle(conn), "/spaces/#{admin_space.id}")
    assert response(conn, 404)
  end

  test "no open registration route" do
    conn = get(build_conn(), "/register")
    assert response(conn, 404)
  end
end
