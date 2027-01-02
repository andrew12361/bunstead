defmodule SpacesteadWeb.WorkspaceControllerTest do
  use SpacesteadWeb.ConnCase, async: false

  alias Spacestead.{Accounts, Fixtures, Registry, Repo, Runtime}
  alias Spacestead.Runtime.{Paths, Worker}

  setup do
    tmp = Path.join(System.tmp_dir!(), "spacestead-ws-web-#{System.unique_integer([:positive])}")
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
    {:ok, app, _version} = Runtime.deploy_template(app)
    %{user: user, space: space, app: app, tmp: tmp}
  end

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  test "code tab is editable and saving deploys a new version", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn =
      conn
      |> log_in(user)
      |> get("/spaces/#{space.id}/apps/#{app.id}?tab=code&file=client/src/main.tsx")

    body = html_response(conn, 200)
    assert body =~ "code-edit-form"
    assert body =~ "Save, build"

    conn =
      build_conn()
      |> log_in(user)
      |> post("/spaces/#{space.id}/apps/#{app.id}/code", %{
        "file" => %{
          "path" => "client/src/main.tsx",
          "content" => "// edited via UI\nexport const x = 2;",
          "summary" => "UI edit"
        }
      })

    assert redirected_to(conn) =~ "tab=code"
    assert Runtime.current_version(Repo.get!(Registry.App, app.id)).version == 2
    Worker.stop(app.id)
  end

  test "code save validation error re-renders editor with submitted content", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn =
      conn
      |> log_in(user)
      |> post("/spaces/#{space.id}/apps/#{app.id}/code", %{
        "file" => %{"path" => "../evil.ts", "content" => "export const keep = true;"}
      })

    body = html_response(conn, 422)
    assert body =~ "Path not allowed"
    assert body =~ "export const keep = true;"
    assert length(Runtime.list_versions(app)) == 1
    Worker.stop(app.id)
  end

  test "other users cannot edit code, browse data, or import into the space", %{
    conn: conn,
    user: admin,
    space: space,
    app: app
  } do
    %{user: member} = Fixtures.invite_member!(admin)

    conn =
      conn
      |> log_in(member)
      |> post("/spaces/#{space.id}/apps/#{app.id}/code", %{
        "file" => %{"path" => "client/src/main.tsx", "content" => "export {}"}
      })

    assert response(conn, 404)

    conn =
      build_conn()
      |> log_in(member)
      |> get("/spaces/#{space.id}/apps/#{app.id}?tab=data")

    assert response(conn, 404)

    conn = build_conn() |> log_in(member) |> get("/spaces/#{space.id}/apps/import")
    assert response(conn, 404)
    Worker.stop(app.id)
  end

  test "data tab lists tables and paginates rows", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    Worker.stop(app.id)
    db_path = Paths.db_path(app.id)
    File.mkdir_p!(Path.dirname(db_path))
    {:ok, db} = Exqlite.Sqlite3.open(db_path)
    :ok = Exqlite.Sqlite3.execute(db, "CREATE TABLE notes (id INTEGER, body TEXT)")

    for i <- 1..30 do
      :ok = Exqlite.Sqlite3.execute(db, "INSERT INTO notes VALUES (#{i}, 'note #{i}')")
    end

    Exqlite.Sqlite3.close(db)

    conn =
      conn
      |> log_in(user)
      |> get("/spaces/#{space.id}/apps/#{app.id}?tab=data&table=notes&limit=10&offset=10")

    body = html_response(conn, 200)
    assert body =~ "Browse rows"
    assert body =~ "note 11"
    assert body =~ "note 20"
    refute body =~ ">note 21<"
    assert body =~ "Next"
    assert body =~ "Previous"
  end

  test "security tab shows scan checks, egress, and resource limits", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn =
      conn
      |> log_in(user)
      |> get("/spaces/#{space.id}/apps/#{app.id}?tab=security")

    body = html_response(conn, 200)
    assert body =~ "Security scan"
    assert body =~ "Forbidden APIs"
    assert body =~ "Dependencies"
    assert body =~ "Network egress"
    assert body =~ "Resource limits"
    assert body =~ "SPACESTEAD_MAX_WORKERS"
    assert body =~ "SPACESTEAD_ACTION_TIMEOUT_MS"
    Worker.stop(app.id)
  end

  test "logs tab shows worker status and restart budget", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn = conn |> log_in(user) |> get("/spaces/#{space.id}/apps/#{app.id}?tab=logs")
    body = html_response(conn, 200)
    assert body =~ "Worker &amp; resource limits"
    assert body =~ "consecutive restarts"
    Worker.stop(app.id)
  end

  test "zip import through the UI creates and deploys an app", %{
    conn: conn,
    user: user,
    space: space,
    tmp: tmp,
    app: app
  } do
    zip_path = Path.join(tmp, "ui-import.zip")

    {:ok, _} =
      :zip.create(String.to_charlist(zip_path), [
        {~c"client/index.html", "<html>hi</html>"},
        {~c"client/src/main.tsx", "// ui imported\nexport const x = 1;"},
        {~c"server/actions.ts", "export const actions = {};"},
        {~c"package.json", Jason.encode!(%{"dependencies" => %{"zod" => "^4"}})}
      ])

    upload = %Plug.Upload{
      path: zip_path,
      filename: "ui-import.zip",
      content_type: "application/zip"
    }

    conn =
      conn
      |> log_in(user)
      |> post("/spaces/#{space.id}/apps/import", %{
        "import" => %{"name" => "UI Imported", "zip" => upload}
      })

    assert redirected_to(conn) =~ "tab=preview"
    imported = Enum.find(Registry.list_apps(space), &(&1.name == "UI Imported"))
    assert imported
    assert Runtime.current_version(imported).status == :deployed
    Worker.stop(imported.id)
    Worker.stop(app.id)
  end

  test "zip import rejection re-renders the form with the reason", %{
    conn: conn,
    user: user,
    space: space,
    tmp: tmp,
    app: app
  } do
    zip_path = Path.join(tmp, "bad.zip")

    {:ok, _} =
      :zip.create(String.to_charlist(zip_path), [
        {~c"client/index.html", "hi"},
        {~c"server/actions.ts", "import fs from \"node:fs\";"}
      ])

    upload = %Plug.Upload{path: zip_path, filename: "bad.zip", content_type: "application/zip"}

    conn =
      conn
      |> log_in(user)
      |> post("/spaces/#{space.id}/apps/import", %{
        "import" => %{"name" => "Bad", "zip" => upload}
      })

    body = html_response(conn, 422)
    assert body =~ "forbidden"
    refute Enum.any?(Registry.list_apps(space), &(&1.name == "Bad"))
    Worker.stop(app.id)
  end

  test "template gallery lists templates and deploys one", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn = conn |> log_in(user) |> get("/templates")
    body = html_response(conn, 200)
    assert body =~ "Template gallery"
    assert body =~ "Hello Dashboard"
    assert body =~ "server/actions.ts"

    conn =
      build_conn()
      |> log_in(user)
      |> post("/templates/hello-dashboard/deploy", %{
        "template" => %{"name" => "Gallery App", "space_id" => space.id}
      })

    assert redirected_to(conn) =~ "tab=preview"
    created = Enum.find(Registry.list_apps(space), &(&1.name == "Gallery App"))
    assert Runtime.current_version(created).status == :deployed
    Worker.stop(created.id)
    Worker.stop(app.id)
  end
end
