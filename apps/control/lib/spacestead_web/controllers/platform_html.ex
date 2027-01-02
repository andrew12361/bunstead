defmodule SpacesteadWeb.PlatformHTML do
  @moduledoc """
  Platform pages: search, secrets, backups, audit log, system.
  Plain server-rendered forms using the existing design classes;
  secret values are masked and never rendered back.
  """
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers
  alias Spacestead.Platform
  alias Spacestead.Secrets

  # --- Search ------------------------------------------------------------------

  def search(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="search"
      title="Search"
      subtitle="Your spaces, apps and schedules."
    >
      <form action="/search" method="get" id="search-form" class="bs-card max-w-2xl">
        <div class="bs-field">
          <label class="bs-label" for="search-q">Search</label>
          <input
            id="search-q"
            class="bs-input"
            type="search"
            name="q"
            value={@results.query}
            placeholder="App, space or schedule name…"
            autofocus
          />
        </div>
        <button class="bs-btn bs-btn-primary">Search</button>
      </form>

      <%= if @results.query != "" do %>
        <h2 class="mt-10 text-2xl font-extrabold">Spaces</h2>
        <div class="mt-4 grid gap-5 md:grid-cols-2 xl:grid-cols-3">
          <article :for={space <- @results.spaces} class="bs-card">
            <h3 class="text-lg font-bold">{space.name}</h3>
            <p class="text-sm" style="color: var(--bs-muted)">/{space.slug}</p>
            <p :if={space.description} class="text-sm mt-2" style="color: var(--bs-muted)">
              {space.description}
            </p>
            <a href={~p"/spaces/#{space.id}"} class="bs-btn bs-btn-sm bs-btn-primary mt-4">Open</a>
          </article>
          <p :if={@results.spaces == []} style="color: var(--bs-muted)">No spaces match.</p>
        </div>

        <h2 class="mt-10 text-2xl font-extrabold">Apps</h2>
        <div class="mt-4 grid gap-5 md:grid-cols-2 xl:grid-cols-3">
          <.project_card :for={app <- @results.apps} app={app} space_name={app.space.name} />
          <p :if={@results.apps == []} style="color: var(--bs-muted)">No apps match.</p>
        </div>

        <h2 class="mt-10 text-2xl font-extrabold">Schedules</h2>
        <div class="mt-4 max-w-3xl">
          <article :for={schedule <- @results.schedules} class="bs-card mb-4">
            <h3 class="text-lg font-bold">{schedule.name}</h3>
            <p class="text-sm" style="color: var(--bs-muted)">
              {schedule.space.name} / {schedule.app.name} · action {schedule.action_name} · {if schedule.enabled,
                do: "enabled",
                else: "disabled"}
            </p>
            <a href={~p"/schedules/#{schedule.id}/edit"} class="bs-btn bs-btn-sm mt-4">Edit</a>
          </article>
          <p :if={@results.schedules == []} style="color: var(--bs-muted)">No schedules match.</p>
        </div>
      <% end %>
    </Layouts.app>
    """
  end

  # --- Secrets -------------------------------------------------------------------

  def secrets_hub(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="settings"
      title="App secrets"
      subtitle="Encrypted per-app values, injected into each app's worker as SPACESTEAD_SECRET_<NAME>."
    >
      <div class="max-w-3xl">
        <article :for={entry <- @apps} class="bs-card mb-4">
          <h2 class="text-lg font-bold">{entry.app.space.name} / {entry.app.name}</h2>
          <p class="text-sm" style="color: var(--bs-muted)">
            {entry.secret_count} {if entry.secret_count == 1, do: "secret", else: "secrets"}
          </p>
          <a
            href={~p"/spaces/#{entry.app.space_id}/apps/#{entry.app.id}/secrets"}
            class="bs-btn bs-btn-sm bs-btn-primary mt-4"
          >
            Manage secrets
          </a>
          <a
            href={~p"/spaces/#{entry.app.space_id}/apps/#{entry.app.id}/export"}
            class="bs-btn bs-btn-sm mt-4"
          >
            Export app (.zip)
          </a>
        </article>
        <div :if={@apps == []} class="bs-card text-center py-12">
          <p class="text-lg font-bold">No apps yet</p>
          <p class="mt-1" style="color: var(--bs-muted)">
            Create an app first, then add its secrets.
          </p>
        </div>
      </div>
    </Layouts.app>
    """
  end

  def app_secrets(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="settings"
      title={"Secrets — #{@app.name}"}
      subtitle={"#{@space.name} / #{@app.name} · encrypted at rest, never shown again"}
    >
      <section class="bs-card max-w-3xl">
        <h2 class="text-xl font-bold">Stored secrets</h2>
        <p class="mt-1 text-sm" style="color: var(--bs-muted)">
          Values are write-only. The app reads them from its worker environment as
          <code>SPACESTEAD_SECRET_&lt;NAME&gt;</code>
          (for example <code>process.env.SPACESTEAD_SECRET_API_KEY</code>).
          Saving or deleting a secret restarts the app worker on its next request.
          Secrets are never included in app exports.
        </p>
        <div :if={@secrets == []} class="mt-5" style="color: var(--bs-muted)">
          No secrets for this app yet.
        </div>
        <div class="bs-table-wrap mt-4">
          <table :if={@secrets != []} class="bs-table mt-5">
            <thead>
              <tr>
                <th>Name</th><th>Value</th><th>Updated</th><th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={secret <- @secrets}>
                <td><code>SPACESTEAD_SECRET_{secret.name}</code></td>
                <td>{Secrets.masked(secret)}</td>
                <td>{format_utc(secret.updated_at)}</td>
                <td>
                  <form
                    action={~p"/spaces/#{@space.id}/apps/#{@app.id}/secrets/#{secret.id}/delete"}
                    method="post"
                  >
                    <.csrf_input />
                    <button
                      class="bs-btn bs-btn-sm bs-btn-danger"
                      onclick={"return confirm('Delete secret #{secret.name}? The app will lose it on next start.')"}
                    >
                      Delete
                    </button>
                  </form>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="bs-card mt-8 max-w-3xl">
        <h2 class="text-xl font-bold">Add or replace a secret</h2>
        <.changeset_errors changeset={@changeset} />
        <form
          action={~p"/spaces/#{@space.id}/apps/#{@app.id}/secrets"}
          method="post"
          id="secret-form"
          class="mt-5"
        >
          <.csrf_input />
          <div class="bs-field">
            <label class="bs-label" for="secret-name">Name</label>
            <input
              id="secret-name"
              class="bs-input"
              name="secret[name]"
              placeholder="API_KEY"
              required
            />
            <p class="bs-hint">
              Letters, digits and underscores; stored upper-case. Reusing a name replaces its value.
            </p>
          </div>
          <div class="bs-field">
            <label class="bs-label" for="secret-value">Value</label>
            <input
              id="secret-value"
              class="bs-input"
              type="password"
              name="secret[value]"
              placeholder="Paste secret value"
              autocomplete="off"
              required
            />
          </div>
          <button class="bs-btn bs-btn-primary">Save secret</button>
        </form>
        <p class="mt-5">
          <a href={~p"/spaces/#{@space.id}/apps/#{@app.id}"} class="bs-link">← Back to app</a>
          · <a href="/settings/secrets" class="bs-link">All app secrets</a>
          ·
          <a href={~p"/spaces/#{@space.id}/apps/#{@app.id}/export"} class="bs-link">Export app (.zip)</a>
        </p>
      </section>
    </Layouts.app>
    """
  end

  # --- Backups ---------------------------------------------------------------------

  def backups(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="settings"
      title="Backups"
      subtitle="Consistent control-database snapshots (SQLite VACUUM INTO)."
    >
      <section class="bs-card max-w-3xl">
        <h2 class="text-xl font-bold">Snapshots</h2>
        <p class="mt-1 text-sm" style="color: var(--bs-muted)">
          Boot snapshots are taken automatically before migrations (newest 5 kept).
          A snapshot covers the control database only — users, spaces, app registry,
          schedules, builder history, audit log, and encrypted keys/secrets. It does
          not include app source or per-app databases; back up the whole <code>/data</code>
          volume for those. Creating and downloading snapshots is admin-only.
        </p>
        <form :if={@admin?} action="/settings/backups" method="post" class="mt-5">
          <.csrf_input />
          <button class="bs-btn bs-btn-primary" id="create-snapshot">Create snapshot now</button>
        </form>
        <p :if={not @admin?} class="mt-5 text-sm" style="color: var(--bs-muted)">
          Only admins can create or download snapshots.
        </p>
        <div :if={@snapshots == []} class="mt-5" style="color: var(--bs-muted)">
          No snapshots yet.
        </div>
        <div class="bs-table-wrap mt-4">
          <table :if={@snapshots != []} class="bs-table mt-5">
            <thead>
              <tr>
                <th>Snapshot</th><th>Kind</th><th>Size</th><th>Created (UTC)</th><th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={snapshot <- @snapshots}>
                <td><code>{snapshot.name}</code></td>
                <td>{snapshot.kind}</td>
                <td>{Platform.format_bytes(snapshot.bytes)}</td>
                <td>{format_utc(snapshot.modified_at)}</td>
                <td>
                  <a
                    :if={@admin?}
                    href={~p"/settings/backups/#{snapshot.name}/download"}
                    class="bs-btn bs-btn-sm"
                  >
                    Download
                  </a>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="bs-card mt-8 max-w-3xl">
        <h2 class="text-xl font-bold">Restore (manual procedure)</h2>
        <p class="mt-1 text-sm" style="color: var(--bs-muted)">
          There is deliberately no one-click restore: replacing the live control
          database under a running server is not safe. To restore a snapshot:
        </p>
        <ol class="list-decimal pl-5 mt-3 text-sm">
          <li>Stop the Spacestead container.</li>
          <li>
            Keep a copy of the current <code>/data</code>
            volume, then replace the control database
            (<code>/data/control/spacestead.db</code>, or <code>bunstead.db</code>
            on pre-rename installs) with the snapshot file. Remove any <code>-wal</code>/<code>-shm</code>
            sidecar files for it.
          </li>
          <li>
            Start the container with the same <code>SECRET_KEY_BASE</code>
            — encrypted provider keys and app secrets only decrypt with the
            original secret. Migrations run at boot if the snapshot predates them.
          </li>
          <li>Sign in and check spaces, apps and schedules before relying on it.</li>
        </ol>
        <p class="mt-3 text-sm" style="color: var(--bs-muted)">
          For a full restore including app source and data, restore the whole <code>/data</code>
          volume from your server backup instead.
        </p>
      </section>
    </Layouts.app>
    """
  end

  # --- Audit -------------------------------------------------------------------------

  def audit(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="settings"
      title="Audit log"
      subtitle={
        if @current_user.role == :admin,
          do: "All recorded platform actions, newest first.",
          else: "Your recorded platform actions, newest first."
      }
    >
      <div :if={@audit.entries == []} class="bs-card text-center py-12">
        <p style="color: var(--bs-muted)">No audit entries yet.</p>
      </div>
      <div :if={@audit.entries != []} class="bs-table-wrap">
        <table class="bs-table">
          <thead>
            <tr>
              <th>When (UTC)</th><th>Actor</th><th>Action</th><th>App</th><th>Details</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={entry <- @audit.entries}>
              <td>{format_utc(entry.inserted_at)}</td>
              <td>{if entry.user, do: entry.user.email, else: "system"}</td>
              <td><code>{entry.action}</code></td>
              <td>{if entry.app, do: entry.app.name, else: "—"}</td>
              <td><code class="text-sm">{Jason.encode!(entry.details)}</code></td>
            </tr>
          </tbody>
        </table>
      </div>
      <p class="mt-5 text-sm" style="color: var(--bs-muted)">
        Page {@audit.page} of {@audit.total_pages} · {@audit.total} entries
        <span :if={@audit.page > 1}>
          · <a href={~p"/settings/audit?page=#{@audit.page - 1}"} class="bs-link">← Newer</a>
        </span>
        <span :if={@audit.page < @audit.total_pages}>
          · <a href={~p"/settings/audit?page=#{@audit.page + 1}"} class="bs-link">Older →</a>
        </span>
      </p>
    </Layouts.app>
    """
  end

  # --- System --------------------------------------------------------------------------

  def system(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="settings"
      title="System"
      subtitle={
        if @summary.admin?,
          do: "Instance-wide counts, storage and worker status.",
          else: "Your counts, storage and worker status."
      }
    >
      <div class="grid gap-5 md:grid-cols-2 xl:grid-cols-4">
        <.stat :if={@summary.counts.users} label="Users" value={@summary.counts.users} />
        <.stat label="Spaces" value={@summary.counts.spaces} />
        <.stat label="Apps" value={@summary.counts.apps} />
        <.stat label="App versions" value={@summary.counts.versions} />
        <.stat label="Schedules" value={@summary.counts.schedules} />
        <.stat label="Schedule runs" value={@summary.counts.schedule_runs} />
        <.stat label="Audit entries" value={@summary.counts.audit_entries} />
        <.stat label="Workers running" value={@summary.workers.running} />
      </div>

      <section class="bs-card mt-8 max-w-3xl">
        <h2 class="text-xl font-bold">Health &amp; storage</h2>
        <div class="bs-table-wrap mt-4">
          <table class="bs-table mt-4">
            <tbody>
              <tr>
                <td>Version</td><td>{@summary.version}</td>
              </tr>
              <tr>
                <td>Control database</td>
                <td>
                  {if @summary.database_ok?, do: "ok", else: "unavailable"} · {Platform.format_bytes(
                    @summary.control_db_bytes
                  )}
                </td>
              </tr>
              <tr>
                <td>Per-app databases (total)</td>
                <td>{Platform.format_bytes(@summary.app_dbs_bytes)}</td>
              </tr>
              <tr>
                <td>Uptime</td><td>{format_uptime(@summary.uptime_seconds)}</td>
              </tr>
              <tr>
                <td>Health endpoint</td>
                <td><a href="/health" class="bs-link">/health</a></td>
              </tr>
            </tbody>
          </table>
        </div>
        <div :if={@summary.workers.workers != []} class="mt-5">
          <h3 class="font-bold">Running workers</h3>
          <ul class="mt-2 text-sm">
            <li :for={worker <- @summary.workers.workers}>
              <code>{worker.app_id}</code> — {worker.status}
            </li>
          </ul>
        </div>
        <p class="mt-5 text-sm" style="color: var(--bs-muted)">
          Workers start on demand and stop after an idle timeout, so zero running
          workers is normal. This page is a point-in-time summary, not a metrics
          time series.
        </p>
      </section>
    </Layouts.app>
    """
  end

  attr :label, :string, required: true
  attr :value, :any, required: true

  defp stat(assigns) do
    ~H"""
    <div class="bs-card">
      <p class="text-sm" style="color: var(--bs-muted)">{@label}</p>
      <p class="text-3xl font-extrabold mt-1">{@value}</p>
    </div>
    """
  end

  defp format_utc(nil), do: "—"
  defp format_utc(datetime), do: Calendar.strftime(datetime, "%Y-%m-%d %H:%M UTC")

  defp format_uptime(seconds) when seconds < 3600, do: "#{div(seconds, 60)} min"
  defp format_uptime(seconds) when seconds < 86_400, do: "#{div(seconds, 3600)} h"
  defp format_uptime(seconds), do: "#{div(seconds, 86_400)} d #{rem(div(seconds, 3600), 24)} h"
end
