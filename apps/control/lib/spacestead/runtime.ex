defmodule Spacestead.Runtime do
  @moduledoc "Stage 3 runtime context: versions, deploy/rollback, worker access."
  import Ecto.Query
  alias Spacestead.Registry.{App, AppVersion}
  alias Spacestead.Repo
  alias Spacestead.Runtime.{Builder, Paths, Worker}

  def list_versions(app),
    do: Repo.all(from v in AppVersion, where: v.app_id == ^app.id, order_by: [desc: v.version])

  def current_version(%App{current_version_id: nil}), do: nil
  def current_version(%App{current_version_id: id}), do: Repo.get(AppVersion, id)

  @doc "Build a new version from the bundled template and deploy it."
  def deploy_template(app) do
    next =
      (Repo.one(from v in AppVersion, where: v.app_id == ^app.id, select: max(v.version)) || 0) +
        1

    {:ok, version} =
      %AppVersion{app_id: app.id}
      |> AppVersion.changeset(%{version: next, status: :building})
      |> Repo.insert()

    case Builder.build_from_template(app, version) do
      {:ok, attrs} ->
        {:ok, version} =
          version
          |> AppVersion.changeset(Map.merge(attrs, %{status: :ready}))
          |> Repo.update()

        deploy_version(app, version)

      {:error, message, log} ->
        {:ok, version} =
          version
          |> AppVersion.changeset(%{status: :failed, error: message, build_log: log})
          |> Repo.update()

        {:error, version}
    end
  end

  @doc """
  Stage 4: create a version from generated files over the current
  version (or template). Deploys on success unless deploy: false
  (confirm-before-deploy), leaving a ready version.
  """
  def create_generated_version(app, files, opts \\ []) do
    base_version = current_version(app)

    base_source =
      if base_version,
        do: Paths.source_dir(app.id, base_version.version),
        else: Paths.template_dir()

    next =
      (Repo.one(from v in AppVersion, where: v.app_id == ^app.id, select: max(v.version)) || 0) +
        1

    {:ok, version} =
      %AppVersion{app_id: app.id}
      |> AppVersion.changeset(%{version: next, status: :building})
      |> Repo.insert()

    manifest = %{"builder_run_id" => opts[:builder_run_id], "summary" => opts[:summary]}

    case Builder.build_from_files(app, version, base_source, files, manifest) do
      {:ok, attrs} ->
        {:ok, version} =
          version
          |> AppVersion.changeset(Map.merge(attrs, %{status: :ready}))
          |> Repo.update()

        if Keyword.get(opts, :deploy, true) do
          deploy_version(app, version)
        else
          {:ok, app, version}
        end

      {:error, message, log} ->
        {:ok, version} =
          version
          |> AppVersion.changeset(%{status: :failed, error: message, build_log: log})
          |> Repo.update()

        {:error, version}
    end
  end

  @doc "Point the app at a ready/deployed version (deploy or rollback) and restart its worker."
  def deploy_version(app, %AppVersion{status: status} = version)
      when status in [:ready, :deployed] do
    Repo.transaction(fn ->
      from(v in AppVersion, where: v.app_id == ^app.id and v.status == :deployed)
      |> Repo.update_all(set: [status: :ready])

      {:ok, version} =
        version |> AppVersion.changeset(%{status: :deployed}) |> Repo.update()

      {:ok, app} =
        app
        |> Ecto.Changeset.change(%{
          current_version_id: version.id,
          current_version: "v#{version.version}",
          status: :deployed
        })
        |> Repo.update()

      {app, version}
    end)
    |> case do
      {:ok, {app, version}} ->
        Worker.restart(app, version)
        {:ok, app, version}

      other ->
        other
    end
  end

  def deploy_version(_app, version), do: {:error, version}

  @doc "Ensure the worker for the current version is running; returns {:ok, port}."
  def ensure_worker(app) do
    case current_version(app) do
      nil -> {:error, :not_deployed}
      version -> Worker.ensure_started(app, version)
    end
  end

  def worker_status(app), do: Worker.status(app.id)
  def worker_logs(app), do: Worker.logs(app.id)

  @doc "Read-only per-app SQLite table list with row counts."
  def data_tables(app) do
    path = Paths.db_path(app.id)

    if File.exists?(path) do
      with {:ok, db} <- Exqlite.Sqlite3.open(path, mode: :readonly),
           {:ok, stmt} <-
             Exqlite.Sqlite3.prepare(
               db,
               "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
             ),
           {:ok, rows} <- Exqlite.Sqlite3.fetch_all(db, stmt) do
        tables =
          Enum.map(rows, fn [name] ->
            count =
              with {:ok, s} <-
                     Exqlite.Sqlite3.prepare(db, ~s|SELECT COUNT(*) FROM "#{name}"|),
                   {:ok, [[n]]} <- Exqlite.Sqlite3.fetch_all(db, s),
                   do: n,
                   else: (_ -> nil)

            %{name: name, rows: count}
          end)

        Exqlite.Sqlite3.close(db)
        tables
      else
        _ -> []
      end
    else
      []
    end
  rescue
    _ -> []
  end

  @doc "Source files of a version (read-only Code tab)."
  def source_files(app, version) do
    if version,
      do: Builder.list_files(Paths.source_dir(app.id, version.version)) |> Enum.sort(),
      else: []
  end

  def read_source(app, version, relative) do
    base = Paths.source_dir(app.id, version.version)

    with path when is_binary(path) <- Paths.safe_join(base, relative),
         true <- File.regular?(path),
         {:ok, content} <- File.read(path) do
      {:ok, String.slice(content, 0, 100_000)}
    else
      _ -> {:error, :not_found}
    end
  end
end
