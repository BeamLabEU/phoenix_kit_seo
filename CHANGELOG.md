# Changelog

## 0.1.0 - Unreleased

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
