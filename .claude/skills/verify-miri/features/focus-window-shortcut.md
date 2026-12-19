# Focus a window with a shortcut

A shortcut moves keyboard focus to the next column left or right in the strip, or to the window above or below in a stacked column.
The engine scrolls the strip so the focused column shows, and macOS makes that window's app frontmost.

## Sub-features

- `focus-west`: ⌃⌥← (also ⌃⌥H and ⌃⌥A) focuses the column to the left.
- `focus-east`: ⌃⌥→ (also ⌃⌥L and ⌃⌥D) focuses the column to the right.
- `focus-north`, `focus-south`: ⌃⌥↑ and ⌃⌥↓ (also ⌃⌥K and ⌃⌥J, ⌃⌥W and ⌃⌥S) focus the window above or below in a stacked column.
- `focus-display`: ⌃⌥⌘← and ⌃⌥⌘→ (also ⌃⌥⌘H and ⌃⌥⌘L, ⌃⌥⌘A and ⌃⌥⌘D) focus the display on that side from any column in the strip.
  ⌃⌥⌘↑ and ⌃⌥⌘↓ (also ⌃⌥⌘K and ⌃⌥⌘J, ⌃⌥⌘W and ⌃⌥⌘S) focus the display above or below.
  Each lands on the display's last-focused managed window if it is currently visible, else the most-visible tiled window, else the desktop.
- `focus-edge`: `Focus first column` and `Focus last column` are in Settings > Shortcuts with no default shortcut.
  Since defaults version 6 (`7bba4777`), Settings no longer lists the old edge-focus actions (`window_focusedge_west` and `window_focusedge_east`) as editable rows (any hand-kept binding still appears read-only under `Other engine bindings`).
- `focus-number`: ⌃⌥1 to ⌃⌥9 (`Jump to column N`) focus a column by its position, on the window last focused in that column.
- `bring-floating`: ⌃⌥⇧F (`Bring floating windows to front`, `window_raise_floating`, added in defaults version 7) raises visible floating windows on the active display and focuses the last-focused floating window (or the first visible float when none was focused).
  `Focus tiled window` (`window_focus_managed`) and `Focus floating window` (`window_focus_unmanaged`, focuses the last-focused or first visible float without raising other floats) are in Settings > Shortcuts with no default shortcut.
- `focus-history-and-search`: `Focus previous window` (`window_focus_previous`), `Focus back` (`window_focus_back`), `Focus forward` (`window_focus_forward`), and `Find a window` (`[miri].find_window_shortcut`, also in the menu bar as `Find a Window…`) are listed in Settings > Shortcuts with no default shortcut.

## How to get to it (user POV)

- Press the chord on the keyboard while any app is in front (unless a per-shortcut app exclusion passes it through).
- Change the chords in Settings > Shortcuts, or in `[bindings]` (`[miri].find_window_shortcut` for `Find a window`) of `config.toml`.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md).
- `config.toml` binds `window_focus_west` to `ctrl+alt-leftarrow` and `window_focus_east` to `ctrl+alt-rightarrow`.

- **Open two columns.** Run `V fixture --count 2`. The log shows `fixture-1` and `fixture-2` with window IDs and `the engine manages it`. The engine places `fixture-2` in a new column to the right of `fixture-1` and focuses it.
- **Record the start.** Run `V snapshot 1-before`. The log shows `engine focus fixture-2, macOS frontmost fixture-2`. In the JSON, both fixtures have `"floating": false`; check `V query state` for their zero-based `"column"` order (usually `fixture-1` left of `fixture-2`, unless focus shifted between openings).
- **Focus left.** Run `V key ctrl+alt-leftarrow`, then `V focused --wait-for fixture-1`. The command exits 0.
- **Record it.** Run `V snapshot 2-after-left`. The log shows `engine focus fixture-1, macOS frontmost fixture-1`. `2-after-left-fixture-1.png` shows colored window buttons, and `2-after-left-fixture-2.png` shows grey ones.
- **Focus right.** Run `V key ctrl+alt-rightarrow`, `V focused --wait-for fixture-2`, and `V snapshot 3-after-right`. Focus is back on `fixture-2` in both views.
- **Letter chords.** Run `V key ctrl+alt-h`, `V focused --wait-for fixture-1`, then `V key ctrl+alt-l`, `V focused --wait-for fixture-2`. Do the same with `ctrl+alt-a` and `ctrl+alt-d`. Each exits 0, as for the arrows.
- **Column number.** Read `fixture-1`'s zero-based `"column"` field in the active workspace of `V query state`; `column + 1` is its ⌃⌥N number regardless of stacks or tab groups to the left. Press that number, such as `V key ctrl+alt-2`, then `V focused --wait-for fixture-1`. A column past 9 has no number chord, so use an [emptied display](../SKILL.md#empty-a-display), where the fixtures start at column 1.
- **Stack.** With `fixture-2` focused (right of `fixture-1`), run `V key ctrl+alt-leftbracket`. In the next snapshot both fixtures share `fixture-1`'s `x`, with half the height each.
- **Focus within the stack.** Run `V key ctrl+alt-uparrow` and `V focused --wait-for fixture-1`, then `V key ctrl+alt-downarrow` and `V focused --wait-for fixture-2`. Do the same with `k` and `j`, and with `w` and `s`.
- **Unstack.** Run `V key ctrl+alt+shift-rightbracket`. `fixture-2` returns to its own column on the right.
- **Bring floating windows to front.** Open a floating fixture (`V fixture --fixed`, creating `fixture-3`), jump back to a tiled fixture (`V key ctrl+alt-<fixture-1 col+1>` and `V focused --wait-for fixture-1`), then press `V key ctrl+alt+shift-f`, `V focused --wait-for fixture-3`, and `V snapshot 4-raise-floating`. From `fixture-3`, `V key ctrl+alt-leftarrow` stays on `fixture-3` (when no other float sits to its left), and `V key ctrl+alt-<fixture-1 col+1>` returns to `fixture-1`.
- **Focus back and forward (when bound in `config.toml`).** Press the configured `window_focus_back` and `window_focus_forward` chords with `V key` (such as `V key "ctrl+alt-;"` and `V key "ctrl+alt-'"`) and verify `V focused --wait-for` steps between `fixture-1` and `fixture-2`.
- **Settings rows (run after the floating-window check, so floating Settings does not steal focus or act as an extra float).** Run `V settings`, `V ax test press Shortcuts`, and `V ax test dump | rg "Bring floating windows to front|Focus tiled window|Focus floating window|Focus first column|Focus last column|Focus previous window|Focus back|Focus forward|Find a window|or monitor"`. It lists all nine focus rows (with `Remove ⌃⌥⇧F` on `Bring floating windows to front` when default) and no `or monitor` row.

