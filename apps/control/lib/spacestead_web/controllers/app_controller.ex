defmodule SpacesteadWeb.AppController do
  use SpacesteadWeb, :controller
  alias Spacestead.{Builder, Registry, Runtime, Scheduling, Spaces}

  def index(conn, %{"space_id" => space_id}) do
    case Spaces.get_owned_space(conn.assigns.current_user, space_id) do
      nil -> not_found(conn)
      space -> render(conn, :index, space: space, apps: Registry.list_apps(space))
    end
  end

  def new(conn, %{"space_id" => space_id}) do
    case Spaces.get_owned_space(conn.assigns.current_user, space_id) do
      nil -> not_found(conn)
      space -> render(conn, :new, space: space, changeset: Registry.change_app(), params: %{})
    end
  end

  def create(conn, %{"space_id" => space_id, "app" => params}) do
    case Registry.create_app(conn.assigns.current_user, space_id, params) do
      {:ok, app} ->
        conn
        |> put_flash(:info, "App registered.")
        |> redirect(to: ~p"/spaces/#{space_id}/apps/#{app.id}")

      {:error, :not_found} ->
        not_found(conn)

      {:error, changeset} ->
        space = Spaces.get_owned_space(conn.assigns.current_user, space_id)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:new, space: space, changeset: changeset, params: params)
    end
  end

  def show(conn, %{"space_id" => space_id, "id" => id} = params) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {space, app} ->
        version = Runtime.current_version(app)
        tab = params["tab"] || "preview"

        render(conn, :show,
          space: space,
          app: app,
          tab: tab,
          version: version,
          versions: Runtime.list_versions(app),
          worker_status: Runtime.worker_status(app),
          logs: Runtime.worker_logs(app),
          files: Runtime.source_files(app, version),
          file: params["file"],
          file_content: file_content(app, version, params["file"]),
          tables: Runtime.data_tables(app),
          builder_messages: Builder.list_messages(app),
          builder_runs: Builder.list_runs(app),
          builder_run: Builder.latest_run(app),
          schedules: Scheduling.list_schedules_for_app(app),
          schedule_runs: Scheduling.list_runs_for_app(app),
          ai_configured: Builder.configured?(),
          ai_model: Builder.config().model
        )
    end
  end

  defp file_content(_app, nil, _file), do: nil
  defp file_content(_app, _version, nil), do: nil

  defp file_content(app, version, file) do
    case Runtime.read_source(app, version, file) do
      {:ok, content} -> content
      _ -> nil
    end
  end

  def deploy(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {_space, app} ->
        case Runtime.deploy_template(app) do
          {:ok, _app, version} ->
            conn
            |> put_flash(:info, "Deployed template as v#{version.version}.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}?tab=preview")

          {:error, version} ->
            conn
            |> put_flash(:error, "Build failed: #{version.error}")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}?tab=versions")
        end
    end
  end

  def deploy_version(conn, %{"space_id" => space_id, "id" => id, "version_id" => version_id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {_space, app} ->
        version = Enum.find(Runtime.list_versions(app), &(&1.id == version_id))

        case version && Runtime.deploy_version(app, version) do
          {:ok, _app, version} ->
            conn
            |> put_flash(:info, "Now serving v#{version.version}.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}?tab=versions")

          _ ->
            conn
            |> put_flash(:error, "That version cannot be deployed.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}?tab=versions")
        end
    end
  end

  def edit(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {space, app} ->
        render(conn, :edit,
          space: space,
          app: app,
          changeset: Registry.change_app(app),
          params: %{}
        )
    end
  end

  def update(conn, %{"space_id" => space_id, "id" => id, "app" => params}) do
    case Registry.update_app(conn.assigns.current_user, space_id, id, params) do
      {:ok, app} ->
        conn
        |> put_flash(:info, "App updated.")
        |> redirect(to: ~p"/spaces/#{space_id}/apps/#{app.id}")

      {:error, :not_found} ->
        not_found(conn)

      {:error, changeset} ->
        {space, app} = Registry.get_owned_app(conn.assigns.current_user, space_id, id)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:edit, space: space, app: app, changeset: changeset, params: params)
    end
  end

  def delete(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.delete_app(conn.assigns.current_user, space_id, id) do
      {:ok, _} ->
        conn |> put_flash(:info, "App deleted.") |> redirect(to: ~p"/spaces/#{space_id}")

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")
end
