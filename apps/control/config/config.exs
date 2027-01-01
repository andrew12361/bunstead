# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :spacestead,
  ecto_repos: [Spacestead.Repo],
  generators: [timestamp_type: :utc_datetime, binary_id: true],
  # SPACESTEAD_* is current; BUNSTEAD_* (pre-rename) remains accepted.
  data_dir: System.get_env("SPACESTEAD_DATA_DIR") || System.get_env("BUNSTEAD_DATA_DIR", "/data"),
  boot_backup: false,
  runtime: [idle_timeout_ms: 15 * 60 * 1000, build_timeout_ms: 120_000]

# Configure the endpoint
config :spacestead, SpacesteadWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SpacesteadWeb.ErrorHTML, json: SpacesteadWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Spacestead.PubSub,
  live_view: [signing_salt: "xtp/gEan"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  spacestead: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  spacestead: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# IANA timezones for Stage 5 scheduling (DST-correct next-run math).
# Autoupdate is disabled: zone data ships with the tzdata release in the
# image, so scheduling never depends on network access at runtime.
config :elixir, :time_zone_database, Tzdata.TimeZoneDatabase
config :tzdata, :autoupdate, :disabled

# Stage 5 purpose-built SQLite scheduler (no Oban/Postgres).
config :spacestead, :scheduling,
  enabled: true,
  tick_interval_ms: 15_000,
  initial_delay_ms: 2_000,
  missed_grace_seconds: 120,
  action_timeout_ms: 35_000,
  stale_run_after_ms: 300_000,
  sync_execution: false

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
