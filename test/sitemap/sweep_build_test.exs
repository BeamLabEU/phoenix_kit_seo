defmodule PhoenixKitSEO.Sitemap.SweepBuildTest.ManyPages do
  @moduledoc false
  # `:persistent_term` says how many pages, and whether they carry a date.
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :sweep_pages

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts) do
    base = Keyword.fetch!(opts, :base_url)
    {count, lastmod} = :persistent_term.get({__MODULE__, :pages}, {1, nil})

    for i <- 1..count//1 do
      UrlEntry.new(%{loc: "#{base}/p/#{i}", lastmod: lastmod, source: :sweep_pages})
    end
  end
end

defmodule PhoenixKitSEO.Sitemap.SweepBuildTest.BreakingStream do
  @moduledoc false
  # A stream that fails after its first file (50,000 URLs) was written.
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :sweep_breaking
  @impl true
  def enabled?, do: true
  @impl true
  def stream_repo, do: nil

  @impl true
  def stream(_opts) do
    Stream.map(1..120_000, fn
      100_002 -> raise "database went away"
      i -> UrlEntry.new(%{loc: "https://sweep.example.com/s/#{i}"})
    end)
  end
end

defmodule PhoenixKitSEO.Sitemap.SweepBuildTest do
  @moduledoc """
  Findings of the module sweep about what a build writes and publishes. Each test
  fails on the code before the sweep.
  """
  use PhoenixKitSEO.DataCase, async: false

  import ExUnit.CaptureLog

  alias PhoenixKit.Settings
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitSEO.Sitemap.SweepBuildTest.ManyPages

  @base_url "https://sweep.example.com"

  setup do
    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", true)
    {:ok, _} = Settings.update_setting("site_url", @base_url)

    previous = Application.get_env(:phoenix_kit, :sitemap)
    Application.put_env(:phoenix_kit, :sitemap, sources: [ManyPages])

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :sitemap, previous),
        else: Application.delete_env(:phoenix_kit, :sitemap)

      :persistent_term.erase({ManyPages, :pages})
    end)

    :ok
  end

  defp pages(count, lastmod \\ nil),
    do: :persistent_term.put({ManyPages, :pages}, {count, lastmod})

  defp mode(:flat), do: Settings.update_boolean_setting("sitemap_router_discovery_enabled", true)

  defp mode(:index),
    do: Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)

  defp published(name) do
    {:ok, xml} = Store.read_published(name)
    xml
  end

  defp loc_count(xml), do: length(String.split(xml, "<loc>")) - 1

  describe "flat mode (the default) keeps to the 50,000 URLs of a sitemap file" do
    test "past 50,000 URLs, /sitemap.xml is an index of numbered files" do
      mode(:flat)
      pages(50_001)

      assert {:ok, %{total_urls: 50_001}} =
               Generator.generate_all(base_url: @base_url, xsl_enabled: false)

      index = published("sitemap.xml")
      assert index =~ "<sitemapindex"
      refute index =~ "<urlset"
      assert index =~ "<loc>#{@base_url}/sitemaps/sitemap-1.xml</loc>"
      assert index =~ "<loc>#{@base_url}/sitemaps/sitemap-2.xml</loc>"

      assert loc_count(published("sitemaps/sitemap-1.xml")) == 50_000
      assert published("sitemaps/sitemap-2.xml") =~ "#{@base_url}/p/"
      assert loc_count(published("sitemaps/sitemap-2.xml")) == 1
    end

    test "a site that fits one file still gets one <urlset> at /sitemap.xml" do
      mode(:flat)
      pages(3)

      assert {:ok, %{total_urls: 3}} = Generator.generate_all(base_url: @base_url)

      index = published("sitemap.xml")
      assert index =~ "<urlset"
      assert loc_count(index) == 3
      assert Store.published_names() |> Enum.filter(&String.starts_with?(&1, "sitemaps/")) == []
    end
  end

  describe "the index's <lastmod> is the files' own date, never the build's time" do
    test "a file whose URLs carry no date is listed without <lastmod>" do
      mode(:index)
      pages(2)

      assert {:ok, _} = Generator.generate_all(base_url: @base_url)

      index = published("sitemap.xml")
      assert index =~ "/sitemaps/sitemap-sweep_pages.xml</loc>"
      refute index =~ "<lastmod>"
    end

    test "a file with dated URLs is listed with the newest date" do
      mode(:index)
      pages(2, ~U[2026-11-05 10:00:00Z])

      assert {:ok, _} = Generator.generate_all(base_url: @base_url)

      assert published("sitemap.xml") =~ "<lastmod>2026-11-05T10:00:00Z</lastmod>"
    end

    test "a date given as a string is that date; one that is not a date is left out" do
      mode(:index)
      pages(2, "2024-06-01")
      assert {:ok, _} = Generator.generate_all(base_url: @base_url)
      assert published("sitemap.xml") =~ "<lastmod>2024-06-01T00:00:00Z</lastmod>"

      pages(2, "last tuesday")
      assert {:ok, _} = Generator.generate_all(base_url: @base_url)
      refute published("sitemap.xml") =~ "<lastmod>"
    end

    test "two builds of the same content publish the same index bytes" do
      mode(:index)
      pages(2)

      assert {:ok, _} = Generator.generate_all(base_url: @base_url)
      first = published("sitemap.xml")
      Process.sleep(1100)
      assert {:ok, _} = Generator.generate_all(base_url: @base_url)

      assert published("sitemap.xml") == first
    end
  end

  describe "the languages are read once, and a failed read publishes nothing" do
    test "a languages read that fails keeps the published sitemap" do
      mode(:index)
      pages(1)
      assert {:ok, _} = Generator.generate_all(base_url: @base_url)
      before = Store.published_generation().uuid
      pages(2)

      {result, log} =
        with_log(fn ->
          Generator.generate_all(
            base_url: @base_url,
            read_languages: fn ->
              raise DBConnection.ConnectionError, "connection not available"
            end
          )
        end)

      assert {:error, {:sources_failed, [{:read_failed, :languages}]}} = result
      assert log =~ "reading languages failed"
      assert Store.published_generation().uuid == before
    end

    test "a first build whose languages read fails is not published either" do
      mode(:index)
      pages(1)

      capture_log(fn ->
        assert {:error, {:sources_failed, [{:read_failed, :languages}]}} =
                 Generator.generate_all(
                   base_url: @base_url,
                   read_languages: fn -> raise DBConnection.ConnectionError, "gone" end
                 )
      end)

      assert Store.published_generation() == nil
    end
  end

  describe "a first build published without a stream that failed part-way" do
    test "does not publish the files the stream wrote before it failed" do
      mode(:index)
      pages(1)

      Application.put_env(:phoenix_kit, :sitemap,
        sources: [ManyPages, PhoenixKitSEO.Sitemap.SweepBuildTest.BreakingStream]
      )

      capture_log(fn ->
        assert {:ok, _} = Generator.generate_all(base_url: @base_url, xsl_enabled: false)
      end)

      assert Store.published_failures() != []
      names = Store.published_names()
      assert "sitemaps/sitemap-sweep_pages.xml" in names
      refute Enum.any?(names, &String.starts_with?(&1, "sitemaps/sitemap-sweep_breaking"))
    end
  end

  describe "Store.fail_generation/3" do
    test "does not raise when the generation cannot be marked" do
      log =
        capture_log(fn ->
          # Not a uuid: the update raises inside the transaction.
          assert Store.fail_generation("not-a-uuid", :boom) == :ok
        end)

      assert log =~ "could not mark generation not-a-uuid failed"
    end
  end
end
