defmodule SpacesteadWeb.ScheduleController do
  @moduledoc """
  Global Schedules surface plus the actions the app-workspace
  Schedules tab posts to. All access is owner-scoped through
  `Spacestead.Scheduling` (other users get 404).
  """
  use SpacesteadWeb, :controller
  alias Spacestead.Scheduling

  def index(conn, _params) do
    user = conn.assigns.current_user

    render(conn, :index,
      schedules: Scheduling.list_schedules(user),
      recent_runs: Scheduling.list_recent_runs(user)
    )
  end

  def new(conn, params) do
    render(conn, :new,
      apps: Scheduling.list_schedulable_apps(conn.assigns.current_user),
      schedule: nil,
      changeset: nil,
      params: %{},
      return_to: safe_return_to(params["return_to"])
    )
  end

  def create(conn, %{"schedule" => params} = all_params) do
    user = conn.assigns.current_user
    return_to = safe_return_to(all_params["return_to"])
    {space_id, app_id} = space_app_ids(params)

    case Scheduling.create_schedule(user, space_id, app_id, params) do
      {:ok, schedule} ->
        conn
        |> put_flash(:info, "Schedule “#{schedule.name}” created.")
        |> redirect(to: return_to)

      {:error, :not_found} ->
        not_found(conn)

      {:error, :schedule_limit_reached} ->
        conn
        |> put_flash(
          :error,
          "Schedule limit reached (#{Scheduling.max_schedules_per_user()} per user)."
        )
        |> redirect(to: return_to)

      {:error, changeset} ->
        conn
        |> put_status(:unprocessable_entity)
        |> render(:new,
          apps: Scheduling.list_schedulable_apps(user),
          schedule: nil,
          changeset: changeset,
          params: params,
          return_to: return_to
        )
    end
  end

  def edit(conn, %{"id" => id} = params) do
    case Scheduling.get_schedule(conn.assigns.current_user, id) do
      nil ->
        not_found(conn)

      schedule ->
        render(conn, :edit,
          schedule: schedule,
          runs: Scheduling.list_runs_for_schedule(schedule),
          changeset: nil,
          params: %{},
          return_to: safe_return_to(params["return_to"])
        )
    end
  end

  def update(conn, %{"id" => id, "schedule" => params} = all_params) do
    user = conn.assigns.current_user
    return_to = safe_return_to(all_params["return_to"])

    case Scheduling.update_schedule(user, id, params) do
      {:ok, schedule} ->
        conn
        |> put_flash(:info, "Schedule “#{schedule.name}” updated.")
        |> redirect(to: return_to)

      {:error, :not_found} ->
        not_found(conn)

      {:error, changeset} ->
        schedule = Scheduling.get_schedule(user, id)

        conn
        |> put_status(:unprocessable_entity)
        |> render(:edit,
          schedule: schedule,
          runs: Scheduling.list_runs_for_schedule(schedule),
          changeset: changeset,
          params: params,
          return_to: return_to
        )
    end
  end

  def delete(conn, %{"id" => id} = params) do
    case Scheduling.delete_schedule(conn.assigns.current_user, id) do
      {:ok, schedule} ->
        conn
        |> put_flash(:info, "Schedule “#{schedule.name}” deleted.")
        |> redirect(to: safe_return_to(params["return_to"]))

      {:error, :not_found} ->
        not_found(conn)
    end
  end

  def toggle(conn, %{"id" => id} = params) do
    user = conn.assigns.current_user

    enabled =
      case params["enabled"] do
        "true" -> true
        "false" -> false
        _ -> nil
      end

    result =
      if is_boolean(enabled) do
        Scheduling.set_enabled(user, id, enabled)
      else
        case Scheduling.get_schedule(user, id) do
          nil -> {:error, :not_found}
          schedule -> Scheduling.set_enabled(user, id, not schedule.enabled)
        end
      end

    case result do
      {:ok, schedule} ->
        conn
        |> put_flash(
          :info,
          "Schedule “#{schedule.name}” #{if schedule.enabled, do: "enabled", else: "disabled"}."
        )
        |> redirect(to: safe_return_to(params["return_to"]))

      {:error, :not_found} ->
        not_found(conn)

      {:error, changeset} ->
        message =
          changeset
          |> Ecto.Changeset.traverse_errors(fn {msg, _} -> msg end)
          |> Enum.map_join("; ", fn {field, msgs} -> "#{field} #{Enum.join(msgs, ", ")}" end)

        conn
        |> put_flash(:error, "Could not enable schedule: #{message}")
        |> redirect(to: safe_return_to(params["return_to"]))
    end
  end

  def run(conn, %{"id" => id} = params) do
    case Scheduling.run_now(conn.assigns.current_user, id) do
      {:ok, run} ->
        {kind, message} =
          case run.status do
            :succeeded -> {:info, "Run succeeded. Output is in the run history."}
            :failed -> {:error, "Run failed: #{run.error}"}
            _ -> {:info, "Run started. It will appear in the run history."}
          end

        conn |> put_flash(kind, message) |> redirect(to: safe_return_to(params["return_to"]))

      {:error, :not_found} ->
        not_found(conn)

      {:error, _} ->
        conn
        |> put_flash(:error, "Could not start the run.")
        |> redirect(to: safe_return_to(params["return_to"]))
    end
  end

  defp space_app_ids(%{"app_ref" => ref}) when is_binary(ref) do
    case String.split(ref, ":", parts: 2) do
      [space_id, app_id] -> {space_id, app_id}
      _ -> {nil, nil}
    end
  end

  defp space_app_ids(params), do: {params["space_id"], params["app_id"]}

  # Only same-site schedule/app paths may be redirect targets.
  defp safe_return_to(path) when is_binary(path) do
    if Regex.match?(~r{\A/(schedules|spaces)(/|\?|#|\z)}, path) and
         not String.contains?(path, "\\") do
      path
    else
      "/schedules"
    end
  end

  defp safe_return_to(_), do: "/schedules"

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")
end
