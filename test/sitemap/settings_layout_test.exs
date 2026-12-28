defmodule PhoenixKitSEO.Sitemap.Integration.SettingsLayoutTest do
  @moduledoc """
  The sitemap settings page is a module page: core's admin live_session wraps
  it in the admin layout (sidebar, header, flashes). The page must not wrap
  itself in `LayoutWrapper.app_layout` as well, or the admin sidebar is drawn
  a second time inside the page. The header comes from assigns instead.
  """
  use PhoenixKitSEO.ConnCase, async: false

  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes

  @path Routes.path("/admin/settings/sitemap")

  setup %{conn: conn} do
    Settings.update_boolean_setting("sitemap_enabled", true)
    {user, _token} = create_admin_user()
    %{conn: log_in_user(conn, user)}
  end

  test "the page renders its content without its own admin layout", %{conn: conn} do
    {:ok, view, html} = live(conn, @path)

    # The test layout adds no chrome, so any admin sidebar here is the page's own.
    refute has_element?(view, "#admin-drawer")
    refute html =~ "drawer-toggle"

    assert has_element?(view, "button[phx-click='regenerate']")
  end

  test "inside core's admin layout the chrome is drawn once, with the header", %{conn: conn} do
    # Off by default; core shows the subtitle only when it is on.
    Settings.update_boolean_setting("show_page_descriptions", true)

    html = conn |> get("/admin/core-layout/settings/sitemap") |> html_response(200)

    assert length(Regex.scan(~r/id="admin-drawer"/, html)) == 1
    assert html =~ ~s(phx-click="regenerate")

    [header] = Regex.run(~r/<header.*?<\/header>/s, html)
    assert header =~ "Sitemap"
    assert header =~ ~s(href="/admin/settings")
    assert header =~ "Configure sitemap generation and scheduling"
  end

  test "the admin header is set through assigns", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)

    assigns = :sys.get_state(view.pid).socket.assigns

    assert assigns.page_title == "Sitemap"
    assert assigns.page_section == "Settings"

    assert assigns.page_section_path ==
             Routes.path("/admin/settings", locale: assigns.current_locale)

    assert assigns.page_crumbs == []
    assert assigns.page_subtitle == "Configure sitemap generation and scheduling"
  end
end
