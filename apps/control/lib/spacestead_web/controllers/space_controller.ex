defmodule SpacesteadWeb.SpaceController do
  use SpacesteadWeb, :controller
  alias Spacestead.{Registry, Spaces}

  def index(conn, _params),
    do: render(conn, :index, spaces: Spaces.list_spaces(conn.assigns.current_user))

  def new(conn, _params), do: render(conn, :new, changeset: Spaces.change_space(), params: %{})

  def create(conn, %{"space" => params}) do
    case Spaces.create_space(conn.assigns.current_user, params) do
      {:ok, space} ->
        conn |> put_flash(:info, "Space created.") |> redirect(to: ~p"/spaces/#{space.id}")

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:new, changeset: changeset, params: params)
    end
  end

  def show(conn, %{"id" => id}) do
    case Spaces.get_owned_space(conn.assigns.current_user, id) do
      nil -> not_found(conn)
      space -> render(conn, :show, space: space, apps: Registry.list_apps(space))
    end
  end

  def edit(conn, %{"id" => id}) do
    case Spaces.get_owned_space(conn.assigns.current_user, id) do
      nil ->
        not_found(conn)

      space ->
        render(conn, :edit, space: space, changeset: Spaces.change_space(space), params: %{})
    end
  end

  def update(conn, %{"id" => id, "space" => params}) do
    case Spaces.update_space(conn.assigns.current_user, id, params) do
      {:ok, space} ->
        conn |> put_flash(:info, "Space updated.") |> redirect(to: ~p"/spaces/#{space.id}")

      {:error, :not_found} ->
        not_found(conn)

      {:error, changeset} ->
        space = Spaces.get_owned_space(conn.assigns.current_user, id)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:edit, space: space, changeset: changeset, params: params)
    end
  end

  def delete(conn, %{"id" => id}) do
    case Spaces.delete_space(conn.assigns.current_user, id) do
      {:ok, _} -> conn |> put_flash(:info, "Space deleted.") |> redirect(to: "/")
      {:error, :not_found} -> not_found(conn)
    end
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")
end
