defmodule Spacestead.Repo.Migrations.RetainScheduleRunHistory do
  @moduledoc """
  Deleting a schedule must not cascade-delete its run history.

  SQLite cannot alter a foreign key in place, so `schedule_runs` is
  rebuilt: `schedule_id` becomes nullable with ON DELETE SET NULL,
  and snapshot columns (`schedule_name`, `app_id`, `owner_id`,
  backfilled from the schedule) keep retained runs identifiable and
  listable per app / per user after the schedule is gone.
  """
  use Ecto.Migration

  @columns """
  "id", "schedule_id", "status", "trigger", "scheduled_for",
  "occurrence_key", "request_id", "input", "output_json", "error",
  "started_at", "finished_at", "duration_ms", "inserted_at",
  "updated_at", "webhook_status", "webhook_status_code",
  "webhook_error", "webhook_delivered_at"
  """

  def up do
    execute("""
    CREATE TABLE "schedule_runs_new" (
      "id" TEXT PRIMARY KEY,
      "schedule_id" TEXT CONSTRAINT "schedule_runs_schedule_id_fkey"
        REFERENCES "schedules"("id") ON DELETE SET NULL,
      "schedule_name" TEXT,
      "app_id" TEXT CONSTRAINT "schedule_runs_app_id_fkey"
        REFERENCES "apps"("id") ON DELETE SET NULL,
      "owner_id" TEXT CONSTRAINT "schedule_runs_owner_id_fkey"
        REFERENCES "users"("id") ON DELETE SET NULL,
      "status" TEXT DEFAULT 'running' NOT NULL,
      "trigger" TEXT DEFAULT 'scheduled' NOT NULL,
      "scheduled_for" TEXT NOT NULL,
      "occurrence_key" TEXT NOT NULL,
      "request_id" TEXT,
      "input" TEXT DEFAULT ('{}') NOT NULL,
      "output_json" TEXT,
      "error" TEXT,
      "started_at" TEXT,
      "finished_at" TEXT,
      "duration_ms" INTEGER,
      "inserted_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "webhook_status" TEXT,
      "webhook_status_code" INTEGER,
      "webhook_error" TEXT,
      "webhook_delivered_at" TEXT
    )
    """)

    execute("""
    INSERT INTO "schedule_runs_new" (#{@columns}, "schedule_name", "app_id", "owner_id")
    SELECT #{prefixed_columns()}, s."name", s."app_id", s."owner_id"
    FROM "schedule_runs" r
    LEFT JOIN "schedules" s ON s."id" = r."schedule_id"
    """)

    execute(~s(DROP TABLE "schedule_runs"))
    execute(~s(ALTER TABLE "schedule_runs_new" RENAME TO "schedule_runs"))

    execute("""
    CREATE UNIQUE INDEX "schedule_runs_occurrence_key_index"
      ON "schedule_runs" ("occurrence_key")
    """)

    execute("""
    CREATE INDEX "schedule_runs_schedule_id_inserted_at_index"
      ON "schedule_runs" ("schedule_id", "inserted_at")
    """)

    execute("""
    CREATE INDEX "schedule_runs_status_started_at_index"
      ON "schedule_runs" ("status", "started_at")
    """)

    execute("""
    CREATE INDEX "schedule_runs_app_id_inserted_at_index"
      ON "schedule_runs" ("app_id", "inserted_at")
    """)

    execute("""
    CREATE INDEX "schedule_runs_owner_id_inserted_at_index"
      ON "schedule_runs" ("owner_id", "inserted_at")
    """)
  end

  def down do
    # Retained runs whose schedule is gone cannot satisfy the old
    # NOT NULL cascade FK; rolling back drops them.
    execute("""
    CREATE TABLE "schedule_runs_new" (
      "id" TEXT PRIMARY KEY,
      "schedule_id" TEXT NOT NULL CONSTRAINT "schedule_runs_schedule_id_fkey"
        REFERENCES "schedules"("id") ON DELETE CASCADE,
      "status" TEXT DEFAULT 'running' NOT NULL,
      "trigger" TEXT DEFAULT 'scheduled' NOT NULL,
      "scheduled_for" TEXT NOT NULL,
      "occurrence_key" TEXT NOT NULL,
      "request_id" TEXT,
      "input" TEXT DEFAULT ('{}') NOT NULL,
      "output_json" TEXT,
      "error" TEXT,
      "started_at" TEXT,
      "finished_at" TEXT,
      "duration_ms" INTEGER,
      "inserted_at" TEXT NOT NULL,
      "updated_at" TEXT NOT NULL,
      "webhook_status" TEXT,
      "webhook_status_code" INTEGER,
      "webhook_error" TEXT,
      "webhook_delivered_at" TEXT
    )
    """)

    execute("""
    INSERT INTO "schedule_runs_new" (#{@columns})
    SELECT #{@columns} FROM "schedule_runs" WHERE "schedule_id" IS NOT NULL
    """)

    execute(~s(DROP TABLE "schedule_runs"))
    execute(~s(ALTER TABLE "schedule_runs_new" RENAME TO "schedule_runs"))

    execute("""
    CREATE UNIQUE INDEX "schedule_runs_occurrence_key_index"
      ON "schedule_runs" ("occurrence_key")
    """)

    execute("""
    CREATE INDEX "schedule_runs_schedule_id_inserted_at_index"
      ON "schedule_runs" ("schedule_id", "inserted_at")
    """)

    execute("""
    CREATE INDEX "schedule_runs_status_started_at_index"
      ON "schedule_runs" ("status", "started_at")
    """)
  end

  defp prefixed_columns do
    @columns
    |> String.split(",")
    |> Enum.map_join(", ", fn col -> "r." <> String.trim(col) end)
  end
end
