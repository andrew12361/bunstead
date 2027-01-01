defmodule SpacesteadWeb.AppHTML do
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers
  import SpacesteadWeb.ScheduleHTML, only: [run_history: 1, schedule_form: 1, schedule_table: 1]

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

  @doc "App workspace: Preview/Code/Data/Logs/Versions/Schedules + AI builder chat."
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
          :for={tab <- ~w(preview code data logs versions schedules)}
          href={~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=#{tab}"}
          class={"bs-tab #{if @tab == tab, do: "bs-active"}"}
        >{String.capitalize(tab)}</a>
        <a href={~p"/spaces/#{@space.id}/apps/#{@app.id}/edit"} class="bs-tab">Settings</a>
      </div>

      <div class="mt-6 grid gap-6 xl:grid-cols-[380px_minmax(0,1fr)]">
        <section
          class="bs-card"
          id="builder-panel"
          data-builder-status-url={~p"/spaces/#{@space.id}/apps/#{@app.id}/builder/status"}
          data-builder-active={@builder_run && @builder_run.status in [:queued, :running]}
        >
          <div class="flex items-center gap-2 text-sm">
            <.status_pill status={@app.status} />
            <span :if={@worker_status == :running} class="bs-pill bs-pill-deployed">Running</span>
            <span style="color: var(--bs-muted)">
              {if @version, do: "v#{@version.version}", else: "Not deployed"}
              {if @ai_configured, do: " · #{@ai_model}", else: ""}
            </span>
          </div>

          <div class="bs-chat mt-5" id="builder-messages">
            <p :if={@builder_messages == []} style="color: var(--bs-muted)" class="text-[15px]">
              Describe the app you want, ask for a plan first, or chat about it.
              Build generates code, builds it on Bun, and deploys a new version
              you can roll back.
            </p>
            <div
              :for={message <- @builder_messages}
              class={"bs-msg bs-msg-" <> to_string(message.role)}
            >
              <p class="bs-msg-meta">
                {if message.role == :user, do: "You", else: "Spacestead"}
                <span :if={message.mode}>· {message.mode}</span>
              </p>
              <p class="whitespace-pre-wrap">{message.content}</p>
            </div>
            <div :for={run <- @builder_runs} :if={run.diff} class="bs-msg">
              <details>
                <summary class="cursor-pointer text-sm font-semibold">
                  Diff v{run.version_id && ""} — {run.diff_summary}
                </summary>
                <pre class="bs-log mt-2" style="white-space:pre-wrap;max-height:320px;overflow:auto">{run.diff}</pre>
              </details>
            </div>
          </div>

          <p
            :if={@builder_run && @builder_run.status in [:queued, :running]}
            class="mt-4 text-sm"
            style="color: var(--bs-yellow)"
            id="builder-running"
          >
            Builder is {@builder_run.status} ({@builder_run.mode})… this page refreshes when done.
          </p>

          <div
            :if={@builder_run && @builder_run.mode == :plan && @builder_run.status == :succeeded}
            class="mt-4"
          >
            <form
              action={~p"/spaces/#{@space.id}/apps/#{@app.id}/builder/#{@builder_run.id}/approve"}
              method="post"
            >
              <.csrf_input />
              <button class="bs-btn bs-btn-primary bs-btn-sm">Approve plan &amp; build</button>
            </form>
          </div>
          <div :if={@builder_run && @builder_run.status == :awaiting_confirmation} class="mt-4">
            <form
              action={~p"/spaces/#{@space.id}/apps/#{@app.id}/builder/#{@builder_run.id}/confirm"}
              method="post"
            >
              <.csrf_input />
              <button class="bs-btn bs-btn-primary bs-btn-sm">Confirm &amp; deploy built version</button>
            </form>
          </div>

          <%= if @ai_configured do %>
            <form
              action={~p"/spaces/#{@space.id}/apps/#{@app.id}/builder"}
              method="post"
              class="mt-5"
              id="builder-form"
            >
              <.csrf_input />
              <div class="flex gap-2" role="radiogroup" aria-label="Builder mode">
                <label class="bs-mode"><input type="radio" name="builder[mode]" value="plan" /> Plan</label>
                <label class="bs-mode bs-on"><input
                  type="radio"
                  name="builder[mode]"
                  value="build"
                  checked
                /> Build</label>
                <label class="bs-mode"><input type="radio" name="builder[mode]" value="chat" /> Chat</label>
              </div>
              <textarea
                class="bs-textarea mt-3"
                name="builder[prompt]"
                rows="3"
                required
                placeholder="Ask for a change…"
              ></textarea>
              <div class="mt-3 flex items-center justify-between">
                <span class="text-xs" style="color: var(--bs-muted)">
                  Plan = no code changes · Chat = answers only
                </span>
                <button class="bs-btn bs-btn-primary bs-btn-sm">Send</button>
              </div>
            </form>
          <% else %>
            <div
              class="mt-5 rounded-2xl p-4"
              style="background: var(--bs-panel-2);border:1px solid var(--bs-line)"
            >
              <p class="text-[15px]">No AI provider configured yet.</p>
              <p class="text-sm mt-1" style="color: var(--bs-muted)">
                An admin can add Anthropic, OpenAI, or a local OpenAI-compatible
                model in Settings. The template runtime works without it.
              </p>
              <a href="/settings#ai" class="bs-btn bs-btn-primary bs-btn-sm mt-3">Configure AI provider</a>
            </div>
          <% end %>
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
                        <span :if={v.manifest["summary"]} class="block text-xs">{v.manifest["summary"]}</span>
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
            <% "schedules" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">Schedules for {@app.name}</h2>
                <p class="mt-1 text-sm" style="color: var(--bs-muted)">
                  Runs invoke an action directly on the app worker — no browser needed.
                  Manage all schedules in one place on the <a href="/schedules" class="bs-link">Schedules page</a>.
                </p>
                <div class="mt-4">
                  <.schedule_table
                    schedules={@schedules}
                    return_to={"/spaces/#{@space.id}/apps/#{@app.id}?tab=schedules"}
                  />
                </div>
              </div>
              <div class="bs-card mt-6">
                <h2 class="text-lg font-bold">New schedule</h2>
                <div class="mt-4">
                  <.schedule_form
                    action="/schedules"
                    schedule={nil}
                    changeset={nil}
                    params={%{}}
                    apps={nil}
                    fixed_space={@space}
                    fixed_app={@app}
                    return_to={"/spaces/#{@space.id}/apps/#{@app.id}?tab=schedules"}
                    submit_label="Create schedule"
                  />
                </div>
              </div>
              <div class="bs-card mt-6">
                <h2 class="text-lg font-bold">Run history</h2>
                <div class="mt-4">
                  <.run_history runs={@schedule_runs} show_schedule={true} />
                </div>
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
