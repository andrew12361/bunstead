defmodule Spacestead.AI.Providers.Anthropic do
  @behaviour Spacestead.AI.Provider
  alias Spacestead.AI.HTTP

  @default_base "https://api.anthropic.com"

  @impl true
  def complete(config, messages, opts) do
    {system, chat} =
      Enum.split_with(messages, &(&1.role == "system"))

    body = %{
      model: config.model,
      max_tokens: Keyword.get(opts, :max_tokens, 8192),
      system: system |> Enum.map_join("\n\n", & &1.content),
      messages: Enum.map(chat, &%{role: &1.role, content: &1.content})
    }

    url = base(config) <> "/v1/messages"

    case HTTP.post_json(url, headers(config), body, Keyword.get(opts, :timeout_ms, 120_000)) do
      {:ok, %{"content" => blocks, "usage" => usage}} ->
        text =
          blocks
          |> Enum.filter(&(&1["type"] == "text"))
          |> Enum.map_join("", & &1["text"])

        {:ok,
         %{
           text: text,
           input_tokens: usage["input_tokens"] || 0,
           output_tokens: usage["output_tokens"] || 0
         }}

      {:ok, other} ->
        {:error, "Unexpected Anthropic response: #{inspect(other) |> String.slice(0, 300)}"}

      error ->
        error
    end
  end

  @impl true
  def test_connection(config) do
    body = %{
      model: config.model,
      max_tokens: 1,
      messages: [%{role: "user", content: "ping"}]
    }

    case HTTP.post_json(base(config) <> "/v1/messages", headers(config), body, 30_000) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  defp base(config),
    do: String.trim_trailing(config.base_url || @default_base, "/")

  defp headers(config) do
    [
      {"x-api-key", config.api_key || ""},
      {"anthropic-version", "2023-06-01"}
    ]
  end
end
