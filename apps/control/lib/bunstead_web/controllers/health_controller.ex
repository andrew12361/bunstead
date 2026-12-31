defmodule BunsteadWeb.HealthController do
  use BunsteadWeb, :controller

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
          service: "bunstead",
          version: version(),
          stage: "stage-1-skeleton",
          database: "ok"
        })

      :error ->
        conn
        |> put_status(:service_unavailable)
        |> json(%{
          ok: false,
          service: "bunstead",
          version: version(),
          stage: "stage-1-skeleton",
          database: "unavailable"
        })
    end
  end

  defp database_status do
    case Ecto.Adapters.SQL.query(Bunstead.Repo, "SELECT 1", []) do
      {:ok, _result} -> :ok
      {:error, _reason} -> :error
    end
  rescue
    _ -> :error
  catch
    :exit, _ -> :error
  end

  defp version do
    case Application.spec(:bunstead, :vsn) do
      nil -> "unknown"
      vsn -> to_string(vsn)
    end
  end
end
