defmodule Spacestead.Repo.Migrations.CreateStage4AiBuilder do
  use Ecto.Migration

  def change do
    alter table(:instance_settings) do
      add :ai_provider, :string, default: "anthropic"
      add :ai_model, :string
      add :ai_base_url, :string
      add :ai_api_key_ciphertext, :text
      add :ai_monthly_budget_cents, :integer, default: 2500
      add :ai_confirm_before_deploy, :boolean, default: false
    end

    create table(:builder_runs, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :app_id, references(:apps, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :version_id, references(:app_versions, type: :binary_id, on_delete: :nilify_all)
      add :mode, :string, null: false
      add :status, :string, null: false, default: "queued"
      add :prompt, :text, null: false
      add :summary, :text
      add :error, :text
      add :provider, :string
      add :model, :string
      add :input_tokens, :integer, default: 0
      add :output_tokens, :integer, default: 0
      add :cost_microusd, :integer, default: 0
      add :attempts, :integer, default: 0
      add :diff_summary, :text
      add :diff, :text
      add :started_at, :utc_datetime
      add :finished_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create index(:builder_runs, [:app_id, :inserted_at])
    create index(:builder_runs, [:inserted_at])

    execute(
      "CREATE UNIQUE INDEX builder_runs_one_active_per_app ON builder_runs (app_id) WHERE status IN ('queued','running')",
      "DROP INDEX builder_runs_one_active_per_app"
    )

    create table(:builder_messages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :app_id, references(:apps, type: :binary_id, on_delete: :delete_all), null: false
      add :run_id, references(:builder_runs, type: :binary_id, on_delete: :nilify_all)
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :role, :string, null: false
      add :mode, :string
      add :content, :text, null: false
      add :metadata, :map, default: %{}
      timestamps(type: :utc_datetime)
    end

    create index(:builder_messages, [:app_id, :inserted_at])

    create table(:audit_entries, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :app_id, references(:apps, type: :binary_id, on_delete: :nilify_all)
      add :action, :string, null: false
      add :details, :map, default: %{}
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:audit_entries, [:inserted_at])
    create index(:audit_entries, [:app_id])
  end
end
