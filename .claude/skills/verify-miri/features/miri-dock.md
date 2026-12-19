# Miri dock

The Miri dock is a native non-activating HUD panel (`MiriDockController.swift`) that projects the active monitor's strip (columns, stacks, focused window highlight, and off-screen slots) without requiring Screen Recording permission.

## Sub-features

- `enable-and-disable`: toggling `Show Miri dock` in Settings > Layout writes `[miri].miri_dock` in `config.toml`, showing or tearing down the dock panel immediately without moving or stranding managed windows.
- `placement`: `Dock placement` (`Top left`, `Left`, `Right`, `Bottom`) switches the dock between horizontal and vertical edge orientations and persists `[miri].miri_dock_placement` across `V relaunch`.
- `visibility-and-peek`: `Dock visibility` switches between `Contextual peek` (hidden while typing, revealed on strip navigation, drag, or edge hover, and auto-hidden after `Hide delay`) and `Always visible`.
- `dim-inactive`: `Dim dock when inactive` dims the dock chrome separately from off-screen slot dimming (`[miri].miri_dock_dim_inactive`).
- `stack-picker-and-focus`: keyboard focus changes highlight the focused column immediately (`0 ms`), and same-app stacks render overlapping icon cards (without a numeric badge) and open the Stack Picker on a second click (when already focused) or a 350 ms hover dwell.

## How to get to it (user POV)

- Settings > `Layout` (`miri.page.layout`) > `Miri dock` section.
- Dragging the dock's magnetic handle to another screen edge (hand check for Sam).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings` and at least three tiled fixtures opened with `V fixture --count 3` (so at least one column is off-screen for contextual-peek scrolling or reordering).
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Open Layout.** Run `V settings`, then `V ax test press miri.page.layout`.
- **Enable always-visible dock.** Ensure `Show Miri dock` is on (`V ax test dump` shows `AXCheckBox Show Miri dock | 1`), and select `Always visible` (`V ax test press "Always visible"`).
  Wait 0.4 s and confirm `V ax test windows` includes a `layer=1001` dock HUD panel alongside `Miri Settings` (`V capture --settings` only captures `layer=0` and `layer=3`, so it omits the dock HUD).
- **Change placement and verify relaunch persistence.** Press a unique placement title (`Top left` or `Bottom`, not `Left`/`Right`, which match `When a window closes, focus` earlier on the page), wait 0.4 s, check `diff <run>/backup/config.toml "$CFG"` shows `miri_dock_placement` and `V ax test windows` shows the `layer=1001` frame moved, run `V relaunch`, reopen Settings > Layout, and confirm the chosen placement remains selected and the `layer=1001` panel reappears.
- **Test contextual peek.** Press `Contextual peek`, wait 0.4 s, and confirm `layer=1001` disappears from `V ax test windows`.
  Focus a tiled fixture and trigger real strip movement (`V key ctrl+alt+shift-leftarrow` to reorder columns, or `ctrl+alt-leftarrow` to scroll an off-screen column into view; a focus tap between two already-visible fixtures does not reveal the dock).
  Confirm `V ax test windows` briefly shows `layer=1001`, then wait past `miri_dock_hide_delay_ms + 300 ms` (note Sam's config may set a longer delay than the 500 ms default) and confirm `layer=1001` hides again.
- **Disable cleanly.** Press `Show Miri dock` to turn it off; verify `V query state` still lists all fixtures at their exact frames and `V ax test windows` no longer shows `layer=1001`.
- **Put it back.** Write `<run>/backup/config.toml` back over `$CFG` in place (`cat <run>/backup/config.toml > "$CFG"`) and verify `diff` is empty.

## Gotchas

- `SegmentedChoice` controls expose each option as an `AXRadioButton` whose title matches the option text (`Top left`, `Left`, `Right`, `Bottom`, `Contextual peek`, `Always visible`), but `When a window closes, focus` defines `Left` and `Right` earlier on the Layout page; `V ax test press "Left"` or `"Right"` changes `focus_on_close` rather than `miri_dock_placement`, so use `"Top left"` or `"Bottom"` with `axdo`.
- `V capture --settings` filters to `layer=0` and `layer=3`, whereas the Miri dock panel sits at `layer=1001` (`screenSaverWindow + 1`); use `V ax test windows` to verify dock visibility and frame geometry.
- Wait at least 300 ms after changing placement or visibility so the spring/frame transition settles.
- Magnetic edge-drag repositioning and hover-dwell Stack Picker interaction require real pointer motion and remain hand checks for Sam.
