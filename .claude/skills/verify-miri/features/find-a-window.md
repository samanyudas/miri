# Find a Window

`Find a Window` opens a non-activating floating picker over the desktop to fuzzy-search managed windows by title or app name and jump focus with the keyboard (`WindowPicker.swift`, `WindowSearch.swift`).

## Sub-features

- `open-picker`: opens from the global shortcut (`[miri].find_window_shortcut`, listed as `Find a window` in Settings > Shortcuts; `[bindings]` and `[miri].stop_shortcut` take precedence) or the menu bar `Find a Window…` item.
  Pressing the shortcut again while the picker is open toggles it closed.
- `fuzzy-filter`: typing into `Search windows…` (`miri.picker.search`) narrows results by title or app name across displays and Spaces with inline match highlights, and `Tab` toggles between `List` (`miri.picker.mode.list`) and `By App` (`miri.picker.mode.grouped`).
- `live-preview`: the right pane shows a live window thumbnail when Screen Recording is already granted (or a spatial strip preview without prompting), plus `Focus` (`↵`, `miri.picker.focus`) and `Float` (`⌥↵`, `miri.picker.float`) for tiled windows (floating also focuses the window and closes the picker).
- `keyboard-jump`: pressing Return (or `⌘1`-`⌘9`) focuses the highlighted window via `EngineClient.focusWindow(id:)` and closes the picker, unminimizing and restoring a minimized window to its previous strip column or floating slot first.
- `escape-cancel`: pressing Escape dismisses the picker without changing focus.

## How to get to it (user POV)

- Press the chord bound to `[miri].find_window_shortcut` in `config.toml`.
- Choose `Find a Window…` from the menu bar menu while window management is running.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with `[miri].find_window_shortcut` bound in `config.toml` (for example `["ctrl+alt-p"]`).

- **Open fixtures.** Run `V fixture --count 2` and record `V snapshot before-picker`.
  Confirm `fixture-2` is focused with `V focused --wait-for fixture-2`.
- **Test Escape cancel.** Run `V key "<find_window_shortcut>"` and confirm `V ax test windows` includes `Find a Window`.
  Run `V key escape` and confirm `Find a Window` closes while `V focused --wait-for fixture-2` still holds.
- **Reopen and filter for `fixture-1` by typing directly.** Run `V key "<find_window_shortcut>"`, then press letter keys directly with `V key` (without calling `ax test set-value`, which forces Accessibility focus) to type `fixture 1` into `miri.picker.search`.
  Confirm `miri.picker.search` receives the typed query immediately and `V ax test dump` narrows the fixture entries solely to `fixture-1`.
- **Jump focus.** Press Return with `V key return`, record `V snapshot after-picker`, and confirm `V focused --wait-for fixture-1` succeeds (both engine and macOS agree) and `Find a Window` is no longer in `V ax test windows`.
- **Minimized window restore.** Minimize `fixture-1` with `V key "cmd-m"`, open Find a Window, filter `"fixture 1"`, confirm `fixture-1` appears with the `Minimized` badge and no `Float` button, press Return, and confirm `V focused --wait-for fixture-1` succeeds with `fixture-1` restored to the strip.

## Gotchas

- Use `"fixture 1"` (two tokens) rather than `"fixture-1"` when asserting strict single-row narrowing: `ShortcutSearch` splits target words on `-` and allows `maxEdits = 2` on a 9-character single token, so `"fixture-1"` still fuzzy-matches `"fixture"` in `fixture-2` below `fixture-1`.
- Never paste window titles of Sam's own apps from `V ax test dump`; verify only `fixture-1` / `fixture-2` entries.
- When `[miri].find_window_shortcut` is unbound by default, temporarily bind a chord in `config.toml` and restore `<run>/backup/config.toml` before `V end`.
