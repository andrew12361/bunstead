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

  @doc "App workspace: real Preview/Code/Data/Logs/Versions (Stage 3); chat Stage 4, schedules Stage 5."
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
        <form action={~p"/spaces/#{@space.id}/apps/#{@app.id}/deploy"} method="post">
          <.csrf_input />
          <button class="bs-btn bs-btn-primary">
            {if @version, do: "Publish new version", else: "Deploy template"}
          </button>
        </form>
      </:actions>

      <div class="bs-tabs" role="tablist">
        <a
          :for={tab <- ~w(preview code data logs versions)}
          href={~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=#{tab}"}
          class={"bs-tab #{if @tab == tab, do: "bs-active"}"}
        >{String.capitalize(tab)}</a>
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
                <span :if={@worker_status == :running} class="bs-pill bs-pill-deployed">Running</span>
                <span style="color: var(--bs-muted)">
                  {if @version,
                    do: "v#{@version.version} · worker #{@worker_status}",
                    else: "Not deployed"}
                </span>
              </p>
            </div>
            <div :if={@app.description}>
              <p class="font-bold" style="color: var(--bs-muted)">Prompt / description</p>
              <p class="mt-1">{@app.description}</p>
            </div>
            <p style="color: var(--bs-muted)">
              Stage 3 runtime: template app on Bun with its own SQLite database.
              Prompt-to-app generation arrives in Stage 4.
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
          <%= case @tab do %>
            <% "code" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">
                  Source {if @version, do: "(v#{@version.version}, read-only)"}
                </h2>
                <p :if={!@version} class="mt-3" style="color: var(--bs-muted)">
                  Deploy the template to see its source.
                </p>
                <div class="mt-4 grid gap-4 md:grid-cols-[240px_minmax(0,1fr)]">
                  <ul class="space-y-1 text-sm">
                    <li :for={f <- @files}>
                      <a
                        href={~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=code&file=#{f}"}
                        style={
                          if @file == f, do: "color: var(--bs-yellow)", else: "color: var(--bs-muted)"
                        }
                      >{f}</a>
                    </li>
                  </ul>
                  <pre :if={@file_content} class="bs-log" style="white-space:pre-wrap">{@file_content}</pre>
                  <p :if={@version && !@file_content} style="color: var(--bs-muted)">Pick a file.</p>
                </div>
              </div>
            <% "data" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">Database (read-only)</h2>
                <p :if={@tables == []} class="mt-3" style="color: var(--bs-muted)">
                  No tables yet — deploy and open the app to create its database.
                </p>
                <table :if={@tables != []} class="bs-table mt-4 w-full">
                  <thead>
                    <tr>
                      <th>Table</th><th>Rows</th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={t <- @tables}>
                      <td>{t.name}</td><td>{t.rows}</td>
                    </tr>
                  </tbody>
                </table>
              </div>
            <% "logs" -> %>
              <div class="bs-log">
                <span style="color: var(--bs-yellow);font-weight:700">Worker logs</span><br />
                <span :if={@logs == []}>[worker] not started yet — open Preview to start on demand</span>
                <span :for={line <- @logs}>{line}<br /></span>
              </div>
            <% "versions" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">Versions</h2>
                <p :if={@versions == []} class="mt-3" style="color: var(--bs-muted)">
                  No versions yet. Deploy the template to create v1.
                </p>
                <table :if={@versions != []} class="bs-table mt-4 w-full">
                  <thead>
                    <tr>
                      <th>Version</th><th>Status</th><th>Checksum</th><th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr :for={v <- @versions}>
                      <td>v{v.version}</td>
                      <td>
                        <.status_pill status={v.status} /><span
                          :if={v.error}
                          style="color: var(--bs-red)"
                        >{v.error}</span>
                      </td>
                      <td style="color: var(--bs-muted)">
                        {v.checksum && String.slice(v.checksum, 0, 12)}
                      </td>
                      <td>
                        <form
                          :if={v.status in [:ready, :deployed] && (!@version || @version.id != v.id)}
                          action={~p"/spaces/#{@space.id}/apps/#{@app.id}/versions/#{v.id}/deploy"}
                          method="post"
                        >
                          <.csrf_input /><button class="bs-btn bs-btn-sm">Deploy / rollback</button>
                        </form>
                        <span :if={@version && @version.id == v.id} style="color: var(--bs-green)">Current</span>
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            <% _ -> %>
              <div class="bs-preview-frame">
                <div class="bs-preview-bar">
                  <i></i><i></i><i></i>
                  <span class="ml-2">/apps/{@app.slug}{if @version,
                    do: " · v#{@version.version}",
                    else: " — not deployed"}</span>
                  <a
                    :if={@version}
                    href={"/apps/#{@space.id}/#{@app.id}/"}
                    target="_blank"
                    class="bs-btn bs-btn-sm ml-auto"
                  >Open app</a>
                </div>
                <iframe
                  :if={@version}
                  src={"/apps/#{@space.id}/#{@app.id}/"}
                  style="width:100%;height:560px;border:0;background:#fff"
                  title="App preview"
                ></iframe>
                <div :if={!@version} class="py-20 text-center px-6">
                  <p class="text-2xl font-extrabold">{@app.name}</p>
                  <p class="mt-2" style="color: var(--bs-muted)">
                    Deploy the bundled template to run this app on Bun with its own SQLite database.
                  </p>
                  <form
                    action={~p"/spaces/#{@space.id}/apps/#{@app.id}/deploy"}
                    method="post"
                    class="mt-6"
                  >
                    <.csrf_input /><button class="bs-btn bs-btn-primary">Deploy template</button>
                  </form>
                </div>
              </div>
              <div class="bs-log mt-5">
                <span style="color: var(--bs-yellow);font-weight:700">Logs</span><br />
                <span :if={@logs == []}>[worker] {if @version,
                  do: "starts on demand when the app is opened",
                  else: "not deployed"}</span>
                <span :for={line <- Enum.take(@logs, -8)}>{line}<br /></span>
              </div>
          <% end %>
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
              Status is managed by deploy/rollback in the workspace.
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
