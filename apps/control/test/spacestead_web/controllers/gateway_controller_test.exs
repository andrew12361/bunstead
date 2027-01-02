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

  # Stub worker: a process registered where the real Bun worker would
  # be, answering ensure_version with the port of a tiny TCP echo
  # server, so the test can assert exactly what body was proxied.
  defp stub_worker!(app) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, packet: :raw, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)
    test_pid = self()
    server = spawn(fn -> echo_loop(listen, test_pid) end)

    # deploy_template leaves a real (sleeping) worker registered;
    # stop it so the stub can take its registry slot.
    Worker.stop(app.id)

    worker =
      spawn(fn ->
        register_stub!(app.id, 100)
        send(test_pid, {:stub_worker_ready, self()})
        stub_worker_loop(port)
      end)

    assert_receive {:stub_worker_ready, ^worker}

    on_exit(fn ->
      Process.exit(worker, :kill)
      Process.exit(server, :kill)
      :gen_tcp.close(listen)
    end)

    port
  end

  defp register_stub!(_app_id, 0), do: raise("stub worker could not register")

  defp register_stub!(app_id, attempts) do
    case Elixir.Registry.register(Spacestead.Runtime.Registry, app_id, nil) do
      {:ok, _} ->
        :ok

      {:error, {:already_registered, _pid}} ->
        receive do
        after
          10 -> register_stub!(app_id, attempts - 1)
        end
    end
  end

  defp stub_worker_loop(port) do
    receive do
      {:"$gen_call", from, {:ensure_version, _version}} ->
        GenServer.reply(from, {:ok, port})

      {:"$gen_call", from, :await_ready} ->
        GenServer.reply(from, {:ok, port})

      _other ->
        :ok
    end

    stub_worker_loop(port)
  end

  defp echo_loop(listen, test_pid) do
    case :gen_tcp.accept(listen) do
      {:ok, socket} ->
        body = read_http_body(socket, "")
        send(test_pid, {:worker_received, body})
        resp = Jason.encode!(%{"ok" => true, "echo" => Jason.decode!(body)})

        :gen_tcp.send(
          socket,
          "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n" <>
            "content-length: #{byte_size(resp)}\r\nconnection: close\r\n\r\n" <> resp
        )

        :gen_tcp.close(socket)
        echo_loop(listen, test_pid)

      {:error, _} ->
        :ok
    end
  end

  defp read_http_body(socket, acc) do
    case String.split(acc, "\r\n\r\n", parts: 2) do
      [head, body] ->
        length =
          case Regex.run(~r/content-length: (\d+)/i, head) do
            [_, n] -> String.to_integer(n)
            _ -> 0
          end

        if byte_size(body) >= length do
          binary_part(body, 0, length)
        else
          recv_more(socket, acc)
        end

      _ ->
        recv_more(socket, acc)
    end
  end

  defp recv_more(socket, acc) do
    case :gen_tcp.recv(socket, 0, 5_000) do
      {:ok, data} -> read_http_body(socket, acc <> data)
      {:error, _} -> ""
    end
  end

  test "POST actions forwards the raw JSON body through Plug.Parsers to the worker", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    stub_worker!(app)
    raw = ~s({"action":"increment","input":{"by":2}})

    conn =
      conn
      |> log_in(user)
      |> put_req_header("content-type", "application/json")
      |> post("/apps/#{space.id}/#{app.id}/actions", raw)

    assert json_response(conn, 200) == %{
             "ok" => true,
             "echo" => %{"action" => "increment", "input" => %{"by" => 2}}
           }

    assert_received {:worker_received, ^raw}
  end

  test "POST actions over 1 MiB is rejected with the gateway 413 shape", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    stub_worker!(app)

    raw =
      Jason.encode!(%{"action" => "pad", "input" => %{"pad" => String.duplicate("a", 1_100_000)}})

    conn =
      conn
      |> log_in(user)
      |> put_req_header("content-type", "application/json")
      |> post("/apps/#{space.id}/#{app.id}/actions", raw)

    assert json_response(conn, 413) == %{
             "error" => %{"code" => "too_large", "message" => "Request body too large"}
           }

    refute_received {:worker_received, _}
  end

  test "POST actions from a cross-origin request is rejected", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    stub_worker!(app)

    conn =
      conn
      |> log_in(user)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("origin", "https://evil.example")
      |> post("/apps/#{space.id}/#{app.id}/actions", ~s({"action":"increment"}))

    assert json_response(conn, 403)["error"]["code"] == "bad_origin"
    refute_received {:worker_received, _}
  end

  test "logged-out gateway requests redirect to login instead of 500ing on flash", %{
    conn: conn,
    space: space,
    app: app
  } do
    assert redirected_to(get(conn, "/apps/#{space.id}/#{app.id}/")) == "/login"

    conn =
      build_conn()
      |> put_req_header("content-type", "application/json")
      |> post("/apps/#{space.id}/#{app.id}/actions", ~s({"action":"increment"}))

    assert redirected_to(conn) == "/login"
  end
end
