defmodule Spacestead.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "users" do
    field :email, :string
    field :display_name, :string
    field :role, Ecto.Enum, values: [:admin, :member], default: :member
    field :password_hash, :string, redact: true
    field :password, :string, virtual: true, redact: true
    field :failed_login_count, :integer, default: 0
    field :locked_until, :utc_datetime
    field :last_login_at, :utc_datetime
    has_many :spaces, Spacestead.Spaces.Space, foreign_key: :owner_id
    timestamps(type: :utc_datetime)
  end

  def registration_changeset(user, attrs, role) do
    user
    |> cast(attrs, [:email, :display_name, :password])
    |> put_change(:role, role)
    |> update_change(:email, &normalize_email/1)
    |> validate_required([:email, :display_name, :password])
    |> validate_format(:email, ~r/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/)
    |> validate_length(:email, max: 254)
    |> validate_length(:display_name, min: 1, max: 80)
    |> validate_length(:password, min: 12, max: 256)
    |> unique_constraint(:email)
    |> hash_password()
  end

  def normalize_email(nil), do: nil
  def normalize_email(email), do: email |> String.trim() |> String.downcase()

  defp hash_password(changeset) do
    if changeset.valid? and get_change(changeset, :password) do
      changeset
      |> put_change(:password_hash, Argon2.hash_pwd_salt(get_change(changeset, :password)))
      |> delete_change(:password)
    else
      changeset
    end
  end
end
