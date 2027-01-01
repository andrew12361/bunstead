defmodule SpacesteadWeb.GatewayControllerTest do
  use SpacesteadWeb.ConnCase, async: false
  alias Spacestead.{Accounts, Fixtures, Registry, Runtime}
  alias Spacestead.Runtime.Worker

  defp log_in(conn, user) do
    {:ok, _s, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  setup do
    tmp = Path.join(System.tmp_dir!(), "spacestead-gw-#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp)
    prev = Application.get_env(:spacestead, :runtime, [])

    Application.put_env(:spacestead, :runtime,
      data_dir: tmp,
      health_check: false,
      worker_command: {"/bin/sh", ["-c", "sleep 30"]},
      build_fun: fn _source, dist ->
        File.mkdir_p!(Path.join(dist, "client"))
        File.mkdir_p!(Path.join(dist, "server"))
        File.write!(Path.join(dist, "client/index.html"), "<h1>gateway app</h1>")
        File.write!(Path.join(dist, "server/actions.js"), "// stub")
        {:ok, "ok"}
      end
    )

    on_exit(fn ->
      Application.put_env(:spacestead, :runtime, prev)
      File.rm_rf!(tmp)
    end)

    %{user: user, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(user, space.id, %{"name" => "Counter"})
    {:ok, app, _v} = Runtime.deploy_template(app)
    on_exit(fn -> Worker.stop(app.id) end)
    %{user: user, space: space, app: app}
  end

  test "owner can load app client with CSP", %{conn: conn, user: user, space: space, app: app} do
    conn = conn |> log_in(user) |> get("/apps/#{space.id}/#{app.id}/")
    assert html_response(conn, 200) =~ "gateway app"
    assert get_resp_header(conn, "content-security-policy") |> hd() =~ "default-src 'self'"
  end

  test "other user gets 404", %{conn: conn, user: user, space: space, app: app} do
    %{user: member} = Fixtures.invite_member!(user)
    conn = conn |> log_in(member) |> get("/apps/#{space.id}/#{app.id}/")
    assert conn.status == 404
  end

  test "traversal is rejected", %{conn: conn, user: user, space: space, app: app} do
    conn = conn |> log_in(user) |> get("/apps/#{space.id}/#{app.id}/..%2f..%2fsecret.txt")
    assert conn.status in [404, 400]
    refute conn.resp_body =~ "gateway app"
  end

  test "workspace shows real tabs and deploy controls", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    body =
      conn
      |> log_in(user)
      |> get("/spaces/#{space.id}/apps/#{app.id}?tab=versions")
      |> html_response(200)

    assert body =~ "Versions"
    assert body =~ "v1"
    assert body =~ "Publish new version"

    body =
      build_conn()
      |> log_in(user)
      |> get("/spaces/#{space.id}/apps/#{app.id}?tab=logs")
      |> html_response(200)

    assert body =~ "Worker logs"
  end
end
