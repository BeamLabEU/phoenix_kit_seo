defmodule PhoenixKitSEO.Sitemap.Integration.StorageTest.FlakySource do
  @moduledoc false
  # Lists one page; raises while `:persistent_term` says so.
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :storage_flaky

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts) do
    if :persistent_term.get({__MODULE__, :raise}, false), do: raise("source down")

    case :persistent_term.get({__MODULE__, :pages}, ["/flaky-page"]) do
      pages ->
        Enum.map(
          pages,
          &UrlEntry.new(%{loc: Keyword.fetch!(opts, :base_url) <> &1, source: :storage_flaky})
        )
    end
  end
end

defmodule PhoenixKitSEO.Sitemap.Integration.StorageTest do
  @moduledoc """
  The sitemap's master copy in the database and each server's local copy
  (plan `dev_docs/plans/2026-12-22-sitemap-storage.md`, "Tests to write").
  """
  use PhoenixKitSEO.ConnCase, async: false

  import Ecto.Query

  alias Ecto.Adapters.SQL.Sandbox

  alias PhoenixKit.Settings
  alias PhoenixKitSEO.Sitemap.Build
  alias PhoenixKitSEO.Sitemap.Doctor
  alias PhoenixKitSEO.Sitemap.FileStorage
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.Integration.StorageTest.Extra
  alias PhoenixKitSEO.Sitemap.Integration.StorageTest.FlakySource
  alias PhoenixKitSEO.Sitemap.LocalStore
  alias PhoenixKitSEO.Sitemap.SchedulerWorker
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitSEO.Sitemap.Store.Blob
  alias PhoenixKitSEO.Sitemap.Store.Generation
  alias PhoenixKitSEO.Test.Repo

  @base_url "https://storage.example.com"

  setup do
    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", true)
    {:ok, _} = Settings.update_setting("site_url", @base_url)
    {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", false)
    {:ok, _} = Settings.update_boolean_setting("sitemap_router_discovery_enabled", false)

    previous = Application.get_env(:phoenix_kit, :sitemap)
    Application.put_env(:phoenix_kit, :sitemap, sources: [FlakySource])

    dir = Path.join(System.tmp_dir!(), "pk_sitemap_test_#{System.unique_integer([:positive])}")
    LocalStore.reset()

    on_exit(fn ->
      if previous,
        do: Application.put_env(:phoenix_kit, :sitemap, previous),
        else: Application.delete_env(:phoenix_kit, :sitemap)

      :persistent_term.erase({FlakySource, :raise})
      :persistent_term.erase({FlakySource, :pages})
      for server <- [LocalStore, :storage_a, :storage_b], do: LocalStore.reset(server)
      File.rm_rf(dir)
    end)

    %{dir: dir}
  end

  defp build!(opts \\ []) do
    assert {:ok, result} = Generator.generate_all(Keyword.merge([base_url: @base_url], opts))
    result
  end

  defp pages(list), do: :persistent_term.put({FlakySource, :pages}, list)

  defp queries_during(fun) do
    me = self()
    id = "storage-test-#{System.unique_integer()}"

    :telemetry.attach(
      id,
      [:phoenix_kit_seo, :test, :repo, :query],
      fn _event, _measure, meta, _ -> if self() == me, do: send(me, {:query, meta.query}) end,
      nil
    )

    try do
      fun.()
    after
      :telemetry.detach(id)
    end

    collect_queries([])
  end

  defp collect_queries(acc) do
    receive do
      {:query, q} -> collect_queries([q | acc])
    after
      0 -> acc
    end
  end

  test "a build publishes a generation; a server serves it once it has copied it",
       %{conn: conn, dir: dir} do
    result = build!()
    assert result.total_urls == 1
    assert %Generation{status: "published", url_count: 1} = Store.published_generation()
    assert {:ok, index} = FileStorage.load_index()
    assert index =~ "<sitemapindex"
    assert FileStorage.list_module_files() == ["sitemap-storage_flaky"]

    # Nothing copied yet: 503 with Retry-After, not a build on the request.
    before = get(conn, "/sitemap.xml")
    assert before.status == 503
    assert get_resp_header(before, "retry-after") == ["30"]

    assert {:ok, :synced} = LocalStore.sync_now(dir: dir)

    ok = get(build_conn(), "/sitemap.xml")
    assert ok.status == 200
    assert ok.resp_body == index
    assert get_resp_header(ok, "cache-control") == ["public, max-age=3600"]
    [etag] = get_resp_header(ok, "etag")

    chunk = get(build_conn(), "/sitemaps/sitemap-storage_flaky.xml")
    assert chunk.status == 200
    assert chunk.resp_body =~ "#{@base_url}/flaky-page"

    gz =
      build_conn()
      |> put_req_header("accept-encoding", "gzip, deflate")
      |> get("/sitemap.xml")

    assert gz.status == 200
    assert get_resp_header(gz, "content-encoding") == ["gzip"]
    assert :zlib.gunzip(gz.resp_body) == index
    refute get_resp_header(gz, "etag") == [etag]
  end

  test "an unknown file is a 404 and a known one a 200, without a query", %{dir: dir} do
    start_settings_cache!()
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    # Warm the settings cache the enabled check reads.
    get(build_conn(), "/sitemap.xml")

    queries =
      queries_during(fn ->
        assert get(build_conn(), "/sitemaps/sitemap-nothing-here.xml").status == 404
        assert get(build_conn(), "/sitemap.xml").status == 200
        assert get(build_conn(), "/sitemaps/sitemap-storage_flaky.xml").status == 200
      end)

    assert queries == []
  end

  # The serving path reads settings only through the cache (the sitemap switch,
  # the website gate); a running cache is what makes "without a query" true.
  defp start_settings_cache! do
    start_supervised!({PhoenixKit.Cache.Registry, []})
    start_supervised!({PhoenixKit.Cache, name: :settings})
  end

  test "a 304 is answered without touching the file", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    [etag] = get(build_conn(), "/sitemap.xml") |> get_resp_header("etag")

    {:ok, file} = LocalStore.lookup("", "sitemap.xml")
    File.rm!(file.path)

    not_modified =
      build_conn()
      |> put_req_header("if-none-match", "W/" <> etag)
      |> get("/sitemap.xml")

    assert not_modified.status == 304
  end

  test "a file gone from disk answers 503, and the next sync copies it again", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    {:ok, file} = LocalStore.lookup("", "sitemap.xml")
    File.rm!(file.path)

    gone = get(build_conn(), "/sitemap.xml")
    assert gone.status == 503
    assert get_resp_header(gone, "cache-control") == ["no-store"]
    assert get_resp_header(gone, "etag") == []

    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    assert get(build_conn(), "/sitemap.xml").status == 200
  end

  describe "with nothing published" do
    setup do
      Sandbox.mode(Repo, {:shared, self()})

      start_supervised!({Oban, name: Oban, repo: Repo, testing: :manual, queues: [], plugins: []})

      :ok
    end

    test "requests answer 503 without a query, and the server queues one build", %{dir: dir} do
      start_settings_cache!()
      start_supervised!({LocalStore, dir: dir, poll: false})
      # Its first sync found nothing and queued the first build.
      assert {:ok, :empty} = LocalStore.sync()
      get(build_conn(), "/sitemap.xml")

      queries =
        queries_during(fn ->
          for _ <- 1..100 do
            conn = get(build_conn(), "/sitemap.xml")
            assert conn.status == 503
          end
        end)

      assert queries == []
      # Let the server handle the casts.
      assert {:ok, :empty} = LocalStore.sync()

      worker = inspect(SchedulerWorker)
      jobs = Repo.all(from(j in Oban.Job, where: j.worker == ^worker))
      assert length(jobs) == 1
    end

    test "a burst of misses puts one message in the server's mailbox, not one each",
         %{dir: dir} do
      start_settings_cache!()
      pid = start_supervised!({LocalStore, name: :storage_notify, dir: dir, poll: false})
      assert {:ok, :empty} = LocalStore.sync(:storage_notify)
      :sys.suspend(pid)

      for _ <- 1..500, do: LocalStore.notify_missing(:storage_notify)

      assert {:message_queue_len, 1} = Process.info(pid, :message_queue_len)
      :sys.resume(pid)
    end
  end

  test "a build in which a source raises keeps the previous generation" do
    build!()
    published = Store.published_generation()

    :persistent_term.put({FlakySource, :raise}, true)

    assert {:error, {:sources_failed, [FlakySource]}} =
             Generator.generate_all(base_url: @base_url)

    assert Store.published_generation().uuid == published.uuid
    assert %Generation{status: "failed"} = failure = Store.latest_failure()
    assert failure.error =~ "sources_failed"

    assert Repo.aggregate(
             from(f in Store.File, where: f.generation_uuid == ^failure.uuid),
             :count
           ) == 0
  end

  test "zero URLs after a non-empty sitemap is not published, unless asked or noindex" do
    build!()
    published = Store.published_generation()
    pages([])

    assert {:error, :empty_after_non_empty} = Generator.generate_all(base_url: @base_url)
    assert Store.published_generation().uuid == published.uuid

    assert %{total_urls: 0} = build!(allow_empty: true)
    assert Store.published_generation().url_count == 0

    pages(["/flaky-page"])
    build!()
    {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", true)
    assert %{total_urls: 0, reason: :no_index} = build!()
    assert Store.published_generation().url_count == 0
  end

  test "two servers switch generation independently, never mixing, with the same ETag",
       %{dir: dir} do
    build!()
    a = [server: :storage_a, dir: Path.join(dir, "a")]
    b = [server: :storage_b, dir: Path.join(dir, "b")]
    {:ok, :synced} = LocalStore.sync_now(a)
    {:ok, :synced} = LocalStore.sync_now(b)

    {:ok, a_index} = LocalStore.lookup("", "sitemap.xml", :storage_a)
    {:ok, b_index} = LocalStore.lookup("", "sitemap.xml", :storage_b)
    assert a_index.etag == b_index.etag
    refute a_index.path == b_index.path

    pages(["/flaky-page", "/second-page"])
    build!()
    {:ok, :synced} = LocalStore.sync_now(a)

    # A serves the new generation, B still the whole old one.
    {:ok, a_chunk} = LocalStore.lookup("", "sitemaps/sitemap-storage_flaky.xml", :storage_a)
    {:ok, b_chunk} = LocalStore.lookup("", "sitemaps/sitemap-storage_flaky.xml", :storage_b)
    assert File.read!(a_chunk.path) =~ "/second-page"
    refute File.read!(b_chunk.path) =~ "/second-page"
    assert LocalStore.generations(:storage_b) != LocalStore.generations(:storage_a)

    {:ok, :synced} = LocalStore.sync_now(b)
    assert LocalStore.generations(:storage_b) == LocalStore.generations(:storage_a)
    {:ok, b_chunk} = LocalStore.lookup("", "sitemaps/sitemap-storage_flaky.xml", :storage_b)
    assert b_chunk.etag == a_chunk.etag
  end

  test "a name the new generation dropped is served from the previous one for an hour",
       %{dir: dir} do
    Application.put_env(:phoenix_kit, :sitemap,
      sources: [FlakySource, PhoenixKitSEO.Sitemap.Integration.StorageTest.Extra]
    )

    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    assert {:ok, _} = LocalStore.lookup("", "sitemaps/sitemap-storage_extra.xml")

    Application.put_env(:phoenix_kit, :sitemap, sources: [FlakySource])
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)

    refute "sitemap-storage_extra" in FileStorage.list_module_files()
    assert {:ok, old} = LocalStore.lookup("", "sitemaps/sitemap-storage_extra.xml")
    assert File.exists?(old.path)
    assert LocalStore.lookup("", "sitemaps/sitemap-never-was.xml") == :not_found
  end

  test "a noindex build serves none of the previous files", %{dir: dir} do
    Application.put_env(:phoenix_kit, :sitemap,
      sources: [FlakySource, PhoenixKitSEO.Sitemap.Integration.StorageTest.Extra]
    )

    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    assert {:ok, _} = LocalStore.lookup("", "sitemaps/sitemap-storage_extra.xml")

    {:ok, _} = Settings.update_boolean_setting("crawlers_no_index", true)
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)

    assert LocalStore.lookup("", "sitemaps/sitemap-storage_extra.xml") == :not_found
    assert LocalStore.lookup("", "sitemaps/sitemap-storage_flaky.xml") == :not_found
  end

  test "an emptied gzip copy is written again by the next sync", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    {:ok, file} = LocalStore.lookup("", "sitemap.xml")
    File.write!(file.gz_path, "")

    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    {:ok, file} = LocalStore.lookup("", "sitemap.xml")
    assert File.stat!(file.gz_path).size > 0
    assert :zlib.gunzip(File.read!(file.gz_path)) == File.read!(file.path)
  end

  test "a sync that fails keeps the copy already on disk", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    %{"" => generation} = LocalStore.generations()
    LocalStore.reset()

    # The next copy fails before writing anything: the generation's file rows are gone.
    Repo.delete_all(
      from(f in PhoenixKitSEO.Sitemap.Store.File, where: f.generation_uuid == ^generation)
    )

    assert {:error, _} = LocalStore.sync_now(dir: dir)
    assert File.dir?(Path.join(dir, to_string(generation)))
  end

  test "a sync into a given directory removes only generation directories", %{dir: dir} do
    File.mkdir_p!(Path.join(dir, "notes"))
    # 16 bytes: `Ecto.UUID.cast/1` takes it for a raw UUID.
    File.mkdir_p!(Path.join(dir, "my_backup_folder"))
    # A file, not a directory, even under a generation-shaped name.
    File.write!(Path.join(dir, "123e4567-e89b-12d3-a456-426614174000"), "mine too")
    File.write!(Path.join(dir, "keep.txt"), "mine")
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    build!()
    pages(["/another"])
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)

    assert File.read!(Path.join(dir, "keep.txt")) == "mine"
    assert File.dir?(Path.join(dir, "notes"))
    assert File.dir?(Path.join(dir, "my_backup_folder"))
    assert File.exists?(Path.join(dir, "123e4567-e89b-12d3-a456-426614174000"))
  end

  test "an unchanged file is carried forward: same blob, no new body" do
    build!()
    first = Store.published_generation()
    blobs = Repo.aggregate(Blob, :count)

    build!()
    second = Store.published_generation()
    refute second.uuid == first.uuid

    hashes = fn generation ->
      generation.uuid |> Store.list_files("") |> Map.new(&{&1.name, &1.content_hash})
    end

    # The chunk file has no time in it, so it is the same blob.
    assert hashes.(first)["sitemaps/sitemap-storage_flaky.xml"] ==
             hashes.(second)["sitemaps/sitemap-storage_flaky.xml"]

    assert Repo.aggregate(Blob, :count) <= blobs + 1
  end

  test "failing a generation that is already published changes nothing" do
    %{generation: generation} = build!()
    :ok = Store.fail_generation(generation, :late_error)

    assert Store.published_generation().status == "published"
    assert {:ok, _} = FileStorage.load_index()
  end

  test "the stat readers answer from the published generation" do
    assert FileStorage.get_file_stat() == :error
    build!()

    assert {:ok, {{_, _, _}, {_, _, _}}, size} = FileStorage.get_file_stat()
    assert size > 0
    assert {:ok, _, _} = FileStorage.get_module_stat("sitemap-storage_flaky")
    assert FileStorage.get_module_stat("sitemap-nothing") == :error
  end

  test "If-None-Match: a quoted tag holding a comma or a star is not a match", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    [etag] = get(build_conn(), "/sitemap.xml") |> get_resp_header("etag")

    other =
      build_conn()
      |> put_req_header("if-none-match", ~s("a,*,b"))
      |> get("/sitemap.xml")

    assert other.status == 200

    listed =
      build_conn()
      |> put_req_header("if-none-match", ~s("x", W/#{etag}))
      |> get("/sitemap.xml")

    assert listed.status == 304

    star = build_conn() |> put_req_header("if-none-match", "*") |> get("/sitemap.xml")
    assert star.status == 304
  end

  test "?format=html serves the view the build stored, without building one", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)
    {:ok, stored} = Store.read_published("", "sitemap-grouped.html")

    # A request that built the view itself would walk the sources, and fail here.
    :persistent_term.put({FlakySource, :raise}, true)

    for _ <- 1..2 do
      conn = get(build_conn(), "/sitemap.xml?format=html&style=table")
      assert conn.status == 200
      assert conn.resp_body =~ "/flaky-page"
      assert conn.resp_body == stored
    end
  end

  test "doctor reads the published generation and a failed build after it" do
    assert Doctor.published("public", Repo) == :none
    build!()

    assert {:published, %{url_count: 1, failed: nil, partial: []}} =
             Doctor.published("public", Repo)

    :persistent_term.put({FlakySource, :raise}, true)
    {:error, _} = Generator.generate_all(base_url: @base_url)

    assert {:published, %{failed: failed}} = Doctor.published("public", Repo)
    assert failed =~ "sources_failed"
    assert [{:info, _}, {:warn, warning}] = Doctor.findings("public", Repo)
    assert warning =~ "not published"
  end

  test "doctor does not judge the generation of a module that is switched off" do
    assert Doctor.state("public", Repo) == :none

    {:ok, _} = Settings.update_boolean_setting("sitemap_enabled", false)
    assert Doctor.state("public", Repo) == :module_off

    assert [{:info, note}] = Doctor.describe(:module_off, DateTime.utc_now())
    assert note =~ "404"
  end

  describe "H1: the first build after the upgrade, with a source that raises" do
    setup do
      Application.put_env(:phoenix_kit, :sitemap, sources: [FlakySource, Extra])
      :persistent_term.put({FlakySource, :raise}, true)
      :ok
    end

    test "is published without that source, and the admin page and the doctor say so",
         %{dir: dir} do
      assert Store.published_generation() == nil
      assert {:ok, %{generation: generation}} = Generator.generate_all(base_url: @base_url)

      assert %Generation{uuid: ^generation, metadata: %{"failures" => [failure]}} =
               Store.published_generation()

      assert failure["source"] =~ "FlakySource"
      assert Store.published_failures() == [failure["source"]]

      {:ok, :synced} = LocalStore.sync_now(dir: dir)
      conn = get(build_conn(), "/sitemaps/sitemap-storage_extra.xml")
      assert conn.status == 200
      assert conn.resp_body =~ "/extra"

      assert Enum.any?(Doctor.findings("public", Repo), fn {level, text} ->
               level == :warn and text =~ "without the sources that failed"
             end)
    end

    test "a later build that still fails keeps the partial one; a good one replaces it" do
      {:ok, %{generation: first}} = Generator.generate_all(base_url: @base_url)

      assert {:error, {:sources_failed, [FlakySource]}} =
               Generator.generate_all(base_url: @base_url)

      assert Store.published_generation().uuid == first

      :persistent_term.put({FlakySource, :raise}, false)
      {:ok, %{generation: full}} = Generator.generate_all(base_url: @base_url)
      assert %Generation{uuid: ^full, metadata: metadata} = Store.published_generation()
      refute Map.has_key?(metadata, "failures")
      assert Store.published_failures() == []
    end

    test "a partial build is not published once another one is (under the publish lock)" do
      {:ok, generation} = Store.start_generation()
      {:ok, _meta} = Store.put_file(generation, "", "sitemap.xml", "<urlset/>", 0)
      {:ok, :published} = Store.publish(generation, [""], %{url_count: 0, file_count: 1})

      {:ok, later} = Store.start_generation()

      assert {:error, :already_published} =
               Store.publish(later, [""], %{url_count: 1}, first_only: true)

      assert Store.published_generation().uuid == generation
    end
  end

  test "a name written twice in one build keeps the last write" do
    {:ok, build} = Build.start()
    Build.put(build, "", "sitemap.xml", "<first/>", 1)
    Build.put(build, "", "sitemap.xml", "<second/>", 2)

    assert [%{name: "sitemap.xml", url_count: 2}] = Store.list_files(build.generation, "")
    assert [%{url_count: 2}] = Build.files(build)
    Build.stop(build)
  end

  test "gzip refused with any spelling of q=0 is not sent gzipped", %{dir: dir} do
    build!()
    {:ok, :synced} = LocalStore.sync_now(dir: dir)

    for refusal <- ["gzip;q=0", "gzip; q=0.00", "gzip;q=0.000"] do
      conn =
        build_conn()
        |> put_req_header("accept-encoding", refusal)
        |> get("/sitemap.xml")

      assert conn.status == 200
      assert get_resp_header(conn, "content-encoding") == []
    end
  end

  test "the stylesheet link carries the stylesheet's hash, not a timestamp" do
    build!()
    {:ok, chunk} = FileStorage.load_module("sitemap-storage_flaky")
    assert chunk =~ ~r|/assets/sitemap/[a-z]+\?v=[0-9a-f]{12}"|
    refute chunk =~ ~r|\?v=\d{9,}"|
  end

  test "the build job writes the files in the admin's display settings" do
    {:ok, _} = Settings.update_setting("sitemap_html_style", "minimal")
    {:ok, _} = Settings.update_boolean_setting("sitemap_html_enabled", true)

    assert :ok =
             SchedulerWorker.perform(%Oban.Job{args: %{"manual" => true, "scheduled" => false}})

    {:ok, chunk} = FileStorage.load_module("sitemap-storage_flaky")
    assert chunk =~ "/assets/sitemap/minimal?v="

    {:ok, _} = Settings.update_boolean_setting("sitemap_html_enabled", false)
    pages(["/flaky-page", "/second-page"])

    assert :ok =
             SchedulerWorker.perform(%Oban.Job{args: %{"manual" => true, "scheduled" => false}})

    {:ok, chunk} = FileStorage.load_module("sitemap-storage_flaky")
    assert chunk =~ "/second-page"
    refute chunk =~ "xml-stylesheet"
  end

  test "a failed build cleans up too, so failing builds do not pile up" do
    # With nothing published a failing first build is published (H1).
    build!()
    :persistent_term.put({FlakySource, :raise}, true)
    assert {:error, _} = Generator.generate_all(base_url: @base_url)
    old = Store.latest_failure()

    long_ago =
      NaiveDateTime.utc_now()
      |> NaiveDateTime.add(-8 * 24 * 3600)
      |> NaiveDateTime.truncate(:second)

    Repo.update_all(from(g in Generation, where: g.uuid == ^old.uuid),
      set: [started_at: long_ago]
    )

    assert {:error, _} = Generator.generate_all(base_url: @base_url)

    refute Repo.get(Generation, old.uuid), "a failed generation is kept for a week"
    assert Store.latest_failure()
  end

  test "old generations are cleaned up; the published one never is" do
    build!()
    old = Store.published_generation()
    build!()
    current = Store.published_generation()

    assert Repo.get(Generation, old.uuid).status == "superseded"
    Store.collect_garbage()
    assert Repo.get(Generation, old.uuid), "kept for two hours"

    long_ago =
      NaiveDateTime.utc_now() |> NaiveDateTime.add(-3 * 3600) |> NaiveDateTime.truncate(:second)

    Repo.update_all(from(g in Generation, where: g.uuid == ^old.uuid),
      set: [superseded_at: long_ago]
    )

    Repo.update_all(Blob, set: [touched_at: long_ago])
    Store.collect_garbage()

    refute Repo.get(Generation, old.uuid)
    assert Repo.get(Generation, current.uuid)
    assert {:ok, _} = FileStorage.load_index()
  end
end

defmodule PhoenixKitSEO.Sitemap.Integration.StorageTest.Extra do
  @moduledoc false
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :storage_extra

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts),
    do: [
      UrlEntry.new(%{loc: Keyword.fetch!(opts, :base_url) <> "/extra", source: :storage_extra})
    ]
end
