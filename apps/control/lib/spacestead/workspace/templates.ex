defmodule Spacestead.Workspace.Templates do
  @moduledoc """
  Bundled template catalog: the five default showcase apps plus the
  original hello-dashboard starter.

  Each template is a real Bun app under `examples/<id>` (React +
  TypeScript client, `defineAction` server, own SQLite database,
  seeded demo data). `preview.jpg.b64` next to each app is a real
  screenshot of the running app, base64-encoded so it survives the
  UTF-8-only snapshot push; it is decoded and served as the tile
  picture in the gallery and on project cards.
  """

  alias Spacestead.Runtime.Paths

  @catalog [
    %{
      id: "household-dashboard",
      name: "Household Dashboard",
      tagline: "Stats, chores & pantry at a glance",
      description:
        "Stat cards, a weekly activity chart, chore completion and a low-stock pantry list — the core actions + SQLite aggregates showcase.",
      features: ["Actions", "SQLite aggregates", "Charts"],
      default?: true,
      schedule: nil
    },
    %{
      id: "kanban-board",
      name: "Kanban Board",
      tagline: "Drag-free task board with filters",
      description:
        "Three-column task board with add / move / delete cards, priorities, tags and search — the CRUD mutations + forms showcase.",
      features: ["CRUD", "Forms", "Filters"],
      default?: true,
      schedule: nil
    },
    %{
      id: "habit-tracker",
      name: "Habit Tracker",
      tagline: "Streaks and a 12-week heatmap",
      description:
        "Daily check-ins, streak math and a calendar heatmap. Deploying it also seeds a daily 00:05 schedule that rolls the day over — the scheduling showcase.",
      features: ["Scheduling", "Streaks", "Heatmap"],
      default?: true,
      schedule: %{
        "name" => "Daily habit rollover",
        "action_name" => "rollDay",
        "args_json" => "{}",
        "kind" => "daily",
        "time_of_day" => "00:05",
        "timezone" => "UTC",
        "enabled" => "true"
      }
    },
    %{
      id: "expense-tracker",
      name: "Expense Tracker",
      tagline: "Budget, categories & CSV export",
      description:
        "Monthly budget progress, category breakdown, monthly totals chart and a CSV export action — the aggregation + data showcase.",
      features: ["Aggregation", "CSV export", "Charts"],
      default?: true,
      schedule: nil
    },
    %{
      id: "homelab-monitor",
      name: "Homelab Monitor",
      tagline: "Service status, latency & secrets",
      description:
        "Service status cards, latency history and refresh checks. Reads an optional per-app secret (SPACESTEAD_SECRET_MONITOR_TOKEN) — the secrets + webhook showcase. Demo data is simulated and labeled until you point it at real services.",
      features: ["Per-app secrets", "Refresh checks", "Webhooks"],
      default?: true,
      schedule: nil
    },
    %{
      id: "hello-dashboard",
      name: "Hello Dashboard",
      tagline: "The minimal starter counter",
      description:
        "Starter dashboard with a counter action, SQLite persistence, and the full React + TypeScript app contract. The same template new apps deploy.",
      features: ["Starter"],
      default?: false,
      schedule: nil
    }
  ]

  def catalog, do: @catalog
  def defaults, do: Enum.filter(@catalog, & &1.default?)
  def ids, do: Enum.map(@catalog, & &1.id)

  def get(id), do: Enum.find(@catalog, &(&1.id == id))

  @doc "Catalog entries enriched with on-disk availability and file list."
  def list do
    Enum.map(@catalog, fn template ->
      dir = Paths.template_dir(template.id)

      Map.merge(template, %{
        path: dir,
        available: File.dir?(dir),
        files:
          if(File.dir?(dir),
            do: Spacestead.Runtime.Builder.list_files(dir) |> Enum.sort(),
            else: []
          ),
        preview?: preview_bytes(template.id) != nil
      })
    end)
  end

  @doc """
  Decoded preview screenshot (JPEG bytes) for a template, or nil.
  Prefers a raw `preview.jpg`; falls back to `preview.jpg.b64`.
  """
  def preview_bytes(id) do
    dir = Paths.template_dir(id)
    raw = Path.join(dir, "preview.jpg")
    b64 = Path.join(dir, "preview.jpg.b64")

    cond do
      File.exists?(raw) ->
        case File.read(raw) do
          {:ok, bytes} -> bytes
          _ -> nil
        end

      File.exists?(b64) ->
        with {:ok, text} <- File.read(b64),
             {:ok, bytes} <- Base.decode64(String.replace(text, ~r/\s/, "")) do
          bytes
        else
          _ -> nil
        end

      true ->
        nil
    end
  end
end
