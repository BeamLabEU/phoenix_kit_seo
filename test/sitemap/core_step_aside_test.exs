defmodule PhoenixKitSEO.Sitemap.CoreStepAsideTest do
  @moduledoc """
  With this package installed, core steps aside: its router sends the sitemap paths
  here, declares the IndexNow key file, leaves Settings → Sitemap to this package's
  page, and core's sitemap module is out of the module registry (no second
  `"sitemap"` key, no second scheduler). It needs core's sitemap freeze; against the
  released pin core still serves its own sitemap, so these are tagged
  `:needs_unreleased_core` (see `test/test_helper.exs`).
  """
  use ExUnit.Case, async: true

  alias PhoenixKit.Utils.Routes
  alias PhoenixKitSEO.Sitemap.Web.Controller
  alias PhoenixKitSEO.Test.HostRouter

  @moduletag :needs_unreleased_core

  defp plug_for(path) do
    case Phoenix.Router.route_info(HostRouter, "GET", path, "") do
      %{plug: plug, plug_opts: action} -> {plug, action}
      :error -> nil
    end
  end

  test "core dispatches the sitemap paths, at the root and under its prefix, here" do
    for path <- ~w(/sitemap.xml /sitemap.html /sitemaps/sitemap-static.xml /sitemap.xsl
                   /assets/sitemap/table /assets/sitemap-index/table) do
      assert {Controller, _action} = plug_for(path), "#{path} is not served by this package"
    end

    prefix = Routes.path("/sitemap.xml")
    assert {Controller, :xml} = plug_for(prefix)
  end

  test "core declares the IndexNow key file for this package" do
    assert {Controller, :indexnow_key} = plug_for("/indexnow-0123456789abcdef.txt")
  end

  test "core's sitemap module is out of the registry; this package holds the key" do
    modules = PhoenixKit.ModuleRegistry.all_modules()

    refute PhoenixKit.Modules.Sitemap in modules

    # Through apply/3: `seo_module/0` is not in the released pin, which compiles
    # this file too.
    lookup = :seo_module
    assert apply(PhoenixKit.Modules.Sitemap, lookup, []) == PhoenixKitSEO
  end

  test "core's worker hands its jobs (queued before the upgrade, or by Publishing) here" do
    assert function_exported?(PhoenixKitSEO, :sitemap_perform, 1)
    assert PhoenixKitSEO.sitemap_controller() == Controller
  end
end
