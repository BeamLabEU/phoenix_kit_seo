# PhoenixKit SEO

SEO for [PhoenixKit](https://github.com/BeamLabEU/phoenix_kit): the XML and HTML
sitemap, built into the database and served from each server's own disk, with
IndexNow submissions. It is core's Sitemap module, moved into its own package: core
keeps its released, file-based sitemap working but frozen, and steps aside when this
package is installed.

## Install

```elixir
# mix.exs of the host application
{:phoenix_kit_seo, "~> 0.1"}
```

```bash
mix deps.get
mix phoenix_kit.update --yes   # creates this package's four tables
```

No router change: core's `phoenix_kit_routes()` already declares `/sitemap.xml` and
the other sitemap paths, and sends them here when this package is installed.

### Requirements

The core release that steps aside for this package (the "sitemap freeze"): with it,
core's router dispatches the sitemap paths here, declares the IndexNow key file, and
core's own sitemap module leaves the module registry, so its scheduler and settings
page don't run beside these. With an older core both would run, so install this
package together with that core release.

## What carries over from core's sitemap

Nothing on a site has to change:

- **Settings**: the module key (`"sitemap"`), the permission key and every
  `sitemap_*` setting are core's. The on/off switch, the sources, the schedule, the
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

Configuration (all optional):

```elixir
config :phoenix_kit, sitemap: [
  local_dir: "/var/lib/myapp/sitemap",                 # default: under System.tmp_dir!/0
  indexnow_endpoint: "https://api.indexnow.org/indexnow"
]
```

## Tables

`PhoenixKitSEO.Migrations` (`migration_module/0`) owns four tables:
`phoenix_kit_sitemap_generations`, `phoenix_kit_sitemap_blobs`,
`phoenix_kit_sitemap_files` and `phoenix_kit_sitemap_published`. The version marker
is a comment on `phoenix_kit_sitemap_generations`. `mix phoenix_kit.update` creates
and upgrades them; `mix phoenix_kit.status` reports them.

## Development

```bash
mix deps.get
createdb phoenix_kit_seo_test   # or PGDATABASE=<existing db>
mix test
mix precommit
```

The tests that need core's sitemap freeze (core stepping aside) are tagged
`:needs_unreleased_core` and skipped by default:

```bash
PHOENIX_KIT_PATH=../phoenix_kit mix deps.get
PHOENIX_KIT_PATH=../phoenix_kit mix test --include needs_unreleased_core
git checkout mix.lock && mix deps.get
```

Design notes: `dev_docs/plans/` (storage, IndexNow, and why the sitemap moved).

## License

MIT
