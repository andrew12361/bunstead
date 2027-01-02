defmodule Spacestead.Runtime.Validation do
  @moduledoc """
  Pre-deploy validation gates, run after the Bun build and before a
  version is marked ready (so a failure leaves the previous version
  serving, and the builder repair loop receives the gate output):

  1. **Typecheck** — `bun <tsc> --noEmit` using the TypeScript shipped
     in the template's `node_modules` (symlinked into each version's
     source). Skipped, with a log line saying so, when TypeScript or
     `tsconfig.json` is not present (e.g. a dev checkout without
     `bun install`); never silently faked as a pass.
  2. **Smoke** — start the real Bun runner against the staged
     `dist/server/actions.js` with a throwaway temp database (never the
     app's live DB), wait for `/health`, then require `/manifest` to
     list at least one action. No action is invoked: which actions are
     read-only is not knowable, so manifest/health is the honest gate.
     The runner is killed afterwards either way.

  Both gates are injectable for tests via runtime config:
  `typecheck_fun: fn source, dist -> {:ok, log} | {:error, msg, log} end`
  and likewise `smoke_fun`. Setting `typecheck: false` / `smoke: false`
  in runtime config disables a gate explicitly (logged).
  """

  alias Spacestead.Runtime.{Env, Limits, Paths}

  @doc """
  Run gates for a staged build. `mode: :injected_only` runs only gates
  with an injected fun (used when a stub `build_fun` produced the dist,
  so real gates would be meaningless); default runs the real gates.
  """
  def validate(source, dist, mode \\ :real) do
    gates = [
      {:typecheck, Keyword.get(Paths.config(), :typecheck_fun)},
      {:smoke, Keyword.get(Paths.config(), :smoke_fun)}
    ]

    Enum.reduce_while(gates, {:ok, ""}, fn {name, fun}, {:ok, log} ->
      result =
        cond do
          is_function(fun, 2) ->
            fun.(source, dist)

          mode == :injected_only ->
            {:ok, "[#{name}] skipped (stub build, no gate injected)\n"}

          Keyword.get(Paths.config(), name, true) == false ->
            {:ok, "[#{name}] disabled by config\n"}

          name == :typecheck ->
            typecheck(source)

          name == :smoke ->
            smoke(dist)
        end

      case result do
        {:ok, gate_log} ->
          {:cont, {:ok, log <> gate_log}}

        {:error, message, gate_log} ->
          {:halt, {:error, enrich_error(name, message, gate_log), log <> gate_log}}

        {:error, message} ->
          {:halt, {:error, message, log}}
      end
    end)
  end

  # The version's error string should carry the first TS diagnostic,
  # not just "exit 2" with the detail buried in the build log.
  defp enrich_error(:typecheck, message, gate_log) do
    case first_error_line(gate_log) do
      line when is_binary(line) ->
        if Regex.match?(~r/error TS\d+/, line) and not String.contains?(message, line) do
          message <> " — " <> line
        else
          message
        end

      _ ->
        message
    end
  end

  defp enrich_error(_name, message, _gate_log), do: message

  # --- typecheck ---

  defp typecheck(source) do
    tsc = find_tsc(source)
    tsconfig = Path.join(source, "tsconfig.json")

    cond do
      is_nil(tsc) ->
        {:ok, "[typecheck] skipped: typescript not installed in template node_modules\n"}

      not File.exists?(tsconfig) ->
        {:ok, "[typecheck] skipped: no tsconfig.json in source\n"}

      true ->
        timeout = Limits.get(:build_timeout_ms)

        case run_with_timeout(
               Paths.bun_path(),
               ["--no-install", tsc, "--noEmit", "-p", "tsconfig.json"],
               source,
               timeout
             ) do
          {:ok, out} ->
            {:ok, "[typecheck] tsc --noEmit passed\n" <> out}

          {:error, message, out} ->
            # Surface the first TS error in the version's error string
            # itself, not only buried in the build log.
            detail =
              case first_error_line(out) do
                nil -> message
                line -> line <> " (" <> message <> ")"
              end

            {:error, "Typecheck failed: " <> detail, "[typecheck]\n" <> out}
        end
    end
  end

  defp find_tsc(source) do
    candidates = [
      Path.join([source, "node_modules", "typescript", "bin", "tsc"]),
      Path.join([Paths.template_dir(), "node_modules", "typescript", "bin", "tsc"])
    ]

    Enum.find(candidates, &File.exists?/1)
  end

  # --- smoke ---

  defp smoke(dist) do
    server_module = Path.join([dist, "server", "actions.js"])

    if File.exists?(server_module) do
      run_smoke(server_module)
    else
      {:error, "Smoke check failed: dist/server/actions.js missing after build",
       "[smoke] no server bundle at #{server_module}\n"}
    end
  end

  defp run_smoke(server_module) do
    port = free_port()

    tmp_db =
      Path.join(System.tmp_dir!(), "spacestead-smoke-#{System.unique_integer([:positive])}.db")

    timeout = min(Limits.get(:build_timeout_ms), 30_000)

    env = [
      {"APP_MODULE", server_module},
      {"APP_DB_PATH", tmp_db},
      {"APP_ID", "smoke-check"},
      {"HOST", "127.0.0.1"},
      {"PORT", Integer.to_string(port)},
      {"ACTION_TIMEOUT_MS", Integer.to_string(Limits.get(:action_timeout_ms))},
      {"MAX_BODY_BYTES", Integer.to_string(Limits.get(:max_body_bytes))}
    ]

    # --no-install: bundle is self-contained; no network fetches.
    {exe, args} =
      Limits.wrap_memory(Paths.bun_path(), ["--no-install", Paths.runner_path()])

    os_port =
      Port.open({:spawn_executable, exe}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: args,
        # Whitelist env: never leak control-plane secrets into the
        # smoke runner (ports extend the parent env by default).
        env: Env.port_env(env)
      ])

    try do
      deadline = System.monotonic_time(:millisecond) + timeout

      case await_manifest(port, deadline, "") do
        {:ok, actions, output} ->
          {:ok,
           "[smoke] runner healthy, manifest lists #{length(actions)} action(s): " <>
             Enum.join(actions, ", ") <> "\n" <> output}

        {:error, message, output} ->
          {:error, "Smoke check failed: " <> message, "[smoke]\n" <> output}
      end
    after
      kill_port(os_port)
      File.rm(tmp_db)
      File.rm(tmp_db <> "-wal")
      File.rm(tmp_db <> "-shm")
    end
  rescue
    e -> {:error, "Smoke check failed: #{Exception.message(e)}", "[smoke] spawn error\n"}
  end

  defp await_manifest(port, deadline, output) do
    output = drain(output)

    cond do
      System.monotonic_time(:millisecond) > deadline ->
        {:error, "runner did not become healthy in time", output}

      true ->
        case http_get(port, "/manifest") do
          {:ok, 200, body} ->
            case Jason.decode(body) do
              {:ok, %{"actions" => actions}} when is_list(actions) and actions != [] ->
                names = Enum.map(actions, & &1["name"])
                {:ok, names, output}

              {:ok, %{"actions" => []}} ->
                {:error, "manifest lists no actions (export `actions` via defineActions)", output}

              _ ->
                {:error, "manifest response was not the expected JSON", output}
            end

          {:ok, status, body} ->
            {:error, "GET /manifest returned HTTP #{status}: #{String.slice(body, 0, 300)}",
             output}

          {:error, _} ->
            Process.sleep(200)
            await_manifest(port, deadline, output)
        end
    end
  end

  # Collect runner stdout without blocking.
  defp drain(output) do
    receive do
      {_port, {:data, data}} -> drain(output <> to_string(data))
      {_port, {:exit_status, code}} -> output <> "[smoke] runner exited (#{code})\n"
    after
      0 -> String.slice(output, -4_000, 4_000)
    end
  end

  defp http_get(port, path) do
    case :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false], 1_000) do
      {:ok, socket} ->
        :gen_tcp.send(socket, "GET #{path} HTTP/1.0\r\nhost: localhost\r\n\r\n")
        result = recv_all(socket, "")
        :gen_tcp.close(socket)

        case result do
          {:ok, data} ->
            case String.split(data, "\r\n\r\n", parts: 2) do
              [head, body] ->
                status =
                  head
                  |> String.split(" ")
                  |> Enum.at(1)
                  |> Integer.parse()
                  |> elem(0)

                {:ok, status, body}

              _ ->
                {:error, :bad_response}
            end

          error ->
            error
        end

      error ->
        error
    end
  end

  defp recv_all(socket, acc) do
    case :gen_tcp.recv(socket, 0, 2_000) do
      {:ok, data} -> recv_all(socket, acc <> data)
      {:error, :closed} -> {:ok, acc}
      {:error, reason} -> if acc == "", do: {:error, reason}, else: {:ok, acc}
    end
  end

  # Best-effort terminate: `kill` may be missing (no procps in a slim
  # image -> ErlangError :enoent). Cleanup failure must never raise
  # and turn a finished smoke check into a stuck/failed deploy; the
  # port is always closed.
  defp kill_port(os_port) do
    try do
      case Port.info(os_port, :os_pid) do
        {:os_pid, pid} ->
          System.cmd("kill", ["-TERM", Integer.to_string(pid)], stderr_to_stdout: true)

        _ ->
          :ok
      end
    rescue
      _ -> :ok
    after
      try do
        Port.close(os_port)
      rescue
        _ -> :ok
      end
    end

    :ok
  end

  # First TypeScript diagnostic line, else first non-empty line.
  defp first_error_line(out) do
    lines = out |> String.split("\n") |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))

    line =
      Enum.find(lines, &Regex.match?(~r/error TS\d+/, &1)) || List.first(lines)

    line && String.slice(line, 0, 300)
  end

  defp free_port do
    {:ok, socket} = :gen_tcp.listen(0, [:binary, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(socket)
    :gen_tcp.close(socket)
    port
  end

  defp run_with_timeout(exe, args, cd, timeout) do
    task =
      Task.async(fn ->
        try do
          System.cmd(exe, args, cd: cd, stderr_to_stdout: true, env: Env.system_env())
        rescue
          e -> {Exception.message(e), 127}
        end
      end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, {out, 0}} -> {:ok, out}
      {:ok, {out, code}} -> {:error, "exit #{code}", out}
      _ -> {:error, "timed out after #{timeout}ms", ""}
    end
  end
end
