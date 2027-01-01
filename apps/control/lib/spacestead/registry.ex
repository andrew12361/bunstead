defmodule Spacestead.Registry do
  import Ecto.Query
  alias Spacestead.Accounts.User
  alias Spacestead.Registry.App
  alias Spacestead.Repo
  alias Spacestead.Spaces
  alias Spacestead.Spaces.Space

  def list_apps(%Space{} = space) do
    Repo.all(from a in App, where: a.space_id == ^space.id, order_by: [asc: a.name])
  end

  def list_recent_apps(%User{} = user, limit \\ 8) do
    Repo.all(
      from a in App,
        join: s in Space,
        on: s.id == a.space_id,
        where: s.owner_id == ^user.id,
        order_by: [desc: a.updated_at],
        limit: ^limit,
        preload: [:space]
    )
  end

  def get_owned_app(%User{} = user, space_id, app_id) do
    with %Space{} = space <- Spaces.get_owned_space(user, space_id),
         %App{} = app <-
           Repo.one(from a in App, where: a.id == ^app_id and a.space_id == ^space.id) do
      {space, app}
    else
      _ -> nil
    end
  end

  def create_app(%User{} = user, space_id, attrs) do
    case Spaces.get_owned_space(user, space_id) do
      nil -> {:error, :not_found}
      space -> %App{space_id: space.id} |> App.changeset(attrs) |> Repo.insert()
    end
  end

  def update_app(%User{} = user, space_id, app_id, attrs) do
    case get_owned_app(user, space_id, app_id) do
      nil -> {:error, :not_found}
      {_space, app} -> app |> App.changeset(attrs) |> Repo.update()
    end
  end

  def delete_app(%User{} = user, space_id, app_id) do
    case get_owned_app(user, space_id, app_id) do
      nil -> {:error, :not_found}
      {_space, app} -> Repo.delete(app)
    end
  end

  def change_app(app \\ %App{}, attrs \\ %{}), do: App.changeset(app, attrs)
end
