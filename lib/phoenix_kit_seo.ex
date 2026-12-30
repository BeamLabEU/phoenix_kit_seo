defmodule PhoenixKitSEO do
  @moduledoc """
  SEO for PhoenixKit: the sitemap, moved out of core.

  The sitemap is built by an Oban job into the database (generations, blobs, files
  and a published pointer per host) and every server serves its own local copy of
  the published generation. IndexNow tells search engines which URLs changed after
  each build. The admin page is Settings → Sitemap, as before.

  ## What carries over from core's sitemap

  Nothing on a site needs to change when this package is added:

  - **The module key, permission key and settings** are core's: `"sitemap"` and the
    `sitemap_*` settings. A site's configuration, its on/off switch and the roles that
    may open the page carry over as they are.
  - **The paths** (`/sitemap.xml`, `/sitemap.html`, `/sitemaps/:filename`, the
    stylesheets) are still declared by core's `phoenix_kit_routes()`; with this package
    installed, core dispatches them to `PhoenixKitSEO.Sitemap.Web.Controller`.
  - **Sources**: every module that implements core's
    `PhoenixKit.Modules.Sitemap.Sources.Source` (Entities, a host's own sources) and
    lists it in `sitemap_sources/0` or `config :phoenix_kit, sitemap: [sources: ...]`
    is read as before. The source contract, `UrlEntry`, `RouteResolver` and
    `LocalePath` stay in core.
  - **Jobs**: core's `PhoenixKit.Modules.Sitemap.SchedulerWorker` jobs (queued before
    the upgrade, and the ones Publishing queues after a post goes live) are forwarded
    here by core.

  Core needs to know it is here to step aside: its sitemap module leaves the module
  registry, so its scheduler and settings page do not run beside these. That part is
  in core (see "Requirements" in the README).

  ## Tables

  Four tables, `phoenix_kit_sitemap_generations`, `_blobs`, `_files` and
  `_published`, from this package's own migration chain (`PhoenixKitSEO.Migrations`,
  returned by `migration_module/0`): `mix phoenix_kit.update` creates them.

  ## Hooks core calls

  Plain functions, read by core only when this package is loaded:
  `sitemap_controller/0`, `sitemap_rebuild/0`, `sitemap_perform/1` and
  `sitemap_doctor_findings/1`.
  """

  use PhoenixKit.Module
  use Gettext, backend: PhoenixKitSEO.Gettext

  require Logger

  alias PhoenixKit.Dashboard.Tab
  alias PhoenixKitSEO.Sitemap
  alias PhoenixKitSEO.Sitemap.Doctor
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.LocalStore
  alias PhoenixKitSEO.Sitemap.SchedulerWorker

  @version Mix.Project.config()[:version]

  # ── PhoenixKit.Module ───────────────────────────────────────────────

  @impl PhoenixKit.Module
  @doc "`\"sitemap\"`, core's sitemap key, so the switch and permissions carry over."
  def module_key, do: "sitemap"

  @impl PhoenixKit.Module
  # The package's name. The key above stays core's "sitemap", so stored module
  # switches and permissions carry over.
  def module_name, do: "SEO"

  @impl PhoenixKit.Module
  def version, do: @version

  @impl PhoenixKit.Module
  def enabled?, do: Sitemap.enabled?()

  @impl PhoenixKit.Module
  def enable_system, do: Sitemap.enable_system()

  @impl PhoenixKit.Module
  def disable_system, do: Sitemap.disable_system()

  @impl PhoenixKit.Module
  def get_config, do: Sitemap.get_config()

  @impl PhoenixKit.Module
  def migration_module, do: PhoenixKitSEO.Migrations

  @impl PhoenixKit.Module
  def css_sources, do: [:phoenix_kit_seo]

  @impl PhoenixKit.Module
  def children do
    # LocalStore keeps this server's copy of the published sitemap on local disk;
    # every sitemap request is served from it.
    #
    # The schedule waits for Oban: the host starts PhoenixKit.Supervisor before
    # Oban, so calling ensure_scheduled/0 right away raised on boot whenever
    # scheduled regeneration was enabled.
    [
      LocalStore,
      Supervisor.child_spec({Task, fn -> SchedulerWorker.ensure_scheduled_on_boot() end},
        id: :phoenix_kit_seo_schedule_on_boot
      )
    ]
  end

  @impl PhoenixKit.Module
  def permission_metadata do
    %{
      key: "sitemap",
      label: "SEO",
      icon: "hero-map",
      description: "XML sitemap generation and search engine indexing",
      gettext_backend: PhoenixKitSEO.Gettext,
      gettext_domain: "default"
    }
  end

  @impl PhoenixKit.Module
  def settings_tabs do
    [
      Tab.new!(
        id: :admin_settings_sitemap,
        label: gettext_noop("Sitemap"),
        icon: "hero-map",
        path: "sitemap",
        priority: 931,
        level: :admin,
        parent: :admin_settings,
        permission: "sitemap",
        gettext_backend: PhoenixKitSEO.Gettext,
        gettext_domain: "default",
        live_view: {PhoenixKitSEO.Sitemap.Web.Settings, :index},
        # What the Settings overview shows and finds for this page
        # (`PhoenixKit.Dashboard.SettingsCatalog`).
        metadata: %{
          description: "Configure sitemap generation and scheduling",
          keywords: "seo xml search engine",
          search: [
            %{
              label: "Sources",
              tab: "sources",
              items: ["Router Discovery", "Module Sitemaps", "Static Pages"]
            },
            %{
              label: "Configuration",
              tab: "configuration",
              items: ["Browser Display Styling", "Scheduled Generation", "IndexNow"]
            },
            %{label: "Quick Actions", tab: "actions"},
            %{label: "Advanced", tab: "advanced", items: ["Custom URLs"]}
          ]
        }
      )
    ]
  end

  @doc false
  # The msgids the module's labels are rendered with, so extraction sees them.
  def translatable_labels do
    [
      gettext_noop("Sitemap"),
      gettext_noop("SEO"),
      gettext_noop("XML sitemap generation and search engine indexing"),
      # The Settings overview's description and search entries (`settings_tabs/0`):
      # pinned here so a rewording of the page does not leave them untranslated.
      gettext_noop("Configure sitemap generation and scheduling"),
      gettext_noop("Sources"),
      gettext_noop("Router Discovery"),
      gettext_noop("Module Sitemaps"),
      gettext_noop("Static Pages"),
      gettext_noop("Configuration"),
      gettext_noop("Browser Display Styling"),
      gettext_noop("Scheduled Generation"),
      gettext_noop("IndexNow"),
      gettext_noop("Quick Actions"),
      gettext_noop("Advanced"),
      gettext_noop("Custom URLs")
    ]
  end

  # ── Hooks core calls when this package is installed ─────────────────

  @doc """
  The controller core's router dispatches the sitemap paths to.
  """
  @spec sitemap_controller() :: module()
  def sitemap_controller, do: PhoenixKitSEO.Sitemap.Web.Controller

  @doc """
  Queues a rebuild. Core's `Sitemap.Generator.invalidate_and_regenerate/0` (called when
  the Crawlers noindex switches change) forwards here.
  """
  @spec sitemap_rebuild() :: :ok | {:error, term()}
  def sitemap_rebuild do
    # `SchedulerWorker` logs a refused insert; the reason goes back to core, whose
    # spec for `invalidate_and_regenerate/0` allows it.
    case Generator.invalidate_and_regenerate() do
      {:error, _} = error -> error
      _ -> :ok
    end
  rescue
    # Oban not running (a host without it, a script): the next scheduled build
    # picks the change up.
    error ->
      Logger.warning("[Sitemap] rebuild not queued: #{Exception.message(error)}")
      :ok
  catch
    # A pool that exits rather than raises, as the rescue above.
    :exit, reason ->
      Logger.warning("[Sitemap] rebuild not queued: #{inspect(reason)}")
      :ok
  end

  @doc """
  Runs a job of core's `Sitemap.SchedulerWorker`: one queued before the upgrade, or
  one Publishing queued after a post went live (`%{manual: true, source: ...}`).
  Core's worker forwards here, so the build is this package's.
  """
  @spec sitemap_perform(Oban.Job.t()) :: term()
  def sitemap_perform(%Oban.Job{} = job), do: SchedulerWorker.perform(job)

  @doc """
  What `mix phoenix_kit.doctor` adds to its "Sitemap Discoverability" check: the
  published generation and the last build's failures, read with plain SQL in
  `prefix`.
  """
  @spec sitemap_doctor_findings(String.t()) :: [{:info | :warn, String.t()}]
  def sitemap_doctor_findings(prefix), do: Doctor.findings(prefix)
end
