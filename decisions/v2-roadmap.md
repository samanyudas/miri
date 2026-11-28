# V2 roadmap

Status: roadmap updated with the overview and Native Desktops on 29 November 2026.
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

- An optional Miri dock is enabled by default and can be disabled or enabled again.
  When inactive-window dimming is enabled, the Miri dock dims too.
  A stack containing windows from multiple apps shows multiple app icons in its dock entry.
  See [Miri dock](#miri-dock) for the accepted scope and window representation.
- Portable display layouts could carry a workspace between monitor setups, such as university, home, and work.
  A persistent setting would choose between restoring the previous layout, keeping the current layout, and applying saved window restoration rules.
  A separate setting would control whether layouts transfer to different physical monitors.
  This work depends on a Paneru interface that moves a strip to a chosen display.
  Display changes require one rule for any monitor count, not separate rules for each transition.
- Tabbed columns, the minimap, inactive-window dimming, and advanced window rules are deferred from v1.
  Dragging a window into a stack moved into v1 on 19 October 2026.
  Dragging to reorder columns and dragging between displays moved into v1 on 20 October 2026.
- A guided tutorial could teach the strip and essential shortcuts on first run.
- On 29 November 2026 Sam moved two features that upstream Paneru added after `v0.5.3` into v2 ([#574](https://github.com/samanyudas/miri/issues/574)).
  The overview zooms out to show every window in the strip as a card.
  Native Desktop commands switch, create, close, reorder, and swap macOS Desktops, and move, send, or pin windows to them.
  How much of each feature Miri adopts stays open until v2 work starts.
  Before build work starts, an amendment to [ADR 0002](../docs/adr/0002-limit-system-access.md) must evaluate each new Screen Recording use and each private SkyLight write that the chosen form needs.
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

## Dropped ideas

Sam dropped Paneru's virtual workspaces on 1 November 2026.
A virtual workspace is an extra strip within one native macOS Space.
macOS Spaces already give each display several strips, because Miri keeps a separate strip for each Space.
Virtual workspaces stay turned off, with their commands and menu bar indicator hidden.

## Miri dock

Sam requested a custom Miri dock for v2 on 14 October 2026.
The visual reference is Sam's supplied image, `Screenshot 2026-10-14 at 12.25.28.png`.
It shows a horizontal row of rounded app-icon entries and a highlighted focused entry.

The Miri dock is enabled by default and has an enable or disable control.
It dims when inactive-window dimming is enabled and shows multiple app icons for mixed-app stacks.
The custom Miri dock is separate from the macOS Dock and Miri's app icon within the macOS Dock.
These requirements do not expand v1 scope or establish implemented behavior.

### Representation of windows

Following Sam's "continue" response, the same-app recommendation is recorded as the v2 design.
The dock uses one entry per column, in scrolling-strip order.
A stack's entry contains one icon per distinct app.
If a stack contains several windows from the same app, that app's icon shows a window-count badge.
For example, a stack with two Safari windows and one Terminal window shows Safari with a `2` badge beside Terminal.
Selecting an app icon with several windows opens a picker that identifies each window by its title.
Selecting a window in the picker focuses that specific window.
If the same app has windows in separate columns, its icon appears in each corresponding column entry.
This representation preserves column positions while distinguishing windows that share an app icon.

Sam selected On by default for the Miri dock.
Dock placement, click behavior for single-window entries, and exact dimming appearance remain open.
Window selection must remain distinguishable when titles are identical or unavailable.
The picker design must respect Miri's screen-capture boundary in [ADR 0002](../docs/adr/0002-limit-system-access.md), which allows only the opt-in edge slices.

## Candidate quality-of-life improvements

Sam deferred further quality-of-life improvements to v2 without selecting the complete feature list.
The following candidates come from Miri's design documents and are not accepted v2 requirements.

- A minimap could show the current position in the strip.
- A focus border and inactive-window dimming could identify the focused window.
- Gesture controls beyond v1's three fingers, four fingers, Off, and persistent direction reversal remain candidates.
- Per-app rules could control floating windows and strip placement.
- Automation could expose commands through a CLI, a URL scheme, or Raycast.

The accepted deferrals above determine which candidates are excluded from v1.
Each remaining candidate needs an explicit scope decision before implementation.
