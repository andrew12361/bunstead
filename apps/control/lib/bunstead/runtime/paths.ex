defmodule Bunstead.Runtime.Paths do
  @moduledoc "Filesystem layout for app versions, databases, and bundled assets."

  def config, do: Application.get_env(:bunstead, :runtime, [])

  def data_dir,
    do: Keyword.get(config(), :data_dir) || Application.get_env(:bunstead, :data_dir, "/data")

  def app_dir(app_id), do: Path.join([data_dir(), "apps", app_id])
  def versions_dir(app_id), do: Path.join(app_dir(app_id), "versions")

  def version_dir(app_id, version),
    do: Path.join(versions_dir(app_id), Integer.to_string(version))

  def source_dir(app_id, version), do: Path.join(version_dir(app_id, version), "source")
  def dist_dir(app_id, version), do: Path.join(version_dir(app_id, version), "dist")
  def client_dir(app_id, version), do: Path.join(dist_dir(app_id, version), "client")

  def server_module(app_id, version),
    do: Path.join([dist_dir(app_id, version), "server", "actions.js"])

  def db_path(app_id), do: Path.join(app_dir(app_id), "app.db")
  def log_path(app_id), do: Path.join([app_dir(app_id), "logs", "worker.log"])

  def bun_path do
    Keyword.get(config(), :bun_path) || System.get_env("BUNSTEAD_BUN_PATH") ||
      System.find_executable("bun") || "bun"
  end

  defp home_candidates do
    [
      System.get_env("BUNSTEAD_HOME"),
      "/opt/bunstead",
      # dev: apps/control -> repo root
      Path.expand("../../../..", __DIR__),
      File.cwd!() |> Path.join("../..") |> Path.expand()
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp first_existing(relative, env) do
    cond do
      Keyword.get(config(), env) ->
        Keyword.get(config(), env)

      System.get_env(env_name(env)) ->
        System.get_env(env_name(env))

      true ->
        Enum.find_value(home_candidates(), fn home ->
          path = Path.join(home, relative)
          if File.exists?(path), do: path
        end) || Path.join(hd(home_candidates()), relative)
    end
  end

  defp env_name(:template_dir), do: "BUNSTEAD_TEMPLATE_DIR"
  defp env_name(:runner_path), do: "BUNSTEAD_RUNNER_PATH"
  defp env_name(:sdk_dir), do: "BUNSTEAD_SDK_DIR"

  def template_dir, do: first_existing("examples/hello-dashboard", :template_dir)
  def sdk_dir, do: first_existing("packages/app-sdk", :sdk_dir)

  def runner_path do
    dist = first_existing("packages/runner/dist/cli.js", :runner_path)

    if File.exists?(dist),
      do: dist,
      else: first_existing("packages/runner/src/cli.ts", :runner_path)
  end

  @doc "Resolve `relative` inside `base`, rejecting traversal. Returns nil if unsafe."
  def safe_join(base, relative) do
    base = Path.expand(base)
    target = Path.expand(Path.join(base, relative))
    if target == base or String.starts_with?(target, base <> "/"), do: target
  end
end
