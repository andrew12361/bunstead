defmodule Spacestead.Registry.AppVersion do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "app_versions" do
    field :version, :integer
    field :status, Ecto.Enum, values: [:building, :ready, :failed, :deployed], default: :building
    field :source_path, :string
    field :checksum, :string
    field :manifest, :map, default: %{}
    field :build_log, :string
    field :error, :string
    belongs_to :app, Spacestead.Registry.App
    timestamps(type: :utc_datetime)
  end

  def changeset(v, attrs) do
    v
    |> cast(attrs, [:version, :status, :source_path, :checksum, :manifest, :build_log, :error])
    |> validate_required([:version, :status])
  end
end
