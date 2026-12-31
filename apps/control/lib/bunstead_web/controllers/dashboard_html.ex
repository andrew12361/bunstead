defmodule BunsteadWeb.DashboardHTML do
  use BunsteadWeb, :html
  import BunsteadWeb.FormHelpers

  @chips [
    {"Dashboard", "Build a dashboard that tracks "},
    {"Tracker", "Build a tracker for "},
    {"Family tool", "Build a family tool that "},
    {"Homelab monitor", "Build a homelab monitor that shows "},
    {"Import code", "Import existing code for "}
  ]

  def home(assigns) do
    assigns = Map.put(assigns, :chips, @chips)

    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="home"
      title="What do you want to build?"
      subtitle="Describe it. Bunstead builds, runs and schedules it on your server."
    >
      <form action="/prompt" method="post" id="prompt-form" class="bs-prompt">
        <.csrf_input />
        <textarea
          id="prompt-body"
          name="prompt[body]"
          placeholder="Build a dashboard that tracks…"
          required
        ></textarea>
        <div class="mt-4 flex flex-wrap items-center gap-2">
          <button
            :for={{label, seed} <- @chips}
            type="button"
            class="bs-chip"
            data-prompt-seed={seed}
          >
            {label}
          </button>
          <span class="ml-auto flex items-center gap-3">
            <select
              :if={length(@spaces) > 1}
              name="prompt[space_id]"
              class="bs-select"
              style="width:auto;padding:8px 12px"
              aria-label="Space"
            >
              <option :for={space <- @spaces} value={space.id}>{space.name}</option>
            </select>
            <button class="bs-btn bs-btn-primary">Build →</button>
          </span>
        </div>
        <p class="bs-hint mt-3">
          Stage 2: submitting creates a draft project from your prompt.
          AI generation arrives in Stage 4, app runtime in Stage 3.
        </p>
      </form>

      <div class="mt-10 flex items-end justify-between">
        <h2 class="text-2xl font-extrabold">Your projects</h2>
        <a href="/spaces" class="bs-link text-sm">All spaces →</a>
      </div>
      <div class="mt-5 grid gap-5 md:grid-cols-2 xl:grid-cols-3">
        <.project_card :for={app <- @recent_apps} app={app} space_name={app.space.name} />
        <div :if={@recent_apps == []} class="bs-card md:col-span-2 xl:col-span-3 text-center py-12">
          <p class="text-lg font-bold">No projects yet</p>
          <p class="mt-1" style="color: var(--bs-muted)">
            Describe one above, or register an app manually in a space.
          </p>
        </div>
      </div>

      <h2 class="mt-12 text-2xl font-extrabold">Spaces</h2>
      <div class="mt-5 grid gap-5 md:grid-cols-2 xl:grid-cols-3">
        <article :for={space <- @spaces} class="bs-card">
          <h3 class="text-lg font-bold">{space.name}</h3>
          <p class="text-sm mt-0.5" style="color: var(--bs-muted)">
            /{space.slug} · {length(space.apps)} {if length(space.apps) == 1, do: "app", else: "apps"}
          </p>
          <p :if={space.description} class="text-sm mt-2" style="color: var(--bs-muted)">
            {space.description}
          </p>
          <div class="mt-5 flex gap-2">
            <a href={~p"/spaces/#{space.id}"} class="bs-btn bs-btn-sm bs-btn-primary">Open</a>
            <a href={~p"/spaces/#{space.id}/apps/new"} class="bs-btn bs-btn-sm">New app</a>
          </div>
        </article>
        <a href="/spaces/new" class="bs-card text-center py-10" style="color: var(--bs-muted)">
          <span class="text-2xl font-bold" style="color: var(--bs-yellow)">+</span>
          <span class="block mt-1 font-semibold">New space</span>
          <span class="block text-sm mt-1">Separate apps &amp; data</span>
        </a>
      </div>
    </Layouts.app>
    """
  end

  def settings(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="settings"
      title="Settings"
      subtitle="Workspace, people, AI providers, secrets and backups."
    >
      <div class="grid gap-5 md:grid-cols-2">
        <a href="#general" class="bs-card">
          <h2 class="text-xl font-bold">General</h2>
          <p class="mt-1" style="color: var(--bs-muted)">Instance name, account, registration</p>
          <span class="bs-pill bs-pill-ready mt-4">{@settings.instance_name}</span>
        </a>
        <%= if @current_user.role == :admin do %>
          <a href="/admin" class="bs-card">
            <h2 class="text-xl font-bold">People &amp; invites</h2>
            <p class="mt-1" style="color: var(--bs-muted)">Admins, members, invite links, roles</p>
            <span class="bs-pill bs-pill-deployed mt-4">
              {@user_count} {if @user_count == 1, do: "member", else: "members"} · {@pending_invites} pending invites
            </span>
          </a>
        <% else %>
          <div class="bs-card bs-off">
            <h2 class="text-xl font-bold">People &amp; invites</h2>
            <p class="mt-1" style="color: var(--bs-muted)">Managed by an admin</p>
            <span class="bs-stage mt-4 inline-block">Admin only</span>
          </div>
        <% end %>
        <div class="bs-card bs-off">
          <h2 class="text-xl font-bold">AI providers</h2>
          <p class="mt-1" style="color: var(--bs-muted)">Models, API keys, budgets, defaults</p>
          <span class="bs-stage mt-4 inline-block">Stage 4</span>
        </div>
        <div class="bs-card bs-off">
          <h2 class="text-xl font-bold">Secrets</h2>
          <p class="mt-1" style="color: var(--bs-muted)">Encrypted app secrets &amp; connectors</p>
          <span class="bs-stage mt-4 inline-block">Stage 4</span>
        </div>
        <div class="bs-card">
          <h2 class="text-xl font-bold">Backups</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Boot-time control-database snapshots are kept automatically (newest 5).
            Restore UI and full export arrive later.
          </p>
          <span class="bs-stage mt-4 inline-block">Restore UI · Stage 6</span>
        </div>
        <div class="bs-card">
          <h2 class="text-xl font-bold">Security</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Invite-only registration, Argon2 passwords, revocable sessions,
            login rate limiting and lockout are active.
          </p>
          <span class="bs-stage mt-4 inline-block">Audit log · Stage 6</span>
        </div>
        <div class="bs-card">
          <h2 class="text-xl font-bold">System</h2>
          <p class="mt-1" style="color: var(--bs-muted)">Version, storage, updates, health</p>
          <a href="/health" class="bs-link text-sm mt-4 inline-block">Health endpoint →</a>
        </div>
      </div>

      <section id="general" class="bs-card mt-8 max-w-2xl">
        <h2 class="text-xl font-bold">General</h2>
        <p class="mt-3 font-semibold">{@current_user.display_name}</p>
        <p style="color: var(--bs-muted)">{@current_user.email} · {@current_user.role}</p>
        <p class="mt-4 text-sm" style="color: var(--bs-muted)">Registration is invite-only.</p>
        <.changeset_errors changeset={@changeset} />
        <form
          :if={@current_user.role == :admin}
          action="/settings"
          method="post"
          id="settings-form"
          class="mt-5"
        >
          <.csrf_input />
          <div class="bs-field">
            <label class="bs-label" for="instance-name">Instance name</label>
            <input
              id="instance-name"
              class="bs-input"
              name="settings[instance_name]"
              value={@settings.instance_name}
              required
            />
          </div>
          <button class="bs-btn bs-btn-primary">Save settings</button>
        </form>
        <p :if={@current_user.role != :admin} class="mt-4">
          Instance name: {@settings.instance_name}
        </p>
      </section>
    </Layouts.app>
    """
  end
end
