# Review of PR #1: the sitemap, moved out of core

- **Author:** mdon
- **Reviewed:** 2026-12-27, head `8e7f41b90`
- **Reviewed with:** phoenix_kit PR #1128 (core freezes its copy and steps aside)
- **Verdict:** merge. No bug found.

Most of the 27,000 lines are the sitemap code of phoenix_kit PR #1118, already
reviewed there. This review compared that code with the ported files, read what is
new (the module, the migrations, the doctor, `Runner`) and checked that each sitemap
finding of the #1118 review is fixed.

## The findings of the #1118 review

| Finding | State here |
|---|---|
| H1 a first build with a failed source blocked the sitemap | Fixed: published without that source, only while nothing is published (`first_only`, checked again under the publish lock), and the page and the doctor name the source |
| H2 a build used this server's cached settings | Fixed: `drop_cached_settings/0` before anything reads a setting |
| M7 a time limit per language | Fixed: collected in the build's process; the job's 50 minutes is the only limit |
| M8 a failed read of the noindex switch or the domains read as "off" | Fixed: the build fails, the first one too |
| M9 switching on did not start the schedule | Fixed: `enable_system/0` calls `ensure_scheduled/0` |
| L7 a server's poll read the switch from its cache | Fixed: read from the database |
| L8 a file let through the password gate was publicly cacheable | Fixed: `private` while the gate is on, and when it cannot be read |

Each has a test (`review_findings_test.exs`, and `storage_test.exs` for H1).

## Migrations

Four tables, every statement qualified with the prefix and safe to run again. A
version that cannot be read raises instead of answering 0, so an update never writes
a migration whose rollback would drop filled tables.

## Findings

### NITPICK: the translation template's line numbers were out of date (fixed)

`mix gettext.extract --check-up-to-date` failed. No string was missing; all nine
languages are complete.

### NITPICK: `sitemap_rebuild/0` rescues errors but not exits (left)

Its one caller in core (the Crawlers noindex switches) catches the exit, so a settings
save cannot fail on it.

## For the release

- After the core release that carries #1128, with the `phoenix_kit` floor raised to it.
  On an older core both sitemaps would run. The `:needs_unreleased_core` tag and its
  exclusion go then.
- The repository has no `CHANGELOG.md` yet.
- The first build after a site adds the package answers 503 with `Retry-After` until
  it is done.

## Tests

Published core 3.13.0: 244 tests, 0 failures (7 excluded, they need the new core).
Core with #1128: 251 tests, 0 failures. Compile with warnings as errors, format,
credo, dialyzer, gettext and `hex.audit` pass.
