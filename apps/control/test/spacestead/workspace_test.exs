defmodule Spacestead.WorkspaceTest do
  use Spacestead.DataCase, async: false
  alias Spacestead.{AppExport, Builder, Fixtures, Registry, Runtime, Settings, Workspace}
  alias Spacestead.Runtime.{Limits, Paths, Worker}
  alias Spacestead.Workspace.{DataBrowser, Import, SecurityScan}

  setup do
    tmp =
      Path.join(System.tmp_dir!(), "spacestead-workspace-#{System.unique_integer([:positive])}")

    File.mkdir_p!(tmp)
    prev = Application.get_env(:spacestead, :runtime, [])

    Application.put_env(:spacestead, :runtime,
      data_dir: tmp,
      health_check: false,
      worker_command: {"/bin/sh", ["-c", "echo stub-runner-ready; sleep 30"]},
      idle_timeout_ms: 60_000,
      build_fun: fn source, dist ->
        main = Path.join(source, "client/src/main.tsx")

        if File.exists?(main) and File.read!(main) =~ "BROKEN" do
          {:error, "Build failed (exit 1)", "error: BROKEN marker"}
        else
          File.mkdir_p!(Path.join(dist, "client"))
          File.mkdir_p!(Path.join(dist, "server"))
          File.write!(Path.join(dist, "client/index.html"), "<h1>stub app</h1>")
          File.write!(Path.join(dist, "server/actions.js"), "// stub")
          {:ok, "stub build ok"}
        end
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

  defp put_runtime(key, value) do
    cfg = Application.get_env(:spacestead, :runtime)
    Application.put_env(:spacestead, :runtime, Keyword.put(cfg, key, value))
  end

  test "hand edit creates and deploys a new version with diff + scan in manifest", %{app: app} do
    {:ok, app, _v1} = Runtime.deploy_template(app)

    assert {:ok, app, version, diff, scan} =
             Workspace.save_code_file(
               app,
               "client/src/main.tsx",
               "// hand edited\nexport const title = \"Hi\";\n",
               "Rename title"
             )

    assert version.version == 2
    assert version.status == :deployed
    assert app.current_version == "v2"
    assert diff.summary =~ "main.tsx"
    assert scan.status in [:pass, :warn]
    assert version.manifest["origin"] == "manual_edit"
    assert version.manifest["summary"] == "Rename title"
    assert version.manifest["diff"] =~ "hand edited"
    assert version.manifest["security_scan"]["status"]

    source = File.read!(Path.join(Paths.source_dir(app.id, 2), "client/src/main.tsx"))
    assert source =~ "hand edited"
    Worker.stop(app.id)
  end

  test "hand edit validation rejects traversal, forbidden APIs, oversize; nothing staged", %{
    app: app
  } do
    {:ok, app, _} = Runtime.deploy_template(app)

    assert {:error, :validation, msg} =
             Workspace.save_code_file(app, "../evil.ts", "export {}")

    assert msg =~ "Path not allowed"

    assert {:error, :validation, msg} =
             Workspace.save_code_file(app, "server/actions.ts", "import fs from \"node:fs\";")

    assert msg =~ "forbidden"

    assert {:error, :validation, _} =
             Workspace.save_code_file(
               app,
               "package.json",
               Jason.encode!(%{"dependencies" => %{"left-pad" => "^1"}})
             )

    assert {:error, :validation, msg} =
             Workspace.save_code_file(app, "client/src/big.tsx", String.duplicate("x", 100_001))

    assert msg =~ "exceeds"
    assert length(Runtime.list_versions(app)) == 1
    Worker.stop(app.id)
  end

  test "hand edit build failure keeps previous version serving", %{app: app} do
    {:ok, app, _} = Runtime.deploy_template(app)

    assert {:error, :build, version} =
             Workspace.save_code_file(app, "client/src/main.tsx", "// BROKEN\nexport {}")

    assert version.status == :failed
    assert Runtime.current_version(Repo.get!(Registry.App, app.id)).version == 1
    # Code tab keeps showing the serving version as its base.
    assert Runtime.base_version(app).version == 1
    Worker.stop(app.id)
  end

  test "smoke gate failure fails the version and keeps previous serving", %{app: app} do
    {:ok, app, _} = Runtime.deploy_template(app)

    put_runtime(:smoke_fun, fn _source, _dist ->
      {:error, "Smoke check failed: no actions", "[smoke] boom"}
    end)

    assert {:error, :build, version} =
             Workspace.save_code_file(app, "client/src/main.tsx", "export const x = 1;")

    assert version.error =~ "Smoke check failed"
    assert version.build_log =~ "[smoke] boom"
    assert Runtime.current_version(Repo.get!(Registry.App, app.id)).version == 1
    Worker.stop(app.id)
  end

  test "typecheck gate failure is reported with its log", %{app: app} do
    put_runtime(:typecheck_fun, fn _s, _d ->
      {:error, "Typecheck failed: exit 2", "[typecheck]\nmain.tsx(1,1): error TS2304"}
    end)

    assert {:error, version} = Runtime.deploy_template(app)
    assert version.status == :failed
    assert version.error =~ "Typecheck failed"
    # First TS diagnostic is in the error string, not only the log.
    assert version.error =~ "error TS2304"
    assert version.build_log =~ "TS2304"
  end

  test "builder repair loop receives smoke-gate failures and retries", %{user: user, app: app} do
    {:ok, agent} = Agent.start_link(fn -> 0 end)

    put_runtime(:smoke_fun, fn _source, _dist ->
      attempt = Agent.get_and_update(agent, fn n -> {n, n + 1} end)

      if attempt == 0 do
        {:error, "Smoke check failed: manifest lists no actions", "[smoke] no actions"}
      else
        {:ok, "[smoke] ok\n"}
      end
    end)

    prev_provider = Application.get_env(:spacestead, :ai_provider_module)
    Application.put_env(:spacestead, :ai_provider_module, Spacestead.FakeAIProvider)
    on_exit(fn -> Application.put_env(:spacestead, :ai_provider_module, prev_provider) end)

    {:ok, _} =
      Settings.update_ai_settings(%{
        "ai_provider" => "anthropic",
        "ai_model" => "claude-sonnet-4-5",
        "api_key" => "sk-test-1234",
        "ai_monthly_budget_cents" => 2500
      })

    assert {:ok, run} = Builder.start_run(user, app, :build, "a board", sync: true)
    assert run.status == :succeeded
    assert run.attempts == 2
    versions = Runtime.list_versions(app)
    assert Enum.any?(versions, &(&1.status == :failed and &1.error =~ "Smoke check failed"))
    assert Enum.any?(versions, &(&1.status == :deployed))
    Worker.stop(app.id)
  end

  test "real smoke gate spawns the runner, checks manifest, kills it", %{tmp: tmp} do
    if System.find_executable("bun") == nil do
      # CI's Elixir job has no Bun; the Docker image (with Bun) is
      # where this gate runs for real.
      assert true
    else
      runner = Path.join(tmp, "stub-runner.ts")

      File.write!(runner, """
      const port = Number(process.env.PORT);
      Bun.serve({
        hostname: "127.0.0.1",
        port,
        fetch(req) {
          const url = new URL(req.url);
          if (url.pathname === "/health") return Response.json({ ok: true });
          if (url.pathname === "/manifest")
            return Response.json({ actions: [{ name: "getDashboard" }] });
          return new Response("nope", { status: 404 });
        },
      });
      """)

      dist = Path.join(tmp, "dist")
      File.mkdir_p!(Path.join(dist, "server"))
      File.write!(Path.join(dist, "server/actions.js"), "// bundle")
      put_runtime(:runner_path, runner)
      put_runtime(:typecheck, false)

      assert {:ok, log} = Spacestead.Runtime.Validation.validate(tmp, dist, :real)
      assert log =~ "[smoke] runner healthy"
      assert log =~ "getDashboard"
    end
  end

  test "real smoke gate fails when manifest lists no actions", %{tmp: tmp} do
    if System.find_executable("bun") == nil do
      assert true
    else
      runner = Path.join(tmp, "empty-runner.ts")

      File.write!(runner, """
      Bun.serve({
        hostname: "127.0.0.1",
        port: Number(process.env.PORT),
        fetch() {
          return Response.json({ actions: [] });
        },
      });
      """)

      dist = Path.join(tmp, "dist2")
      File.mkdir_p!(Path.join(dist, "server"))
      File.write!(Path.join(dist, "server/actions.js"), "// bundle")
      put_runtime(:runner_path, runner)
      put_runtime(:typecheck, false)

      assert {:error, message, _log} =
               Spacestead.Runtime.Validation.validate(tmp, dist, :real)

      assert message =~ "no actions"
    end
  end

  test "typecheck gate logs an honest skip when typescript/tsconfig absent", %{tmp: tmp} do
    put_runtime(:smoke, false)
    source = Path.join(tmp, "bare-source")
    File.mkdir_p!(source)

    assert {:ok, log} = Spacestead.Runtime.Validation.validate(source, tmp, :real)
    assert log =~ "[typecheck] skipped"
  end

  test "security scan flags forbidden APIs, secrets, deps; lists egress", %{app: _app} do
    scan =
      SecurityScan.scan_files(%{
        "server/actions.ts" =>
          "import fs from \"node:fs\"; const k = \"sk-ant-1234567890abcdefghij\"; fetch(\"https://api.example.com/v1\");",
        "package.json" =>
          Jason.encode!(%{"dependencies" => %{"left-pad" => "^1", "zod" => "^4"}}),
        "client/src/main.tsx" => "export const x = 1;"
      })

    assert scan.status == :fail
    assert scan.egress_hosts == ["api.example.com"]
    by_name = Map.new(scan.checks, &{&1.name, &1})
    assert by_name["Forbidden APIs"].status == :fail
    assert by_name["Dependencies"].status == :fail
    assert by_name["Dependencies"].detail =~ "left-pad"
    assert by_name["Secrets in source"].status == :fail
    # Secret value itself is never echoed.
    refute by_name["Secrets in source"].detail =~ "sk-ant-1234"
    assert by_name["Network egress"].status == :warn
  end

  test "security scan passes clean source", %{} do
    scan =
      SecurityScan.scan_files(%{
        "server/actions.ts" => "export const actions = {};",
        "package.json" => Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})
      })

    assert scan.status == :pass
    assert SecurityScan.summary(scan) == "security scan passed"
  end

  test "data browser paginates, caps cells, rejects unknown tables", %{app: app} do
    {:ok, app, _} = Runtime.deploy_template(app)
    Worker.stop(app.id)

    db_path = Paths.db_path(app.id)
    File.mkdir_p!(Path.dirname(db_path))
    {:ok, db} = Exqlite.Sqlite3.open(db_path)
    :ok = Exqlite.Sqlite3.execute(db, "CREATE TABLE notes (id INTEGER, body TEXT)")

    for i <- 1..30 do
      body = if i == 1, do: String.duplicate("long", 200), else: "note #{i}"
      :ok = Exqlite.Sqlite3.execute(db, "INSERT INTO notes VALUES (#{i}, '#{body}')")
    end

    Exqlite.Sqlite3.close(db)

    assert [%{name: "notes", rows: 30}] = DataBrowser.tables(app)
    assert {:ok, page} = DataBrowser.rows(app, "notes", 10, 0)
    assert page.columns == ["id", "body"]
    assert page.total == 30
    assert length(page.rows) == 10
    assert hd(page.rows) |> Enum.at(1) =~ "truncated"

    assert {:ok, page3} = DataBrowser.rows(app, "notes", 10, 20)
    assert length(page3.rows) == 10
    assert hd(page3.rows) == ["21", "note 21"]

    # Limit is clamped, unknown/injected table names rejected.
    assert {:ok, clamped} = DataBrowser.rows(app, "notes", 10_000, -5)
    assert clamped.limit == 100
    assert clamped.offset == 0
    assert {:error, :unknown_table} = DataBrowser.rows(app, "notes; DROP TABLE notes", 10, 0)
    assert {:error, :unknown_table} = DataBrowser.rows(app, "nope", 10, 0)
  end

  defp make_zip!(tmp, entries) do
    zip_path = Path.join(tmp, "import-#{System.unique_integer([:positive])}.zip")
    files = Enum.map(entries, fn {name, content} -> {String.to_charlist(name), content} end)
    {:ok, _} = :zip.create(String.to_charlist(zip_path), files)
    zip_path
  end

  test "zip import creates and deploys an app, stripping wrapper dir", %{
    user: user,
    space: space,
    tmp: tmp
  } do
    zip =
      make_zip!(tmp, [
        {"my-app/client/index.html", "<html><body>hi</body></html>"},
        {"my-app/client/src/main.tsx", "// imported\nexport const x = 1;"},
        {"my-app/server/actions.ts", "export const actions = {};"},
        {"my-app/package.json", Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})},
        {"__MACOSX/._junk", "junk"}
      ])

    assert {:ok, app, version} = Import.import_zip(user, space.id, "Imported App", zip)
    assert version.status == :deployed
    assert version.manifest["origin"] == "zip_import"
    source = File.read!(Path.join(Paths.source_dir(app.id, 1), "client/src/main.tsx"))
    assert source =~ "imported"
    Worker.stop(app.id)
  end

  test "zip import rejects traversal, disallowed files, bad deps, missing required", %{
    user: user,
    space: space,
    tmp: tmp
  } do
    traversal =
      make_zip!(tmp, [
        {"../evil.ts", "export {}"},
        {"client/index.html", "hi"},
        {"server/actions.ts", "export {}"}
      ])

    assert {:error, msg} = Import.import_zip(user, space.id, "Evil", traversal)
    assert msg =~ "Unsafe path"

    disallowed =
      make_zip!(tmp, [
        {"client/index.html", "hi"},
        {"server/actions.ts", "export {}"},
        {"scripts/run.sh", "rm -rf /"}
      ])

    assert {:error, msg} = Import.import_zip(user, space.id, "Evil2", disallowed)
    assert msg =~ "allowlist"
    assert msg =~ "scripts/run.sh"

    bad_dep =
      make_zip!(tmp, [
        {"client/index.html", "hi"},
        {"server/actions.ts", "export {}"},
        {"package.json", Jason.encode!(%{"dependencies" => %{"left-pad" => "^1"}})}
      ])

    assert {:error, msg} = Import.import_zip(user, space.id, "Evil3", bad_dep)
    assert msg =~ "not allowlisted"

    missing = make_zip!(tmp, [{"client/index.html", "hi"}])
    assert {:error, msg} = Import.import_zip(user, space.id, "Evil4", missing)
    assert msg =~ "missing required"

    assert {:error, _} = Import.import_zip(user, space.id, "Evil5", Path.join(tmp, "nope.zip"))
    # No apps were created by rejected imports.
    assert Registry.list_apps(space) |> Enum.map(& &1.name) == ["Counter"]
  end

  test "security scan allows SPACESTEAD_SECRET reads in server code only" do
    clean =
      SecurityScan.scan_files(%{
        "server/actions.ts" => "const k = process.env.SPACESTEAD_SECRET_API_KEY;",
        "package.json" => Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})
      })

    assert clean.status == :pass

    dirty =
      SecurityScan.scan_files(%{
        "server/actions.ts" => "const k = process.env.SECRET_KEY_BASE;",
        "client/src/main.tsx" => "const k = Bun.env.SPACESTEAD_SECRET_API_KEY;",
        "package.json" => Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})
      })

    assert dirty.status == :fail
    by_name = Map.new(dirty.checks, &{&1.name, &1})
    assert by_name["Forbidden APIs"].detail =~ "process.env"
    assert by_name["Forbidden APIs"].detail =~ "Bun.env"
  end

  test "smoke runner env is whitelisted and carries MAX_BODY_BYTES", %{tmp: tmp} do
    if System.find_executable("bun") == nil do
      assert true
    else
      prev = System.get_env("SECRET_KEY_BASE")
      System.put_env("SECRET_KEY_BASE", "control-secret-for-test")

      on_exit(fn ->
        if prev,
          do: System.put_env("SECRET_KEY_BASE", prev),
          else: System.delete_env("SECRET_KEY_BASE")
      end)

      runner = Path.join(tmp, "env-runner.ts")

      File.write!(runner, """
      const ok =
        process.env.MAX_BODY_BYTES === "4242" &&
        process.env.ACTION_TIMEOUT_MS !== undefined &&
        process.env.SECRET_KEY_BASE === undefined;
      Bun.serve({
        hostname: "127.0.0.1",
        port: Number(process.env.PORT),
        fetch() {
          return Response.json({ actions: ok ? [{ name: "getDashboard" }] : [] });
        },
      });
      """)

      dist = Path.join(tmp, "dist-env")
      File.mkdir_p!(Path.join(dist, "server"))
      File.write!(Path.join(dist, "server/actions.js"), "// bundle")
      put_runtime(:runner_path, runner)
      put_runtime(:typecheck, false)
      put_runtime(:max_body_bytes, 4242)

      assert {:ok, log} = Spacestead.Runtime.Validation.validate(tmp, dist, :real)
      assert log =~ "getDashboard"
    end
  end

  test "zip import accepts spacestead export format, skipping non-source entries", %{tmp: tmp} do
    zip =
      make_zip!(tmp, [
        {"spacestead-export.json", ~s({"format":"spacestead-app-export-v1"})},
        # Larger than the per-file source cap: skipped, never extracted.
        {"app.db", String.duplicate("x", 200_000)},
        {"source/.gitignore", "node_modules\n"},
        {"source/bun.lock", "lock"},
        {"source/node_modules/zod/index.js", "export {}"},
        {"source/dist/server/actions.js", "// built"},
        {"source/client/index.html", "<html><body>hi</body></html>"},
        {"source/server/actions.ts", "export const actions = {};"},
        {"source/package.json", Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})}
      ])

    assert {:ok, files} = Import.read_zip(zip)
    paths = files |> Enum.map(& &1.path) |> Enum.sort()
    assert paths == ["client/index.html", "package.json", "server/actions.ts"]
  end

  test "export -> import roundtrip recreates a deployed app", %{
    user: user,
    space: space,
    app: app,
    tmp: tmp
  } do
    {:ok, app, _v1} = Runtime.deploy_template(app)
    Worker.stop(app.id)

    # A realistically sized app.db (> per-file source cap) rides along.
    db_path = Paths.db_path(app.id)
    File.mkdir_p!(Path.dirname(db_path))
    File.write!(db_path, String.duplicate("d", 200_000))

    assert {:ok, %{binary: binary, filename: filename}} =
             AppExport.export_zip(user, space.id, app.id)

    assert filename =~ "export.zip"
    zip_path = Path.join(tmp, "roundtrip.zip")
    File.write!(zip_path, binary)

    assert {:ok, files} = Import.read_zip(zip_path)
    paths = Enum.map(files, & &1.path)
    assert "client/index.html" in paths
    assert "server/actions.ts" in paths
    refute Enum.any?(paths, &String.starts_with?(&1, "source/"))

    assert {:ok, imported, version} =
             Import.import_zip(user, space.id, "Counter Imported", zip_path)

    assert version.status == :deployed
    assert imported.id != app.id
    source = File.read!(Path.join(Paths.source_dir(imported.id, 1), "server/actions.ts"))
    assert source =~ "getDashboard"
    Worker.stop(imported.id)
  end

  test "template gallery lists bundled template and deploys it", %{user: user, space: space} do
    templates = Import.templates()
    ids = Enum.map(templates, & &1.id)

    assert ids == [
             "household-dashboard",
             "kanban-board",
             "habit-tracker",
             "expense-tracker",
             "homelab-monitor",
             "hello-dashboard"
           ]

    assert Enum.all?(templates, & &1.available)
    assert Enum.all?(templates, & &1.preview?)
    hello = Enum.find(templates, &(&1.id == "hello-dashboard"))
    assert "server/actions.ts" in hello.files

    # Every tile picture is a real JPEG screenshot of the app.
    for template <- templates do
      assert <<0xFF, 0xD8, _::binary>> =
               Spacestead.Workspace.Templates.preview_bytes(template.id)
    end

    assert {:ok, app, version} =
             Import.deploy_template(user, space.id, "hello-dashboard", "From Template")

    assert version.status == :deployed
    assert app.name == "From Template"
    Worker.stop(app.id)

    assert {:error, _} = Import.deploy_template(user, space.id, "nope", "X")
  end

  test "default apps deploy with thumbnail; habit tracker seeds its schedule", %{
    user: user,
    space: space
  } do
    for template <- Spacestead.Workspace.Templates.defaults() do
      assert {:ok, app, version} =
               Import.deploy_template(user, space.id, template.id, template.name)

      assert version.status == :deployed
      assert version.manifest["template"] == template.id
      assert app.description == template.description

      assert {<<0xFF, 0xD8, _::binary>>, "image/jpeg"} = Spacestead.Thumbnails.for_app(app)
      Worker.stop(app.id)
    end

    schedules = Spacestead.Scheduling.list_schedules(user)
    assert [%{name: "Daily habit rollover", action_name: "rollDay", kind: :daily}] = schedules
  end

  test "limits resolve from config, env, defaults; memory wrap only when set" do
    assert Limits.get(:action_timeout_ms) == 30_000
    assert Limits.get(:max_workers) == 20

    put_runtime(:max_workers, 3)
    assert Limits.get(:max_workers) == 3
    assert Enum.find(Limits.describe(), &(&1.key == :max_workers)).source == :config

    System.put_env("SPACESTEAD_ACTION_TIMEOUT_MS", "1234")
    on_exit(fn -> System.delete_env("SPACESTEAD_ACTION_TIMEOUT_MS") end)
    assert Limits.get(:action_timeout_ms) == 1234

    assert Limits.wrap_memory("bun", ["runner.js"]) == {"bun", ["runner.js"]}
    put_runtime(:memory_mb, 2048)
    assert {"/bin/sh", args} = Limits.wrap_memory("bun", ["runner.js"])
    assert "2097152" in args
    assert "bun" in args
  end

  test "worker limit refuses new workers beyond the cap", %{app: app, space: space, user: user} do
    {:ok, app, _} = Runtime.deploy_template(app)
    assert Runtime.worker_info(app).status == :running
    assert Runtime.worker_info(app).max_restarts == Limits.get(:max_restarts)

    put_runtime(:max_workers, 1)
    {:ok, other} = Registry.create_app(user, space.id, %{"name" => "Other"})
    # deploy_template restarts its worker: refused at the cap, version
    # still records the build; ensure_worker surfaces the limit.
    assert {:error, :worker_limit} =
             Worker.ensure_started(other, %Spacestead.Registry.AppVersion{version: 1})

    Worker.stop(app.id)
  end
end
