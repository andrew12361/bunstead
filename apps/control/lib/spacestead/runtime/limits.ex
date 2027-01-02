defmodule Spacestead.Runtime.Limits do
  @moduledoc """
  Env-configurable resource limits for app workers, surfaced honestly in
  the workspace (Logs / Security tabs).

  Resolution order per limit: `:spacestead, :runtime` config key, then
  `SPACESTEAD_*` env var (pre-rename `BUNSTEAD_*` accepted), then default.

  What is actually enforced, and how:

  - `action_timeout_ms` / `max_body_bytes` — passed to the Bun runner
    (`ACTION_TIMEOUT_MS` / `MAX_BODY_BYTES`); the runner aborts the
    action / rejects the body. This is a cooperative timeout: a handler
    stuck in synchronous CPU work cannot be preempted by the runner.
  - `max_workers` — the control plane refuses to start a new app worker
    beyond this many concurrent workers (`:worker_limit`). 0 = unlimited.
  - `max_restarts` — restart budget per worker before it is marked
    failed (capped exponential backoff between attempts).
  - `idle_timeout_ms` — worker stopped after this long without traffic.
  - `memory_mb` — when set (> 0), the worker is spawned under
    `ulimit -v` (virtual-memory cap, KB). Bun reserves large virtual
    address space, so values under ~1024 MB will likely prevent startup;
    unset (default) means no OS memory cap. There is no cgroup/RSS cap:
    this is process isolation inside one container, not a sandbox.
  - `build_timeout_ms` — Bun build / typecheck / smoke gate timeouts.
  """

  alias Spacestead.Runtime.Paths

  @specs [
    %{
      key: :action_timeout_ms,
      env: "SPACESTEAD_ACTION_TIMEOUT_MS",
      default: 30_000,
      label: "Action timeout",
      unit: "ms"
    },
    %{
      key: :max_body_bytes,
      env: "SPACESTEAD_MAX_BODY_BYTES",
      default: 1_048_576,
      label: "Max action request body",
      unit: "bytes"
    },
    %{
      key: :max_workers,
      env: "SPACESTEAD_MAX_WORKERS",
      default: 20,
      label: "Max concurrent workers (0 = unlimited)",
      unit: "workers"
    },
    %{
      key: :max_restarts,
      env: "SPACESTEAD_WORKER_MAX_RESTARTS",
      default: 5,
      label: "Worker restart budget",
      unit: "restarts"
    },
    %{
      key: :idle_timeout_ms,
      env: "SPACESTEAD_WORKER_IDLE_MS",
      default: 15 * 60 * 1000,
      label: "Worker idle timeout",
      unit: "ms"
    },
    %{
      key: :memory_mb,
      env: "SPACESTEAD_WORKER_MEMORY_MB",
      default: 0,
      label: "Worker memory cap via ulimit -v (0 = no cap)",
      unit: "MB"
    },
    %{
      key: :build_timeout_ms,
      env: "SPACESTEAD_BUILD_TIMEOUT_MS",
      default: 120_000,
      label: "Build / validation gate timeout",
      unit: "ms"
    }
  ]

  def specs, do: @specs

  @doc "All limits as `%{key => value}`."
  def all, do: Map.new(@specs, fn spec -> {spec.key, get(spec.key)} end)

  @doc "Display rows: label, value, unit, env var, and where the value came from."
  def describe do
    Enum.map(@specs, fn spec ->
      {value, source} = resolve(spec)

      %{
        key: spec.key,
        label: spec.label,
        value: value,
        unit: spec.unit,
        env: spec.env,
        source: source
      }
    end)
  end

  def get(key) do
    spec = Enum.find(@specs, &(&1.key == key)) || raise ArgumentError, "unknown limit #{key}"
    elem(resolve(spec), 0)
  end

  defp resolve(spec) do
    cond do
      Keyword.has_key?(Paths.config(), spec.key) ->
        {sanitize(Keyword.get(Paths.config(), spec.key), spec.default), :config}

      env_value(spec.env) ->
        {sanitize(env_value(spec.env), spec.default), :env}

      true ->
        {spec.default, :default}
    end
  end

  defp env_value("SPACESTEAD_" <> rest = name),
    do: System.get_env(name) || System.get_env("BUNSTEAD_" <> rest)

  defp sanitize(value, _default) when is_integer(value) and value >= 0, do: value

  defp sanitize(value, default) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, ""} when n >= 0 -> n
      _ -> default
    end
  end

  defp sanitize(_, default), do: default

  @doc "Currently running worker count (DynamicSupervisor children)."
  def running_workers do
    %{active: active} = DynamicSupervisor.count_children(Spacestead.Runtime.WorkerSupervisor)
    active
  rescue
    _ -> 0
  end

  @doc "True when starting another worker would exceed `max_workers`."
  def worker_limit_reached? do
    max = get(:max_workers)
    max > 0 and running_workers() >= max
  end

  @doc """
  Wrap a worker command with the memory cap when configured.
  Returns `{exe, args}` unchanged when `memory_mb` is 0.
  """
  def wrap_memory(exe, args) do
    case get(:memory_mb) do
      mb when mb > 0 ->
        kb = mb * 1024

        {"/bin/sh",
         [
           "-c",
           ~s(ulimit -v "$1" || exit 126; shift; exec "$@"),
           "spacestead-worker",
           Integer.to_string(kb),
           exe
         ] ++ args}

      _ ->
        {exe, args}
    end
  end
end
