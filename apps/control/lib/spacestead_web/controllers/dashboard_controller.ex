defmodule SpacesteadWeb.DashboardController do
  use SpacesteadWeb, :controller
  alias Spacestead.{Accounts, Builder, Platform, Registry, Settings, Spaces}

  def home(conn, _params) do
    user = conn.assigns.current_user

    render(conn, :home,
      spaces: Spaces.list_spaces(user),
      recent_apps: Registry.list_recent_apps(user, 9),
      default_templates: Spacestead.Workspace.Templates.list() |> Enum.filter(& &1.default?),
      settings: Settings.get(),
      ai_configured: Builder.configured?()
    )
  end

  @doc """
  Prompt-first entry point (Stage 4): creates the project and, when an
  AI provider is configured, immediately starts a Build run. Without a
  provider it creates a draft and points at Settings — honestly.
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
            flash =
              case Builder.start_run(user, app, :build, body) do
                {:ok, _run} ->
                  {:info, "Project created — AI builder is building your app."}

                {:error, :not_configured} ->
                  {:info,
                   "Draft project created. Configure an AI provider in Settings → AI providers to build it."}

                {:error, :budget_exceeded} ->
                  {:error, "Draft project created, but the monthly AI budget cap is reached."}

                {:error, _} ->
                  {:info, "Draft project created from your prompt."}
              end

            conn
            |> put_flash(elem(flash, 0), elem(flash, 1))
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
        {:ok, settings} ->
          Platform.audit(conn.assigns.current_user, nil, "settings.instance_name_updated", %{
            instance_name: settings.instance_name
          })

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

  def update_ai_settings(conn, %{"ai" => params}) do
    if conn.assigns.current_user.role == :admin do
      params =
        Map.update(params, "ai_monthly_budget_cents", nil, fn usd ->
          case Float.parse(to_string(usd)) do
            {value, _} -> round(value * 100)
            :error -> 0
          end
        end)

      params =
        Map.put(
          params,
          "ai_confirm_before_deploy",
          params["ai_confirm_before_deploy"] in ["true", true]
        )

      case Settings.update_ai_settings(params) do
        {:ok, settings} ->
          # Never log the API key itself — only whether it changed.
          Platform.audit(conn.assigns.current_user, nil, "settings.ai_updated", %{
            provider: settings.ai_provider,
            model: settings.ai_model,
            base_url: settings.ai_base_url,
            monthly_budget_cents: settings.ai_monthly_budget_cents,
            confirm_before_deploy: settings.ai_confirm_before_deploy,
            api_key_changed:
              is_binary(params["api_key"]) and String.trim(params["api_key"]) != "",
            api_key_cleared: params["clear_api_key"] in ["true", true]
          })

          conn |> put_flash(:info, "AI provider settings saved.") |> redirect(to: "/settings#ai")

        {:error, changeset} ->
          conn
          |> put_status(:unprocessable_entity)
          |> render(:settings, settings_assigns(conn, changeset))
      end
    else
      conn
      |> put_flash(:error, "Only admins can change AI provider settings.")
      |> redirect(to: "/settings")
    end
  end

  def test_ai_connection(conn, _params) do
    if conn.assigns.current_user.role == :admin do
      cfg = Builder.config()

      message =
        cond do
          not Builder.configured?() ->
            {:error, "Configure a provider, model, and API key first."}

          true ->
            case Spacestead.AI.Provider.test_connection(cfg) do
              :ok ->
                {:info, "Connection OK — #{cfg.provider} / #{cfg.model} responded."}

              {:error, error} ->
                {:error, "Connection failed: " <> Spacestead.AI.Config.redact(error, cfg)}
            end
        end

      conn
      |> put_flash(elem(message, 0), elem(message, 1))
      |> redirect(to: "/settings#ai")
    else
      conn
      |> put_flash(:error, "Only admins can test the AI provider.")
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
            |> Enum.count(&(Spacestead.Accounts.Invite.status(&1) == :pending))
        ),
      ai_config: Builder.config(),
      ai_configured: Builder.configured?(),
      ai_masked_key: Spacestead.AI.Config.masked_key(),
      ai_usage: if(admin?, do: Builder.monthly_usage())
    ]
  end

  defp create_draft(user, space, body, attempt \\ 1) do
    name = draft_name(body)
    slug = if attempt == 1, do: nil, else: "#{Spacestead.Slug.from_name(name)}-#{attempt}"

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
