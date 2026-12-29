# Follow-up: PR #1 (the sitemap moved out of core)

| Finding | Resolution |
|---|---|
| NITPICK: the translation template's line numbers were out of date | Fixed in the PR. |
| NITPICK: `sitemap_rebuild/0` rescues errors but not exits | Fixed in the module sweep (`seo-sweep`): it catches an exit as it rescues a raise, and returns `{:error, reason}` when the job could not be queued instead of `:ok` (core's spec for `invalidate_and_regenerate/0` allows it). |
