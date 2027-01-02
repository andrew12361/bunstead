defmodule SpacesteadWeb.DashboardHTML do
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers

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
      subtitle="Describe it. Spacestead builds, runs and schedules it on your server."
    >
      <form action="/prompt" method="post" id="prompt-form" class="bs-prompt">
        <.csrf_input />
        <div class="bs-prompt-bar">
          <span class="bs-method">BUILD</span>
          <span>New app from a prompt</span>
          <span class="ml-auto" style="color: var(--bs-faint)">
            {if @ai_configured, do: "AI builder ready", else: "AI not configured"}
          </span>
        </div>
        <textarea
          id="prompt-body"
          name="prompt[body]"
          placeholder="Build a dashboard that tracks…"
          required
        ></textarea>
        <div class="bs-prompt-foot flex flex-wrap items-center gap-2">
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
        <p class="bs-hint" style="padding: 0 16px 14px; margin-top: 0">
          <%= if @ai_configured do %>
            Submitting creates the project and the AI builder builds it on Bun
            with its own SQLite database. You can watch, edit by prompt, and roll back.
          <% else %>
            No AI provider configured yet — submitting creates a draft project.
            An admin can configure one in <a href="/settings#ai" class="bs-link">Settings → AI providers</a>.
          <% end %>
        </p>
      </form>

      <div class="bs-section-head">
        <h2>Your projects</h2>
        <span class="flex gap-4"><a href="/search" class="bs-link text-sm">Search</a><a
          href="/spaces"
          class="bs-link text-sm"
        >All spaces →</a></span>
      </div>
      <div class="grid gap-5 md:grid-cols-2 xl:grid-cols-3">
        <.project_card :for={app <- @recent_apps} app={app} space_name={app.space.name} />
        <div :if={@recent_apps == []} class="bs-card md:col-span-2 xl:col-span-3 text-center py-12">
          <p class="text-lg font-bold">No projects yet</p>
          <p class="mt-1" style="color: var(--bs-muted)">
            Describe one above, or start from a default app below — each one
            deploys in one click with demo data.
          </p>
        </div>
      </div>

      <div class="bs-section-head">
        <h2>Default apps</h2>
        <a href="/templates" class="bs-link text-sm">Template gallery →</a>
      </div>
      <div class="grid gap-5 sm:grid-cols-2 xl:grid-cols-3">
        <article :for={template <- @default_templates} class="bs-card bs-app-card">
          <a href={"/templates#template-#{template.id}"} class="bs-app-thumb-wrap">
            <img
              src={"/templates/#{template.id}/preview.jpg"}
              alt={"Screenshot of #{template.name}"}
              class="bs-app-thumb"
              loading="lazy"
              onerror="this.closest('.bs-app-thumb-wrap').remove()"
            />
          </a>
          <div class="bs-app-card-head">
            <span style="min-width:0">
              <h3>{template.name}</h3>
              <span class="bs-app-meta">{template.tagline}</span>
            </span>
          </div>
          <p class="text-sm mt-2 line-clamp-2" style="color: var(--bs-muted)">
            {template.description}
          </p>
          <div class="bs-app-card-foot">
            <span class="flex flex-wrap gap-1">
              <span :for={f <- template.features} class="bs-pill">{f}</span>
            </span>
            <a href={"/templates#template-#{template.id}"} class="bs-btn bs-btn-sm bs-btn-primary">
              Deploy
            </a>
          </div>
        </article>
      </div>

      <div class="bs-section-head">
        <h2>Spaces</h2>
      </div>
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
          <span class="text-2xl font-bold" style="color: var(--bs-orange-strong)">+</span>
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
      subtitle="Workspace, people, AI providers, schedules, secrets and backups."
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
        <a href="#ai" class="bs-card">
          <h2 class="text-xl font-bold">AI providers</h2>
          <p class="mt-1" style="color: var(--bs-muted)">Models, API keys, budgets, defaults</p>
          <span class={"bs-pill mt-4 #{if @ai_configured, do: "bs-pill-deployed", else: "bs-pill-draft"}"}>
            {if @ai_configured,
              do: "#{@ai_config.provider} · #{@ai_config.model}",
              else: "Not configured"}
          </span>
        </a>
        <a href="/settings/secrets" class="bs-card">
          <h2 class="text-xl font-bold">Secrets</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Encrypted per-app secrets, injected into app workers; app export lives here too.
          </p>
          <span class="bs-pill bs-pill-deployed mt-4">Active</span>
        </a>
        <a href="/schedules" class="bs-card">
          <h2 class="text-xl font-bold">Schedules</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Daily, interval, one-time and cron runs of app actions, with run history.
          </p>
          <span class="bs-pill bs-pill-deployed mt-4">Stage 5 · active</span>
        </a>
        <a href="/settings/backups" class="bs-card">
          <h2 class="text-xl font-bold">Backups</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Boot-time snapshots (newest 5), manual snapshots, download, and the
            documented restore procedure.
          </p>
          <span class="bs-pill bs-pill-deployed mt-4">Active</span>
        </a>
        <a href="/settings/audit" class="bs-card">
          <h2 class="text-xl font-bold">Security &amp; audit log</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Invite-only registration, Argon2 passwords, revocable sessions,
            login rate limiting — and the audit log of platform actions.
          </p>
          <span class="bs-pill bs-pill-deployed mt-4">Audit log · active</span>
        </a>
        <a href="/settings/system" class="bs-card">
          <h2 class="text-xl font-bold">System</h2>
          <p class="mt-1" style="color: var(--bs-muted)">
            Counts, storage, worker status and health.
          </p>
          <span class="bs-pill bs-pill-deployed mt-4">Active</span>
        </a>
        <a href="/search" class="bs-card">
          <h2 class="text-xl font-bold">Search</h2>
          <p class="mt-1" style="color: var(--bs-muted)">Find your spaces, apps and schedules.</p>
          <span class="bs-pill bs-pill-deployed mt-4">Active</span>
        </a>
      </div>

      <section id="ai" class="bs-card mt-8 max-w-2xl">
        <h2 class="text-xl font-bold">AI providers</h2>
        <p class="mt-1 text-sm" style="color: var(--bs-muted)">
          The builder uses this provider for Plan / Build / Chat. The API key is
          stored encrypted and never shown again. Environment variables
          (SPACESTEAD_AI_*) override these settings.
        </p>
        <%= if @current_user.role == :admin do %>
          <p :if={@ai_usage} class="mt-4 text-sm">
            This month: {@ai_usage.runs} runs · {@ai_usage.input_tokens + @ai_usage.output_tokens} tokens · est. {Spacestead.AI.Provider.format_usd(
              @ai_usage.cost_microusd
            )} of {Spacestead.AI.Provider.format_usd(@ai_config.monthly_budget_cents * 10_000)} budget
            <span :if={@ai_usage[:cost_estimate_label]} style="color: var(--bs-muted)">
              ({@ai_usage.cost_estimate_label})
            </span>
          </p>
          <form action="/settings/ai" method="post" id="ai-settings-form" class="mt-5">
            <.csrf_input />
            <div class="bs-field">
              <label class="bs-label" for="ai-provider">Provider</label>
              <select id="ai-provider" class="bs-select" name="ai[ai_provider]">
                <option value="anthropic" selected={@ai_config.provider == "anthropic"}>
                  Anthropic
                </option>
                <option value="openai" selected={@ai_config.provider == "openai"}>OpenAI</option>
                <option
                  value="openai_compatible"
                  selected={@ai_config.provider == "openai_compatible"}
                >
                  OpenAI-compatible (incl. local models)
                </option>
              </select>
            </div>
            <div class="bs-field">
              <label class="bs-label" for="ai-model">Model</label>
              <input
                id="ai-model"
                class="bs-input"
                name="ai[ai_model]"
                value={@ai_config.model}
                placeholder="claude-sonnet-4-5"
              />
            </div>
            <div class="bs-field">
              <label class="bs-label" for="ai-base-url">Base URL (optional)</label>
              <input
                id="ai-base-url"
                class="bs-input"
                name="ai[ai_base_url]"
                value={@ai_config.base_url}
                placeholder="http://localhost:11434/v1 for a local model"
              />
            </div>
            <div class="bs-field">
              <label class="bs-label" for="ai-api-key">API key</label>
              <input
                id="ai-api-key"
                class="bs-input"
                type="password"
                name="ai[api_key]"
                placeholder={
                  if @ai_masked_key,
                    do: "Saved #{@ai_masked_key} — leave blank to keep",
                    else: "Paste API key"
                }
                autocomplete="off"
              />
              <label class="bs-hint">
                <input type="checkbox" name="ai[clear_api_key]" value="true" /> Clear saved key
              </label>
            </div>
            <div class="bs-field">
              <label class="bs-label" for="ai-budget">Monthly budget cap (USD, 0 = no cap)</label>
              <input
                id="ai-budget"
                class="bs-input"
                type="number"
                step="0.01"
                min="0"
                name="ai[ai_monthly_budget_cents]"
                value={@ai_config.monthly_budget_cents / 100}
              />
            </div>
            <div class="bs-field">
              <label>
                <input
                  type="checkbox"
                  name="ai[ai_confirm_before_deploy]"
                  value="true"
                  checked={@ai_config.confirm_before_deploy}
                /> Confirm before deploying builder versions
                <span style="color: var(--bs-muted)">(default: auto-deploy, rollback available)</span>
              </label>
            </div>
            <button class="bs-btn bs-btn-primary">Save AI settings</button>
          </form>
          <form action="/settings/ai/test" method="post" class="mt-3">
            <.csrf_input />
            <button class="bs-btn">Test connection</button>
          </form>
        <% else %>
          <p class="mt-4" style="color: var(--bs-muted)">
            {if @ai_configured,
              do: "Configured: #{@ai_config.provider} · #{@ai_config.model}",
              else: "Not configured yet — ask an admin."}
          </p>
        <% end %>
      </section>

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
