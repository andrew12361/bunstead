defmodule Spacestead.Scheduling.Scheduler do
  @moduledoc """
  Supervised scheduler tick: every `tick_interval_ms` (default 15s)
  claim due schedule occurrences and dispatch them for execution.
  Claiming itself is idempotent (see `Spacestead.Scheduling`), so a
  restart during an occurrence window cannot double-fire it; missed
  occurrences are handled by each schedule's missed-run policy.

  Disabled in the test environment via
  `config :spacestead, :scheduling, enabled: false`.
  """
  use GenServer
  require Logger

  alias Spacestead.Scheduling

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  def child_spec(opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}}
  end

  @doc "Run one tick immediately; returns the claimed/skipped runs."
  def tick_now(server \\ __MODULE__), do: GenServer.call(server, :tick_now, 60_000)

  @impl true
  def init(_opts) do
    state = %{timer: nil}
    {:ok, state, {:continue, :boot}}
  end

  @impl true
  def handle_continue(:boot, state) do
    recovered = safe(fn -> Scheduling.recover_stale_runs() end, 0)
    if recovered > 0, do: Logger.warning("scheduler: marked #{recovered} stale run(s) failed")
    {:noreply, schedule_tick(state, initial_delay_ms())}
  end

  @impl true
  def handle_call(:tick_now, _from, state) do
    {:reply, tick(), state}
  end

  @impl true
  def handle_info(:tick, state) do
    tick()
    {:noreply, schedule_tick(state, tick_interval_ms())}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp tick do
    safe(fn -> Scheduling.recover_stale_runs() end, 0)
    runs = safe(fn -> Scheduling.claim_due_schedules() end, [])
    if runs != [], do: Logger.info("scheduler: claimed #{length(runs)} occurrence(s)")
    runs
  end

  defp schedule_tick(state, delay) do
    if state.timer, do: Process.cancel_timer(state.timer)
    %{state | timer: Process.send_after(self(), :tick, delay)}
  end

  # A tick must never crash the scheduler (e.g. tables not migrated
  # yet during boot, transient SQLite locking).
  defp safe(fun, fallback) do
    fun.()
  rescue
    e ->
      Logger.warning("scheduler tick failed: #{Exception.message(e)}")
      fallback
  catch
    kind, reason ->
      Logger.warning("scheduler tick failed: #{kind} #{inspect(reason)}")
      fallback
  end

  defp config, do: Application.get_env(:spacestead, :scheduling, [])
  defp tick_interval_ms, do: Keyword.get(config(), :tick_interval_ms, 15_000)
  defp initial_delay_ms, do: Keyword.get(config(), :initial_delay_ms, 2_000)
end
