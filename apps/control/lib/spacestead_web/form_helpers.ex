defmodule SpacesteadWeb.FormHelpers do
  @moduledoc "Shared form and small UI components (design: docs/design.md)."
  use Phoenix.Component

  attr :changeset, :any, default: nil

  def changeset_errors(assigns) do
    errors =
      if assigns.changeset do
        Ecto.Changeset.traverse_errors(assigns.changeset, fn {msg, opts} ->
          Regex.replace(~r"%{(\w+)}", msg, fn _, key ->
            opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
          end)
        end)
      else
        %{}
      end

    assigns = assign(assigns, :errors, errors)

    ~H"""
    <div :if={@errors != %{}} class="bs-alert bs-alert-error mb-5">
      <ul class="list-disc pl-5">
        <li :for={{field, messages} <- @errors}>
          <span class="font-semibold">{field}</span>: {Enum.join(messages, ", ")}
        </li>
      </ul>
    </div>
    """
  end

  def csrf_input(assigns) do
    assigns = assign(assigns, :token, Phoenix.Controller.get_csrf_token())

    ~H"""
    <input type="hidden" name="_csrf_token" value={@token} />
    """
  end

  attr :status, :any, required: true

  def status_pill(assigns) do
    ~H"""
    <span class={"bs-pill bs-pill-#{@status}"}>{@status}</span>
    """
  end

  @doc "Project card used on home, space, and app index grids."
  attr :app, :map, required: true
  attr :space_name, :string, default: nil

  def project_card(assigns) do
    ~H"""
    <article class="bs-card bs-app-card">
      <a
        href={"/spaces/#{@app.space_id}/apps/#{@app.id}"}
        class="bs-app-thumb-wrap"
        aria-label={"Open #{@app.name}"}
      >
        <img
          src={"/spaces/#{@app.space_id}/apps/#{@app.id}/thumbnail.jpg"}
          alt={"Screenshot of #{@app.name}"}
          class="bs-app-thumb"
          loading="lazy"
          onerror="this.closest('.bs-app-thumb-wrap').remove()"
        />
      </a>
      <div class="bs-app-card-head">
        <span class="bs-app-icon" aria-hidden="true">{app_initial(@app.name)}</span>
        <span style="min-width:0">
          <h3>{@app.name}</h3>
          <span class="bs-app-meta">
            {if @space_name, do: "#{@space_name} · "}/{@app.slug}{if @app.current_version,
              do: " · #{@app.current_version}"}
          </span>
        </span>
      </div>
      <p :if={@app.description} class="text-sm mt-2 line-clamp-2" style="color: var(--bs-muted)">
        {@app.description}
      </p>
      <div class="bs-app-card-foot">
        <.status_pill status={@app.status} />
        <span class="flex gap-2">
          <a href={"/spaces/#{@app.space_id}/apps/#{@app.id}"} class="bs-btn bs-btn-sm">Open</a>
          <a href={"/spaces/#{@app.space_id}/apps/#{@app.id}/edit"} class="bs-btn bs-btn-sm">Edit</a>
        </span>
      </div>
    </article>
    """
  end

  defp app_initial(name) do
    name |> to_string() |> String.trim() |> String.first() |> Kernel.||("A") |> String.upcase()
  end
end
