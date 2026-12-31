defmodule Bunstead.Settings do
  use Ecto.Schema
  import Ecto.Changeset
  alias Bunstead.Repo

  schema "instance_settings" do
    field :instance_name, :string, default: "Bunstead"
    field :setup_completed_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end

  def get do
    Repo.one(__MODULE__) || %__MODULE__{}
  end

  def ensure! do
    case Repo.one(__MODULE__) do
      nil -> Repo.insert!(%__MODULE__{})
      settings -> settings
    end
  end

  def update_instance_name(attrs) do
    ensure!()
    |> cast(attrs, [:instance_name])
    |> validate_required([:instance_name])
    |> validate_length(:instance_name, min: 1, max: 80)
    |> Repo.update()
  end
end
