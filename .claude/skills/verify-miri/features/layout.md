# Layout settings

Settings > Layout configures gaps, column width presets, window movement animation, focus-on-close direction, unfocused window dimming, stack limits, Miri dock, display-change policy, and shared-edge window slices.
Every change writes `config.toml` and reloads the engine immediately.

## Sub-features

- `gaps`: `Between windows` (`[options].padding_inner`) and `At screen edges` (`[options].padding_outer`) steppers adjust tiling gaps immediately.
- `width-presets`: the `Width presets` text field (`[options].preset_column_widths`) parses comma-separated display-width fractions (`0.25, 0.5, 0.75`), validates errors inline, and updates the widths cycled by `Cycle preset widths forward`.
- `motion`: `Animate window movement` (`[options].animation_speed`) and `Slide pictures of windows` (`[options].slide_window_pictures`, gated on Screen Recording permission and Reduce Motion).
- `focus-and-dimming`: `When a window closes, focus` (`Left` / `Right`, `[options].focus_on_close`) and `Dim unfocused windows` (`[options].dim_inactive_opacity`, `Dim amount`, and `Dim floating and Picture-in-Picture windows`).
- `stacks`: `Windows per stack` (`Fit the display` or fixed count, `[options].stack_limit`) and `Maximized stacked window opens` (`Left of its stack` / `Right of its stack`).
- `display-changes`: `When displays change` (`Restore previous layout`, `Follow macOS`, `Apply Window Rules`) and `Reuse layout on a new display` (`[options].portable_display_transfer`).
- `shared-edge-slices`: `Show window contents on edges next to another display` (`[options].shared_edge_slices`, gated on Screen Recording permission and two side-by-side displays).

## How to get to it (user POV)

- Settings > `Layout` (`miri.page.layout`).
- Edit `[options]` in `~/Library/Application Support/Miri Developer/config.toml`.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Open Layout.** Run `V settings`, then `V ax test press miri.page.layout`.
- **Edit width presets via `ax set-value`.** Run `V ax test set-value "0.25, 0.5, 0.75" "0.3, 0.6"` followed by `V key return`.
  Confirm `diff <run>/backup/config.toml "$CFG"` shows `preset_column_widths = [0.3, 0.6]`.
  Test inline error validation with `V ax test set-value "0.25, 0.5, 0.75" "bad"` and `V key return`, confirming `V ax test dump` reports the validation error and `config.toml` keeps `[0.3, 0.6]`.
- **Toggle focus-on-close and dimming.** Press `Right` under `When a window closes, focus` and verify `focus_on_close = "right"` in `diff`.
  Press `Dim unfocused windows` and verify `dim_inactive_opacity` changes in `config.toml` and `V ax test dump` reveals `Dim amount` and `Dim floating and Picture-in-Picture windows`.
- **Check engine reload.** Count `Reloading configuration file` lines in `engine.log` before and after an edit to prove the engine consumed each change.
- **Put it back.** Copy `<run>/backup/config.toml` over `$CFG` and verify `diff` is empty.

## Gotchas

- `Slide pictures of windows` and `Show window contents on edges next to another display` automatically flip back off with a `ScreenRecordingNoticeRow` banner if `Miri Developer` lacks Screen Recording permission.
- `Slide pictures of windows` is hidden when macOS Reduce Motion is enabled or `Animate window movement` is off.
- `Layout` settings for `Miri dock` have their own dedicated recipe in [Miri dock](miri-dock.md).
