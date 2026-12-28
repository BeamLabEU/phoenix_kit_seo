defmodule PhoenixKitSEO.Sitemap.Integration.SettingsBuildFailureTest.BrokenPage do
  @moduledoc false
  # Lists one page; raises while `:persistent_term` says so.
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :broken_page

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts) do
    if :persistent_term.get({__MODULE__, :raise}, false), do: raise("source down")

    [UrlEntry.new(%{loc: Keyword.fetch!(opts, :base_url) <> "/page", source: :broken_page})]
  end
end

defmodule PhoenixKitSEO.Sitemap.Integration.SettingsBuildFailureTest do
  @moduledoc """
  What the settings page says about the last build that was not published. The
  reason is stored as `inspect/1` text, also in rows written by earlier
  releases; the page reads its tag and says it in words.
  """
  use PhoenixKitSEO.ConnCase, async: false

  import ExUnit.CaptureLog

  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.Integration.SettingsBuildFailureTest.BrokenPage
  alias PhoenixKitSEO.Sitemap.Sources.RouterDiscovery
  alias PhoenixKitSEO.Sitemap.Sources.Static
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitSEO.Sitemap.Store.Generation
  alias PhoenixKitSEO.Test.Repo

  @path Routes.path("/admin/settings/sitemap")
  @base_url "https://failure.example.com"

  setup %{conn: conn} do
    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", true)
    {:ok, _} = Settings.update_setting("site_url", @base_url)
    {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", false)

    on_exit(fn -> :persistent_term.erase({BrokenPage, :raise}) end)

    {user, _token} = create_admin_user()
    %{conn: log_in_user(conn, user)}
  end

  defp fail!(reason, metadata \\ %{}) do
    {:ok, generation} = Store.start_generation()
    :ok = Store.fail_generation(generation, reason, metadata)
  end

  defp failures(sources) do
    %{"failures" => Enum.map(sources, &%{"source" => inspect(&1), "reason" => "%RuntimeError{}"})}
  end

  # The line of the alert that says why.
  defp reason_line(conn) do
    {:ok, view, _html} = live(conn, @path)
    view |> element("#sitemap-build-failure-reason") |> render()
  end

  # A published sitemap that left out `sources`, as a first build writes it.
  defp publish_without!(sources) do
    {:ok, generation} = Store.start_generation()
    {:ok, _meta} = Store.put_file(generation, "", "sitemap.xml", "<urlset/>", 0)
    stats = %{url_count: 0, file_count: 1, metadata: failures(sources)}
    {:ok, :published} = Store.publish(generation, [""], stats)
  end

  test "a source that raised in a real build is named", %{conn: conn} do
    previous = Application.get_env(:phoenix_kit, :sitemap)
    Application.put_env(:phoenix_kit, :sitemap, sources: [BrokenPage])

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :sitemap, previous),
        else: Application.delete_env(:phoenix_kit, :sitemap)
    end)

    {:ok, _} = Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)
    assert {:ok, _} = Generator.generate_all(base_url: @base_url)
    :persistent_term.put({BrokenPage, :raise}, true)
    assert {:error, {:sources_failed, [BrokenPage]}} = Generator.generate_all(base_url: @base_url)

    line = reason_line(conn)
    assert line =~ "These sources could not be read: Broken page."
    refute line =~ "sources_failed"
    refute line =~ "BrokenPage"
  end

  test "built-in sources are named as their cards are", %{conn: conn} do
    fail!({:sources_failed, [Static, RouterDiscovery]}, failures([Static, RouterDiscovery]))

    line = reason_line(conn)
    assert line =~ "These sources could not be read: Static Pages, Router Discovery."
    refute line =~ "PhoenixKitSEO"
  end

  # The entities package is not a dependency: only the module's name is here.
  test "the entities source is named as its card is", %{conn: conn} do
    source = PhoenixKitEntities.SitemapSource
    fail!({:sources_failed, [source]}, failures([source]))

    assert reason_line(conn) =~ "These sources could not be read: Entities."
  end

  test "a source whose module is gone keeps its stored name", %{conn: conn} do
    # Never written as an alias here, so no atom of that name exists.
    gone = "PhoenixKitSEO.Test.GoneSource"
    metadata = %{"failures" => [%{"source" => gone, "reason" => "%RuntimeError{}"}]}
    fail!("{:sources_failed, [#{gone}]}", metadata)

    assert reason_line(conn) =~ "These sources could not be read: #{gone}."
  end

  test "so does one whose name is still an atom", %{conn: conn} do
    # Naming the module here creates the atom, as a host's config does.
    source = PhoenixKitSEO.Test.RemovedSource
    fail!({:sources_failed, [source]}, failures([source]))

    assert reason_line(conn) =~ "These sources could not be read: #{inspect(source)}."
  end

  test "a sitemap published without sources names them the same way", %{conn: conn} do
    publish_without!([BrokenPage, Static, PhoenixKitEntities.SitemapSource])

    {:ok, view, _html} = live(conn, @path)
    line = view |> element("#sitemap-published-without") |> render()

    assert line =~ "Broken page, Static Pages, Entities"
    refute line =~ "PhoenixKit"
  end

  test "an unreadable noindex switch or domain list is said as such", %{conn: conn} do
    what = {:read_failed, :domains}
    fail!({:sources_failed, [what]}, failures([what]))

    line = reason_line(conn)
    assert line =~ "The settings that decide which pages may be listed could not be read."
    refute line =~ "read_failed"
  end

  test "a build that found no URL", %{conn: conn} do
    fail!(:empty_after_non_empty)

    line = reason_line(conn)
    assert line =~ "The build found no pages."
    refute line =~ "empty_after_non_empty"
  end

  test "a build that crashed", %{conn: conn} do
    for reason <- [{:raised, "boom in the build"}, {:exit, {:timeout, :call}}] do
      fail!(reason)

      line = reason_line(conn)
      assert line =~ "The build crashed. The details are in the server log."
      refute line =~ "boom"
      refute line =~ "timeout"
    end
  end

  test "a build that never finished", %{conn: conn} do
    started =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-2 * 3600)
      |> NaiveDateTime.truncate(:second)

    Repo.insert!(%Generation{status: "building", started_at: started, metadata: %{}})

    assert reason_line(conn) =~ "The build did not finish."
  end

  test "any other reason gets the general text", %{conn: conn} do
    fail!({:publish_failed, %DBConnection.ConnectionError{message: "tcp recv: closed"}})

    line = reason_line(conn)
    assert line =~ "The build failed. The details are in the server log."
    refute line =~ "publish_failed"
    refute line =~ "tcp recv"
  end

  test "a stored term without the source list is not shown either", %{conn: conn} do
    # As the text stands in a row: a binary reason is stored as given.
    fail!("{:sources_failed, [PhoenixKitSEO.Sitemap.Sources.Static]}")

    line = reason_line(conn)
    assert line =~ "The build failed. The details are in the server log."
    refute line =~ "PhoenixKitSEO"
  end

  test "a switch the build cannot read is logged with why" do
    log =
      capture_log(fn ->
        assert {:error, {:sources_failed, _}} =
                 Generator.generate_all(
                   base_url: @base_url,
                   read_setting: fn _key -> raise "noindex read broke" end
                 )
      end)

    assert log =~ "noindex read broke"
  end

  test "a setting that cannot be saved is logged with why", %{conn: conn} do
    {:ok, view, _html} = live(conn, @path)

    {html, log} =
      with_log(fn ->
        view
        |> element("form[phx-submit='save_exclude_patterns']")
        |> render_submit(%{"patterns" => String.duplicate("a", 1100)})
      end)

    assert html =~ "Failed to update exclude patterns"
    assert log =~ "exclude patterns"
    assert log =~ "should be at most"
    # The changeset's errors only: it also holds the value that was submitted.
    refute log =~ "aaaaaaaaaa"
  end
end
