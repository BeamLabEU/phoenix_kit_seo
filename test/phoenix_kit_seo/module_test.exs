defmodule PhoenixKitSEO.ModuleTest do
  @moduledoc """
  The `PhoenixKit.Module` side: the keys core's sitemap used, so a site's
  configuration carries over, and the functions core calls to step aside.
  """
  use ExUnit.Case, async: true

  alias PhoenixKitSEO.Sitemap.Web.Controller

  test "module key, permission key and settings tab are core's" do
    assert PhoenixKitSEO.module_key() == "sitemap"
    assert PhoenixKitSEO.permission_metadata().key == "sitemap"

    assert [tab] = PhoenixKitSEO.settings_tabs()
    assert tab.id == :admin_settings_sitemap
    assert tab.permission == "sitemap"
    assert tab.live_view == {PhoenixKitSEO.Sitemap.Web.Settings, :index}
  end

  test "the functions core calls exist with the arities it calls them with" do
    assert PhoenixKitSEO.sitemap_controller() == Controller
    assert function_exported?(PhoenixKitSEO, :sitemap_rebuild, 0)
    assert function_exported?(PhoenixKitSEO, :sitemap_perform, 1)
    assert function_exported?(PhoenixKitSEO, :sitemap_doctor_findings, 1)
  end

  test "the controller has every action core's routes name" do
    for action <- ~w(xml html module_sitemap xsl_stylesheet xsl_index_stylesheet indexnow_key)a do
      assert function_exported?(Controller, action, 2), "#{action}/2"
    end
  end

  test "the UI declares its CSS source" do
    assert PhoenixKitSEO.css_sources() == [:phoenix_kit_seo]
  end
end
