# PhoenixKitSEO

[![Hex.pm](https://img.shields.io/hexpm/v/phoenix_kit_seo.svg)](https://hex.pm/packages/phoenix_kit_seo)
[![License](https://img.shields.io/hexpm/l/phoenix_kit_seo.svg)](https://github.com/BeamLabEU/phoenix_kit_seo/blob/main/LICENSE)

SEO for [PhoenixKit](https://github.com/BeamLabEU/phoenix_kit): the XML and HTML
sitemap, built into the database and served from each server's own disk, with
IndexNow submissions. It is core's Sitemap module, moved into its own package: core
keeps its released, file-based sitemap working but frozen, and steps aside when this
package is installed.

## Features

- **XML sitemap**: one file, or an index with one file per source, split at 50,000 URLs
  or 50 MB
- **HTML view** of the same sitemap, for people, at `/sitemap.xml?format=html` (linked
  from **Quick Actions**; the old `/sitemap.html` address redirects to `/sitemap.xml`)
- **Every server serves the same files**, from its own disk: no query and no build per
  request
- **A failed build changes nothing**: the last complete sitemap stays online, and the
  admin page shows the error
- **Sources**: the host's own routes, static pages and custom URLs, Publishing, Posts, the
  shop, Entities, and [your own](#adding-your-own-pages)
- **Languages and domains**: hreflang alternates, and one sitemap per domain when each
  language has its own
- **IndexNow**: tells Bing, Yandex and others which URLs changed (off by default)

## Installation

Add the package to the host application's `mix.exs`:

```elixir
def deps do
  [
    {:phoenix_kit_seo, "~> 0.1"}
  ]
end
```

```bash
mix deps.get
mix phoenix_kit.update   # creates this package's four tables
```

It needs PhoenixKit core 3.15.0 or later. No router change: core's
`phoenix_kit_routes()` already declares `/sitemap.xml` and the other sitemap paths, and
sends them here when this package is installed. Core's own sitemap module then leaves
the module registry, so its scheduler and settings page don't run beside these.

## Quick start

1. Switch the sitemap on in **Settings → Sitemap**, if it isn't already.
2. Set the site's public address (`site_url`) in **Settings → General → Site Address
   (URL)** (the pencil beside Site URL on the sitemap page goes there). Without it
   the address of the host's endpoint is used, and a `localhost` or `example.com` address counts as none.
3. The first build starts on its own. **Quick Actions** on the same page rebuilds by hand.
4. Run `mix phoenix_kit.doctor`: its "Sitemap Discoverability" check says whether crawlers
   can reach the sitemap.

## What carries over from core's sitemap

Nothing on a site has to change, but check the Static Pages and Publishing switches:
core saved them and never read them, so a site that once switched one off loses those
URLs from its sitemap at the first build here.

- **Settings**: the module key (`"sitemap"`), the permission key and every
  `sitemap_*` setting are core's (the Modules page and the permission matrix name
  the module SEO; its settings page is still Settings → Sitemap). The on/off switch, the sources, the schedule, the
  display style and the roles that may open Settings → Sitemap carry over.
- **Config**: `config :phoenix_kit, sitemap: [sources: ..., extra_sources: ...]` and
  `config :phoenix_kit, :sitemap_domains_provider, {Mod, :fun}` are read as before.
- **Sources**: a module that implements core's
  `PhoenixKit.Modules.Sitemap.Sources.Source` (Entities, a host's own source) and
  lists it in `sitemap_sources/0` or the config above is read unchanged. The source
  contract, `UrlEntry`, `RouteResolver` and `LocalePath` stay in core.
- **Jobs**: core's `PhoenixKit.Modules.Sitemap.SchedulerWorker` jobs, queued before
  the upgrade or by Publishing after a post goes live, are forwarded here by core.

The first build after the upgrade writes the first generation; until it has, the
sitemap answers `503` with `Retry-After`. A source that fails in that first build is
left out rather than blocking the sitemap, and the admin page and
`mix phoenix_kit.doctor` say which one.

## How it works

- **Storage**: a build is one *generation* in the database
  (`phoenix_kit_sitemap_generations`), its files point at deduplicated gzipped blobs,
  and a `published` pointer per host says what is served. A build replaces the
  published one only when it is complete; a failed build leaves the previous sitemap
  in place and the admin page shows why.
- **Serving**: each server copies the published generation to a local directory
  (`PhoenixKitSEO.Sitemap.LocalStore`) and answers every request from memory and a
  local file: no query and no build per request. ETags are the same on every server.
- **Building**: an Oban job in the `:sitemap` queue (the daily schedule, the
  Regenerate button, a change that affects URLs). It drops the executing server's
  cached settings first, so a setting written on another server is built with.
- **IndexNow** (off by default): after each published generation, the URLs that
  changed since the previous one go to IndexNow, signed with a key served at
  `/indexnow-<key>.txt`.
- **Password gate**: while the website gate is on, the sitemap files and the HTML
  sitemap answer `404` to anyone it would stop, the copies it lets through are
  `Cache-Control: private`, and nothing is sent to IndexNow.

## Adding your own pages

**A few pages:** add them as custom URLs under Settings → Sitemap → Advanced.

**Pages from your database:** write a source, a module that implements core's
`PhoenixKit.Modules.Sitemap.Sources.Source`:

```elixir
defmodule MyApp.Sitemap.ProductSource do
  @behaviour PhoenixKit.Modules.Sitemap.Sources.Source

  alias PhoenixKit.Modules.Sitemap.UrlEntry

  @impl true
  def source_name, do: :products

  @impl true
  def enabled?, do: true

  @impl true
  def collect(opts) do
    base_url = Keyword.fetch!(opts, :base_url)

    for product <- MyApp.Products.list_published() do
      UrlEntry.new(%{
        loc: base_url <> "/products/" <> product.slug,
        lastmod: product.updated_at,
        source: :products
      })
    end
  end
end
```

```elixir
config :phoenix_kit, sitemap: [extra_sources: [MyApp.Sitemap.ProductSource]]
```

A `PhoenixKit.Module` can list its sources in `sitemap_sources/0` instead. The behaviour's
documentation covers sites with several languages, and `stream/1` for sources with
millions of URLs.

**Leaving a page out:** mark its route, or exclude it by pattern under
Settings → Sitemap → Advanced:

```elixir
live "/account", AccountLive, :show, metadata: %{sitemap: false}
```

## Configuration

All optional:

```elixir
config :phoenix_kit, sitemap: [
  # Added to the built-in sources. `sources: [...]` replaces the built-in ones instead.
  extra_sources: [MyApp.Sitemap.ProductSource],
  # Where this server keeps its copy. Default: a directory under System.tmp_dir!/0.
  local_dir: "/var/lib/myapp/sitemap",
  indexnow_endpoint: "https://api.indexnow.org/indexnow"
]

# One domain per language: returns [%{host: "example.fr", language: "fr", primary: false}, ...]
config :phoenix_kit, :sitemap_domains_provider, {MyAppWeb.SEO, :sitemap_domains}
```

## Settings

Everything here is on Settings → Sitemap unless noted. The page needs the `sitemap`
permission.

| Key | Default | Meaning |
|---|---|---|
| `sitemap_enabled` | `false` | The sitemap is built and served |
| `sitemap_router_discovery_enabled` | `true` | List the host's public routes. While on, all URLs go into one `/sitemap.xml`; while off, each source gets its own file |
| `sitemap_include_static` | `true` | List the static pages and custom URLs. Router Discovery can still list the homepage |
| `sitemap_include_blogs` | `true` | List Publishing's groups and posts |
| `sitemap_include_shop`, `sitemap_include_entities` | `true` | List the shop, and Entities |
| `sitemap_include_registration` | `false` | List the registration page. The login page is never listed |
| `sitemap_publishing_split_by_group` | `false` | One file per Publishing group |
| `sitemap_html_enabled`, `sitemap_html_style` | `true`, `hierarchical` | How the sitemap looks in a browser |
| `sitemap_schedule_enabled`, `sitemap_schedule_interval_hours` | `true`, `24` | Scheduled rebuild |
| `sitemap_indexnow_enabled` | `false` | Send changed URLs to IndexNow |
| `sitemap_custom_urls`, `sitemap_static_routes` | | JSON lists of extra pages |
| `sitemap_router_discovery_exclude_patterns`, `sitemap_protected_pipelines` | | Added to the built-in exclusions |
| `sitemap_router_discovery_include_only`, `sitemap_non_page_pipelines` | | Further route filters, not on the page: see `PhoenixKitSEO.Sitemap.Sources.RouterDiscovery` |

## Troubleshooting

| Symptom | Cause |
|---|---|
| `/sitemap.xml` answers `503` | Nothing is built yet, or the site has no public address. Set `site_url`, and check that Oban runs the `:sitemap` queue |
| `/sitemap.xml` answers `404` | The sitemap is switched off, or the website password gate is on |
| The sitemap is valid but empty | The Crawlers noindex switch is on |
| New pages are missing | The last build failed and the previous sitemap is still served. Settings → Sitemap shows the error |
| `/sitemaps/sitemap-….xml` answers `404` | Router Discovery is on, so there is only `/sitemap.xml` |

## Tables

`PhoenixKitSEO.Migrations` (`migration_module/0`) owns four tables:
`phoenix_kit_sitemap_generations`, `phoenix_kit_sitemap_blobs`,
`phoenix_kit_sitemap_files` and `phoenix_kit_sitemap_published`. The version marker
is a comment on `phoenix_kit_sitemap_generations`. `mix phoenix_kit.update` creates
and upgrades them; `mix phoenix_kit.status` reports them.

## Removing this module

Remove the dependency, and core serves its own file-based sitemap again with the same
settings. The tables stay. They hold nothing a build can't write again, so drop them if
you like, in this order:

```sql
DROP TABLE phoenix_kit_sitemap_published;
DROP TABLE phoenix_kit_sitemap_files;
DROP TABLE phoenix_kit_sitemap_blobs;
DROP TABLE phoenix_kit_sitemap_generations;
```

## Development

```bash
mix deps.get
mix test.setup    # creates phoenix_kit_seo_test
mix test
mix precommit     # compile, gettext, unused deps, hex.audit, format, credo, dialyzer, docs
```

[AGENTS.md](https://github.com/BeamLabEU/phoenix_kit_seo/blob/main/AGENTS.md) has the
rest: running against a local core checkout, the rules the build follows, and the
contract with core. Design notes are in
[`dev_docs/plans/`](https://github.com/BeamLabEU/phoenix_kit_seo/tree/main/dev_docs/plans).

## License

MIT. See [LICENSE](https://github.com/BeamLabEU/phoenix_kit_seo/blob/main/LICENSE).
