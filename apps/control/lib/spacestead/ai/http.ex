defmodule Spacestead.AI.HTTP do
  @moduledoc "Minimal JSON POST/GET over :httpc with TLS verification."

  def post_json(url, headers, body, timeout_ms) do
    request = {
      String.to_charlist(url),
      Enum.map(headers, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end),
      ~c"application/json",
      Jason.encode!(body)
    }

    case :httpc.request(:post, request, http_opts(url, timeout_ms), body_format: :binary) do
      {:ok, {{_, status, _}, _headers, resp}} -> decode(status, resp)
      {:error, reason} -> {:error, "Provider request failed: #{inspect(reason)}"}
    end
  end

  def get_json(url, headers, timeout_ms) do
    request = {
      String.to_charlist(url),
      Enum.map(headers, fn {k, v} -> {String.to_charlist(k), String.to_charlist(v)} end)
    }

    case :httpc.request(:get, request, http_opts(url, timeout_ms), body_format: :binary) do
      {:ok, {{_, status, _}, _headers, resp}} -> decode(status, resp)
      {:error, reason} -> {:error, "Provider request failed: #{inspect(reason)}"}
    end
  end

  defp decode(status, resp) when status in 200..299 do
    case Jason.decode(resp) do
      {:ok, json} -> {:ok, json}
      _ -> {:error, "Provider returned non-JSON response (HTTP #{status})"}
    end
  end

  defp decode(status, resp) do
    detail =
      case Jason.decode(resp) do
        {:ok, %{"error" => %{"message" => message}}} -> message
        {:ok, %{"error" => message}} when is_binary(message) -> message
        _ -> String.slice(resp, 0, 300)
      end

    {:error, "Provider HTTP #{status}: #{detail}"}
  end

  defp http_opts(url, timeout_ms) do
    base = [timeout: timeout_ms, connect_timeout: 15_000]

    if String.starts_with?(url, "https://") do
      Keyword.put(base, :ssl,
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        depth: 3,
        customize_hostname_check: [
          match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
        ]
      )
    else
      base
    end
  end
end
