# Miri dock

The Miri dock is a native non-activating HUD panel (`MiriDockController.swift`) that projects the active monitor's strip (columns, stacks, focused window highlight, and off-screen slots) without requiring Screen Recording permission.

## Sub-features

- `enable-and-disable`: toggling `Show Miri dock` in Settings > Layout writes `[miri].miri_dock` in `config.toml`, showing or tearing down the dock panel immediately without moving or stranding managed windows.
- `placement`: `Dock placement` (`Top left`, `Left`, `Right`, `Bottom`) switches the dock between horizontal and vertical edge orientations and persists `[miri].miri_dock_placement` across `V relaunch`.
- `visibility-and-peek`: `Dock visibility` switches between `Contextual peek` (hidden while typing, revealed on strip navigation, drag, or edge hover, and auto-hidden after `Hide delay`) and `Always visible`.
- `dim-inactive`: `Dim dock when inactive` dims the dock chrome separately from off-screen slot dimming (`[miri].miri_dock_dim_inactive`).
- `stack-picker-and-focus`: keyboard focus changes highlight the focused column immediately (`0 ms`), and same-app stacks display a count badge and open the Stack Picker on click or hover.

## How to get to it (user POV)

- Settings > `Layout` (`miri.page.layout`) > `Miri dock` section.
- Dragging the dock's magnetic handle to another screen edge (hand check for Sam).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings` and two fixtures opened with `V fixture --count 2`.
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Open Layout.** Run `V settings`, then `V ax test press miri.page.layout`.
- **Enable always-visible dock.** Ensure `Show Miri dock` is on (`V ax test dump` shows `AXCheckBox Show Miri dock | 1`), and select `Always visible` (`V ax test press "Always visible"`).
  Confirm `V ax test windows` includes the dock HUD panel window alongside Settings, and `V capture --settings dock-always-bottom` renders cleanly.
- **Change placement and verify relaunch persistence.** Press `Left` (or `Top left`), check `diff <run>/backup/config.toml "$CFG"` shows `miri_dock_placement`, run `V relaunch`, reopen Settings > Layout, and confirm the chosen placement remains selected.
- **Test contextual peek.** Press `Contextual peek`, wait past `Hide delay` (default 500 ms), then focus a fixture and press `V key ctrl+alt-leftarrow` to trigger a strip navigation peek.
- **Disable cleanly.** Press `Show Miri dock` to turn it off; verify `V query state` still lists all fixtures at their exact frames and `V ax test windows` no longer shows the dock HUD panel.
- **Put it back.** Copy `<run>/backup/config.toml` over `$CFG` and verify `diff` is empty.

## Gotchas

- `SegmentedChoice` controls expose each option as an `AXRadioButton` whose title matches the option text (`Top left`, `Left`, `Right`, `Bottom`, `Contextual peek`, `Always visible`).
- Wait at least 300 ms after changing placement or enabling the dock before `V capture` so the spring/frame transition settles.
- Magnetic edge-drag repositioning and hover-dwell Stack Picker interaction require real pointer motion and remain hand checks for Sam.
