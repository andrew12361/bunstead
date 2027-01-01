defmodule Spacestead.Settings do
  use Ecto.Schema
  import Ecto.Changeset
  alias Spacestead.Repo

  schema "instance_settings" do
    field :instance_name, :string, default: "Spacestead"
    field :setup_completed_at, :utc_datetime
    field :ai_provider, :string, default: "anthropic"
    field :ai_model, :string
    field :ai_base_url, :string
    field :ai_api_key_ciphertext, :string, redact: true
    field :ai_monthly_budget_cents, :integer, default: 2500
    field :ai_confirm_before_deploy, :boolean, default: false
    timestamps(type: :utc_datetime)
  end

  def get, do: Repo.one(__MODULE__) || %__MODULE__{}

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

  @doc """
  Update AI provider settings. `api_key` is write-only: blank keeps the
  stored key, `clear_api_key` removes it. Stored AES-GCM encrypted
  (Spacestead.AI.Config), never rendered back.
  """
  def update_ai_settings(attrs) do
    changeset =
      ensure!()
      |> cast(attrs, [
        :ai_provider,
        :ai_model,
        :ai_base_url,
        :ai_monthly_budget_cents,
        :ai_confirm_before_deploy
      ])
      |> validate_inclusion(:ai_provider, ["anthropic", "openai", "openai_compatible"])
      |> validate_length(:ai_model, max: 120)
      |> validate_length(:ai_base_url, max: 300)
      |> validate_number(:ai_monthly_budget_cents,
        greater_than_or_equal_to: 0,
        less_than_or_equal_to: 1_000_000
      )
      |> validate_base_url()

    changeset =
      cond do
        attrs["clear_api_key"] in ["true", true] ->
          put_change(changeset, :ai_api_key_ciphertext, nil)

        is_binary(attrs["api_key"]) and String.trim(attrs["api_key"]) != "" ->
          put_change(
            changeset,
            :ai_api_key_ciphertext,
            Spacestead.AI.Config.encrypt_key(String.trim(attrs["api_key"]))
          )

        true ->
          changeset
      end

    Repo.update(changeset)
  end

  defp validate_base_url(changeset) do
    case get_field(changeset, :ai_base_url) do
      url when is_binary(url) and url != "" ->
        case URI.parse(url) do
          %URI{scheme: scheme, host: host}
          when scheme in ["http", "https"] and is_binary(host) and host != "" ->
            changeset

          _ ->
            add_error(changeset, :ai_base_url, "must be an http(s) URL")
        end

      _ ->
        changeset
    end
  end
end
