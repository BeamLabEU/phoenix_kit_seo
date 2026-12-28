defmodule PhoenixKitSEO.Sitemap.Doctor do
  @moduledoc """
  What `mix phoenix_kit.doctor` reports about the sitemap this package builds.

  Core's doctor keeps its "Sitemap Discoverability" check (which layer answers
  `/sitemap.xml`, `robots.txt`, `site_url`) and appends `findings/1`, through
  `PhoenixKitSEO.sitemap_doctor_findings/1`.

  Everything is read with plain SQL through PhoenixKit's repo: the doctor runs with
  the settings cache short-circuited (`update_mode`), so `PhoenixKit.Settings` would
  answer defaults.
  """

  alias PhoenixKit.Migrations.Postgres.Helpers

  @doc """
  `{:info, text}` and `{:warn, text}` findings for the database schema `prefix`.
  """
  @spec findings(String.t(), module() | nil) :: [{:info | :warn, String.t()}]
  def findings(prefix, repo \\ nil) do
    # The prefix goes into the SQL text: only a schema name is let through, as in
    # the migrations.
    if valid_prefix?(prefix) do
      repo = repo || PhoenixKit.RepoHelper.repo()
      state(prefix, repo) |> describe(DateTime.utc_now())
    else
      [{:warn, "Sitemap: #{inspect(prefix)} is not a schema name; nothing checked."}]
    end
  end

  defp valid_prefix?(prefix) do
    is_binary(prefix) and Helpers.validate_prefix!(prefix) == :ok
  rescue
    ArgumentError -> false
  end

  @doc false
  # `:module_off` when the sitemap is switched off (its default), else
  # `published/2`. With the module off nothing is built and /sitemap.xml answers
  # 404, so "nothing published yet, 503 until the first build" would be false, and
  # a warning on every site that does not use it.
  def state(prefix, repo) do
    case enabled?(prefix, repo) do
      false -> :module_off
      _ -> published(prefix, repo)
    end
  end

  # `nil` when the row cannot be read: then the generation is judged as before.
  defp enabled?(prefix, repo) do
    case repo.query!(
           "SELECT value FROM #{p(prefix)}phoenix_kit_settings WHERE key = 'sitemap_enabled'",
           []
         ) do
      %{rows: [[value] | _]} -> value == "true"
      _ -> false
    end
  rescue
    _ -> nil
  catch
    :exit, _ -> nil
  end

  # The published generation of the default host and the newest failed build after
  # it.
  @doc false
  def published(prefix, repo) do
    p = p(prefix)

    published =
      repo.query!(
        "SELECT g.uuid::text, g.published_at, g.url_count, g.file_count, " <>
          "g.metadata -> 'failures' " <>
          "FROM #{p}phoenix_kit_sitemap_published p " <>
          "JOIN #{p}phoenix_kit_sitemap_generations g ON g.uuid = p.generation_uuid " <>
          "WHERE p.host = ''",
        []
      )

    case published.rows do
      [[uuid, published_at, url_count, file_count, partial] | _] ->
        failed =
          repo.query!(
            "SELECT coalesce(error, 'still building after 70 minutes') " <>
              "FROM #{p}phoenix_kit_sitemap_generations " <>
              "WHERE uuid > $1::text::uuid AND (status = 'failed' OR " <>
              "(status = 'building' AND started_at < (now() AT TIME ZONE 'UTC') - interval '70 minutes')) " <>
              "ORDER BY uuid DESC LIMIT 1",
            [uuid]
          )

        {:published,
         %{
           published_at: published_at,
           url_count: url_count,
           file_count: file_count,
           partial: failed_sources(partial),
           failed: List.first(List.flatten(failed.rows))
         }}

      [] ->
        :none
    end
  rescue
    error in Postgrex.Error ->
      if match?(%{postgres: %{code: :undefined_table}}, error), do: :no_tables, else: :unknown
  catch
    :exit, _ -> :unknown
  end

  defp failed_sources(failures) when is_list(failures) do
    failures |> Enum.map(&(is_map(&1) && &1["source"])) |> Enum.filter(&is_binary/1)
  end

  defp failed_sources(_), do: []

  @doc false
  # Pure: the findings for a state, at `now`.
  def describe(:no_tables, _now) do
    [
      {:warn,
       "The sitemap's tables do not exist yet (phoenix_kit_seo's migrations): run " <>
         "`mix phoenix_kit.update`. Until then every sitemap request answers 503."}
    ]
  end

  def describe(:module_off, _now) do
    [{:info, "The Sitemap module is off, so the path answers 404."}]
  end

  def describe(:none, _now) do
    [
      {:warn,
       "No sitemap has been published yet. The first build runs from the job queue " <>
         "(the :sitemap Oban queue); until it finishes, /sitemap.xml answers 503."}
    ]
  end

  def describe({:published, info}, now) do
    note =
      {:info,
       "Published sitemap: #{info.url_count} URLs in #{info.file_count} files, " <>
         "built #{age(info.published_at, now)} ago."}

    partial =
      if info.partial != [] do
        {:warn,
         "The published sitemap is the first one and was published without the " <>
           "sources that failed (#{Enum.join(info.partial, ", ")}); fix them and rebuild."}
      end

    failed =
      if info.failed do
        {:warn,
         "The last sitemap build after it was not published (#{info.failed}); the " <>
           "previous one is still served."}
      end

    Enum.reject([note, partial, failed], &is_nil/1)
  end

  def describe(_unknown, _now), do: []

  defp age(%NaiveDateTime{} = at, now), do: age(DateTime.from_naive!(at, "Etc/UTC"), now)

  defp age(%DateTime{} = at, now) do
    seconds = max(DateTime.diff(now, at, :second), 0)

    cond do
      seconds < 3600 -> "#{div(seconds, 60)} min"
      seconds < 172_800 -> "#{div(seconds, 3600)} h"
      true -> "#{div(seconds, 86_400)} days"
    end
  end

  defp age(_at, _now), do: "an unknown time"

  defp p(prefix), do: "#{prefix}."
end
