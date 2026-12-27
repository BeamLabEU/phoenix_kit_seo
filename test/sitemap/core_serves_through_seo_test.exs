defmodule PhoenixKitSEO.Sitemap.CoreServesThroughSEOTest.Pages do
  @moduledoc false
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :through_core

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts),
    do: [
      UrlEntry.new(%{
        loc: Keyword.fetch!(opts, :base_url) <> "/through-core",
        source: :through_core
      })
    ]
end

defmodule PhoenixKitSEO.Sitemap.CoreServesThroughSEOTest do
  @moduledoc """
  An installed site, end to end: a request to `/sitemap.xml` through a host router
  built with core's `phoenix_kit_routes()` is answered by this package, from what it
  published (core's frozen sitemap would build one from files). Needs core's sitemap freeze
  (`:needs_unreleased_core`).
  """
  use PhoenixKitSEO.ConnCase, async: false

  alias PhoenixKit.Settings
  alias PhoenixKitSEO.Sitemap.CoreServesThroughSEOTest.Pages
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.LocalStore
  alias PhoenixKitSEO.Test.HostRouter

  @moduletag :needs_unreleased_core
  @base_url "https://through-core.example.com"

  setup do
    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", true)
    {:ok, _} = Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)
    previous = Application.get_env(:phoenix_kit, :sitemap)
    Application.put_env(:phoenix_kit, :sitemap, sources: [Pages])
    dir = Path.join(System.tmp_dir!(), "pk_seo_core_#{System.unique_integer([:positive])}")

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :sitemap, previous),
        else: Application.delete_env(:phoenix_kit, :sitemap)

      LocalStore.reset()
      File.rm_rf(dir)
    end)

    %{dir: dir}
  end

  defp through_core(path) do
    :get
    |> Phoenix.ConnTest.build_conn(path)
    |> Plug.Conn.put_private(:phoenix_endpoint, PhoenixKitSEO.Test.Endpoint)
    |> HostRouter.call(HostRouter.init([]))
  end

  test "/sitemap.xml and a sitemap file are this package's published generation", %{dir: dir} do
    {:ok, _} = Generator.generate_all(base_url: @base_url)
    {:ok, :synced} = LocalStore.sync_now(dir: dir)

    index = through_core("/sitemap.xml")
    assert index.status == 200
    assert index.resp_body =~ "<sitemapindex"
    assert index.resp_body =~ "sitemap-through_core.xml"

    file = through_core("/sitemaps/sitemap-through_core.xml")
    assert file.status == 200
    assert file.resp_body =~ "#{@base_url}/through-core"
  end

  test "before the first build, it is this package's 503, not core's sitemap" do
    conn = through_core("/sitemap.xml")
    assert conn.status == 503
    assert Plug.Conn.get_resp_header(conn, "retry-after") != []
  end
end
