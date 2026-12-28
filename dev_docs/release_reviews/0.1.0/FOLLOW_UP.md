# Follow-up: 0.1.0 release review

How the findings in [`VIBE_REVIEW.md`](VIBE_REVIEW.md) were resolved, after its own
fixes in `2ac7aea`. Checked by Claude, 2026-12-28.

| Finding | Resolution |
|---|---|
| `safe_to_atom/1` created atoms from settings data | **Finished here.** The pattern check in `2ac7aea` still made an atom of every well-formed name. `RouterDiscovery` now compares pipeline names as strings and creates none; a test holds it. Severity is closer to NITPICK: filling the atom table takes about a million distinct names in the setting. |
| Dead code from the file-based sitemap | Agreed, nothing further. No caller in `lib/`, `test/` or the sibling modules. |
| `require Logger` in a function body | Agreed, nothing further. |
| Duplicated comment in `LocalStore.read_enabled/0` | Agreed, nothing further. |
| `mix.exs` comment named the old floor | **Corrected.** Core steps aside since 3.14.0, not 3.14.1. The floor is 3.14.1 because of that release's `mix deps.get` fix, and the comment now says both. |
| README does not mention the switch fix | **Added** to "What carries over": a site that once switched Static Pages or Publishing off loses those URLs at its first build. |
