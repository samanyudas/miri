# Find a Window

`Find a Window` opens a non-activating floating picker over the desktop to fuzzy-search managed windows by title or app name and jump focus with the keyboard (`WindowPicker.swift`, `WindowSearch.swift`).

## Sub-features

- `open-picker`: opens from the global shortcut (`[miri].find_window_shortcut`, when bound) or the menu bar `Find a Window…` item.
- `fuzzy-filter`: typing into `Search window titles or app names` narrows results by title or app name across displays and Spaces.
- `keyboard-jump`: pressing Return focuses the highlighted window via `EngineClient.focusWindow(id:)` and closes the picker.
- `escape-cancel`: pressing Escape dismisses the picker without changing focus.

## How to get to it (user POV)

- Press the chord bound to `[miri].find_window_shortcut` in `config.toml`.
- Choose `Find a Window…` from the menu bar menu while window management is running.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with `[miri].find_window_shortcut` bound in `config.toml` (for example `["ctrl+alt-p"]`).

- **Open fixtures.** Run `V fixture --count 2` and record `V snapshot before-picker`.
  Confirm `fixture-2` is focused with `V focused --wait-for fixture-2`.
- **Open the picker.** Run `V key "<find_window_shortcut>"` and confirm `V ax test windows` includes `Find a Window`.
- **Filter for `fixture-1`.** Run `V ax test set-value "Search window titles or app names" "fixture-1"`.
  Confirm `V ax test dump` narrows the list to `fixture-1`.
- **Jump focus.** Press Return with `V key return` (or cancel with `V key escape`).
  Confirm `V focused --wait-for fixture-1` succeeds (both engine and macOS agree) and `Find a Window` is no longer in `V ax test windows`.

## Gotchas

- Never paste window titles of Sam's own apps from `V ax test dump`; verify only `fixture-1` / `fixture-2` entries.
- When `[miri].find_window_shortcut` is unbound by default, temporarily bind a chord in `config.toml` and restore `<run>/backup/config.toml` before `V end`.
