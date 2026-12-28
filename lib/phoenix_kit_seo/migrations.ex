defmodule PhoenixKitSEO.Migrations do
  @moduledoc """
  Versioned migration coordinator for `phoenix_kit_seo`, returned from
  `migration_module/0` of `PhoenixKitSEO`. `mix phoenix_kit.update` compares
  `migrated_version_runtime/1` with `current_version/0` and, when behind, writes a host
  migration that calls `up/1` here (honouring the host's `--prefix`).

  The version is a `COMMENT ON TABLE` on `phoenix_kit_sitemap_generations`.

  Versions:

    * `0`: not installed
    * `1`: the sitemap's master copy in the database (`PhoenixKitSEO.Sitemap.Store`):
      * **`phoenix_kit_sitemap_generations`**: one row per build. `status` is
        `building`, `published`, `superseded` or `failed`; a failed build keeps its
        `error` for the admin page. The v7 uuid orders the builds.
      * **`phoenix_kit_sitemap_blobs`**: the gzipped bytes of each distinct file, keyed
        by `content_hash` (sha256 of the uncompressed bytes), so a file that did not
        change between builds is stored once. `body` is `STORAGE EXTERNAL`: it is
        already compressed.
      * **`phoenix_kit_sitemap_files`**: the files of a generation, per host (`''` for
        the default set) and name, each pointing at its blob. `ON DELETE CASCADE` from
        the generation; `ON DELETE RESTRICT` towards the blob, so a blob in use cannot
        go.
      * **`phoenix_kit_sitemap_published`**: the published generation per host. Servers
        read this pointer, never the newest generation, which may be unfinished.

  Nothing is copied from core's old sitemap files (in core's package directory): the
  first build writes the first generation. Until it has, core's file-based sitemap is
  not served any more (core dispatches the paths here), and requests answer 503
  while the first build runs.

  Every statement is schema-qualified with the prefix, can be run again, and touches no
  table but these four. The plan is `dev_docs/plans/2026-12-22-sitemap-storage.md`.
  """

  use Ecto.Migration

  alias PhoenixKit.Migrations.Postgres.Helpers

  @initial_version 1
  @current_version 1
  @default_prefix "public"
  @version_table "phoenix_kit_sitemap_generations"

  @type opts :: keyword() | map()

  @doc "The version this code expects the schema to be at."
  @spec current_version() :: pos_integer()
  def current_version, do: @current_version

  @doc "The version a bare, freshly created table is at."
  @spec initial_version() :: pos_integer()
  def initial_version, do: @initial_version

  @doc "The table whose comment carries the version marker."
  @spec version_table() :: String.t()
  def version_table, do: @version_table

  @doc "Run every step up to (and including) the target version. Migration context only."
  @spec up(opts()) :: :ok
  def up(opts \\ []) do
    opts = with_defaults(opts, @current_version)
    initial = migrated_version(opts)

    # `version: 0` asks for nothing: `1..0` counted down and ran V1, then raised.
    cond do
      opts.version < @initial_version -> :ok
      initial == 0 -> change(@initial_version..opts.version, :up, opts)
      initial < opts.version -> change((initial + 1)..opts.version, :up, opts)
      true -> :ok
    end

    :ok
  end

  @doc """
  Roll back to the target version (default 0, everything). Migration context only.

  `version: 0` drops the tables; a higher target keeps them.
  """
  @spec down(opts()) :: :ok
  def down(opts \\ []) do
    opts = with_defaults(opts, 0)
    current = migrated_version(opts)
    target = opts.version

    if current > target, do: change(current..(target + 1)//-1, :down, opts)

    :ok
  end

  @doc """
  The installed version (0 if absent). Migration context only: a version it cannot
  read raises and aborts the migration.
  """
  @spec migrated_version(opts()) :: non_neg_integer()
  def migrated_version(opts \\ []) do
    opts = with_defaults(opts, @initial_version)
    read_version(repo(), opts.escaped_prefix)
  end

  @doc """
  The installed version, read through PhoenixKit's repo (`mix phoenix_kit.update`,
  `mix phoenix_kit.status`, runtime).

  No rescue: a version it cannot read raises, it is never guessed. 0 means "not
  installed here", which only a confirmed absent table answers; a wrong 0 would make
  the update write a migration whose rollback drops populated tables. Core reports a
  raising coordinator as unreadable and writes no migration for it.
  """
  @spec migrated_version_runtime(opts()) :: non_neg_integer()
  def migrated_version_runtime(opts \\ []) do
    opts = with_defaults(opts, @initial_version)
    read_version(PhoenixKit.RepoHelper.repo(), opts.escaped_prefix)
  end

  @doc false
  def up_v1_statements(prefix) do
    Helpers.validate_prefix!(prefix)
    p = prefix <> "."
    id = Helpers.uuid_v7_call(prefix)

    [
      """
      CREATE TABLE IF NOT EXISTS #{p}phoenix_kit_sitemap_generations (
        uuid uuid PRIMARY KEY DEFAULT #{id},
        status varchar(20) NOT NULL DEFAULT 'building',
        url_count integer NOT NULL DEFAULT 0,
        file_count integer NOT NULL DEFAULT 0,
        error text,
        metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
        started_at timestamp(0) without time zone NOT NULL DEFAULT now(),
        finished_at timestamp(0) without time zone,
        published_at timestamp(0) without time zone,
        superseded_at timestamp(0) without time zone,
        CONSTRAINT phoenix_kit_sitemap_generations_status_check
          CHECK (status IN ('building', 'published', 'superseded', 'failed'))
      )
      """,
      "CREATE INDEX IF NOT EXISTS phoenix_kit_sitemap_generations_status_index ON #{p}phoenix_kit_sitemap_generations (status)",
      """
      CREATE TABLE IF NOT EXISTS #{p}phoenix_kit_sitemap_blobs (
        uuid uuid PRIMARY KEY DEFAULT #{id},
        content_hash varchar(64) NOT NULL,
        body bytea NOT NULL,
        byte_size bigint NOT NULL,
        inserted_at timestamp(0) without time zone NOT NULL DEFAULT now(),
        touched_at timestamp(0) without time zone NOT NULL DEFAULT now()
      )
      """,
      "ALTER TABLE #{p}phoenix_kit_sitemap_blobs ALTER COLUMN body SET STORAGE EXTERNAL",
      "CREATE UNIQUE INDEX IF NOT EXISTS phoenix_kit_sitemap_blobs_content_hash_index ON #{p}phoenix_kit_sitemap_blobs (content_hash)",
      """
      CREATE TABLE IF NOT EXISTS #{p}phoenix_kit_sitemap_files (
        uuid uuid PRIMARY KEY DEFAULT #{id},
        generation_uuid uuid NOT NULL,
        host varchar(255) NOT NULL DEFAULT '',
        name varchar(255) NOT NULL,
        content_hash varchar(64) NOT NULL,
        byte_size bigint NOT NULL,
        url_count integer NOT NULL DEFAULT 0,
        inserted_at timestamp(0) without time zone NOT NULL DEFAULT now(),
        CONSTRAINT phoenix_kit_sitemap_files_generation_uuid_fkey
          FOREIGN KEY (generation_uuid)
          REFERENCES #{p}phoenix_kit_sitemap_generations(uuid) ON DELETE CASCADE,
        CONSTRAINT phoenix_kit_sitemap_files_content_hash_fkey
          FOREIGN KEY (content_hash)
          REFERENCES #{p}phoenix_kit_sitemap_blobs(content_hash) ON DELETE RESTRICT
      )
      """,
      "CREATE UNIQUE INDEX IF NOT EXISTS phoenix_kit_sitemap_files_generation_host_name_index ON #{p}phoenix_kit_sitemap_files (generation_uuid, host, name)",
      "CREATE INDEX IF NOT EXISTS phoenix_kit_sitemap_files_content_hash_index ON #{p}phoenix_kit_sitemap_files (content_hash)",
      """
      CREATE TABLE IF NOT EXISTS #{p}phoenix_kit_sitemap_published (
        uuid uuid PRIMARY KEY DEFAULT #{id},
        host varchar(255) NOT NULL,
        generation_uuid uuid NOT NULL,
        published_at timestamp(0) without time zone NOT NULL DEFAULT now(),
        CONSTRAINT phoenix_kit_sitemap_published_generation_uuid_fkey
          FOREIGN KEY (generation_uuid)
          REFERENCES #{p}phoenix_kit_sitemap_generations(uuid) ON DELETE RESTRICT
      )
      """,
      "CREATE UNIQUE INDEX IF NOT EXISTS phoenix_kit_sitemap_published_host_index ON #{p}phoenix_kit_sitemap_published (host)",
      "CREATE INDEX IF NOT EXISTS phoenix_kit_sitemap_published_generation_uuid_index ON #{p}phoenix_kit_sitemap_published (generation_uuid)"
    ]
  end

  @doc false
  def down_v1_statements(prefix) do
    Helpers.validate_prefix!(prefix)
    p = prefix <> "."

    [
      "DROP TABLE IF EXISTS #{p}phoenix_kit_sitemap_published",
      "DROP TABLE IF EXISTS #{p}phoenix_kit_sitemap_files",
      "DROP TABLE IF EXISTS #{p}phoenix_kit_sitemap_blobs",
      "DROP TABLE IF EXISTS #{p}phoenix_kit_sitemap_generations"
    ]
  end

  # ── internals ─────────────────────────────────────────────────────────────

  defp change(range, direction, opts) do
    Enum.each(range, &apply_step(direction, &1, opts.prefix))

    case direction do
      :up -> record_version(opts, Enum.max(range))
      :down -> record_version(opts, max(Enum.min(range) - 1, 0))
    end
  end

  defp apply_step(:up, 1, prefix) do
    # Don't assume core's chain created the function: uuid_generate_v7() is the
    # tables' default.
    Helpers.ensure_uuid_v7_function(prefix)
    Enum.each(up_v1_statements(prefix), &execute/1)
  end

  defp apply_step(:down, 1, prefix), do: Enum.each(down_v1_statements(prefix), &execute/1)

  defp apply_step(direction, version, _prefix) do
    raise ArgumentError,
          "no #{direction} step defined for phoenix_kit_seo schema version #{version}"
  end

  # Version 0 is "the tables are gone": there is no table left to carry a marker.
  defp record_version(_opts, 0), do: :ok

  defp record_version(%{prefix: prefix}, version) do
    execute("COMMENT ON TABLE #{Helpers.qualify_table(@version_table, prefix)} IS '#{version}'")
  end

  defp with_defaults(opts, version) do
    opts = Enum.into(opts, %{prefix: @default_prefix, version: version})
    Helpers.validate_prefix!(opts.prefix)
    Map.put(opts, :escaped_prefix, String.replace(opts.prefix, "'", "''"))
  end

  defp read_version(repo, escaped_prefix) do
    # pg_catalog, not information_schema: the latter lists only the tables the
    # role has a privilege on, so a role without one read an installed schema as
    # "not installed" (0), and the update wrote a migration whose rollback drops
    # the tables.
    table_exists_query = """
    SELECT EXISTS (
      SELECT 1 FROM pg_catalog.pg_class c
      JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
      WHERE c.relname = '#{@version_table}'
      AND n.nspname = '#{escaped_prefix}'
      AND c.relkind IN ('r', 'p')
    )
    """

    case repo.query!(table_exists_query, [], log: false) do
      %{rows: [[true]]} -> read_comment_version(repo, escaped_prefix)
      %{rows: [[false]]} -> 0
    end
  end

  # A table without a readable marker is at the initial version: the table exists,
  # so something installed it.
  defp read_comment_version(repo, escaped_prefix) do
    version_query = """
    SELECT pg_catalog.obj_description(pg_class.oid, 'pg_class')
    FROM pg_class
    LEFT JOIN pg_namespace ON pg_namespace.oid = pg_class.relnamespace
    WHERE pg_class.relname = '#{@version_table}'
    AND pg_namespace.nspname = '#{escaped_prefix}'
    """

    case repo.query!(version_query, [], log: false) do
      # The table exists, so the version is at least the initial one: a marker
      # of "0" read as "not installed" too.
      %{rows: [[version]]} when is_binary(version) ->
        case Integer.parse(version) do
          {v, ""} when v >= @initial_version -> v
          _ -> @initial_version
        end

      _ ->
        @initial_version
    end
  end
end
