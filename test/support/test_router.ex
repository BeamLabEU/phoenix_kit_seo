defmodule PhoenixKitSEO.Test.Router do
  @moduledoc """
  Minimal router for the test suite: the sitemap paths at the root, dispatched to this
  package's controller as core's `phoenix_kit_routes()` does when the package is
  installed, and the admin page at the path `PhoenixKit.Utils.Routes.path/1` produces on
  a single-language test site.
  """

  use Phoenix.Router

  import Phoenix.LiveView.Router

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:fetch_live_flash)
    plug(:put_root_layout, {PhoenixKitSEO.Test.Layouts, :root})
    plug(:protect_from_forgery)
  end

  scope "/" do
    get("/sitemap.xml", PhoenixKitSEO.Sitemap.Web.Controller, :xml)
    get("/sitemap.html", PhoenixKitSEO.Sitemap.Web.Controller, :html)
    get("/sitemaps/:filename", PhoenixKitSEO.Sitemap.Web.Controller, :module_sitemap)
    get("/sitemap.xsl", PhoenixKitSEO.Sitemap.Web.Controller, :xsl_stylesheet)
    get("/assets/sitemap/:style", PhoenixKitSEO.Sitemap.Web.Controller, :xsl_stylesheet)

    get(
      "/assets/sitemap-index/:style",
      PhoenixKitSEO.Sitemap.Web.Controller,
      :xsl_index_stylesheet
    )

    get("/indexnow-:key", PhoenixKitSEO.Sitemap.Web.Controller, :indexnow_key)
  end

  scope "/admin", PhoenixKitSEO.Sitemap.Web do
    pipe_through(:browser)

    live_session :seo_test,
      layout: {PhoenixKitSEO.Test.Layouts, :app},
      on_mount: {PhoenixKitSEO.Test.Hooks, :assign_scope} do
      live("/settings/sitemap", Settings, :index, as: :sitemap_settings)
    end

    # The same page inside core's real admin layout, which core's admin live_session
    # applies to every module page in a host.
    live_session :seo_test_core_layout,
      layout: {PhoenixKitWeb.Layouts, :admin},
      on_mount: {PhoenixKitSEO.Test.Hooks, :assign_scope} do
      live("/core-layout/settings/sitemap", Settings, :index, as: :sitemap_settings_core_layout)
    end
  end
end
