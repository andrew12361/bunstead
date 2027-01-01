defmodule Spacestead.AI.Providers.OpenAI do
  @moduledoc "OpenAI Chat Completions; also OpenAI-compatible endpoints (incl. local)."
  @behaviour Spacestead.AI.Provider
  alias Spacestead.AI.HTTP

  @default_base "https://api.openai.com/v1"

  @impl true
  def complete(config, messages, opts) do
    body = %{
      model: config.model,
      messages: Enum.map(messages, &%{role: &1.role, content: &1.content}),
      max_tokens: Keyword.get(opts, :max_tokens, 8192)
    }

    body =
      if Keyword.get(opts, :response_format) == :json do
        Map.put(body, :response_format, %{type: "json_object"})
      else
        body
      end

    case HTTP.post_json(
           base(config) <> "/chat/completions",
           headers(config),
           body,
           Keyword.get(opts, :timeout_ms, 120_000)
         ) do
      {:ok, %{"choices" => [%{"message" => %{"content" => text}} | _], "usage" => usage}} ->
        {:ok,
         %{
           text: text || "",
           input_tokens: usage["prompt_tokens"] || 0,
           output_tokens: usage["completion_tokens"] || 0
         }}

      {:ok, other} ->
        {:error, "Unexpected provider response: #{inspect(other) |> String.slice(0, 300)}"}

      error ->
        error
    end
  end

  @impl true
  def test_connection(config) do
    case HTTP.get_json(base(config) <> "/models", headers(config), 30_000) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp base(config), do: String.trim_trailing(config.base_url || @default_base, "/")

  defp headers(config) do
    if config.api_key not in [nil, ""] do
      [{"authorization", "Bearer " <> config.api_key}]
    else
      []
    end
  end
end
