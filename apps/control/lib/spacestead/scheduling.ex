defmodule Spacestead.Scheduling do
  @moduledoc """
  Stage 5 scheduling context: owner-scoped schedule CRUD, run-now,
  occurrence claiming, and run history.

  Design (purpose-built on SQLite, no Oban/Postgres):

  - A schedule invokes one named action on one app with fixed JSON
    args. `next_run_at` (UTC) is computed from the definition and its
    IANA timezone by `Spacestead.Scheduling.Timing`.
  - The scheduler GenServer ticks and claims due occurrences.
    Claiming is a transaction that conditionally advances
    `next_run_at` (only if it still equals the claimed occurrence)
    and inserts a run with a unique occurrence key, so the same
    occurrence cannot be claimed twice — across ticks, restarts, or
    racing claimants.
  - Missed occurrences (server down past the grace window, or a
    backlog of due occurrences) coalesce: `missed_run_policy:
    :run_once` (default) executes once for the earliest missed
    occurrence and advances past the backlog; `:skip` records a
    skipped run and advances.
  - `overlap_policy: :skip` (default) records a skipped run instead
    of starting while a previous run of the same schedule is still
    running. `:allow` runs concurrently. Manual run-now always runs
    (explicit user action) and works on disabled schedules.
  - A one-time schedule disables itself after its occurrence is
    claimed. Editing a schedule recomputes `next_run_at` from now
    (for interval schedules the phase resets to now + interval).
  - Disabled schedules have `next_run_at: nil`; enabling recomputes
    it and rejects a one-time schedule whose time has passed.
  """

  import Ecto.Query
  alias Spacestead.Accounts.User
  alias Spacestead.Builder.AuditEntry
  alias Spacestead.Registry
  alias Spacestead.Registry.App
  alias Spacestead.Repo
  alias Spacestead.Scheduling.{Executor, Schedule, ScheduleRun, Timing}
  alias Spacestead.Spaces.Space

  @max_schedules_per_user 100
  @definition_keys ~w(name action_name args kind run_at interval_seconds time_of_day
                      days_of_week day_of_month cron_expression timezone enabled
                      overlap_policy missed_run_policy webhook_url)

  def max_schedules_per_user, do: @max_schedules_per_user

  # --- Queries (owner-scoped; other users see not-found) ---

  def list_schedules(%User{} = user) do
    Repo.all(
      from s in Schedule,
        where: s.owner_id == ^user.id,
        order_by: [asc_nulls_last: s.next_run_at, asc: s.name],
        preload: [:app, :space]
    )
  end

  def list_schedules_for_app(%App{} = app) do
    Repo.all(
      from s in Schedule,
        where: s.app_id == ^app.id,
        order_by: [asc_nulls_last: s.next_run_at, asc: s.name],
        preload: [:app, :space]
    )
  end

  def get_schedule(%User{} = user, id) do
    Repo.one(
      from s in Schedule,
        where: s.id == ^id and s.owner_id == ^user.id,
        preload: [:app, :space]
    )
  end

  def list_runs_for_schedule(%Schedule{} = schedule, limit \\ 50) do
    Repo.all(
      from r in ScheduleRun,
        where: r.schedule_id == ^schedule.id,
        order_by: [desc: r.inserted_at, desc: r.scheduled_for],
        limit: ^limit
    )
  end

  # Runs are listed via their app/owner snapshots (falling back to
  # the live schedule for any pre-snapshot rows), so history of a
  # deleted schedule stays visible; its `schedule` preload is nil.
  def list_runs_for_app(%App{} = app, limit \\ 50) do
    Repo.all(
      from r in ScheduleRun,
        left_join: s in Schedule,
        on: s.id == r.schedule_id,
        where: r.app_id == ^app.id or s.app_id == ^app.id,
        order_by: [desc: r.inserted_at],
        limit: ^limit,
        preload: [schedule: {s, [:app]}]
    )
  end

  def list_recent_runs(%User{} = user, limit \\ 50) do
    Repo.all(
      from r in ScheduleRun,
        left_join: s in Schedule,
        on: s.id == r.schedule_id,
        where: r.owner_id == ^user.id or s.owner_id == ^user.id,
        order_by: [desc: r.inserted_at],
        limit: ^limit,
        preload: [schedule: {s, [:app, :space]}]
    )
  end

  @doc "Apps the user may attach a schedule to (for the global form)."
  def list_schedulable_apps(%User{} = user) do
    Repo.all(
      from a in App,
        join: s in Space,
        on: s.id == a.space_id,
        where: s.owner_id == ^user.id,
        order_by: [asc: s.name, asc: a.name],
        preload: [:space]
    )
  end

  def change_schedule(schedule \\ %Schedule{}, attrs \\ %{}),
    do: Schedule.changeset(schedule, attrs)

  # --- CRUD ---

  def create_schedule(%User{} = user, space_id, app_id, attrs) do
    case Registry.get_owned_app(user, space_id, app_id) do
      nil ->
        {:error, :not_found}

      {space, app} ->
        if count_schedules(user) >= @max_schedules_per_user do
          {:error, :schedule_limit_reached}
        else
          base = %Schedule{owner_id: user.id, space_id: space.id, app_id: app.id}

          with {:ok, normalized} <- normalize_attrs(attrs, nil),
               changeset <-
                 Schedule.changeset(base, normalized, require_future_run_at: true),
               {:ok, changeset} <- put_next_run(changeset) do
            case Repo.insert(changeset) do
              {:ok, schedule} ->
                audit(user, app, "schedule.created", %{
                  schedule_id: schedule.id,
                  name: schedule.name,
                  kind: schedule.kind,
                  action: schedule.action_name
                })

                {:ok, Repo.preload(schedule, [:app, :space])}

              error ->
                error
            end
          else
            {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
          end
        end
    end
  end

  def update_schedule(%User{} = user, id, attrs) do
    case get_schedule(user, id) do
      nil ->
        {:error, :not_found}

      schedule ->
        with {:ok, normalized} <- normalize_attrs(attrs, schedule),
             changeset <-
               Schedule.changeset(schedule, normalized,
                 require_future_run_at: require_future?(schedule, normalized)
               ),
             {:ok, changeset} <- put_next_run(changeset) do
          case Repo.update(changeset) do
            {:ok, schedule} ->
              audit(user, schedule.app, "schedule.updated", %{
                schedule_id: schedule.id,
                name: schedule.name,
                kind: schedule.kind
              })

              {:ok, schedule}

            error ->
              error
          end
        else
          {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
        end
    end
  end

  def delete_schedule(%User{} = user, id) do
    case get_schedule(user, id) do
      nil ->
        {:error, :not_found}

      schedule ->
        # Retain run history: snapshot the schedule's final
        # name/app/owner onto its runs; the FK (ON DELETE SET NULL)
        # nullifies schedule_id instead of cascade-deleting them.
        result =
          Repo.transaction(fn ->
            Repo.update_all(
              from(r in ScheduleRun, where: r.schedule_id == ^schedule.id),
              set: [
                schedule_name: schedule.name,
                app_id: schedule.app_id,
                owner_id: schedule.owner_id
              ]
            )

            case Repo.delete(schedule) do
              {:ok, schedule} -> schedule
              {:error, changeset} -> Repo.rollback(changeset)
            end
          end)

        case result do
          {:ok, schedule} ->
            audit(user, schedule.app, "schedule.deleted", %{
              schedule_id: schedule.id,
              name: schedule.name
            })

            {:ok, schedule}

          {:error, changeset} ->
            {:error, changeset}
        end
    end
  end

  @doc "Enable (recompute next run; past one-time is an error) or disable."
  def set_enabled(%User{} = user, id, enabled) when is_boolean(enabled) do
    case get_schedule(user, id) do
      nil ->
        {:error, :not_found}

      schedule ->
        changeset =
          Schedule.changeset(schedule, %{"enabled" => enabled}, require_future_run_at: enabled)

        with {:ok, changeset} <- put_next_run(changeset),
             {:ok, schedule} <- Repo.update(changeset) do
          audit(
            user,
            schedule.app,
            if(enabled, do: "schedule.enabled", else: "schedule.disabled"),
            %{
              schedule_id: schedule.id,
              name: schedule.name
            }
          )

          {:ok, schedule}
        end
    end
  end

  # --- Execution ---

  @doc """
  Run a schedule immediately (manual trigger). Works when disabled and
  bypasses the overlap policy — it is an explicit user action.
  Options: `sync: true` executes inline (tests).
  """
  def run_now(%User{} = user, id, opts \\ []) do
    case get_schedule(user, id) do
      nil -> {:error, :not_found}
      schedule -> run_now_schedule(user, schedule, opts)
    end
  end

  defp run_now_schedule(user, schedule, opts) do
    now = now()

    run_attrs = %{
      schedule_id: schedule.id,
      schedule_name: schedule.name,
      app_id: schedule.app_id,
      owner_id: schedule.owner_id,
      status: :running,
      trigger: :manual,
      scheduled_for: now,
      occurrence_key: "manual:" <> Ecto.UUID.generate(),
      request_id: Ecto.UUID.generate(),
      input: schedule.args,
      started_at: now
    }

    with {:ok, run} <- %ScheduleRun{} |> ScheduleRun.changeset(run_attrs) |> Repo.insert() do
      schedule
      |> Ecto.Changeset.change(%{last_run_at: now})
      |> Repo.update()

      audit(user, schedule.app, "schedule.run_now", %{
        schedule_id: schedule.id,
        run_id: run.id,
        action: schedule.action_name
      })

      Executor.dispatch(run, opts)
    end
  end

  @doc """
  Claim every due occurrence (scheduler tick). Returns the runs that
  were claimed or recorded as skipped.
  """
  def claim_due_schedules(now \\ now(), opts \\ []) do
    due_ids =
      Repo.all(
        from s in Schedule,
          where: s.enabled == true and not is_nil(s.next_run_at) and s.next_run_at <= ^now,
          order_by: [asc: s.next_run_at],
          limit: 50,
          select: s.id
      )

    Enum.flat_map(due_ids, fn id ->
      case claim_schedule(id, now, opts) do
        {:ok, run} -> [run]
        {:skipped, run} -> [run]
        {:error, _} -> []
      end
    end)
  end

  @doc """
  Claim one schedule's due occurrence idempotently.

  Returns `{:ok, run}` (dispatched for execution), `{:skipped, run}`
  (overlap/missed policy), or `{:error, :not_found | :disabled |
  :not_due | :already_claimed}`. Options: `sync: true` executes
  inline; `dispatch: false` claims without executing.
  """
  def claim_schedule(schedule_or_id, now \\ now(), opts \\ []) do
    id = if is_struct(schedule_or_id, Schedule), do: schedule_or_id.id, else: schedule_or_id

    transaction =
      Repo.transaction(fn ->
        schedule = Repo.get(Schedule, id)

        cond do
          is_nil(schedule) ->
            Repo.rollback(:not_found)

          not schedule.enabled ->
            Repo.rollback(:disabled)

          is_nil(schedule.next_run_at) or DateTime.compare(schedule.next_run_at, now) == :gt ->
            Repo.rollback(:not_due)

          true ->
            claim_occurrence(schedule, now)
        end
      end)

    case transaction do
      {:ok, {:run, run}} ->
        if Keyword.get(opts, :dispatch, true) do
          Executor.dispatch(run, opts)
        else
          {:ok, run}
        end

      {:ok, {:skipped, run}} ->
        {:skipped, run}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp claim_occurrence(schedule, now) do
    occurrence = schedule.next_run_at
    {next_run_at, backlog?} = advance(schedule, occurrence, now)
    missed? = backlog? or DateTime.diff(now, occurrence, :second) > missed_grace_seconds()
    running? = running_run_exists?(schedule.id)

    {status, error} =
      cond do
        schedule.overlap_policy == :skip and running? ->
          {:skipped, "Skipped: previous run still running (overlap policy: skip)"}

        missed? and schedule.missed_run_policy == :skip ->
          {:skipped, "Skipped: occurrence was missed (missed-run policy: skip)"}

        true ->
          {:running, nil}
      end

    # Conditional advance: only the claimant that still sees this exact
    # occurrence as next_run_at wins. Everyone else gets 0 rows.
    {updated, _} =
      Repo.update_all(
        from(s in Schedule,
          where: s.id == ^schedule.id and s.enabled == true and s.next_run_at == ^occurrence
        ),
        set: [
          next_run_at: next_run_at,
          last_run_at: occurrence,
          enabled: schedule.kind != :one_time,
          updated_at: now
        ]
      )

    if updated != 1, do: Repo.rollback(:already_claimed)

    run_attrs = %{
      schedule_id: schedule.id,
      schedule_name: schedule.name,
      app_id: schedule.app_id,
      owner_id: schedule.owner_id,
      status: status,
      trigger: :scheduled,
      scheduled_for: occurrence,
      occurrence_key: "#{schedule.id}:#{DateTime.to_iso8601(occurrence)}",
      request_id: Ecto.UUID.generate(),
      input: schedule.args,
      error: error,
      started_at: if(status == :running, do: now),
      finished_at: if(status == :skipped, do: now),
      duration_ms: if(status == :skipped, do: 0)
    }

    case %ScheduleRun{} |> ScheduleRun.changeset(run_attrs) |> Repo.insert() do
      {:ok, run} -> {if(status == :running, do: :run, else: :skipped), run}
      {:error, _changeset} -> Repo.rollback(:already_claimed)
    end
  end

  # Next occurrence after claiming `occurrence`, plus whether further
  # occurrences are already due (a backlog to coalesce past).
  defp advance(%Schedule{kind: :one_time}, _occurrence, _now), do: {nil, false}

  defp advance(%Schedule{kind: :interval} = schedule, occurrence, now) do
    interval = schedule.interval_seconds
    following = DateTime.add(occurrence, interval, :second)

    if DateTime.compare(following, now) == :gt do
      {following, false}
    else
      steps = div(DateTime.diff(now, occurrence, :second), interval) + 1
      {DateTime.add(occurrence, steps * interval, :second), true}
    end
  end

  defp advance(schedule, occurrence, now) do
    following = Timing.next_after(schedule, occurrence)

    if following && DateTime.compare(following, now) != :gt do
      {Timing.next_after(schedule, now), true}
    else
      {following, false}
    end
  end

  defp running_run_exists?(schedule_id) do
    Repo.exists?(
      from r in ScheduleRun, where: r.schedule_id == ^schedule_id and r.status == :running
    )
  end

  @doc """
  Mark runs stuck in `running` (server restarted mid-run) as failed so
  they are visible in history and stop blocking overlap-skip schedules.
  Returns the number recovered.
  """
  def recover_stale_runs(now \\ now()) do
    cutoff = DateTime.add(now, -stale_run_after_ms(), :millisecond)

    {count, _} =
      Repo.update_all(
        from(r in ScheduleRun,
          where: r.status == :running and not is_nil(r.started_at) and r.started_at < ^cutoff
        ),
        set: [
          status: :failed,
          error: "Run interrupted (server restart or exceeded the action timeout)",
          finished_at: now,
          updated_at: now
        ]
      )

    count
  end

  # --- Attr normalization (form params -> definition attrs) ---

  defp normalize_attrs(attrs, existing) do
    attrs =
      for {key, value} <- attrs, into: %{} do
        {to_string(key), value}
      end

    kind = attrs["kind"] || (existing && to_string(existing.kind))
    timezone = blank_to(attrs["timezone"], (existing && existing.timezone) || "UTC")

    normalized =
      attrs
      |> Map.take(@definition_keys)
      |> Map.put("timezone", timezone)
      |> normalize_days_of_week(attrs)
      |> drop_blank_kind_fields(kind)

    with {:ok, normalized} <- normalize_args(normalized, attrs),
         {:ok, normalized} <- normalize_run_at(normalized, attrs, kind, timezone) do
      {:ok, normalized}
    end
  end

  defp normalize_days_of_week(normalized, attrs) do
    cond do
      is_list(attrs["days_of_week"]) ->
        Map.put(normalized, "days_of_week", Enum.join(attrs["days_of_week"], ","))

      attrs["days_of_week_present"] in ["true", true] and
          not Map.has_key?(attrs, "days_of_week") ->
        # Form submitted with no weekday checked.
        Map.put(normalized, "days_of_week", "")

      true ->
        normalized
    end
  end

  # The form shows every field; blanks for other kinds must not wipe or
  # invalidate. A blank field required by the chosen kind becomes nil
  # so validate_required reports it.
  defp drop_blank_kind_fields(normalized, kind) do
    required =
      case kind do
        "interval" -> ["interval_seconds"]
        "daily" -> ["time_of_day"]
        "weekly" -> ["time_of_day"]
        "monthly" -> ["time_of_day", "day_of_month"]
        "cron" -> ["cron_expression"]
        _ -> []
      end

    Enum.reduce(~w(interval_seconds time_of_day day_of_month cron_expression), normalized, fn key,
                                                                                              acc ->
      cond do
        acc[key] in [nil, ""] and key in required -> Map.put(acc, key, nil)
        acc[key] in [nil, ""] -> Map.delete(acc, key)
        true -> acc
      end
    end)
  end

  defp normalize_args(normalized, attrs) do
    cond do
      is_binary(attrs["args_json"]) ->
        case String.trim(attrs["args_json"]) do
          "" ->
            {:ok, Map.put(normalized, "args", %{})}

          json ->
            case Jason.decode(json) do
              {:ok, %{} = args} ->
                {:ok, Map.put(normalized, "args", args)}

              {:ok, _} ->
                {:error, args_changeset("must be a JSON object, like {\"limit\": 10}")}

              {:error, _} ->
                {:error, args_changeset("is not valid JSON")}
            end
        end

      Map.has_key?(attrs, "args") ->
        {:ok, normalized}

      true ->
        {:ok, normalized}
    end
  end

  defp args_changeset(message) do
    %Schedule{}
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.add_error(:args, message)
  end

  defp normalize_run_at(normalized, attrs, kind, timezone) do
    local = attrs["run_at_local"]

    cond do
      kind != "one_time" ->
        {:ok, Map.delete(normalized, "run_at")}

      is_binary(local) and String.trim(local) != "" ->
        with {:ok, naive} <- parse_naive(local),
             {:ok, utc} <- Timing.local_to_utc(naive, timezone) do
          {:ok, Map.put(normalized, "run_at", utc)}
        else
          _ -> {:error, run_at_changeset("is not a valid date/time in #{timezone}")}
        end

      is_binary(local) ->
        {:ok, Map.put(normalized, "run_at", nil)}

      true ->
        {:ok, normalized}
    end
  end

  defp parse_naive(local) do
    local = String.trim(local)

    case NaiveDateTime.from_iso8601(local) do
      {:ok, naive} -> {:ok, naive}
      _ -> NaiveDateTime.from_iso8601(local <> ":00")
    end
  end

  defp run_at_changeset(message) do
    %Schedule{}
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.add_error(:run_at, message)
  end

  defp require_future?(schedule, normalized) do
    enabling? = normalized["enabled"] in [true, "true"] and not schedule.enabled

    run_at_changed? =
      Map.has_key?(normalized, "run_at") and normalized["run_at"] != schedule.run_at

    enabling? or run_at_changed?
  end

  # Compute next_run_at from the (valid) definition; disabled => nil.
  defp put_next_run(changeset) do
    if changeset.valid? do
      schedule = Ecto.Changeset.apply_changes(changeset)

      cond do
        not schedule.enabled ->
          {:ok, Ecto.Changeset.put_change(changeset, :next_run_at, nil)}

        true ->
          case Timing.next_after(schedule, now()) do
            nil ->
              {:error,
               Ecto.Changeset.add_error(
                 changeset,
                 :kind,
                 "has no future occurrence (check the date/cron expression)"
               )}

            next ->
              {:ok, Ecto.Changeset.put_change(changeset, :next_run_at, next)}
          end
      end
    else
      {:error, changeset}
    end
  end

  defp count_schedules(user) do
    Repo.one(from s in Schedule, where: s.owner_id == ^user.id, select: count(s.id))
  end

  defp blank_to(value, _default) when is_binary(value) and value != "", do: String.trim(value)
  defp blank_to(_value, default), do: default

  defp audit(user, app, action, details) do
    %AuditEntry{}
    |> AuditEntry.changeset(%{
      user_id: user && user.id,
      app_id: app && app.id,
      action: action,
      details: details
    })
    |> Repo.insert()
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp scheduling_config, do: Application.get_env(:spacestead, :scheduling, [])
  defp missed_grace_seconds, do: Keyword.get(scheduling_config(), :missed_grace_seconds, 120)
  defp stale_run_after_ms, do: Keyword.get(scheduling_config(), :stale_run_after_ms, 300_000)
end
