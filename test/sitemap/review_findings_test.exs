defmodule PhoenixKitSEO.Sitemap.ReviewFindingsTest.Pages do
  @moduledoc false
  # Lists one page per call; reports the calling process.
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :findings_pages

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts) do
    if pid = :persistent_term.get({__MODULE__, :report_to}, nil),
      do: send(pid, {:collected_in, self(), opts[:language]})

    [UrlEntry.new(%{loc: Keyword.fetch!(opts, :base_url) <> "/page", source: :findings_pages})]
  end
end

defmodule PhoenixKitSEO.Sitemap.ReviewFindingsTest.RaisingDomains do
  @moduledoc false
  def domains, do: raise("domain provider down")
end

defmodule PhoenixKitSEO.Sitemap.ReviewFindingsTest.FailingDomains do
  @moduledoc false
  def domains, do: {:error, :timeout}
end

defmodule PhoenixKitSEO.Sitemap.ReviewFindingsTest do
  @moduledoc """
  The findings of the review of BeamLabEU/phoenix_kit#1118 that belong to the sitemap
  (H1 is in `storage_test.exs`, "H1: ..."). Each test fails on the code as #1118 had it.
  """
  use PhoenixKitSEO.ConnCase, async: false
  use Oban.Testing, repo: PhoenixKitSEO.Test.Repo

  alias PhoenixKit.Settings
  alias PhoenixKit.WebsiteAccess.AllowedAddresses
  alias PhoenixKit.WebsiteAccess.Gate
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.IndexNow
  alias PhoenixKitSEO.Sitemap.LocalStore
  alias PhoenixKitSEO.Sitemap.ReviewFindingsTest.FailingDomains
  alias PhoenixKitSEO.Sitemap.ReviewFindingsTest.Pages
  alias PhoenixKitSEO.Sitemap.ReviewFindingsTest.RaisingDomains
  alias PhoenixKitSEO.Sitemap.SchedulerWorker
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitSEO.Test.LanguageSettings

  @base_url "https://findings.example.com"

  setup do
    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", true)
    {:ok, _} = Settings.update_setting("site_url", @base_url)
    {:ok, _} = Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)

    previous = Application.get_env(:phoenix_kit, :sitemap)
    Application.put_env(:phoenix_kit, :sitemap, sources: [Pages])
    dir = Path.join(System.tmp_dir!(), "pk_seo_findings_#{System.unique_integer([:positive])}")

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :sitemap, previous),
        else: Application.delete_env(:phoenix_kit, :sitemap)

      Application.delete_env(:phoenix_kit, :sitemap_domains_provider)
      :persistent_term.erase({Pages, :report_to})
      LocalStore.reset()
      File.rm_rf(dir)
    end)

    %{dir: dir}
  end

  defp start_settings_cache! do
    start_supervised!({PhoenixKit.Cache.Registry, []})
    start_supervised!({PhoenixKit.Cache, name: :settings})
    :ok
  end

  describe "H2: a build reads the settings from the database, not this server's cache" do
    test "a stale cached site_url (written on another server) is not what the job builds with" do
      start_settings_cache!()
      # The write happened on another server: this one still caches the old value.
      PhoenixKit.Cache.put(:settings, "site_url", "https://stale.example.com")
      assert PhoenixKit.Settings.get_setting_cached("site_url") == "https://stale.example.com"

      assert :ok = SchedulerWorker.perform(%Oban.Job{args: %{"manual" => true}})

      {:ok, index} = Store.read_published("sitemap.xml")
      assert index =~ @base_url
      refute index =~ "stale.example.com"
    end

    test "a stale cached noindex switch does not publish the URL list" do
      start_settings_cache!()
      {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", true)
      PhoenixKit.Cache.put(:settings, "crawlers_no_index", "false")

      assert {:ok, %{reason: :no_index, total_urls: 0}} =
               Generator.generate_all(base_url: @base_url)
    end
  end

  describe "M7: the languages are collected without a time limit of their own" do
    test "every language's collection runs in the build's own process" do
      LanguageSettings.multilingual!(languages: ~w(en et ru))
      :persistent_term.put({Pages, :report_to}, self())

      Generator.collect_all_entries([base_url: @base_url], [Pages])

      me = self()

      for language <- ~w(en et ru) do
        assert_received {:collected_in, ^me, ^language}
      end
    end
  end

  describe "M8: a failed read of what decides the URL list is reported to the build" do
    test "a domain provider that raises fails the build, even the first one" do
      Application.put_env(:phoenix_kit, :sitemap_domains_provider, {RaisingDomains, :domains})

      assert {:error, {:sources_failed, [{:read_failed, :domains}]}} =
               Generator.generate_all(base_url: @base_url)

      assert Store.published_generation() == nil
    end

    test "a domain provider that answers {:error, _} fails the build too" do
      Application.put_env(:phoenix_kit, :sitemap_domains_provider, {FailingDomains, :domains})

      assert {:error, {:sources_failed, [{:read_failed, :domains}]}} =
               Generator.generate_all(base_url: @base_url)
    end

    test "IndexNow's job reads the noindex switch from the database, not the cache" do
      start_settings_cache!()
      {:ok, _} = Settings.update_boolean_setting("sitemap_indexnow_enabled", true)
      {:ok, _} = Settings.update_setting("sitemap_indexnow_key", "0123456789abcdef")
      assert IndexNow.current_key() == "0123456789abcdef"

      {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", true)
      PhoenixKit.Cache.put(:settings, "crawlers_no_index", "false")

      assert IndexNow.current_key() == nil
    end

    test "with a sitemap published, a raising provider keeps it (its domain pointers too)" do
      {:ok, %{generation: published}} = Generator.generate_all(base_url: @base_url)
      Application.put_env(:phoenix_kit, :sitemap_domains_provider, {RaisingDomains, :domains})

      assert {:error, _} = Generator.generate_all(base_url: @base_url)
      assert Store.published_generation().uuid == published
    end

    test "a noindex read that fails is not taken for \"off\"" do
      failing = fn _key -> raise DBConnection.ConnectionError, "database down" end

      assert {:error, {:sources_failed, failed}} =
               Generator.generate_all(base_url: @base_url, read_setting: failing)

      assert {:read_failed, :no_index} in failed
      assert Store.published_generation() == nil
    end
  end

  describe "M9: switching the sitemap on starts its schedule" do
    setup do
      start_supervised!(
        {Oban,
         name: Oban, repo: PhoenixKitSEO.Test.Repo, testing: :manual, queues: [], plugins: []}
      )

      :ok
    end

    test "enable_system/0 queues the scheduled rebuild" do
      {:ok, _} = PhoenixKitSEO.disable_system()
      {:ok, _} = Settings.update_boolean_setting("sitemap_schedule_enabled", true)
      refute_enqueued(worker: SchedulerWorker)

      {:ok, _} = PhoenixKitSEO.enable_system()

      assert_enqueued(worker: SchedulerWorker, args: %{"scheduled" => true})
    end

    test "with the schedule off, switching on queues nothing" do
      {:ok, _} = PhoenixKitSEO.disable_system()
      {:ok, _} = Settings.update_boolean_setting("sitemap_schedule_enabled", false)

      {:ok, _} = PhoenixKitSEO.enable_system()

      refute_enqueued(worker: SchedulerWorker)
    end
  end

  describe "L7: a server's poll reads the switch from the database" do
    test "a cached \"true\" does not keep a sitemap switched off elsewhere", %{dir: dir} do
      start_settings_cache!()
      server = start_supervised!({LocalStore, name: :findings_store, dir: dir, poll: false})
      :sys.get_state(server)
      assert LocalStore.enabled?(:findings_store)

      # Switched off on another server, and its broadcast missed: here the cache
      # still says "true".
      {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", false)
      PhoenixKit.Cache.put(:settings, "sitemap_enabled", "true")

      send(server, :poll)
      :sys.get_state(server)

      refute LocalStore.enabled?(:findings_store)
    end
  end

  describe "L8: a file the password gate lets through is not cached publicly" do
    setup %{dir: dir} do
      {:ok, _} = Generator.generate_all(base_url: @base_url)
      {:ok, :synced} = LocalStore.sync_now(dir: dir)
      :ok
    end

    test "with the gate off the sitemap is public" do
      conn = get(build_conn(), "/sitemap.xml")
      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["public, max-age=3600"]
    end

    test "with the gate on, an allowed address gets a private copy (200 and 304)" do
      {:ok, _} = Gate.set_password("Secret42")
      {:ok, _} = Gate.set_enabled(true)
      {:ok, _} = Settings.update_setting(AllowedAddresses.key(), "127.0.0.1")

      conn = get(build_conn(), "/sitemap.xml")
      assert conn.status == 200
      assert get_resp_header(conn, "cache-control") == ["private, max-age=3600"]

      [etag] = get_resp_header(conn, "etag")
      again = build_conn() |> put_req_header("if-none-match", etag) |> get("/sitemap.xml")
      assert again.status == 304
      assert get_resp_header(again, "cache-control") == ["private, max-age=3600"]
    end
  end
end
