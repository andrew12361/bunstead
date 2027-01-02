defmodule SpacesteadWeb.Layouts do
  @moduledoc """
  Spacestead shell layouts. Design language: docs/design.md
  (Postman-influenced tool UI: top bar with instance switcher + global
  search, collections-style tree sidebar, tabbed workspace, bottom
  status bar; bottom navigation on mobile).
  """
  use SpacesteadWeb, :html

  embed_templates "layouts/*"

  @doc """
  Authenticated app shell: top bar, tree sidebar, page header, status bar,
  and a mobile bottom nav. The sidebar tree maps spaces → apps the way
  API tools map collections → requests, with color-coded status dots.
  """
  attr :flash, :map, required: true
  attr :current_user, :any, default: nil
  attr :current_scope, :map, default: nil
  attr :active, :string, default: nil
  attr :title, :string, default: "Spacestead"
  attr :subtitle, :string, default: nil
  slot :actions
  slot :inner_block, required: true

  def app(assigns) do
    assigns =
      assigns
      |> assign(
        :spaces,
        if(assigns.current_user,
          do: Spacestead.Spaces.list_spaces(assigns.current_user),
          else: []
        )
      )
      |> assign(:instance_name, Spacestead.Settings.get().instance_name)

    ~H"""
    <div class="bs-shell" id="bs-shell">
      <%!-- Top bar: instance switcher · global search · actions · account --%>
      <header class="bs-topbar-global">
        <button
          type="button"
          class="bs-icon-btn bs-collapse-btn"
          id="bs-collapse"
          aria-label="Toggle sidebar"
          title="Toggle sidebar"
        >
          <.icon name="hero-bars-3" class="size-5" />
        </button>
        <a href="/" class="bs-logo" aria-label="Spacestead home">S</a>
        <a href="/spaces" class="bs-instance" title="Instance">
          <b>Spacestead</b>
          <span :if={@instance_name != "Spacestead"}>{@instance_name}</span>
          <.icon name="hero-chevron-down" class="size-4 bs-chev" />
        </a>

        <div class="bs-global-search">
          <form action="/search" method="get" role="search">
            <span class="bs-search-icon"><.icon name="hero-magnifying-glass" class="size-4" /></span>
            <input
              id="bs-global-search"
              name="q"
              placeholder="Search spaces, apps, schedules"
              aria-label="Search spaces, apps, schedules"
              autocomplete="off"
            />
            <span class="bs-kbd">Ctrl K</span>
          </form>
        </div>

        <div class="bs-top-actions">
          <a href="/search" class="bs-icon-btn bs-search-icon-btn" aria-label="Search">
            <.icon name="hero-magnifying-glass" class="size-5" />
          </a>
          <a
            :if={@current_user && @current_user.role == :admin}
            href="/admin"
            class="bs-btn bs-btn-sm"
          >
            Invite
          </a>
          <a href={new_app_href(@spaces)} class="bs-btn bs-btn-primary bs-btn-sm">
            <.icon name="hero-plus" class="size-4" /> New app
          </a>
          <details :if={@current_user} class="bs-account">
            <summary aria-label="Account menu">
              <span class="bs-avatar">{initial(@current_user.display_name)}</span>
            </summary>
            <div class="bs-menu">
              <div class="bs-menu-head">
                <b>{@current_user.display_name}</b>
                <span>{@current_user.email} · {@current_user.role}</span>
              </div>
              <a href="/settings"><.icon name="hero-cog-6-tooth" class="size-4" /> Settings</a>
              <a :if={@current_user.role == :admin} href="/admin">
                <.icon name="hero-users" class="size-4" /> People &amp; invites
              </a>
              <form action="/logout" method="post">
                <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
                <button type="submit">
                  <.icon name="hero-arrow-right-start-on-rectangle" class="size-4" /> Log out
                </button>
              </form>
            </div>
          </details>
        </div>
      </header>

      <%!-- Sidebar: nav + spaces/apps tree (collections → requests) --%>
      <aside class="bs-sidebar" aria-label="Workspace">
        <div class="bs-side-scroll">
          <div class="bs-side-filter">
            <span class="bs-search-icon"><.icon name="hero-magnifying-glass" class="size-4" /></span>
            <input
              id="bs-tree-filter"
              type="search"
              placeholder="Filter spaces and apps"
              aria-label="Filter spaces and apps"
              autocomplete="off"
            />
          </div>
          <nav>
            <.nav_item href="/" icon="hero-home" label="Home" active={@active == "home"} />
            <.nav_item
              href="/spaces"
              icon="hero-squares-2x2"
              label="Projects"
              active={@active == "projects"}
              count={app_count(@spaces)}
            />
            <.nav_item
              href="/templates"
              icon="hero-rectangle-group"
              label="Templates"
              active={@active == "templates"}
            />
            <.nav_item
              href="/schedules"
              icon="hero-calendar-days"
              label="Schedules"
              active={@active == "schedules"}
            />
            <.nav_item
              href="/schedules#recent-runs"
              icon="hero-clock"
              label="Activity"
              active={@active == "activity"}
            />
            <%= if @current_user && @current_user.role == :admin do %>
              <.nav_item href="/admin" icon="hero-users" label="People" active={@active == "people"} />
            <% else %>
              <.nav_item icon="hero-users" label="People" stage="Admin" />
            <% end %>
            <.nav_item
              href="/settings"
              icon="hero-cog-6-tooth"
              label="Settings"
              active={@active == "settings"}
            />
          </nav>

          <p class="bs-side-label">
            Spaces
            <a href="/spaces/new" aria-label="New space" title="New space">
              <.icon name="hero-plus" class="size-4" />
            </a>
          </p>
          <div id="bs-tree">
            <details :for={space <- @spaces} class="bs-tree-space" open data-tree={space.name}>
              <summary>
                <span class="bs-chev"><.icon name="hero-chevron-right" class="size-4" /></span>
                <.icon name="hero-folder" class="size-4" />
                <span class="bs-tree-name">{space.name}</span>
                <span class="bs-nav-count">{length(space.apps)}</span>
              </summary>
              <div class="bs-tree-apps">
                <a
                  :for={app <- space.apps}
                  href={~p"/spaces/#{space.id}/apps/#{app.id}"}
                  class="bs-tree-app"
                  data-tree={app.name}
                  title={"#{app.name} · #{app.status}"}
                >
                  <span class={"bs-dot bs-dot-#{app.status}"}></span>
                  <span class="bs-tree-name">{app.name}</span>
                </a>
                <p :if={space.apps == []} class="bs-tree-empty">No apps yet</p>
                <a href={~p"/spaces/#{space.id}/apps/new"} class="bs-tree-app">
                  <.icon name="hero-plus" class="size-4" />
                  <span class="bs-tree-name">New app</span>
                </a>
              </div>
            </details>
            <a href="/spaces/new" class="bs-tree-app" style="color: var(--bs-muted)">
              <.icon name="hero-plus" class="size-4" />
              <span class="bs-tree-name">New space</span>
            </a>
          </div>
        </div>
        <div class="bs-side-foot">
          <span class="bs-health-dot"></span>
          <span>Server healthy · {app_count(@spaces)} apps</span>
        </div>
      </aside>

      <%!-- Main --%>
      <div class="bs-main">
        <header class="bs-pagehead">
          <div>
            <h1>{@title}</h1>
            <p :if={@subtitle} class="bs-sub">{@subtitle}</p>
          </div>
          <div :if={@actions != []} class="bs-page-actions">
            {render_slot(@actions)}
          </div>
        </header>
        <main class="bs-content">
          {render_slot(@inner_block)}
        </main>
      </div>

      <%!-- Bottom status bar --%>
      <footer class="bs-statusbar">
        <span class="bs-sb-item"><span class="bs-health-dot"></span> Healthy</span>
        <span class="bs-sb-item">{length(@spaces)} spaces · {app_count(@spaces)} apps</span>
        <span class="bs-sb-right">
          <a href="/schedules">Scheduler</a>
          <a href="/settings/system">System</a>
          <span>Spacestead · self-hosted</span>
        </span>
      </footer>

      <%!-- Mobile bottom navigation --%>
      <nav class="bs-bottomnav" aria-label="Primary">
        <.bottom_item href="/" icon="hero-home" label="Home" active={@active == "home"} />
        <.bottom_item
          href="/spaces"
          icon="hero-squares-2x2"
          label="Apps"
          active={@active == "projects"}
        />
        <.bottom_item
          href="/schedules"
          icon="hero-calendar-days"
          label="Schedules"
          active={@active == "schedules" or @active == "activity"}
        />
        <.bottom_item
          href="/search"
          icon="hero-magnifying-glass"
          label="Search"
          active={@active == "search"}
        />
        <.bottom_item
          href="/settings"
          icon="hero-cog-6-tooth"
          label="Settings"
          active={@active == "settings"}
        />
      </nav>
    </div>
    <.flash_group flash={@flash} />
    """
  end

  attr :href, :string, default: nil
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :stage, :string, default: nil
  attr :count, :integer, default: nil

  defp nav_item(assigns) do
    ~H"""
    <%= if @href do %>
      <a href={@href} class={["bs-nav-item", @active && "bs-active"]}>
        <.icon name={@icon} class="size-5" /> {@label}
        <span :if={@count} class="bs-nav-count">{@count}</span>
      </a>
    <% else %>
      <span class="bs-nav-item bs-off" aria-disabled="true" title={"#{@label} — #{@stage}"}>
        <.icon name={@icon} class="size-5" /> {@label}
        <span class="bs-stage">{@stage}</span>
      </span>
    <% end %>
    """
  end

  attr :href, :string, required: true
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false

  defp bottom_item(assigns) do
    ~H"""
    <a href={@href} class={@active && "bs-active"}>
      <.icon name={@icon} class="size-6" />
      <span>{@label}</span>
    </a>
    """
  end

  @doc "Split-screen layout for setup / login / register."
  attr :flash, :map, required: true
  slot :inner_block, required: true

  def auth(assigns) do
    ~H"""
    <div class="bs-auth">
      <section class="bs-auth-brand">
        <span class="bs-logo" style="width:36px;height:36px;font-size:19px;border-radius:9px">S</span>
        <h2 class="mt-10 text-[34px] font-extrabold leading-[1.15] tracking-tight">
          Your homestead<br />for AI-built apps.
        </h2>
        <div class="bs-checks mt-8">
          <p class="bs-check"><b>✓</b> Prompt → app, on your own server</p>
          <p class="bs-check"><b>✓</b> Each app: Bun runtime + its own SQLite DB</p>
          <p class="bs-check"><b>✓</b> Versions, schedules, backups built in</p>
          <p class="bs-check"><b>✓</b> Invite-only household accounts</p>
        </div>
        <div class="bs-auth-health">
          <p>
            <span class="bs-health-dot" style="display:inline-block;margin-right:8px"></span><b>Server healthy</b>
          </p>
          <p class="mt-1">Self-hosted · your data stays on your hardware</p>
        </div>
      </section>
      <section class="bs-auth-form">
        <div>{render_slot(@inner_block)}</div>
      </section>
    </div>
    <.flash_group flash={@flash} />
    """
  end

  defp app_count(spaces), do: Enum.reduce(spaces, 0, fn s, acc -> acc + length(s.apps) end)
  defp new_app_href([space | _]), do: "/spaces/#{space.id}/apps/new"
  defp new_app_href([]), do: "/spaces/new"

  defp initial(name) do
    name |> to_string() |> String.trim() |> String.first() |> Kernel.||("S") |> String.upcase()
  end

  @doc """
  Shows the flash group with standard titles and content.
  """
  attr :flash, :map, required: true
  attr :id, :string, default: "flash-group"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title="We can't find the internet"
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Attempting to reconnect
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title="Something went wrong!"
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Attempting to reconnect
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end
end
