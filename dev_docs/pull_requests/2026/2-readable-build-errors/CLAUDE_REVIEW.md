# Review of PR #2: raw error terms on the sitemap settings page

- **Author:** timujinne
- **Reviewed:** 2026-12-28, head `628d00a`, merged locally with `main` at `1d76e77`
- **State at review:** open
- **Verdict:** merge, with the one fix below.

The page now says in words why a build failed or could not be queued, names the
sources, and logs the reasons its flashes dropped.

## What was checked

- Every reason `Generator` passes to `Store.fail_generation/3` against the clauses of
  `build_failure_text/1`. `{:index_names_missing_files, _}` and `{:publish_failed, _}`
  get the general text; both are logged.
- "The details are in the server log" is true for each message that says it: the
  generator, `Runner`, `DomainMode` and `SchedulerWorker` log the reason.
- The stored text can be matched by its leading tag: `inspect/2`'s limits cut the end
  of a term, never the tag. The source names come from the metadata, not that text.
- Stored names become atoms only through `String.to_existing_atom/1`.
- A changeset is logged as its errors, without the submitted value.
- Every new msgid has a translation in the nine languages, placeholders intact
  (`en` is empty, as for every other string).

## Findings

### BUG - MEDIUM: a removed source could be shown with a mangled name (fixed)

`failed_source_name/1` keeps the stored name only when no atom of that name exists.
When the module is gone but the atom is there (the host's config still names it),
`source_display_name/1` rescued the failed call and humanized the module name:
`PhoenixKitSEO.Removed.GoneSource` became "Phoenixkitseo.removed.gonesource".
Reproduced. `source_title/1` now checks that the module loads, with a test.

The fix is `128be97`, on top of the PR; it was not on `main` when this was written.

### NITPICK: a failed read hides the sources that failed with it (left)

When a build has both a `{:read_failed, _}` and failed sources, only the settings
message is shown. That failure is the one that blocks even a first build, and the log
has the rest.

### NITPICK: some reasons are logged twice (left)

A failed publish is logged by the generator and again by the worker. The generator is
also called without the worker, so its own line is worth keeping.

## Validation

On the PR merged with `main`, with the fix: `mix test` 275 tests, 0 failures; every
step of `mix precommit` passed. Not looked at in a browser; the translations were not
checked by native speakers.
