defmodule SpacesteadWeb.GatewayController do
  @moduledoc """
  Authenticated gateway to a deployed app: serves its built client and
  proxies POST ./actions to its Bun worker. Owner-only (others get 404),
  CSP-isolated, traversal-safe, body-size and timeout bounded.
  """
  use SpacesteadWeb, :controller
  alias Spacestead.{Registry, Runtime}
  alias Spacestead.Runtime.{Paths, Worker}

  @max_body 1_048_576
  @csp "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; " <>
         "img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; " <>
         "frame-ancestors 'self'; base-uri 'self'; form-action 'self'; object-src 'none'"

  @types %{
    ".html" => "text/html; charset=utf-8",
    ".js" => "text/javascript; charset=utf-8",
    ".css" => "text/css; charset=utf-8",
    ".json" => "application/json",
    ".svg" => "image/svg+xml",
    ".png" => "image/png",
    ".jpg" => "image/jpeg",
    ".ico" => "image/x-icon",
    ".woff2" => "font/woff2",
    ".map" => "application/json",
    ".txt" => "text/plain; charset=utf-8"
  }

  def serve(conn, %{"space_id" => space_id, "app_id" => app_id} = params) do
    path = params["path"] || []

    with {space, app} <- owned(conn, space_id, app_id),
         version when not is_nil(version) <- Runtime.current_version(app) do
      _ = space
      rel = if path == [], do: "index.html", else: Path.join(path)
      base = Paths.client_dir(app.id, version.version)

      target =
        case Paths.safe_join(base, rel) do
          nil -> nil
          p -> if File.regular?(p), do: p, else: spa_fallback(base, rel)
        end

      if target do
        Worker.touch(app.id)

        conn
        |> put_resp_header("content-security-policy", @csp)
        |> put_resp_header("x-content-type-options", "nosniff")
        |> put_resp_header("referrer-policy", "same-origin")
        |> put_resp_content_type(
          Map.get(@types, Path.extname(target), "application/octet-stream")
        )
        |> send_file(200, target)
      else
        not_found(conn)
      end
    else
      _ -> not_found(conn)
    end
  end

  def actions(conn, %{"space_id" => space_id, "app_id" => app_id}) do
    with {_space, app} <- owned(conn, space_id, app_id),
         :ok <- check_origin(conn),
         {:ok, body, conn} <- read_limited(conn),
         {:ok, port} <- Runtime.ensure_worker(app) do
      Worker.touch(app.id)
      request_id = get_req_header(conn, "x-request-id") |> List.first() || Ecto.UUID.generate()

      case proxy(port, body, request_id) do
        {:ok, status, resp_body} ->
          conn
          |> put_resp_header("x-request-id", request_id)
          |> put_resp_content_type("application/json")
          |> send_resp(status, resp_body)

        {:error, _} ->
          json_error(conn, 502, "worker_unavailable", "App worker did not respond")
      end
    else
      {:error, :too_large} -> json_error(conn, 413, "too_large", "Request body too large")
      {:error, :bad_origin} -> json_error(conn, 403, "bad_origin", "Cross-origin action rejected")
      {:error, :not_deployed} -> json_error(conn, 404, "not_deployed", "App is not deployed")
      _ -> not_found(conn)
    end
  end

  defp owned(conn, space_id, app_id) do
    case Registry.get_owned_app(conn.assigns.current_user, space_id, app_id) do
      nil -> nil
      pair -> pair
    end
  end

  defp spa_fallback(base, rel) do
    if Path.extname(rel) == "" do
      index = Path.join(base, "index.html")
      if File.regular?(index), do: index
    end
  end

  defp check_origin(conn) do
    case get_req_header(conn, "origin") do
      [] -> :ok
      [origin] -> if URI.parse(origin).host == conn.host, do: :ok, else: {:error, :bad_origin}
    end
  end

  defp read_limited(conn) do
    if Map.has_key?(conn.assigns, :gateway_raw_body) do
      # Cached by CacheBodyReader before Plug.Parsers consumed the
      # body (JSON/urlencoded). Already capped at @max_body + 1.
      body = conn.assigns.gateway_raw_body
      if byte_size(body) <= @max_body, do: {:ok, body, conn}, else: {:error, :too_large}
    else
      read_body_limited(conn)
    end
  end

  defp read_body_limited(conn) do
    case Plug.Conn.read_body(conn, length: @max_body + 1) do
      {:ok, body, conn} when byte_size(body) <= @max_body -> {:ok, body, conn}
      {:ok, _, _} -> {:error, :too_large}
      {:more, _, _} -> {:error, :too_large}
      _ -> {:error, :too_large}
    end
  end

  defp proxy(port, body, request_id) do
    url = ~c"http://127.0.0.1:#{port}/actions"
    headers = [{~c"x-request-id", String.to_charlist(request_id)}]

    case :httpc.request(
           :post,
           {url, headers, ~c"application/json", body},
           [timeout: 35_000, connect_timeout: 2_000],
           body_format: :binary
         ) do
      {:ok, {{_, status, _}, _headers, resp}} -> {:ok, status, resp}
      {:error, reason} -> {:error, reason}
    end
  end

  defp json_error(conn, status, code, message) do
    conn
    |> put_status(status)
    |> json(%{error: %{code: code, message: message}})
  end

  defp not_found(conn), do: conn |> put_status(:not_found) |> text("Not found")
end
