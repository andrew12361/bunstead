defmodule Spacestead.Builder.Message do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "builder_messages" do
    field :role, Ecto.Enum, values: [:user, :assistant, :system]
    field :mode, Ecto.Enum, values: [:plan, :build, :chat]
    field :content, :string
    field :metadata, :map, default: %{}
    belongs_to :app, Spacestead.Registry.App
    belongs_to :run, Spacestead.Builder.Run
    belongs_to :user, Spacestead.Accounts.User
    timestamps(type: :utc_datetime)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [:app_id, :run_id, :user_id, :role, :mode, :content, :metadata])
    |> validate_required([:app_id, :role, :content])
  end
end
