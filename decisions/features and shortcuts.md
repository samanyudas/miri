# Features and shortcuts

Status: Miri product proposals, with accepted release boundaries recorded separately.

The [release scope](release-scope.md) records what Sam accepted, postponed, and dropped.
A feature described below is not a commitment to build it.
Miri's native app interface is designed and built from the ground up for this project.
The app bundles a pinned Paneru-based engine.
Implementation and test status lives in [PROGRESS.md](../PROGRESS.md), not in this document.

## Use a horizontal strip of columns

Keep windows side by side on a strip that extends beyond the display.
Opening a new window inserts it beside the focused window.
Existing windows retain their widths.

Give each managed display and each macOS Space its own strip.
Keep column order, widths, stacks, focus, and scroll position independent between displays.
Restore column order, widths, stacks, and maximized windows after restarting.

Keep scrolled windows on their assigned displays without macOS relocating them.
The engine keeps a sliver of each hidden column at a free display edge, and tucks it past a free bottom corner at an edge shared with another display.
See [Display arrangement and edge behavior](setup.md#arrange-and-select-displays).

When focus changes, scroll far enough to reveal the focused window.
Automatic centering follows [Interactions](release-scope.md#interactions).
The proposed `never` automatic centering mode remains unselected.

This layout preserves useful window sizes as more apps open.
It also makes the horizontal order of windows predictable.

## Support stacks and floating windows

Allow several windows to share a column as a vertical stack.
Users can move a window into either neighboring column, reorder windows vertically, adjust heights in Split height mode, and pop a window into a separate column.

Settings > Layout > Stacks offers **Stack layout** (`Split height` default, or `Full height`), where **Full height** gives the active window 100% column height without a per-column floating tab bar overlay ([#777](https://github.com/samanyudas/miri/issues/777)).
Users switch between stacked windows using `Control-Option-Up/Down`, vertical dock scroll, the unified Column Stack Picker in Miri dock, and Find a Window.
Per-column floating tab bar overlays are dropped.

Allow users to float or unfloat a window.
Automatic floating and access to floating windows follow [Interactions](release-scope.md#interactions).
Settings > Window Rules ([#569](https://github.com/samanyudas/miri/issues/569)) provides per-app and per-window rules for floating, keeping tiled, opening in the background, and target display assignment.

## Support keyboard, trackpad, and mouse input

Use Control-Option as the default keyboard modifier.
Support the arrow keys, Vim keys, and W, A, S, and D for every directional action.
Add Shift to directional bindings to move windows rather than change focus.

Let users record new shortcuts and assign multiple bindings to an action.
Preserve existing shortcuts during upgrades.
Handle recording conflicts as described in [Binding customization](keybinding%20reference.md#binding-customization).
Support non-US keyboard layouts.

Horizontal strip gestures follow [Strip gestures](release-scope.md#strip-gestures).
In Continuous scrolling, the strip follows the fingers and settles at the nearest column on release.
In Window by window scrolling, the strip also follows the fingers, then lands on one window, as [Settling after a swipe](release-scope.md#settling-after-a-swipe) describes.

Clicking a window changes focus.
Dragging a window follows [Dragging windows](release-scope.md#dragging-windows).

Settings > General > Pointer has a switch, off by default, that focuses the window under the pointer ([#573](https://github.com/samanyudas/miri/pull/573)).
Settings > General > Pointer also has a switch, off by default, that moves the pointer to windows that Miri focuses ([#360](https://github.com/samanyudas/miri/issues/360)).

The selected default bindings are in [Keybinding reference](keybinding%20reference.md).
Directional monitor navigation is required, with accepted bindings in the keybinding reference.

## Provide visual feedback and layout controls

The minimap is [postponed](release-scope.md#postponed-work), while inactive-window dimming and an opt-in focused window border (`decorations.active.border.*`) are implemented in Settings > Layout.
The proposed minimap shows the current position while users navigate, then fades out.
The fade delay and duration remain unresolved.

Miri includes an optional custom dock that can be enabled or disabled.
The Miri dock is enabled by default.
The Miri dock dims when inactive-window dimming is enabled.
A stack containing windows from multiple apps shows all distinct app icons in its dock entry with no 3-app cap or `+N` badge, and every multi-window column opens one unified Column Stack Picker on hover or repeat click ([#777](https://github.com/samanyudas/miri/issues/777)).
The [Miri dock plan](release-scope.md#miri-dock) defines column entries and the unified Column Stack Picker.

Offer configurable width presets, a maximize toggle, width adjustments, height adjustments, and equal heights within a stack.
Reserve Dock space as described in [Interactions](release-scope.md#interactions).
Allow separate gaps between windows and at display edges, including zero gaps.

Window slides and strip motions follow the engine's critically damped spring (preserving velocity smoothly across mid-flight target changes, landing from rest in about 237 ms at Miri's animation speed), while column resizes follow a short quartic ease-out (~100 ms).
Synchronize animation with the display refresh rate.
User-configurable duration and damping controls are [postponed](release-scope.md#postponed-work).
Follow the Reduce Motion and disable-animation behavior in [Interactions](release-scope.md#interactions).

Apply valid settings as users change them.
Provide the controls in a native settings window.
Keep Miri's own windows, such as Settings and Set Up Miri, above other apps' windows, like Picture-in-Picture, so that a window that scrolls into view or takes focus never covers them ([#435](https://github.com/samanyudas/miri/issues/435)).
Migrate configuration as described in [Release scope](release-scope.md#configuration).

## Respect macOS window behavior

Avoid taking focus or scrolling the strip when a background app opens a window.
Leave native fullscreen windows unmanaged.
Verify their return to the original column when they leave fullscreen.

Excluding individual displays from management is [postponed](release-scope.md#postponed-work).
Miri starts management after Accessibility permission is granted, unless the user left Miri stopped.
Launch at login is offered and enabled by default.

Use macOS Accessibility permission to move other apps' windows.

## Keep the interface native and the engine responsive

Build Miri's app interface with SwiftUI and AppKit where needed.
Provide native settings controls so ordinary setup does not require file editing.

Run the Paneru-based engine as a separate helper process inside `Miri.app`.
Handle shortcuts in the engine so navigation does not wait for the settings interface.
Keep the engine idle between events, such as window changes and shortcut input.
Active gestures and animations still require updates until they settle.

Settings visibility, Stop, Quit, and window recovery follow [App controls and window recovery](release-scope.md#app-controls-and-window-recovery).

## Provide signing and privacy guarantees

Sign the distributed app with a Developer ID and notarize it with Apple.
Require only Accessibility permission for window management.
Ask for Screen Recording permission only when the user turns on **Show peeking windows on shared display edges**, **Slide pictures of windows**, or **Show pictures of windows** in Settings > Layout.
Avoid kernel extensions, system modifications, and SIP changes.

Keep window management local to the Mac.
Require no account and collect no app telemetry.
Do not capture or read screen contents, except the opt-in Screen Recording features that [ADR 0002](../docs/adr/0002-limit-system-access.md) allows (in current code, **Find a Window** in `Sources/Miri/WindowPicker.swift` also captures an in-memory thumbnail of the selected window when Screen Recording is already granted).
Do not transmit window-management data.
Signed release builds connect only for Sparkle 2 updates (as recorded in [Release scope](release-scope.md)) and Kelviq license activation, validation, deactivation, and localized license prices when the license sheet opens.

Preserve Paneru's required copyright and MIT license notices alongside Miri's and the Paneru fork's AGPL-3.0-or-later license.

## Expose app controls and automation

Provide menu bar controls and an app icon in the macOS Dock that open Miri's settings.
The Dock icon is on by default, and Settings > General can hide it.
Miri follows that setting every time it starts, however it starts, and every time the setting changes.
Provide start, stop, restart, update, and diagnostic controls.

Miri includes a setup checker and access to the engine log.
Unavailable checks follow [Conflicts and setup checker](release-scope.md#conflicts-and-setup-checker).
Diagnostics follow [Privacy and diagnostics](release-scope.md#privacy-and-diagnostics).
Miri restarts the engine after an isolated crash.
Three crashes within five minutes stop automatic retries and expose a manual restart control.

The guided shortcut tutorial is [postponed](release-scope.md#postponed-work).
Choose the shortcuts it teaches when designing that tutorial.

Miri has a public `miri` CLI ([#802](https://github.com/samanyudas/miri/issues/802)), bundled at `Contents/Resources/bin/miri` and linked by Homebrew.
It keeps `Miri` and `Miri Developer` isolated per bundle with no `--dev` flag: allowlisted `miri window ...` commands, `miri query state|active|on-screen`, and `miri subscribe` talk over direct engine Mach IPC, while app lifecycle (`status`, `start`, `stop`, `restart`, `quit`), UI launchers (`open`), and full `settings`, `rules`, and `shortcuts` commands talk to `Miri.app` over an owner-only local Unix socket (`app.sock`) with offline `config.toml` fallback, alongside Raycast Script Command examples in [docs/cli.md](../docs/cli.md).
`miri://` action routes, AppleScript / App Intents, and a TypeScript Raycast Store extension remain deferred.

## Open decisions

- Choose the shortcuts taught on first run and the minimap fade timing.
- Decide later whether deferred automation surfaces (`miri://` action routes, AppleScript / App Intents, or a TypeScript Raycast Store extension) are needed beyond the `miri` CLI.
- Verify animation, focus, gesture, and window-rule behavior in Miri before treating proposals as tested behavior.
