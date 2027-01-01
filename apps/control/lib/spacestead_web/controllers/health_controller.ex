defmodule SpacesteadWeb.HealthController do
  use SpacesteadWeb, :controller

  @doc """
  Liveness/readiness probe for Docker, Unraid, and reverse proxies.

  Returns 200 only when the control-plane database answers a trivial query.
  The payload intentionally contains no configuration, paths, or secrets.
  """
  def index(conn, _params) do
    case database_status() do
      :ok ->
        json(conn, %{
          ok: true,
          service: "spacestead",
          version: version(),
          stage: "stage-5-scheduling",
          database: "ok"
        })

      :error ->
        conn
        |> put_status(:service_unavailable)
        |> json(%{
          ok: false,
          service: "spacestead",
          version: version(),
          stage: "stage-5-scheduling",
          database: "unavailable"
        })
    end
  end

  defp database_status do
    case Ecto.Adapters.SQL.query(Spacestead.Repo, "SELECT 1", []) do
      {:ok, _result} -> :ok
      {:error, _reason} -> :error
    end
  rescue
    _ -> :error
  catch
    :exit, _ -> :error
  end

  defp version do
    case Application.spec(:spacestead, :vsn) do
      nil -> "unknown"
      vsn -> to_string(vsn)
    end
  end
end
