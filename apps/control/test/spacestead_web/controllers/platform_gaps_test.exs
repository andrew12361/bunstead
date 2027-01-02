defmodule SpacesteadWeb.PlatformGapsTest do
  use SpacesteadWeb.ConnCase

  alias Spacestead.{
    Accounts,
    AppExport,
    Backups,
    Fixtures,
    Platform,
    Registry,
    Scheduling,
    Secrets
  }

  alias Spacestead.Registry.AppVersion
  alias Spacestead.Repo
  alias Spacestead.Runtime.Paths

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  setup do
    %{user: user, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(user, space.id, %{"name" => "Weather Board"})
    %{user: user, space: space, app: app}
  end

  # --- Search ------------------------------------------------------------------

  test "search finds own spaces/apps/schedules and not other users'", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    {:ok, _schedule} =
      Scheduling.create_schedule(user, space.id, app.id, %{
        "name" => "Weather refresh",
        "action_name" => "refreshWeather",
        "kind" => "daily",
        "time_of_day" => "07:30"
      })

    %{user: member} = Fixtures.invite_member!(user)
    {:ok, member_space} = Spacestead.Spaces.create_space(member, %{"name" => "Weather den"})
    {:ok, _} = Registry.create_app(member, member_space.id, %{"name" => "Weather clone"})

    results = Platform.search(user, "weather")
    assert Enum.map(results.apps, & &1.name) == ["Weather Board"]
    assert Enum.map(results.schedules, & &1.name) == ["Weather refresh"]
    refute Enum.any?(results.spaces, &(&1.name == "Weather den"))

    body = conn |> log_in(user) |> get("/search?q=weather") |> html_response(200)
    assert body =~ "Weather Board"
    assert body =~ "Weather refresh"
    refute body =~ "Weather clone"
  end

  test "search requires authentication", %{conn: conn} do
    assert redirected_to(get(conn, "/search")) == "/login"
  end

  # --- Secrets -------------------------------------------------------------------

  test "secret is encrypted at rest, masked, upserted, injected, audited", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn =
      conn
      |> log_in(user)
      |> post("/spaces/#{space.id}/apps/#{app.id}/secrets", %{
        "secret" => %{"name" => "api_key", "value" => "super-secret-value-123"}
      })

    assert redirected_to(conn) == "/spaces/#{space.id}/apps/#{app.id}/secrets"

    {:ok, _space, _app, [secret]} = Secrets.list_secrets(user, space.id, app.id)
    assert secret.name == "API_KEY"
    refute secret.value_ciphertext =~ "super-secret"
    assert Secrets.worker_env(app.id) == [{"SPACESTEAD_SECRET_API_KEY", "super-secret-value-123"}]

    body =
      build_conn()
      |> log_in(user)
      |> get("/spaces/#{space.id}/apps/#{app.id}/secrets")
      |> html_response(200)

    assert body =~ "SPACESTEAD_SECRET_API_KEY"
    refute body =~ "super-secret-value-123"

    # Upsert replaces, audit records both, delete removes + audits.
    assert {:ok, _} =
             Secrets.put_secret(user, space.id, app.id, %{
               "name" => "API_KEY",
               "value" => "rotated-value"
             })

    assert Secrets.worker_env(app.id) == [{"SPACESTEAD_SECRET_API_KEY", "rotated-value"}]

    assert {:ok, _} = Secrets.delete_secret(user, space.id, app.id, secret.id)
    assert Secrets.worker_env(app.id) == []

    actions = Platform.audit_page(user).entries |> Enum.map(& &1.action)
    assert "secret.created" in actions
    assert "secret.updated" in actions
    assert "secret.deleted" in actions
  end

  test "secrets are owner-scoped (other user gets 404)", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    %{user: member} = Fixtures.invite_member!(user)

    assert conn
           |> log_in(member)
           |> get("/spaces/#{space.id}/apps/#{app.id}/secrets")
           |> Map.get(:status) ==
             404

    assert {:error, :not_found} =
             Secrets.put_secret(member, space.id, app.id, %{"name" => "X", "value" => "y"})
  end

  test "invalid secret name is rejected", %{user: user, space: space, app: app} do
    assert {:error, %Ecto.Changeset{}} =
             Secrets.put_secret(user, space.id, app.id, %{"name" => "1bad-name", "value" => "y"})
  end

  # --- Export ----------------------------------------------------------------------

  test "export zip contains source + app.db + manifest, no secrets", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    {:ok, _version} =
      %AppVersion{app_id: app.id}
      |> AppVersion.changeset(%{version: 1, status: :deployed})
      |> Repo.insert()

    version = Repo.one(AppVersion)
    {:ok, app} = app |> Ecto.Changeset.change(current_version_id: version.id) |> Repo.update()

    tmp = Path.join(System.tmp_dir!(), "spacestead-export-#{System.unique_integer([:positive])}")
    previous = Application.get_env(:spacestead, :runtime, [])
    Application.put_env(:spacestead, :runtime, Keyword.put(previous, :data_dir, tmp))

    on_exit(fn ->
      Application.put_env(:spacestead, :runtime, previous)
      File.rm_rf!(tmp)
    end)

    source = Paths.source_dir(app.id, 1)
    File.mkdir_p!(Path.join(source, "server"))
    File.write!(Path.join(source, "server/actions.ts"), "export const actions = {}")
    File.mkdir_p!(Path.dirname(Paths.db_path(app.id)))
    File.write!(Paths.db_path(app.id), "fake-sqlite-bytes")

    {:ok, _} =
      Secrets.put_secret(user, space.id, app.id, %{
        "name" => "API_KEY",
        "value" => "do-not-export"
      })

    assert {:ok, %{filename: filename, binary: binary}} =
             AppExport.export_zip(user, space.id, app.id)

    assert filename =~ "export.zip"
    assert {:ok, entries} = :zip.unzip(binary, [:memory])
    names = Enum.map(entries, fn {name, _} -> to_string(name) end)
    assert "source/server/actions.ts" in names
    assert "app.db" in names
    assert "spacestead-export.json" in names
    refute binary =~ "do-not-export"

    conn = conn |> log_in(user) |> get("/spaces/#{space.id}/apps/#{app.id}/export")
    assert response(conn, 200) =~ "PK"
    assert get_resp_header(conn, "content-type") |> hd() =~ "application/zip"
  end

  test "export without a version redirects with an honest message", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn = conn |> log_in(user) |> get("/spaces/#{space.id}/apps/#{app.id}/export")
    assert redirected_to(conn) == "/spaces/#{space.id}/apps/#{app.id}"
  end

  # --- Backups -----------------------------------------------------------------------

  test "manual snapshot create/list/download; member cannot download", %{
    conn: conn,
    user: user
  } do
    assert {:ok, snapshot} = Backups.create_snapshot(user)
    on_exit(fn -> File.rm(snapshot.path) end)
    assert snapshot.kind == :manual
    assert Enum.any?(Backups.list_snapshots(), &(&1.name == snapshot.name))
    assert {:ok, _path} = Backups.snapshot_path(snapshot.name)
    assert {:error, :not_found} = Backups.snapshot_path("../spacestead_test.db")
    assert {:error, :not_found} = Backups.snapshot_path("evil.db")

    conn = conn |> log_in(user) |> get("/settings/backups/#{snapshot.name}/download")
    assert response(conn, 200) != ""

    %{user: member} = Fixtures.invite_member!(user)

    conn =
      build_conn() |> log_in(member) |> get("/settings/backups/#{snapshot.name}/download")

    assert conn.status == 403

    body = build_conn() |> log_in(user) |> get("/settings/backups") |> html_response(200)
    assert body =~ "Create snapshot now"
    assert body =~ "Restore (manual procedure)"
    assert body =~ snapshot.name
  end

  # --- Audit & system ------------------------------------------------------------------

  test "audit page: admin sees all, member sees only own; pagination works", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    %{user: member, space: member_space} = Fixtures.invite_member!(user)
    {:ok, member_app} = Registry.create_app(member, member_space.id, %{"name" => "Member app"})

    {:ok, _} = Secrets.put_secret(user, space.id, app.id, %{"name" => "A", "value" => "1"})

    {:ok, _} =
      Secrets.put_secret(member, member_space.id, member_app.id, %{"name" => "B", "value" => "2"})

    admin_actions = Platform.audit_page(user).entries
    assert Enum.any?(admin_actions, &(&1.user_id == member.id))

    member_entries = Platform.audit_page(member).entries
    assert member_entries != []
    assert Enum.all?(member_entries, &(&1.user_id == member.id))

    body = conn |> log_in(user) |> get("/settings/audit") |> html_response(200)
    assert body =~ "secret.created"
    assert body =~ "Page 1 of"
  end

  test "system page shows counts and health", %{conn: conn, user: user} do
    summary = Platform.system_summary(user)
    assert summary.counts.users >= 1
    assert summary.counts.apps >= 1
    assert summary.database_ok?

    body = conn |> log_in(user) |> get("/settings/system") |> html_response(200)
    assert body =~ "Workers running"
    assert body =~ "Control database"
  end

  # --- Schedule webhook ------------------------------------------------------------------

  test "webhook delivered on success, recorded separately from execution", %{
    user: user,
    space: space,
    app: app
  } do
    test_pid = self()

    Application.put_env(:spacestead, :schedule_webhook_poster, fn url, payload ->
      send(test_pid, {:webhook, url, payload})
      {:ok, 204}
    end)

    on_exit(fn -> Application.delete_env(:spacestead, :schedule_webhook_poster) end)

    {:ok, schedule} =
      Scheduling.create_schedule(user, space.id, app.id, %{
        "name" => "Hooked",
        "action_name" => "refresh",
        "kind" => "daily",
        "time_of_day" => "07:30",
        "webhook_url" => "http://192.168.1.10:8123/hook"
      })

    assert schedule.webhook_url == "http://192.168.1.10:8123/hook"
    assert {:ok, run} = Scheduling.run_now(user, schedule.id)
    assert run.status == :succeeded
    assert run.webhook_status == :delivered
    assert run.webhook_status_code == 204
    assert run.webhook_delivered_at

    assert_received {:webhook, "http://192.168.1.10:8123/hook", payload}
    assert payload.event == "schedule_run.completed"
    assert payload.run.status == "succeeded"
    assert payload.schedule.name == "Hooked"
  end

  test "webhook failure does not change execution outcome", %{
    user: user,
    space: space,
    app: app
  } do
    Application.put_env(:spacestead, :schedule_webhook_poster, fn _url, _payload ->
      {:error, "connection refused"}
    end)

    on_exit(fn -> Application.delete_env(:spacestead, :schedule_webhook_poster) end)

    {:ok, schedule} =
      Scheduling.create_schedule(user, space.id, app.id, %{
        "name" => "Hook fails",
        "action_name" => "refresh",
        "kind" => "daily",
        "time_of_day" => "07:30",
        "webhook_url" => "https://example.com/hook"
      })

    assert {:ok, run} = Scheduling.run_now(user, schedule.id)
    assert run.status == :succeeded
    assert run.webhook_status == :failed
    assert run.webhook_error =~ "connection refused"
  end

  test "invalid webhook URL is rejected; blank means none", %{
    user: user,
    space: space,
    app: app
  } do
    assert {:error, %Ecto.Changeset{}} =
             Scheduling.create_schedule(user, space.id, app.id, %{
               "name" => "Bad hook",
               "action_name" => "refresh",
               "kind" => "daily",
               "time_of_day" => "07:30",
               "webhook_url" => "ftp://example.com/hook"
             })

    assert {:ok, schedule} =
             Scheduling.create_schedule(user, space.id, app.id, %{
               "name" => "No hook",
               "action_name" => "refresh",
               "kind" => "daily",
               "time_of_day" => "07:30",
               "webhook_url" => ""
             })

    assert schedule.webhook_url == nil
    assert {:ok, run} = Scheduling.run_now(user, schedule.id)
    assert run.webhook_status == nil
  end

  test "schedule form shows webhook field", %{conn: conn, user: user} do
    body = conn |> log_in(user) |> get("/schedules/new") |> html_response(200)
    assert body =~ "Notification webhook URL"
  end
end
