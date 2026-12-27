# The sitemap moves from core into phoenix_kit_seo

Part of the split of BeamLabEU/phoenix_kit#1118, which the boss closed as too big: the
sitemap work in it (database storage, a local copy per server, IndexNow, the llms.txt
and password-gate edits) comes back as this package plus a small core PR, the
"sitemap freeze". The aim is to keep core small.

## What moved, and what stayed in core

**Moved here** (from core's `main`, where #1118 had built it, never released):

| Core (#1118) | Here |
|---|---|
| `PhoenixKit.Modules.Sitemap` (settings, config, the `PhoenixKit.Module`) | `PhoenixKitSEO.Sitemap` (settings), `PhoenixKitSEO` (the module) |
| `Generator`, `Build`, `Store` + schemas, `LocalStore`, `FileStorage`, `Cache`, `HtmlGenerator`, `DomainMode`, `SitemapFile`, `SchedulerWorker`, `IndexNow`, `IndexNowWorker`, `Web.Controller`, `Web.Settings` | the same names under `PhoenixKitSEO.Sitemap` |
| the built-in sources (`RouterDiscovery`, `Static`, `Publishing`, `Posts`, `Shop`) | `PhoenixKitSEO.Sitemap.Sources.*` |
| `Sources.Source`'s helpers (`safe_collect/2`, `safe_stream/2`, `reraise_transient/2`, ...) | `PhoenixKitSEO.Sitemap.Sources.Runner` |
| core migration V243 (four tables) | `PhoenixKitSEO.Migrations` V1 |
| the doctor's published-generation checks | `PhoenixKitSEO.Sitemap.Doctor`, called by core's doctor |
| the plans `2026-12-22-sitemap-storage.md`, `2026-12-23-sitemap-indexnow.md` | `dev_docs/plans/` |

**Stayed in core**, used here as released:

- the source contract `PhoenixKit.Modules.Sitemap.Sources.Source` (its callbacks),
  `UrlEntry`, `RouteResolver` and `LocalePath`. Entities and host sources implement
  and use them; moving them would have meant a change in every content module. Core
  keeps them during the freeze, and their full move is for the release that removes
  core's sitemap.
- the routes. `phoenix_kit_routes()` declares the sitemap paths (at the root and
  under the prefix, with the `root:` option); with this package installed it sends
  them to `PhoenixKitSEO.Sitemap.Web.Controller` and declares `/indexnow-:key`. A
  module's own `route_module/0` routes are only under the kit prefix, and the root
  `/sitemap.xml` is what crawlers fetch, so core dispatching its own declarations is
  the way that keeps one declaration per path.
- the stylesheets in core's `priv/static/assets/` (XSL and CSS), which the controller
  serves. Unchanged by #1118; they move with the full removal.

## Keys

The module key `"sitemap"`, the permission key `"sitemap"`, every `sitemap_*` setting,
`config :phoenix_kit, sitemap: [...]` and `:sitemap_domains_provider`, the `:sitemap`
Oban queue and the tab id `:admin_settings_sitemap` are core's. A site adds the
package and keeps its switch, its settings and who may open the page.

Collisions with core's frozen copy are handled in core: with this package loaded,
core's sitemap module is not in the module registry (no duplicate `"sitemap"` key, no
second scheduler, no second settings tab) and core's router does not declare
`/admin/settings/sitemap` (this package's tab does). The two Oban workers have
different names: core's forwards its jobs here (`sitemap_perform/1`), and this
package's chain is unique among its own jobs, so a core job queued before the upgrade
runs once, here, and the chain continues as this package's. Settings written by
core's frozen page are the same rows this package reads.

## What a site sees

- **Core upgraded, package not added:** nothing changes. Core's file-based sitemap is
  built and served as before, the daily rebuild runs; Settings → Sitemap shows the
  settings read-only with a notice to add this package. `mix phoenix_kit.update` and
  the doctor name the package when the sitemap is on.
- **Package added:** `mix phoenix_kit.update` creates the four tables. The first build
  is queued by the first request (or the schedule, or Regenerate); until it finishes,
  `/sitemap.xml` answers 503 with `Retry-After`. Core's old files in its package
  directory are no longer read.

## The review of #1118

Each finding the boss assigned to the sitemap, and its test (each fails on #1118's
code):

| Finding | Fix | Test |
|---|---|---|
| H1 first build with a failed source → no sitemap | With nothing published, the build is published without the failed sources (re-checked under the publish lock: `first_only:`), with `metadata["failures"]`; the admin page and the doctor warn. A later failing build keeps it; a complete one replaces it. Only source failures qualify (see M8). | `storage_test.exs` "H1: ..." (3) |
| H2 stale cached settings on another server | The job, the build and `Sitemap.regenerate/0` drop this server's settings cache first (`Generator.drop_cached_settings/0`, synchronous) | `review_findings_test.exs` "H2" (stale `site_url`, stale noindex) |
| M7 one 60-second limit per language | Languages are collected in the build's own process, no task limit; the job's 50-minute timeout bounds the build | "M7" |
| M8 a failed non-source read publishes a wrong sitemap | The noindex switch and its exemption are read once from the database with a reader that raises; the domain list once (`DomainMode.fetch_domains/0`), pinned for the build. A failure (a raise, an exit, or a provider's `{:error, _}`) is reported as `{:read_failed, what}` and the build is not published, first one included. IndexNow's job reads the switch from the database too | "M8" (5), `build_inputs_unreachable_db_test.exs` |
| M9 switching on does not start the schedule | `enable_system/0` calls `SchedulerWorker.ensure_scheduled/0` | "M9" (2) |
| L7 a cached "true" keeps serving a switched-off sitemap | `LocalStore` reads the switch from the database on every sync, the explicit `sync` call included | "L7" |
| L8 `Cache-Control: public` behind the gate | `private` while the gate is on, for 200 and 304 | "L8" (2) |

## Known limits, not changed here

Found in the review of this PR and kept as #1118 had them:

- A streaming source that fails part-way through the *first* build leaves the chunk files
  it already wrote in the partial generation. The index does not list them, but they
  are served by name and IndexNow sees them. They hold valid URLs.
- After the noindex switch goes on, the previous generation's files stay readable by
  name for the local copy's grace period (65 minutes), for crawlers holding the old
  index.
- The password gate's own switch is read through core's settings cache, so a server
  that has not seen it yet still answers `public` (core's `Gate.enabled?/0`).

## Left for later

- Removing core's frozen sitemap (and moving `Sources.Source`, `UrlEntry`,
  `RouteResolver`, `LocalePath` and the stylesheets here), in a later core release,
  once sites have moved. Entities and Publishing then switch to this package's names.
- An `expected_schema/0` manifest for `mix phoenix_kit.repair`.
- Further SEO features belong here, not in core.
