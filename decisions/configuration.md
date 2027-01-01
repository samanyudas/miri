# Configuration

Status: Miri settings decisions and proposals.
The [release scope](release-scope.md) and [ADR 0007](../docs/adr/0007-isolate-miri-configuration.md) define the accepted configuration contract.
Implementation and test status lives in [PROGRESS.md](../PROGRESS.md), not in this document.

Expose settings through controls in a native window.
Apply valid changes immediately, without a Save button or restart.
Ordinary setup must not require file editing.
Advanced users can edit `~/Library/Application Support/Miri/config.toml`.

Miri reuses Paneru's TOML key names and stores app-only settings in a `[miri]` section.
Miri passes the configuration path explicitly and leaves standalone Paneru's files untouched.
The app watches the file for external edits.
If the file is invalid or cannot be written, the engine keeps the last valid settings.
Miri shows the error in Settings and the menu bar.
Miri never overwrites a file it could not read correctly.
This isolation contract requires preventing standalone Paneru configuration fallback and Lua discovery.

## Configuration upgrades

Configuration upgrades follow the accepted migration rule in [Release scope](release-scope.md#configuration).
General schema migrations remain engineering work.
Default shortcut upgrades save the original file in `config.toml.backups/` beside `config.toml` before recording a new default version.
Each backup has a unique filename, and a backup failure leaves the configuration file untouched.
The initial default installation also backs up the file before adding its version marker.

## Accepted layout defaults

| Product setting | Miri default | Engine mapping |
| --- | --- | --- |
| Width presets | `[0.25, 0.33, 0.5, 0.66, 0.75]` | `[options].preset_column_widths`, cycled by Control-Option-R. |
| Inner gap | `8` points | `[miri].inner_gap`. Miri writes half of it as per-window padding in `[windows.miri-gaps]`. |
| Outer gap | `8` points | `[miri].outer_gap`. Miri writes it minus the per-window padding to each `[padding]` side. |
| Stack layout | Split height | `[options].stack_layout`, `"split"` (default) or `"full_height"`. Full height gives every stacked window 100% column height with one window in front and no per-column tab bar. |
| Stack limit | `5` windows | `[options].stack_limit`, a number from 1 or `"fit"`. In `"split"` mode, `"fit"` is **Fit the display** and numbers cap at what fits on each display; in `"full_height"` mode, `"fit"` is **No limit** and numeric caps apply without display-height capping. |
| Maximized stacked window opens | Right of its stack | `[options].maximized_window_side`, `"left"` or `"right"`. |
| When focusing a column | Reveal on screen | `[options].auto_center`: `false` (Reveal on screen), `"wide"` (Wide displays only, aspect ratio 2:1 or wider), or `true` (Always center). |
| When a window closes, focus | Left | `[options].focus_on_close`, `"left"` or `"right"`. Falls back to the opposite side at the end of a strip. |
| Show peeking windows on shared display edges | Off | `[options].shared_edge_slices`, `true` or `false`. Absent means off. |
| New window width | `0.5` of the display's tiling area | `[options].new_window_width`, a ratio above 0 and up to 1, of the width inside the display padding, as the width presets use. Miri writes it when the key is absent. A `[windows]` rule's `width` wins. |
| Keep empty desktops | On | `[options].reap_empty_workspaces`, turned around: `true` removes an empty desktop as soon as the user goes to another one. Absent means that empty desktops stay. |
| Show desktop number after a switch | Off | `[decorations].workspace_popup_status`, `true` or `false`. Absent means off. |
| Show desktop number in menu bar | Off | `[miri].menu_bar_desktop_number`, `true` or `false`. The number shows only while the display with the keyboard has two or more desktops. |
| When displays change | Restore previous layout | `[options].display_layout_policy`, `"restore"`, `"keep"`, or `"rules"`. Absent means `"restore"`. See [Window rules and displays](#window-rules-and-displays). |
| Reuse layout on a new display | Off | `[options].portable_display_transfer`, `true` or `false`. Absent means off. It applies only under `"restore"`. |

Paneru (`miri/v0.6.1`, originally assessed at `v0.5.2`) has no `gap_inner` or `gap_outer` configuration keys.
Its outer padding has separate top, right, bottom, and left fields.
Its per-window padding contributes on both sides of adjacent windows.
The accepted eight-point gap behavior remains unchanged.
The app implements this mapping.
A live run on 15 October 2026 showed 8-point gaps on all sides and between windows on the built-in display.
A native check for [#28](https://github.com/samanyudas/miri/issues/28) on 18 October 2026 measured 8-point gaps between four windows.
The app provisionally accepts gaps from 0 to 32 points.
The final Miri validation range is not yet selected.

The preset list is editable.
The fourth width preset is `0.66`.
[Release scope](release-scope.md#default-shortcuts-and-layout) defines the accepted new-window width and resize increment.
The engine option `[options].new_window_width` applies only to windows that open while the engine runs, so windows found at startup and windows a restored session places keep their widths.
Miri binds the engine's `window_step_grow` and `window_step_shrink`, which change the width by `window_resize_step` of the display, 0.05 by default.

## Layout behavior and remaining controls

Focus reveal and Dock reservation follow [Interactions](release-scope.md#interactions).
The stack layout is an engine option, `[options].stack_layout`, which holds `"split"` (default, **Split height**) or `"full_height"` (**Full height**, every multi-window stack gives the active window 100% column height without a per-column tab bar; [#777](https://github.com/samanyudas/miri/issues/777)).
The stack limit is an engine option, `[options].stack_limit`, which holds a number from 1 or `"fit"` and defaults to `5`.
In **Split height** mode, Settings labels `"fit"` as **Fit the display** and the engine caps numeric limits at what fits on each display.
In **Full height** mode, Settings labels `"fit"` as **No limit** and applies numeric caps without display-height capping, since stacked windows no longer divide vertical height.
The side where a maximized stacked window opens is an engine option, `[options].maximized_window_side`, which holds `"left"` or `"right"` and defaults to `"right"`.
Settings writes it as **Maximized stacked window opens**, and [Maximizing a window](release-scope.md#maximizing-a-window) records the behavior.
The adjacent column that receives focus when the focused window closes or its app quits is an engine option, `[options].focus_on_close`, which holds `"left"` or `"right"` and defaults to `"left"`.
Settings writes it as **When a window closes, focus**, and it falls back to the opposite neighbor at the end of a strip ([#562](https://github.com/samanyudas/miri/issues/562)).
The switch **Show peeking windows on shared display edges** writes `[options].shared_edge_slices`, as Sam decided in [#150](https://github.com/samanyudas/miri/issues/150).
Turning it on asks for Screen Recording permission, and the switch stays off without it.
If Miri finds the permission gone when it rechecks its setup, it turns the switch off and says why.
With it on, the engine shows a photo of each hidden window's slice on an edge next to another display, and a click or drag on that photo reaches the window.
The switch **Show pictures of windows** in the **Window overview** section writes `[overview].previews`, which is on by default ([#809](https://github.com/samanyudas/miri/issues/809)).
It has an effect only where macOS allows Screen Recording, and shows as off elsewhere.
Turning it on by hand asks for the permission, and unlike the switch above, a missing permission never changes the file.
With it off, the overview shows app icons and titles and captures nothing ([ADR 0002](../docs/adr/0002-limit-system-access.md#screen-recording-for-overview-previews)).
`[overview].live_previews` (default 4) limits how many cards show live pictures, and only the file changes it.
Settings > Layout exposes **When focusing a column** (`[options].auto_center`) with **Reveal on screen** (`false`, default), **Wide displays only** (`"wide"`), and **Always center** (`true`) ([#586](https://github.com/samanyudas/miri/issues/586)).
In **Wide displays only**, a display qualifies when its display bounds below the menu bar have an aspect ratio of at least 2:1 (`width >= 2 * height`, invariant to display scaling, Dock, and outer padding), so 21:9 and 32:9 ultrawides center automatically while 16:10 built-in and 16:9 standard displays keep normal reveal.
On a display where automatic centering is active (`true`, or `"wide"` on a qualifying display), strip ends can center, oversized columns clamp to cover the viewport without empty space, continuous swipes snap magnetically, and window-by-window swipes land one column at a time centered ([#748](https://github.com/samanyudas/miri/pull/748)).
On non-qualifying displays, normal reveal and swipe settling apply, and manual **Centre column** (`⌃⌥C`) remains available in every mode.
Existing TOML files with `auto_center = false` or `auto_center = true` keep their behavior.
The allowed gap range remains unresolved.
Fixed-pixel width presets are deferred to v2.
Confirm each additional key against the pinned engine before adding it to Miri's schema.

## Focus and pointer controls

The engine defaults `[options].focus_follows_mouse` and `[options].mouse_follows_focus` to `false`.
A configuration without these keys therefore keeps pointer-driven focus and pointer movement off after a restart or an upgrade.
Settings > General offers `focus_follows_mouse` as the switch **Focus window under pointer**, which is off by default and gives keyboard focus to the window under the pointer without scrolling the strip.
Sam accepted this switch on 28 November 2026 in [#573](https://github.com/samanyudas/miri/pull/573).
The engine also accepts `mouse_follows_focus = true`, which moves the pointer onto a window when a Miri command focuses it.
Such commands include focus shortcuts, Centre column, display focus, display moves, and virtual desktop switches.
A click, Cmd-Tab, an app bringing its own window forward, focus-follows-mouse, a new or closed window, and engine startup leave the pointer in place.
Sam chose this rule, niri's, on 7 November 2026 in [#339](https://github.com/samanyudas/miri/issues/339).
Settings > General offers the key as the switch **Move the pointer to windows that Miri focuses**, which is off by default.
Sam accepted this switch on 8 November 2026 in [#360](https://github.com/samanyudas/miri/issues/360).

Sam accepted inactive-window dimming on 3 December 2026.
It uses WindowServer per-window brightness.

| Key | Default | Behavior |
| --- | --- | --- |
| `[miri].dim_inactive_windows` | `false` | Darken unfocused windows across all displays. |
| `[miri].dim_inactive_percent` | `25` | Dimming strength (`10` to `80`). |
| `[decorations.inactive.dim].dim_floating` | `false` | Whether floating and Picture-in-Picture windows dim when unfocused. |

An opt-in focused window border is available in Settings > Layout (`[decorations.active.border]`), as Sam decided on 16 December 2026.

| Key | Default | Behavior |
| --- | --- | --- |
| `[decorations.active.border].enabled` | `false` | Draw a colored border around the focused window. |
| `[decorations.active.border].color` | `#4F6BF5` | Border color in `#RRGGBB` format (engine default `#FFFFFF` when omitted). |
| `[decorations.active.border].width` | `2.0` | Border width in points (`1.0` to `6.0` in Settings; file accepts `>= 0`). |

Keep pointer movement opt-in.

## Miri dock

Miri includes a custom dock with an enable or disable control.
The Miri dock is enabled by default (`[miri].miri_dock = true`) and can be turned off or back on in Settings > Layout without moving or resizing managed windows.
Dock placement (`[miri].miri_dock_placement`) supports `"top_left"`, `"left"`, `"right"`, and `"bottom"` (default `"bottom"`).
Horizontal placements render as a strip pill, while vertical placements pivot into a vertical side rail.
Dragging the dock's handle past the drag threshold reveals magnetic drop pockets on all four edges, snaps into the chosen edge on release, updates Settings immediately, and springs back if dropped outside every pocket.
Dock visibility (`[miri].miri_dock_visibility`) supports `"contextual_peek"` (default) and `"always"`.
Contextual peek stays hidden at rest and while typing, and appears during keyboard or trackpad strip navigation, window drags, and edge hover.
When inactive-window dimming is enabled for the dock (`[miri].miri_dock_dim_inactive = true`, default `false`), the dock chrome dims while keeping the focused ring and viewport lens distinguishable from dimmed off-screen slots.
The [Miri dock plan](release-scope.md#miri-dock) defines column representation and the unified Column Stack Picker for multi-window columns ([#777](https://github.com/samanyudas/miri/issues/777)).

## Gesture controls

Supported finger counts, defaults, direction, conflict handling, and retesting follow [Strip gestures](release-scope.md#strip-gestures).

The fields below are source-backed Paneru (`miri/v0.6.1`) configuration fields.
They do not by themselves encode Miri's verification status or conflict policy.

| Engine field | Accepted Miri behavior | Source behavior |
| --- | --- | --- |
| `[swipe.gesture].direction` | Follow finger movement by default, with a persistent reversal setting. | Source values are `"Natural"` and `"Reversed"`. |
| `[swipe.gesture].fingers_count` | Three fingers, four fingers, or Off, subject to the accepted enablement policy. | Exact-count interception starts at three fingers. Omission or zero disables it. |
| `[swipe.gesture].vertical` | Strip swipes are horizontal only. | Vertical interception defaults to disabled in non-Lua builds (enabled in standalone Lua builds). |
| `[swipe.gesture].window_landing` | Off for Continuous scrolling, on for Window by window scrolling. | The strip follows the fingers, then lands one column on from where the swipe began, once the fingers have moved it 5% of the display width or flicked, and never glides on with momentum. `haptics`, on by default, clicks the trackpad each time that column changes. |
| `[swipe.gesture].target` | The strip under the pointer by default, or the focused window's strip. | A swipe or modifier-scroll picks its strip when it starts and drives that strip until it lands, even if focus or the active display changes. `"pointer"` is the default. |
| `[swipe.scroll].window_step` | Off for Continuous scrolling, on for Window by window scrolling. | Each modifier-scroll wheel input focuses one adjacent column. Momentum adds no step, and repeats in the same direction within 180 ms are dropped. The modifier defaults to Option. |

`swipe_natural` is absent from this release.
Legacy `[options].swipe_gesture_fingers` and `[options].swipe_gesture_direction` are deprecated.
Source acceptance of a five-finger count does not add five-finger support to Miri v1.

Miri stores the choice in `[miri].strip_gesture` as `"off"`, `"three"`, or `"four"`, and the reversal in `[miri].reverse_swipe`.
It always writes `[swipe.gesture].direction` from the reversal and sets `[swipe.gesture].vertical` to `false`.
It writes `[swipe.gesture].fingers_count` only while the selected swipe is enabled or a gesture test is running, and removes it otherwise.
It writes `[swipe.gesture].overview_fingers` as 3 or 4 while **Window overview swipe** in Settings > Gestures is on, and removes it otherwise, which is the default.
A swipe up with that many fingers opens the window overview, and a swipe down goes to the window in the middle.
Settings > Setup reports a clash with Mission Control, App Exposé, Three Finger Drag, or the strip swipe, and the engine ignores the key when it equals the strip's finger count.
It removes the legacy `[options]` swipe keys, because the engine falls back to them and would keep a swipe on that Miri turned off.
Miri stores the scrolling choice in `[miri].strip_scrolling` as `"continuous"` or `"window"`, and writes `[swipe.gesture].window_landing` and `[swipe.scroll].window_step` from it.
A file without the key keeps Continuous scrolling.
Miri does not write `haptics` or `[swipe.scroll].modifier`, so the engine defaults of pulses on and Option apply, as Sam decided on 11 November 2026 ([#281](https://github.com/samanyudas/miri/issues/281)).
Miri removes `[swipe.gesture].paging`, because paging moves focus in steps while the strip stays still under the fingers, and it overrides `window_landing`.
Sam tried paging on 11 November 2026 and found it unnatural, since the windows do not move during the swipe.
The gesture test result is app state outside the file, so a file edit cannot mark a swipe as tested.
The effect of `vertical = false` on Mission Control and App Exposé swipes still needs hardware verification.

The accepted strip target for trackpad scrolling and keyboard commands is in [Multiple monitors](release-scope.md#multiple-monitors).
Miri stores the target in `[miri].swipe_target` as `"pointer"` or `"focused"`, and writes `[swipe.gesture].target` from it ([#212](https://github.com/samanyudas/miri/issues/212)).
Settings > Gestures offers it as **Swipe moves**, with **Under pointer** and **Focused window**.

The setup experience is recorded in [Setup](setup.md).

## Animation controls

Strip motion follows the display refresh rate.
Window slides and strip motions follow the critically damped spring (and column resizes a short quartic ease-out) recorded in [Interactions](release-scope.md#interactions).
Configurable spring duration and damping are [postponed](release-scope.md#postponed-work).
Miri follows the Reduce Motion and disable-animation behavior in [Interactions](release-scope.md#interactions).
The **Animate window movement** switch in Settings > Layout writes `[miri].animations`.
When the switch is off or Reduce Motion is on, Miri removes `[options].animation_speed`, and the engine then moves windows instantly.
The following option names, values, and behavior require validation in Miri before adoption.

| Proposed option | Proposed default | Behavior |
| --- | --- | --- |
| `animation_duration_ms` | `500` | Perceived spring duration in milliseconds. `0` disables animation. |
| `animation_damping` | `0.9` | `1.0` settles without overshoot. Lower values produce bounce. |

## Window rules and displays

Settings > Window Rules ([#569](https://github.com/samanyudas/miri/issues/569)) provides per-app and per-window rules for floating, keeping tiled, opening in the background, and assigning a target display, with specificity-first precedence and Settings-order tie-breaking.
Fixed strip slot rules remain unresolved and deferred.

Excluding individual displays from management is deferred to v2.
The proposed file key is `ignored_displays`.
The proposed **Configuration > Displays** control lets users turn management off for individual displays.
The display identifier format remains unresolved.
Windows on excluded displays would retain manual positioning.

Each managed display and native Space retains its own strip.
macOS System Settings controls display arrangement, scaling, resolution, and Spaces.
Display changes follow the accepted behavior in [Release scope](release-scope.md).

### Display layout policy

Sam accepted a display layout policy and a separate transfer preference in [#584](https://github.com/samanyudas/miri/issues/584) (implemented on `main`).
**Settings > Layout > Display changes** holds both controls.
One policy covers any number of monitors.

**When displays change** writes `[options].display_layout_policy`:

- `"restore"` (**Restore previous layout**), the default, keeps the behavior in [ADR 0008](../docs/adr/0008-follow-macos-space-migration-for-display-changes.md).
  Each display gets its columns and stacks back when it reconnects.
- `"keep"` (**Follow macOS**) leaves windows where macOS puts them and remembers no layout.
- `"rules"` (**Apply Window Rules**) applies the `[windows]` rules again to open windows after the display change settles, including each rule's `display`.
  It skips native full-screen windows and defers placement for hidden or minimized windows until they become visible.

**Reuse layout on a new display** writes `[options].portable_display_transfer`, which is off by default.
It applies only under `"restore"`.
An exact monitor match always wins: a display with the same UUID gets its own columns and stacks back.
At the end of a display change, transfer gives a layout that still waits for its display to a newly connected display that no saved layout claimed.
It prefers a display of the same kind, built-in or external, and then takes any.
A display that was already connected when the change began never takes a transferred layout.
The layout displaced most recently transfers first.
With transfer off, a different physical monitor gets no saved layout.

### Display in a window rule

A `[windows.<rule>]` table may hold `display`, which names the display its windows belong on.
It accepts `"built-in"` or `"builtin"`, `"external"`, `"main"` or `"primary"`, or a display's UUID or the name macOS shows.
Matching ignores case and surrounding spaces, and the engine rejects an empty value.
`"main"` is the display that holds the menu bar.
The engine places a matching window on that display when the window opens, and again after a display change under `"rules"`.
It does this only when the display is connected, so a rule never strands a window.
The **Display** picker in the Window Rules editor writes the key.
It offers **Any display**, the three kinds, each connected display (saving a UUID with numbered labels when multiple connected displays share a model name), and a saved display that is not connected.
A rule whose only effect is a display is valid.
The engine keeps a sliver of each hidden column at a free display edge, as [Setup](setup.md#arrange-and-select-displays) describes.

### Placement in a window rule

A `[windows.<rule>]` table may hold `floating` to control whether matching windows float or tile.
In Settings > Window Rules, creating a new rule with **All windows of this app** writes `title = ".*"` with no `identifier`, `subrole`, or `role` matcher, and **Keep tiled** writes `floating = false` (editing an existing rule preserves any `role` matcher already in the file).
An app-wide or global wildcard `floating = false` rule keeps ordinary resizable windows tiled, including when overriding a broader `floating = true` rule, while still letting auto-floating helper windows keep floating instead of tiling as ghost strip columns ([#596](https://github.com/samanyudas/miri/issues/596)).
Recognized all-windows wildcard title spellings for specificity are `".*"`, `"^.*$"`, and `""` (the empty pattern), while regex matching still applies so patterns like `"^.*$"` do not match titles containing a newline; any other `title` pattern counts as targeting a specific kind of window.
Auto-floating helper windows are non-resizable windows, windows kept above ordinary windows, and toolbar-less Finder windows showing a mounted disk image.
To force-tile a specific fixed-size, above-ordinary, or mounted disk image window by rule, use a kind-specific `floating = false` rule that narrows by `identifier`, `subrole`, `role`, or a non-wildcard `title` pattern (or toggle float manually for an individual open window).

## Shortcut configuration

Use the settings recorder for ordinary edits.
Allow several bindings per action and preserve user bindings across upgrades.
Conflict handling during recording follows [Binding customization](keybinding%20reference.md#binding-customization).
The selected defaults are in [Keybinding reference](keybinding%20reference.md).
Actions not covered there have no default shortcut, because Paneru's default configuration binds no keys.

Miri writes the default set to `[bindings]`, with the engine's command names as keys and its chord syntax as values.
The engine reads each key as command words split on `_`, so `window_focus_3` means `window focus 3`.
An unknown command name or unknown key name is skipped by the engine, while a bad modifier or an extra dash makes the engine reject the whole file.
Miri writes only command names the pinned engine parses.
Miri reports each of these as a configuration error in Settings and the menu bar, and changes nothing in the file until the user fixes it.
A short excerpt of the written table follows.

```toml
[bindings]
window_focus_west = ["ctrl+alt-leftarrow", "ctrl+alt-h", "ctrl+alt-a"]
window_focus_3 = "ctrl+alt-3"
window_step_grow = "ctrl+alt-equal"
window_stack_west = "ctrl+alt-leftbracket"
window_manage = "ctrl+alt-t"
```

`Sources/MiriCore/Bindings.swift` holds the full table, and [Engine mapping](keybinding%20reference.md#engine-mapping) lists the differences.
`[miri].default_bindings_version` records which defaults Miri has offered.
Miri adds a default only when the action has no binding and every chord it adds is free, and it never changes a user binding.
Miri offers each default once, so a binding the user deletes stays deleted.
Miri owns three application shortcuts under `[miri]`: `stop_shortcut` (absent means `ctrl+alt-q`), `find_window_shortcut` (absent means unbound), and `cheat_sheet_shortcut` (absent means `ctrl+alt-slash`, `[]` means unbound; [#801](https://github.com/samanyudas/miri/issues/801)).
Each supports standard conflict checks and per-chord `bindings_passthrough` app exclusions in Settings > Shortcuts, with engine bindings taking precedence over Stop, Stop over Find a window, and Find a window over Shortcut cheat sheet.
`[miri].cheat_sheet_hold` (`true` by default) controls whether holding exact `⌃⌥` alone for 500 ms opens the shortcut cheat sheet while Miri manages windows, independently of `[miri].cheat_sheet_shortcut` ([#801](https://github.com/samanyudas/miri/issues/801)).
The proposed `window_tabbed`, `window_wider`, `window_narrower`, `window_taller`, and `window_shorter` names are not engine commands.

## App settings and lifecycle

Store app-only settings, including launch at login and updates, in `[miri]`.
Launch at login is enabled by default.
`[miri].show_in_dock` stores the Show in Dock switch, and it is `true` by default.
An explicit stopped state persists across launches.
Window recovery after management ends follows [App controls and window recovery](release-scope.md#app-controls-and-window-recovery).

Miri checks for updates daily and asks before installing.
If users enable automatic updates, Miri installs updates silently in the background at startup.

The engine restores its layout after a start or crash restart.
The minimap is [postponed](release-scope.md#postponed-work), while full-height stacks (`[options].stack_layout`), the unified Miri dock picker, inactive-window dimming, and Settings > Window Rules are implemented on `main` (per-column floating tab bar overlays are dropped; [#777](https://github.com/samanyudas/miri/issues/777)).

## Open configuration decisions

Define validation ranges and error behavior for each additional setting before exposing it.
Confirm proposed defaults against Miri's engine and hardware checks.
Document app-only file keys when their schema is selected.
