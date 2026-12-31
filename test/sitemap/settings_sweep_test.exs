defmodule PhoenixKitSEO.Sitemap.Integration.SettingsSweepTest do
  @moduledoc """
  Findings of the module sweep on Settings → Sitemap: who the settings history names,
  what a handler accepts, and the page staying up. Each test fails on the code before
  the sweep.
  """
  use PhoenixKitSEO.ConnCase, async: false

  import ExUnit.CaptureLog

  alias PhoenixKit.Settings
  alias PhoenixKit.Settings.History
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitSEO.LiveCase
  alias PhoenixKitSEO.Sitemap.SchedulerWorker
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitSEO.Test.Repo

  @path Routes.path("/admin/settings/sitemap")

  setup %{conn: conn} do
    Settings.update_boolean_setting("sitemap_enabled", true)
    {user, _token} = create_admin_user()
    %{conn: log_in_user(conn, user), user: user}
  end

  # The newest history entry of `key`: who made it, and from where.
  defp last_change(key) do
    case History.list(key, limit: 1) do
      [entry] -> %{actor_uuid: entry.actor_uuid, source: entry.metadata["source"]}
      [] -> nil
    end
  end

  describe "the settings history names the admin who changed a value on the page" do
    test "the module switch", %{conn: conn, user: user} do
      # Switching off cancels the scheduled jobs.
      start_supervised!({Oban, name: Oban, repo: Repo, testing: :manual, queues: [], plugins: []})

      {:ok, view, _html} = live(conn, @path)
      view |> element("input[phx-click='toggle_sitemap']") |> render_click()

      assert Settings.get_setting("sitemap_enabled") == "false"
      assert last_change("sitemap_enabled") == %{actor_uuid: user.uuid, source: "settings"}
    end

    test "a source switch, the schedule and the interval", %{conn: conn, user: user} do
      # Index mode: the per-source switches are shown.
      Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)

      start_supervised!({Oban, name: Oban, repo: Repo, testing: :manual, queues: [], plugins: []})

      {:ok, view, _html} = live(conn, @path)

      view |> element("input[phx-value-source='static']") |> render_click()
      view |> element("input[phx-click='toggle_schedule']") |> render_click()
      render_change(view, "update_interval", %{"interval" => "48"})

      for key <-
            ~w(sitemap_include_static sitemap_schedule_enabled sitemap_schedule_interval_hours) do
        assert last_change(key) == %{actor_uuid: user.uuid, source: "settings"}, key
      end
    end

    test "the style and an advanced setting", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, @path)

      render_change(view, "update_style", %{"style" => "minimal"})

      view
      |> form("form[phx-submit='save_custom_urls']", %{"json" => ~s([{"path": "/about"}])})
      |> render_submit()

      for key <- ~w(sitemap_html_style sitemap_custom_urls) do
        assert last_change(key) == %{actor_uuid: user.uuid, source: "settings"}, key
      end
    end
  end

  describe "Router Discovery" do
    test "an unset switch (shown on) is turned off by the first click", %{conn: conn} do
      assert Settings.get_setting("sitemap_router_discovery_enabled") == nil
      {:ok, view, _html} = live(conn, @path)

      html = view |> element("input[phx-value-source='router_discovery']") |> render_click()

      assert Settings.get_setting("sitemap_router_discovery_enabled") == "false"
      assert html =~ "Router Discovery disabled"
    end
  end

  describe "what a handler accepts" do
    test "a source the page has no switch for writes no setting", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)

      html = render_click(view, "toggle_source", %{"source" => "anything_else"})

      assert html =~ "Unknown setting"
      assert Settings.get_setting("sitemap_include_anything_else") == nil
    end

    test "the interval is stored as a number, and only in range", %{conn: conn} do
      start_supervised!({Oban, name: Oban, repo: Repo, testing: :manual, queues: [], plugins: []})

      {:ok, view, _html} = live(conn, @path)

      for bad <- ["6abc", "0", "-1", "", "1000000000000"] do
        html = render_change(view, "update_interval", %{"interval" => bad})
        assert html =~ "Invalid interval value", bad
        assert Settings.get_setting("sitemap_schedule_interval_hours") == nil, bad
      end

      render_change(view, "update_interval", %{"interval" => "168"})
      assert Settings.get_setting("sitemap_schedule_interval_hours") == "168"
    end

    test "a static route needs a path that starts with /, or a plug", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)

      html =
        view
        |> form("form[phx-submit='save_static_routes']", %{"json" => ~s([{"path": "about"}])})
        |> render_submit()

      assert html =~ "starts with /, or a plug"
      assert Settings.get_setting("sitemap_static_routes") == nil

      view
      |> form("form[phx-submit='save_static_routes']", %{
        "json" => ~s([{"path": "/about"}, {"plug": "MyAppWeb.PageLive"}])
      })
      |> render_submit()

      assert Settings.get_setting("sitemap_static_routes") =~ "/about"
    end

    test "a style the page does not offer is not stored", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)

      html = render_change(view, "update_style", %{"style" => "<script>"})

      assert html =~ "Failed to update style"
      assert Settings.get_setting("sitemap_html_style") == nil
    end

    test "a custom URL needs a path that starts with /", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)

      for json <- [~s([{"path": "about"}]), ~s([{"path": {"a": 1}}]), ~s([{"title": "x"}])] do
        html =
          view
          |> form("form[phx-submit='save_custom_urls']", %{"json" => json})
          |> render_submit()

        assert html =~ "starts with /", json
        assert Settings.get_setting("sitemap_custom_urls") == nil, json
      end
    end
  end

  describe "the page stays up" do
    test "a stored pattern list that is not a list does not stop the page opening",
         %{conn: conn} do
      Settings.update_setting("sitemap_router_discovery_exclude_patterns", "123")
      Settings.update_setting("sitemap_protected_pipelines", "[{}, \"admin\"]")

      assert {:ok, _view, html} = live(conn, @path <> "?tab=advanced")
      assert html =~ "admin"
    end

    test "an event with a missing value changes nothing", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)

      capture_log(fn ->
        for {event, params} <- [
              {"toggle_source", %{}},
              {"update_interval", %{"interval" => []}},
              {"save_custom_urls", %{}},
              {"save_extension_setting", %{"key" => "x"}},
              {"preview", %{}},
              {"save_exclude_patterns", %{"patterns" => nil}},
              {"save_protected_pipelines", %{"pipelines" => ["a"]}},
              {"save_custom_urls", %{"json" => nil}},
              {"save_static_routes", %{"json" => %{}}},
              {"save_extension_setting", %{"key" => "x", "value" => []}}
            ] do
          render_hook(view, event, params)
        end
      end)

      assert Process.alive?(view.pid)
      assert render(view) =~ "Sitemap"
    end

    test "a message it does not know is ignored", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)

      capture_log(fn ->
        send(view.pid, {:sitemap_something_new, %{}})
        send(view.pid, :unexpected)
      end)

      assert render(view) =~ "Sitemap"
      assert Process.alive?(view.pid)
    end

    test "the preview shows the start of a very large index", %{conn: conn} do
      {:ok, generation} = Store.start_generation()

      big =
        ~s(<?xml version="1.0"?>\n<urlset>) <> String.duplicate("<url><loc>é</loc></url>", 20_000)

      Store.put_file(generation, "", "sitemap.xml", big, 20_000)
      {:ok, :published} = Store.publish(generation, [""], %{url_count: 1})

      {:ok, view, _html} = live(conn, @path)
      render_click(view, "preview", %{"type" => "xml"})

      preview = view |> element("pre code") |> render()
      assert preview =~ "KB shown"
      # 500 KB of XML (about 1 MB once escaped for HTML) cut to 200 KB.
      assert byte_size(preview) < 600_000
    end

    test "the preview is core's modal, and its close event empties it", %{conn: conn} do
      {:ok, view, _html} = live(conn, @path)
      refute has_element?(view, "#sitemap-preview-modal")

      render_click(view, "preview", %{"type" => "xml"})

      assert has_element?(
               view,
               ~s(dialog#sitemap-preview-modal[data-show="true"][data-close-event="close_preview"])
             )

      view
      |> element("#sitemap-preview-modal button[phx-click='close_preview']")
      |> render_click()

      refute has_element?(view, "#sitemap-preview-modal")
    end
  end

  describe "buttons that start work are disabled while it runs" do
    test "a second Regenerate click while the first build runs queues nothing", %{conn: conn} do
      Settings.update_setting("site_url", "https://sweep.example.com")
      repo = Repo
      start_supervised!({Oban, name: Oban, repo: repo, testing: :manual, queues: [], plugins: []})
      {:ok, view, _html} = live(conn, @path)

      render_click(view, "regenerate", %{})
      # The worker picked the first job up.
      repo.update_all(Oban.Job, set: [state: "executing"])
      render_click(view, "regenerate", %{})

      assert repo.aggregate(Oban.Job, :count) == 1
    end

    test "every submit button, Regenerate and the key rotation", %{conn: conn} do
      {:ok, _} = Settings.update_boolean_setting("sitemap_indexnow_enabled", true)
      {:ok, _} = Settings.update_setting("sitemap_indexnow_key", String.duplicate("a", 32))
      {:ok, view, _html} = live(conn, @path)

      for form <-
            ~w(save_exclude_patterns save_protected_pipelines save_custom_urls save_static_routes) do
        assert has_element?(
                 view,
                 "form[phx-submit='#{form}'] button[type='submit'][phx-disable-with]"
               ),
               form
      end

      assert has_element?(view, "button.btn-ghost[phx-click='regenerate'][phx-disable-with]")
      assert has_element?(view, "button[phx-click='rotate_indexnow_key'][phx-disable-with]")
    end

    # LiveView's client puts the button's text back as plain text, which drops the
    # icon, and the next patch skips the unchanged icon component: it stays gone.
    test "no button with an icon has phx-disable-with", %{conn: conn} do
      {:ok, _} = Settings.update_boolean_setting("sitemap_indexnow_enabled", true)
      {:ok, _} = Settings.update_setting("sitemap_indexnow_key", String.duplicate("a", 32))
      {:ok, view, _html} = live(conn, @path)

      assert has_element?(view, "button[phx-click='preview'] [class*='hero-']")
      assert has_element?(view, "button.btn-circle[phx-click='regenerate'] [class*='hero-']")
      refute has_element?(view, "[phx-disable-with] [class*='hero-']")
    end
  end

  test "the last build's time is in the admin's own time zone", %{user: user} do
    {:ok, _} = Settings.update_setting("time_zone", "0")
    {:ok, _} = Settings.update_setting("sitemap_last_generated", "2026-12-30T23:30:00Z")
    scope = LiveCase.fake_scope(user_uuid: user.uuid, permissions: ["sitemap"])
    scope = %{scope | user: Map.put(scope.user, :user_timezone, "3")}
    conn = LiveCase.put_test_scope(build_conn(), scope)

    {:ok, _view, html} = live(conn, @path)

    assert html =~ "2026-12-31 02:30"
    refute html =~ "2026-12-30 23:30"
  end

  test "a new interval moves the waiting scheduled build", %{conn: conn} do
    repo = Repo
    start_supervised!({Oban, name: Oban, repo: repo, testing: :manual, queues: [], plugins: []})
    Settings.update_boolean_setting("sitemap_schedule_enabled", true)
    Settings.update_setting("sitemap_schedule_interval_hours", "168")
    {:ok, _} = SchedulerWorker.schedule()

    {:ok, view, _html} = live(conn, @path)
    render_change(view, "update_interval", %{"interval" => "1"})

    [job] = repo.all(Oban.Job)
    assert DateTime.diff(job.scheduled_at, DateTime.utc_now()) in 3500..3600
  end

  test "a fresh site shows the Table style, the one its build uses", %{conn: conn} do
    {:ok, _view, html} = live(conn, @path <> "?tab=configuration")

    assert html =~
             ~r{<option[^>]*selected[^>]*value="table"|<option[^>]*value="table"[^>]*selected}
  end

  test "a source card counts its URLs in the page's words", %{conn: conn} do
    {:ok, _view, _html} = live(conn, @path)
    assert PhoenixKitSEO.Sitemap.Web.Settings.url_count_text(1) == "1 URL"
    assert PhoenixKitSEO.Sitemap.Web.Settings.url_count_text(2) == "2 URLs"
  end
end
