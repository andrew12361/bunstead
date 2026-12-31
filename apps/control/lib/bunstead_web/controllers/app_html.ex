defmodule BunsteadWeb.AppHTML do
  use BunsteadWeb, :html
  import BunsteadWeb.FormHelpers

  def index(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title="Apps"
      subtitle={@space.name}
    >
      <div class="grid gap-5 md:grid-cols-2 xl:grid-cols-3">
        <.project_card :for={app <- @apps} app={app} />
        <div :if={@apps == []} class="bs-card md:col-span-2 xl:col-span-3 text-center py-12">
          <p class="text-lg font-bold">No apps yet</p>
          <a href={~p"/spaces/#{@space.id}/apps/new"} class="bs-btn bs-btn-primary mt-5">New app</a>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @doc """
  App workspace shell. Preview/Code/Data/Logs/Versions/Schedules and the
  Plan/Build/Chat panel are the Stage 3/4/5 surfaces, shown disabled and
  labeled — never as working controls — until those stages land.
  """
  def show(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title={@app.name}
      subtitle={"#{@space.name} / #{@app.slug}"}
    >
      <:actions>
        <span class="bs-btn bs-off" aria-disabled="true" title="Publishing arrives in Stage 3">
          Publish <span class="bs-stage">Stage 3</span>
        </span>
      </:actions>

      <div class="bs-tabs" role="tablist">
        <span class="bs-tab bs-active">Preview</span>
        <span class="bs-tab bs-off">Code <span class="bs-stage">Stage 4</span></span>
        <span class="bs-tab bs-off">Data <span class="bs-stage">Stage 3</span></span>
        <span class="bs-tab bs-off">Logs <span class="bs-stage">Stage 3</span></span>
        <span class="bs-tab bs-off">Versions <span class="bs-stage">Stage 4</span></span>
        <span class="bs-tab bs-off">Schedules <span class="bs-stage">Stage 5</span></span>
        <a href={~p"/spaces/#{@space.id}/apps/#{@app.id}/edit"} class="bs-tab">Settings</a>
      </div>

      <div class="mt-6 grid gap-6 xl:grid-cols-[380px_minmax(0,1fr)]">
        <section class="bs-card">
          <div class="flex gap-2">
            <button class="bs-mode" disabled title="Plan mode arrives in Stage 4">Plan</button>
            <button class="bs-mode bs-on" disabled title="Build mode arrives in Stage 4">Build</button>
            <button class="bs-mode" disabled title="Chat mode arrives in Stage 4">Chat</button>
            <span class="bs-stage self-center">Stage 4</span>
          </div>
          <div class="mt-6 space-y-5 text-[15px]">
            <div>
              <p class="font-bold" style="color: var(--bs-muted)">Project</p>
              <p class="mt-1 flex items-center gap-2">
                <.status_pill status={@app.status} />
                <span style="color: var(--bs-muted)">
                  {if @app.current_version, do: @app.current_version, else: "Not deployed"}
                </span>
              </p>
            </div>
            <div :if={@app.description}>
              <p class="font-bold" style="color: var(--bs-muted)">Prompt / description</p>
              <p class="mt-1">{@app.description}</p>
            </div>
            <p style="color: var(--bs-muted)">
              This is a registry record. Bun execution and deployment arrive in Stage 3;
              prompt-to-app generation in Stage 4.
            </p>
          </div>
          <div
            class="mt-8 rounded-2xl p-4"
            style="background: var(--bs-panel-2);border:1px solid var(--bs-line)"
          >
            <p style="color: var(--bs-muted)">Ask for a change…</p>
            <div class="mt-4 flex items-center justify-between">
              <span class="bs-stage">AI builder · Stage 4</span>
              <button class="bs-btn bs-btn-primary bs-btn-sm" disabled>Send</button>
            </div>
          </div>
        </section>

        <section>
          <div class="bs-preview-frame">
            <div class="bs-preview-bar">
              <i></i><i></i><i></i>
              <span class="ml-2">apps/{@app.slug} — not running yet</span>
            </div>
            <div class="py-20 text-center px-6">
              <p class="text-2xl font-extrabold">{@app.name}</p>
              <p class="mt-2" style="color: var(--bs-muted)">
                Live preview arrives with the Bun runtime in Stage 3.
              </p>
              <a href={~p"/spaces/#{@space.id}/apps/#{@app.id}/edit"} class="bs-btn mt-6">Edit project</a>
            </div>
          </div>
          <div class="bs-log mt-5">
            <span style="color: var(--bs-yellow);font-weight:700">Logs</span><br />
            [registry] {@app.slug} · status={@app.status} · version={@app.current_version || "none"}<br />
            [runner] not started — Stage 3
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  def new(assigns),
    do:
      form_page(
        assign(assigns, title: "New app", action: "/spaces/#{assigns.space.id}/apps", app: nil)
      )

  def edit(assigns),
    do:
      form_page(
        assign(assigns,
          title: "Edit app",
          action: "/spaces/#{assigns.space.id}/apps/#{assigns.app.id}"
        )
      )

  defp form_page(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title={@title}
      subtitle={@space.name}
    >
      <section class="bs-card max-w-xl">
        <.changeset_errors changeset={@changeset} />
        <form action={@action} method="post" id="app-form">
          <.csrf_input />
          <input :if={@app} type="hidden" name="_method" value="put" />
          <div class="bs-field">
            <label class="bs-label" for="app-name">Name</label>
            <input
              id="app-name"
              class="bs-input"
              name="app[name]"
              value={@params["name"] || (@app && @app.name)}
              required
            />
          </div>
          <div class="bs-field">
            <label class="bs-label" for="app-slug">Slug</label>
            <input
              id="app-slug"
              class="bs-input"
              name="app[slug]"
              value={@params["slug"] || (@app && @app.slug)}
              placeholder="auto-from-name"
            />
          </div>
          <div class="bs-field">
            <label class="bs-label" for="app-description">Description / prompt</label>
            <textarea id="app-description" class="bs-textarea" name="app[description]" rows="4">{@params["description"] || (@app && @app.description)}</textarea>
          </div>
          <div class="bs-field">
            <label class="bs-label" for="app-status">Status</label>
            <select id="app-status" class="bs-select" name="app[status]">
              <option
                :for={status <- [:draft, :ready, :deployed, :archived]}
                value={status}
                selected={
                  (@params["status"] || (@app && to_string(@app.status)) || "draft") ==
                    to_string(status)
                }
              >
                {status}
              </option>
            </select>
            <p class="bs-hint">
              Registry status only until the Stage 3 runtime deploys real versions.
            </p>
          </div>
          <div class="bs-field">
            <label class="bs-label" for="app-version">Current version placeholder</label>
            <input
              id="app-version"
              class="bs-input"
              name="app[current_version]"
              value={@params["current_version"] || (@app && @app.current_version)}
              placeholder="Not deployed"
            />
          </div>
          <button class="bs-btn bs-btn-primary">Save app</button>
        </form>
        <form
          :if={@app}
          action={~p"/spaces/#{@space.id}/apps/#{@app.id}"}
          method="post"
          class="mt-8 pt-6"
          style="border-top:1px solid var(--bs-line)"
        >
          <.csrf_input /><input type="hidden" name="_method" value="delete" />
          <button
            class="bs-btn bs-btn-danger"
            onclick="return confirm('Delete this app registry record?')"
          >
            Delete app
          </button>
        </form>
      </section>
    </Layouts.app>
    """
  end
end
