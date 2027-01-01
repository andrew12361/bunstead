defmodule Spacestead.AI.Provider do
  @moduledoc """
  Behaviour for AI providers plus dispatch and cost estimation.

  Implementations: Anthropic Messages API, OpenAI Chat Completions
  (also used for OpenAI-compatible endpoints incl. local models).
  Tests inject a fake via `config :spacestead, :ai_provider_module, Mod`.
  HTTP is OTP :httpc + Jason — no extra dependency.
  """

  @type config :: %{
          provider: String.t(),
          model: String.t() | nil,
          base_url: String.t() | nil,
          api_key: String.t() | nil
        }
  @type message :: %{role: String.t(), content: String.t()}
  @type result :: %{
          text: String.t(),
          input_tokens: non_neg_integer,
          output_tokens: non_neg_integer
        }

  @callback complete(config, [message], keyword) :: {:ok, result} | {:error, String.t()}
  @callback test_connection(config) :: :ok | {:error, String.t()}

  def module_for(config) do
    Application.get_env(:spacestead, :ai_provider_module) ||
      case config.provider do
        "anthropic" -> Spacestead.AI.Providers.Anthropic
        _ -> Spacestead.AI.Providers.OpenAI
      end
  end

  def complete(config, messages, opts \\ []),
    do: module_for(config).complete(config, messages, opts)

  def test_connection(config), do: module_for(config).test_connection(config)

  # Rough public list prices, USD per million tokens {input, output}.
  # Estimates only — unknown/local models estimate $0 and are labeled so.
  @rates [
    {"claude-opus", {15.0, 75.0}},
    {"claude-sonnet", {3.0, 15.0}},
    {"claude-haiku", {0.8, 4.0}},
    {"gpt-4o-mini", {0.15, 0.6}},
    {"gpt-4o", {2.5, 10.0}},
    {"gpt-4.1-mini", {0.4, 1.6}},
    {"gpt-4.1", {2.0, 8.0}}
  ]

  @doc "Estimated cost in micro-USD (integer). 0 for unknown/local models."
  def estimate_cost_microusd(model, input_tokens, output_tokens) do
    case Enum.find(@rates, fn {prefix, _} -> String.starts_with?(model || "", prefix) end) do
      {_, {in_rate, out_rate}} ->
        round(input_tokens * in_rate + output_tokens * out_rate)

      nil ->
        0
    end
  end

  def format_usd(microusd) when is_integer(microusd) do
    dollars = microusd / 1_000_000
    "$" <> :erlang.float_to_binary(dollars, decimals: if(dollars < 0.1, do: 4, else: 2))
  end
end
