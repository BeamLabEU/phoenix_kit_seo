defmodule PhoenixKitSEO.MigrationsTest do
  @moduledoc """
  The package's own table chain: what `mix phoenix_kit.update` and
  `mix phoenix_kit.status` read through `migration_module/0`.
  """
  use PhoenixKitSEO.DataCase, async: false

  alias PhoenixKitSEO.Migrations
  alias PhoenixKitSEO.Test.Repo

  @tables ~w(phoenix_kit_sitemap_generations phoenix_kit_sitemap_blobs
             phoenix_kit_sitemap_files phoenix_kit_sitemap_published)

  defp tables do
    Repo.query!(
      "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public' AND table_name = ANY($1)",
      [@tables]
    ).rows
    |> List.flatten()
    |> Enum.sort()
  end

  test "the module names its coordinator, which owns version 1" do
    assert PhoenixKitSEO.migration_module() == Migrations
    assert Migrations.current_version() == 1
    assert Migrations.version_table() == "phoenix_kit_sitemap_generations"
  end

  test "an installed database reads version 1, from the marker on its own table" do
    assert Migrations.migrated_version_runtime(prefix: "public") == 1
    assert tables() == Enum.sort(@tables)

    [[comment]] =
      Repo.query!(
        "SELECT obj_description('public.phoenix_kit_sitemap_generations'::regclass, 'pg_class')"
      ).rows

    assert comment == "1"
  end

  test "V1 is re-runnable, and its rollback drops the four tables and the marker" do
    for sql <- Migrations.up_v1_statements("public"), do: Repo.query!(sql)
    assert tables() == Enum.sort(@tables)

    for sql <- Migrations.down_v1_statements("public"), do: Repo.query!(sql)
    assert tables() == []
    assert Migrations.migrated_version_runtime(prefix: "public") == 0
  end

  test "an installed table whose marker says 0 is not read as absent" do
    Repo.query!("COMMENT ON TABLE public.phoenix_kit_sitemap_generations IS '0'")
    assert Migrations.migrated_version_runtime(prefix: "public") == 1
  end

  test "no core table is created or changed by the chain" do
    sql = Enum.join(Migrations.up_v1_statements("public"), "\n")

    for [_, table] <- Regex.scan(~r/(?:TABLE|ON)\s+(?:IF NOT EXISTS\s+)?public\.(\w+)/, sql) do
      assert table in @tables, "#{table} is not one of this package's tables"
    end
  end
end
