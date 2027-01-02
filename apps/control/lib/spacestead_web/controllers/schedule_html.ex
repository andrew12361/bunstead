defmodule SpacesteadWeb.ScheduleHTML do
  @moduledoc """
  Schedules pages and shared components (also used by the app
  workspace Schedules tab). Forms are plain server-rendered HTML and
  work without JavaScript: every kind's fields are shown with hints
  and validated server-side.
  """
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers
  alias Spacestead.Scheduling.Timing

  @timezones [
    "UTC",
    "America/New_York",
    "America/Chicago",
    "America/Denver",
    "America/Los_Angeles",
    "America/Toronto",
    "Europe/London",
    "Europe/Berlin",
    "Asia/Tokyo",
    "Australia/Sydney"
  ]

  @weekdays [{1, "Mon"}, {2, "Tue"}, {3, "Wed"}, {4, "Thu"}, {5, "Fri"}, {6, "Sat"}, {7, "Sun"}]

  def index(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="schedules"
      title="Schedules"
      subtitle="Actions that run on their own — no browser needed."
    >
      <:actions>
        <a href="/schedules/new" class="bs-btn bs-btn-primary">+ New schedule</a>
      </:actions>

      <.schedule_table schedules={@schedules} return_to="/schedules" />

      <h2 id="recent-runs" class="mt-10 text-2xl font-extrabold">Recent runs</h2>
      <p class="mt-1 text-sm" style="color: var(--bs-muted)">
        Scheduled and manual runs across your apps, newest first.
      </p>
      <div class="mt-4">
        <.run_history runs={@recent_runs} show_schedule={true} />
      </div>
    </Layouts.app>
    """
  end

  def new(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="schedules"
      title="New schedule"
      subtitle="Invoke an app action on a cadence."
    >
      <section class="bs-card max-w-3xl">
        <.schedule_form
          action="/schedules"
          schedule={@schedule}
          changeset={@changeset}
          params={@params}
          apps={@apps}
          return_to={@return_to}
          submit_label="Create schedule"
        />
      </section>
    </Layouts.app>
    """
  end

  def edit(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="schedules"
      title={"Edit schedule — #{@schedule.name}"}
      subtitle={"#{@schedule.space.name} / #{@schedule.app.name} · action #{@schedule.action_name}"}
    >
      <section class="bs-card max-w-3xl">
        <.schedule_form
          action={"/schedules/#{@schedule.id}"}
          method="put"
          schedule={@schedule}
          changeset={@changeset}
          params={@params}
          apps={nil}
          return_to={@return_to}
          submit_label="Save schedule"
        />
      </section>

      <h2 class="mt-10 text-2xl font-extrabold">Run history</h2>
      <div class="mt-4 max-w-5xl">
        <.run_history runs={@runs} show_schedule={false} />
      </div>
    </Layouts.app>
    """
  end

  @doc "Table of schedules with next run, status, and actions."
  attr :schedules, :list, required: true
  attr :return_to, :string, default: "/schedules"

  def schedule_table(assigns) do
    ~H"""
    <div :if={@schedules == []} class="bs-card text-center py-12">
      <p class="text-lg font-bold">No schedules yet</p>
      <p class="mt-1" style="color: var(--bs-muted)">
        Create one to run an app action daily, on an interval, or from a cron expression.
      </p>
      <a href="/schedules/new" class="bs-btn bs-btn-primary mt-5">New schedule</a>
    </div>
    <div :if={@schedules != []} class="bs-table-wrap">
      <table class="bs-table">
        <thead>
          <tr>
            <th>Schedule</th><th>Cadence</th><th>Next run</th><th>Last run</th><th>Status</th><th>
            </th>
          </tr>
        </thead>
        <tbody>
          <tr :for={schedule <- @schedules}>
            <td>
              <span class="font-bold">{schedule.name}</span>
              <span class="block text-sm" style="color: var(--bs-muted)">
                {schedule.app.name} · {schedule.action_name}
              </span>
            </td>
            <td>{describe(schedule)}</td>
            <td>
              <%= if schedule.next_run_at do %>
                {format_in_tz(schedule.next_run_at, schedule.timezone)}
                <span class="block text-sm" style="color: var(--bs-muted)">
                  {format_utc(schedule.next_run_at)}
                </span>
              <% else %>
                <span style="color: var(--bs-muted)">—</span>
              <% end %>
            </td>
            <td>
              <%= if schedule.last_run_at do %>
                {format_in_tz(schedule.last_run_at, schedule.timezone)}
              <% else %>
                <span style="color: var(--bs-muted)">Never</span>
              <% end %>
            </td>
            <td>
              <.status_pill status={if schedule.enabled, do: :enabled, else: :disabled} />
            </td>
            <td>
              <div class="flex flex-wrap gap-2 justify-end">
                <form action={"/schedules/#{schedule.id}/run"} method="post">
                  <.csrf_input />
                  <input type="hidden" name="return_to" value={@return_to} />
                  <button class="bs-btn bs-btn-sm">Run now</button>
                </form>
                <a
                  href={"/schedules/#{schedule.id}/edit?return_to=#{URI.encode_www_form(@return_to)}"}
                  class="bs-btn bs-btn-sm"
                >
                  Edit
                </a>
                <form action={"/schedules/#{schedule.id}/toggle"} method="post">
                  <.csrf_input />
                  <input type="hidden" name="return_to" value={@return_to} />
                  <input
                    type="hidden"
                    name="enabled"
                    value={if schedule.enabled, do: "false", else: "true"}
                  />
                  <button class="bs-btn bs-btn-sm">
                    {if schedule.enabled, do: "Disable", else: "Enable"}
                  </button>
                </form>
                <form action={"/schedules/#{schedule.id}"} method="post">
                  <.csrf_input />
                  <input type="hidden" name="_method" value="delete" />
                  <input type="hidden" name="return_to" value={@return_to} />
                  <button
                    class="bs-btn bs-btn-sm bs-btn-danger"
                    onclick={"return confirm('Delete schedule #{schedule.name}? Its run history is retained.')"}
                  >
                    Delete
                  </button>
                </form>
              </div>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc "Run history table with input/output/error per run."
  attr :runs, :list, required: true
  attr :show_schedule, :boolean, default: false

  def run_history(assigns) do
    ~H"""
    <div :if={@runs == []} class="bs-card text-center py-10">
      <p style="color: var(--bs-muted)">No runs yet. Runs appear here with their input and output.</p>
    </div>
    <div :if={@runs != []} class="bs-table-wrap">
      <table class="bs-table">
        <thead>
          <tr>
            <th>When (UTC)</th>
            <th :if={@show_schedule}>Schedule</th>
            <th>Status</th><th>Duration</th><th>Input / output</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={run <- @runs}>
            <td>
              {format_utc(run.scheduled_for)}
              <span class="block text-sm" style="color: var(--bs-muted)">{run.trigger}</span>
            </td>
            <td :if={@show_schedule}>
              {(run.schedule && run.schedule.name) || run.schedule_name || "Deleted schedule"}
              <span :if={run.schedule} class="block text-sm" style="color: var(--bs-muted)">
                {run.schedule.app.name} · {run.schedule.action_name}
              </span>
              <span :if={!run.schedule} class="block text-sm" style="color: var(--bs-muted)">
                Schedule deleted — history retained
              </span>
            </td>
            <td><.status_pill status={run.status} /></td>
            <td>{if run.duration_ms, do: "#{run.duration_ms} ms", else: "—"}</td>
            <td>
              <details>
                <summary class="cursor-pointer text-sm font-semibold">Input</summary>
                <pre class="bs-json">{Jason.encode!(run.input, pretty: true)}</pre>
              </details>
              <details :if={run.output_json}>
                <summary class="cursor-pointer text-sm font-semibold">Output</summary>
                <pre class="bs-json">{pretty_json(run.output_json)}</pre>
              </details>
              <p :if={run.error} class="text-sm mt-1" style="color: var(--bs-red)">{run.error}</p>
              <p :if={run.webhook_status} class="text-sm mt-1" style="color: var(--bs-muted)">
                Webhook: {run.webhook_status}{if run.webhook_status_code,
                  do: " (HTTP #{run.webhook_status_code})"}{if run.webhook_error,
                  do: " — #{run.webhook_error}"}
              </p>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end

  @doc """
  Create/edit form. `apps` non-nil renders an app picker (global
  page); otherwise `fixed_space`/`fixed_app` pin the target (app tab)
  or the schedule's own app (edit).
  """
  attr :action, :string, required: true
  attr :method, :string, default: nil
  attr :schedule, :any, default: nil
  attr :changeset, :any, default: nil
  attr :params, :map, default: %{}
  attr :apps, :any, default: nil
  attr :fixed_space, :any, default: nil
  attr :fixed_app, :any, default: nil
  attr :return_to, :string, default: "/schedules"
  attr :submit_label, :string, default: "Save schedule"

  def schedule_form(assigns) do
    assigns =
      assigns
      |> assign(:timezones, @timezones)
      |> assign(:weekdays, @weekdays)

    ~H"""
    <.changeset_errors changeset={@changeset} />
    <form action={@action} method="post" id="schedule-form">
      <.csrf_input />
      <input :if={@method} type="hidden" name="_method" value={@method} />
      <input type="hidden" name="return_to" value={@return_to} />
      <input type="hidden" name="schedule[days_of_week_present]" value="true" />

      <div :if={@apps} class="bs-field">
        <label class="bs-label" for="schedule-app">App</label>
        <select id="schedule-app" class="bs-select" name="schedule[app_ref]" required>
          <option value="">Choose an app…</option>
          <option
            :for={app <- @apps}
            value={"#{app.space_id}:#{app.id}"}
            selected={@params["app_ref"] == "#{app.space_id}:#{app.id}"}
          >
            {app.space.name} / {app.name}
          </option>
        </select>
        <p :if={@apps == []} class="bs-hint">Create an app first, then schedule its actions.</p>
      </div>
      <div :if={@fixed_app}>
        <input type="hidden" name="schedule[space_id]" value={@fixed_space.id} />
        <input type="hidden" name="schedule[app_id]" value={@fixed_app.id} />
      </div>

      <div class="grid gap-4 md:grid-cols-2">
        <div class="bs-field">
          <label class="bs-label" for="schedule-name">Name</label>
          <input
            id="schedule-name"
            class="bs-input"
            name="schedule[name]"
            value={field(@params, @schedule, "name")}
            placeholder="Morning refresh"
            required
          />
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-action">Action name</label>
          <input
            id="schedule-action"
            class="bs-input"
            name="schedule[action_name]"
            value={field(@params, @schedule, "action_name")}
            placeholder="refreshDashboard"
            required
          />
          <p class="bs-hint">An action exported by the app's server code.</p>
        </div>
      </div>

      <div class="bs-field">
        <label class="bs-label" for="schedule-args">Arguments (JSON object)</label>
        <textarea id="schedule-args" class="bs-textarea" name="schedule[args_json]" rows="3">{args_value(@params, @schedule)}</textarea>
        <p class="bs-hint">Passed to the action as its args. Max 16 KiB. Use {"{}"} for none.</p>
      </div>

      <div class="grid gap-4 md:grid-cols-2">
        <div class="bs-field">
          <label class="bs-label" for="schedule-kind">Kind</label>
          <select id="schedule-kind" class="bs-select" name="schedule[kind]">
            <option
              :for={
                {value, label} <- [
                  {"daily", "Daily"},
                  {"weekly", "Weekly"},
                  {"monthly", "Monthly"},
                  {"interval", "Interval"},
                  {"one_time", "One time"},
                  {"cron", "Cron expression"}
                ]
              }
              value={value}
              selected={field(@params, @schedule, "kind", "daily") == value}
            >
              {label}
            </option>
          </select>
          <p class="bs-hint">Only the fields for the chosen kind are used.</p>
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-timezone">Timezone (IANA)</label>
          <input
            id="schedule-timezone"
            class="bs-input"
            name="schedule[timezone]"
            value={field(@params, @schedule, "timezone", "UTC")}
            list="schedule-timezones"
          />
          <datalist id="schedule-timezones">
            <option :for={tz <- @timezones} value={tz}></option>
          </datalist>
          <p class="bs-hint">
            Daily/weekly/monthly/cron and one-time times are read in this zone; DST is handled.
          </p>
        </div>
      </div>

      <div class="grid gap-4 md:grid-cols-2">
        <div class="bs-field">
          <label class="bs-label" for="schedule-time">Time of day (daily/weekly/monthly)</label>
          <input
            id="schedule-time"
            class="bs-input"
            type="time"
            name="schedule[time_of_day]"
            value={time_value(@params, @schedule)}
          />
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-run-at">Run at (one time, in timezone above)</label>
          <input
            id="schedule-run-at"
            class="bs-input"
            type="datetime-local"
            name="schedule[run_at_local]"
            value={run_at_value(@params, @schedule)}
          />
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-interval">Interval seconds (interval, min 60)</label>
          <input
            id="schedule-interval"
            class="bs-input"
            type="number"
            min="60"
            name="schedule[interval_seconds]"
            value={field(@params, @schedule, "interval_seconds")}
            placeholder="3600"
          />
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-dom">Day of month (monthly, 1–31)</label>
          <input
            id="schedule-dom"
            class="bs-input"
            type="number"
            min="1"
            max="31"
            name="schedule[day_of_month]"
            value={field(@params, @schedule, "day_of_month")}
            placeholder="1"
          />
          <p class="bs-hint">Months without that day are skipped.</p>
        </div>
      </div>

      <div class="bs-field">
        <span class="bs-label">Weekdays (weekly)</span>
        <div class="flex flex-wrap gap-3">
          <label :for={{value, label} <- @weekdays} class="bs-mode">
            <input
              type="checkbox"
              name="schedule[days_of_week][]"
              value={value}
              checked={day_checked?(@params, @schedule, value)}
            />
            {label}
          </label>
        </div>
      </div>

      <div class="bs-field">
        <label class="bs-label" for="schedule-cron">Cron expression (cron)</label>
        <input
          id="schedule-cron"
          class="bs-input"
          name="schedule[cron_expression]"
          value={field(@params, @schedule, "cron_expression")}
          placeholder="*/15 9-17 * * MON-FRI"
        />
        <p class="bs-hint">
          Five fields: minute hour day-of-month month day-of-week. Supports *, lists, ranges, steps.
        </p>
      </div>

      <div class="grid gap-4 md:grid-cols-3">
        <div class="bs-field">
          <label class="bs-label" for="schedule-enabled">Enabled</label>
          <select id="schedule-enabled" class="bs-select" name="schedule[enabled]">
            <option value="true" selected={enabled_value(@params, @schedule) == "true"}>
              Enabled
            </option>
            <option value="false" selected={enabled_value(@params, @schedule) == "false"}>
              Disabled
            </option>
          </select>
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-overlap">If previous run still running</label>
          <select id="schedule-overlap" class="bs-select" name="schedule[overlap_policy]">
            <option
              value="skip"
              selected={field(@params, @schedule, "overlap_policy", "skip") == "skip"}
            >
              Skip this occurrence
            </option>
            <option
              value="allow"
              selected={field(@params, @schedule, "overlap_policy", "skip") == "allow"}
            >
              Run anyway (overlap)
            </option>
          </select>
        </div>
        <div class="bs-field">
          <label class="bs-label" for="schedule-missed">If server was down (missed runs)</label>
          <select id="schedule-missed" class="bs-select" name="schedule[missed_run_policy]">
            <option
              value="run_once"
              selected={field(@params, @schedule, "missed_run_policy", "run_once") == "run_once"}
            >
              Run once on return
            </option>
            <option
              value="skip"
              selected={field(@params, @schedule, "missed_run_policy", "run_once") == "skip"}
            >
              Skip missed runs
            </option>
          </select>
        </div>
      </div>

      <div class="bs-field">
        <label class="bs-label" for="schedule-webhook">Notification webhook URL (optional)</label>
        <input
          id="schedule-webhook"
          class="bs-input"
          name="schedule[webhook_url]"
          value={field(@params, @schedule, "webhook_url")}
          placeholder="https://example.com/hooks/spacestead or http://192.168.1.10:8123/hook"
        />
        <p class="bs-hint">
          After each run finishes (success or failure), Spacestead POSTs a JSON
          summary here. Delivery status is recorded separately from the run
          result. LAN addresses are allowed — only add endpoints you trust.
        </p>
      </div>

      <button class="bs-btn bs-btn-primary">{@submit_label}</button>
    </form>
    """
  end

  # --- Display helpers ---

  @doc "Human cadence summary, e.g. \"Daily at 07:30 America/New_York\"."
  def describe(schedule) do
    case schedule.kind do
      :one_time ->
        "Once at #{format_in_tz(schedule.run_at, schedule.timezone)}"

      :interval ->
        "Every #{schedule.interval_seconds}s"

      :daily ->
        "Daily at #{time_label(schedule.time_of_day)} #{schedule.timezone}"

      :weekly ->
        "Weekly #{weekday_labels(schedule)} at #{time_label(schedule.time_of_day)} #{schedule.timezone}"

      :monthly ->
        "Monthly on day #{schedule.day_of_month} at #{time_label(schedule.time_of_day)} #{schedule.timezone}"

      :cron ->
        "Cron #{schedule.cron_expression} #{schedule.timezone}"
    end
  end

  def format_in_tz(nil, _timezone), do: "—"

  def format_in_tz(datetime, timezone) do
    case DateTime.shift_zone(datetime, timezone) do
      {:ok, local} -> Calendar.strftime(local, "%Y-%m-%d %H:%M") <> " " <> timezone
      _ -> format_utc(datetime)
    end
  end

  def format_utc(nil), do: "—"
  def format_utc(datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M UTC")

  defp time_label(nil), do: "—"
  defp time_label(time), do: Calendar.strftime(time, "%H:%M")

  defp weekday_labels(schedule) do
    labels = Map.new(@weekdays)
    schedule |> Timing.days_of_week() |> Enum.map_join(", ", &labels[&1])
  end

  defp pretty_json(json) do
    case Jason.decode(json) do
      {:ok, value} -> Jason.encode!(value, pretty: true)
      _ -> json
    end
  end

  # --- Form value helpers (submitted params win over stored values) ---

  defp field(params, schedule, key, default \\ nil) do
    cond do
      Map.has_key?(params, key) and params[key] not in [nil, ""] ->
        to_string(params[key])

      schedule ->
        case Map.get(schedule, String.to_existing_atom(key)) do
          nil -> default
          value -> to_string(value)
        end

      true ->
        default
    end
  end

  defp args_value(params, schedule) do
    cond do
      is_binary(params["args_json"]) -> params["args_json"]
      schedule -> Jason.encode!(schedule.args, pretty: true)
      true -> "{}"
    end
  end

  defp time_value(params, schedule) do
    cond do
      is_binary(params["time_of_day"]) and params["time_of_day"] != "" ->
        params["time_of_day"]

      schedule && schedule.time_of_day ->
        Calendar.strftime(schedule.time_of_day, "%H:%M")

      true ->
        "07:30"
    end
  end

  defp run_at_value(params, schedule) do
    cond do
      is_binary(params["run_at_local"]) ->
        params["run_at_local"]

      schedule && schedule.run_at ->
        case DateTime.shift_zone(schedule.run_at, schedule.timezone) do
          {:ok, local} -> Calendar.strftime(local, "%Y-%m-%dT%H:%M")
          _ -> nil
        end

      true ->
        nil
    end
  end

  defp day_checked?(params, schedule, value) do
    cond do
      is_list(params["days_of_week"]) ->
        to_string(value) in Enum.map(params["days_of_week"], &to_string/1)

      schedule ->
        value in Timing.days_of_week(schedule)

      true ->
        value in 1..5
    end
  end

  defp enabled_value(params, schedule) do
    cond do
      params["enabled"] in ["true", "false"] -> params["enabled"]
      schedule -> to_string(schedule.enabled)
      true -> "true"
    end
  end
end
