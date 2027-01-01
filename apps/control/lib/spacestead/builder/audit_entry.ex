defmodule Spacestead.Builder.AuditEntry do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "audit_entries" do
    field :action, :string
    field :details, :map, default: %{}
    belongs_to :user, Spacestead.Accounts.User
    belongs_to :app, Spacestead.Registry.App
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(entry, attrs) do
    entry
    |> cast(attrs, [:user_id, :app_id, :action, :details])
    |> validate_required([:action])
  end
end
