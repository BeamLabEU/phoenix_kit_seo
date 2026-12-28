# Review of PR #3: the sitemap settings page drew the admin layout twice

- **Author:** mdon
- **Reviewed:** 2026-12-28, head `14277d0`, on top of `main` at `7cddaa1`
- **State at review:** open
- **Verdict:** merge. No bugs found; one test to add after the merge.

The page no longer wraps itself in `LayoutWrapper.app_layout`; core's admin layout does
that for every module page. The header now comes from assigns set in `mount`.

## What was checked

- **The cause.** Core (3.14.1, the floor) puts `{PhoenixKitWeb.Layouts, :admin}` on every
  view outside its own namespaces, which includes `PhoenixKitSEO.*`. Mounted inside that
  layout, the page on `main` renders two `#admin-drawer`; the PR's renders one.
- **The header.** `admin.html.heex` reads each of the assigns the PR sets. The rendered
  header has the title, the "Settings" link and, with `show_page_descriptions` on, the
  subtitle (core hides subtitles by default).
- **What the wrapper used to pass.** Core's layout passes the flashes, scope, locale and
  path itself, reads the project title from its settings cache, and takes the host from
  the socket. Dropping `project_title` loses nothing and saves a settings read in `mount`.
- **Leftovers.** No other use of `app_layout` or `project_title` in `lib/`.
- **Gettext.** Only the source references changed; no msgid or msgstr did.

## Findings

### IMPROVEMENT - MEDIUM: no test renders the page inside core's layout (test written, not merged)

The PR's tests use a stand-in layout and read the assigns from the socket. They hold the
page's half, but would not notice core drawing the chrome twice again, or an assign core
does not read. A test that mounts the page inside `{PhoenixKitWeb.Layouts, :admin}` covers
both: it finds two drawers on the old page and one on the PR's. It needs the PR's fix to
pass, so it has to land after the merge.

### NITPICK: `page_crumbs: []` is redundant (left)

Core's layout already falls back to `[]`. Harmless.

## Validation

On the PR's head with the added test: `mix test` 279 tests, 0 failures; `mix precommit`
passed. Not looked at in a browser.
