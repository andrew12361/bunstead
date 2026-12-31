defmodule Bunstead.Runtime.Builder do
  @moduledoc """
  Copies the bundled template into an immutable version directory and
  builds client + server with Bun. Synchronous with a timeout; failures
  mark the version failed and keep the previous deployed version serving.
  """
  alias Bunstead.Runtime.Paths

  @exclude ~w(dist .git node_modules test)

  def build_from_template(app, version) do
    source = Paths.source_dir(app.id, version.version)
    dist = Paths.dist_dir(app.id, version.version)

    with :ok <- copy_template(source),
         {:ok, log} <- run_build(source, dist) do
      {:ok,
       %{
         source_path: source,
         checksum: checksum(source),
         manifest: %{
           "template" => "hello-dashboard",
           "client" => "dist/client/index.html",
           "server" => "dist/server/actions.js",
           "actions" => ["getDashboard", "increment"]
         },
         build_log: log
       }}
    else
      {:error, message, log} -> {:error, message, log}
      {:error, message} -> {:error, message, ""}
    end
  end

  defp copy_template(source) do
    template = Paths.template_dir()

    if File.dir?(template) do
      File.rm_rf!(source)
      File.mkdir_p!(source)

      template
      |> File.ls!()
      |> Enum.reject(&(&1 in @exclude))
      |> Enum.each(fn entry ->
        File.cp_r!(Path.join(template, entry), Path.join(source, entry))
      end)

      # Share the template's installed dependencies (react/zod/SDK) via a
      # symlink instead of copying node_modules into every version.
      template_modules = Path.join(template, "node_modules")

      if File.dir?(template_modules) do
        File.ln_s!(template_modules, Path.join(source, "node_modules"))
      end

      :ok
    else
      {:error, "Template not found at #{template}"}
    end
  rescue
    e -> {:error, "Template copy failed: #{Exception.message(e)}"}
  end

  defp run_build(source, dist) do
    case Keyword.get(Paths.config(), :build_fun) do
      fun when is_function(fun, 2) -> fun.(source, dist)
      _ -> bun_build(source, dist)
    end
  end

  defp bun_build(source, dist) do
    bun = Paths.bun_path()
    timeout = Keyword.get(Paths.config(), :build_timeout_ms, 120_000)
    File.mkdir_p!(dist)

    commands = [
      [bun, "build", "./client/index.html", "--minify", "--outdir", Path.join(dist, "client")],
      [
        bun,
        "build",
        "./server/actions.ts",
        "--outdir",
        Path.join(dist, "server"),
        "--target",
        "bun",
        "--external",
        "zod"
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
          System.cmd(exe, args, cd: cd, stderr_to_stdout: true)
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
