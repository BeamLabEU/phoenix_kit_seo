# Review of PR #8: core's migration reader and modal

- **Author:** mdon
- **Reviewed:** 2026-12-31, head `d89fb7f`, on top of `main` at `0a6d8d5`, against core 3.15.0
- **State at review:** open
- **Verdict:** merge, together with the core floor at 3.15.0.

PR #7 was closed and folded into this one, so it has no review of its own.

## What was checked

- **The reader.** Core 3.15.0's `ModuleChain` answers as the module's own copy did: an
  absent table is 0, a table with no readable marker or one below 1 is 1, a failed read
  raises. It reads `pg_catalog`, and both the migration and the runtime form use the same
  repos as before. `version_comment/3` writes the same bare number.
- **The prefix.** `up/1` and `down/1` still validate it before any statement; the reader
  validates it again.
- **The modal.** The component and its slots exist in core. The preview has no form, so
  the close guard never refuses Escape or the backdrop. The `id` is explicit.
- **Gettext.** Only source references moved; "Close" lost one of its two uses.

## Findings

### BUG - HIGH: the requirement still admitted a core without `ModuleChain` (fixed)

The PR kept `>= 3.14.1`. On 3.14.1 the migration module calls a module that is not there,
so `mix phoenix_kit.update` cannot read the table version. The PR says to raise the floor
once core is released. The floor is now 3.15.0 in `mix.exs`, `README.md` and `AGENTS.md`.

### IMPROVEMENT - MEDIUM: the new tests never ran (fixed)

They were tagged `:needs_unreleased_core` and excluded by default. With the floor raised,
the tag and the exclusion are gone, and all of them run in the normal suite.

### IMPROVEMENT - MEDIUM: nothing tested the new dialog (fixed)

A test now opens the preview, checks that it is core's dialog with `close_preview` as its
close event, and closes it.

### NITPICK: `mix.lock` conflicted with `main` (resolved)

`main` had already moved to core 3.15.0 and newer `mdex` and `bcrypt_elixir` versions, so
its lock was kept. `comeonin`, which `bcrypt_elixir` 4 no longer needs, was still in it and
failed `mix precommit`; it is removed.

## PRs #5 and #6 against core 3.15.0

Both were reviewed on 2026-12-30. This is a second look at what core 3.15.0 changes for them.

- **PR #5.** Core's frozen page got the same "switched off" note and the same
  `phx-auto-recover="ignore"` on its two selects; this page already has both. Its other
  forms save on submit only, so a reconnect does not save them.
- **PR #6.** Nothing it uses changed in core.
- **Oban.** Core 3.15.0 names the `states:` of every unique worker, because the default
  ones fail on an Oban schema older than 14. The unique jobs here already name theirs.
- **The contract with core.** The router dispatch, the forwarded jobs and the doctor's
  sitemap check are unchanged between 3.14.1 and 3.15.0.

### IMPROVEMENT - MEDIUM: the page's times ignored the admin's own time zone (fixed)

"Last Generated" and the last IndexNow submission were formatted for a made-up user with
no time zone, which always gave the site's. They now go through core 3.15.0's
`Utils.Date.for_viewer/3` with the signed-in admin, as core asks of a timestamp on a page.
An admin with no time zone of their own still sees the site's.

## Validation

The fixes are in `d3479a5`. With them on the merged branch, against core 3.15.0 from Hex:
355 tests, 0 failures (run as two partitions); `mix precommit` passes.
