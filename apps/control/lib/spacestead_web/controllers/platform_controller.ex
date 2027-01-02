defmodule SpacesteadWeb.PlatformController do
  @moduledoc """
  Platform surfaces: global search, per-app secrets, app export,
  backups, audit log, and system/metrics. All owner-scoped through
  the contexts (other users get 404); backup snapshot create/download
  is admin-only because a control-database snapshot covers every user.
  """
  use SpacesteadWeb, :controller
  alias Spacestead.{AppExport, Backups, Platform, Secrets}

  # --- Global search ---------------------------------------------------------

  def search(conn, params) do
    results = Platform.search(conn.assigns.current_user, params["q"] || "")
    render(conn, :search, results: results)
  end

  # --- Secrets -----------------------------------------------------------------

  def secrets_hub(conn, _params) do
    render(conn, :secrets_hub,
      apps: Secrets.list_user_apps_with_secrets(conn.assigns.current_user)
    )
  end

  def app_secrets(conn, %{"space_id" => space_id, "id" => app_id}) do
    case Secrets.list_secrets(conn.assigns.current_user, space_id, app_id) do
      {:ok, space, app, secrets} ->
        render(conn, :app_secrets, space: space, app: app, secrets: secrets, changeset: nil)

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  def put_secret(conn, %{"space_id" => space_id, "id" => app_id, "secret" => params}) do
    user = conn.assigns.current_user

    case Secrets.put_secret(user, space_id, app_id, params) do
      {:ok, secret} ->
        conn
        |> put_flash(
          :info,
          "Secret #{secret.name} saved (encrypted). It is available to the app as " <>
            "SPACESTEAD_SECRET_#{secret.name} on its next worker start."
        )
        |> redirect(to: "/spaces/#{space_id}/apps/#{app_id}/secrets")

      {:error, :not_found} ->
        not_found(conn)

      {:error, reason} ->
        {:ok, space, app, secrets} = Secrets.list_secrets(user, space_id, app_id)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:app_secrets,
          space: space,
          app: app,
          secrets: secrets,
          changeset: error_changeset(reason)
        )
    end
  end

  def delete_secret(conn, %{
        "space_id" => space_id,
        "id" => app_id,
        "secret_id" => secret_id
      }) do
    case Secrets.delete_secret(conn.assigns.current_user, space_id, app_id, secret_id) do
      {:ok, secret} ->
        conn
        |> put_flash(:info, "Secret #{secret.name} deleted.")
        |> redirect(to: "/spaces/#{space_id}/apps/#{app_id}/secrets")

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  defp error_changeset(:blank_value), do: changeset_error(:value, "must not be blank")
  defp error_changeset(:value_too_large), do: changeset_error(:value, "is too large (max 8 KiB)")

  defp error_changeset(:secret_limit_reached),
    do: changeset_error(:name, "secret limit reached for this app")

  defp error_changeset(%Ecto.Changeset{} = changeset), do: changeset
  defp error_changeset(_), do: changeset_error(:name, "is invalid")

  defp changeset_error(field, message) do
    %Spacestead.Secrets.AppSecret{}
    |> Ecto.Changeset.change()
    |> Ecto.Changeset.add_error(field, message)
  end

  # --- App export ----------------------------------------------------------------

  def export_app(conn, %{"space_id" => space_id, "id" => app_id}) do
    case AppExport.export_zip(conn.assigns.current_user, space_id, app_id) do
      {:ok, %{filename: filename, binary: binary}} ->
        conn
        |> put_resp_content_type("application/zip")
        |> put_resp_header("content-disposition", ~s(attachment; filename="#{filename}"))
        |> send_resp(200, binary)

      {:error, :not_found} ->
        not_found(conn)

      {:error, :no_version} ->
        conn
        |> put_flash(:error, "This app has no built version to export yet.")
        |> redirect(to: "/spaces/#{space_id}/apps/#{app_id}")

      {:error, :too_large} ->
        conn
        |> put_flash(:error, "This app is too large to export as a single archive.")
        |> redirect(to: "/spaces/#{space_id}/apps/#{app_id}")

      {:error, message} ->
        conn
        |> put_flash(:error, "Export failed: #{message}")
        |> redirect(to: "/spaces/#{space_id}/apps/#{app_id}")
    end
  end

  # --- Backups ---------------------------------------------------------------------

  def backups(conn, _params) do
    render(conn, :backups,
      snapshots: Backups.list_snapshots(),
      admin?: conn.assigns.current_user.role == :admin
    )
  end

  def create_backup(conn, _params) do
    if conn.assigns.current_user.role == :admin do
      case Backups.create_snapshot(conn.assigns.current_user) do
        {:ok, snapshot} ->
          conn
          |> put_flash(:info, "Snapshot #{snapshot.name} created.")
          |> redirect(to: "/settings/backups")

        {:error, reason} ->
          conn
          |> put_flash(:error, "Could not create snapshot: #{inspect(reason)}")
          |> redirect(to: "/settings/backups")
      end
    else
      forbidden(conn)
    end
  end

  def download_backup(conn, %{"name" => name}) do
    if conn.assigns.current_user.role == :admin do
      case Backups.snapshot_path(name) do
        {:ok, path} ->
          Platform.audit(conn.assigns.current_user, nil, "backup.downloaded", %{name: name})

          conn
          |> put_resp_content_type("application/octet-stream")
          |> put_resp_header("content-disposition", ~s(attachment; filename="#{name}"))
          |> send_file(200, path)

        {:error, :not_found} ->
          not_found(conn)
      end
    else
      forbidden(conn)
    end
  end

  # --- Audit & system ----------------------------------------------------------------

  def audit(conn, params) do
    render(conn, :audit, audit: Platform.audit_page(conn.assigns.current_user, params["page"]))
  end

  def system(conn, _params) do
    render(conn, :system, summary: Platform.system_summary(conn.assigns.current_user))
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")

  defp forbidden(conn),
    do:
      conn
      |> put_status(:forbidden)
      |> text("Only admins can create or download control-database snapshots.")
end
