# Release review: 0.1.0

- **Reviewed:** 2026-12-27, head `20dec97` + the fixes in this review
- **Reviewer:** Mistral Vibe (second reviewer; the first review is
  `dev_docs/pull_requests/2026/1-sitemap/CLAUDE_REVIEW.md`)
- **Scope:** everything since the PR #1 merge — the floor raise to `phoenix_kit`
  3.14.1 (`79640a6`), the Static Pages / Publishing switch fix (`49ab902`), the
  docs and tooling update (`20dec97`), and the whole `lib/` tree as it stands for
  the first release.
- **Verdict:** ready to release after the fixes below. No CRITICAL or HIGH bug
  found in the build, storage, serving or IndexNow paths; the guarantees listed
  under "Rules for the build" in AGENTS.md each have a test and the tests pass.

## What changed since the PR #1 review

| Commit | What |
|---|---|
| `7fd0ba9` | Translation line references; the PR #1 review doc |
| `79640a6` | `phoenix_kit` floor raised to `>= 3.14.1 and < 4.0.0` (the core with the sitemap freeze) |
| `49ab902` | Static Pages and Publishing switches now checked in `collect/1` as well as `enabled?/0` — in core they were saved and never read |
| `20dec97` | AGENTS.md, README, CHANGELOG, tooling aligned with the sibling modules |

The switch fix (`49ab902`) is the one a site upgrades into: a site that once
switched Static Pages or Publishing off in core loses those URLs from its sitemap
at the first build here. The CHANGELOG calls this out; the README's
"What carries over" section should too — see NITPICK 3.

## Findings

### BUG - MEDIUM: `safe_to_atom/1` created atoms from unvalidated settings data (fixed)

`RouterDiscovery.safe_to_atom/1` called `String.to_atom/1` on every binary in
`sitemap_protected_pipelines` and `sitemap_non_page_pipelines`. Atoms are never
garbage collected; the settings page validates the name format, but the source
reads the settings table directly, so a value written outside the page (SQL, an
API, a hand-edited seed) could exhaust the atom table and take the whole node
down — not just the sitemap.

Fixed: `safe_to_atom/1` now matches the same `~r/^[a-zA-Z_][a-zA-Z0-9_]*$/`
pattern the settings page validates against before calling `String.to_atom/1`;
anything else is dropped (logged nowhere — it is a no-op for collection, same as
a non-binary element was).

### IMPROVEMENT - MEDIUM: dead legacy code from core's file-based sitemap (fixed)

This is the first release of the package; there is no released API to stay
backward-compatible with. The following carried over from core's file-based
sitemap and nothing in `lib/` calls them:

| Removed | Was |
|---|---|
| `Sitemap.get_cached_xml/0`, `get_cached_html/0` | Read the XML/HTML from the settings table (core's old cache) |
| `Sitemap.cache_xml/1`, `cache_html/1` | Wrote the XML/HTML into the settings table |
| `Sitemap.invalidate_cache/0` | Cleared those settings keys (the settings page calls `Generator.invalidate_cache/0`, a different function) |
| `Sitemap.clear_generation_stats/0` | Doc said "Not called by the kit any more" |
| `Generator.get_sitemap_part/1` | Read the `:parts` ETS key nothing writes |
| `Cache.has?/1`, `delete/1`, `put_module/2`, `get_module/1`, `invalidate_module/1`, `invalidate_all/0`, `stats/0` | No caller in `lib/` or `test/` |
| `@cache_xml_key`, `@cache_html_key` | Module attributes for the above |

`test/sitemap/generation_stats_history_test.exs` lost the two tests that
exercised the removed functions; the remaining test still proves the generation
stats are stored without history.

### NITPICK: `require Logger` inside a function body (fixed)

`Sources.Static.collect/1` had `require Logger` inside its `rescue` block. Moved
to the module top, next to the other aliases.

### NITPICK: duplicated comment block in `LocalStore.read_enabled/0` (fixed)

Two overlapping comment blocks said the same thing about trusting a cached
"true" and reading from the database. Merged into one.

### NITPICK: `mix.exs` comment named the old floor (fixed)

The comment above `pk_dep(:phoenix_kit, ...)` said "the floor never goes below
3.14.0"; the requirement has been `>= 3.14.1` since `79640a6`. Updated to 3.14.1.

### NITPICK: README "What carries over" does not mention the switch fix (left)

The CHANGELOG warns that a site that once switched Static Pages or Publishing
off in core loses those URLs at the first build here. The README's "What carries
over from core's sitemap" says "Nothing on a site has to change", which is true
for the keys but not for that one behavioural fix. Left as is: the CHANGELOG is
the right place for the warning and the README links to it; adding a behavioural
caveat to every "carries over" claim would age badly.

## What was checked and found sound

- **The contract with core** (`sitemap_controller/0`, `sitemap_rebuild/0`,
  `sitemap_perform/1`, `sitemap_doctor_findings/1`): all four present, named as
  core expects, and `test/sitemap/core_step_aside_test.exs` holds them.
- **The build rules** (AGENTS.md "Rules for the build"): each has a test in
  `review_findings_test.exs` or `storage_test.exs` — the first-build exception
  (`first_only`, re-checked under the publish lock), `drop_cached_settings/0`
  before any read, the noindex/domain reads that fail the build rather than
  defaulting to "off", the per-source switch checked in `collect/1` as well as
  `enabled?/0`.
- **Migrations**: four tables, every statement prefix-qualified and
  idempotent, the version marker a `COMMENT ON TABLE`, a version that cannot be
  read raises, `down(version: 0)` drops the tables.
- **Serving**: requests read `:persistent_term` and a local file, never the
  database; the password gate answers 404 and `private`; ETag is the content
  hash, the same on every server; 503 with `Retry-After` while nothing is
  published.
- **IndexNow**: off by default; the job re-reads the switches from the database
  (raising on a failed read, so a blip fails the attempt instead of sending);
  a replaced key cancels the old job; nothing is sent while noindex or the
  password gate is on.
- **Gettext**: the module's own backend, `use PhoenixKitWeb, :live_view` before
  `use Gettext, backend: PhoenixKitSEO.Gettext`; `mix gettext.extract
  --check-up-to-date` passes.

## Gate

`mix precommit` (compile with warnings as errors, gettext check, unused deps,
`hex.audit`, format check, credo --strict, dialyzer, docs with warnings as
errors): clean. `mix test`: 258 tests, 0 failures (was 259; one test removed
with the dead code it exercised).
