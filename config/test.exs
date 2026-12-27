import Config

config :phoenix_kit_seo, ecto_repos: [PhoenixKitSEO.Test.Repo]

# `PGDATABASE` points the suite at an existing database (a shared instance whose
# test role may not CREATE); `PGPOOL` bounds the pool. Same mechanism as core.
pg_test_db =
  case System.get_env("PGDATABASE") do
    value when is_binary(value) and value != "" -> String.trim(value)
    _ -> "phoenix_kit_seo_test#{System.get_env("MIX_TEST_PARTITION")}"
  end

pg_test_pool =
  case System.get_env("PGPOOL") do
    value when is_binary(value) and value != "" ->
      case Integer.parse(String.trim(value)) do
        {size, ""} when size > 0 -> size
        _ -> raise "PGPOOL must be a positive integer, got: #{inspect(value)}"
      end

    _ ->
      System.schedulers_online() * 2
  end

config :phoenix_kit_seo, PhoenixKitSEO.Test.Repo,
  username: System.get_env("PGUSER", "postgres"),
  password: System.get_env("PGPASSWORD", "postgres"),
  hostname: System.get_env("PGHOST", "localhost"),
  database: pg_test_db,
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: pg_test_pool,
  priv: "test/support/postgres"

config :phoenix_kit, repo: PhoenixKitSEO.Test.Repo

config :phoenix_kit_seo, PhoenixKitSEO.Test.Endpoint,
  secret_key_base: String.duplicate("t", 64),
  live_view: [signing_salt: "seo-test-salt"],
  server: false,
  url: [host: "seo.test"],
  render_errors: [formats: [html: PhoenixKitSEO.Test.Layouts]]

config :phoenix, :json_library, JSON

config :logger, level: :warning

# Local copies of the published sitemap go under the build directory, not the
# system temp directory, so parallel checkouts don't share them.
# Partitions (`MIX_TEST_PARTITION`) run at the same time, so each has its own.
config :phoenix_kit,
  sitemap: [
    local_dir:
      Path.expand(
        "../_build/test/sitemap_local#{System.get_env("MIX_TEST_PARTITION")}",
        __DIR__
      )
  ]

# The kit is mounted at the root in the test router; tests that change the prefix
# fall back to this once they clear its cache.
config :phoenix_kit, url_prefix: "/", router: PhoenixKitSEO.Test.Router
