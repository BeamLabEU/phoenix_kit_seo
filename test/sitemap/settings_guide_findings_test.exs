defmodule PhoenixKitSEO.Sitemap.Integration.SettingsGuideFindingsTest do
  @moduledoc """
  What the guide for 0.1.0 found on Settings → Sitemap: a Regenerate from a page
  opened before the sitemap was switched off, the file count in flat mode, the
  source switches in flat mode, IndexNow while the sitemap is off, and the HTML
  view. Each test fails on the code before the fix.
  """
  use PhoenixKitSEO.ConnCase, async: false

  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitSEO.Sitemap
  alias PhoenixKitSEO.Test.Repo

  @path Routes.path("/admin/settings/sitemap")

  setup %{conn: conn} do
    Settings.update_boolean_setting("sitemap_enabled", true)
    Settings.update_setting("site_url", "https://guide.example.com")
    {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", false)
    {user, _token} = create_admin_user()
    %{conn: log_in_user(conn, user)}
  end

  test "Regenerate from a page that still shows the sitemap on queues nothing once it is off",
       %{conn: conn} do
    start_supervised!({Oban, name: Oban, repo: Repo, testing: :manual, queues: [], plugins: []})
    {:ok, view, _html} = live(conn, @path)

    # Switched off elsewhere; this page's buttons are still enabled.
    Settings.update_boolean_setting("sitemap_enabled", false)
    send(view.pid, {:sitemap_settings_changed, %{type: :sitemap_toggled}})

    html = render_click(view, "regenerate", %{})

    assert html =~ "Switch the sitemap on before regenerating it"
    refute html =~ "Sitemap generation queued"
    assert Repo.aggregate(Oban.Job, :count) == 0
  end

  test "a switch-off the page was not told about is seen by Regenerate and IndexNow",
       %{conn: conn} do
    start_supervised!({Oban, name: Oban, repo: Repo, testing: :manual, queues: [], plugins: []})
    {:ok, view, _html} = live(conn, @path)

    # The Modules page writes the switch and sends this page nothing.
    {:ok, _} = PhoenixKitSEO.disable_system()

    html = render_click(view, "regenerate", %{})

    assert html =~ "Switch the sitemap on before regenerating it"
    assert Repo.aggregate(Oban.Job, :count) == 0
    # The page now shows the switch as it is.
    assert has_element?(view, "button[phx-click='regenerate'][disabled]")

    {:ok, _} = PhoenixKitSEO.enable_system()
    {:ok, view, _html} = live(conn, @path)
    {:ok, _} = PhoenixKitSEO.disable_system()

    assert render_click(view, "toggle_indexnow", %{}) =~
             "Nothing is sent until the sitemap is switched on"

    assert has_element?(view, "#sitemap-indexnow-sitemap-off")
  end

  test "Sitemap Files counts /sitemap.xml in flat mode", %{conn: conn} do
    {:ok, _} =
      Settings.update_setting(
        "sitemap_custom_urls",
        JSON.encode!([%{"path" => "/flat-probe", "title" => "Probe"}])
      )

    assert Sitemap.flat_mode?()
    assert {:ok, %{modules: [%{filename: "flat"}]}} = Sitemap.regenerate(:test_scope)

    {:ok, view, _html} = live(conn, @path)

    assert view |> element("#sitemap-file-count") |> render() =~ ~r/>\s*1\s*</
  end

  test "the source switches are on the page in flat mode, and apply", %{conn: conn} do
    assert Sitemap.flat_mode?()
    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "#sitemap-flat-sources input[phx-value-source='static'][checked]")

    view
    |> element("#sitemap-flat-sources input[phx-value-source='static']")
    |> render_click()

    assert Settings.get_setting("sitemap_include_static") == "false"
    refute has_element?(view, "#sitemap-flat-sources input[phx-value-source='static'][checked]")
  end

  test "IndexNow says it sends nothing while the sitemap is off", %{conn: conn} do
    Settings.update_boolean_setting("sitemap_enabled", false)
    {:ok, view, _html} = live(conn, @path <> "?tab=configuration")

    refute has_element?(view, "#sitemap-indexnow-sitemap-off")

    html = view |> element("#sitemap-indexnow-toggle") |> render_click()

    assert html =~ "Nothing is sent until the sitemap is switched on"
    assert has_element?(view, "#sitemap-indexnow-sitemap-off")
  end

  test "Quick Actions links the HTML view", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path <> "?tab=actions")

    assert has_element?(view, ~s{a[href$="/sitemap.xml?format=html"]})
  end

  test "the module is named SEO; its keys stay core's" do
    assert PhoenixKitSEO.module_name() == "SEO"
    assert PhoenixKitSEO.module_key() == "sitemap"
    assert PhoenixKitSEO.permission_metadata().key == "sitemap"
    assert PhoenixKitSEO.permission_metadata().label == "SEO"
  end
end
