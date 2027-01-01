defmodule Spacestead.Registry.App do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "apps" do
    field :name, :string
    field :slug, :string
    field :description, :string
    field :status, Ecto.Enum, values: [:draft, :ready, :deployed, :archived], default: :draft
    field :current_version, :string
    belongs_to :space, Spacestead.Spaces.Space

    belongs_to :current_version_record, Spacestead.Registry.AppVersion,
      foreign_key: :current_version_id

    has_many :versions, Spacestead.Registry.AppVersion
    timestamps(type: :utc_datetime)
  end

  def changeset(app, attrs) do
    app
    |> cast(attrs, [:name, :slug, :description, :status, :current_version])
    |> validate_required([:name, :status])
    |> validate_length(:name, min: 1, max: 80)
    |> validate_length(:description, max: 500)
    |> validate_length(:current_version, max: 80)
    |> maybe_slug_from_name()
    |> Spacestead.Slug.validate_slug()
    |> unique_constraint(:slug, name: :apps_space_id_slug_index)
  end

  defp maybe_slug_from_name(changeset) do
    if get_field(changeset, :slug) in [nil, ""] and get_field(changeset, :name) do
      put_change(changeset, :slug, Spacestead.Slug.from_name(get_field(changeset, :name)))
    else
      changeset
    end
  end
end
