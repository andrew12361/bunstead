defmodule BunsteadWeb.AppController do
  use BunsteadWeb, :controller
  alias Bunstead.{Registry, Spaces}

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

  def show(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil -> not_found(conn)
      {space, app} -> render(conn, :show, space: space, app: app)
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
