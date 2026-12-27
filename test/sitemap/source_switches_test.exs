defmodule PhoenixKitSEO.Sitemap.SourceSwitchesTest do
  @moduledoc """
  The Static Pages and Publishing switches on Settings → Sitemap decide what is listed,
  in index mode (`enabled?/0`) and in flat mode, which collects every source without
  asking it.
  """
  use PhoenixKitSEO.DataCase, async: false

  alias PhoenixKit.Settings
  alias PhoenixKitSEO.Sitemap.FileStorage
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.Sources.Publishing
  alias PhoenixKitSEO.Sitemap.Sources.Runner
  alias PhoenixKitSEO.Sitemap.Sources.Static

  @base "https://switches.example.org"
  @opts [base_url: @base, is_default_language: true]
  @publishing PhoenixKit.Modules.Publishing

  setup do
    {:ok, _} =
      Settings.update_setting("sitemap_custom_urls", JSON.encode!([%{"path" => "/lookbook"}]))

    :ok
  end

  defp switch(key, on?), do: {:ok, _} = Settings.update_boolean_setting(key, on?)

  # Publishing is not a dependency, so a stand-in is loaded for the test.
  defp stub_publishing do
    refute Code.ensure_loaded?(@publishing)

    Module.create(
      @publishing,
      quote do
        def enabled?, do: true
        def list_groups, do: [%{"slug" => "news", "name" => "News"}]

        def list_posts("news", _language) do
          [
            %{
              slug: "hello",
              mode: :slug,
              language: "en",
              available_languages: ["en"],
              language_statuses: %{"en" => "published"},
              metadata: %{status: "published", title: "Hello"}
            }
          ]
        end
      end,
      Macro.Env.location(__ENV__)
    )

    on_exit(fn ->
      :code.purge(@publishing)
      :code.delete(@publishing)
    end)
  end

  describe "Static Pages" do
    test "listed by default" do
      assert Static.enabled?()
      assert "#{@base}/lookbook" in Enum.map(Static.collect(@opts), & &1.loc)
    end

    test "switched off, nothing is collected, forced or not" do
      switch("sitemap_include_static", false)

      refute Static.enabled?()
      assert Runner.safe_collect(Static, @opts) == []
      assert Runner.safe_collect(Static, [force: true] ++ @opts) == []
    end

    test "switched off, index mode writes no file for it" do
      assert [_file] = Generator.generate_module(Static, @opts)

      switch("sitemap_include_static", false)
      assert Generator.generate_module(Static, @opts) == []
    end
  end

  describe "Publishing" do
    setup do
      stub_publishing()
    end

    test "listed by default" do
      assert Publishing.enabled?()
      assert [_ | _] = Publishing.collect(@opts)
    end

    test "switched off, nothing is collected, forced, split by group or not" do
      switch("sitemap_publishing_split_by_group", true)
      assert [{"news", [_ | _]}] = Publishing.sub_sitemaps(@opts)

      switch("sitemap_include_blogs", false)

      refute Publishing.enabled?()
      assert Runner.safe_collect(Publishing, @opts) == []
      assert Runner.safe_collect(Publishing, [force: true] ++ @opts) == []
      assert Publishing.sub_sitemaps(@opts) == nil
    end
  end

  test "the published flat sitemap follows the Static Pages switch" do
    switch("sitemap_router_discovery_enabled", true)

    assert {:ok, _} = Generator.generate_all(base_url: @base)
    assert published_xml() =~ "#{@base}/lookbook"

    switch("sitemap_include_static", false)

    assert {:ok, _} = Generator.generate_all(base_url: @base, allow_empty: true)
    refute published_xml() =~ "#{@base}/lookbook"
  end

  defp published_xml do
    {:ok, xml} = FileStorage.load_index()
    xml
  end
end
