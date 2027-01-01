# Changelog

## 0.2.0 - 2027-01-01

No migration.

### Changed

- **Requires `phoenix_kit >= 3.15.0 and < 4.0.0`** (was `>= 3.14.1`). Update core together with this release (`mix deps.update phoenix_kit`); a host on an older core stays on the previous version.
- **The module is named SEO** on the Modules page and in the permission matrix (#5). Its keys stay
  `sitemap`.
- **Flat mode splits past 50,000 URLs** into numbered files under an index (#4).
- **An index's `<lastmod>` is the newest date of its file**, or left out, instead of the build time (#4).
- The settings page shows times in the admin's time zone, and every change names the admin in the
  settings history.
- The migration version is read through core's `ModuleChain` (#8).

### Fixed

- **The settings page drew the admin layout twice** (#3).
- **Build errors are sentences that name the sources that failed** (#2), not Elixir terms.
- **A failed read of the site's languages fails the build** (#4). It published English only.
- **Groups Publishing does not serve are left out of the sitemap** (#6).
- A burst of requests for a missing file sends the server one message a second, and a site's local copy
  no longer keeps old files after an empty publication (#4).
- IndexNow keeps the stored key when switched on, skips an address without a host, and says it sends
  nothing while the sitemap is off (#4, #5).
- Flat mode shows the source switches, which apply there too, and counts its files (#5).
- Regenerate is refused when the sitemap was switched off elsewhere, and a second click during a build
  queues nothing (#4, #5).
- A reconnect no longer saves the old style and interval (#3), and a malformed event no longer crashes
  the page (#4).

## 0.1.0 - 2026-12-28

First release: core's Sitemap module in its own package. Requires
`phoenix_kit >= 3.14.1 and < 4.0.0`. A site's settings, sources and permissions carry
over; `mix phoenix_kit.update` creates the four tables.

### Added

- The sitemap is stored in the database and served from each server's own disk, so it
  survives deploys and is the same on every server.
- A build replaces the published sitemap only when it is complete. A failed one leaves
  the previous sitemap online and shows the error on Settings → Sitemap.
- IndexNow: search engines are told which URLs changed after each build (off by default).
- `mix phoenix_kit.doctor` reports the published sitemap and the last build's failures.
- While the website password gate is on, the sitemap answers `404` to visitors the gate
  would stop.

### Fixed

- The Static Pages and Publishing switches on Settings → Sitemap work. In core they were
  saved and never read, so **a site that once switched one off loses those URLs from its
  sitemap at the first build**. Check both switches after installing.
