defmodule Spacestead.Platform do
  @moduledoc """
  Platform surfaces: owner-scoped global search, the audit log, and
  the system/metrics summary. Read-only; every query is scoped to the
  requesting user (admins see instance-wide counts and audit entries,
  members see their own).
  """

  import Ecto.Query
  alias Spacestead.Accounts.User
  alias Spacestead.Builder.AuditEntry
  alias Spacestead.Registry.{App, AppVersion}
  alias Spacestead.Repo
  alias Spacestead.Runtime.Paths
  alias Spacestead.Scheduling.{Schedule, ScheduleRun}
  alias Spacestead.Spaces.Space

  @search_limit 20
  @audit_page_size 50

  # --- Global search ---------------------------------------------------------

  @doc """
  Search the user's own spaces, apps, and schedules by name /
  description / slug / action name (case-insensitive substring).
  Other users' records never match. Blank query returns empty groups.
  """
  def search(%User{} = user, query) when is_binary(query) do
    q = query |> String.trim() |> String.slice(0, 100)

    if q == "" do
      %{query: q, spaces: [], apps: [], schedules: []}
    else
      pattern = "%" <> escape_like(String.downcase(q)) <> "%"

      spaces =
        Repo.all(
          from s in Space,
            where:
              s.owner_id == ^user.id and
                (fragment("lower(?) LIKE ? ESCAPE '\\'", s.name, ^pattern) or
                   fragment("lower(?) LIKE ? ESCAPE '\\'", s.slug, ^pattern) or
                   fragment("lower(coalesce(?, '')) LIKE ? ESCAPE '\\'", s.description, ^pattern)),
            order_by: [asc: s.name],
            limit: @search_limit
        )

      apps =
        Repo.all(
          from a in App,
            join: s in Space,
            on: s.id == a.space_id,
            where:
              s.owner_id == ^user.id and
                (fragment("lower(?) LIKE ? ESCAPE '\\'", a.name, ^pattern) or
                   fragment("lower(?) LIKE ? ESCAPE '\\'", a.slug, ^pattern) or
                   fragment("lower(coalesce(?, '')) LIKE ? ESCAPE '\\'", a.description, ^pattern)),
            order_by: [asc: a.name],
            limit: @search_limit,
            preload: [:space]
        )

      schedules =
        Repo.all(
          from sc in Schedule,
            where:
              sc.owner_id == ^user.id and
                (fragment("lower(?) LIKE ? ESCAPE '\\'", sc.name, ^pattern) or
                   fragment("lower(?) LIKE ? ESCAPE '\\'", sc.action_name, ^pattern)),
            order_by: [asc: sc.name],
            limit: @search_limit,
            preload: [:app, :space]
        )

      %{query: q, spaces: spaces, apps: apps, schedules: schedules}
    end
  end

  def search(%User{} = user, _query), do: search(user, "")

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  # --- Audit log ---------------------------------------------------------------

  @doc """
  One page of audit entries, newest first. Admins see all entries;
  members see only their own. Returns `%{entries, page, total_pages,
  total}` with user/app preloaded.
  """
  def audit_page(%User{} = user, page \\ 1) do
    page = page |> normalize_page()
    base = from e in AuditEntry, order_by: [desc: e.inserted_at, desc: e.id]
    base = if user.role == :admin, do: base, else: where(base, [e], e.user_id == ^user.id)

    total = Repo.one(from e in subquery(base), select: count(e.id)) || 0
    total_pages = max(1, ceil(total / @audit_page_size))
    page = min(page, total_pages)

    entries =
      Repo.all(
        from e in base,
          limit: @audit_page_size,
          offset: ^((page - 1) * @audit_page_size),
          preload: [:user, :app]
      )

    %{entries: entries, page: page, total_pages: total_pages, total: total}
  end

  defp normalize_page(page) when is_integer(page) and page > 0, do: page

  defp normalize_page(page) when is_binary(page) do
    case Integer.parse(page) do
      {n, _} when n > 0 -> n
      _ -> 1
    end
  end

  defp normalize_page(_), do: 1

  @doc "Record an audit entry (actor may be nil for system actions)."
  def audit(user, app, action, details \\ %{}) do
    %AuditEntry{}
    |> AuditEntry.changeset(%{
      user_id: user && user.id,
      app_id: app && app.id,
      action: action,
      details: details
    })
    |> Repo.insert()
  end

  # --- System / metrics ----------------------------------------------------------

  @doc """
  Instance summary for the System page. Admins get instance-wide
  counts; members get counts scoped to their own spaces/apps/
  schedules (user count omitted). Database sizes are file sizes on
  disk; worker status comes from the runtime registry.
  """
  def system_summary(%User{} = user) do
    admin? = user.role == :admin

    counts =
      if admin? do
        %{
          users: count(User),
          spaces: count(Space),
          apps: count(App),
          versions: count(AppVersion),
          schedules: count(Schedule),
          schedule_runs: count(ScheduleRun),
          audit_entries: count(AuditEntry)
        }
      else
        %{
          users: nil,
          spaces: count(from s in Space, where: s.owner_id == ^user.id),
          apps:
            count(
              from a in App,
                join: s in Space,
                on: s.id == a.space_id,
                where: s.owner_id == ^user.id
            ),
          versions:
            count(
              from v in AppVersion,
                join: a in App,
                on: a.id == v.app_id,
                join: s in Space,
                on: s.id == a.space_id,
                where: s.owner_id == ^user.id
            ),
          schedules: count(from s in Schedule, where: s.owner_id == ^user.id),
          schedule_runs:
            count(
              from r in ScheduleRun,
                join: s in Schedule,
                on: s.id == r.schedule_id,
                where: s.owner_id == ^user.id
            ),
          audit_entries: count(from e in AuditEntry, where: e.user_id == ^user.id)
        }
      end

    %{
      admin?: admin?,
      counts: counts,
      version: app_version(),
      database_ok?: database_ok?(),
      control_db_bytes: file_size(Repo.config()[:database]),
      app_dbs_bytes: app_dbs_bytes(user, admin?),
      workers: worker_statuses(user, admin?),
      uptime_seconds: uptime_seconds()
    }
  end

  defp count(queryable), do: Repo.one(from q in queryable, select: count(q.id)) || 0

  defp app_version do
    case Application.spec(:spacestead, :vsn) do
      nil -> "unknown"
      vsn -> to_string(vsn)
    end
  end

  defp database_ok? do
    match?({:ok, _}, Ecto.Adapters.SQL.query(Repo, "SELECT 1", []))
  rescue
    _ -> false
  catch
    :exit, _ -> false
  end

  # SQLite databases in WAL mode keep recent pages in the -wal file
  # (plus a -shm index), so the on-disk size is main + sidecars.
  defp file_size(path) when is_binary(path) do
    case File.stat(path) do
      {:ok, %{size: size}} -> size + sidecar_size(path <> "-wal") + sidecar_size(path <> "-shm")
      _ -> nil
    end
  end

  defp file_size(_), do: nil

  defp sidecar_size(path) do
    case File.stat(path) do
      {:ok, %{size: size}} -> size
      _ -> 0
    end
  end

  defp visible_app_ids(user, admin?) do
    query = from a in App, select: a.id

    query =
      if admin?,
        do: query,
        else:
          from(a in query,
            join: s in Space,
            on: s.id == a.space_id,
            where: s.owner_id == ^user.id
          )

    Repo.all(query)
  end

  defp app_dbs_bytes(user, admin?) do
    user
    |> visible_app_ids(admin?)
    |> Enum.reduce(0, fn app_id, acc -> acc + (file_size(Paths.db_path(app_id)) || 0) end)
  end

  defp worker_statuses(user, admin?) do
    ids = MapSet.new(visible_app_ids(user, admin?))

    running =
      Spacestead.Runtime.Registry
      |> Registry.select([{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])
      |> Enum.filter(fn {app_id, _pid} -> MapSet.member?(ids, app_id) end)
      |> Enum.map(fn {app_id, _pid} ->
        %{app_id: app_id, status: Spacestead.Runtime.Worker.status(app_id)}
      end)

    %{running: length(running), workers: running}
  rescue
    _ -> %{running: 0, workers: []}
  catch
    :exit, _ -> %{running: 0, workers: []}
  end

  defp uptime_seconds do
    {ms, _} = :erlang.statistics(:wall_clock)
    div(ms, 1000)
  end

  @doc "Human byte size for the System/Backups pages."
  def format_bytes(nil), do: "—"
  def format_bytes(bytes) when bytes < 1024, do: "#{bytes} B"
  def format_bytes(bytes) when bytes < 1024 * 1024, do: "#{Float.round(bytes / 1024, 1)} KiB"

  def format_bytes(bytes) when bytes < 1024 * 1024 * 1024,
    do: "#{Float.round(bytes / (1024 * 1024), 1)} MiB"

  def format_bytes(bytes), do: "#{Float.round(bytes / (1024 * 1024 * 1024), 2)} GiB"
end
