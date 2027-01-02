defmodule Spacestead.Secrets.AppSecret do
  @moduledoc """
  One per-app secret. Only the AES-256-GCM ciphertext is stored; the
  plaintext is never rendered back into any page (masked display only)
  and is injected into the app's worker environment at spawn time as
  `SPACESTEAD_SECRET_<NAME>` (see `Spacestead.Secrets`).
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "app_secrets" do
    field :name, :string
    field :value_ciphertext, :string, redact: true
    belongs_to :app, Spacestead.Registry.App
    timestamps(type: :utc_datetime)
  end

  def changeset(secret, attrs) do
    secret
    |> cast(attrs, [:name, :value_ciphertext])
    |> update_change(:name, fn
      name when is_binary(name) -> name |> String.trim() |> String.upcase()
      other -> other
    end)
    |> validate_required([:name, :value_ciphertext])
    |> validate_format(:name, ~r/\A[A-Z][A-Z0-9_]{0,63}\z/,
      message: "must start with a letter and use only A-Z, 0-9 and _ (max 64 chars)"
    )
    |> unique_constraint(:name, name: :app_secrets_app_id_name_index)
    |> foreign_key_constraint(:app_id)
  end
end
