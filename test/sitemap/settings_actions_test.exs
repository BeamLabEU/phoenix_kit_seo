defmodule PhoenixKitSEO.Sitemap.Integration.SettingsActionsTest do
  @moduledoc """
  The sitemap settings page offers one way to rebuild: "Regenerate All". The
  old "Clear All Sitemaps" button only queued the same rebuild (the published
  sitemap lives in the database and is replaced, never cleared), under a flash
  that said everything had been cleared, so it is gone.
  """
  use PhoenixKitSEO.ConnCase, async: false

  import ExUnit.CaptureLog

  alias Oban.Engines.Basic
  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitSEO.Sitemap.Cache
  alias PhoenixKitSEO.Sitemap.SchedulerWorker

  @path Routes.path("/admin/settings/sitemap")

  # An Oban engine whose queue turns every job away.
  defmodule RefusingEngine do
    @behaviour Oban.Engine

    for {name, arity} <- Basic.__info__(:functions), name != :insert_job do
      args = Macro.generate_arguments(arity, __MODULE__)
      defdelegate unquote(name)(unquote_splicing(args)), to: Basic
    end

    def insert_job(_conf, _changeset, _opts), do: {:error, :queue_refused_for_test}
  end

  setup %{conn: conn} do
    Settings.update_boolean_setting("sitemap_enabled", true)
    {user, _token} = create_admin_user()
    %{conn: log_in_user(conn, user)}
  end

  test "the page has Regenerate All and no Clear All Sitemaps button", %{conn: conn} do
    {:ok, view, html} = live(conn, @path)

    assert has_element?(view, "button[phx-click='regenerate']")
    refute has_element?(view, "button[phx-click='invalidate_cache']")
    refute html =~ "Clear All Sitemaps"
  end

  test "a reconnect does not send the style and interval selects back", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, ~s(#sitemap-style-form[phx-auto-recover="ignore"]))
    assert has_element?(view, ~s(#sitemap-interval-form[phx-auto-recover="ignore"]))
  end

  test "Regenerate All also clears the in-memory sitemap cache", %{conn: conn} do
    start_supervised!(
      {Oban, name: Oban, repo: PhoenixKitSEO.Test.Repo, testing: :manual, queues: [], plugins: []}
    )

    Settings.update_setting("site_url", "https://example.test")
    Cache.init()
    Cache.put(:html_grouped, "stale")

    {:ok, view, _html} = live(conn, @path)
    view |> element("button.btn-ghost[phx-click='regenerate']") |> render_click()

    assert Cache.get(:html_grouped) == :error
  end

  test "a queued build that ends without publishing frees the Regenerate button", %{conn: conn} do
    start_supervised!(
      {Oban, name: Oban, repo: PhoenixKitSEO.Test.Repo, testing: :manual, queues: [], plugins: []}
    )

    Settings.update_setting("site_url", "https://example.test")
    {:ok, view, _html} = live(conn, @path)
    view |> element("button.btn-ghost[phx-click='regenerate']") |> render_click()
    assert has_element?(view, "button.btn-ghost[phx-click='regenerate'][disabled]")

    # The module is switched off before the job runs: it builds nothing, so
    # neither "generated" nor "failed" is ever sent.
    Settings.update_boolean_setting("sitemap_enabled", false)

    assert :ok =
             SchedulerWorker.perform(%Oban.Job{args: %{"manual" => true, "scheduled" => false}})

    # No longer building; both buttons now follow the switch, which is off.
    refute has_element?(view, "button.loading[phx-click='regenerate']")
    assert has_element?(view, "button.btn-ghost[phx-click='regenerate'][disabled]")
  end

  test "with the module off, neither Regenerate button can queue a build", %{conn: conn} do
    Settings.update_boolean_setting("sitemap_enabled", false)
    {:ok, view, _html} = live(conn, @path)

    assert has_element?(view, "button.btn-circle[phx-click='regenerate'][disabled]")
    assert has_element?(view, "button.btn-ghost[phx-click='regenerate'][disabled]")
  end

  test "a refused queue shows a readable message and logs the reason", %{conn: conn} do
    start_supervised!(
      {Oban,
       name: Oban,
       repo: PhoenixKitSEO.Test.Repo,
       engine: RefusingEngine,
       testing: :manual,
       queues: [],
       plugins: []}
    )

    Settings.update_setting("site_url", "https://example.test")
    {:ok, view, _html} = live(conn, @path)

    {html, log} =
      with_log(fn ->
        view |> element("button.btn-ghost[phx-click='regenerate']") |> render_click()
      end)

    assert html =~ "Failed to queue the sitemap build"
    refute html =~ "queue_refused_for_test"
    assert log =~ "queue_refused_for_test"
    refute has_element?(view, "button.btn-ghost[phx-click='regenerate'][disabled]")
  end
end
