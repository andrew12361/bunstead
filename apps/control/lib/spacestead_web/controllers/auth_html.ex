defmodule SpacesteadWeb.AuthHTML do
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers

  def setup(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-[34px] font-extrabold tracking-tight">Create admin account</h1>
      <p class="mt-2" style="color: var(--bs-muted)">
        Create your Spacestead home. First-run setup closes permanently after this step;
        everyone else joins by invite.
      </p>
      <.changeset_errors changeset={@changeset} />
      <form action="/setup" method="post" id="setup-form" class="mt-8">
        <.csrf_input />
        <.field label="Name" name="user[display_name]" value={@params["display_name"]} required />
        <.field label="Email" name="user[email]" type="email" value={@params["email"]} required />
        <.field label="Password" name="user[password]" type="password" hint="12+ characters" required />
        <.field
          label="Space name"
          name="user[space_name]"
          value={@params["space_name"]}
          placeholder="Andrew's space"
          required
        />
        <button class="bs-btn bs-btn-primary mt-2">Create admin &amp; space →</button>
      </form>
      <p class="mt-7" style="color: var(--bs-muted)">
        Already set up? <a href="/login" class="bs-link">Sign in</a>
      </p>
    </Layouts.auth>
    """
  end

  def login(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-[34px] font-extrabold tracking-tight">Sign in</h1>
      <p class="mt-2" style="color: var(--bs-muted)">Welcome back to your homestead.</p>
      <div :if={@error} class="bs-alert bs-alert-error mt-6">{@error}</div>
      <form action="/login" method="post" id="login-form" class="mt-8">
        <.csrf_input />
        <.field label="Email" name="user[email]" type="email" required />
        <.field label="Password" name="user[password]" type="password" required />
        <button class="bs-btn bs-btn-primary mt-2">Sign in →</button>
      </form>
      <p class="mt-7" style="color: var(--bs-muted)">
        Registration is invite-only. Ask an admin for an invite link.
      </p>
    </Layouts.auth>
    """
  end

  def register(assigns) do
    assigns = Map.put_new(assigns, :error, nil)

    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-[34px] font-extrabold tracking-tight">Join Spacestead</h1>
      <p class="mt-2" style="color: var(--bs-muted)">
        You're invited. Create your account and first space.
      </p>
      <div :if={@error} class="bs-alert bs-alert-error mt-6">{@error}</div>
      <.changeset_errors changeset={@changeset} />
      <form action={"/register/#{@token}"} method="post" id="register-form" class="mt-8">
        <.csrf_input />
        <.field label="Name" name="user[display_name]" value={@params["display_name"]} required />
        <.field label="Email" name="user[email]" type="email" value={@params["email"]} required />
        <.field label="Password" name="user[password]" type="password" hint="12+ characters" required />
        <.field
          label="Space name"
          name="user[space_name]"
          value={@params["space_name"]}
          placeholder="My space"
          required
        />
        <button class="bs-btn bs-btn-primary mt-2">Create account →</button>
      </form>
    </Layouts.auth>
    """
  end

  def invalid_invite(assigns) do
    ~H"""
    <Layouts.auth flash={@flash}>
      <h1 class="text-[34px] font-extrabold tracking-tight">Invite unavailable</h1>
      <p class="mt-3" style="color: var(--bs-muted)">
        This invite is invalid, expired, revoked, or already used. Ask an admin for a new link.
      </p>
      <a href="/login" class="bs-btn bs-btn-primary mt-8">Go to sign in</a>
    </Layouts.auth>
    """
  end

  attr :label, :string, required: true
  attr :name, :string, required: true
  attr :type, :string, default: "text"
  attr :value, :any, default: nil
  attr :placeholder, :string, default: nil
  attr :hint, :string, default: nil
  attr :required, :boolean, default: false

  defp field(assigns) do
    ~H"""
    <div class="bs-field">
      <label class="bs-label" for={@name}>{@label}</label>
      <input
        id={@name}
        class="bs-input"
        name={@name}
        type={@type}
        value={@value}
        placeholder={@placeholder}
        required={@required}
        autocomplete={autocomplete(@type)}
      />
      <p :if={@hint} class="bs-hint">{@hint}</p>
    </div>
    """
  end

  defp autocomplete("email"), do: "email"
  defp autocomplete("password"), do: "current-password"
  defp autocomplete(_), do: nil
end
