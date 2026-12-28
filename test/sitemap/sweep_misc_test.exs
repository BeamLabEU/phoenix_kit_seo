defmodule PhoenixKitSEO.Sitemap.SweepMiscTest.DummyController do
  @moduledoc false
  use Phoenix.Controller, formats: []
  def page(conn, _), do: conn
end

defmodule PhoenixKitSEO.Sitemap.SweepMiscTest.NewslettersRouter do
  @moduledoc false
  use Phoenix.Router

  pipeline :browser do
    plug(:accepts, ["html"])
  end

  scope "/" do
    pipe_through(:browser)
    get("/about", PhoenixKitSEO.Sitemap.SweepMiscTest.DummyController, :page)
    get("/newsletters/latest", PhoenixKitSEO.Sitemap.SweepMiscTest.DummyController, :page)
  end
end

defmodule PhoenixKitSEO.Sitemap.SweepMiscTest do
  @moduledoc """
  Findings of the module sweep outside the build and the settings page: serving,
  the doctor, and sources that read a switch. Each test fails on the code before the
  sweep.
  """
  use PhoenixKitSEO.ConnCase, async: false

  import ExUnit.CaptureLog

  alias PhoenixKit.Settings
  alias PhoenixKitSEO.Sitemap.Doctor
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.LocalStore
  alias PhoenixKitSEO.Sitemap.Sources.Publishing
  alias PhoenixKitSEO.Sitemap.Sources.RouterDiscovery
  alias PhoenixKitSEO.Sitemap.Sources.Static
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitSEO.Test.LanguageSettings

  @base_url "https://misc.example.com"

  setup do
    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", true)
    {:ok, _} = Settings.update_setting("site_url", @base_url)
    :ok
  end

  describe "a source file name the index lists is one the controller serves" do
    setup do
      dir = Path.join(System.tmp_dir!(), "pk_seo_misc_#{System.unique_integer([:positive])}")

      on_exit(fn ->
        LocalStore.reset()
        File.rm_rf(dir)
      end)

      {:ok, generation} = Store.start_generation()
      Store.put_file(generation, "", "sitemap.xml", "<sitemapindex/>", 0)
      Store.put_file(generation, "", "sitemaps/sitemap-Blog.v2.xml", "<urlset/>", 0)
      {:ok, :published} = Store.publish(generation, [""], %{url_count: 1})
      {:ok, :synced} = LocalStore.sync_now(dir: dir)
      :ok
    end

    test "upper case and a dot are served", %{conn: conn} do
      assert get(conn, "/sitemaps/sitemap-Blog.v2.xml") |> response(200) == "<urlset/>"
    end

    test "a name that could be a path is still refused", %{conn: conn} do
      assert get(conn, "/sitemaps/.hidden.xml").status == 400
      assert get(conn, "/sitemaps/..%2Fsecret.xml").status == 400
    end
  end

  describe "the doctor" do
    test "a prefix that is not a schema name is not put into SQL" do
      assert [{:warn, text}] = Doctor.findings("public; DROP TABLE x; --")
      assert text =~ "is not a schema name"
    end

    test "a schema name is checked as before" do
      assert is_list(Doctor.findings("public"))
      refute Doctor.findings("public") |> Enum.any?(&match?({:warn, "Sitemap: " <> _}, &1))
    end
  end

  describe "a module switch that cannot be read fails the source, not the module's URLs" do
    @newsletters PhoenixKit.Newsletters

    setup do
      refute Code.ensure_loaded?(@newsletters)

      Module.create(
        @newsletters,
        quote do
          def enabled?, do: raise(DBConnection.ConnectionError, "connection not available")
        end,
        Macro.Env.location(__ENV__)
      )

      previous = Application.get_env(:phoenix_kit, :router)

      Application.put_env(
        :phoenix_kit,
        :router,
        PhoenixKitSEO.Sitemap.SweepMiscTest.NewslettersRouter
      )

      {:ok, _} = Settings.update_boolean_setting("sitemap_router_discovery_enabled", true)

      on_exit(fn ->
        :code.purge(@newsletters)
        :code.delete(@newsletters)

        if previous,
          do: Application.put_env(:phoenix_kit, :router, previous),
          else: Application.delete_env(:phoenix_kit, :router)
      end)

      :ok
    end

    test "Router Discovery raises the database error instead of dropping /newsletters" do
      capture_log(fn ->
        assert_raise DBConnection.ConnectionError, fn ->
          RouterDiscovery.collect(base_url: @base_url)
        end
      end)
    end
  end

  describe "custom URLs saved before the page checked them" do
    test "a malformed entry is left out; the others and the home page stay" do
      {:ok, _} =
        Settings.update_setting(
          "sitemap_custom_urls",
          JSON.encode!([%{"path" => %{"a" => 1}}, "not an object", %{"path" => "/kept"}])
        )

      {locs, _log} =
        with_log(fn -> Enum.map(Static.collect(base_url: @base_url), & &1.loc) end)

      assert "#{@base_url}/kept" in locs
    end

    test "a title or category that is not text does not fail the build" do
      {:ok, _} = Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)

      {:ok, _} =
        Settings.update_setting(
          "sitemap_custom_urls",
          JSON.encode!([%{"path" => "/2026", "title" => 2026, "category" => 1}])
        )

      Application.put_env(:phoenix_kit, :sitemap, sources: [Static])
      on_exit(fn -> Application.delete_env(:phoenix_kit, :sitemap) end)

      assert {:ok, _} = Generator.generate_all(base_url: @base_url)
      [entry] = Enum.filter(Static.collect(base_url: @base_url), &(&1.loc =~ "/2026"))
      assert entry.title == "/2026"
    end

    test "a static route whose path does not start with / is left out" do
      {:ok, _} =
        Settings.update_setting(
          "sitemap_static_routes",
          JSON.encode!([%{"path" => "about"}, %{"path" => "/contact"}])
        )

      {locs, _log} =
        with_log(fn -> Enum.map(Static.collect(base_url: @base_url), & &1.loc) end)

      assert "#{@base_url}/contact" in locs
      refute Enum.any?(locs, &String.ends_with?(&1, "about"))
    end
  end

  describe "switching the module off" do
    test "works without Oban running, as switching it on does" do
      assert {:ok, _} = capture_log_result(fn -> PhoenixKitSEO.Sitemap.disable_system() end)
      assert Settings.get_setting("sitemap_enabled") == "false"
    end
  end

  defp capture_log_result(fun) do
    {result, _log} = with_log(fun)
    result
  end

  describe "Publishing" do
    test "the newest post of a day is the newest, not the first one of that day" do
      assert Publishing.latest_date([
               ~U[2026-12-28 09:00:00Z],
               ~U[2026-12-28 17:30:00Z],
               ~D[2026-12-28]
             ]) == ~U[2026-12-28 17:30:00Z]

      assert Publishing.latest_date([~D[2026-12-29], ~U[2026-12-28 17:30:00Z]]) == ~D[2026-12-29]
      assert Publishing.latest_date([]) == nil
    end

    test "two dialects of one language each keep their own code in the URL" do
      LanguageSettings.multilingual!(languages: ~w(en-GB en-US))

      entry =
        Publishing.build_post_entry(
          %{slug: "hello", mode: :slug},
          "news",
          "News",
          "en-US",
          false,
          @base_url,
          %{}
        )

      assert String.downcase(entry.loc) =~ "/en-us/"
    end
  end
end
