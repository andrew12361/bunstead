defmodule SpacesteadWeb.AdminHTML do
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers
  alias Spacestead.Accounts.Invite

  def index(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="people"
      title="People"
      subtitle={"#{@settings.instance_name} · people, invites and instance access. Registration is invite-only."}
    >
      <div :if={@invite_link} class="bs-alert bs-alert-success mb-8">
        <p class="font-bold">Invite link created — copy it now. It is shown only once.</p>
        <input
          class="bs-input mt-3"
          readonly
          value={@invite_link}
          onclick="this.select()"
          aria-label="Invite link"
        />
      </div>

      <section class="bs-card">
        <h2 class="text-xl font-bold">Invite someone</h2>
        <p class="mt-1 text-sm" style="color: var(--bs-muted)">
          Single-use link, stored hashed, expires automatically.
        </p>
        <.changeset_errors changeset={@changeset} />
        <form
          action="/admin/invites"
          method="post"
          id="invite-form"
          class="mt-5 grid gap-4 md:grid-cols-[1fr_160px_160px_auto] md:items-end"
        >
          <.csrf_input />
          <div>
            <label class="bs-label" for="invite-email">Email (optional)</label>
            <input id="invite-email" class="bs-input" type="email" name="invite[email]" />
          </div>
          <div>
            <label class="bs-label" for="invite-role">Role</label>
            <select id="invite-role" class="bs-select" name="invite[role]">
              <option value="member">Member</option>
              <option value="admin">Admin</option>
            </select>
          </div>
          <div>
            <label class="bs-label" for="invite-expiry">Expires in days</label>
            <input
              id="invite-expiry"
              class="bs-input"
              type="number"
              min="1"
              max="30"
              name="invite[expires_in_days]"
              value="7"
            />
          </div>
          <button class="bs-btn bs-btn-primary">Create invite</button>
        </form>
      </section>

      <section class="mt-10">
        <h2 class="text-xl font-bold">People</h2>
        <div class="bs-table-wrap mt-4">
          <table class="bs-table">
            <thead>
              <tr>
                <th>Name</th><th>Email</th><th>Role</th><th>Last login</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={user <- @users}>
                <td>
                  <span class="flex items-center gap-3">
                    <span class="bs-avatar">{initial(user.display_name)}</span>
                    <span class="font-semibold">{user.display_name}</span>
                  </span>
                </td>
                <td style="color: var(--bs-muted)">{user.email}</td>
                <td><.status_pill status={user.role} /></td>
                <td style="color: var(--bs-muted)">{format_dt(user.last_login_at)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>

      <section class="mt-10">
        <h2 class="text-xl font-bold">Invites</h2>
        <div class="bs-table-wrap mt-4">
          <table class="bs-table">
            <thead>
              <tr>
                <th>Email</th><th>Role</th><th>Status</th><th>Expires</th><th></th>
              </tr>
            </thead>
            <tbody>
              <tr :for={invite <- @invites}>
                <td>{invite.email || "Anyone with link"}</td>
                <td><.status_pill status={invite.role} /></td>
                <td><.status_pill status={Invite.status(invite)} /></td>
                <td style="color: var(--bs-muted)">{format_dt(invite.expires_at)}</td>
                <td class="text-right">
                  <form
                    :if={Invite.status(invite) == :pending}
                    action={~p"/admin/invites/#{invite.id}/revoke"}
                    method="post"
                  >
                    <.csrf_input />
                    <button class="bs-btn bs-btn-sm bs-btn-danger">Revoke</button>
                  </form>
                </td>
              </tr>
              <tr :if={@invites == []}>
                <td colspan="5" style="color: var(--bs-muted)">No invites yet.</td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
    </Layouts.app>
    """
  end

  defp initial(name), do: name |> String.first() |> String.upcase()
  defp format_dt(nil), do: "Never"
  defp format_dt(dt), do: Calendar.strftime(dt, "%Y-%m-%d %H:%M UTC")
end
