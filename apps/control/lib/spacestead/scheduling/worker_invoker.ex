defmodule Spacestead.Scheduling.WorkerInvoker do
  @moduledoc """
  Default action invoker: ensures the app's Bun worker is running and
  POSTs `{action, args}` to its loopback `/actions` endpoint, exactly
  like the browser gateway does — minus the browser. Scheduled and
  manual runs share this path, so timeouts and limits match
  interactive calls.

  Injectable for tests via
  `config :spacestead, :schedule_invoker, MyInvoker`, where the module
  implements `invoke(app, action_name, args, opts)` returning
  `{:ok, output} | {:error, message}`.
  """

  alias Spacestead.Runtime
  alias Spacestead.Runtime.Worker

  @max_response_bytes 1_048_576

  def invoke(app, action_name, args, opts \\ []) do
    request_id = Keyword.get(opts, :request_id) || Ecto.UUID.generate()
    timeout = Keyword.get(opts, :timeout_ms, 35_000)

    case Runtime.ensure_worker(app) do
      {:ok, port} ->
        Worker.touch(app.id)
        body = Jason.encode!(%{action: action_name, args: args})
        post(port, body, request_id, timeout)

      {:error, :not_deployed} ->
        {:error, "App is not deployed"}

      {:error, reason} ->
        {:error, "App worker could not start: #{inspect(reason)}"}
    end
  end

  defp post(port, body, request_id, timeout) do
    url = ~c"http://127.0.0.1:#{port}/actions"
    headers = [{~c"x-request-id", String.to_charlist(request_id)}]

    case :httpc.request(
           :post,
           {url, headers, ~c"application/json", body},
           [timeout: timeout, connect_timeout: 2_000],
           body_format: :binary
         ) do
      {:ok, {{_, status, _}, _headers, resp}} when status in 200..299 ->
        cond do
          byte_size(resp) > @max_response_bytes ->
            {:error, "Action response too large (over #{@max_response_bytes} bytes)"}

          true ->
            case Jason.decode(resp) do
              {:ok, output} -> {:ok, output}
              {:error, _} -> {:error, "Action returned invalid JSON"}
            end
        end

      {:ok, {{_, status, _}, _headers, resp}} ->
        {:error, "Action failed (HTTP #{status}): #{error_message(resp)}"}

      {:error, reason} ->
        {:error, "App worker did not respond: #{inspect(reason)}"}
    end
  end

  defp error_message(resp) do
    case Jason.decode(resp) do
      {:ok, %{"error" => %{"message" => message}}} when is_binary(message) -> message
      _ -> String.slice(resp, 0, 500)
    end
  end
end
