defmodule Spacestead.Repo.Migrations.CreateStage3AppVersions do
  use Ecto.Migration

  def change do
    create table(:app_versions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :app_id, references(:apps, type: :binary_id, on_delete: :delete_all), null: false
      add :version, :integer, null: false
      add :status, :string, null: false, default: "building"
      add :source_path, :string
      add :checksum, :string
      add :manifest, :map, default: %{}
      add :build_log, :text
      add :error, :text
      timestamps(type: :utc_datetime)
    end

    create unique_index(:app_versions, [:app_id, :version], name: :app_versions_app_version_index)
    create index(:app_versions, [:app_id])

    alter table(:apps) do
      add :current_version_id,
          references(:app_versions, type: :binary_id, on_delete: :nilify_all)
    end
  end
end
