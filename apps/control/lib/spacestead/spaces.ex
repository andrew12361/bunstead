defmodule Spacestead.Spaces do
  import Ecto.Query
  alias Spacestead.Accounts.User
  alias Spacestead.Repo
  alias Spacestead.Spaces.Space

  def list_spaces(%User{} = user) do
    Repo.all(
      from s in Space,
        where: s.owner_id == ^user.id,
        order_by: [asc: s.name],
        preload: [:apps]
    )
  end

  def get_owned_space(%User{} = user, id) do
    Repo.one(from s in Space, where: s.id == ^id and s.owner_id == ^user.id, preload: [:apps])
  end

  def create_space(%User{} = user, attrs) do
    %Space{owner_id: user.id} |> Space.changeset(attrs) |> Repo.insert()
  end

  def update_space(%User{} = user, id, attrs) do
    case get_owned_space(user, id) do
      nil -> {:error, :not_found}
      space -> space |> Space.changeset(attrs) |> Repo.update()
    end
  end

  def delete_space(%User{} = user, id) do
    case get_owned_space(user, id) do
      nil -> {:error, :not_found}
      space -> Repo.delete(space)
    end
  end

  def change_space(space \\ %Space{}, attrs \\ %{}), do: Space.changeset(space, attrs)
end
