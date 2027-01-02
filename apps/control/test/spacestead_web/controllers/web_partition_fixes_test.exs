defmodule SpacesteadWeb.WebPartitionFixesTest do
  @moduledoc """
  Regression tests for the web-layer E2E audit fixes: new/edit form
  500s, digested static files, WAL-aware DB sizes, password_hash
  redaction, and audit entries for settings/template/ZIP actions.
  (Gateway JSON/flash regressions live in GatewayControllerTest.)
  """
  use SpacesteadWeb.ConnCase, async: false

  alias Spacestead.{Accounts, Fixtures, Platform, Registry, Runtime}
  alias Spacestead.Runtime.{Paths, Worker}

  setup do
    tmp = Path.join(System.tmp_dir!(), "spacestead-webfix-#{System.unique_integer([:positive])}")
    File.mkdir_p!(tmp)
    prev = Application.get_env(:spacestead, :runtime, [])

    Application.put_env(:spacestead, :runtime,
      data_dir: tmp,
      health_check: false,
      worker_command: {"/bin/sh", ["-c", "sleep 30"]},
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
    {:ok, app, _version} = Runtime.deploy_template(app)
    on_exit(fn -> Worker.stop(app.id) end)
    %{user: user, space: space, app: app, tmp: tmp}
  end

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  defp audit_entries(user), do: Platform.audit_page(user).entries

  test "new/edit space and app forms render 200", %{user: user, space: space, app: app} do
    for {path, marker} <- [
          {"/spaces/new", "New space"},
          {"/spaces/#{space.id}/edit", "Edit space"},
          {"/spaces/#{space.id}/apps/new", "New app"},
          {"/spaces/#{space.id}/apps/#{app.id}/edit", "Edit app"}
        ] do
      body = build_conn() |> log_in(user) |> get(path) |> html_response(200)
      assert body =~ marker, "expected #{path} to render #{inspect(marker)}"
    end
  end

  test "digested favicon and robots files are served", %{conn: conn} do
    static = Application.app_dir(:spacestead, "priv/static")
    favicon = Path.join(static, "favicon-0123456789abcdef0123456789abcdef.svg")
    robots = Path.join(static, "robots-0123456789abcdef0123456789abcdef.txt")
    File.write!(favicon, "<svg>digested</svg>")
    File.write!(robots, "User-agent: *\n")

    on_exit(fn ->
      File.rm(favicon)
      File.rm(robots)
    end)

    conn = get(conn, "/favicon-0123456789abcdef0123456789abcdef.svg")
    assert response(conn, 200) =~ "digested"

    conn = get(build_conn(), "/robots-0123456789abcdef0123456789abcdef.txt")
    assert response(conn, 200) =~ "User-agent"
  end

  test "password_hash is redacted in inspect output" do
    user = %Accounts.User{password_hash: "argon2-secret-hash-value"}
    inspected = inspect(user)
    refute inspected =~ "argon2-secret-hash-value"
    # Ecto omits redacted fields from inspect entirely.
    refute inspected =~ "password_hash"
  end

  test "system DB size includes SQLite -wal and -shm sidecars", %{user: user, app: app} do
    db = Paths.db_path(app.id)
    File.mkdir_p!(Path.dirname(db))
    File.write!(db, String.duplicate("a", 100))
    File.write!(db <> "-wal", String.duplicate("b", 40))
    File.write!(db <> "-shm", String.duplicate("c", 10))

    assert Platform.system_summary(user).app_dbs_bytes == 150
  end

  test "instance-name and AI-settings changes are audited (without the API key)", %{
    conn: conn,
    user: user
  } do
    conn =
      conn
      |> log_in(user)
      |> post("/settings", %{"settings" => %{"instance_name" => "Homestead"}})

    assert redirected_to(conn) == "/settings"

    conn =
      build_conn()
      |> log_in(user)
      |> post("/settings/ai", %{
        "ai" => %{
          "ai_provider" => "openai",
          "ai_model" => "gpt-x",
          "ai_monthly_budget_cents" => "30",
          "api_key" => "sk-secret-9999"
        }
      })

    assert redirected_to(conn) == "/settings#ai"

    entries = audit_entries(user)

    assert Enum.any?(entries, fn e ->
             e.action == "settings.instance_name_updated" and
               e.details["instance_name"] == "Homestead"
           end)

    ai_entry = Enum.find(entries, &(&1.action == "settings.ai_updated"))
    assert ai_entry
    assert ai_entry.details["provider"] == "openai"
    assert ai_entry.details["api_key_changed"] == true
    refute inspect(ai_entry.details) =~ "sk-secret-9999"
  end

  test "template deploy is audited", %{conn: conn, user: user, space: space} do
    conn =
      conn
      |> log_in(user)
      |> post("/templates/hello-dashboard/deploy", %{
        "template" => %{"name" => "Gallery App", "space_id" => space.id}
      })

    assert redirected_to(conn) =~ "tab=preview"
    created = Enum.find(Registry.list_apps(space), &(&1.name == "Gallery App"))
    on_exit(fn -> Worker.stop(created.id) end)

    assert Enum.any?(audit_entries(user), fn e ->
             e.action == "app.template_deployed" and e.app_id == created.id and
               e.details["template_id"] == "hello-dashboard"
           end)
  end

  test "ZIP import is audited", %{conn: conn, user: user, space: space, tmp: tmp} do
    zip_path = Path.join(tmp, "audit-import.zip")

    {:ok, _} =
      :zip.create(String.to_charlist(zip_path), [
        {~c"client/index.html", "<html>hi</html>"},
        {~c"client/src/main.tsx", "export const x = 1;"},
        {~c"server/actions.ts", "export const actions = {};"},
        {~c"package.json", Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})}
      ])

    upload = %Plug.Upload{
      path: zip_path,
      filename: "audit-import.zip",
      content_type: "application/zip"
    }

    conn =
      conn
      |> log_in(user)
      |> post("/spaces/#{space.id}/apps/import", %{
        "import" => %{"name" => "Imported App", "zip" => upload}
      })

    assert redirected_to(conn) =~ "tab=preview"
    imported = Enum.find(Registry.list_apps(space), &(&1.name == "Imported App"))
    on_exit(fn -> Worker.stop(imported.id) end)

    assert Enum.any?(audit_entries(user), fn e ->
             e.action == "app.imported" and e.app_id == imported.id and
               e.details["source"] == "zip"
           end)
  end
end
