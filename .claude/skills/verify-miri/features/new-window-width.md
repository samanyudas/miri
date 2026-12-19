# New window width

A window that opens while Miri runs joins the strip for the Space where macOS placed it (falling back to the active display's strip when macOS has not reported a Space yet), unless a `[windows]` rule routes it to another display.
Miri writes `new_window_width = 0.5` under `[options]` in `config.toml` when both `[options].new_window_width` and `[miri].new_window_width` are absent, so by default a new column is half the display's tiling area ([#460](https://github.com/samanyudas/miri/issues/460)).
Settings > Layout > `New window width` lets the user pick any width preset (`[options].new_window_width = <ratio>`) or `Keep app size` (which removes `[options].new_window_width` and sets `[miri].new_window_width = "app"` so the window keeps the width it opens with without triggering a configuration error).
Note that while Paneru treats `[options].new_window_width = 0` as unset, Miri's `MiriSettings` validation rejects `0` as a `ConfigurationIssue`.
Either way, layout continuously clamps every non-fullscreen, non-explicitly-oversized tiled column to the display's tiling width before applying any app-enforced minimum width (`WidthLimits.min`), so focusing an ordinary column shows the whole window ([#410](https://github.com/samanyudas/miri/issues/410), [#629](https://github.com/samanyudas/miri/pull/629)).
A `[windows]` rule's `width` wins over `new_window_width` ([#464](https://github.com/samanyudas/miri/issues/464)) and is also clamped to the target viewport's tiling width, and a `[windows]` rule's `display` moves the new window to that display and sizes it against the target viewport.
Widening a window past the display by dragging its edge (`adopt_native_size`) clears `OversizedWidth` and is clamped back to the tiling width on layout; a tiled column exceeds the tiling width only via explicit `> 1.0` width commands or presets (Miri's own `MiriSettings` caps presets at `1.0`) or when the app enforces a larger `WidthLimits.min`.

The tiling area is the display's visible width, which excludes a Dock on the left or right, minus the left and right `[padding]`.

## Sub-features

- `half-width`: a new column is as wide as the 0.5 width preset, half the tiling area, so two new columns fill it side by side.
- `wider-than-display`: a window that opens wider than the tiling area, as an app that remembers its size from a larger display does, gets half the tiling area by default, and the tiling area's width when `new_window_width` holds no ratio.
- `background-open`: a window that opens without taking focus, as after an updater relaunch, joins the strip for the Space where macOS placed it (the active display's strip on one display, or the other display's strip when opened on that display's Space), keeps focus where it was, and gets the starting width.
- `cross-display-scaling`: moving a column to another display or changing displays scales its width proportionally to the target display's tiling width (or reapplies fixed `[windows]` `width` rules under `display_layout_policy = "rules"`).

## How to get to it (user POV)

- An app opens a new window, or relaunches and restores its window, while Miri runs.
- Settings > Layout > `New window width` chooses a preset ratio or `Keep app size`.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md).
- `[options]` in `config.toml` holds `new_window_width = 0.5`, and `[padding]` holds the left and right padding you compare against.
- For the other-display steps, two displays. Read each display's ID and point size with `NSScreen.screens`, and the active display with `V query active`.

- **Empty the display.** Run `V empty-display`, or `V empty-display --display <ID>` for each display under test, so each strip holds only the fixtures you open next.
- **Open two half-width windows.** Focus the display under test, check `V query active`, then run `V fixture --count 2` and `V snapshot two-open`.
  Each fixture's `frame.width` is half the tiling width.
  The left fixture's `frame.x` is the display's left edge plus the left `[padding]`, and the right fixture's `frame.x + frame.width` is the right edge minus the right `[padding]`, each within 1 point.
  On 2026-12-05 and 2026-12-12, on the 2048-point built-in display with 3-point padding (`outer_gap = 7`; default `outer_gap = 8` gives 4-point padding), the fixtures were 1021 points wide.
- **Column number.** Read each fixture's zero-based `"column"` from `V query state` and press `ctrl+alt-<column+1>` with `V focused --wait-for` to confirm both columns.
- **Move a half-width fixture to the other display (two displays only).** With the other display's strip empty (or checking the moved fixture's width on that display), focus a half-width fixture and move it across with `ctrl+alt-n` (`window_nextdisplay`, which works for both side-by-side and stacked displays) or `ctrl+alt+cmd+shift-uparrow`/`downarrow` for stacked displays (`ctrl+alt+cmd+shift-leftarrow`/`rightarrow` are `window_swap_first`/`last`; for side-by-side displays, `ctrl+alt+shift-leftarrow` or `-rightarrow` from an end column crosses horizontally touching displays).
  Check the scaled half-width on that display (on 2026-12-12, moving from 2048-point display 1 to 2560-point display 2 with 3-point padding scaled `1021 pt` to `1277 pt`).
- **Open a wide window with focus.** Run `V fixture --width 2560` and `V focused --wait-for` it. Its `frame.width` is half the tiling width, not 2560.
- **Open a wide window in the background.** Run `V fixture --width 2560 --background`, then `V snapshot wide`. `V query state` lists the fixture in the active strip, at half the tiling width, and `V focused` still shows the fixture that had focus.
  With two displays, adding `--display <other display ID>` requests macOS to place the window on the other display's Space, so `home_strip` appends it to that display's strip (falling back to the active strip only if macOS has not reported its Space yet).
- **The tiling-area limit (`Keep app size`).** Save a copy of `config.toml`, then remove `new_window_width` from `[options]` and set `new_window_width = "app"` under `[miri]` with an in-place write (such as Python's `open(path, "w")`, not `sed -i`), or choose `Keep app size` in Settings > Layout.
  Do not write `[options].new_window_width = 0`, because Miri flags `0` as a `ConfigurationIssue`.
  Wait until `engine.log` has one more `Reloading configuration file` line, then run `V fixture --width 2560` and `V snapshot clamp`.
  The fixture's `frame.width` is the whole tiling width (for example 2042 points on the built-in display or 2554 points on a 2560-point display with 3-point padding), at the left `[padding]`.
  Write the copy back in place, such as with `cat copy.toml > config.toml`, wait for the next reload line, and check that `diff <run>/backup/config.toml config.toml` is empty.

## Gotchas

- AppKit limits a window that opens on a display to that display's width, so on one display a `--width 2560` fixture opens 2048 points wide and the engine trims it to the tiling width. Open on a wider display with `--background` to get a larger overflow.
- `sed -i` replaces `config.toml` with a new file, and in the 2026-11-25 run the engine logged no reload for it. Miri's own saves and an in-place write each logged one.
- The width preset and the new column use the same rounding, so two half-width columns meet without a gap.
- The engine's frame includes the per-window padding, so it is 8 points wider than the macOS frame with Miri's 4-point padding.
