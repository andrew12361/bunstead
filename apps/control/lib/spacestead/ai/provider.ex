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
  # Estimates only. Unknown models use a conservative fallback rate
  # (below) so the monthly budget cap can actually trip for them;
  # only a recognizably local endpoint estimates $0.
  @rates [
    {"claude-opus", {15.0, 75.0}},
    {"claude-sonnet", {3.0, 15.0}},
    {"claude-haiku", {0.8, 4.0}},
    {"gpt-4o-mini", {0.15, 0.6}},
    {"gpt-4o", {2.5, 10.0}},
    {"gpt-4.1-mini", {0.4, 1.6}},
    {"gpt-4.1", {2.0, 8.0}}
  ]

  # Conservative fallback for models with no known list price:
  # $5 input / $25 output per million tokens (between Sonnet- and
  # Opus-class pricing). Deliberately not $0: a $0 estimate would
  # make the monthly budget cap meaningless for unknown models.
  @fallback_rate {5.0, 25.0}

  def fallback_rate, do: @fallback_rate

  @doc "True when the model has a known list-price rate."
  def known_model?(model) do
    Enum.any?(@rates, fn {prefix, _} -> String.starts_with?(model || "", prefix) end)
  end

  @doc """
  Estimated cost in micro-USD (integer).

  Known models use list prices; unknown models use the documented
  fallback rate so the budget cap still trips. Pass
  `base_url: url` (or a config map) so a local endpoint
  (localhost / loopback / private LAN / host.docker.internal)
  estimates $0 — local inference really is free.
  """
  def estimate_cost_microusd(model, input_tokens, output_tokens, opts \\ []) do
    base_url =
      cond do
        is_map(opts) -> Map.get(opts, :base_url)
        is_list(opts) -> Keyword.get(opts, :base_url)
        true -> nil
      end

    rate =
      cond do
        known_model?(model) ->
          {_, rate} =
            Enum.find(@rates, fn {prefix, _} -> String.starts_with?(model || "", prefix) end)

          rate

        local_endpoint?(base_url) ->
          {0.0, 0.0}

        true ->
          @fallback_rate
      end

    {in_rate, out_rate} = rate
    round(input_tokens * in_rate + output_tokens * out_rate)
  end

  @doc "True for localhost / loopback / private-LAN / docker-host endpoints."
  def local_endpoint?(url) when is_binary(url) and url != "" do
    host =
      case URI.parse(url) do
        %URI{host: host} when is_binary(host) -> String.downcase(host)
        _ -> nil
      end

    cond do
      host in [nil, ""] -> false
      host in ["localhost", "host.docker.internal", "::1"] -> true
      String.ends_with?(host, ".local") -> true
      true -> private_ip?(host)
    end
  end

  def local_endpoint?(_), do: false

  defp private_ip?(host) do
    case :inet.parse_address(String.to_charlist(host)) do
      {:ok, {127, _, _, _}} -> true
      {:ok, {10, _, _, _}} -> true
      {:ok, {192, 168, _, _}} -> true
      {:ok, {172, b, _, _}} when b in 16..31 -> true
      {:ok, {0, 0, 0, 0, 0, 0, 0, 1}} -> true
      _ -> false
    end
  end

  @doc """
  Human label for how a model's cost is estimated, for usage UI:
  list price, fallback estimate (unknown model), or local/free.
  """
  def cost_estimate_label(model, base_url \\ nil) do
    cond do
      known_model?(model) ->
        "estimated from list prices"

      local_endpoint?(base_url) ->
        "local model — estimated $0"

      true ->
        {in_rate, out_rate} = @fallback_rate

        "unknown model — estimated at fallback rate " <>
          "($#{trim_rate(in_rate)}/$#{trim_rate(out_rate)} per Mtok) " <>
          "so the budget cap still applies"
    end
  end

  defp trim_rate(rate) when rate == trunc(rate), do: Integer.to_string(trunc(rate))
  defp trim_rate(rate), do: Float.to_string(rate)

  def format_usd(microusd) when is_integer(microusd) do
    dollars = microusd / 1_000_000
    "$" <> :erlang.float_to_binary(dollars, decimals: if(dollars < 0.1, do: 4, else: 2))
  end
end
