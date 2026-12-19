# Miri dock

The Miri dock is a native non-activating HUD panel (`MiriDockController.swift`) that projects the active monitor's strip (columns, stacks, focused window highlight, and off-screen slots) without requiring Screen Recording permission.

## Sub-features

- `enable-and-disable`: toggling `Show Miri dock` (`miri.layout.dock.show`) in Settings > Layout writes `[miri].miri_dock` in `config.toml`, showing or tearing down the dock panel immediately without moving or stranding managed windows.
- `placement`: `Dock placement` (`miri.layout.dock.placement.top_left`, `miri.layout.dock.placement.left`, `miri.layout.dock.placement.right`, `miri.layout.dock.placement.bottom`) switches the dock between horizontal and vertical edge orientations and persists `[miri].miri_dock_placement` across `V relaunch`.
- `visibility-and-peek`: `Dock visibility` (`miri.layout.dock.visibility.contextual_peek`, `miri.layout.dock.visibility.always`) switches between `Contextual peek` (hidden while typing, revealed on strip navigation, drag, or edge hover, and auto-hidden after `Hide delay`) and `Always visible`.
- `dim-inactive`: `Dim dock when inactive` (`miri.layout.dock.dim_inactive`) dims the dock chrome separately from off-screen slot dimming (`[miri].miri_dock_dim_inactive`).
- `stack-picker-and-focus`: keyboard focus changes highlight the focused column immediately (`0 ms`), and same-app stacks render overlapping icon cards (without a numeric badge) and open the Stack Picker (`layer=1002`) on a second click (when already focused) or a 350 ms hover dwell.

## How to get to it (user POV)

- Settings > `Layout` (`miri.page.layout`) > `Miri dock` section.
- Clicking or hovering a dock slot (`V pointer click dock-slot:<index>` or `V pointer hover dock-slot:<index> --dwell-ms 450`).
- Dragging the dock's magnetic handle to another screen edge (hand check for Sam).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with `V empty-display` run on the test display so the active strip holds only this run's fixtures (`--dock` capture and recording refuse strips containing non-fixture windows), Settings open through `V settings`, and at least three tiled fixtures opened with `V fixture --count 3` (so at least one column is off-screen for contextual-peek scrolling or reordering).
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Open Layout.** Run `V settings`, then `V ax test press miri.page.layout`.
- **Enable always-visible dock and capture it.** Ensure `Show Miri dock` is on (`V ax test dump` shows `id: miri.layout.dock.show` with value `1`, otherwise press `miri.layout.dock.show`), and select `Always visible` with `V ax test press miri.layout.dock.visibility.always`.
  Wait 0.4 s and confirm `V ax test windows` includes a `layer=1001` dock HUD panel alongside `Miri Settings`.
  Capture owned-window evidence with `V capture dock-always --dock` (or combine `--dock --settings`), which includes `layer=1001` and `layer=1002` panels alongside the run's fixtures without exposing any other desktop windows.
- **Change placement across all four edges and verify relaunch persistence.** Press `V ax test press miri.layout.dock.placement.left` or `V ax test press miri.layout.dock.placement.right` (which never collide with `miri.layout.focus_on_close.left` / `.right` in any of the 22 languages), wait 0.4 s, check `diff <run>/backup/config.toml "$CFG"` shows `miri_dock_placement` and `V ax test windows` shows the `layer=1001` frame moved, and capture with `V capture dock-left --dock`.
  Run `V relaunch`, reopen Settings > Layout, and confirm the chosen placement remains selected and the `layer=1001` panel reappears.
- **Drive dock slot focus and Stack Picker hover dwell.** With the dock visible, click a slot with `V pointer click dock-slot:0` and verify focus moved with `V focused`.
  To test Stack Picker hover dwell, open two windows sharing one bundle ID with `V fixture --windows 2` (or place them on the emptied display), focus the second window, stack it onto the left column with `V send-cmd window stack west` (or the configured `window_stack_west` shortcut), run `V pointer hover dock-slot:<index> --dwell-ms 450`, confirm `V ax test windows` lists `Miri Dock Stack Picker` at `layer=1002`, capture it while open with `V capture dock-picker --dock` (or record the hover and open transition with `V record start dock-picker --dock`), and then click a row with `V pointer click picker-row:0` and verify focus moved with `V focused`.
- **Test contextual peek.** Press `V ax test press miri.layout.dock.visibility.contextual_peek`, wait 0.4 s, and confirm `layer=1001` disappears from `V ax test windows`.
  Focus a tiled fixture and trigger real strip movement (`V key ctrl+alt+shift-leftarrow` to reorder columns, or `ctrl+alt-leftarrow` to scroll an off-screen column into view; a focus tap between two already-visible fixtures does not reveal the dock).
  Confirm `V ax test windows` briefly shows `layer=1001`, then wait past `miri_dock_hide_delay_ms + 300 ms` (note Sam's config may set a longer delay than the 500 ms default) and confirm `layer=1001` hides again.
- **Disable cleanly.** Press `V ax test press miri.layout.dock.show` to turn it off.
  Verify `V query state` still lists all fixtures at their exact frames and `V ax test windows` no longer shows `layer=1001`.
- **Put it back.** Write `<run>/backup/config.toml` back over `$CFG` in place (`cat <run>/backup/config.toml > "$CFG"`) and verify `diff` is empty.

## Gotchas

- Always prefer the `miri.layout.dock.*` identifiers over localized English titles (`Left`, `Right`) when driving `SegmentedChoice` controls with `V ax test press`; they stay unambiguous across all 22 languages and never collide with `miri.layout.focus_on_close.left` or `.right`.
- Use `--dock` with `V capture` and `V record start` whenever PR evidence needs to show the dock HUD (`layer=1001`) or Stack Picker (`layer=1002`), after emptying the display with `V empty-display`; `--dock` refuses any strip containing non-fixture windows so tooltips and Stack Picker rows cannot render real app titles, and plain `V capture --settings` captures only `layer=0` and `layer=3`.
- Wait at least 300 ms after changing placement or visibility so the spring/frame transition settles before capturing or driving `V pointer`.
- Magnetic edge-drag repositioning requires a real pointer drag across screen edges and remains a hand check for Sam.
