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
      <div class="mb-5 flex flex-wrap gap-2">
        <a href={~p"/spaces/#{@space.id}/apps/new"} class="bs-btn bs-btn-primary bs-btn-sm">New app</a>
        <a href={~p"/spaces/#{@space.id}/apps/import"} class="bs-btn bs-btn-sm">Import ZIP</a>
        <a href={~p"/templates"} class="bs-btn bs-btn-sm">Template gallery</a>
      </div>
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
          :for={tab <- ~w(preview code data logs versions schedules security)}
          href={~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=#{tab}"}
          class={"bs-tab #{if @tab == tab, do: "bs-active"}"}
        >{String.capitalize(tab)}</a>
        <a href={~p"/spaces/#{@space.id}/apps/#{@app.id}/edit"} class="bs-tab">Settings</a>
      </div>

      <div class="bs-pane-toggle" role="group" aria-label="Workspace pane">
        <button type="button" data-pane-btn="chat">Builder chat</button>
        <button type="button" data-pane-btn="preview" class="bs-on">{String.capitalize(@tab)}</button>
      </div>

      <div class="bs-workspace" id="bs-workspace" data-pane="preview">
        <section
          class="bs-card bs-builder bs-pane-chat"
          id="builder-panel"
          data-builder-status-url={~p"/spaces/#{@space.id}/apps/#{@app.id}/builder/status"}
          data-builder-active={@builder_run && @builder_run.status in [:queued, :running]}
        >
          <div class="bs-builder-head text-sm">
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
            style="color: var(--bs-orange-strong)"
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
              <div class="bs-mode-group" role="radiogroup" aria-label="Builder mode">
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

        <section class="bs-pane-main" style="min-width:0">
          <%= case @tab do %>
            <% "code" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">
                  Source {cond do
                    @version ->
                      "(v#{@version.version}, deployed)"

                    @base_version ->
                      "(v#{@base_version.version}, not deployed — fix and save to deploy)"

                    true ->
                      "(bundled template — saving creates v1)"
                  end}
                </h2>
                <p class="mt-1 text-sm" style="color: var(--bs-muted)">
                  Editing is validated with the same allowlist as AI-generated code
                  (paths under client/ or server/, size caps, no forbidden APIs).
                  Saving builds a new immutable version and deploys it; if the build
                  or validation gates fail, the previous version keeps serving.
                </p>
                <div :if={@edit_error} class="bs-alert bs-alert-error mt-4" role="alert">
                  {@edit_error}
                </div>
                <div class="mt-4 grid gap-4 md:grid-cols-[240px_minmax(0,1fr)]">
                  <ul class="bs-filetree">
                    <li :for={f <- @files}>
                      <a
                        href={~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=code&file=#{f}"}
                        class={@file == f && "bs-active"}
                      >{f}</a>
                    </li>
                  </ul>
                  <div>
                    <%= if @file do %>
                      <form
                        action={~p"/spaces/#{@space.id}/apps/#{@app.id}/code"}
                        method="post"
                        id="code-edit-form"
                      >
                        <.csrf_input />
                        <div class="bs-field">
                          <label class="bs-label" for="code-path">Path</label>
                          <input
                            id="code-path"
                            class="bs-input"
                            name="file[path]"
                            value={@file}
                            required
                          />
                          <p class="bs-hint">
                            Change the path to create a new file (client/… or server/…).
                          </p>
                        </div>
                        <div class="bs-field">
                          <label class="bs-label" for="code-content">Content</label>
                          <textarea
                            id="code-content"
                            class="bs-textarea"
                            name="file[content]"
                            rows="24"
                            spellcheck="false"
                            style="font-family: ui-monospace, monospace; font-size: 13px; white-space: pre;"
                          >{@file_content}</textarea>
                        </div>
                        <div class="bs-field">
                          <label class="bs-label" for="code-summary">Change summary (optional)</label>
                          <input
                            id="code-summary"
                            class="bs-input"
                            name="file[summary]"
                            placeholder="Manual edit: {@file}"
                          />
                        </div>
                        <button class="bs-btn bs-btn-primary bs-btn-sm">
                          Save, build &amp; deploy new version
                        </button>
                      </form>
                    <% else %>
                      <p style="color: var(--bs-muted)">Pick a file to view and edit it.</p>
                    <% end %>
                  </div>
                </div>
              </div>
            <% "data" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">Database (read-only)</h2>
                <p :if={@tables == []} class="mt-3" style="color: var(--bs-muted)">
                  No tables yet — deploy and open the app to create its database.
                </p>
                <div class="bs-table-wrap mt-4">
                  <table :if={@tables != []} class="bs-table mt-4 w-full">
                    <thead>
                      <tr>
                        <th>Table</th><th>Rows</th><th></th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr :for={t <- @tables}>
                        <td>{t.name}</td><td>{t.rows}</td>
                        <td>
                          <a
                            href={~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=data&table=#{t.name}"}
                            class="bs-link"
                          >Browse rows</a>
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>

                <%= if @data_page do %>
                  <h3 class="mt-6 font-bold">
                    {@data_page.table}
                    <span class="text-sm font-normal" style="color: var(--bs-muted)">
                      rows {@data_page.offset + 1}–{@data_page.offset + length(@data_page.rows)} of {@data_page.total} (page size {@data_page.limit}, read-only)
                    </span>
                  </h3>
                  <div style="overflow-x:auto">
                    <div class="bs-table-wrap mt-4">
                      <table class="bs-table mt-3 w-full" id="data-rows">
                        <thead>
                          <tr>
                            <th :for={col <- @data_page.columns}>{col}</th>
                          </tr>
                        </thead>
                        <tbody>
                          <tr :for={row <- @data_page.rows}>
                            <td :for={cell <- row} style="max-width:320px;overflow-wrap:anywhere">
                              {cell}
                            </td>
                          </tr>
                          <tr :if={@data_page.rows == []}>
                            <td
                              colspan={max(length(@data_page.columns), 1)}
                              style="color: var(--bs-muted)"
                            >
                              No rows on this page.
                            </td>
                          </tr>
                        </tbody>
                      </table>
                    </div>
                  </div>
                  <div class="mt-4 flex gap-2">
                    <a
                      :if={@data_page.offset > 0}
                      href={
                        ~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=data&table=#{@data_page.table}&limit=#{@data_page.limit}&offset=#{max(@data_page.offset - @data_page.limit, 0)}"
                      }
                      class="bs-btn bs-btn-sm"
                    >Previous</a>
                    <a
                      :if={@data_page.offset + length(@data_page.rows) < @data_page.total}
                      href={
                        ~p"/spaces/#{@space.id}/apps/#{@app.id}?tab=data&table=#{@data_page.table}&limit=#{@data_page.limit}&offset=#{@data_page.offset + @data_page.limit}"
                      }
                      class="bs-btn bs-btn-sm"
                    >Next</a>
                    <form
                      method="get"
                      action={~p"/spaces/#{@space.id}/apps/#{@app.id}"}
                      class="flex gap-2"
                    >
                      <input type="hidden" name="tab" value="data" />
                      <input type="hidden" name="table" value={@data_page.table} />
                      <label class="text-sm" style="color: var(--bs-muted)">
                        Page size
                        <input
                          class="bs-input"
                          style="width:80px;display:inline-block"
                          type="number"
                          name="limit"
                          min="1"
                          max="100"
                          value={@data_page.limit}
                        />
                      </label>
                      <button class="bs-btn bs-btn-sm">Apply</button>
                    </form>
                  </div>
                <% end %>
              </div>
            <% "logs" -> %>
              <div class="bs-card mb-6">
                <h2 class="text-lg font-bold">Worker &amp; resource limits</h2>
                <p class="mt-2 text-sm" style="color: var(--bs-muted)">
                  Status: <strong>{@worker_info.status}</strong>
                  {if @worker_info.version, do: " · v#{@worker_info.version}"} · consecutive restarts {@worker_info.restarts}/{@worker_info.max_restarts} · {@running_workers} worker(s) running on this server.
                  Limits are set by environment variables on the container; see the
                  Security tab for the full list and what each one actually enforces.
                </p>
              </div>
              <div class="bs-log">
                <div class="bs-console-head">Console · Worker logs</div>
                <span :if={@logs == []}>[worker] not started yet — open Preview to start on demand</span>
                <span :for={line <- @logs}>{line}<br /></span>
              </div>
            <% "versions" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">Versions</h2>
                <p :if={@versions == []} class="mt-3" style="color: var(--bs-muted)">
                  No versions yet. Deploy the template to create v1.
                </p>
                <div class="bs-table-wrap mt-4">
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
                          <span :if={v.manifest["summary"]} class="block text-xs">{v.manifest[
                            "summary"
                          ]}</span>
                          <span :if={v.manifest["diff_summary"]} class="block text-xs">{v.manifest[
                            "diff_summary"
                          ]}</span>
                          <span :if={v.manifest["security_scan"]} class="block text-xs">
                            scan: {v.manifest["security_scan"]["status"]}
                          </span>
                        </td>
                        <td>
                          <form
                            :if={
                              v.status in [:ready, :deployed] && (!@version || @version.id != v.id)
                            }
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
              </div>
            <% "security" -> %>
              <div class="bs-card">
                <h2 class="text-lg font-bold">
                  Security scan <span class="bs-pill" style="margin-left:8px">{@scan.status}</span>
                </h2>
                <p class="mt-1 text-sm" style="color: var(--bs-muted)">
                  Static scan of the current source ({@scan.file_count} files), also run
                  as a warning gate on every publish/deploy and recorded on each version.
                  Pattern matching, not a sandbox: app code runs as a Bun process inside
                  this container.
                </p>
                <div class="bs-table-wrap mt-4">
                  <table class="bs-table mt-4 w-full" id="security-scan">
                    <thead>
                      <tr>
                        <th>Check</th><th>Status</th><th>Detail</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr :for={check <- @scan.checks}>
                        <td>{check.name}</td>
                        <td><span class="bs-pill">{check.status}</span></td>
                        <td style="overflow-wrap:anywhere">{check.detail}</td>
                      </tr>
                    </tbody>
                  </table>
                </div>
                <p class="mt-3 text-sm" style="color: var(--bs-muted)">
                  Egress hosts referenced: {if @scan.egress_hosts == [],
                    do: "none",
                    else: Enum.join(@scan.egress_hosts, ", ")}
                </p>
              </div>
              <div class="bs-card mt-6">
                <h2 class="text-lg font-bold">Resource limits</h2>
                <p class="mt-1 text-sm" style="color: var(--bs-muted)">
                  {@running_workers} worker(s) currently running. Action timeout and body
                  size are enforced by the Bun runner (cooperative timeout — synchronous
                  CPU loops cannot be preempted); worker count and restart budget by the
                  control plane; the memory cap, when set, is an OS virtual-memory limit
                  (ulimit -v), not a cgroup/RSS cap.
                </p>
                <div class="bs-table-wrap mt-4">
                  <table class="bs-table mt-4 w-full" id="resource-limits">
                    <thead>
                      <tr>
                        <th>Limit</th><th>Value</th><th>Set via</th><th>Source</th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr :for={limit <- @limits}>
                        <td>{limit.label}</td>
                        <td>{limit.value} {limit.unit}</td>
                        <td><code>{limit.env}</code></td>
                        <td>{limit.source}</td>
                      </tr>
                    </tbody>
                  </table>
                </div>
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
                  <span class="bs-url">/apps/{@app.slug}{if @version,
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
                <div class="bs-console-head">Console · worker</div>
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

  # NOTE: plain controller assigns have no __changed__ key, so
  # Phoenix.Component.assign/2 raises here; merge instead.
  def new(assigns),
    do:
      form_page(
        Map.merge(assigns, %{
          title: "New app",
          action: "/spaces/#{assigns.space.id}/apps",
          app: nil
        })
      )

  def edit(assigns),
    do:
      form_page(
        Map.merge(assigns, %{
          title: "Edit app",
          action: "/spaces/#{assigns.space.id}/apps/#{assigns.app.id}"
        })
      )

  def import_form(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title="Import app from ZIP"
      subtitle={@space.name}
    >
      <section class="bs-card max-w-xl">
        <p class="text-sm" style="color: var(--bs-muted)">
          Upload a ZIP of app source: <code>client/index.html</code>, <code>client/src/…</code>, <code>server/actions.ts</code>, and optionally
          <code>package.json</code>
          / <code>README.md</code>
          / <code>tsconfig.json</code>
          (a single wrapper folder is fine). Files are checked against the same
          allowlist as AI-generated code — paths, size caps, forbidden APIs, and
          dependency allowlist — layered over the bundled template, then built and
          deployed as v1. Max 5 MB archive. Note: an exported <code>app.db</code>
          in the ZIP is <strong>not restored</strong> — import is source-only and the
          new app starts with a fresh database.
        </p>
        <div :if={@error} class="bs-alert bs-alert-error mt-4" role="alert">{@error}</div>
        <form
          action={~p"/spaces/#{@space.id}/apps/import"}
          method="post"
          enctype="multipart/form-data"
          id="import-form"
          class="mt-5"
        >
          <.csrf_input />
          <div class="bs-field">
            <label class="bs-label" for="import-name">App name</label>
            <input id="import-name" class="bs-input" name="import[name]" value={@name} required />
          </div>
          <div class="bs-field">
            <label class="bs-label" for="import-zip">ZIP file</label>
            <input
              id="import-zip"
              class="bs-input"
              type="file"
              name="import[zip]"
              accept=".zip"
              required
            />
          </div>
          <button class="bs-btn bs-btn-primary">Import, build &amp; deploy</button>
        </form>
      </section>
    </Layouts.app>
    """
  end

  def templates(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="templates"
      title="Template gallery"
      subtitle="Five default showcase apps plus the starter — deploy any of them in one click, demo data included"
    >
      <div class="grid gap-5 md:grid-cols-2">
        <section
          :for={template <- @templates}
          class="bs-card bs-app-card"
          id={"template-#{template.id}"}
        >
          <span class="bs-app-thumb-wrap">
            <img
              src={"/templates/#{template.id}/preview.jpg"}
              alt={"Screenshot of #{template.name}"}
              class="bs-app-thumb"
              loading="lazy"
              onerror="this.closest('.bs-app-thumb-wrap').remove()"
            />
          </span>
          <h2 class="text-lg font-bold">{template.name}</h2>
          <p class="text-sm" style="color: var(--bs-muted)">{template.tagline}</p>
          <p class="mt-2 text-sm" style="color: var(--bs-muted)">{template.description}</p>
          <span class="mt-3 flex flex-wrap gap-1">
            <span :for={f <- template.features} class="bs-pill">{f}</span>
          </span>
          <p :if={!template.available} class="mt-2 text-sm" style="color: var(--bs-red)">
            Template files not found on this server.
          </p>
          <details :if={template.files != []} class="mt-3">
            <summary class="cursor-pointer text-sm font-semibold">
              {length(template.files)} files
            </summary>
            <ul class="mt-2 space-y-1 text-sm" style="color: var(--bs-muted)">
              <li :for={f <- template.files}>{f}</li>
            </ul>
          </details>
          <form
            :if={template.available}
            action={~p"/templates/#{template.id}/deploy"}
            method="post"
            id={"deploy-template-#{template.id}"}
            class="mt-5"
          >
            <.csrf_input />
            <div class="bs-field">
              <label class="bs-label" for={"template-name-#{template.id}"}>App name</label>
              <input
                id={"template-name-#{template.id}"}
                class="bs-input"
                name="template[name]"
                value={template.name}
                required
              />
            </div>
            <div class="bs-field">
              <label class="bs-label" for={"template-space-#{template.id}"}>Space</label>
              <select id={"template-space-#{template.id}"} class="bs-select" name="template[space_id]">
                <option :for={space <- @spaces} value={space.id}>{space.name}</option>
              </select>
            </div>
            <button class="bs-btn bs-btn-primary">Deploy template</button>
          </form>
        </section>
      </div>
    </Layouts.app>
    """
  end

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
