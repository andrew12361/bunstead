defmodule SpacesteadWeb.BuilderController do
  use SpacesteadWeb, :controller
  alias Spacestead.{Builder, Registry}

  def create(conn, %{"space_id" => space_id, "id" => id, "builder" => params}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        not_found(conn)

      {_space, app} ->
        mode =
          case params["mode"] do
            "plan" -> :plan
            "chat" -> :chat
            _ -> :build
          end

        case Builder.start_run(conn.assigns.current_user, app, mode, params["prompt"] || "") do
          {:ok, _run} ->
            conn
            |> put_flash(:info, "#{String.capitalize(to_string(mode))} run started.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")

          {:error, :not_configured} ->
            conn
            |> put_flash(
              :error,
              "No AI provider configured yet. An admin can add one in Settings → AI providers."
            )
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")

          {:error, :budget_exceeded} ->
            conn
            |> put_flash(:error, "Monthly AI budget cap reached. Raise it in Settings.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")

          {:error, :already_running} ->
            conn
            |> put_flash(:error, "A builder run is already in progress for this app.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")

          {:error, _} ->
            conn
            |> put_flash(:error, "Describe what you want first.")
            |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")
        end
    end
  end

  def approve_plan(conn, %{"space_id" => space_id, "id" => id, "run_id" => run_id}) do
    with {_space, app} <- Registry.get_owned_app(conn.assigns.current_user, space_id, id),
         run when not is_nil(run) <-
           Enum.find(Builder.list_runs(app), &(&1.id == run_id and &1.mode == :plan)) do
      case Builder.approve_plan(conn.assigns.current_user, app, run) do
        {:ok, _} ->
          conn
          |> put_flash(:info, "Plan approved — building.")
          |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")

        {:error, reason} ->
          conn
          |> put_flash(:error, "Could not start build: #{reason}")
          |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")
      end
    else
      _ -> not_found(conn)
    end
  end

  def confirm_deploy(conn, %{"space_id" => space_id, "id" => id, "run_id" => run_id}) do
    with {_space, app} <- Registry.get_owned_app(conn.assigns.current_user, space_id, id),
         run when not is_nil(run) <- Enum.find(Builder.list_runs(app), &(&1.id == run_id)),
         {:ok, _run} <- Builder.confirm_deploy(conn.assigns.current_user, app, run) do
      conn
      |> put_flash(:info, "Deployed.")
      |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}?tab=preview")
    else
      _ ->
        conn
        |> put_flash(:error, "That version cannot be deployed.")
        |> redirect(to: ~p"/spaces/#{space_id}/apps/#{id}")
    end
  end

  @doc "Poll endpoint: latest run status for the workspace UI."
  def status(conn, %{"space_id" => space_id, "id" => id}) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, id) do
      nil ->
        conn |> put_status(:not_found) |> json(%{error: "not found"})

      {_space, app} ->
        case Builder.latest_run(app) do
          nil ->
            json(conn, %{status: "none"})

          run ->
            json(conn, %{
              status: run.status,
              mode: run.mode,
              summary: run.summary,
              error: run.error,
              version_id: run.version_id
            })
        end
    end
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")
end
