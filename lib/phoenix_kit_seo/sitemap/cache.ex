defmodule PhoenixKitSEO.Sitemap.Cache do
  @moduledoc """
  In-memory cache used while generating sitemaps (an ETS table).

  It is not where the sitemap is served from: the published generation lives in
  the database (`PhoenixKitSEO.Sitemap.Store`) and on each server's disk
  (`PhoenixKitSEO.Sitemap.LocalStore`). `invalidate/0` clears this table and
  queues a rebuild.

  ## Cache Key Scheme

  - `:"html_<style>"` - Rendered HTML sitemap views (`Generator.generate_html/1`)
  """

  alias PhoenixKitSEO.Sitemap
  alias PhoenixKitSEO.Sitemap.SchedulerWorker

  @table_name :sitemap_cache

  @doc """
  Initializes the ETS cache table.

  Safe to call multiple times - returns :ok if table already exists.
  """
  @spec init() :: :ok
  def init do
    unless table_exists?() do
      :ets.new(@table_name, [
        :named_table,
        :public,
        :set,
        read_concurrency: true,
        write_concurrency: false
      ])
    end

    :ok
  rescue
    # Another process created it between the check and `:ets.new/2`.
    ArgumentError -> :ok
  end

  @doc """
  Retrieves a cached value by key.
  """
  @spec get(term()) :: {:ok, any()} | :error
  def get(key) do
    init()

    case :ets.lookup(@table_name, key) do
      [{^key, value}] -> {:ok, value}
      [] -> :error
    end
  end

  @doc """
  Stores a value in cache with the given key.
  """
  @spec put(term(), any()) :: :ok
  def put(key, value) do
    init()
    :ets.insert(@table_name, {key, value})
    :ok
  end

  # ── Full invalidation ──────────────────────────────────────────────

  @doc """
  Clears the in-memory caches and queues a rebuild of the sitemap.

  Called when sitemap content or settings change. Nothing served is deleted:
  the published generation keeps being served until the rebuild replaces it
  (`PhoenixKitSEO.Sitemap.Store`). The rebuild job is unique, so a burst
  of changes queues one build.
  """
  @spec invalidate() :: :ok
  def invalidate do
    clear()
    queue_rebuild()
    :ok
  end

  @doc "Clears the in-memory caches only."
  @spec clear() :: :ok
  def clear do
    if table_exists?() do
      :ets.delete_all_objects(@table_name)
    end

    :ok
  end

  defp queue_rebuild do
    if Sitemap.enabled?(), do: SchedulerWorker.regenerate_now()
    :ok
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  # Private helpers

  defp table_exists? do
    :ets.whereis(@table_name) != :undefined
  end
end
