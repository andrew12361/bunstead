defmodule Spacestead.Accounts.UserSession do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "user_sessions" do
    belongs_to :user, Spacestead.Accounts.User
    field :token_hash, :string
    field :expires_at, :utc_datetime
    field :last_seen_at, :utc_datetime
    timestamps(type: :utc_datetime)
  end
end
