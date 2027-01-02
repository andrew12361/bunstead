defmodule Spacestead.Repo.Migrations.PlatformGapsSecretsWebhooks do
  use Ecto.Migration

  def change do
    create table(:app_secrets, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :app_id, references(:apps, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      # AES-256-GCM ciphertext (base64 nonce <> tag <> ciphertext), never plaintext.
      add :value_ciphertext, :text, null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:app_secrets, [:app_id, :name], name: :app_secrets_app_id_name_index)
    create index(:app_secrets, [:app_id])

    alter table(:schedules) do
      # Optional notification webhook (execution vs delivery separation).
      add :webhook_url, :string
    end

    alter table(:schedule_runs) do
      # Delivery status is recorded separately from execution status.
      add :webhook_status, :string
      add :webhook_status_code, :integer
      add :webhook_error, :text
      add :webhook_delivered_at, :utc_datetime
    end
  end
end
