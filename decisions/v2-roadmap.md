# V2 roadmap

Status: roadmap updated on 26 December 2026 with the final #574 decision (overview Option 3 in #809; Native Desktop commands dropped).
These entries do not expand v1 acceptance criteria.

## Scope boundary

Multi-monitor support belongs to v1 following Sam's revised scope decision.
Each physical monitor uses the same horizontal scrolling layout as the main display, with independent window order, focus, and scroll position.
Horizontal, vertical, and mixed arrangements that Sam can verify on real hardware are v1 requirements.
Reliable horizontal multi-monitor scrolling blocks the v1 release if it fails.
The accepted behavior is recorded in the [release scope](release-scope.md).
Display support is not deferred to this roadmap.

## Accepted v2 work

Sam accepted the Miri dock for v2 and deferred the other work below during the interview on 14 October 2026.

- The custom Miri dock is implemented on `main` (see [Miri dock](#miri-dock) for its toggle, placement, visibility, dimming, and window representation).
- On 25 December 2026 Sam accepted a public `miri` CLI for v2 ([#802](https://github.com/samanyudas/miri/issues/802)), bundled at `Contents/Resources/bin/miri` and linked by the Homebrew cask, and expanded it on 28 December 2026 to cover full app control and configuration for humans and AI agents.
  Each bundle's `miri` binary keeps `Miri.app` and `Miri Developer.app` isolated per bundle with no `--dev` flag: window commands, queries, and event streams talk directly to the bundle's engine Mach service (`io.github.samanyudas.miri.engine` vs `io.github.samanyudas.miri.dev.engine`), while app lifecycle, UI openers, and live configuration talk to the running app over an owner-only (`0600`) local Unix domain socket (`app.sock`) with offline `config.toml` fallback when the app is closed.
  It exposes allowlisted `miri window ...` commands (fire-and-forget exit `0`), versioned JSON queries (`miri query state|active|on-screen`), live NDJSON streaming (`miri subscribe [--count <N>]`), app lifecycle (`status`, `start`, `stop`, `restart`, `quit`), UI launchers (`open find-window|cheat-sheet|diagnostics|settings [page]`), full `settings` (`schema|list|get|set|reset`), `rules`, and `shortcuts` management, plus Raycast Script Command examples in [docs/cli.md](../docs/cli.md).
  `miri://` action routes, AppleScript / App Intents, and a TypeScript Raycast Store extension remain deferred.
- An on-demand shortcut cheat sheet HUD shows active Miri shortcuts on the active display without stealing focus or entering the tiling strip ([#801](https://github.com/samanyudas/miri/issues/801), accepted on 25 December 2026).
  Holding exact `⌃⌥` alone for 500 ms while Miri manages windows shows the sheet, keeps it open if `⇧` or `⌘` is added while `⌃⌥` remains held, hides it immediately on release, and cancels the hold on any key press, click, or scroll until both `⌃⌥` keys lift.
  Hold-`⌃⌥` is enabled by default via `[miri].cheat_sheet_hold` in Settings > Shortcuts, turns off while paused, and disables itself automatically while VoiceOver runs.
  A customizable toggle shortcut (`⌃⌥/` by default via `[miri].cheat_sheet_shortcut`) toggles the sheet while Miri manages windows (including under VoiceOver) and dismisses on a second press, `Escape` (intercepted temporarily without stealing focus or leaking `Escape` to the active app), or clicking outside.
  The sheet shows bound shortcuts only, collapses directional aliases and uniform `Jump to column 1-9` rows, hides chords excluded for the active app, respects Reduce Motion, and needs neither Screen Recording nor Input Monitoring permission.
- Portable display layouts carry a workspace between monitor setups, such as university, home, and work ([#584](https://github.com/samanyudas/miri/issues/584)).
  The goal is to help people resume work by carrying their window arrangement between those setups.
  Miri already restores the window layout on engine startup, with [limits for disconnected displays](../docs/limitations.md#finding-and-restoring-windows).
  The accepted **When displays change** setting, `[options].display_layout_policy`, chooses between restoring the previous layout, following macOS, and applying Window Rules.
  The separate **Reuse layout on a new display** preference, `[options].portable_display_transfer`, moves a disconnected display's layout onto a new display plugged in its place.
  One policy covers any monitor count, not separate rules for each transition.
  [Configuration](configuration.md#display-layout-policy) records the policies and how displays match.
- The minimap and fixed strip-slot rules are deferred from v1.
  Full-height stacks (`[options].stack_layout = "full_height"`) are implemented on `main` without a per-column tab bar, paired with the unified Column Stack Picker in Miri dock ([#777](https://github.com/samanyudas/miri/issues/777)).
  Settings > Window Rules ([#569](https://github.com/samanyudas/miri/issues/569)) is implemented on `main` for float/keep-tiled, open-in-background, and display targeting.
  Dragging a window into a stack moved into v1 on 19 October 2026.
  Dragging to reorder columns and dragging between displays moved into v1 on 20 October 2026.
  Inactive-window dimming moved into v1 on 3 December 2026.
- A guided tutorial could teach the strip and essential shortcuts on first run.
- On 26 December 2026 Sam chose Option 3 for the window overview in [#574](https://github.com/samanyudas/miri/issues/574) and tracked its acceptance criteria in [#809](https://github.com/samanyudas/miri/issues/809), built after [#807](https://github.com/samanyudas/miri/issues/807) upgrades the engine to Paneru `v0.6.1`.
  Miri adopts the upstream niri-style overview from [karinushka/paneru#477](https://github.com/karinushka/paneru/pull/477) (live ScreenCaptureKit previews up to 4 concurrent by default via `[overview].live_previews`, snapshots for the remaining cards, and the top-right floating shelf) with five Miri adaptations:
  - Remove upstream's automatic `CGRequestScreenCaptureAccess()` prompt on overview close and gate previews behind an off-by-default Settings switch (showing icon and title cards over the desktop wallpaper with no app window captured when off, and nothing at all when ungranted), as evaluated in [ADR 0002](../docs/adr/0002-limit-system-access.md#screen-recording-for-overview-previews).
  - Trigger via a default keyboard shortcut and menu bar control first, keeping the trackpad overview swipe (`[swipe.gesture].overview_fingers`) opt-in in Settings > Gestures with Setup clash checks against Mission Control, App Exposé, and Miri's strip swipe.
  - Show one zoomed-out row per display fitted to the strip (using upstream's Fit-All zoom as a reference instead of multi-row virtual workspace scaling), with a minimum card size and horizontal panning for long strips.
  - Use Miri's existing ScreenCaptureKit capture path for non-streaming snapshots instead of deprecated `CGWindowListCreateImage`.
  - Keep window titles visible on preview cards, respect Reduce Motion and **Animate window movement**, and support VoiceOver, `Return`, and `Escape`.
- Grid monitor arrangements and the maximum supported display count move from v1.
  The target is eight displays, the most that Apple documents for any current Mac.
  A 3x3 grid needs nine displays and therefore exceeds that limit.
- Five-finger strip gestures are deferred from v1.
  The pinned engine's acceptance of the finger count does not establish usable hardware behavior.
- Focus borders, display exclusions, fixed-pixel presets, and animation tuning are excluded from v1.
  Sam accepted these deferrals in the subsequent design-tree interview on 14 October 2026.
  On 5 November 2026 Sam moved Hyper key recording into v1 ([#302](https://github.com/samanyudas/miri/issues/302)).
  On 8 November 2026 Sam moved the switch that moves the pointer to windows that Miri focuses into v1 ([#360](https://github.com/samanyudas/miri/issues/360)).
  On 28 November 2026 Sam moved the switch that focuses the window under the pointer into v1 ([#573](https://github.com/samanyudas/miri/pull/573)).
  Their deferral does not commit to implementing every proposal in v2.

### Stack foreground mode

Sam settled the overlapping-stack behavior for [#84](https://github.com/samanyudas/miri/issues/84) and [#549](https://github.com/samanyudas/miri/issues/549) on 26 November 2026.

- In v2, keeping the last-selected stack window in front after focus leaves it is the single default behavior with no Settings toggle.
- It uses stationary frames (Option 3): the selected window stays raised in front of its stack mates at its existing on-screen frame without shifting other windows vertically, capping window height, or spilling off the bottom of the display.
- This relaxes `#84`'s earlier requirement that every lower member's top bar remain uncovered while an upper window is retained in front.
- Miri draws no floating stack overlay and shaves no height off stacked windows.
  The always-on v2 [Miri dock](#miri-dock) identifies stacked columns even when a retained front window fills 100% of the column height.

## Dropped ideas

Sam dropped Paneru's virtual workspaces on 1 November 2026.
A virtual workspace is an extra strip within one native macOS Space.
macOS Spaces already give each display several strips, because Miri keeps a separate strip for each Space.
Virtual workspaces stay turned off, with their commands and menu bar indicator hidden.

Sam dropped Paneru's Native Desktop commands (`desktop focus`, `move`, `send`, `create`, `destroy`, `reorder`, `swap`, `pin`, `unpin`, `assign`, and `[windows]` desktop rules) on 26 December 2026 ([#574](https://github.com/samanyudas/miri/issues/574)).
Starting with macOS 27.3, `WindowManager` rejects the private `SLSBridged*Operation` calls that those commands depend on when SIP is enabled (upstream Paneru `d800f184`), and Miri keeps SIP enabled ([ADR 0002](../docs/adr/0002-limit-system-access.md)).
Virtual workspaces stay dropped because macOS Spaces still give each display several strips.
Reconsider sending a single window to another Desktop only if a route that does not rely on `SLSBridged*Operation` passes an [ADR 0002](../docs/adr/0002-limit-system-access.md) evaluation.

Sam dropped the per-column floating tab bar UI on 23 December 2026 ([#777](https://github.com/samanyudas/miri/issues/777), replacing closed [#774](https://github.com/samanyudas/miri/pull/774)).
Per-column floating overlays duplicate Miri dock, collide with app titlebars and browser tabs, shave column height, and add ongoing frame-sync complexity.
Instead, Settings > Layout > Stacks offers **Stack layout** (**Split height** default, or **Full height** where every multi-window stack gives the active window 100% column height), paired with the unified Column Stack Picker in Miri dock, `Control-Option-Up/Down` stack cycling, vertical dock scroll, and Find a Window.

Sam dropped the overflow-stack real-window overview ([#80](https://github.com/samanyudas/miri/issues/80)) on 26 November 2026.
The always-on v2 [Miri dock](#miri-dock), `Control-Option-Up/Down` stack cycling, and v2 Window Search already let users see and reach hidden stacked windows without moving or resizing live windows.
Accessibility cannot scale real windows down like Mission Control, so spreading unscaled windows across a display still overlaps heavily and triggers reflows on every open and close.

## Miri dock

Sam requested a custom Miri dock for v2 on 14 October 2026.
The visual reference is Sam's supplied image, `Screenshot 2026-10-14 at 12.25.28.png`.
It shows a horizontal row of rounded app-icon entries and a highlighted focused entry.

The Miri dock is enabled by default (`[miri].miri_dock = true`) and can be toggled in Settings > Layout ([#587](https://github.com/samanyudas/miri/issues/587)).
It frames the visible run of columns in a viewport lens, highlights the focused column, dims off-screen side entries, softens partly visible edge columns, and supports inactive-window dock dimming (`[miri].miri_dock_dim_inactive`) as a separate visual state.
It supports **Top left**, **Left**, **Right**, and **Bottom** placement (`[miri].miri_dock_placement`) in Settings or via magnetic edge-drag repositioning, pivoting into a vertical side rail on the left and right edges.
Its visibility mode (`[miri].miri_dock_visibility`) defaults to **Contextual peek** (hidden at rest and while typing; revealed during keyboard or trackpad strip navigation, window drags, and edge hover) with an **Always visible** option.
The custom Miri dock is separate from the macOS Dock and Miri's app icon within the macOS Dock, and works without Screen Recording permission.
These requirements do not expand v1 scope.

### Strip position

Scott Jenson's desktop UX talk uses spatial memory to help people find windows by where they last saw them.
At a glance, the dock should show which column has focus, which columns are visible, and what is off-screen to the left and right.
Prototype the minimap in the dock before deciding whether it needs a separate surface.

### Representation of windows

On 23 December 2026 Sam replaced the earlier split per-app picker and 3-app icon cap with one unified Column Stack Picker ([#777](https://github.com/samanyudas/miri/issues/777)).
The dock uses one entry per column, in scrolling-strip order.
A single-window column shows its app icon, focuses the window on click, and shows a hover tooltip.
A multi-window column (any count, same app or mixed apps, in Split height or Full height mode) shows overlapping cards for a same-app stack or one overlapping icon per distinct app with no 3-app cap and no `+N` special-case UI.
Clicking an unfocused stacked column focuses that column's active window in one click.
Hovering any stacked column slot, or clicking it when already focused, opens one unified Column Stack Picker listing every window in that column in stack order, showing each window's app icon, title, and app name when the column mixes apps.
The picker is a list, which Sam chose over an icon row and window previews on 23 December 2026, because every title is readable at once.
The focused window's row has an accent tint and an **Active** label, and the header gives the window count, with the app's name when the stack holds one app.
Clicking any row focuses that exact window in one step.
If the same app has windows in separate columns, its icon appears in each corresponding column entry.
This representation preserves column positions while giving every stack one consistent interaction model.

The Miri dock is now implemented with an enable/disable toggle, placement, visibility, hide delay, and inactive dimming controls in Settings > Layout ([#585](https://github.com/samanyudas/miri/issues/585), [#587](https://github.com/samanyudas/miri/issues/587), [#777](https://github.com/samanyudas/miri/issues/777)).
When a title is too long for the picker, truncate it in the middle and keep the full title available.
For example, `Miri … fileA.swift` and `Miri … fileB.swift` keep the filenames visible.
Window selection remains distinguishable when titles are identical or unavailable, adding a secondary stack-position label (alongside the app name in mixed-app columns) to disambiguate same-app entries.
The picker design respects Miri's screen-capture boundary in [ADR 0002](../docs/adr/0002-limit-system-access.md), which allows only the opt-in edge slices.

## Candidate quality-of-life improvements

Sam deferred further quality-of-life improvements to v2 without selecting the complete feature list.
The following candidates need a scope decision.

- Multi-step focus history (**Focus back** and **Focus forward**, 100-visit history) is now implemented on `main` ([#588](https://github.com/samanyudas/miri/issues/588)), alongside [**Focus previous window**](keybinding%20reference.md#navigation-and-movement).
- Recheck background drag and drop when changing pointer focus or strip scrolling.
  Drag a file or text from a visible, unfocused window into another visible window.
  The drop should reach the destination app without Miri moving either window or scrolling the strip during the drag.
  Use the Finder-to-TextEdit image drop as a regression check with **Focus window under pointer** both off and on.
- A focus border could identify the focused window (inactive-window dimming is implemented on `main`).
- Gesture controls beyond v1's three fingers, four fingers, Off, and persistent direction reversal remain candidates.
- Fixed strip-slot placement rules remain a candidate for future window rules.
- Additional automation beyond the v2 `miri` CLI ([#802](https://github.com/samanyudas/miri/issues/802)) - including `miri://` action routes, AppleScript / App Intents, and a TypeScript Raycast Store extension - remains deferred.

The accepted deferrals above determine which candidates are excluded from v1.
Each remaining candidate needs an explicit scope decision before implementation.
