# Review of PR #6: the Publishing sitemap listed groups Publishing does not serve

- **Author:** mdon
- **Reviewed:** 2026-12-30, head `553b489`, on top of `main` at `1f625c1`
- **State at review:** open
- **Verdict:** do not merge without `e664f83` (branch `review-fixes-pr-5-6`).

## What was checked

- **The rule.** Publishing 0.24.0's `RouterDispatch` and `PublicUrl` both decide with
  `Groups.core_route_segment?/1`, so the sitemap now agrees with what is served.
- **Every use of the group list.** The combined file, the per-group files and the
  homepage's last date all go through `included_groups/1`.
- **Versions.** The function is in the `v0.24.0` tag and absent from `v0.23.0`.

## Findings

### BUG - HIGH: Publishing before 0.24.0 loses all its URLs from the sitemap (fixed in `e664f83`)

The call was not guarded. On an older Publishing it raises `UndefinedFunctionError`, which
the source rescues into an empty list. That is not reported as a failed source, so the
build counts as complete and is published without any group or post. The guard against an
empty sitemap does not help while other sources have URLs.

The PR names this and proposes a release note. This package declares no Publishing
dependency, so nothing stops a host from having the older version, and the cost is a site's
posts leaving the search engines' sitemap with one warning in the log.

The check is now skipped where the function is missing: an older Publishing keeps the
sitemap it had before this PR. No version floor or optional dependency is needed.

### IMPROVEMENT - MEDIUM: the test's stand-in module hid the above (fixed in `e664f83`)

The stand-in `Groups` was defined at the top of the test file, so it stayed loaded for the
whole run. `test/sitemap/source_switches_test.exs`, whose Publishing stand-in has no
`Groups`, passed in the full suite and failed 2 of 6 tests when run alone. The stand-in is
now loaded per test and removed, and a test covers a Publishing without the check.

## Not changed

Core's frozen sitemap has the same gap. As the PR says, it stays frozen.

## Validation

On the branch with PRs #5 and #6 and the fixes: 343 tests, 0 failures (run as two
partitions); `source_switches_test.exs` alone passes; `mix precommit` passes.
