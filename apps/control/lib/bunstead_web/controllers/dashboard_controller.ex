defmodule BunsteadWeb.DashboardController do
  use BunsteadWeb, :controller
  alias Bunstead.{Accounts, Registry, Settings, Spaces}

  def home(conn, _params) do
    user = conn.assigns.current_user

    render(conn, :home,
      spaces: Spaces.list_spaces(user),
      recent_apps: Registry.list_recent_apps(user, 9),
      settings: Settings.get()
    )
  end

  @doc """
  Prompt-first entry point. In Stage 2 this honestly creates a draft
  project record carrying the prompt as its description; the AI builder
  that turns the prompt into code arrives in Stage 4 (runtime Stage 3).
  """
  def create_prompt(conn, %{"prompt" => params}) do
    user = conn.assigns.current_user
    body = params |> Map.get("body", "") |> String.trim()
    spaces = Spaces.list_spaces(user)

    space =
      Enum.find(spaces, &(&1.id == params["space_id"])) || List.first(spaces)

    cond do
      body == "" ->
        conn
        |> put_flash(:error, "Describe what you want to build first.")
        |> redirect(to: "/")

      is_nil(space) ->
        conn
        |> put_flash(:error, "Create a space before starting a project.")
        |> redirect(to: "/spaces/new")

      true ->
        case create_draft(user, space, body) do
          {:ok, app} ->
            conn
            |> put_flash(
              :info,
              "Draft project created from your prompt. The AI builder arrives in Stage 4; " <>
                "app runtime in Stage 3."
            )
            |> redirect(to: ~p"/spaces/#{space.id}/apps/#{app.id}")

          {:error, _changeset} ->
            conn
            |> put_flash(:error, "Could not create that project. Try a shorter prompt.")
            |> redirect(to: "/")
        end
    end
  end

  def settings(conn, _params) do
    render(conn, :settings, settings_assigns(conn, nil))
  end

  def update_settings(conn, %{"settings" => params}) do
    if conn.assigns.current_user.role == :admin do
      case Settings.update_instance_name(params) do
        {:ok, _} ->
          conn |> put_flash(:info, "Settings saved.") |> redirect(to: "/settings")

        {:error, changeset} ->
          conn
          |> put_status(:unprocessable_entity)
          |> render(:settings, settings_assigns(conn, changeset))
      end
    else
      conn
      |> put_flash(:error, "Only admins can change instance settings.")
      |> redirect(to: "/settings")
    end
  end

  defp settings_assigns(conn, changeset) do
    admin? = conn.assigns.current_user.role == :admin

    [
      settings: Settings.get(),
      changeset: changeset,
      user_count: if(admin?, do: length(Accounts.list_users())),
      pending_invites:
        if(admin?,
          do:
            Accounts.list_invites()
            |> Enum.count(&(Bunstead.Accounts.Invite.status(&1) == :pending))
        )
    ]
  end

  defp create_draft(user, space, body, attempt \\ 1) do
    name = draft_name(body)
    slug = if attempt == 1, do: nil, else: "#{Bunstead.Slug.from_name(name)}-#{attempt}"

    attrs = %{
      "name" => name,
      "slug" => slug,
      "description" => String.slice(body, 0, 500),
      "status" => "draft"
    }

    case Registry.create_app(user, space.id, attrs) do
      {:error, %Ecto.Changeset{} = changeset} ->
        if attempt < 5 and slug_taken?(changeset) do
          create_draft(user, space, body, attempt + 1)
        else
          {:error, changeset}
        end

      other ->
        other
    end
  end

  defp slug_taken?(changeset) do
    Enum.any?(changeset.errors, fn {field, {msg, _}} ->
      field == :slug and msg =~ "has already been taken"
    end)
  end

  defp draft_name(body) do
    words =
      body
      |> String.replace(~r/[^\p{L}\p{N}\s-]/u, " ")
      |> String.split()
      |> Enum.drop_while(
        &(&1
          |> String.downcase()
          |> Kernel.in(~w(build create make a an the me please)))
      )
      |> Enum.take(6)

    case words do
      [] -> "Untitled project"
      _ -> words |> Enum.map_join(" ", &String.capitalize/1) |> String.slice(0, 80)
    end
  end
end
