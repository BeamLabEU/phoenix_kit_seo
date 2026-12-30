defmodule PhoenixKitSEO.Sitemap.Web.Settings do
  @moduledoc """
  LiveView for sitemap configuration and management.

  Provides admin interface for:
  - Enabling/disabling sitemap module
  - Per-module sitemap cards with stats and regeneration
  - Auth pages configuration (login excluded, registration toggle)
  - Publishing split by group toggle
  - XSL styling configuration
  - Scheduled generation
  """

  use PhoenixKitWeb, :live_view
  use Gettext, backend: PhoenixKitSEO.Gettext

  require Logger

  alias PhoenixKit.PubSub.Manager, as: PubSubManager
  alias PhoenixKit.Settings
  alias PhoenixKit.Utils.Date, as: UtilsDate
  alias PhoenixKit.Utils.Json
  alias PhoenixKit.Utils.Routes
  alias PhoenixKitSEO.Sitemap
  alias PhoenixKitSEO.Sitemap.Cache
  alias PhoenixKitSEO.Sitemap.FileStorage
  alias PhoenixKitSEO.Sitemap.Generator
  alias PhoenixKitSEO.Sitemap.IndexNow
  alias PhoenixKitSEO.Sitemap.SchedulerWorker
  alias PhoenixKitSEO.Sitemap.Sources.RouterDiscovery
  alias PhoenixKitSEO.Sitemap.Sources.Runner
  alias PhoenixKitSEO.Sitemap.Sources.Static
  alias PhoenixKitSEO.Sitemap.Store
  alias PhoenixKitWeb.Actor
  alias PhoenixKitWeb.Live.Settings.UrlTabs

  # The sources with a switch of their own on the page (`sitemap_include_<source>`).
  @source_switches ~w(static blogs entities shop)
  # The display styles the page offers.
  @xsl_styles ~w(table minimal)
  @max_interval_hours 8760
  @preview_max_bytes 200_000

  @impl true
  def mount(params, _session, socket) do
    if connected?(socket) do
      PubSubManager.subscribe(Sitemap.updates_topic())
      PubSubManager.subscribe(Sitemap.settings_topic())
    end

    locale = params["locale"] || Routes.get_default_admin_locale()
    site_url = Settings.get_setting("site_url", "")
    config = Sitemap.get_config()
    sitemap_version = get_sitemap_version(config)
    module_stats = Sitemap.get_module_stats()
    module_files = FileStorage.list_module_files()

    socket =
      socket
      |> assign(:page_title, gettext("Sitemap"))
      |> assign(:page_section, gettext("Settings"))
      |> assign(:page_section_path, Routes.path("/admin/settings", locale: locale))
      |> assign(:page_crumbs, [])
      |> assign(:page_subtitle, gettext("Configure sitemap generation and scheduling"))
      |> assign(:current_locale, locale)
      |> assign(:current_path, Routes.path("/admin/settings/sitemap", locale: locale))
      |> assign(:config, config)
      |> assign(:site_url, site_url)
      |> assign(:generating, false)
      |> assign(:preview_mode, nil)
      |> assign(:preview_content, nil)
      |> assign(:show_preview, false)
      |> assign(:sitemap_version, sitemap_version)
      |> assign(:module_stats, module_stats)
      |> assign(:module_files, module_files)
      |> assign_index_published()
      |> assign_build_state()
      |> assign(:include_registration, Sitemap.include_registration?())
      |> assign(:publishing_split_by_group, Sitemap.publishing_split_by_group?())
      |> assign(:module_enabled, get_module_enabled_status())
      |> assign(:exclude_patterns_text, exclude_patterns_text())
      |> assign(:exclude_patterns_defaults_text, exclude_patterns_defaults_text())
      |> assign(:exclude_patterns_error, nil)
      |> assign(:protected_pipelines_text, protected_pipelines_text())
      |> assign(:protected_pipelines_defaults_text, protected_pipelines_defaults_text())
      |> assign(:protected_pipelines_error, nil)
      |> assign(:custom_urls_text, custom_urls_text())
      |> assign(:custom_urls_error, nil)
      |> assign(:static_routes_text, static_routes_text())
      |> assign(:static_routes_error, nil)
      |> assign(:extension_sources, build_extension_sources(Generator.get_sources()))
      |> assign_indexnow()

    {:ok, socket}
  end

  # The tab lives in the URL (`?tab=configuration`); see `UrlTabs`.
  @impl true
  def handle_params(params, _url, socket) do
    {:noreply, assign(socket, :active_tab, UrlTabs.active(params, tabs()))}
  end

  defp tabs do
    [
      %{id: "sources", label: gettext("Sources"), icon: "hero-circle-stack"},
      %{id: "configuration", label: gettext("Configuration"), icon: "hero-cog-6-tooth"},
      %{id: "actions", label: gettext("Quick Actions"), icon: "hero-bolt"},
      %{id: "advanced", label: gettext("Advanced"), icon: "hero-wrench-screwdriver"}
    ]
  end

  @impl true
  def handle_event("toggle_sitemap", _params, socket) do
    new_enabled = !socket.assigns.config.enabled

    result =
      if new_enabled do
        Sitemap.enable_system(settings_opts(socket))
      else
        Sitemap.disable_system(settings_opts(socket))
      end

    case result do
      {:ok, _} ->
        config = Sitemap.get_config()

        message =
          if new_enabled, do: gettext("Sitemap enabled"), else: gettext("Sitemap disabled")

        new_version = UtilsDate.utc_now() |> DateTime.to_unix()
        broadcast_settings_change(:sitemap_toggled, %{enabled: new_enabled, version: new_version})

        # What was published before it was turned off may be old by now.
        if new_enabled, do: Generator.invalidate_cache()

        {:noreply,
         socket
         |> assign(:config, config)
         |> assign(:sitemap_version, new_version)
         |> put_flash(:info, message)}

      {:error, reason} ->
        log_failure("the sitemap status", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update sitemap status"))}
    end
  end

  # Router Discovery toggle = mode switch (flat vs index)
  @impl true
  def handle_event("toggle_source", %{"source" => "router_discovery"}, socket) do
    key = "sitemap_router_discovery_enabled"
    # The default the page shows (on): an unset switch read as off turned the
    # first click into "on" again.
    current = Sitemap.router_discovery_enabled?()
    new_value = !current

    case Settings.update_boolean_setting(key, new_value, settings_opts(socket)) do
      {:ok, _} ->
        Generator.invalidate_cache()

        config = Sitemap.get_config()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()

        broadcast_settings_change(:source_changed, %{
          source: "router_discovery",
          version: new_version
        })

        module_stats = if new_value, do: [], else: Sitemap.get_module_stats()
        module_files = if new_value, do: [], else: FileStorage.list_module_files()

        message =
          if new_value,
            do: gettext("Router Discovery enabled — flat sitemap mode active"),
            else: gettext("Router Discovery disabled — per-module sitemap mode")

        {:noreply,
         socket
         |> assign(:config, config)
         |> assign(:sitemap_version, new_version)
         |> assign(:module_stats, module_stats)
         |> assign(:module_files, module_files)
         |> put_flash(:info, message)}

      {:error, reason} ->
        log_failure("a source switch", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update source setting"))}
    end
  end

  @impl true
  def handle_event("toggle_source", %{"source" => source}, socket)
      when source in @source_switches do
    key = "sitemap_include_#{source}"
    current = Settings.get_boolean_setting(key, true)

    case Settings.update_boolean_setting(key, !current, settings_opts(socket)) do
      {:ok, _} ->
        Generator.invalidate_cache()
        config = Sitemap.get_config()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()
        broadcast_settings_change(:source_changed, %{source: source, version: new_version})

        {:noreply,
         socket
         |> assign(:config, config)
         |> assign(:sitemap_version, new_version)}

      {:error, reason} ->
        log_failure("a source switch", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update source setting"))}
    end
  end

  # A source the page has no switch for: no setting is written.
  def handle_event("toggle_source", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Unknown setting"))}
  end

  @impl true
  def handle_event("toggle_registration", _params, socket) do
    new_value = !socket.assigns.include_registration

    case Settings.update_boolean_setting(
           "sitemap_include_registration",
           new_value,
           settings_opts(socket)
         ) do
      {:ok, _} ->
        Generator.invalidate_cache()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()

        {:noreply,
         socket
         |> assign(:include_registration, new_value)
         |> assign(:sitemap_version, new_version)
         |> put_flash(
           :info,
           if(new_value,
             do: gettext("Registration page included"),
             else: gettext("Registration page excluded")
           )
         )}

      {:error, reason} ->
        log_failure("the registration switch", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update registration setting"))}
    end
  end

  @impl true
  def handle_event("toggle_publishing_split", _params, socket) do
    new_value = !socket.assigns.publishing_split_by_group

    case Settings.update_boolean_setting(
           "sitemap_publishing_split_by_group",
           new_value,
           settings_opts(socket)
         ) do
      {:ok, _} ->
        Generator.invalidate_cache()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()

        {:noreply,
         socket
         |> assign(:publishing_split_by_group, new_value)
         |> assign(:sitemap_version, new_version)
         |> put_flash(
           :info,
           if(new_value,
             do: gettext("Publishing split by blog"),
             else: gettext("Publishing combined into one file")
           )
         )}

      {:error, reason} ->
        log_failure("the publishing split", reason)

        {:noreply,
         put_flash(socket, :error, gettext("Failed to update publishing split setting"))}
    end
  end

  @impl true
  def handle_event("toggle_html", _params, socket) do
    current = socket.assigns.config.html_enabled

    case Settings.update_boolean_setting("sitemap_html_enabled", !current, settings_opts(socket)) do
      {:ok, _} ->
        Generator.invalidate_cache()
        config = Sitemap.get_config()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()
        broadcast_settings_change(:html_changed, %{enabled: !current, version: new_version})

        {:noreply,
         socket
         |> assign(:config, config)
         |> assign(:sitemap_version, new_version)}

      {:error, reason} ->
        log_failure("the HTML sitemap switch", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update HTML sitemap setting"))}
    end
  end

  @impl true
  def handle_event("toggle_indexnow", _params, socket) do
    # Read again: the Modules page switches the sitemap without telling this page.
    socket = assign(socket, :config, Sitemap.get_config())
    opts = settings_opts(socket)
    turn_on = !socket.assigns.indexnow_enabled

    result = if turn_on, do: IndexNow.enable(opts), else: IndexNow.disable(opts)

    case result do
      {:ok, _} ->
        message =
          cond do
            not turn_on ->
              gettext("IndexNow submissions disabled")

            socket.assigns.config.enabled ->
              gettext("IndexNow submissions enabled")

            true ->
              gettext(
                "IndexNow submissions enabled. Nothing is sent until the sitemap is switched on."
              )
          end

        {:noreply, socket |> assign_indexnow() |> put_flash(:info, message)}

      {:error, reason} ->
        log_failure("the IndexNow switch", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update the IndexNow setting"))}
    end
  end

  @impl true
  def handle_event("rotate_indexnow_key", _params, socket) do
    case IndexNow.rotate_key(settings_opts(socket)) do
      {:ok, _} ->
        {:noreply,
         socket |> assign_indexnow() |> put_flash(:info, gettext("A new IndexNow key is in use"))}

      {:error, reason} ->
        log_failure("a new IndexNow key", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update the IndexNow setting"))}
    end
  end

  @impl true
  def handle_event("toggle_schedule", _params, socket) do
    current = socket.assigns.config.schedule_enabled

    case Settings.update_boolean_setting(
           "sitemap_schedule_enabled",
           !current,
           settings_opts(socket)
         ) do
      {:ok, _} ->
        if current do
          SchedulerWorker.cancel_scheduled()
        else
          SchedulerWorker.schedule()
        end

        config = Sitemap.get_config()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()
        broadcast_settings_change(:schedule_changed, %{enabled: !current, version: new_version})

        {:noreply,
         socket
         |> assign(:config, config)
         |> assign(:sitemap_version, new_version)}

      {:error, reason} ->
        log_failure("the schedule switch", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update schedule setting"))}
    end
  end

  @impl true
  def handle_event("update_style", %{"style" => style}, socket) when style in @xsl_styles do
    case Settings.update_setting("sitemap_html_style", style, settings_opts(socket)) do
      {:ok, _} ->
        Generator.invalidate_cache()
        config = Sitemap.get_config()
        new_version = UtilsDate.utc_now() |> DateTime.to_unix()
        broadcast_settings_change(:style_changed, %{style: style, version: new_version})

        {:noreply,
         socket
         |> assign(:config, config)
         |> assign(:sitemap_version, new_version)
         |> put_flash(:info, gettext("Style updated. Sitemap will use new style on next load."))}

      {:error, reason} ->
        log_failure("the style", reason)
        {:noreply, put_flash(socket, :error, gettext("Failed to update style"))}
    end
  end

  def handle_event("update_style", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Failed to update style"))}
  end

  # Whole hours, at most a year: a value the select does not offer (a crafted
  # event, "6abc") was stored as typed, and a huge one scheduled the next build
  # past what a timestamp holds.
  @impl true
  def handle_event("update_interval", %{"interval" => interval_str}, socket)
      when is_binary(interval_str) do
    case Integer.parse(interval_str) do
      {interval, ""} when interval in 1..@max_interval_hours ->
        case Settings.update_setting(
               "sitemap_schedule_interval_hours",
               Integer.to_string(interval),
               settings_opts(socket)
             ) do
          {:ok, _} ->
            # The waiting job was scheduled with the old interval: a site moved
            # from weekly to hourly waited up to a week for its next build.
            socket = reschedule(socket)
            config = Sitemap.get_config()
            new_version = UtilsDate.utc_now() |> DateTime.to_unix()

            broadcast_settings_change(:interval_changed, %{
              interval: interval,
              version: new_version
            })

            {:noreply,
             socket
             |> assign(:config, config)
             |> assign(:sitemap_version, new_version)}

          {:error, reason} ->
            log_failure("the interval", reason)
            {:noreply, put_flash(socket, :error, gettext("Failed to update interval"))}
        end

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Invalid interval value"))}
    end
  end

  def handle_event("update_interval", _params, socket) do
    {:noreply, put_flash(socket, :error, gettext("Invalid interval value"))}
  end

  @impl true
  # A second click before the page shows the first build running queues nothing.
  def handle_event("regenerate", _params, %{assigns: %{generating: true}} = socket) do
    {:noreply, socket}
  end

  # The buttons are disabled while the sitemap is off; a page opened before it was
  # switched off still sends the event, and the job would skip the build unseen. The
  # switch is read again: the Modules page writes it without telling this page.
  def handle_event("regenerate", _params, socket) do
    socket = assign(socket, :config, Sitemap.get_config())

    if socket.assigns.config.enabled do
      queue_regeneration(socket)
    else
      {:noreply,
       put_flash(socket, :error, gettext("Switch the sitemap on before regenerating it"))}
    end
  end

  @impl true
  def handle_event("preview", %{"type" => _type}, socket) do
    # The published index, as crawlers get it. Building one here would publish
    # it too, from a LiveView process.
    content =
      case FileStorage.load_index() do
        {:ok, xml} -> preview_text(xml)
        :error -> gettext("No sitemap has been published yet")
      end

    {:noreply,
     socket
     |> assign(:preview_mode, "xml")
     |> assign(:preview_content, content)
     |> assign(:show_preview, true)}
  end

  @impl true
  def handle_event("close_preview", _params, socket) do
    {:noreply,
     socket
     |> assign(:show_preview, false)
     |> assign(:preview_mode, nil)
     |> assign(:preview_content, nil)}
  end

  @impl true
  def handle_event("save_exclude_patterns", %{"patterns" => text}, socket)
      when is_binary(text) do
    patterns = parse_lines(text)

    case RouterDiscovery.invalid_patterns(patterns) do
      [] ->
        case Settings.update_setting(
               "sitemap_router_discovery_exclude_patterns",
               JSON.encode!(patterns),
               settings_opts(socket)
             ) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:exclude_patterns_text, Enum.join(patterns, "\n"))
             |> assign(:exclude_patterns_error, nil)
             |> bump_and_broadcast("router_discovery_exclude_patterns")
             |> put_flash(:info, gettext("Exclude patterns updated"))}

          {:error, reason} ->
            log_failure("the exclude patterns", reason)
            {:noreply, put_flash(socket, :error, gettext("Failed to update exclude patterns"))}
        end

      invalid ->
        {:noreply,
         socket
         |> assign(:exclude_patterns_text, text)
         |> assign(
           :exclude_patterns_error,
           gettext("Invalid regex pattern(s), not saved: %{patterns}",
             patterns: Enum.join(invalid, ", ")
           )
         )}
    end
  end

  @impl true
  def handle_event("save_protected_pipelines", %{"pipelines" => text}, socket)
      when is_binary(text) do
    names = parse_lines(text)

    case invalid_pipeline_names(names) do
      [] ->
        case Settings.update_setting(
               "sitemap_protected_pipelines",
               JSON.encode!(names),
               settings_opts(socket)
             ) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:protected_pipelines_text, Enum.join(names, "\n"))
             |> assign(:protected_pipelines_error, nil)
             |> bump_and_broadcast("protected_pipelines")
             |> put_flash(:info, gettext("Protected pipelines updated"))}

          {:error, reason} ->
            log_failure("the protected pipelines", reason)
            {:noreply, put_flash(socket, :error, gettext("Failed to update protected pipelines"))}
        end

      invalid ->
        {:noreply,
         socket
         |> assign(:protected_pipelines_text, text)
         |> assign(
           :protected_pipelines_error,
           gettext(
             "Invalid pipeline name(s) — use letters, digits and underscores only, not saved: %{names}",
             names: Enum.join(invalid, ", ")
           )
         )}
    end
  end

  @impl true
  def handle_event("save_custom_urls", %{"json" => text}, socket) when is_binary(text) do
    case text |> decode_object_list() |> check_custom_paths() do
      {:ok, list} ->
        case Settings.update_setting(
               "sitemap_custom_urls",
               JSON.encode!(list),
               settings_opts(socket)
             ) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:custom_urls_text, Json.encode_pretty!(list))
             |> assign(:custom_urls_error, nil)
             |> bump_and_broadcast("custom_urls")
             |> put_flash(:info, gettext("Custom URLs updated"))}

          {:error, reason} ->
            log_failure("the custom URLs", reason)
            {:noreply, put_flash(socket, :error, gettext("Failed to update custom URLs"))}
        end

      {:error, message} ->
        {:noreply,
         socket
         |> assign(:custom_urls_text, text)
         |> assign(:custom_urls_error, message)}
    end
  end

  @impl true
  def handle_event("save_static_routes", %{"json" => text}, socket) when is_binary(text) do
    case text |> decode_object_list() |> check_static_paths() do
      {:ok, list} ->
        case Settings.update_setting(
               "sitemap_static_routes",
               JSON.encode!(list),
               settings_opts(socket)
             ) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(:static_routes_text, Json.encode_pretty!(list))
             |> assign(:static_routes_error, nil)
             |> bump_and_broadcast("static_routes")
             |> put_flash(:info, gettext("Static routes updated"))}

          {:error, reason} ->
            log_failure("the static routes", reason)
            {:noreply, put_flash(socket, :error, gettext("Failed to update static routes"))}
        end

      {:error, message} ->
        {:noreply,
         socket
         |> assign(:static_routes_text, text)
         |> assign(:static_routes_error, message)}
    end
  end

  @impl true
  def handle_event("toggle_extension_setting", %{"key" => key}, socket) do
    case find_extension_field(socket, key) do
      %{type: :boolean} = field ->
        # Read the current value through the rescue-protected helper (same as
        # the render path) so a source that declares a boolean field with a
        # non-boolean default can't crash the toggle: `get_boolean_setting/2`
        # guards on `is_boolean(default)` and would otherwise raise here.
        current = read_extension_field(field) == true

        case Settings.update_boolean_setting(key, !current, settings_opts(socket)) do
          {:ok, _} ->
            {:noreply, socket |> refresh_extension_sources() |> bump_and_broadcast(key)}

          {:error, reason} ->
            log_failure("an extension setting", reason)
            {:noreply, put_flash(socket, :error, gettext("Failed to update setting"))}
        end

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Unknown setting"))}
    end
  end

  @impl true
  def handle_event("save_extension_setting", %{"key" => key, "value" => raw_value}, socket)
      when is_binary(key) and is_binary(raw_value) do
    case find_extension_field(socket, key) do
      %{type: :integer} ->
        case Integer.parse(raw_value) do
          {int, ""} -> {:noreply, save_extension_value(socket, key, Integer.to_string(int))}
          _ -> {:noreply, put_flash(socket, :error, gettext("Invalid number"))}
        end

      %{type: :string} ->
        {:noreply, save_extension_value(socket, key, raw_value)}

      _ ->
        {:noreply, put_flash(socket, :error, gettext("Unknown setting"))}
    end
  end

  # An event with missing or malformed values (only a crafted message sends one):
  # nothing is changed, and the page stays up.
  def handle_event(event, params, socket) do
    Logger.debug(
      "Sitemap settings: ignored event #{inspect(event)} with #{inspect(params, limit: 5)}"
    )

    {:noreply, socket}
  end

  # Handle PubSub message when sitemap generation completes
  @impl true
  def handle_info({:sitemap_generated, %{url_count: count}}, socket) do
    config = Sitemap.get_config()
    sitemap_version = get_sitemap_version(config)
    module_stats = Sitemap.get_module_stats()
    module_files = FileStorage.list_module_files()

    {:noreply,
     socket
     |> assign(:generating, false)
     |> assign(:config, config)
     |> assign(:sitemap_version, sitemap_version)
     |> assign(:module_stats, module_stats)
     |> assign(:module_files, module_files)
     |> assign_index_published()
     |> assign_build_state()
     |> put_flash(:info, gettext("Sitemap generated successfully (%{count} URLs)", count: count))}
  end

  @impl true
  def handle_info({:indexnow_submitted, result}, socket) when is_map(result) do
    {:noreply, assign(socket, :indexnow_last, result)}
  end

  def handle_info({:sitemap_build_failed, _payload}, socket) do
    {:noreply,
     socket
     |> assign(:generating, false)
     |> assign_build_state()
     |> put_flash(
       :error,
       gettext("The sitemap build was not published; the previous sitemap is still served")
     )}
  end

  # The build this page queued ended without publishing and without failing
  # (a newer build was published first, or it had nothing to do): what is
  # published now is shown, and Regenerate works again.
  def handle_info({:sitemap_build_skipped, _payload}, socket) do
    {:noreply,
     socket
     |> assign(:generating, false)
     |> assign(:config, Sitemap.get_config())
     |> assign(:module_stats, Sitemap.get_module_stats())
     |> assign(:module_files, FileStorage.list_module_files())
     |> assign_index_published()
     |> assign_build_state()}
  end

  @impl true
  def handle_info({:sitemap_settings_changed, %{type: :style_changed, version: version}}, socket) do
    config = Sitemap.get_config()

    {:noreply,
     socket
     |> assign(:config, config)
     |> assign(:sitemap_version, version)}
  end

  @impl true
  def handle_info({:sitemap_settings_changed, %{type: _type}}, socket) do
    config = Sitemap.get_config()
    new_version = UtilsDate.utc_now() |> DateTime.to_unix()

    {:noreply,
     socket
     |> assign(:config, config)
     |> assign(:sitemap_version, new_version)}
  end

  # The page shares its topics with core and other servers' builds: a message it
  # does not know is ignored rather than crashing the page.
  def handle_info(message, socket) do
    Logger.debug("Sitemap settings: ignored message #{inspect(message, limit: 5)}")
    {:noreply, socket}
  end

  defp queue_regeneration(socket) do
    base_url = Sitemap.get_base_url()

    if base_url != "" do
      # An admin asking for it: publish even a build that finds no URL (the
      # scheduled build refuses that while the published sitemap has some).
      # The in-memory cache (`Generator.generate_html/1`'s rendering) goes too,
      # so this one button does what "Clear All Sitemaps" used to add.
      Cache.clear()

      case SchedulerWorker.regenerate_now(allow_empty: true) do
        {:ok, _job} ->
          {:noreply,
           socket
           |> assign(:generating, true)
           |> put_flash(
             :info,
             gettext("Sitemap generation queued. Stats will update automatically.")
           )}

        # `SchedulerWorker` has logged the reason.
        {:error, _reason} ->
          {:noreply,
           put_flash(
             socket,
             :error,
             gettext(
               "Failed to queue the sitemap build. Try again; if it keeps failing, check the server log."
             )
           )}
      end
    else
      {:noreply,
       socket
       |> put_flash(
         :error,
         gettext(
           "Set the Site URL (Settings → General → Site Address) before generating the sitemap"
         )
       )}
    end
  end

  # The settings history records who changed a value from this page.
  defp settings_opts(socket), do: [actor_uuid: Actor.uuid(socket), source: "settings"]

  defp assign_indexnow(socket) do
    key = IndexNow.key()

    socket
    |> assign(:indexnow_enabled, IndexNow.switched_on?())
    |> assign(
      :indexnow_key_url,
      key && String.trim_trailing(Sitemap.get_base_url(), "/") <> IndexNow.key_path(key)
    )
    |> assign(:indexnow_last, IndexNow.last_submission())
  end

  # Whether /sitemap.xml is published: in flat mode it is the one file (a
  # sitemap past 50,000 URLs adds numbered `sitemaps/` files instead).
  defp assign_index_published(socket) do
    assign(socket, :index_published, safe_read(&index_published?/0, false))
  end

  defp index_published?, do: match?({:ok, _, _}, FileStorage.get_file_stat())

  @doc """
  The number the Sitemap Files card shows: the files holding URLs. In index mode
  those are the per-source files; in flat mode /sitemap.xml itself, unless the
  sitemap was split into numbered files.
  """
  def sitemap_file_count(true = _flat_mode, [], true = _index_published), do: 1
  def sitemap_file_count(_flat_mode, module_files, _index_published), do: length(module_files)

  # The newest build that failed after the published one (or nil), and the sources a
  # published first sitemap was built without (or []).
  defp assign_build_state(socket) do
    socket
    |> assign(:build_failure, safe_read(&Store.latest_failure/0, nil))
    |> assign(:published_without, safe_read(&Store.published_failures/0, []))
  end

  defp safe_read(fun, default) do
    fun.()
  rescue
    _ -> default
  catch
    :exit, _ -> default
  end

  defp broadcast_settings_change(type, data) do
    PubSubManager.broadcast(
      Sitemap.settings_topic(),
      {:sitemap_settings_changed, Map.put(data, :type, type)}
    )
  rescue
    _ -> :ok
  end

  # Maps old HTML style names to new XSL style names
  def get_xsl_style(html_style) do
    case html_style do
      "grouped" -> "table"
      "flat" -> "minimal"
      style when style in ["table", "minimal"] -> style
      _ -> "table"
    end
  end

  # Helper: find stats for a specific module filename
  def find_module_stat(module_stats, filename) do
    Enum.find(module_stats, fn stat ->
      stat["filename"] == filename or
        String.starts_with?(stat["filename"] || "", filename)
    end)
  end

  # Helper: count URLs for a source prefix across all module stats
  def count_source_urls(module_stats, source_prefix) do
    module_stats
    |> Enum.filter(fn stat ->
      String.starts_with?(stat["filename"] || "", source_prefix)
    end)
    |> Enum.reduce(0, fn stat, acc -> acc + (stat["url_count"] || 0) end)
  end

  # The busy text of a button, from core's catalogue (its translations). Only for
  # buttons without an icon: LiveView's client restores the button's text alone, and
  # the icon stays gone.
  defp saving_text, do: Gettext.gettext(PhoenixKitWeb.Gettext, "Saving…")

  @doc false
  # "1 URL", "5 URLs", in the page's language.
  def url_count_text(count), do: ngettext("%{count} URL", "%{count} URLs", count)

  # Helper: list files for a source prefix
  def source_files(module_files, source_prefix) do
    Enum.filter(module_files, &String.starts_with?(&1, source_prefix))
  end

  @doc """
  What the page says about the last build that was not published.

  `Store` keeps the reason as `inspect/1` text, also in rows written by earlier
  releases, so only its leading tag is read; the failed sources' names come
  from the generation's metadata. The reason itself is in the server log.
  """
  def build_failure_text(%{error: nil}), do: gettext("The build did not finish.")

  def build_failure_text(%{error: ":empty_after_non_empty"}),
    do: gettext("The build found no pages.")

  def build_failure_text(%{error: "{:raised," <> _}), do: build_crashed_text()
  def build_failure_text(%{error: "{:exit," <> _}), do: build_crashed_text()

  def build_failure_text(%{error: "{:sources_failed," <> _, metadata: metadata}),
    do: sources_failure_text(failed_source_ids(metadata))

  def build_failure_text(_failure), do: build_failed_text()

  defp build_failed_text, do: gettext("The build failed. The details are in the server log.")
  defp build_crashed_text, do: gettext("The build crashed. The details are in the server log.")

  defp failed_source_ids(%{"failures" => failures}) when is_list(failures),
    do: for(%{"source" => source} <- failures, is_binary(source), do: source)

  defp failed_source_ids(_), do: []

  defp sources_failure_text([]), do: build_failed_text()

  defp sources_failure_text(ids) do
    # Not a source: the noindex switch, its exemption or the domain list.
    if Enum.any?(ids, &String.starts_with?(&1, "{:read_failed,")) do
      gettext(
        "The settings that decide which pages may be listed could not be read. The details are in the server log."
      )
    else
      gettext("These sources could not be read: %{sources}. The details are in the server log.",
        sources: source_names_text(ids)
      )
    end
  end

  @doc "The sources a build's metadata names, as the page calls them."
  def source_names_text(ids),
    do: ids |> Enum.uniq() |> Enum.map_join(", ", &failed_source_name/1)

  # The metadata holds `inspect(module)`. A module that is not there any more
  # keeps that name.
  defp failed_source_name(id) do
    source_title(String.to_existing_atom("Elixir." <> id))
  rescue
    ArgumentError -> id
  end

  # The built-in sources are named as their cards on this page are.
  defp source_title(Static), do: gettext("Static Pages")
  defp source_title(RouterDiscovery), do: gettext("Router Discovery")
  defp source_title(PhoenixKitSEO.Sitemap.Sources.Publishing), do: gettext("Publishing")
  defp source_title(PhoenixKitSEO.Sitemap.Sources.Posts), do: gettext("Posts")
  defp source_title(PhoenixKitSEO.Sitemap.Sources.Shop), do: gettext("Shop")
  # An optional package: the name is matched, the module need not be there.
  defp source_title(PhoenixKitEntities.SitemapSource), do: gettext("Entities")

  # A removed module's atom can still exist (the config may name it), so an
  # existing atom does not mean a source that can be asked for its name.
  defp source_title(module) do
    if Code.ensure_loaded?(module), do: source_display_name(module), else: inspect(module)
  end

  def format_timestamp(nil), do: gettext("Never")

  def format_timestamp(iso_string) when is_binary(iso_string) do
    case DateTime.from_iso8601(iso_string) do
      {:ok, dt, _} ->
        fake_user = %{user_timezone: nil}
        date_str = UtilsDate.format_date_with_user_timezone(dt, fake_user)
        time_str = UtilsDate.format_time_with_user_timezone(dt, fake_user)
        "#{date_str} #{time_str}"

      _ ->
        iso_string
    end
  end

  def format_timestamp(_), do: gettext("Never")

  # ============================================================================
  # Advanced settings (Router Discovery exclude patterns, protected pipelines,
  # custom URLs, static routes) — raw text <-> stored JSON conversions.
  # ============================================================================

  # Helper: read a JSON-encoded setting, falling back to `default_term` when
  # unset or invalid — mirrors the exact fallback each source module already
  # applies when it reads the same key, so what's shown here matches what's
  # actually in effect.
  defp decoded_setting(key, default_term) do
    case Settings.get_setting(key) do
      nil ->
        default_term

      # Of the shape of the default (written outside the page, by hand or a
      # script): anything else made the page fail to open.
      json when is_binary(json) ->
        case JSON.decode(json) do
          {:ok, term} when is_list(term) -> term
          _ -> default_term
        end

      _ ->
        default_term
    end
  end

  # Only the host's OWN patterns. The built-in defaults are shown separately
  # and always apply, so prefilling the box with them would have the operator
  # saving a verbatim copy of a list core is supposed to keep updating.
  def exclude_patterns_text do
    decoded_setting("sitemap_router_discovery_exclude_patterns", [])
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  def exclude_patterns_defaults_text do
    RouterDiscovery.default_exclude_patterns()
    |> Enum.join(", ")
  end

  def protected_pipelines_text do
    decoded_setting("sitemap_protected_pipelines", [])
    |> Enum.filter(&is_binary/1)
    |> Enum.join("\n")
  end

  def protected_pipelines_defaults_text do
    RouterDiscovery.default_protected_pipelines()
    |> Enum.map_join(", ", &to_string/1)
  end

  def custom_urls_text do
    decoded_setting("sitemap_custom_urls", [])
    |> Json.encode_pretty!()
  end

  def static_routes_text do
    decoded_setting("sitemap_static_routes", Static.default_static_routes())
    |> Json.encode_pretty!()
  end

  # The flash says what could not be saved; why is for the server log. A
  # changeset also holds what was submitted, so only its errors are written.
  defp log_failure(what, %Ecto.Changeset{errors: errors}), do: log_failure(what, errors)

  defp log_failure(what, reason),
    do: Logger.warning("Sitemap settings: saving #{what} failed: #{inspect(reason)}")

  # Helper: textarea -> trimmed, non-blank lines (one setting value per line)
  defp parse_lines(text) do
    text
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  @pipeline_name_pattern ~r/^[a-zA-Z_][a-zA-Z0-9_]*$/

  # RouterDiscovery ignores a name that matches no pipeline, without saying so. What
  # cannot be a pipeline name is refused here, where the admin sees the error.
  defp invalid_pipeline_names(names) do
    Enum.reject(names, &Regex.match?(@pipeline_name_pattern, &1))
  end

  # Helper: decode a JSON textarea value expected to hold an array of
  # objects (sitemap_custom_urls / sitemap_static_routes shape).
  defp decode_object_list(text) do
    case JSON.decode!(text) do
      list when is_list(list) ->
        if Enum.all?(list, &is_map/1) do
          {:ok, list}
        else
          {:error, gettext("Must be a JSON array of objects")}
        end

      _other ->
        {:error, gettext("Must be a JSON array of objects")}
    end
  rescue
    e in JSON.DecodeError -> {:error, gettext("Invalid JSON: %{message}", message: e.message)}
  end

  # A custom URL is a site path: `"path"` a string starting with "/". Anything else
  # made a broken `<loc>` ("about" became "https://example.comabout"), or raised in
  # the build and took the whole Static source (the home page too) out of the sitemap.
  defp check_custom_paths({:ok, list}) do
    if Enum.all?(list, &match?(%{"path" => "/" <> _}, &1)) do
      {:ok, list}
    else
      {:error, gettext("Each entry needs a \"path\" that starts with /")}
    end
  end

  defp check_custom_paths(error), do: error

  # A static route names its page by "path" or by "plug" (a LiveView module).
  defp check_static_paths({:ok, list}) do
    if Enum.all?(list, &static_route?/1) do
      {:ok, list}
    else
      {:error, gettext("Each entry needs a path that starts with /, or a plug")}
    end
  end

  defp check_static_paths(error), do: error

  defp static_route?(%{"path" => "/" <> _}), do: true
  defp static_route?(%{"path" => _}), do: false
  defp static_route?(%{"plug" => plug}) when is_binary(plug) and plug != "", do: true
  defp static_route?(_), do: false

  # The waiting job was scheduled with the old interval: a site moved from weekly
  # to hourly waited up to a week for its next build.
  defp reschedule(socket) do
    case SchedulerWorker.reschedule() do
      {:error, reason} -> reschedule_failed(socket, reason)
      _ -> socket
    end
  rescue
    error -> reschedule_failed(socket, error)
  catch
    :exit, reason -> reschedule_failed(socket, reason)
  end

  defp reschedule_failed(socket, reason) do
    log_failure("the next scheduled build", reason)

    put_flash(
      socket,
      :error,
      gettext("The interval is saved; the next scheduled build keeps its old time")
    )
  end

  # A flat sitemap is up to 50 MB: the page shows its start, not all of it.
  defp preview_text(xml) when byte_size(xml) <= @preview_max_bytes, do: xml

  defp preview_text(xml) do
    head = xml |> binary_part(0, @preview_max_bytes) |> String.chunk(:valid) |> valid_prefix()

    head <>
      "\n\n" <>
      gettext("… (%{shown} of %{total} KB shown; open the sitemap for the rest)",
        shown: div(byte_size(head), 1024),
        total: div(byte_size(xml), 1024)
      )
  end

  # The bytes up to the first invalid sequence (a cut mid-character).
  defp valid_prefix(chunks) do
    chunks |> Enum.take_while(&String.valid?/1) |> Enum.join()
  end

  # Shared tail for every advanced/extension setting save: bust the generated
  # sitemap cache, bump the version so connected clients refresh, and notify
  # other open tabs — the same three steps every other handler in this module
  # performs inline after a successful Settings update.
  defp bump_and_broadcast(socket, source_key) do
    Generator.invalidate_cache()
    new_version = UtilsDate.utc_now() |> DateTime.to_unix()
    broadcast_settings_change(:source_changed, %{source: source_key, version: new_version})
    assign(socket, :sitemap_version, new_version)
  end

  # ============================================================================
  # Extension point: source-contributed settings
  # (PhoenixKit.Modules.Sitemap.Sources.Source.sitemap_settings_schema/0)
  # ============================================================================

  # Builds the render-ready list of `{source_module, fields}` for every
  # source that declares a settings schema, with each field's current value
  # attached. Public (not just used by `mount/3`) so it can be unit tested
  # directly against a mock source module, without needing a live DB-backed
  # LiveView mount.
  def build_extension_sources(source_modules) do
    source_modules
    |> Enum.map(fn mod -> {mod, safe_get_settings_schema(mod)} end)
    |> Enum.reject(fn {_mod, schema} -> schema == [] end)
    |> Enum.map(fn {mod, schema} ->
      {mod, Enum.map(schema, &Map.put(&1, :value, read_extension_field(&1)))}
    end)
  end

  # A source's schema is arbitrary data from another module — never let a
  # malformed one crash the settings page for every admin (mirrors the same
  # safety net `Runner.safe_collect/2` applies to sitemap generation).
  defp safe_get_settings_schema(mod) do
    Runner.get_settings_schema(mod)
  rescue
    error ->
      Logger.warning(
        "Sitemap source #{inspect(mod)} returned an invalid settings schema: #{inspect(error)}"
      )

      []
  end

  defp read_extension_field(field) do
    case field.type do
      :boolean -> Settings.get_boolean_setting(field.key, field.default)
      :integer -> Settings.get_integer_setting(field.key, field.default)
      :string -> Settings.get_setting(field.key, field.default)
    end
  rescue
    _ -> field.default
  end

  # Helper: human-readable card title for a source module in the extension
  # section (e.g. `:router_discovery` -> "Router discovery").
  def source_display_name(mod) do
    mod.source_name() |> to_string() |> Phoenix.Naming.humanize()
  rescue
    _ -> mod |> to_string() |> String.trim_leading("Elixir.") |> Phoenix.Naming.humanize()
  end

  defp find_extension_field(socket, key) do
    Enum.find_value(socket.assigns.extension_sources, fn {_mod, fields} ->
      Enum.find(fields, &(&1.key == key))
    end)
  end

  defp refresh_extension_sources(socket) do
    assign(socket, :extension_sources, build_extension_sources(Generator.get_sources()))
  end

  defp save_extension_value(socket, key, value) do
    case Settings.update_setting(key, value, settings_opts(socket)) do
      {:ok, _} ->
        socket
        |> refresh_extension_sources()
        |> bump_and_broadcast(key)
        |> put_flash(:info, gettext("Setting updated"))

      {:error, reason} ->
        log_failure("a setting", reason)
        put_flash(socket, :error, gettext("Failed to update setting"))
    end
  end

  # Check which parent modules are actually enabled (not just sitemap toggles)
  defp get_module_enabled_status do
    %{
      entities:
        Code.ensure_loaded?(PhoenixKitEntities) and safe_module_enabled?(PhoenixKitEntities),
      publishing: safe_module_available_and_enabled?(PhoenixKit.Modules.Publishing),
      shop: safe_module_enabled?(PhoenixKitEcommerce),
      posts: Code.ensure_loaded?(PhoenixKitPosts) and safe_module_enabled?(PhoenixKitPosts)
    }
  end

  defp safe_module_enabled?(module) do
    module.enabled?()
  rescue
    _ -> false
  end

  defp safe_module_available_and_enabled?(module) do
    Code.ensure_loaded?(module) and safe_module_enabled?(module)
  end

  defp get_sitemap_version(config) do
    case config.last_generated do
      nil ->
        UtilsDate.utc_now() |> DateTime.to_unix()

      iso_string when is_binary(iso_string) ->
        case DateTime.from_iso8601(iso_string) do
          {:ok, dt, _} -> DateTime.to_unix(dt)
          _ -> UtilsDate.utc_now() |> DateTime.to_unix()
        end
    end
  end
end
