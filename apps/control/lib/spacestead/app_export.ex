defmodule Spacestead.AppExport do
  @moduledoc """
  Export one app as a ZIP archive: the current version's source tree
  plus the per-app SQLite database (`app.db`), with a small
  `spacestead-export.json` manifest. Owner-scoped (other users get
  not-found).

  Secrets are never included: app secrets and the AI provider key
  live only as ciphertext in the control database, which is not part
  of an app export. Build output (`dist/`) and worker logs are also
  excluded — source + data is the portable core (blueprint §9).
  """

  alias Spacestead.Platform
  alias Spacestead.Registry
  alias Spacestead.Runtime
  alias Spacestead.Runtime.Paths

  @max_files 2_000
  @max_total_bytes 256 * 1024 * 1024

  @doc """
  Build the export ZIP for an owned app.
  Returns `{:ok, %{filename, binary, files}}` or `{:error, reason}`
  (`:not_found | :no_version | :too_large | message`).
  """
  def export_zip(user, space_id, app_id) do
    case Registry.get_owned_app(user, space_id, app_id) do
      nil ->
        {:error, :not_found}

      {space, app} ->
        case Runtime.current_version(app) do
          nil -> {:error, :no_version}
          version -> build_zip(user, space, app, version)
        end
    end
  end

  defp build_zip(user, space, app, version) do
    source_dir = Paths.source_dir(app.id, version.version)
    source_files = collect_files(source_dir)
    db_path = Paths.db_path(app.id)
    has_db? = File.regular?(db_path)

    manifest = %{
      "format" => "spacestead-app-export-v1",
      "exported_at" => DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601(),
      "space" => %{"name" => space.name, "slug" => space.slug},
      "app" => %{
        "name" => app.name,
        "slug" => app.slug,
        "description" => app.description,
        "status" => to_string(app.status)
      },
      "version" => version.version,
      "includes" => %{"source" => true, "app_db" => has_db?, "secrets" => false},
      "note" =>
        "Source + app.db only. Secrets, build output, logs, schedules and " <>
          "builder history are not included. This archive can be re-imported " <>
          "from the ZIP import (source only; app.db is not restored)."
    }

    entries =
      Enum.map(source_files, fn {relative, path} ->
        {String.to_charlist(Path.join("source", relative)), File.read!(path)}
      end)

    entries =
      if has_db?,
        do: entries ++ [{~c"app.db", File.read!(db_path)}],
        else: entries

    entries = [{~c"spacestead-export.json", Jason.encode!(manifest, pretty: true)} | entries]

    total = Enum.reduce(entries, 0, fn {_name, binary}, acc -> acc + byte_size(binary) end)

    cond do
      length(entries) > @max_files ->
        {:error, :too_large}

      total > @max_total_bytes ->
        {:error, :too_large}

      true ->
        case :zip.create(~c"export.zip", entries, [:memory]) do
          {:ok, {_name, binary}} ->
            Platform.audit(user, app, "app.exported", %{
              version: version.version,
              files: length(entries),
              bytes: byte_size(binary),
              includes_app_db: has_db?
            })

            {:ok,
             %{
               filename: "#{app.slug}-v#{version.version}-export.zip",
               binary: binary,
               files: length(entries)
             }}

          {:error, reason} ->
            {:error, "Could not build export archive: #{inspect(reason)}"}
        end
    end
  rescue
    e -> {:error, Exception.message(e)}
  end

  # Recursive file list under `dir` as {relative, absolute}, skipping
  # symlinks so an export can never follow a link out of the app dir,
  # and skipping build/dependency trees that are not source.
  @skip_dirs ~w(node_modules dist .git)

  defp collect_files(dir) do
    if File.dir?(dir), do: walk(dir, dir), else: []
  end

  defp walk(base, dir) do
    case File.ls(dir) do
      {:ok, names} ->
        Enum.flat_map(names, fn name ->
          path = Path.join(dir, name)

          cond do
            name in @skip_dirs -> []
            match?({:ok, %File.Stat{type: :symlink}}, File.lstat(path)) -> []
            File.dir?(path) -> walk(base, path)
            File.regular?(path) -> [{Path.relative_to(path, base), path}]
            true -> []
          end
        end)

      _ ->
        []
    end
  end
end
