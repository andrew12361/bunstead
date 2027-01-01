defmodule Spacestead.Scheduling.ScheduleRun do
  @moduledoc """
  One occurrence of a schedule (or a manual run-now): what was
  scheduled, the input args, and the recorded output/error. The
  unique `occurrence_key` is the idempotency key that makes
  double-claiming an occurrence impossible.
  """
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "schedule_runs" do
    field :status, Ecto.Enum, values: [:running, :succeeded, :failed, :skipped], default: :running
    field :trigger, Ecto.Enum, values: [:scheduled, :manual], default: :scheduled
    field :scheduled_for, :utc_datetime
    field :occurrence_key, :string
    field :request_id, :string
    field :input, :map, default: %{}
    field :output_json, :string
    field :error, :string
    field :started_at, :utc_datetime
    field :finished_at, :utc_datetime
    field :duration_ms, :integer
    belongs_to :schedule, Spacestead.Scheduling.Schedule
    timestamps(type: :utc_datetime)
  end

  def changeset(run, attrs) do
    run
    |> cast(attrs, [
      :schedule_id,
      :status,
      :trigger,
      :scheduled_for,
      :occurrence_key,
      :request_id,
      :input,
      :output_json,
      :error,
      :started_at,
      :finished_at,
      :duration_ms
    ])
    |> validate_required([:schedule_id, :status, :trigger, :scheduled_for, :occurrence_key])
    |> unique_constraint(:occurrence_key, name: :schedule_runs_occurrence_key_index)
    |> foreign_key_constraint(:schedule_id)
  end
end
