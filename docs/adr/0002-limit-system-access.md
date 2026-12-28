---
status: accepted
---

# Limit system access

Miri requires Accessibility permission and keeps System Integrity Protection (SIP) enabled.
Features that require additional permissions or SIP changes do not meet these boundaries, except the three opt-in Screen Recording uses below.
Undocumented macOS APIs require individual evaluation of their compatibility risks and fallback behavior before adoption.
This permits evaluating undocumented APIs without treating them as approved dependencies.

## Screen Recording for edge slices

Sam allowed one opt-in Screen Recording use in [#150](https://github.com/samanyudas/miri/issues/150) on 28 October 2026.
With displays side by side, a hidden column cannot leave a slice of its window on the edge the displays share, because macOS would move that window to the other display.
The engine instead shows a photo of the slice the window would show there.
The engine takes these photos, and the engine runs as a child process of `Miri.app`.

The **Show window contents on edges next to another display** switch in Settings > Layout controls this use.
It is off by default, and it writes `[options].shared_edge_slices`.
Turning it on asks macOS for Screen Recording permission.
Without the permission, the switch stays off.

The engine photographs the whole of each window that is hidden behind or crossing an edge next to another display, so the photo can stand in for the window while it slides across that edge.
It shows a photo only where the real window cannot show.
It photographs no other window or part of the screen, keeps the photos in memory only, and sends nothing off the Mac.
It keeps a window's last photo until the window closes or the switch turns off.
With the switch off, Miri does not capture the screen.
Whether macOS attributes the engine's captures to the permission of `Miri.app` must be checked on the signed bundle, as the [permission prototype](../prototypes/helper-permission.md) did for Accessibility under [ADR 0009](0009-run-the-engine-as-a-helper-process.md).

## Screen Recording for picture slides

Sam allowed a second opt-in Screen Recording use in [#509](https://github.com/samanyudas/miri/issues/509) on 23 November 2026, on the `exp/spring-on-main` experiment.
Apps take the positions the engine writes on their own time, so the windows of one strip move out of step and a strip move looks choppy.
With this use, a keyboard strip move or a strip swipe instead slides pictures of the strip's windows on a cover over the display, and moves the real windows once, under the cover, when the pictures land.
A press on a picture reaches its window once the window is in place.

The **Slide pictures of windows** switch in Settings > Layout controls this use.
It is off by default, and it writes `[options].slide_window_pictures`.
Turning it on asks macOS for Screen Recording permission.
Without the permission, the switch stays off, and strip moves move the real windows as before.

The engine keeps a picture of every window of each display's active strip, and one picture of each display without those windows and without the engine's own windows.
It refreshes them one at a time in the background: the focused window every second, other windows every 6 seconds, and each display every 20 seconds.
It takes no picture while a cover shows, while animation is off, or while macOS Reduce Motion is on.
It keeps the pictures in memory only, sends nothing off the Mac, and drops them all when the switch turns off or the permission goes away.
A picture freezes the window's contents for the length of a slide, about a quarter of a second.

## Screen Recording for overview previews

Sam allowed a third opt-in Screen Recording use for v2 in [#574](https://github.com/samanyudas/miri/issues/574) on 26 December 2026, tracked in [#809](https://github.com/samanyudas/miri/issues/809).
Miri's one-row window overview zooms out a display's strip into window cards and a top-right floating shelf so users can pick a window by sight.
Without Screen Recording permission, macOS does not expose other apps' window contents.

A dedicated switch in Settings > Layout controls window previews in the overview.
It is off by default.
Turning it on asks macOS for Screen Recording permission.
Opening or closing the overview must never call `CGRequestScreenCaptureAccess()` automatically on its own (removing upstream `v0.6.1`'s `screen_capture::request_once()` call in `src/ecs/overview.rs`).
Without the permission, the switch stays off.

With the switch on and Screen Recording granted, the engine captures window previews only while the overview is open: up to four concurrent live `ScreenCaptureKit` streams (`[overview].live_previews`, prioritizing the focused window and its neighbors) and `ScreenCaptureKit` snapshots for the remaining tiled cards and floating shelf.
Upstream `v0.6.1` uses `CGWindowListCreateImage` (deprecated since macOS 14) for static snapshots.
Miri replaces those snapshots with its existing `ScreenCaptureKit` capture path so the feature does not depend on a deprecated capture API.
Active live streams briefly show macOS's system Screen Recording indicator while the overview is open.
All streams stop and in-memory captures are released when the overview closes, when the switch turns off, or when permission is revoked, and nothing is written to disk or sent off the Mac.

The overview's background is the blurred desktop wallpaper.
On 28 December 2026 Sam decided that Miri photographs the wallpaper for it whenever Screen Recording is already granted, also with the switch off.
The photo holds only the window that macOS draws the wallpaper in, never an app's window, and Miri takes one for each display each time the overview opens.
Reading the wallpaper's file instead does not work for a picture in Downloads, Documents, or another guarded folder without a macOS permission question, nor for a moving wallpaper.
A small, blurred copy stays in memory for the next opening.

Fallback:
- With the switch off, the overview captures no app window and renders cards with each window's app icon and title over the wallpaper.
- Without Screen Recording permission, it captures nothing at all, never asks for the permission, and reads the wallpaper's file only if macOS allows that without a question.
  Otherwise macOS itself blurs what is on the display behind the overview, windows included, which needs no permission and gives Miri no picture.
  Sam ruled out an invented background on 28 December 2026.
- If a live stream fails to start, that card falls back to a static snapshot or an icon-and-title card while keyboard and pointer selection continue unchanged.

## SkyLight window brightness for inactive-window dimming

Sam approved per-window inactive dimming via `SLSSetWindowListBrightness` for v1 on 3 December 2026 after comparing it side by side with Paneru's cutout overlay on macOS 27.
`SLSSetWindowListBrightness` is an undocumented private SkyLight API that darkens individual window backing surfaces inside WindowServer without additional permissions or SIP changes.
Compared with an `NSFloatingWindowLevel` cutout overlay, it avoids scroll and swipe flicker, preserves rounded corners and shadows, and avoids z-order collisions with floating windows and popovers.

The **Dim unfocused windows** switch in Settings > Layout controls this use.
It is off by default, writes `[miri].dim_inactive_windows` and `[decorations.inactive.dim].opacity`, and pairs with a **Dim floating and Picture-in-Picture windows** switch (`[decorations.inactive.dim].dim_floating`, off by default).

Fallback and crash recovery:
- If `SLSSetWindowListBrightness` fails or is unavailable on a future macOS release, the engine logs the failure at debug level and windows stay at normal brightness while all window management continues unchanged.
- Because WindowServer retains a window's brightness level across an abrupt `SIGKILL` of the engine helper, the engine resets brightness to `0.0` on clean exit and on startup when dimming is off, and `Miri.app` dynamically calls `SLSSetWindowListBrightness(..., 0.0)` inside `WindowRestorer.recover()` whenever the engine stops or crashes.