In the proof runs on 2026-11-05, 2026-12-05, and 2026-12-12, both views agreed about 0.2 s after each key press.

## Direct display focus

Display focus needs two displays.
With one display, report it as skipped with that precondition.

Display focus lands on the window last focused on the destination display if it is currently visible (else the most-visible tiled window, else the desktop).
That is one of Sam's windows unless a fixture held focus there last, so set that up first.
Check the display arrangement before you pick the arrow: on 2026-11-05 display 1 sat below display 3, so only ⌃⌥⌘↑ and ⌃⌥⌘↓ had a destination.

For displays one above the other:

- Open two fixtures, focus `fixture-2`, and move it with `V send-cmd window movedisplay south` as setup.
- Press ⌃⌥⌘↑, then ⌃⌥→ until `fixture-1` holds focus, so it is the last focused window on the upper display.
- Press ⌃⌥⌘↓ and `V focused --wait-for fixture-2`, then ⌃⌥⌘↑ and `V focused --wait-for fixture-1`.
  Repeat with `ctrl+alt+cmd-j` and `-k`, and with `-s` and `-w`.

For displays side by side, use at least three fixture columns on each display.
Record the fixture IDs and use engine commands only to set up the source's interior column and the destination's active fixture.
Confirm that the source fixture has a column on both sides before each shortcut.

- Upgrade a version 4 configuration with the exact default edge-focus arrays.
  Check that `window_focusdisplay_west` and `window_focusdisplay_east` now hold the Command-layer chords, both `window_focusedge_*` keys are gone, `window_raise_floating` gets `ctrl+alt+shift-f` if free, and `default_bindings_version` is 7.
- Press ⌃⌥⌘→ from an interior column on the left display.
  Record a snapshot and confirm that both engine focus and macOS focus select the destination fixture on the right display.
- Press ⌃⌥⌘← from an interior column on the right display.
  Confirm both focus observations on the left display.
- In isolated configuration tests, cover customized, deleted, empty, and conflicting bindings, then load a fresh store to confirm that conflict notices persist.
  Do not overwrite Sam's custom bindings for a live check.

## Gotchas

- `V fixture --fixed` makes a window that cannot resize. The engine floats it, and column focus skips it, so focus moves between Sam's windows instead. Plain `V fixture` windows resize, and the engine tiles them.
- From a floating window, such as Miri Settings, directional focus (⌃⌥←, ⌃⌥→, ⌃⌥↑, ⌃⌥↓) moves only to another visible floating window in that 45-degree cone on the active display, and does nothing when there is none.
  `V send-cmd window focus west` does the same, and `Focus first column` and `Focus last column` are no-ops from a floating window.
  ⌃⌥1 to ⌃⌥9, `Focus tiled window`, focus history commands, `Focus display`, and `Find a window` still leave the floating window, so jump to a fixture's column number to leave Settings.
- A fixture started from a shell, not through `open`, never comes to the front. Focus then stays on Sam's window, and the before snapshot shows no fixture focused.
- At the left end of the strip, a fresh ⌃⌥← crosses only if a display touches that side and overlaps it vertically.
  With no such display it does nothing.
  At the right end with no such display, ⌃⌥→ enters a fullscreen Space when one exists.
  Auto-repeat suppresses crossing to a touching display, though going east at the right end can still enter a native fullscreen Space if one exists.
- New windows open on the active display (`AXFixture` centers on the active screen unless `--display <id>` is passed). Check `engine_active_display` in the snapshot before you compare positions.
- The engine reports focus a few hundred milliseconds after the press. Use `--wait-for`, not a fixed sleep.
