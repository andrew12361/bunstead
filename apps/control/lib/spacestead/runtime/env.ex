defmodule Spacestead.Runtime.Env do
  @moduledoc """
  Whitelist environment construction for Bun worker / smoke processes.

  Erlang ports *extend* the parent environment by default: an `env:`
  entry only overrides that one variable, everything else from the
  control plane (SECRET_KEY_BASE, the AI provider key, release cookie,
  database path, ...) would otherwise be readable by generated app
  code via `process.env`. So every parent variable that is not
  explicitly kept is passed as `{name, false}`, which unsets it in
  the child.

  Kept from the parent: only `PATH`, `HOME`, and locale/timezone
  basics. Everything the runner needs (APP_MODULE, PORT, limits,
  `SPACESTEAD_SECRET_<NAME>` app secrets, ...) is passed in
  explicitly by the caller. Caller entries that name a sensitive
  control-plane variable are dropped as defense in depth (app
  secrets under `SPACESTEAD_SECRET_` are the one exception — those
  are injected on purpose).
  """

  @keep_from_parent ~w(PATH HOME LANG LC_ALL TZ)

  @sensitive_exact ~w(
    SECRET_KEY_BASE RELEASE_COOKIE DATABASE_PATH DATABASE_URL
    DNS_CLUSTER_QUERY POOL_SIZE
  )

  # SPACESTEAD_SECRET_<NAME> is exempted in sensitive?/1.
  @sensitive_prefixes ~w(
    SPACESTEAD_ BUNSTEAD_ PHX_ RELEASE_ ERL_ ELIXIR_ MIX_ HEX_
  )

  @doc "True for control-plane variables that must never reach a worker."
  def sensitive?("SPACESTEAD_SECRET_" <> _name), do: false

  def sensitive?(name) when is_binary(name) do
    name in @sensitive_exact or
      Enum.any?(@sensitive_prefixes, &String.starts_with?(name, &1))
  end

  @doc """
  Build the child environment as `[{name, value | false}]` from the
  caller's explicit `entries` and the `parent` environment map
  (defaults to the real one; injectable for tests). `false` means
  "unset in the child" in Erlang port terms.
  """
  def build(entries, parent \\ System.get_env()) do
    provided =
      entries
      |> Enum.reject(fn {name, _value} -> sensitive?(name) end)
      |> Map.new()

    unsets =
      for {name, _value} <- parent,
          name not in @keep_from_parent,
          not Map.has_key?(provided, name) do
        {name, false}
      end

    keeps =
      for name <- @keep_from_parent,
          Map.has_key?(parent, name),
          not Map.has_key?(provided, name) do
        {name, Map.fetch!(parent, name)}
      end

    unsets ++ keeps ++ Map.to_list(provided)
  end

  @doc "Port-ready form of `build/2`: charlist names/values, `false` kept."
  def port_env(entries, parent \\ System.get_env()) do
    Enum.map(build(entries, parent), fn
      {name, false} -> {String.to_charlist(name), false}
      {name, value} -> {String.to_charlist(name), String.to_charlist(value)}
    end)
  end

  @doc """
  `System.cmd`-ready form of `build/2` (`nil` unsets there, where
  ports use `false`). Used for build/typecheck subprocesses too, so
  no child of the control plane inherits its secrets.
  """
  def system_env(entries \\ [], parent \\ System.get_env()) do
    Enum.map(build(entries, parent), fn
      {name, false} -> {name, nil}
      {name, value} -> {name, value}
    end)
  end
end
