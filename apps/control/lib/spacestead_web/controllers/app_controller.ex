defmodule SpacesteadWeb.AppController do
  use SpacesteadWeb, :controller
  alias Spacestead.{Builder, Platform, Registry, Runtime, Scheduling, Spaces, Workspace}
  alias Spacestead.Runtime.Limits
  alias Spacestead.Workspace.{DataBrowser, Import, SecurityScan}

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
      nil -> not_found(conn)
      {space, app} -> render_show(conn, space, app, params)
    end
  end

  # One place building every workspace assign, so error re-renders
  # (code save validation) show the same tabs as a normal GET.
  defp render_show(conn, space, app, params, overrides \\ %{}) do
    version = Runtime.current_version(app)
    base_version = Runtime.base_version(app)
    tab = params["tab"] || "preview"
    tables = Runtime.data_tables(app)
    data_table = params["table"] || (List.first(tables) && List.first(tables).name)

    data_page =
      if tab == "data" and data_table do
        case DataBrowser.rows(app, data_table, params["limit"], params["offset"]) do
          {:ok, page} -> page
          _ -> nil
        end
      end

    assigns =
      Map.merge(
        %{
          space: space,
          app: app,
          tab: tab,
          version: version,
          base_version: base_version,
          versions: Runtime.list_versions(app),
          worker_status: Runtime.worker_status(app),
          worker_info: Runtime.worker_info(app),
          limits: Limits.describe(),
          running_workers: Limits.running_workers(),
          logs: Runtime.worker_logs(app),
          files: Runtime.source_files(app, base_version),
          file: params["file"],
          file_content: file_content(app, base_version, params["file"]),
          edit_error: nil,
          tables: tables,
          data_table: data_table,
          data_page: data_page,
          scan: if(tab == "security", do: SecurityScan.scan_app(app, base_version)),
          builder_messages: Builder.list_messages(app),
          builder_runs: Builder.list_runs(app),
          builder_run: Builder.latest_run(app),
          schedules: Scheduling.list_schedules_for_app(app),
          schedule_runs: Scheduling.list_runs_for_app(app),
          ai_configured: Builder.configured?(),
          ai_model: Builder.config().model
        },
        overrides
      )

    render(conn, :show, Map.to_list(assigns))
  end

  defp file_content(_app, _version, nil), do: nil

  defp file_content(app, version, file) do
    case Runtime.read_source(app, version, file) do
      {:ok, content} -> content
      _ -> nil
    end
  end

  @doc "Hand-edit one source file into a new deployed version (Code tab)."
  def save_code(conn, %{"space_id" => space_id, "id" => id, "file" => file_params}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {space, app} ->
        path = file_params["path"] || ""
        content = file_params["content"] || ""

        case Workspace.save_code_file(app, path, content, file_params["summary"]) do
          {:ok, _app, version, diff, scan} ->
            conn
            |> put_flash(
              :info,
              "Saved #{path} as v#{version.version} and deployed. #{diff.summary}. " <>
                SecurityScan.summary(scan) <> "."
            )
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}?tab=code&file=#{path}")

          {:error, :validation, message} ->
            conn
            |> put_status(:unprocessable_entity)
            |> render_show(space, app, %{"tab" => "code", "file" => path}, %{
              edit_error: message,
              file_content: content
            })

          {:error, :build, version} ->
            # Re-render the editor with the submitted content so the
            # edit is not lost; previous version keeps serving.
            conn
            |> put_status(:unprocessable_entity)
            |> render_show(space, app, %{"tab" => "code", "file" => path}, %{
              edit_error:
                "Build/validation failed for v#{version.version}: #{version.error}. " <>
                  "The previous version keeps serving; see Versions for the full log.",
              file_content: content
            })
        end
    end
  end

  @doc "ZIP import form for a space."
  def import_form(conn, %{"space_id" => space_id}) do
    case Spaces.get_owned_space(conn.assigns.current_user, space_id) do
      nil -> not_found(conn)
      space -> render(conn, :import_form, space: space, error: nil, name: "")
    end
  end

  def import_app(conn, %{"space_id" => space_id, "import" => params}) do
    user = conn.assigns.current_user

    case Spaces.get_owned_space(user, space_id) do
      nil ->
        not_found(conn)

      space ->
        upload = params["zip"]
        name = params["name"] || ""

        cond do
          not match?(%Plug.Upload{}, upload) ->
            import_error(conn, space, name, "Choose a ZIP file to import.")

          String.trim(name) == "" ->
            import_error(conn, space, name, "Give the imported app a name.")

          true ->
            case Import.import_zip(user, space_id, name, upload.path) do
              {:ok, app, %{status: :deployed} = version} ->
                audit_import(user, app, space_id, version)

                conn
                |> put_flash(:info, "Imported #{app.name} and deployed v#{version.version}.")
                |> redirect(to: ~p"/spaces/#{space_id}/apps/#{app.id}?tab=preview")

              {:ok, app, version} ->
                audit_import(user, app, space_id, version)

                conn
                |> put_flash(
                  :error,
                  "Imported #{app.name}, but the build failed: #{version.error}. " <>
                    "Fix it in the Code tab and save to deploy."
                )
                |> redirect(to: ~p"/spaces/#{space_id}/apps/#{app.id}?tab=code")

              {:error, :not_found} ->
                not_found(conn)

              {:error, %Ecto.Changeset{} = changeset} ->
                import_error(conn, space, name, changeset_message(changeset))

              {:error, message} ->
                import_error(conn, space, name, message)
            end
        end
    end
  end

  defp import_error(conn, space, name, message) do
    conn
    |> put_status(:unprocessable_entity)
    |> render(:import_form, space: space, error: message, name: name)
  end

  defp changeset_message(changeset) do
    changeset
    |> Ecto.Changeset.traverse_errors(fn {msg, _opts} -> msg end)
    |> Enum.map_join("; ", fn {field, msgs} -> "#{field} #{Enum.join(msgs, ", ")}" end)
  end

  @doc "Real screenshot preview for a bundled template tile."
  def template_preview(conn, %{"template_id" => template_id}) do
    case Spacestead.Workspace.Templates.preview_bytes(template_id) do
      nil -> not_found(conn)
      bytes -> send_tile(conn, bytes, "image/jpeg")
    end
  end

  @doc "Tile picture for an owned app (captured or template screenshot)."
  def thumbnail(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {_space, app} ->
        case Spacestead.Thumbnails.for_app(app) do
          nil -> not_found(conn)
          {bytes, type} -> send_tile(conn, bytes, type)
        end
    end
  end

  defp send_tile(conn, bytes, type) do
    conn
    |> put_resp_content_type(type)
    |> put_resp_header("cache-control", "private, max-age=3600")
    |> send_resp(200, bytes)
  end

  @doc "Bundled template gallery."
  def templates(conn, _params) do
    render(conn, :templates,
      templates: Import.templates(),
      spaces: Spaces.list_spaces(conn.assigns.current_user)
    )
  end

  def deploy_template(conn, %{"template_id" => template_id, "template" => params}) do
    user = conn.assigns.current_user
    space_id = params["space_id"] || ""
    name = params["name"] || ""

    if String.trim(name) == "" do
      conn
      |> put_flash(:error, "Give the new app a name.")
      |> redirect(to: ~p"/templates")
    else
      case Import.deploy_template(user, space_id, template_id, name) do
        {:ok, app, %{status: :deployed} = version} ->
          audit_template_deploy(user, app, space_id, template_id, version)

          conn
          |> put_flash(
            :info,
            "Created #{app.name} from template and deployed v#{version.version}."
          )
          |> redirect(to: ~p"/spaces/#{space_id}/apps/#{app.id}?tab=preview")

        {:ok, app, version} ->
          audit_template_deploy(user, app, space_id, template_id, version)

          conn
          |> put_flash(
            :error,
            "Created #{app.name}, but the template build failed: #{version.error}."
          )
          |> redirect(to: ~p"/spaces/#{space_id}/apps/#{app.id}?tab=versions")

        {:error, :not_found} ->
          not_found(conn)

        {:error, %Ecto.Changeset{} = changeset} ->
          conn
          |> put_flash(:error, changeset_message(changeset))
          |> redirect(to: ~p"/templates")

        {:error, message} ->
          conn |> put_flash(:error, message) |> redirect(to: ~p"/templates")
      end
    end
  end

  def deploy(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {_space, app} ->
        template_id =
          case Runtime.current_version(app) do
            %{manifest: %{"template" => id}} when is_binary(id) -> id
            _ -> "hello-dashboard"
          end

        case Runtime.deploy_template(app, template_id) do
          {:ok, _app, version} ->
            conn
            |> put_flash(
              :info,
              "Deployed template as v#{version.version}. " <> scan_note(version)
            )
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
            |> put_flash(:info, "Now serving v#{version.version}. " <> scan_note(version))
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

  # Warning gate: publishing/deploying always reports the recorded
  # security scan; it warns, it does not silently pass or block.
  defp scan_note(version) do
    case version.manifest["security_scan"] do
      %{"status" => "pass"} ->
        "Security scan passed."

      %{"status" => status, "failures" => f, "warnings" => w} ->
        "Warning: security scan #{status} (#{f} failing, #{w} warning check(s)) — see the Security tab."

      _ ->
        "No security scan recorded for this version."
    end
  end

  defp audit_import(user, app, space_id, version) do
    Platform.audit(user, app, "app.imported", %{
      source: "zip",
      space_id: space_id,
      app_name: app.name,
      version: version.version,
      status: to_string(version.status)
    })
  end

  defp audit_template_deploy(user, app, space_id, template_id, version) do
    Platform.audit(user, app, "app.template_deployed", %{
      template_id: template_id,
      space_id: space_id,
      app_name: app.name,
      version: version.version,
      status: to_string(version.status)
    })
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")
end
