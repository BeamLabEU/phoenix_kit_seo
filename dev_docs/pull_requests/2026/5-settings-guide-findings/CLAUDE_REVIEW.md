# Review of PR #5: Settings → Sitemap in flat mode and while the sitemap is off

- **Author:** mdon
- **Reviewed:** 2026-12-30, head `a03f7c9`, on top of `main` at `1f625c1`
- **State at review:** open
- **Verdict:** merge, with `ffcfa2a` (branch `review-fixes-pr-5-6`).

## What was checked

- **Source switches in flat mode.** Static, Publishing and Shop check their own setting in
  `collect/1`, which flat mode calls, so their switches do apply there. Posts has no
  switch of its own and stays a badge.
- **File count.** The published index gives 1; a split sitemap lists its numbered files.
- **HTML view link.** The build always writes both HTML styles, whatever the "Browser
  Display Styling" switch says, so the link works in both modes once a sitemap is published.
- **IndexNow warning.** Submissions and the key file both require the sitemap to be on.
- **The name SEO.** No other module in core uses it; the module and permission keys are
  unchanged.
- **Gettext.** Compared by msgid in all ten locales: six strings added, two removed, no
  existing translation changed, none fuzzy, none empty outside `en`.

## Findings

### BUG - MEDIUM: Regenerate still queues a skipped build after a switch-off on the Modules page (fixed in `ffcfa2a`)

The new clause matches `config.enabled` in the assigns. That is refreshed only by a
`sitemap:settings` message, which only another open settings page sends.
`disable_system/0`, which the Modules page calls, does not send it. The page kept its old
value, answered "queued", and the job skipped the build: the case the PR set out to fix.
The PR's test sends the message by hand, so it did not notice.

The IndexNow flash and warning read the same old value. Both handlers now read the config
again. The new test switches the sitemap off through `PhoenixKitSEO.disable_system/0`; it
failed on the PR's code.

### NITPICK: a switch of a module that is off looks different in the two modes (left)

Flat mode draws it off; index mode draws the stored value, disabled. Neither can be
clicked, and the stored value is untouched.

## Validation

On the branch with PRs #5 and #6 and the fixes: 343 tests, 0 failures (run as two
partitions); `mix precommit` passes.
