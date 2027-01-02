defmodule Spacestead.Runtime.Worker do
  @moduledoc """
  One supervised Bun runner process per running app. Started on demand,
  health-checked over loopback HTTP, restarted with capped backoff on
  crash, stopped after an idle timeout. Logs kept in a ring buffer and
  appended to apps/<id>/logs/worker.log.

  Isolation honesty: this is process isolation inside one container, not
  a sandbox. Generated code can reach the filesystem/network available to
  the container user (see docs/security.md).
  """
  use GenServer
  alias Spacestead.Runtime.{Env, Limits, Paths}
  @max_log_lines 200

  def child_spec(arg) do
    %{id: {__MODULE__, arg.app.id}, start: {__MODULE__, :start_link, [arg]}, restart: :temporary}
  end

  def start_link(arg) do
    GenServer.start_link(__MODULE__, arg, name: via(arg.app.id))
  end

  def via(app_id), do: {:via, Registry, {Spacestead.Runtime.Registry, app_id}}

  def ensure_started(app, version, retries \\ 2) do
    case Registry.lookup(Spacestead.Runtime.Registry, app.id) do
      [{pid, _}] ->
        GenServer.call(pid, {:ensure_version, version}, 30_000)

      [] ->
        if Limits.worker_limit_reached?() do
          {:error, :worker_limit}
        else
          start_worker(app, version)
        end
    end
  catch
    # Worker died between registry lookup and call (e.g. restart race).
    :exit, _ when retries > 0 ->
      Process.sleep(50)
      ensure_started(app, version, retries - 1)
  end

  defp start_worker(app, version) do
    case DynamicSupervisor.start_child(
           Spacestead.Runtime.WorkerSupervisor,
           {__MODULE__, %{app: app, version: version}}
         ) do
      {:ok, pid} -> GenServer.call(pid, :await_ready, 30_000)
      {:error, {:already_started, pid}} -> GenServer.call(pid, {:ensure_version, version}, 30_000)
      other -> other
    end
  end

  def status(app_id) do
    case Registry.lookup(Spacestead.Runtime.Registry, app_id) do
      [{pid, _}] -> GenServer.call(pid, :status)
      [] -> :stopped
    end
  catch
    :exit, _ -> :stopped
  end

  @doc "Status + restart-budget usage for the workspace Logs/Security tabs."
  def info(app_id) do
    case Registry.lookup(Spacestead.Runtime.Registry, app_id) do
      [{pid, _}] ->
        GenServer.call(pid, :info)

      [] ->
        %{status: :stopped, restarts: 0, max_restarts: Limits.get(:max_restarts), version: nil}
    end
  catch
    :exit, _ ->
      %{status: :stopped, restarts: 0, max_restarts: Limits.get(:max_restarts), version: nil}
  end

  def logs(app_id) do
    case Registry.lookup(Spacestead.Runtime.Registry, app_id) do
      [{pid, _}] -> GenServer.call(pid, :logs)
      [] -> file_logs(app_id)
    end
  catch
    :exit, _ -> file_logs(app_id)
  end

  def stop(app_id) do
    case Registry.lookup(Spacestead.Runtime.Registry, app_id) do
      [{pid, _}] -> DynamicSupervisor.terminate_child(Spacestead.Runtime.WorkerSupervisor, pid)
      [] -> :ok
    end
  end

  def restart(app, version) do
    stop(app.id)
    ensure_started(app, version)
  end

  def touch(app_id) do
    case Registry.lookup(Spacestead.Runtime.Registry, app_id) do
      [{pid, _}] -> GenServer.cast(pid, :touch)
      [] -> :ok
    end
  end

  defp file_logs(app_id) do
    case File.read(Paths.log_path(app_id)) do
      {:ok, content} -> content |> String.split("\n", trim: true) |> Enum.take(-@max_log_lines)
      _ -> []
    end
  end

  # --- GenServer ---

  @impl true
  def init(%{app: app, version: version}) do
    state = %{
      app: app,
      version: version,
      port: nil,
      os_port: nil,
      status: :starting,
      restarts: 0,
      logs: [],
      waiters: [],
      idle_timer: nil
    }

    {:ok, state, {:continue, :spawn}}
  end

  @impl true
  def handle_continue(:spawn, state), do: {:noreply, spawn_runner(state)}

  @impl true
  def handle_call(:await_ready, from, state) do
    if state.status == :running do
      {:reply, {:ok, state.port}, touch_idle(state)}
    else
      {:noreply, %{state | waiters: [from | state.waiters]}}
    end
  end

  def handle_call({:ensure_version, version}, from, state) do
    if version.id == state.version.id do
      handle_call(:await_ready, from, state)
    else
      state = kill_runner(state)

      {:noreply,
       spawn_runner(%{state | version: version, restarts: 0, waiters: [from | state.waiters]})}
    end
  end

  def handle_call(:status, _from, state), do: {:reply, state.status, state}

  def handle_call(:info, _from, state) do
    info = %{
      status: state.status,
      restarts: state.restarts,
      max_restarts: Limits.get(:max_restarts),
      version: state.version && state.version.version
    }

    {:reply, info, state}
  end

  def handle_call(:logs, _from, state), do: {:reply, Enum.reverse(state.logs), state}
  def handle_call(:port, _from, state), do: {:reply, state.port, state}

  @impl true
  def handle_cast(:touch, state), do: {:noreply, touch_idle(state)}

  @impl true
  def handle_info({port, {:data, data}}, %{os_port: port} = state) do
    lines = data |> to_string() |> String.split("\n", trim: true)
    {:noreply, Enum.reduce(lines, state, &add_log(&2, &1))}
  end

  def handle_info({port, {:exit_status, code}}, %{os_port: port} = state) do
    state = add_log(state, "[worker] runner exited (#{code})")

    if state.restarts < Limits.get(:max_restarts) do
      backoff = min(30_000, 500 * Integer.pow(2, state.restarts))
      Process.send_after(self(), :respawn, backoff)
      {:noreply, %{state | status: :restarting, os_port: nil, restarts: state.restarts + 1}}
    else
      state = %{state | status: :failed, os_port: nil}
      reply_waiters(state, {:error, :worker_failed})
      {:noreply, %{state | waiters: []}}
    end
  end

  def handle_info(:respawn, state), do: {:noreply, spawn_runner(state)}
  def handle_info(:health, state), do: {:noreply, check_health(state)}

  def handle_info(:idle_stop, state) do
    add_log(state, "[worker] idle timeout — stopping")
    {:stop, :normal, kill_runner(state)}
  end

  def handle_info(_, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state), do: kill_runner(state)

  # --- internals ---

  defp spawn_runner(state) do
    port = free_port()
    {exe, args, env} = command(state, port)
    File.mkdir_p!(Path.dirname(Paths.db_path(state.app.id)))
    File.mkdir_p!(Path.dirname(Paths.log_path(state.app.id)))

    os_port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: args,
        # Whitelist env: ports extend the parent env by default, which
        # would leak SECRET_KEY_BASE / the AI key to generated code.
        env: Env.port_env(env)
      ])

    state = %{state | port: port, os_port: os_port, status: :starting}
    state = add_log(state, "[worker] starting v#{state.version.version} on 127.0.0.1:#{port}")
    Process.send_after(self(), :health, 150)
    state
  rescue
    e ->
      state = add_log(state, "[worker] spawn failed: #{Exception.message(e)}")
      reply_waiters(state, {:error, :spawn_failed})
      %{state | status: :failed, waiters: []}
  end

  defp command(state, port) do
    # Resource limits the runner enforces (see Runtime.Limits), plus
    # this app's own secrets. Env.port_env/1 whitelists the rest.
    limits_env = [
      {"ACTION_TIMEOUT_MS", Integer.to_string(Limits.get(:action_timeout_ms))},
      {"MAX_BODY_BYTES", Integer.to_string(Limits.get(:max_body_bytes))}
    ]

    secrets_env = Spacestead.Secrets.worker_env(state.app.id)

    {exe, args, env} =
      case Keyword.get(Paths.config(), :worker_command) do
        {exe, args} ->
          {exe, args, [{"PORT", Integer.to_string(port)}] ++ limits_env ++ secrets_env}

        _ ->
          env =
            [
              {"APP_MODULE", Paths.server_module(state.app.id, state.version.version)},
              {"APP_DB_PATH", Paths.db_path(state.app.id)},
              {"APP_ID", state.app.id},
              {"HOST", "127.0.0.1"},
              {"PORT", Integer.to_string(port)}
            ] ++ limits_env ++ secrets_env

          # --no-install: the bundle is self-contained (zod included);
          # never let Bun fetch packages from the network at runtime.
          {Paths.bun_path(), ["--no-install", Paths.runner_path()], env}
      end

    {exe, args} = Limits.wrap_memory(exe, args)
    {exe, args, env}
  end

  defp check_health(state) do
    cond do
      state.status == :running ->
        state

      Keyword.get(Paths.config(), :health_check, true) == false ->
        mark_running(state)

      http_ok?(state.port, "/health") ->
        mark_running(state)

      true ->
        Process.send_after(self(), :health, 250)
        state
    end
  end

  defp mark_running(state) do
    state = %{state | status: :running, restarts: 0}
    state = add_log(state, "[worker] healthy")
    reply_waiters(state, {:ok, state.port})
    touch_idle(%{state | waiters: []})
  end

  defp reply_waiters(state, reply),
    do: Enum.each(state.waiters, &GenServer.reply(&1, reply))

  defp touch_idle(state) do
    if state.idle_timer, do: Process.cancel_timer(state.idle_timer)
    idle = Limits.get(:idle_timeout_ms)
    %{state | idle_timer: Process.send_after(self(), :idle_stop, idle)}
  end

  # Best-effort terminate: `kill` may be missing (no procps in a slim
  # image -> ErlangError :enoent) and the port may already be closed.
  # Neither may raise out of terminate/idle-stop, and the port is
  # always closed.
  defp kill_runner(state) do
    if state.os_port do
      try do
        case Port.info(state.os_port, :os_pid) do
          {:os_pid, pid} ->
            System.cmd("kill", ["-TERM", Integer.to_string(pid)], stderr_to_stdout: true)

          _ ->
            :ok
        end
      rescue
        _ -> :ok
      after
        close_port(state.os_port)
      end
    end

    %{state | os_port: nil, status: :stopped}
  rescue
    _ -> %{state | os_port: nil, status: :stopped}
  end

  defp close_port(port) do
    Port.close(port)
  rescue
    _ -> :ok
  end

  defp add_log(state, line) do
    File.mkdir_p!(Path.dirname(Paths.log_path(state.app.id)))
    File.write(Paths.log_path(state.app.id), line <> "\n", [:append])
    %{state | logs: Enum.take([line | state.logs], @max_log_lines)}
  rescue
    _ -> %{state | logs: Enum.take([line | state.logs], @max_log_lines)}
  end

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  def http_ok?(port, path) do
    case :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false], 1_000) do
      {:ok, socket} ->
        :gen_tcp.send(socket, "GET #{path} HTTP/1.0\r\nhost: localhost\r\n\r\n")

        result =
          case :gen_tcp.recv(socket, 0, 1_000) do
            {:ok, data} -> String.contains?(data, " 200")
            _ -> false
          end

        :gen_tcp.close(socket)
        result

      _ ->
        false
    end
  end
end
