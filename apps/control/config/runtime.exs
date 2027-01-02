import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/spacestead start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :spacestead, SpacesteadWeb.Endpoint, server: true
end

# Container templates (Unraid especially) pass unset optional variables as
# empty strings, so treat "" exactly like unset everywhere below.
env = fn name ->
  case System.get_env(name) do
    value when value in [nil, ""] -> nil
    value -> value
  end
end

parse_port = fn name, value ->
  case Integer.parse(value) do
    {port, ""} when port in 1..65_535 ->
      port

    _ ->
      raise """
      environment variable #{name} must be a port number between 1 and 65535, got: #{inspect(value)}
      """
  end
end

listen_port = parse_port.("PORT", env.("PORT") || "4000")

config :spacestead, SpacesteadWeb.Endpoint, http: [port: listen_port]

if config_env() == :dev do
  # Reload browser tabs when matching files change.
  config :spacestead, SpacesteadWeb.Endpoint,
    live_reload: [
      web_console_logger: true,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/spacestead_web/router\.ex$"E,
        ~r"lib/spacestead_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  # SPACESTEAD_* is current; BUNSTEAD_* (pre-rename) remains accepted so
  # existing Unraid/compose installs keep working after the rename.
  data_dir = env.("SPACESTEAD_DATA_DIR") || env.("BUNSTEAD_DATA_DIR") || "/data"

  # Existing installs have control/bunstead.db; keep using it rather than
  # silently starting over with an empty spacestead.db. Fresh installs get
  # spacestead.db. DATABASE_PATH always wins when set explicitly.
  legacy_database_path = Path.join([data_dir, "control", "bunstead.db"])
  current_database_path = Path.join([data_dir, "control", "spacestead.db"])

  database_path =
    case env.("DATABASE_PATH") do
      nil ->
        cond do
          File.exists?(legacy_database_path) and File.exists?(current_database_path) ->
            # Both exist. Keep using bunstead.db: a spacestead.db sitting
            # next to it is most often an empty database created by a boot
            # that missed the legacy file (changed data dir, one-off
            # DATABASE_PATH), and switching to it would silently "lose"
            # every account and app. No size/mtime heuristic: those flip
            # between boots (VACUUM, WAL checkpoints, boot backups), and a
            # database choice must be deterministic. Warn loudly instead
            # and let the owner decide explicitly.
            IO.puts(:stderr, """
            WARNING: both control databases exist:
              #{legacy_database_path}
              #{current_database_path}
            Using #{legacy_database_path} (the pre-rename database).
            If #{current_database_path} is the one with your data, stop the
            container, set DATABASE_PATH=#{current_database_path} explicitly
            (or remove/rename the other file), and start again.
            """)

            legacy_database_path

          File.exists?(legacy_database_path) ->
            legacy_database_path

          true ->
            current_database_path
        end

      path ->
        if Path.type(path) == :absolute do
          path
        else
          # A relative DATABASE_PATH used to resolve against the release
          # directory (/app), outside the persistent volume, so the
          # database vanished on container recreation. Anchor it under
          # the data dir instead.
          resolved = Path.join(data_dir, path)

          IO.puts(
            :stderr,
            "WARNING: DATABASE_PATH=#{inspect(path)} is relative; using #{resolved} (under the data directory)"
          )

          resolved
        end
    end

  # The release entrypoint also creates this directory; doing it here keeps
  # `bin/spacestead start` usable outside the container image.
  File.mkdir_p!(Path.dirname(database_path))

  config :spacestead, data_dir: data_dir, boot_backup: true

  config :spacestead, :runtime,
    data_dir: data_dir,
    idle_timeout_ms:
      String.to_integer(
        env.("SPACESTEAD_WORKER_IDLE_MS") ||
          env.("BUNSTEAD_WORKER_IDLE_MS") || "900000"
      ),
    build_timeout_ms: 120_000

  config :spacestead, Spacestead.Repo,
    database: database_path,
    pool_size: String.to_integer(env.("POOL_SIZE") || "5"),
    journal_mode: :wal,
    busy_timeout: 5_000,
    foreign_keys: :on

  secret_key_base = env.("SECRET_KEY_BASE")

  secret_placeholder? =
    is_binary(secret_key_base) and
      (String.starts_with?(String.downcase(secret_key_base), "replace-me") or
         String.starts_with?(String.downcase(secret_key_base), "changeme") or
         String.starts_with?(String.downcase(secret_key_base), "change-me"))

  if is_nil(secret_key_base) or secret_placeholder? or byte_size(secret_key_base) < 64 do
    raise """
    environment variable SECRET_KEY_BASE is missing, still set to a
    placeholder, or shorter than 64 bytes. It signs/encrypts cookies and
    stored secrets, so it must be a long random value.

    Generate one with either:
        openssl rand -base64 64
        mix phx.gen.secret

    On Unraid, paste the result into the SECRET_KEY_BASE field of the
    Spacestead container template. Keep it stable across restarts and
    upgrades: changing it invalidates existing sessions and makes stored
    AI provider keys / app secrets undecryptable (they must be re-entered).
    """
  end

  # PHX_HOST is only the hostname/IP used to build absolute URLs (invite
  # links above all); it does not change what the server listens on. On
  # Unraid/LAN it should be the server's IP or hostname, not localhost,
  # or invite links will point at the recipient's own machine.
  host =
    (env.("PHX_HOST") || "localhost")
    |> String.trim()
    |> String.replace_prefix("http://", "")
    |> String.replace_prefix("https://", "")
    |> String.split("/")
    |> hd()

  # Drop a pasted ":port" suffix (single colon + digits; IPv6 literals have
  # several colons and are left alone). The URL port is PHX_URL_PORT.
  host =
    case String.split(host, ":") do
      [name, port] ->
        if String.match?(port, ~r/^\d+$/), do: name, else: host

      _ ->
        host
    end

  host = if host == "", do: "localhost", else: host

  scheme = String.downcase(env.("PHX_SCHEME") || "http")

  unless scheme in ["http", "https"] do
    raise """
    environment variable PHX_SCHEME must be "http" or "https", got: #{inspect(scheme)}
    Leave it unset (http) unless Spacestead sits behind a TLS reverse proxy,
    in which case set PHX_SCHEME=https and PHX_URL_PORT=443.
    """
  end

  # PHX_URL_PORT is the port in generated URLs, which differs from the
  # listen port when a reverse proxy or a different host port mapping is
  # in front. Unset/empty means "same as the listen port".
  url_port =
    case env.("PHX_URL_PORT") do
      nil -> listen_port
      value -> parse_port.("PHX_URL_PORT", value)
    end

  config :spacestead, :dns_cluster_query, env.("DNS_CLUSTER_QUERY")

  config :spacestead, SpacesteadWeb.Endpoint,
    url: [host: host, port: url_port, scheme: scheme],
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: listen_port],
    secret_key_base: secret_key_base,
    check_origin: false
end
