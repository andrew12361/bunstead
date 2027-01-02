defmodule SpacesteadWeb.Layouts do
  @moduledoc """
  Spacestead shell layouts. Design language: docs/design.md
  (white + orange on warm cream; icon rail + sidebar + topbar).
  """
  use SpacesteadWeb, :html

  embed_templates "layouts/*"

  @space_colors ["#dd6b20", "#2f855a", "#b7791f", "#9b2c2c", "#6b46c1"]

  @doc """
  Authenticated app shell: icon rail, sidebar navigation, topbar.

  Future-stage nav items render disabled with a stage badge — they must
  never look functional before the stage that implements them.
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
    <div class="bs-shell">
      <div class="bs-rail">
        <a href="/" class="bs-logo" aria-label="Spacestead home">S</a>
        <a href="/" class={["bs-rail-link", @active == "home" && "bs-active"]} title="Home">
          <.icon name="hero-home" class="size-6" />
        </a>
        <a
          href="/spaces"
          class={["bs-rail-link", @active == "projects" && "bs-active"]}
          title="Projects"
        >
          <.icon name="hero-squares-2x2" class="size-6" />
        </a>
        <a
          href="/templates"
          class={["bs-rail-link", @active == "templates" && "bs-active"]}
          title="Templates"
        >
          <.icon name="hero-rectangle-group" class="size-6" />
        </a>
        <a
          :if={@current_user && @current_user.role == :admin}
          href="/admin"
          class={["bs-rail-link", @active == "people" && "bs-active"]}
          title="People"
        >
          <.icon name="hero-users" class="size-6" />
        </a>
        <a
          href="/settings"
          class={["bs-rail-link", @active == "settings" && "bs-active"]}
          title="Settings"
        >
          <.icon name="hero-cog-6-tooth" class="size-6" />
        </a>
      </div>

      <aside class="bs-sidebar">
        <div>
          <p class="text-[22px] font-extrabold leading-tight">
            <span style="color: var(--bs-orange-bright); font-size: 0.55em; vertical-align: 0.35em">●</span>
            Spacestead
          </p>
          <p class="text-sm" style="color: var(--bs-muted)">{@instance_name}</p>
        </div>
        <form action="/search" method="get">
          <input class="bs-search" name="q" placeholder="Search spaces, apps, schedules" />
        </form>
        <nav>
          <.nav_item href="/" icon="hero-home" label="Home" active={@active == "home"} />
          <.nav_item
            href="/spaces"
            icon="hero-squares-2x2"
            label="Projects"
            active={@active == "projects"}
          />
          <.nav_item
            href="/templates"
            icon="hero-rectangle-group"
            label="Templates"
            active={@active == "templates"}
          />
          <.nav_item
            href="/schedules#recent-runs"
            icon="hero-clock"
            label="Activity"
            active={@active == "activity"}
          />
          <.nav_item
            href="/schedules"
            icon="hero-calendar-days"
            label="Schedules"
            active={@active == "schedules"}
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

        <p class="bs-side-label">SPACES</p>
        <div>
          <a
            :for={{space, i} <- Enum.with_index(@spaces)}
            href={~p"/spaces/#{space.id}"}
            class="bs-space-row"
          >
            <span class="bs-dot" style={"background: #{space_color(i)}"}></span>
            <span>
              <span class="block text-[15px] font-medium leading-tight">{space.name}</span>
              <span class="block text-[13px]" style="color: var(--bs-muted)">
                {length(space.apps)} {if length(space.apps) == 1, do: "app", else: "apps"}
              </span>
            </span>
          </a>
          <a href="/spaces/new" class="bs-space-row" style="color: var(--bs-muted)">
            <.icon name="hero-plus" class="size-4 mt-1" />
            <span class="text-[15px]">New space</span>
          </a>
        </div>

        <div class="bs-health">
          <p class="font-bold" style="color: var(--bs-green)">
            <span class="bs-dot inline-block mr-2" style="background: var(--bs-green)"></span>Server healthy
          </p>
          <p class="text-sm mt-1" style="color: var(--bs-muted)">
            {app_count(@spaces)} apps · Stage 5 scheduling
          </p>
        </div>

        <div :if={@current_user} class="bs-user">
          <p class="font-semibold text-[15px]">{@current_user.display_name}</p>
          <p class="truncate text-sm" style="color: var(--bs-muted)">{@current_user.email}</p>
          <form action="/logout" method="post" class="mt-2">
            <input type="hidden" name="_csrf_token" value={Phoenix.Controller.get_csrf_token()} />
            <button class="text-sm font-semibold" style="color: var(--bs-muted)">Log out</button>
          </form>
        </div>
      </aside>

      <div class="bs-main">
        <header class="bs-topbar">
          <div>
            <h1>{@title}</h1>
            <p :if={@subtitle} class="bs-sub">{@subtitle}</p>
          </div>
          <div class="flex flex-wrap gap-3">
            {render_slot(@actions)}
            <a :if={@current_user && @current_user.role == :admin} href="/admin" class="bs-btn">Invite</a>
            <a href={new_app_href(@spaces)} class="bs-btn bs-btn-primary">+ New app</a>
          </div>
        </header>
        <main class="bs-content">
          {render_slot(@inner_block)}
        </main>
      </div>
    </div>
    <.flash_group flash={@flash} />
    """
  end

  attr :href, :string, default: nil
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :active, :boolean, default: false
  attr :stage, :string, default: nil

  defp nav_item(assigns) do
    ~H"""
    <%= if @href do %>
      <a href={@href} class={["bs-nav-item", @active && "bs-active"]}>
        <.icon name={@icon} class="size-5" /> {@label}
      </a>
    <% else %>
      <span class="bs-nav-item bs-off" aria-disabled="true" title={"#{@label} — #{@stage}"}>
        <.icon name={@icon} class="size-5" /> {@label}
        <span class="bs-stage">{@stage}</span>
      </span>
    <% end %>
    """
  end

  @doc "Split-screen layout for setup / login / register."
  attr :flash, :map, required: true
  slot :inner_block, required: true

  def auth(assigns) do
    ~H"""
    <div class="bs-auth">
      <section class="bs-auth-brand">
        <span class="bs-logo" style="width:48px;height:48px;font-size:26px;border-radius:13px">S</span>
        <h2 class="mt-14 text-[44px] font-extrabold leading-[1.12] tracking-tight">
          Your homestead<br />for AI-built apps.
        </h2>
        <div class="mt-12">
          <p class="bs-check"><b>✓</b> Prompt → app, on your own server</p>
          <p class="bs-check"><b>✓</b> Each app: Bun runtime + its own SQLite DB</p>
          <p class="bs-check"><b>✓</b> Versions, schedules, backups built in</p>
          <p class="bs-check"><b>✓</b> Invite-only household accounts</p>
        </div>
        <div class="bs-card mt-auto">
          <p class="font-bold" style="color: var(--bs-green)">
            <span class="bs-dot inline-block mr-2" style="background: var(--bs-green)"></span>Server healthy
          </p>
          <p class="text-sm mt-2" style="color: var(--bs-muted)">
            Self-hosted · your data stays on your hardware
          </p>
        </div>
      </section>
      <section class="bs-auth-form">
        <div>{render_slot(@inner_block)}</div>
      </section>
    </div>
    <.flash_group flash={@flash} />
    """
  end

  defp space_color(i), do: Enum.at(@space_colors, rem(i, length(@space_colors)))
  defp app_count(spaces), do: Enum.reduce(spaces, 0, fn s, acc -> acc + length(s.apps) end)
  defp new_app_href([space | _]), do: "/spaces/#{space.id}/apps/new"
  defp new_app_href([]), do: "/spaces/new"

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
