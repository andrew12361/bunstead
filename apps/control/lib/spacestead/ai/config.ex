defmodule Spacestead.AI.Config do
  @moduledoc """
  Effective AI provider configuration: admin settings in the control DB,
  with environment overrides (documented in .env.example):

    SPACESTEAD_AI_PROVIDER, SPACESTEAD_AI_MODEL, SPACESTEAD_AI_API_KEY,
    SPACESTEAD_AI_BASE_URL, SPACESTEAD_AI_MONTHLY_BUDGET_USD,
    SPACESTEAD_AI_CONFIRM_BEFORE_DEPLOY

  The stored API key is AES-256-GCM encrypted with a key derived from
  SECRET_KEY_BASE. Changing SECRET_KEY_BASE makes the stored key
  undecryptable (re-enter it); backups alone cannot decrypt it.
  """

  alias Spacestead.Settings

  @default_models %{
    "anthropic" => "claude-sonnet-4-5",
    "openai" => "gpt-4o",
    "openai_compatible" => nil
  }

  def effective(settings \\ Settings.get()) do
    provider = env("SPACESTEAD_AI_PROVIDER") || settings.ai_provider || "anthropic"
    model = env("SPACESTEAD_AI_MODEL") || settings.ai_model || @default_models[provider]
    base_url = env("SPACESTEAD_AI_BASE_URL") || settings.ai_base_url

    api_key =
      env("SPACESTEAD_AI_API_KEY") ||
        (settings.ai_api_key_ciphertext && decrypt_key(settings.ai_api_key_ciphertext))

    budget_cents =
      case env("SPACESTEAD_AI_MONTHLY_BUDGET_USD") do
        nil -> settings.ai_monthly_budget_cents || 2500
        usd -> round(parse_float(usd) * 100)
      end

    confirm =
      case env("SPACESTEAD_AI_CONFIRM_BEFORE_DEPLOY") do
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
      env("SPACESTEAD_AI_API_KEY") -> :env
      settings.ai_api_key_ciphertext -> :stored
      true -> :none
    end
  end

  # SPACESTEAD_* is current; BUNSTEAD_* (pre-rename) remains accepted.
  defp env("SPACESTEAD_" <> rest = name) do
    env_value(name) || env_value("BUNSTEAD_" <> rest)
  end

  defp env(name), do: env_value(name)

  defp env_value(name) do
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

  # Keys stored before the rename were derived with the "bunstead-"
  # prefix; decrypt_key/1 falls back to that derivation so existing
  # installs do not lose their stored provider key.
  defp legacy_encryption_key do
    secret =
      env("SECRET_KEY_BASE") ||
        Application.get_env(:spacestead, SpacesteadWeb.Endpoint)[:secret_key_base] ||
        raise "SECRET_KEY_BASE is required to encrypt AI provider keys"

    :crypto.hash(:sha256, "bunstead-ai-key-v1:" <> secret)
  end

  defp encryption_key do
    secret =
      env("SECRET_KEY_BASE") ||
        Application.get_env(:spacestead, SpacesteadWeb.Endpoint)[:secret_key_base] ||
        raise "SECRET_KEY_BASE is required to encrypt AI provider keys"

    :crypto.hash(:sha256, "spacestead-ai-key-v1:" <> secret)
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
           decrypt_with(encryption_key(), nonce, ciphertext, tag) ||
             decrypt_with(legacy_encryption_key(), nonce, ciphertext, tag) do
      plaintext
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp decrypt_with(key, nonce, ciphertext, tag) do
    case :crypto.crypto_one_time_aead(:aes_256_gcm, key, nonce, ciphertext, "", tag, false) do
      plaintext when is_binary(plaintext) -> plaintext
      _ -> nil
    end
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
