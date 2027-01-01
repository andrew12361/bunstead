defmodule Spacestead.Accounts.Invite do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "invites" do
    field :token_hash, :string
    field :email, :string
    field :role, Ecto.Enum, values: [:admin, :member], default: :member
    field :expires_at, :utc_datetime
    field :accepted_at, :utc_datetime
    field :revoked_at, :utc_datetime
    belongs_to :created_by, Spacestead.Accounts.User
    belongs_to :accepted_by, Spacestead.Accounts.User
    timestamps(type: :utc_datetime)
  end

  def changeset(invite, attrs) do
    invite
    |> cast(attrs, [:email, :role])
    |> update_change(:email, &Spacestead.Accounts.User.normalize_email/1)
    |> validate_format(:email, ~r/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/)
    |> unique_constraint(:token_hash)
  end

  def status(%__MODULE__{} = invite, now \\ DateTime.utc_now()) do
    cond do
      invite.revoked_at -> :revoked
      invite.accepted_at -> :accepted
      DateTime.compare(invite.expires_at, now) != :gt -> :expired
      true -> :pending
    end
  end
end
