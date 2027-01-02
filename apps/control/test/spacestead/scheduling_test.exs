defmodule Spacestead.SchedulingTest do
  use Spacestead.DataCase

  alias Spacestead.{Fixtures, Registry, Scheduling}
  alias Spacestead.Scheduling.{Schedule, ScheduleRun, Scheduler}

  setup do
    %{user: user, space: space} = Fixtures.setup_admin!()
    {:ok, app} = Registry.create_app(user, space.id, %{"name" => "Weather"})

    on_exit(fn ->
      Application.delete_env(:spacestead, :fake_invoker_result)
      Application.delete_env(:spacestead, :fake_invoker_pid)
    end)

    %{user: user, space: space, app: app}
  end

  defp daily_attrs(attrs \\ %{}) do
    Map.merge(
      %{
        "name" => "Morning refresh",
        "action_name" => "refreshDashboard",
        "args_json" => ~s({"limit": 10}),
        "kind" => "daily",
        "time_of_day" => "07:30",
        "timezone" => "UTC",
        "enabled" => "true"
      },
      attrs
    )
  end

  defp create!(user, space, app, attrs \\ %{}) do
    {:ok, schedule} = Scheduling.create_schedule(user, space.id, app.id, daily_attrs(attrs))
    schedule
  end

  defp set_next!(schedule, next_run_at) do
    {:ok, schedule} =
      schedule |> Ecto.Changeset.change(%{next_run_at: next_run_at}) |> Repo.update()

    schedule
  end

  describe "create and validation" do
    test "creates a daily schedule with computed UTC next run", %{
      user: user,
      space: space,
      app: app
    } do
      schedule = create!(user, space, app, %{"timezone" => "America/New_York"})
      assert schedule.enabled
      assert schedule.args == %{"limit" => 10}
      assert DateTime.compare(schedule.next_run_at, DateTime.utc_now()) == :gt

      local = DateTime.shift_zone!(schedule.next_run_at, "America/New_York")
      assert {local.hour, local.minute} == {7, 30}
    end

    test "rejects invalid definitions", %{user: user, space: space, app: app} do
      invalid = [
        {%{"name" => ""}, :name},
        {%{"action_name" => "bad name!"}, :action_name},
        {%{"timezone" => "Bogus/Zone"}, :timezone},
        {%{"args_json" => "not json"}, :args},
        {%{"args_json" => "[1,2]"}, :args},
        {%{"kind" => "interval", "interval_seconds" => "30"}, :interval_seconds},
        {%{"kind" => "cron", "cron_expression" => "61 * * * *"}, :cron_expression},
        {%{"kind" => "cron", "cron_expression" => "0 0 30 2 *"}, :kind},
        {%{"kind" => "weekly", "days_of_week_present" => "true"}, :days_of_week},
        {%{"kind" => "monthly", "day_of_month" => "32"}, :day_of_month},
        {%{"kind" => "one_time", "run_at_local" => "2020-01-01T07:30"}, :run_at}
      ]

      for {attrs, field} <- invalid do
        assert {:error, changeset} =
                 Scheduling.create_schedule(user, space.id, app.id, daily_attrs(attrs)),
               "expected #{inspect(attrs)} to be rejected"

        assert Keyword.has_key?(changeset.errors, field),
               "expected error on #{field}, got #{inspect(changeset.errors)}"
      end
    end

    test "one-time local input is interpreted in the schedule timezone", %{
      user: user,
      space: space,
      app: app
    } do
      future_local =
        DateTime.utc_now()
        |> DateTime.shift_zone!("America/New_York")
        |> DateTime.add(2, :day)
        |> Calendar.strftime("%Y-%m-%dT%H:%M")

      schedule =
        create!(user, space, app, %{
          "kind" => "one_time",
          "run_at_local" => future_local,
          "timezone" => "America/New_York"
        })

      local = DateTime.shift_zone!(schedule.run_at, "America/New_York")
      assert Calendar.strftime(local, "%Y-%m-%dT%H:%M") == future_local
      assert schedule.next_run_at == schedule.run_at
    end

    test "disabled schedule has no next run; enabling recomputes", %{
      user: user,
      space: space,
      app: app
    } do
      schedule = create!(user, space, app)
      assert {:ok, disabled} = Scheduling.set_enabled(user, schedule.id, false)
      assert disabled.next_run_at == nil
      assert {:ok, enabled} = Scheduling.set_enabled(user, schedule.id, true)
      assert enabled.next_run_at
    end

    test "enabling a past one-time schedule is an error", %{user: user, space: space, app: app} do
      future = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)

      schedule =
        create!(user, space, app, %{
          "kind" => "one_time",
          "run_at" => DateTime.to_iso8601(future),
          "enabled" => "false"
        })

      {:ok, _} =
        schedule
        |> Ecto.Changeset.change(%{run_at: ~U[2020-01-01 00:00:00Z]})
        |> Repo.update()

      assert {:error, changeset} = Scheduling.set_enabled(user, schedule.id, true)
      assert Keyword.has_key?(changeset.errors, :run_at)
    end
  end

  describe "authorization" do
    test "another user cannot see, edit, run, toggle, or delete a schedule", %{
      user: user,
      space: space,
      app: app
    } do
      schedule = create!(user, space, app)
      %{user: member, space: member_space} = Fixtures.invite_member!(user)

      assert Scheduling.get_schedule(member, schedule.id) == nil
      assert Scheduling.list_schedules(member) == []

      assert {:error, :not_found} =
               Scheduling.update_schedule(member, schedule.id, %{"name" => "X"})

      assert {:error, :not_found} = Scheduling.delete_schedule(member, schedule.id)
      assert {:error, :not_found} = Scheduling.set_enabled(member, schedule.id, false)
      assert {:error, :not_found} = Scheduling.run_now(member, schedule.id)

      # And cannot attach a schedule to someone else's app.
      assert {:error, :not_found} =
               Scheduling.create_schedule(member, space.id, app.id, daily_attrs())

      assert {:error, :not_found} =
               Scheduling.create_schedule(user, member_space.id, app.id, daily_attrs())
    end
  end

  describe "run-now with fake invoker" do
    test "records success output and input", %{user: user, space: space, app: app} do
      Application.put_env(:spacestead, :fake_invoker_pid, self())
      Application.put_env(:spacestead, :fake_invoker_result, {:ok, %{"temp" => 72}})
      schedule = create!(user, space, app)

      assert {:ok, run} = Scheduling.run_now(user, schedule.id)
      assert run.status == :succeeded
      assert run.trigger == :manual
      assert run.input == %{"limit" => 10}
      assert Jason.decode!(run.output_json) == %{"temp" => 72}
      assert run.duration_ms >= 0
      assert_received {:fake_invoked, app_id, "refreshDashboard", %{"limit" => 10}}
      assert app_id == app.id
    end

    test "records failure error", %{user: user, space: space, app: app} do
      Application.put_env(:spacestead, :fake_invoker_result, {:error, "Unknown action: nope"})
      schedule = create!(user, space, app)

      assert {:ok, run} = Scheduling.run_now(user, schedule.id)
      assert run.status == :failed
      assert run.error =~ "Unknown action"
    end

    test "output is capped", %{user: user, space: space, app: app} do
      Application.put_env(
        :spacestead,
        :fake_invoker_result,
        {:ok, %{"data" => String.duplicate("x", 100_000)}}
      )

      schedule = create!(user, space, app)
      assert {:ok, run} = Scheduling.run_now(user, schedule.id)
      assert run.status == :succeeded
      assert byte_size(run.output_json) <= 65_536 + 32
      assert run.output_json =~ "[truncated]"
    end

    test "async dispatch executes under the task supervisor", %{
      user: user,
      space: space,
      app: app
    } do
      config = Application.get_env(:spacestead, :scheduling)
      Application.put_env(:spacestead, :scheduling, Keyword.put(config, :sync_execution, false))
      on_exit(fn -> Application.put_env(:spacestead, :scheduling, config) end)
      Application.put_env(:spacestead, :fake_invoker_pid, self())

      schedule = create!(user, space, app)
      assert {:ok, run} = Scheduling.run_now(user, schedule.id)
      assert run.status == :running
      assert_receive {:fake_invoked, _, _, _}, 5_000
      assert wait_for_status(run.id, :succeeded)
    end
  end

  describe "claiming" do
    test "claims a due occurrence once, advances next, records the run", %{
      user: user,
      space: space,
      app: app
    } do
      schedule = create!(user, space, app) |> set_next!(~U[2027-01-01 07:30:00Z])

      assert {:ok, run} = Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 07:30:30Z])
      assert run.status == :succeeded
      assert run.scheduled_for == ~U[2027-01-01 07:30:00Z]
      assert run.trigger == :scheduled

      reloaded = Repo.get!(Schedule, schedule.id)
      assert reloaded.next_run_at == ~U[2027-01-02 07:30:00Z]
      assert reloaded.last_run_at == ~U[2027-01-01 07:30:00Z]

      # Same occurrence cannot be claimed again.
      assert {:error, _} = Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 07:30:30Z])
      assert Repo.aggregate(ScheduleRun, :count) == 1

      # Even if next_run_at is rewound to the same occurrence, the
      # unique occurrence key blocks a second run and rolls back.
      set_next!(reloaded, ~U[2027-01-01 07:30:00Z])

      assert {:error, :already_claimed} =
               Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 07:30:30Z])

      assert Repo.aggregate(ScheduleRun, :count) == 1
      assert Repo.get!(Schedule, schedule.id).next_run_at == ~U[2027-01-01 07:30:00Z]
    end

    test "not-due and disabled schedules are not claimed", %{user: user, space: space, app: app} do
      schedule = create!(user, space, app) |> set_next!(~U[2027-01-02 07:30:00Z])
      assert {:error, :not_due} = Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 00:00:00Z])

      {:ok, _} = Scheduling.set_enabled(user, schedule.id, false)
      set_next!(Repo.get!(Schedule, schedule.id), ~U[2027-01-01 07:30:00Z])

      assert {:error, :disabled} =
               Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 08:00:00Z])
    end

    test "overlap policy skip records a skipped run while previous runs", %{
      user: user,
      space: space,
      app: app
    } do
      schedule = create!(user, space, app) |> set_next!(~U[2027-01-01 07:30:00Z])

      # Claim without dispatching: a run stays `running`.
      assert {:ok, running} =
               Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 07:30:30Z], dispatch: false)

      assert running.status == :running

      # Next occurrence comes due while it is still running.
      set_next!(Repo.get!(Schedule, schedule.id), ~U[2027-01-02 07:30:00Z])

      assert {:skipped, skipped} =
               Scheduling.claim_schedule(schedule.id, ~U[2027-01-02 07:30:30Z])

      assert skipped.status == :skipped
      assert skipped.error =~ "overlap"
      assert Repo.get!(Schedule, schedule.id).next_run_at == ~U[2027-01-03 07:30:00Z]
    end

    test "missed-run policy run_once coalesces a backlog into one run", %{
      user: user,
      space: space,
      app: app
    } do
      schedule = create!(user, space, app) |> set_next!(~U[2027-01-01 07:30:00Z])

      # Server was down for three days.
      assert {:ok, run} = Scheduling.claim_schedule(schedule.id, ~U[2027-01-04 09:00:00Z])
      assert run.status == :succeeded
      assert run.scheduled_for == ~U[2027-01-01 07:30:00Z]
      assert Repo.aggregate(ScheduleRun, :count) == 1
      assert Repo.get!(Schedule, schedule.id).next_run_at == ~U[2027-01-05 07:30:00Z]
    end

    test "missed-run policy skip records skipped and advances past backlog", %{
      user: user,
      space: space,
      app: app
    } do
      schedule =
        create!(user, space, app, %{"missed_run_policy" => "skip"})
        |> set_next!(~U[2027-01-01 07:30:00Z])

      assert {:skipped, run} = Scheduling.claim_schedule(schedule.id, ~U[2027-01-04 09:00:00Z])
      assert run.status == :skipped
      assert run.error =~ "missed"
      assert Repo.get!(Schedule, schedule.id).next_run_at == ~U[2027-01-05 07:30:00Z]
    end

    test "interval backlog preserves phase and runs once", %{user: user, space: space, app: app} do
      schedule =
        create!(user, space, app, %{"kind" => "interval", "interval_seconds" => "3600"})
        |> set_next!(~U[2027-01-01 00:00:00Z])

      assert {:ok, run} = Scheduling.claim_schedule(schedule.id, ~U[2027-01-01 10:30:00Z])
      assert run.scheduled_for == ~U[2027-01-01 00:00:00Z]
      # Phase preserved: next is 11:00, not 10:30 + 1h.
      assert Repo.get!(Schedule, schedule.id).next_run_at == ~U[2027-01-01 11:00:00Z]
    end

    test "one-time schedule disables itself after claiming", %{user: user, space: space, app: app} do
      future = DateTime.utc_now() |> DateTime.add(3600, :second) |> DateTime.truncate(:second)

      schedule =
        create!(user, space, app, %{
          "kind" => "one_time",
          "run_at" => DateTime.to_iso8601(future)
        })

      claim_at = DateTime.add(future, 30, :second)
      assert {:ok, run} = Scheduling.claim_schedule(schedule.id, claim_at)
      assert run.status == :succeeded

      reloaded = Repo.get!(Schedule, schedule.id)
      assert reloaded.enabled == false
      assert reloaded.next_run_at == nil
    end

    test "scheduler tick claims due schedules", %{user: user, space: space, app: app} do
      past = DateTime.utc_now() |> DateTime.add(-30, :second) |> DateTime.truncate(:second)
      schedule = create!(user, space, app) |> set_next!(past)

      pid = start_supervised!(Scheduler)
      runs = Scheduler.tick_now(pid)
      assert [%ScheduleRun{schedule_id: schedule_id, status: :succeeded}] = runs
      assert schedule_id == schedule.id
    end
  end

  describe "delete retains run history" do
    test "runs survive schedule deletion with snapshots and stay listable", %{
      user: user,
      space: space,
      app: app
    } do
      Application.put_env(:spacestead, :fake_invoker_result, {:ok, %{"temp" => 72}})
      schedule = create!(user, space, app)
      assert {:ok, run} = Scheduling.run_now(user, schedule.id)
      assert run.status == :succeeded
      assert run.schedule_name == schedule.name
      assert run.app_id == app.id
      assert run.owner_id == user.id

      assert {:ok, _deleted} = Scheduling.delete_schedule(user, schedule.id)
      assert Scheduling.get_schedule(user, schedule.id) == nil

      retained = Repo.get!(ScheduleRun, run.id)
      assert retained.schedule_id == nil
      assert retained.schedule_name == schedule.name
      assert retained.status == :succeeded
      assert Jason.decode!(retained.output_json) == %{"temp" => 72}

      assert [%ScheduleRun{id: id, schedule: nil, schedule_name: name}] =
               Scheduling.list_runs_for_app(app)

      assert id == run.id
      assert name == schedule.name
      assert [%ScheduleRun{id: ^id}] = Scheduling.list_recent_runs(user)
    end
  end

  describe "stale run recovery" do
    test "runs stuck in running are marked failed", %{user: user, space: space, app: app} do
      schedule = create!(user, space, app)

      {:ok, run} =
        %ScheduleRun{}
        |> ScheduleRun.changeset(%{
          schedule_id: schedule.id,
          status: :running,
          trigger: :scheduled,
          scheduled_for: ~U[2027-01-01 07:30:00Z],
          occurrence_key: "stale-test",
          input: %{},
          started_at: DateTime.utc_now() |> DateTime.add(-3600, :second)
        })
        |> Repo.insert()

      assert Scheduling.recover_stale_runs() == 1
      recovered = Repo.get!(ScheduleRun, run.id)
      assert recovered.status == :failed
      assert recovered.error =~ "interrupted"
    end
  end

  defp wait_for_status(run_id, status, attempts \\ 100)
  defp wait_for_status(_run_id, _status, 0), do: false

  defp wait_for_status(run_id, status, attempts) do
    if Repo.get!(ScheduleRun, run_id).status == status do
      true
    else
      receive do
      after
        10 -> wait_for_status(run_id, status, attempts - 1)
      end
    end
  end
end
