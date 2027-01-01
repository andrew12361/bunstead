defmodule Spacestead.Repo.Migrations.CreateStage5Schedules do
  use Ecto.Migration

  def change do
    create table(:schedules, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :owner_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :space_id, references(:spaces, type: :binary_id, on_delete: :delete_all), null: false
      add :app_id, references(:apps, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :action_name, :string, null: false
      add :args, :map, null: false, default: %{}
      add :kind, :string, null: false
      # Kind-specific definition fields; only the ones for `kind` are used.
      add :run_at, :utc_datetime
      add :interval_seconds, :integer
      add :time_of_day, :time
      # Comma-separated ISO weekdays (1 = Monday .. 7 = Sunday), weekly only.
      add :days_of_week, :string
      add :day_of_month, :integer
      add :cron_expression, :string
      add :timezone, :string, null: false, default: "UTC"
      add :enabled, :boolean, null: false, default: true
      add :next_run_at, :utc_datetime
      add :last_run_at, :utc_datetime
      add :overlap_policy, :string, null: false, default: "skip"
      add :missed_run_policy, :string, null: false, default: "run_once"
      timestamps(type: :utc_datetime)
    end

    create index(:schedules, [:owner_id])
    create index(:schedules, [:app_id])
    create index(:schedules, [:enabled, :next_run_at])

    create table(:schedule_runs, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :schedule_id, references(:schedules, type: :binary_id, on_delete: :delete_all),
        null: false

      add :status, :string, null: false, default: "running"
      add :trigger, :string, null: false, default: "scheduled"
      add :scheduled_for, :utc_datetime, null: false
      # Idempotency key per occurrence: "<schedule_id>:<scheduled_for ISO>"
      # for scheduled runs, "manual:<uuid>" for run-now. Unique, so the
      # same occurrence can never be claimed twice.
      add :occurrence_key, :string, null: false
      add :request_id, :string
      add :input, :map, null: false, default: %{}
      add :output_json, :text
      add :error, :text
      add :started_at, :utc_datetime
      add :finished_at, :utc_datetime
      add :duration_ms, :integer
      timestamps(type: :utc_datetime)
    end

    create unique_index(:schedule_runs, [:occurrence_key],
             name: :schedule_runs_occurrence_key_index
           )

    create index(:schedule_runs, [:schedule_id, :inserted_at])
    create index(:schedule_runs, [:status, :started_at])
  end
end
