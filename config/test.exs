import Config

# Configure your database
config :philomena, Philomena.Repo,
  hostname: "postgres",
  username: "postgres",
  password: "postgres",
  database: "philomena_test",
  pool: Ecto.Adapters.SQL.Sandbox,
  # ExUnit runs up to System.schedulers_online() * 2 async tests at once
  # (its max_cases default), each holding a sandbox connection; with the
  # default pool_size of 10 the pool falls behind and sandbox checkouts
  # start timing out (DBConnection.ConnectionError) once enough async
  # tests exist. Size the pool to match, and give checkouts more queue
  # headroom for bcrypt-heavy user fixtures.
  pool_size: System.schedulers_online() * 2,
  queue_target: 20_000,
  queue_interval: 20_000

config :philomena,
  pwned_passwords: false,
  captcha: false

# Keep test enqueues in the sandbox database without starting queue consumers.
config :philomena, Oban,
  testing: :manual,
  queues: false,
  plugins: false

# Namespace OpenSearch indexes so test runs cannot touch dev data on the
# shared cluster. Search-backed tests recreate their index in setup; see
# test/CONVENTIONS.md.
config :philomena, :opensearch_index_prefix, "test_"

# Tests are single-node and refresh write targets explicitly with
# `PhilomenaQuery.Search.WriteTargets.refresh/0`, so migrations need no
# settle time and the background poll can stay quiet.
config :philomena,
  search_target_poll_interval_ms: 1_000,
  search_migration_settle_ms: 0

# Deliver mail to the test process and keep storage requests off the network.
config :philomena, Philomena.Mailer, adapter: Swoosh.Adapters.Test

s3_stub = fn conn -> Plug.Conn.send_resp(conn, 200, "") end
config :philomena, :s3_primary_options, plug: s3_stub
config :philomena, :s3_secondary_options, plug: s3_stub

# Scrapers and camo requests require an explicit Req.Test stub.
config :philomena, :req_options, plug: {Req.Test, PhilomenaProxy.Http}

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :philomena, PhilomenaWeb.Endpoint,
  http: [port: 4002],
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test recompilation
config :phoenix, :plug_init_mode, :runtime
