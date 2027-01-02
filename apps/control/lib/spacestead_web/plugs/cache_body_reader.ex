defmodule SpacesteadWeb.Plugs.CacheBodyReader do
  @moduledoc """
  `Plug.Parsers` body reader that caches the raw request body for the
  app gateway actions endpoint.

  The gateway proxies the body verbatim to the app worker, but
  `Plug.Parsers` (JSON/urlencoded) consumes it first, so a later
  `Plug.Conn.read_body/2` in the controller would see `""`. Caching the
  raw bytes in `conn.assigns.gateway_raw_body` lets the controller
  forward exactly what the client sent (including non-object JSON).

  Only `POST /apps/:space_id/:app_id/actions` is cached — every other
  request (forms, ZIP uploads, …) is read through untouched, so large
  uploads are never held in assigns.

  The read is capped at the gateway's 1 MiB limit + 1 byte: a larger
  body is not read into memory in full. In that case the cached body
  is over the limit (so the controller answers its usual 413
  `too_large` JSON) and a synthetic `"{}"` is handed to the parser so
  parsing succeeds and the controller — not `Plug.Parsers` — produces
  the error response. The synthetic body is never proxied: the
  controller rejects over-limit bodies before contacting the worker.
  """

  # Must match @max_body in SpacesteadWeb.GatewayController.
  @max_body 1_048_576

  def read_body(conn, opts) do
    if gateway_actions?(conn) do
      opts =
        opts
        |> Keyword.put(:length, @max_body + 1)
        |> Keyword.put(:read_length, @max_body + 1)

      case Plug.Conn.read_body(conn, opts) do
        {:ok, body, conn} ->
          {:ok, body, Plug.Conn.assign(conn, :gateway_raw_body, body)}

        {:more, partial, conn} ->
          # Over the gateway limit: cache the (already over-limit)
          # partial body so the controller returns its 413 shape, and
          # give the parser a trivially valid body instead of raising
          # Plug.Parsers.RequestTooLargeError with a different shape.
          {:ok, "{}", Plug.Conn.assign(conn, :gateway_raw_body, partial)}

        other ->
          other
      end
    else
      Plug.Conn.read_body(conn, opts)
    end
  end

  defp gateway_actions?(conn) do
    conn.method == "POST" and
      Regex.match?(~r{\A/apps/[^/]+/[^/]+/actions\z}, conn.request_path)
  end
end
