defmodule Spacestead.RuntimeTest do
  use Spacestead.DataCase, async: false
  alias Spacestead.{Fixtures, Registry, Runtime}
  alias Spacestead.Runtime.{Env, Paths, Worker}

  setup do
    tmp = Path.join(System.tmp_dir!(), "spacestead-test-#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp)
    prev = Application.get_env(:spacestead, :runtime, [])

    Application.put_env(:spacestead, :runtime,
      data_dir: tmp,
      health_check: false,
      worker_command: {"/bin/sh", ["-c", "echo stub-runner-ready; sleep 30"]},
      idle_timeout_ms: 60_000,
      build_fun: fn _source, dist ->
        File.mkdir_p!(Path.join(dist, "client"))
        File.mkdir_p!(Path.join(dist, "server"))
        File.write!(Path.join(dist, "client/index.html"), "<h1>stub app</h1>")
        File.write!(Path.join(dist, "server/actions.js"), "// stub")
        {:ok, "stub build ok"}
      end
    )

    on_exit(fn ->
      Application.put_env(:spacestead, :runtime, prev)
      File.rm_rf!(tmp)
    end)

    %{user: user, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(user, space.id, %{"name" => "Counter"})
    %{user: user, space: space, app: app, tmp: tmp}
  end

  test "deploy template creates immutable version, app.db outside versions", %{app: app} do
    assert {:ok, app, version} = Runtime.deploy_template(app)
    assert version.version == 1
    assert version.status == :deployed
    assert version.checksum
    assert app.current_version == "v1"
    assert File.exists?(Paths.client_dir(app.id, 1) <> "/index.html")
    assert Paths.db_path(app.id) == Path.join(Paths.app_dir(app.id), "app.db")
    assert Runtime.worker_status(app) == :running
    assert Enum.any?(Runtime.worker_logs(app), &String.contains?(&1, "stub-runner-ready"))
    Worker.stop(app.id)
  end

  test "rollback flips pointer to previous version", %{app: app} do
    {:ok, app, _v1} = Runtime.deploy_template(app)
    {:ok, app, v2} = Runtime.deploy_template(app)
    assert app.current_version == "v2"
    [_, v1] = Runtime.list_versions(app)
    assert {:ok, app, rolled} = Runtime.deploy_version(app, v1)
    assert rolled.version == 1
    assert app.current_version == "v1"
    assert Runtime.current_version(app).id == v1.id
    assert Enum.find(Runtime.list_versions(app), &(&1.id == v2.id)).status == :ready
    Worker.stop(app.id)
  end

  test "build failure marks version failed and keeps current", %{app: app} do
    {:ok, app, _} = Runtime.deploy_template(app)
    cfg = Application.get_env(:spacestead, :runtime)

    Application.put_env(
      :spacestead,
      :runtime,
      Keyword.put(cfg, :build_fun, fn _, _ -> {:error, "boom", "log"} end)
    )

    assert {:error, version} = Runtime.deploy_template(app)
    assert version.status == :failed
    assert version.error == "boom"
    assert Runtime.current_version(app).version == 1
    Worker.stop(app.id)
  end

  test "worker start/stop with stub command", %{app: app} do
    {:ok, app, version} = Runtime.deploy_template(app)
    assert {:ok, port} = Worker.ensure_started(app, version)
    assert is_integer(port)
    assert Worker.status(app.id) == :running
    Worker.stop(app.id)
    assert Worker.status(app.id) == :stopped
  end

  test "safe_join rejects traversal" do
    assert Paths.safe_join("/data/apps/x", "../secret") == nil
    assert Paths.safe_join("/data/apps/x", "a/../../secret") == nil
    assert Paths.safe_join("/data/apps/x", "index.html") == "/data/apps/x/index.html"
  end

  test "worker env builder unsets control-plane secrets, keeps PATH/HOME and app secrets" do
    parent = %{
      "SECRET_KEY_BASE" => "control-secret",
      "SPACESTEAD_AI_API_KEY" => "ai-key",
      "BUNSTEAD_AI_API_KEY" => "ai-key",
      "RELEASE_COOKIE" => "cookie",
      "DATABASE_PATH" => "/data/control.db",
      "PHX_HOST" => "example.test",
      "PATH" => "/usr/bin",
      "HOME" => "/home/test",
      "SOMETHING_ELSE" => "y"
    }

    env =
      Env.build(
        [
          {"PORT", "1234"},
          {"SPACESTEAD_SECRET_API_KEY", "app-secret"},
          # Even a caller entry naming a sensitive var is dropped.
          {"SECRET_KEY_BASE", "evil"}
        ],
        parent
      )
      |> Map.new()

    assert env["SECRET_KEY_BASE"] == false
    assert env["SPACESTEAD_AI_API_KEY"] == false
    assert env["BUNSTEAD_AI_API_KEY"] == false
    assert env["RELEASE_COOKIE"] == false
    assert env["DATABASE_PATH"] == false
    assert env["PHX_HOST"] == false
    assert env["SOMETHING_ELSE"] == false
    assert env["PATH"] == "/usr/bin"
    assert env["HOME"] == "/home/test"
    assert env["PORT"] == "1234"
    assert env["SPACESTEAD_SECRET_API_KEY"] == "app-secret"
    assert {~c"SECRET_KEY_BASE", false} in Env.port_env([], parent)
  end

  test "spawned worker cannot see control-plane env, gets limits and its own secret", %{
    user: user,
    space: space,
    app: app
  } do
    prev_skb = System.get_env("SECRET_KEY_BASE")
    prev_ai = System.get_env("SPACESTEAD_AI_API_KEY")
    System.put_env("SECRET_KEY_BASE", "control-secret-for-test")
    System.put_env("SPACESTEAD_AI_API_KEY", "ai-key-for-test")

    on_exit(fn ->
      restore_env("SECRET_KEY_BASE", prev_skb)
      restore_env("SPACESTEAD_AI_API_KEY", prev_ai)
    end)

    assert {:ok, _} =
             Spacestead.Secrets.put_secret(user, space.id, app.id, %{
               "name" => "API_KEY",
               "value" => "app-secret-value"
             })

    cfg = Application.get_env(:spacestead, :runtime)

    Application.put_env(
      :spacestead,
      :runtime,
      Keyword.merge(cfg,
        action_timeout_ms: 1234,
        max_body_bytes: 5678,
        worker_command:
          {"/bin/sh",
           [
             "-c",
             ~s(echo "SKB=${SECRET_KEY_BASE:-unset} AI=${SPACESTEAD_AI_API_KEY:-unset} ) <>
               ~s(TO=$ACTION_TIMEOUT_MS MB=$MAX_BODY_BYTES PATH=${PATH:+set} ) <>
               ~s(HOME=${HOME:+set} APPSECRET=${SPACESTEAD_SECRET_API_KEY:-unset}"; sleep 30)
           ]}
      )
    )

    {:ok, app, _version} = Runtime.deploy_template(app)
    logs = wait_for_logs(app.id, "SKB=")
    assert logs =~ "SKB=unset"
    assert logs =~ "AI=unset"
    assert logs =~ "TO=1234"
    assert logs =~ "MB=5678"
    assert logs =~ "PATH=set"
    assert logs =~ "HOME=set"
    assert logs =~ "APPSECRET=app-secret-value"
    refute logs =~ "control-secret-for-test"
    Worker.stop(app.id)
  end

  test "build exception marks version failed instead of stuck building", %{app: app} do
    cfg = Application.get_env(:spacestead, :runtime)

    Application.put_env(
      :spacestead,
      :runtime,
      Keyword.put(cfg, :build_fun, fn _, _ -> raise "smoke cleanup kaboom" end)
    )

    assert {:error, version} = Runtime.deploy_template(app)
    assert version.status == :failed
    assert version.error =~ "smoke cleanup kaboom"
    assert version.build_log =~ "exception"
  end

  test "worker stop survives a missing kill binary", %{app: app} do
    {:ok, app, _version} = Runtime.deploy_template(app)
    assert Runtime.worker_status(app) == :running
    prev_path = System.get_env("PATH")
    System.put_env("PATH", "/nonexistent-spacestead-bin")

    try do
      assert :ok = Worker.stop(app.id)
    after
      restore_env("PATH", prev_path)
    end

    assert Runtime.worker_status(app) == :stopped
  end

  test "real server bundle bundles zod and imports cold with --no-install", %{
    app: app,
    tmp: tmp
  } do
    bun = System.find_executable("bun")
    template_modules = Path.join(Paths.template_dir(), "node_modules")

    if bun == nil or not File.dir?(template_modules) do
      # CI's Elixir job has no Bun / installed template deps.
      assert true
    else
      cfg = Application.get_env(:spacestead, :runtime)
      Application.put_env(:spacestead, :runtime, Keyword.delete(cfg, :build_fun))

      assert {:ok, app, version} = Runtime.deploy_template(app)
      bundle = Paths.server_module(app.id, version.version)
      content = File.read!(bundle)
      refute Regex.match?(~r/(?:from\s*|require\(\s*)["']zod["']/, content)

      # Cold cache + a /data-shaped tree with no node_modules ancestor:
      # importing must not need the network or an install step.
      cold = Path.join(tmp, "cold-home")
      File.mkdir_p!(cold)

      {out, 0} =
        System.cmd(
          bun,
          [
            "--no-install",
            "-e",
            "const m = await import(process.env.MODULE_PATH); " <>
              "console.log(Object.keys(m.actions).sort().join(\",\"));"
          ],
          env: [
            {"HOME", cold},
            {"BUN_INSTALL_CACHE_DIR", Path.join(cold, "cache")},
            {"MODULE_PATH", bundle}
          ],
          stderr_to_stdout: true
        )

      assert out =~ "getDashboard,increment"
      Worker.stop(app.id)
    end
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)

  defp wait_for_logs(app_id, marker, attempts \\ 40)
  defp wait_for_logs(app_id, _marker, 0), do: Enum.join(Worker.logs(app_id), "\n")

  defp wait_for_logs(app_id, marker, attempts) do
    logs = Enum.join(Worker.logs(app_id), "\n")

    if String.contains?(logs, marker) do
      logs
    else
      Process.sleep(50)
      wait_for_logs(app_id, marker, attempts - 1)
    end
  end
end
