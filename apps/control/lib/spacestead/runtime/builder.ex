defmodule Spacestead.Runtime.Builder do
  @moduledoc """
  Copies the bundled template into an immutable version directory and
  builds client + server with Bun. Synchronous with a timeout; failures
  mark the version failed and keep the previous deployed version serving.
  """
  alias Spacestead.Runtime.{Env, Limits, Paths, Validation}

  @exclude ~w(dist .git node_modules test preview.jpg preview.jpg.b64)

  def build_from_template(app, version, template_id \\ "hello-dashboard") do
    source = Paths.source_dir(app.id, version.version)
    dist = Paths.dist_dir(app.id, version.version)
    template_dir = Paths.template_dir(template_id)

    with :ok <- copy_tree(template_dir, source),
         {:ok, log} <- run_build(source, dist) do
      {:ok,
       %{
         source_path: source,
         checksum: checksum(source),
         manifest: %{
           "template" => template_id,
           "client" => "dist/client/index.html",
           "server" => "dist/server/actions.js"
         },
         build_log: log
       }}
    else
      {:error, message, log} -> {:error, message, log}
      {:error, message} -> {:error, message, ""}
    end
  end

  @doc """
  Stage 4: build a version from generated files over a base source tree
  (current version source, or the template for a new app). Files were
  already validated by Spacestead.Builder.GeneratedFiles; safe_join is
  re-checked here as defense in depth.
  """
  def build_from_files(app, version, base_source, files, manifest_extra \\ %{}) do
    source = Paths.source_dir(app.id, version.version)
    dist = Paths.dist_dir(app.id, version.version)

    with :ok <- copy_tree(base_source, source),
         :ok <- write_files(source, files),
         {:ok, log} <- run_build(source, dist) do
      {:ok,
       %{
         source_path: source,
         checksum: checksum(source),
         manifest:
           Map.merge(
             %{
               "generated" => true,
               "client" => "dist/client/index.html",
               "server" => "dist/server/actions.js"
             },
             manifest_extra
           ),
         build_log: log
       }}
    else
      {:error, message, log} -> {:error, message, log}
      {:error, message} -> {:error, message, ""}
    end
  end

  defp write_files(source, files) do
    Enum.reduce_while(files, :ok, fn %{path: path, content: content}, :ok ->
      case Paths.safe_join(source, path) do
        nil ->
          {:halt, {:error, "Unsafe generated path: #{path}"}}

        target ->
          File.mkdir_p!(Path.dirname(target))
          File.write!(target, content)
          {:cont, :ok}
      end
    end)
  rescue
    e -> {:error, "Writing generated files failed: #{Exception.message(e)}"}
  end

  defp copy_tree(from, source) do
    if File.dir?(from) do
      File.rm_rf!(source)
      File.mkdir_p!(source)

      from
      |> File.ls!()
      |> Enum.reject(&(&1 in @exclude))
      |> Enum.each(fn entry ->
        File.cp_r!(Path.join(from, entry), Path.join(source, entry))
      end)

      # Share the template's installed dependencies (react/zod/SDK) via a
      # symlink instead of copying node_modules into every version.
      template_modules =
        [Path.join(from, "node_modules"), Path.join(Paths.template_dir(), "node_modules")]
        |> Enum.find(&File.dir?/1)

      if template_modules &&
           not File.exists?(Path.join(source, "node_modules")) do
        File.ln_s!(template_modules, Path.join(source, "node_modules"))
      end

      :ok
    else
      {:error, "Base source not found at #{from}"}
    end
  rescue
    e -> {:error, "Source copy failed: #{Exception.message(e)}"}
  end

  # Build, then run the typecheck + smoke validation gates before the
  # version can be marked ready. With an injected stub `build_fun`
  # (tests) only explicitly injected gates run — the stub dist is not a
  # real bundle, so real gates would be meaningless; that is logged.
  defp run_build(source, dist) do
    {result, mode} =
      case Keyword.get(Paths.config(), :build_fun) do
        fun when is_function(fun, 2) -> {fun.(source, dist), :injected_only}
        _ -> {bun_build(source, dist), :real}
      end

    with {:ok, log} <- result,
         {:ok, gate_log} <- Validation.validate(source, dist, mode) do
      {:ok, log <> gate_log}
    else
      {:error, message, log} -> {:error, message, log}
      {:error, message} -> {:error, message, ""}
    end
  end

  defp bun_build(source, dist) do
    bun = Paths.bun_path()
    timeout = Limits.get(:build_timeout_ms)
    File.mkdir_p!(dist)

    commands = [
      [bun, "build", "./client/index.html", "--minify", "--outdir", Path.join(dist, "client")],
      # No --external: the bundle lands in /data/.../dist/server with
      # no node_modules ancestor, and the worker spawns Bun with
      # --no-install, so zod (and the SDK) must be bundled in.
      [
        bun,
        "build",
        "./server/actions.ts",
        "--outdir",
        Path.join(dist, "server"),
        "--target",
        "bun"
      ]
    ]

    Enum.reduce_while(commands, {:ok, ""}, fn [exe | args], {:ok, log} ->
      case run_with_timeout(exe, args, source, timeout) do
        {:ok, out} -> {:cont, {:ok, log <> out}}
        {:error, message, out} -> {:halt, {:error, message, log <> out}}
      end
    end)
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
      {:ok, {out, code}} -> {:error, "Build failed (exit #{code})", out}
      _ -> {:error, "Build timed out after #{timeout}ms", ""}
    end
  end

  def checksum(source) do
    source
    |> list_files()
    |> Enum.sort()
    |> Enum.reduce(:crypto.hash_init(:sha256), fn rel, acc ->
      :crypto.hash_update(acc, rel <> File.read!(Path.join(source, rel)))
    end)
    |> :crypto.hash_final()
    |> Base.encode16(case: :lower)
  end

  def list_files(dir, prefix \\ "") do
    case File.ls(dir) do
      {:ok, entries} ->
        Enum.flat_map(entries, fn entry ->
          path = Path.join(dir, entry)
          rel = if prefix == "", do: entry, else: prefix <> "/" <> entry

          cond do
            entry in ["node_modules", "dist"] -> []
            File.dir?(path) and not symlink?(path) -> list_files(path, rel)
            File.regular?(path) -> [rel]
            true -> []
          end
        end)

      _ ->
        []
    end
  end

  defp symlink?(path), do: match?({:ok, %File.Stat{type: :symlink}}, File.lstat(path))
end
