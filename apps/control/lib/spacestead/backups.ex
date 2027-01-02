defmodule Spacestead.Backups do
  @moduledoc """
  Control-database backup snapshots: the boot-time snapshots written
  by `Spacestead.BootBackup` (newest 5, before migrations) plus
  manual snapshots created from Settings → Backups. Every snapshot
  is a consistent SQLite copy made with `VACUUM INTO` (safe under
  WAL), stored beside the control database in `backups/`.

  Scope honesty: a snapshot covers the **control database only**
  (users, spaces, app registry/versions metadata, schedules, builder
  history, audit log, encrypted provider key and app secrets). It
  does not include per-app source/builds or per-app `app.db` files —
  back up the whole `/data` volume for those (docs/security.md).

  Restore is a documented manual procedure, not a one-click action:
  replacing the live control database under a running Phoenix is not
  safe, so the UI offers download + instructions instead of faking it.
  """

  alias Spacestead.Platform

  @doc "Directory holding snapshots (beside the control database)."
  def dir do
    case Spacestead.Repo.config()[:database] do
      path when is_binary(path) -> Path.join(Path.dirname(path), "backups")
      _ -> nil
    end
  end

  @doc "All snapshots, newest first: `%{name, path, bytes, modified_at, kind}`."
  def list_snapshots do
    case dir() do
      nil ->
        []

      dir ->
        case File.ls(dir) do
          {:ok, names} ->
            names
            |> Enum.filter(&snapshot_name?/1)
            |> Enum.map(&snapshot_info(dir, &1))
            |> Enum.reject(&is_nil/1)
            |> Enum.sort_by(& &1.modified_at, {:desc, DateTime})

          _ ->
            []
        end
    end
  end

  @doc """
  Create a manual snapshot now (`VACUUM INTO`). Returns
  `{:ok, snapshot}` or `{:error, reason}`. Manual snapshots are not
  pruned by the boot-time rotation.
  """
  def create_snapshot(user \\ nil) do
    database = Spacestead.Repo.config()[:database]

    cond do
      not is_binary(database) ->
        {:error, :no_database_path}

      not File.exists?(database) ->
        {:error, :no_database_file}

      true ->
        dir = dir()
        File.mkdir_p!(dir)
        stamp = Calendar.strftime(DateTime.utc_now(), "%Y%m%dT%H%M%S")
        name = "manual-#{stamp}-#{System.unique_integer([:positive])}.db"
        target = Path.join(dir, name)

        try do
          # Separate connection: VACUUM INTO cannot run inside a
          # transaction, and a fresh connection snapshots the
          # committed database (consistent under WAL).
          {:ok, db} = Exqlite.Sqlite3.open(database)
          escaped = String.replace(target, "'", "''")
          :ok = Exqlite.Sqlite3.execute(db, "VACUUM INTO '#{escaped}'")
          Exqlite.Sqlite3.close(db)
          snapshot = snapshot_info(dir, name)
          Platform.audit(user, nil, "backup.created", %{name: name, bytes: snapshot.bytes})
          {:ok, snapshot}
        rescue
          e -> {:error, Exception.message(e)}
        end
    end
  end

  @doc """
  Resolve a snapshot name to a downloadable path. Only plain
  snapshot filenames inside the backups directory resolve — no
  traversal, no arbitrary files.
  """
  def snapshot_path(name) when is_binary(name) do
    with dir when is_binary(dir) <- dir(),
         true <- snapshot_name?(name),
         path = Path.join(dir, name),
         true <- File.regular?(path) do
      {:ok, path}
    else
      _ -> {:error, :not_found}
    end
  end

  def snapshot_path(_), do: {:error, :not_found}

  # Boot snapshots: spacestead-<stamp>-<n>.db (and pre-rename bunstead-…);
  # manual: manual-<stamp>-<n>.db. Anything else is not ours to serve.
  defp snapshot_name?(name) do
    Regex.match?(~r/\A(spacestead|bunstead|manual)-[A-Za-z0-9._-]+\.db\z/, name) and
      not String.contains?(name, "..")
  end

  defp snapshot_info(dir, name) do
    path = Path.join(dir, name)

    case File.stat(path, time: :posix) do
      {:ok, stat} ->
        %{
          name: name,
          path: path,
          bytes: stat.size,
          modified_at: DateTime.from_unix!(stat.mtime),
          kind: if(String.starts_with?(name, "manual-"), do: :manual, else: :boot)
        }

      _ ->
        nil
    end
  end
end
