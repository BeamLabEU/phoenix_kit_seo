# Follow-up: PR #2 (readable build errors)

| Finding | Resolution |
|---|---|
| BUG - MEDIUM: a removed source could be shown with a mangled name | Fixed in `1d0d816`. |
| NITPICK: a failed read hides the sources that failed with it | Left on purpose. The settings read is the failure that blocks even a first build, so it is the one to show; the log names every failed source. |
| NITPICK: some reasons are logged twice | Left on purpose. The generator runs without the worker too (`Sitemap.regenerate/0`, tests, `iex`), so its own line stays. |
