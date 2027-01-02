defmodule Spacestead.Scheduling.Executor do
  @moduledoc """
  Executes one claimed/manual schedule run and records the outcome.
  This is the single execution path shared by the scheduler tick and
  run-now. Runs execute asynchronously under
  `Spacestead.Scheduling.TaskSupervisor` unless synchronous execution
  is configured/requested (tests).
  """

  alias Spacestead.Registry.App
  alias Spacestead.Repo
  alias Spacestead.Scheduling.{Schedule, ScheduleRun, Webhook}

  @max_output_bytes 65_536
  @max_error_chars 4_000

  def max_output_bytes, do: @max_output_bytes

  @doc "Dispatch a run for execution (async by default)."
  def dispatch(%ScheduleRun{} = run, opts \\ []) do
    if Keyword.get(opts, :sync, sync_execution?()) do
      {:ok, execute(run.id)}
    else
      case Task.Supervisor.start_child(Spacestead.Scheduling.TaskSupervisor, fn ->
             execute(run.id)
           end) do
        {:ok, _pid} -> {:ok, run}
        {:error, reason} -> {:error, reason}
      end
    end
  end

  @doc "Execute a run now and record succeeded/failed with output/error."
  def execute(run_id) do
    run = Repo.get!(ScheduleRun, run_id)

    if run.status != :running do
      run
    else
      schedule = run.schedule_id && Repo.get(Schedule, run.schedule_id)

      if is_nil(schedule) do
        update_run!(run, %{
          status: :failed,
          error: "Schedule was deleted before the run executed",
          finished_at: now(),
          duration_ms: 0
        })
      else
        execute_with_schedule(run, schedule)
      end
    end
  rescue
    e ->
      # Last-resort recording so a run never sits in `running` because
      # the executor itself crashed.
      case Repo.get(ScheduleRun, run_id) do
        %ScheduleRun{status: :running} = run ->
          update_run!(run, %{
            status: :failed,
            error: "Executor error: #{Exception.message(e)}",
            finished_at: now()
          })

        run ->
          run
      end
  end

  defp execute_with_schedule(run, schedule) do
    app = Repo.get!(App, schedule.app_id)
    started = System.monotonic_time(:millisecond)
    run = update_run!(run, %{started_at: run.started_at || now()})

    result =
      try do
        invoker().invoke(app, schedule.action_name, run.input,
          request_id: run.request_id,
          timeout_ms: action_timeout_ms()
        )
      rescue
        e -> {:error, "Action invocation raised: #{Exception.message(e)}"}
      catch
        kind, reason -> {:error, "Action invocation #{kind}: #{inspect(reason)}"}
      end

    duration = System.monotonic_time(:millisecond) - started

    finished =
      case result do
        {:ok, output} ->
          update_run!(run, %{
            status: :succeeded,
            output_json: cap_output(output),
            error: nil,
            finished_at: now(),
            duration_ms: duration
          })

        {:error, message} ->
          update_run!(run, %{
            status: :failed,
            error: message |> to_string() |> String.slice(0, @max_error_chars),
            finished_at: now(),
            duration_ms: duration
          })

        other ->
          update_run!(run, %{
            status: :failed,
            error: "Invoker returned unexpected result: #{inspect(other)}",
            finished_at: now(),
            duration_ms: duration
          })
      end

    # Notification delivery is recorded separately and never changes
    # the execution outcome above.
    Webhook.deliver(schedule, finished)
  end

  defp cap_output(output) do
    json = Jason.encode!(output)

    if byte_size(json) > @max_output_bytes do
      binary_part(json, 0, @max_output_bytes) <> "\n…[truncated]"
    else
      json
    end
  rescue
    _ -> Jason.encode!(%{"value" => inspect(output)})
  end

  defp update_run!(run, attrs) do
    {:ok, run} = run |> ScheduleRun.changeset(attrs) |> Repo.update()
    run
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp invoker,
    do: Application.get_env(:spacestead, :schedule_invoker, Spacestead.Scheduling.WorkerInvoker)

  defp scheduling_config, do: Application.get_env(:spacestead, :scheduling, [])
  defp sync_execution?, do: Keyword.get(scheduling_config(), :sync_execution, false)
  defp action_timeout_ms, do: Keyword.get(scheduling_config(), :action_timeout_ms, 35_000)
end
