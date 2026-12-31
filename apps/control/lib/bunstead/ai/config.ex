defmodule Bunstead.AI.Config do
  @moduledoc """
  Effective AI provider configuration: admin settings in the control DB,
  with environment overrides (documented in .env.example):

    BUNSTEAD_AI_PROVIDER, BUNSTEAD_AI_MODEL, BUNSTEAD_AI_API_KEY,
    BUNSTEAD_AI_BASE_URL, BUNSTEAD_AI_MONTHLY_BUDGET_USD,
    BUNSTEAD_AI_CONFIRM_BEFORE_DEPLOY

  The stored API key is AES-256-GCM encrypted with a key derived from
  SECRET_KEY_BASE. Changing SECRET_KEY_BASE makes the stored key
  undecryptable (re-enter it); backups alone cannot decrypt it.
  """

  alias Bunstead.Settings

  @default_models %{
    "anthropic" => "claude-sonnet-4-5",
    "openai" => "gpt-4o",
    "openai_compatible" => nil
  }

  def effective(settings \\ Settings.get()) do
    provider = env("BUNSTEAD_AI_PROVIDER") || settings.ai_provider || "anthropic"
    model = env("BUNSTEAD_AI_MODEL") || settings.ai_model || @default_models[provider]
    base_url = env("BUNSTEAD_AI_BASE_URL") || settings.ai_base_url

    api_key =
      env("BUNSTEAD_AI_API_KEY") ||
        (settings.ai_api_key_ciphertext && decrypt_key(settings.ai_api_key_ciphertext))

    budget_cents =
      case env("BUNSTEAD_AI_MONTHLY_BUDGET_USD") do
        nil -> settings.ai_monthly_budget_cents || 2500
        usd -> round(parse_float(usd) * 100)
      end

    confirm =
      case env("BUNSTEAD_AI_CONFIRM_BEFORE_DEPLOY") do
        nil -> settings.ai_confirm_before_deploy || false
        v -> v in ["1", "true", "yes"]
      end

    %{
      provider: provider,
      model: model,
      base_url: base_url,
      api_key: api_key,
      monthly_budget_cents: budget_cents,
      confirm_before_deploy: confirm,
      key_source: key_source(settings)
    }
  end

  @doc "Configured means we can actually call a provider: model present, and a key unless it's a keyless local OpenAI-compatible endpoint."
  def configured?(config \\ effective()) do
    is_binary(config.model) and config.model != "" and
      ((is_binary(config.api_key) and config.api_key != "") or
         (config.provider == "openai_compatible" and is_binary(config.base_url) and
            config.base_url != ""))
  end

  def masked_key(config \\ effective()) do
    case config.api_key do
      key when is_binary(key) and byte_size(key) > 4 ->
        "••••" <> String.slice(key, -4, 4)

      key when is_binary(key) and key != "" ->
        "••••"

      _ ->
        nil
    end
  end

  defp key_source(settings) do
    cond do
      env("BUNSTEAD_AI_API_KEY") -> :env
      settings.ai_api_key_ciphertext -> :stored
      true -> :none
    end
  end

  defp env(name) do
    case System.get_env(name) do
      nil -> nil
      "" -> nil
      value -> value
    end
  end

  defp parse_float(value) do
    case Float.parse(value) do
      {f, _} -> f
      :error -> 0.0
    end
  end

  # --- AES-256-GCM at rest -------------------------------------------------

  defp encryption_key do
    secret =
      env("SECRET_KEY_BASE") ||
        Application.get_env(:bunstead, BunsteadWeb.Endpoint)[:secret_key_base] ||
        raise "SECRET_KEY_BASE is required to encrypt AI provider keys"

    :crypto.hash(:sha256, "bunstead-ai-key-v1:" <> secret)
  end

  def encrypt_key(plaintext) do
    nonce = :crypto.strong_rand_bytes(12)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, encryption_key(), nonce, plaintext, "", true)

    Base.encode64(nonce <> tag <> ciphertext)
  end

  def decrypt_key(encoded) do
    with {:ok, <<nonce::binary-12, tag::binary-16, ciphertext::binary>>} <-
           Base.decode64(encoded),
         plaintext when is_binary(plaintext) <-
           :crypto.crypto_one_time_aead(
             :aes_256_gcm,
             encryption_key(),
             nonce,
             ciphertext,
             "",
             tag,
             false
           ) do
      plaintext
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  @doc "Redact secrets from text destined for logs, messages, or errors."
  def redact(text, config \\ nil)

  def redact(text, config) when is_binary(text) do
    text =
      case config && config.api_key do
        key when is_binary(key) and key != "" -> String.replace(text, key, "[redacted]")
        _ -> text
      end

    text
    |> String.replace(~r/sk-[A-Za-z0-9_-]{8,}/, "[redacted]")
    |> String.replace(~r/(?i)(bearer|x-api-key)[:\s]+\S+/, "\\1 [redacted]")
  end

  def redact(other, _config), do: other
end
