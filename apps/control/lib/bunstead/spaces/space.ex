defmodule Bunstead.Spaces.Space do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "spaces" do
    field :name, :string
    field :slug, :string
    field :description, :string
    belongs_to :owner, Bunstead.Accounts.User
    has_many :apps, Bunstead.Registry.App
    timestamps(type: :utc_datetime)
  end

  def changeset(space, attrs) do
    space
    |> cast(attrs, [:name, :slug, :description])
    |> validate_required([:name])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_length(:description, max: 500)
    |> maybe_slug_from_name()
    |> Bunstead.Slug.validate_slug()
    |> unique_constraint(:slug, name: :spaces_owner_id_slug_index)
  end

  defp maybe_slug_from_name(changeset) do
    if get_field(changeset, :slug) in [nil, ""] and get_field(changeset, :name) do
      put_change(changeset, :slug, Bunstead.Slug.from_name(get_field(changeset, :name)))
    else
      changeset
    end
  end
end
