# Review of PR #4: the findings of the module sweep

- **Author:** mdon
- **Reviewed:** 2026-12-29, head `a73a8cd`, on top of `main` at `bf6f2de`
- **State at review:** open, merged the same day (`ce9bdbd`)
- **Verdict:** merge. The lost button icons were fixed after it. Nothing found in the
  build, the storage or the migrations blocks it.

## What was checked

- **Build.** The flat split, the index dates, the single languages read and the removal of
  a failed stream's chunks, read against the generator, `Store` and IndexNow's comparison
  of generations. The languages read raises where core's readers answer "off".
- **Local copy.** An empty publication keeps no fallback, cleaning removes only directories
  named like a generation, and the once-a-second limit on miss messages opens again.
- **`reschedule/0`.** It replaces `scheduled_at` on a waiting job only; a due job is left.
- **Publishing's dialect code.** The build hands sources base codes, so the corrected
  `get_display_code/1` does not change the URLs of a build today.
- **The new `:languages` build option.** It reaches every source's `collect/1`. No sitemap
  source in the sibling modules reads an option of that name.
- **Page handlers.** The guards and catch-all clauses, and that every write has the actor.

## Findings

### BUG - MEDIUM: two buttons lose their icon after a click (fixed in `03079cf`)

`phx-disable-with` was added to two buttons that hold an icon: Preview Sitemap Source, and
the round Regenerate button. LiveView's client (1.2.18) restores such a button by setting
its `textContent`, which removes the icon. The patch that follows skips the unchanged icon
component and puts back an empty `<span data-phx-skip>`, without its class.

- Preview loses its icon on the first click, until the page is reloaded.
- Regenerate loses it when the build is not queued (no base URL, a refused insert). After
  a queued build the icon is rendered anew, so that case is fine.

Reproduced with the real LiveView client in jsdom, on a minimal page with the same markup:
the button with the attribute lost the icon's class, the one without it kept it.

The fix removes the attribute from both. The server already ignores a second Regenerate
while a build runs, and a second Preview only reads the file again. A test holds that no
button with an icon carries the attribute.

### NITPICK: two docs still said flat mode is always one `<urlset>` (fixed in `03079cf`)

`Sitemap.flat_mode?/0` and the `Generator` moduledoc.

### NITPICK: a failed copy starts again from nothing (left)

The clean-up after a failed sync removes the whole new generation, including the files that
were copied. Before, a retry went on from those. A large sitemap over an unreliable
connection downloads them again each time. The gain, no partial generations on a full disk,
is worth more.

### NITPICK: IndexNow can still replace the key after a failed read (left)

`enable/1` now reads the stored key, but core's `get_setting/2` answers a failed read with
the default, so a database error at that moment reads as "no key" and a new one is made.
It needs the read to fail and the writes right after it to work. The cost is one more
submission of the sitemap.

### NITPICK: a two-argument `:sitemap_settings_module` works from code only (left)

`settings_call/2` keeps the two-argument call when there are no options, but the page's
module switch always passes the actor, so such a module raises there. The config key is
undocumented and nothing in the repo sets it.

## Validation

| | `mix test` | `mix precommit` |
|---|---|---|
| PR head | 331 tests, 0 failures | passed |
| `main` after the merge, with the fix | 332 tests, 0 failures | passed |

The new test fails without the fix. The settings page itself was not looked at in a browser.
