defmodule Spacestead.Builder.Run do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "builder_runs" do
    field :mode, Ecto.Enum, values: [:plan, :build, :chat]

    field :status, Ecto.Enum,
      values: [:queued, :running, :succeeded, :failed, :awaiting_confirmation],
      default: :queued

    field :prompt, :string
    field :summary, :string
    field :error, :string
    field :provider, :string
    field :model, :string
    field :input_tokens, :integer, default: 0
    field :output_tokens, :integer, default: 0
    field :cost_microusd, :integer, default: 0
    field :attempts, :integer, default: 0
    field :diff_summary, :string
    field :diff, :string
    field :started_at, :utc_datetime
    field :finished_at, :utc_datetime
    belongs_to :app, Spacestead.Registry.App
    belongs_to :user, Spacestead.Accounts.User
    belongs_to :version, Spacestead.Registry.AppVersion
    has_many :messages, Spacestead.Builder.Message
    timestamps(type: :utc_datetime)
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :app_id,
      :user_id,
      :version_id,
      :mode,
      :status,
      :prompt,
      :summary,
      :error,
      :provider,
      :model,
      :input_tokens,
      :output_tokens,
      :cost_microusd,
      :attempts,
      :diff_summary,
      :diff,
      :started_at,
      :finished_at
    ])
    |> validate_required([:app_id, :mode, :status, :prompt])
    |> unique_constraint(:app_id, name: :builder_runs_one_active_per_app)
  end
end
