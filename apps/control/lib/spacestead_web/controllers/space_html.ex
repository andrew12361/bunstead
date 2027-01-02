defmodule SpacesteadWeb.SpaceHTML do
  use SpacesteadWeb, :html
  import SpacesteadWeb.FormHelpers

  def index(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title="Projects"
      subtitle="My space and every other space you own."
    >
      <:actions>
        <a href="/spaces/new" class="bs-btn">New space</a>
      </:actions>
      <div class="grid gap-5 md:grid-cols-2 xl:grid-cols-3">
        <article :for={space <- @spaces} class="bs-card">
          <h2 class="text-lg font-bold">{space.name}</h2>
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
        </a>
      </div>
    </Layouts.app>
    """
  end

  def show(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title={@space.name}
      subtitle={"/#{@space.slug}" <> if(@space.description, do: " · #{@space.description}", else: "")}
    >
      <:actions>
        <a href={~p"/spaces/#{@space.id}/edit"} class="bs-btn">Edit space</a>
      </:actions>
      <h2 class="text-2xl font-extrabold">Apps</h2>
      <div class="mt-5 grid gap-5 md:grid-cols-2 xl:grid-cols-3">
        <.project_card :for={app <- @apps} app={app} />
        <div :if={@apps == []} class="bs-card md:col-span-2 xl:col-span-3 text-center py-12">
          <p class="text-lg font-bold">No apps yet</p>
          <p class="mt-1" style="color: var(--bs-muted)">
            Register one now; running apps arrives in Stage 3, AI generation in Stage 4.
          </p>
          <a href={~p"/spaces/#{@space.id}/apps/new"} class="bs-btn bs-btn-primary mt-5">New app</a>
        </div>
      </div>
    </Layouts.app>
    """
  end

  # NOTE: plain controller assigns have no __changed__ key, so
  # Phoenix.Component.assign/2 raises here; merge instead.
  def new(assigns),
    do: form_page(Map.merge(assigns, %{title: "New space", action: "/spaces", space: nil}))

  def edit(assigns),
    do:
      form_page(Map.merge(assigns, %{title: "Edit space", action: "/spaces/#{assigns.space.id}"}))

  defp form_page(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      active="projects"
      title={@title}
      subtitle="A space groups apps and their data."
    >
      <section class="bs-card max-w-xl">
        <.changeset_errors changeset={@changeset} />
        <form action={@action} method="post" id="space-form">
          <.csrf_input />
          <input :if={@space} type="hidden" name="_method" value="put" />
          <div class="bs-field">
            <label class="bs-label" for="space-name">Name</label>
            <input
              id="space-name"
              class="bs-input"
              name="space[name]"
              value={@params["name"] || (@space && @space.name)}
              required
            />
          </div>
          <div class="bs-field">
            <label class="bs-label" for="space-slug">Slug</label>
            <input
              id="space-slug"
              class="bs-input"
              name="space[slug]"
              value={@params["slug"] || (@space && @space.slug)}
              placeholder="auto-from-name"
            />
          </div>
          <div class="bs-field">
            <label class="bs-label" for="space-description">Description</label>
            <textarea id="space-description" class="bs-textarea" name="space[description]" rows="3">{@params["description"] || (@space && @space.description)}</textarea>
          </div>
          <button class="bs-btn bs-btn-primary">Save space</button>
        </form>
        <form
          :if={@space}
          action={~p"/spaces/#{@space.id}"}
          method="post"
          class="mt-8 pt-6"
          style="border-top:1px solid var(--bs-line)"
        >
          <.csrf_input /><input type="hidden" name="_method" value="delete" />
          <button
            class="bs-btn bs-btn-danger"
            onclick="return confirm('Delete this space and its app registry records?')"
          >
            Delete space
          </button>
        </form>
      </section>
    </Layouts.app>
    """
  end
end
