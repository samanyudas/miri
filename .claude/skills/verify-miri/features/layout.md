# Layout settings

Settings > Layout configures gaps, column width presets, new window width, window movement animation, auto-centering, focus-on-close direction, focused window border, unfocused window dimming, stack layout and limits, Miri Dock, display-change policy, shared-edge window slices, and window overview previews.
Every change writes `config.toml` and reloads the engine immediately.

## Sub-features

- `gaps`: `Between windows` (`[miri].inner_gap`, `0...32` pt) and `At screen edges` (`[miri].outer_gap`, `0...32` pt) steppers derive `[windows.miri-gaps].horizontal_padding` / `vertical_padding` (`inner_gap / 2`) and `[padding].top/right/bottom/left` (`max(0, outer_gap - inner_gap / 2)`).
- `width-presets`: the `Width presets` text field (`[options].preset_column_widths`) parses 1 to 10 strictly increasing fractions in `0.05...1.0`, validates errors inline, and updates the widths cycled by `Cycle preset widths forward`.
- `new-window-width`: the `New window width` picker selects any configured width preset (writing `[options].new_window_width`) or `Keep app size` (removing `[options].new_window_width` and writing `[miri].new_window_width = "app"`).
- `motion`: `Animate window movement` (`[miri].animations`, deriving `[options].animation_speed`) and `Slide pictures of windows` (`[options].slide_window_pictures`, shown when animations are on and Reduce Motion is off, gated on Screen Recording permission).
- `focus-border-and-dimming`: `When focusing a column` (`Reveal on screen` / `Wide displays only` / `Always center`, `[options].auto_center` as `false` / `"wide"` / `true`), `When a window closes, focus` (`Prefer left` / `Prefer right`, `[options].focus_on_close`), `Focused window border` (`[decorations.active.border].enabled`, revealing `Border color` swatches/picker `.color` and `Border width` `.width`), and `Dim unfocused windows` (`[miri].dim_inactive_windows`, `[miri].dim_inactive_percent`, `[decorations.inactive.dim].opacity` as a negative float `-percent / 100.0`, and `Dim floating and Picture-in-Picture windows` `[decorations.inactive.dim].dim_floating`).
- `stacks`: `Stack layout` (`Split height` / `Full height`, `[options].stack_layout`), `Windows per stack` (`Fit the display` in Split height or `No limit` in Full height, or a fixed count, `[options].stack_limit`), and `Maximized stacked window opens` (`Left of its stack` / `Right of its stack`, `[options].maximized_window_side`).
- `display-changes`: `When displays change` (`Restore previous layout`, `Follow macOS`, `Apply Window Rules`, `[options].display_layout_policy`) and conditional `Reuse layout on a new display` (shown only for `Restore previous layout`, `[options].portable_display_transfer`).
- `shared-edge-slices`: `Show window contents on edges next to another display` (`[options].shared_edge_slices`, UI switch gated on Screen Recording permission; slices render when two displays sit side by side).
- `window-overview`: `Show pictures of windows` (`[overview].previews`, UI switch gated on Screen Recording permission).

## How to get to it (user POV)

- Settings > `Layout` (`miri.page.layout`).
- Edit `[miri]`, `[options]`, `[padding]`, `[windows.miri-gaps]`, `[decorations.active.border]`, or `[decorations.inactive.dim]` in `~/Library/Application Support/Miri Developer/config.toml`.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Open Layout.** Run `V settings`, then `V ax test press miri.page.layout`.
- **Edit width presets via `ax set-value`.** Run `V ax test set-value "0.25, 0.5, 0.75" "0.3, 0.6"` followed by `V key return`.
  Confirm `diff <run>/backup/config.toml "$CFG"` shows `preset_column_widths = [0.3, 0.6]`.
  Test inline error validation with `V ax test set-value "0.25, 0.5, 0.75" "bad"` and `V key return`, confirming `V ax test dump` reports the validation error and `config.toml` keeps `[0.3, 0.6]`.
- **Toggle focus, border, and dimming controls.** Open the `miri.layout.auto_center` popup with `V ax test press miri.layout.auto_center`, then select `Wide displays only` (`V key downarrow` twice + `V key return`, writing `options.auto_center = "wide"`) and `Always center` (`V key downarrow` three times + `V key return`, writing `options.auto_center = true`), verifying each in `diff`.
  Press `miri.layout.focus_on_close.right` (`Prefer right`) and verify `focus_on_close = "right"` in `diff`.
  Note the starting values of `Focused window border` and `Dim unfocused windows` in `<run>/backup/config.toml` (or `V ax test dump`), then press `Focused window border` and verify `[decorations.active.border]` `enabled` flips to the opposite boolean in `diff` (when on, `V ax test dump` reveals `Border width` and color swatches).
  Press `Dim unfocused windows` and verify `[miri].dim_inactive_windows` flips to the opposite boolean in `diff` (when on, `[decorations.inactive.dim].opacity`, such as `-0.25`, appears and `V ax test dump` reveals `Dim amount` and `Dim floating and Picture-in-Picture windows`).
- **Check engine reload.** Count `Reloading configuration file` lines across `engine.1.log` and `engine.log` before and after edits to prove the engine consumed each change (even if `engine.log` rotates mid-test).
- **Put it back.** Write `<run>/backup/config.toml` back over `$CFG` in place (`cat <run>/backup/config.toml > "$CFG"`) so the engine file watcher reloads it, and verify `diff` is empty.

## Gotchas

- `Slide pictures of windows`, `Show window contents on edges next to another display`, and `Show pictures of windows` automatically flip back off with a `ScreenRecordingNoticeRow` banner if `Miri Developer` lacks Screen Recording permission.
- `Slide pictures of windows` is hidden when macOS Reduce Motion is enabled or `Animate window movement` is off.
- `Layout` settings for `Miri Dock` have their own dedicated recipe in [Miri Dock](miri-dock.md).
