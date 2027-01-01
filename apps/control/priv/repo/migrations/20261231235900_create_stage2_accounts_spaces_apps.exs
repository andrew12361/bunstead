defmodule Spacestead.Repo.Migrations.CreateStage2AccountsSpacesApps do
  use Ecto.Migration

  def change do
    create table(:instance_settings) do
      add :instance_name, :string, null: false, default: "Spacestead"
      add :setup_completed_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    execute(
      "CREATE UNIQUE INDEX instance_settings_singleton ON instance_settings ((1))",
      "DROP INDEX instance_settings_singleton"
    )

    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :string, null: false
      add :display_name, :string, null: false
      add :role, :string, null: false, default: "member"
      add :password_hash, :string, null: false
      add :failed_login_count, :integer, null: false, default: 0
      add :locked_until, :utc_datetime
      add :last_login_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:email])

    create table(:user_sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :token_hash, :string, null: false
      add :expires_at, :utc_datetime, null: false
      add :last_seen_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:user_sessions, [:token_hash])
    create index(:user_sessions, [:user_id])

    create table(:invites, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :token_hash, :string, null: false
      add :email, :string
      add :role, :string, null: false, default: "member"
      add :expires_at, :utc_datetime, null: false
      add :accepted_at, :utc_datetime
      add :revoked_at, :utc_datetime
      add :created_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :accepted_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      timestamps(type: :utc_datetime)
    end

    create unique_index(:invites, [:token_hash])

    create table(:spaces, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :owner_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :slug, :string, null: false
      add :description, :text
      timestamps(type: :utc_datetime)
    end

    create unique_index(:spaces, [:owner_id, :slug], name: :spaces_owner_slug_index)
    create index(:spaces, [:owner_id])

    create table(:apps, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :space_id, references(:spaces, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :string, null: false
      add :slug, :string, null: false
      add :description, :text
      add :status, :string, null: false, default: "draft"
      add :current_version, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:apps, [:space_id, :slug], name: :apps_space_slug_index)
    create index(:apps, [:space_id])
  end
end
