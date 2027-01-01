defmodule Spacestead.RuntimeTest do
  use Spacestead.DataCase, async: false
  alias Spacestead.{Fixtures, Registry, Runtime}
  alias Spacestead.Runtime.{Paths, Worker}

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
end
