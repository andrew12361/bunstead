defmodule Spacestead.Runtime.Paths do
  @moduledoc "Filesystem layout for app versions, databases, and bundled assets."

  def config, do: Application.get_env(:spacestead, :runtime, [])

  def data_dir,
    do: Keyword.get(config(), :data_dir) || Application.get_env(:spacestead, :data_dir, "/data")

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
    Keyword.get(config(), :bun_path) || env("SPACESTEAD_BUN_PATH") ||
      System.find_executable("bun") || "bun"
  end

  defp home_candidates do
    [
      env("SPACESTEAD_HOME"),
      "/opt/spacestead",
      # pre-rename install layout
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

      env(env_name(env)) ->
        env(env_name(env))

      true ->
        Enum.find_value(home_candidates(), fn home ->
          path = Path.join(home, relative)
          if File.exists?(path), do: path
        end) || Path.join(hd(home_candidates()), relative)
    end
  end

  defp env_name(:template_dir), do: "SPACESTEAD_TEMPLATE_DIR"
  defp env_name(:runner_path), do: "SPACESTEAD_RUNNER_PATH"
  defp env_name(:sdk_dir), do: "SPACESTEAD_SDK_DIR"

  # SPACESTEAD_* is current; BUNSTEAD_* (pre-rename) remains accepted.
  defp env("SPACESTEAD_" <> rest = name),
    do: System.get_env(name) || System.get_env("BUNSTEAD_" <> rest)

  def template_dir, do: template_dir("hello-dashboard")

  @doc "Bundled template/example directory for a template id."
  def template_dir(id) when is_binary(id) do
    # Ids come from the fixed catalog; still refuse anything path-like.
    if Regex.match?(~r/^[a-z0-9][a-z0-9-]*$/, id) do
      first_existing("examples/" <> id, :template_dir)
    else
      first_existing("examples/hello-dashboard", :template_dir)
    end
  end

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
