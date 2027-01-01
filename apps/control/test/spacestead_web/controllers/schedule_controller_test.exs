defmodule SpacesteadWeb.ScheduleControllerTest do
  use SpacesteadWeb.ConnCase

  alias Spacestead.{Accounts, Fixtures, Registry, Scheduling}

  defp log_in(conn, user) do
    {:ok, _session, token} = Accounts.create_session(user)
    Plug.Test.init_test_session(conn, %{session_token: token})
  end

  setup do
    %{user: user, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(user, space.id, %{"name" => "Weather"})

    {:ok, schedule} =
      Scheduling.create_schedule(user, space.id, app.id, %{
        "name" => "Morning refresh",
        "action_name" => "refreshDashboard",
        "kind" => "daily",
        "time_of_day" => "07:30",
        "timezone" => "America/New_York"
      })

    on_exit(fn -> Application.delete_env(:spacestead, :fake_invoker_result) end)
    %{user: user, space: space, app: app, schedule: schedule}
  end

  test "schedules require authentication", %{conn: conn} do
    conn = get(conn, "/schedules")
    assert redirected_to(conn) == "/login"
  end

  test "global page lists schedules with next run and recent runs", %{
    conn: conn,
    user: user,
    schedule: schedule
  } do
    {:ok, _run} = Scheduling.run_now(user, schedule.id)

    conn = conn |> log_in(user) |> get("/schedules")
    body = html_response(conn, 200)
    assert body =~ "Morning refresh"
    assert body =~ "refreshDashboard"
    assert body =~ "Daily at 07:30 America/New_York"
    assert body =~ "America/New_York"
    assert body =~ "Recent runs"
    assert body =~ "succeeded"
    assert body =~ ~s(href="/schedules")
    refute body =~ "Schedules <span"
  end

  test "new form shows all kind fields", %{conn: conn, user: user} do
    conn = conn |> log_in(user) |> get("/schedules/new")
    body = html_response(conn, 200)
    assert body =~ "New schedule"
    assert body =~ "Cron expression"
    assert body =~ "Weekdays (weekly)"
    assert body =~ "Interval seconds"
    assert body =~ "Timezone (IANA)"
    assert body =~ "Weather"
  end

  test "create via global form, invalid create is 422", %{
    conn: conn,
    user: user,
    space: space,
    app: app
  } do
    conn =
      conn
      |> log_in(user)
      |> post("/schedules", %{
        "schedule" => %{
          "app_ref" => "#{space.id}:#{app.id}",
          "name" => "Hourly",
          "action_name" => "refreshDashboard",
          "args_json" => "{}",
          "kind" => "interval",
          "interval_seconds" => "3600",
          "timezone" => "UTC",
          "enabled" => "true"
        }
      })

    assert redirected_to(conn) == "/schedules"
    assert Enum.any?(Scheduling.list_schedules(user), &(&1.name == "Hourly"))

    conn =
      build_conn()
      |> log_in(user)
      |> post("/schedules", %{
        "schedule" => %{
          "app_ref" => "#{space.id}:#{app.id}",
          "name" => "Too fast",
          "action_name" => "refreshDashboard",
          "kind" => "interval",
          "interval_seconds" => "30",
          "timezone" => "UTC"
        }
      })

    body = html_response(conn, 422)
    assert body =~ "interval_seconds"
  end

  test "create from app tab returns to the tab; tab lists schedule and history", %{
    conn: conn,
    user: user,
    space: space,
    app: app,
    schedule: schedule
  } do
    tab = "/spaces/#{space.id}/apps/#{app.id}?tab=schedules"
    {:ok, _run} = Scheduling.run_now(user, schedule.id)

    conn = conn |> log_in(user) |> get(tab)
    body = html_response(conn, 200)
    assert body =~ "Schedules for Weather"
    assert body =~ "Morning refresh"
    assert body =~ "New schedule"
    assert body =~ "Run history"
    assert body =~ "succeeded"

    conn =
      build_conn()
      |> log_in(user)
      |> post("/schedules", %{
        "return_to" => tab,
        "schedule" => %{
          "space_id" => space.id,
          "app_id" => app.id,
          "name" => "Weekly digest",
          "action_name" => "sendDigest",
          "args_json" => "{}",
          "kind" => "weekly",
          "time_of_day" => "09:00",
          "days_of_week" => ["1"],
          "days_of_week_present" => "true",
          "timezone" => "UTC",
          "enabled" => "true"
        }
      })

    assert redirected_to(conn) == tab
    assert Enum.any?(Scheduling.list_schedules_for_app(app), &(&1.name == "Weekly digest"))
  end

  test "run now, toggle, edit, delete through the UI", %{
    conn: conn,
    user: user,
    schedule: schedule
  } do
    conn = conn |> log_in(user) |> post("/schedules/#{schedule.id}/run")
    assert redirected_to(conn) == "/schedules"
    assert [%{status: :succeeded, trigger: :manual}] = Scheduling.list_runs_for_schedule(schedule)

    conn =
      build_conn()
      |> log_in(user)
      |> post("/schedules/#{schedule.id}/toggle", %{"enabled" => "false"})

    assert redirected_to(conn) == "/schedules"
    assert Scheduling.get_schedule(user, schedule.id).enabled == false

    conn = build_conn() |> log_in(user) |> get("/schedules/#{schedule.id}/edit")
    body = html_response(conn, 200)
    assert body =~ "Edit schedule"
    assert body =~ "Run history"

    conn =
      build_conn()
      |> log_in(user)
      |> put("/schedules/#{schedule.id}", %{
        "schedule" => %{
          "name" => "Renamed refresh",
          "action_name" => "refreshDashboard",
          "args_json" => "{}",
          "kind" => "daily",
          "time_of_day" => "08:00",
          "timezone" => "UTC",
          "enabled" => "true",
          "overlap_policy" => "skip",
          "missed_run_policy" => "run_once"
        }
      })

    assert redirected_to(conn) == "/schedules"
    assert Scheduling.get_schedule(user, schedule.id).name == "Renamed refresh"

    conn = build_conn() |> log_in(user) |> delete("/schedules/#{schedule.id}")
    assert redirected_to(conn) == "/schedules"
    assert Scheduling.get_schedule(user, schedule.id) == nil
  end

  test "another user gets 404 and does not see the schedule", %{
    conn: conn,
    user: user,
    schedule: schedule
  } do
    %{user: member} = Fixtures.invite_member!(user)

    conn = conn |> log_in(member) |> get("/schedules")
    body = html_response(conn, 200)
    refute body =~ "Morning refresh"

    conn = build_conn() |> log_in(member) |> get("/schedules/#{schedule.id}/edit")
    assert response(conn, 404)

    conn = build_conn() |> log_in(member) |> post("/schedules/#{schedule.id}/run")
    assert response(conn, 404)

    conn =
      build_conn()
      |> log_in(member)
      |> post("/schedules/#{schedule.id}/toggle", %{"enabled" => "false"})

    assert response(conn, 404)
  end
end
