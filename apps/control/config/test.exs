import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :spacestead, Spacestead.Repo,
  database: Path.expand("../spacestead_test.db", __DIR__),
  pool_size: 5,
  pool: Ecto.Adapters.SQL.Sandbox

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :spacestead, SpacesteadWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "cTEKqvQcqzuKzSWf3jvrkz1IfKKmVRvE8I050DsoYK8EINOKlrpNA4BOMpyGGgwg",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

config :argon2_elixir, t_cost: 1, m_cost: 8

# Stage 5 scheduler: no background ticking in tests (claim logic is
# exercised directly), execution is synchronous, and action invocation
# goes through a fake invoker so no Bun worker is needed.
config :spacestead, :scheduling,
  enabled: false,
  tick_interval_ms: 15_000,
  initial_delay_ms: 2_000,
  missed_grace_seconds: 120,
  action_timeout_ms: 35_000,
  stale_run_after_ms: 300_000,
  sync_execution: true

config :spacestead, :schedule_invoker, Spacestead.FakeScheduleInvoker
