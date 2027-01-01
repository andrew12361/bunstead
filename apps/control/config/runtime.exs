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

config :spacestead, SpacesteadWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", "4000"))]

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
  data_dir =
    System.get_env("SPACESTEAD_DATA_DIR") || System.get_env("BUNSTEAD_DATA_DIR", "/data")

  # Existing installs have control/bunstead.db; keep using it rather than
  # silently starting over with an empty spacestead.db. Fresh installs get
  # spacestead.db. DATABASE_PATH always wins when set explicitly.
  legacy_database_path = Path.join([data_dir, "control", "bunstead.db"])

  database_path =
    System.get_env("DATABASE_PATH") ||
      if(File.exists?(legacy_database_path),
        do: legacy_database_path,
        else: Path.join([data_dir, "control", "spacestead.db"])
      )

  # The release entrypoint also creates this directory; doing it here keeps
  # `bin/spacestead start` usable outside the container image.
  File.mkdir_p!(Path.dirname(database_path))

  config :spacestead, data_dir: data_dir, boot_backup: true

  config :spacestead, :runtime,
    data_dir: data_dir,
    idle_timeout_ms:
      String.to_integer(
        System.get_env("SPACESTEAD_WORKER_IDLE_MS") ||
          System.get_env("BUNSTEAD_WORKER_IDLE_MS", "900000")
      ),
    build_timeout_ms: 120_000

  config :spacestead, Spacestead.Repo,
    database: database_path,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "5"),
    journal_mode: :wal,
    busy_timeout: 5_000,
    foreign_keys: :on

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      Generate one with: mix phx.gen.secret
      On Unraid, set it in the Spacestead container template and keep it stable
      across upgrades; changing it invalidates existing sessions.
      """

  host = System.get_env("PHX_HOST", "localhost")
  scheme = System.get_env("PHX_SCHEME", "http")
  port = String.to_integer(System.get_env("PORT", "4000"))
  url_port = String.to_integer(System.get_env("PHX_URL_PORT", Integer.to_string(port)))

  config :spacestead, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :spacestead, SpacesteadWeb.Endpoint,
    url: [host: host, port: url_port, scheme: scheme],
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: port],
    secret_key_base: secret_key_base,
    check_origin: false
end
