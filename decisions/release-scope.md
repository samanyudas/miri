# Release scope

Status: accepted direction from Sam's design interview on 13 and 14 October 2026.
The [app acceptance checklist](app-acceptance-checklist.md) records checks derived from accepted app behavior.

## Product purpose

Miri provides an app interface for a scrolling window manager.
Its native app interface is designed and built from the ground up for Miri.
Sam intends to use it daily and release it publicly as free and open-source software.
The interface addresses Sam's dissatisfaction with Paneru's existing UI.

## App and engine

Miri runs a window manager through a Mac app.
It bundles a pinned Paneru-based engine.
Changes to the engine focus on app integration, isolation, and verified compatibility fixes.
Compatibility fixes are contributed upstream where possible instead of establishing a permanent Paneru fork.
Miri pins the latest Paneru release tag, updated to `v0.6.1` (originally `v0.5.2` on 14 October 2026), plus any Miri patches.
Miri upgrades one release tag at a time, after a multi-monitor regression check on Sam's hardware.
The engine runs as a separate helper process inside `Miri.app`, as recorded in [ADR 0009](../docs/adr/0009-run-the-engine-as-a-helper-process.md).

### App controls and window recovery

The app provides start and stop controls, permission guidance, gap settings, width presets, shortcut editing, and access to logs.
The settings interface uses SwiftUI, with AppKit where needed, and provides menu bar controls.
Closing settings keeps window management running.
Stop pauses management, and Quit Miri stops both the app and its engine.
All managed windows must remain accessible after Miri stops, quits, or experiences an unrecoverable engine failure.
Never leave windows stranded off-screen.
The app acceptance checklist covers these controls and their failure behavior.

### Signing, distribution, and updates

Miri ships as a disk image signed with an Apple Developer ID and notarized by Apple.
Sparkle provides automatic updates, which also deliver engine upgrades.
A Homebrew cask is also offered.
By default, Miri checks for updates daily and asks before installing.
If the user enables automatic updates, Miri installs updates silently in the background at startup.

Sam enrolls in the Apple Developer Program before the first public release.
Development builds sign with the Miri Developer Local Signing identity when it exists, and ad-hoc otherwise.

The bundle ID is `io.github.samanyudas.miri`, and the engine helper uses `io.github.samanyudas.miri.engine`.
Development builds are named **Miri Developer** and use `io.github.samanyudas.miri.dev` and `io.github.samanyudas.miri.dev.engine`.
The separate identity keeps their Accessibility entry, preferences, and Launch Services identity apart from an installed release.
A contributor can therefore keep the released Miri installed in Applications next to a development build.
Development builds sign with a stable local identity when one exists, so their Accessibility grant survives rebuilds.
Sam accepted this on 14 October 2026.

The `samanyudas/miri` repository is public.
The AGPL requires the source to be public by the time any binary is distributed.

### Privacy and diagnostics

Miri sends no telemetry or window-management data off the Mac.
Update checks and downloads use the network.
Logs stay local, and a **Review Diagnostics…** control prepares information for GitHub issues.
Diagnostics include versions, monitor setup, permission status, engine status, and redacted logs.
Window titles, document paths, usernames, and raw configuration are excluded by default.
Miri provides a preview before copying.

### Default shortcuts and layout

Default shortcuts follow the [keybinding reference](keybinding%20reference.md).
Actions it does not cover have no default shortcut, because Paneru's default configuration binds no keys.

Default width presets are `[0.25, 0.33, 0.5, 0.66, 0.75]`, and the inner and outer gaps are 8 points each.
The width preset list uses Paneru's `[options].preset_column_widths` key.
Miri writes half the inner gap as per-window padding and the rest of the outer gap as display padding.
New windows start at 50% of the display's tiling area, as wide as the 50% width preset, so two new windows fit side by side.
Existing windows retain their widths.
Each width or height adjustment changes the size by five percentage points of the display's corresponding dimension, subject to window size constraints.

### Startup and crash recovery

Opening Miri starts window management after Accessibility permission is granted.
An explicit stopped state persists across launches.
Settings offer launch at login, enabled by default.

Miri restarts the engine automatically after an isolated crash.
After repeated crashes, Miri stops retrying and shows the failure.
The failure view provides logs and a manual restart control.
Three crashes within five minutes count as repeated crashes.
Paneru's startup session restore is on, so the layout returns after an engine start or crash restart.
A current floating rule wins over a saved tiled placement, so a window that matches a floating rule floats after a restart even if it was tiled when the layout was saved.
Sam decided this on 16 October 2026 in #15.
One exception applies, which Sam accepted on 25 October 2026 in [#93](https://github.com/samanyudas/miri/issues/93).
When the user tiles a window with the float toggle while a floating rule matches it, that window stays tiled after an engine or Miri restart.
The override lasts while that native window stays open, and it ends when the window floats again or closes.
It never passes to another window, and a saved tiled placement alone does not create it.
Dragging a floating window does not create it either.
A successful manual restart resets the count.

## Setup and conflicts

### Conflicts and setup checker

Miri refuses to start window management while a competing window manager runs, including standalone Paneru.
It names the tool to quit and leaves that tool's configuration untouched.
When a competing window manager starts while Miri manages windows, Miri brings back the windows of hidden desktops, moves no other window, and stops within about one second.
With no hidden window, it stops at once.
Sam decided this on 1 January 2027.
Miri also refuses to start while **Displays have separate Spaces** is off, because [ADR 0008](../docs/adr/0008-follow-macos-space-migration-for-display-changes.md) depends on it.
Miri explains that changing this setting requires logging out.

Miri includes a setup checker.
It reports missing Accessibility permission, **Displays have separate Spaces** turned off, Stage Manager turned on, competing window managers, and macOS gestures that clash with the strip swipe.
It also reports each macOS tiling option that is on, because macOS tiling moves windows that Miri arranges, including dragged windows ([#43](https://github.com/samanyudas/miri/issues/43)).
The options are **Drag windows to left or right edge of screen to tile**, **Drag windows to menu bar to fill screen**, and **Hold Option key while dragging windows to tile**.
It also warns while a window-snapping app runs, such as Rectangle, Loop, or Magnet, because the app can move a window out of its place in the strip when you press its shortcut or drag the window to a screen edge ([#277](https://github.com/samanyudas/miri/issues/277)).
These conflicts never block window management.
The setup checker links to the relevant System Settings page and never changes macOS settings itself.
If a non-gesture setting cannot be inspected, the checker shows **Not checked** with manual instructions.
An unavailable check is never presented as passed.
Strip gesture conflicts follow [Strip gestures](#strip-gestures).

### Configuration

Miri owns separate configuration and process identities.
Valid setting changes apply immediately and persist.
Miri leaves standalone Paneru's configuration files untouched.
Configuration upgrades create a backup before migration and preserve user values.
If a migration cannot preserve those values, Miri leaves the file untouched and shows an error.

### Supported platforms

Miri supports Apple silicon Macs running macOS 15.0 or later.
Sam chose this minimum on 8 November 2026 in [#369](https://github.com/samanyudas/miri/issues/369), after Miri ran in a macOS 15.7.7 virtual machine.
Day-to-day validation runs on Sam's Mac with macOS 27.
A virtual machine cannot check trackpad gestures, multiple displays, display changes, or sleep and wake, so those stay unverified on macOS 15 until someone runs them on a real macOS 15 Mac.
Every software check passed in a macOS 26.6.2 virtual machine on 8 November 2026, while hardware checks on macOS 15 and macOS 26 remain tracked in [#376](https://github.com/samanyudas/miri/issues/376).
Intel support is [postponed](#postponed-work).

### Multiple monitors

Multi-monitor support is required.
Each physical monitor uses the same horizontal scrolling layout as the main display.
Each native macOS Space on a display has its own scrolling strip, following Paneru's model.
Window order, focus, and scroll position remain independent on each strip.
Native fullscreen windows stay unmanaged and return to their original column when they leave fullscreen, subject to hardware verification.
Trackpad scrolling moves the strip on the display under the pointer by default.
A setting lets the user choose the focused window's strip instead.
Keyboard commands always act on the focused strip.
A swipe keeps its strip until it lands, even if focus moves to another display meanwhile, and the window it lands on takes focus ([#212](https://github.com/samanyudas/miri/issues/212)).
If you move focus to a window outside the swiped strip before it lands, for example with Command-Tab, the strip still lands and your choice keeps focus ([#463](https://github.com/samanyudas/miri/issues/463)).
[Virtual desktops](#virtual-desktops) add more strips within one Space.

Miri supports horizontal, vertical, and mixed physical monitor arrangements that Sam can verify on real hardware.
Grid arrangements and the maximum display count are [postponed](#postponed-work).

Sam's test Mac is a MacBook Air with an Apple M3 chip.
It drives the built-in display plus one external display, or two external displays with the lid closed.
It therefore shows at most two displays at once.
Sam can test with a 24-inch and a 27-inch monitor at university, and a 27-inch monitor and a 32-inch TV at home.
Horizontal and vertical arrangements are set in **System Settings > Displays**, so one physical desk setup can test both.
Disconnection tests include unplugging cables, closing and opening the lid, and sleep and wake cycles.
Mixed arrangements need three displays, so Sam verifies them last, on a friend's MacBook Pro that drives three displays.
The [multi-monitor acceptance checklist](multi-monitor-acceptance-checklist.md) defines a quick check for everyday iteration and a release check.
The first supported release, `v1.0.0`, ships only after Sam uses Miri daily for 2 weeks across both locations without a lost window or repeated crashes.
A bug that loses windows restarts the 2-week period.
How this period combines with the checklist's three consecutive full runs is Q6.
Sam decides Q6 at the final check before publishing `v1.0.0`.
Scrolling behavior remains consistent and independent across all connected displays.
Directional monitor navigation moves focus and windows between displays according to their physical positions.
Strip scrolling and vertical focus and move stay within the current display.
On 1 November 2026, Sam decided that Focus column left or right and Move column left or right cross to the neighboring display at the strip's end ([#104](https://github.com/samanyudas/miri/issues/104)).
A fresh press crosses only when a display touches that horizontal side, with positive vertical overlap.
A key auto-repeat stays inside its strip.
A plain move arrives at the destination edge it crossed, so the opposite move returns it to the source strip end.
A plain focus that crosses lands on the destination column nearest the crossed edge, on that column's last-focused window, so the opposite focus returns to the column it left ([#332](https://github.com/samanyudas/miri/issues/332)).
Move column to display above or below, the dedicated monitor moves, and ⌃⌥N keep their arrival-after-active-column rule.
⌃⌥N visits the displays in screen order, left to right by left edge and then top to bottom, and wraps from the last to the first ([#333](https://github.com/samanyudas/miri/issues/333)).
On 7 November 2026, Sam decided that ⌃⌥⌘⇧← and ⌃⌥⌘⇧→ only move the focused column to the first or last place on its own display and never cross to another display ([#331](https://github.com/samanyudas/miri/issues/331)).
Scrolling reliability keeps off-screen windows on their assigned displays without macOS relocating them.
These are distinct requirements.
Reliable horizontal multi-monitor scrolling is a release blocker.
Reusing Paneru does not establish that this blocker is resolved.

### Display changes

Each strip stays on its display while that display is connected.
When a display disconnects, its strips follow their macOS Space to the display that macOS selects and keep their window order.
If Paneru cannot re-attach a strip, its windows become floating and remain reachable.
When the display reconnects, each window returns to the display it was on before the disconnect, in its old column order and stack.
This applies to unplugging and replugging a display, closing and opening the lid, and sleep and wake.
Windows that never left their display keep their place, including reordering done while the other display was gone.
A window opened while a display was gone stays on the display it was opened on, and a window closed meanwhile is forgotten.
Windows from several Spaces of one display return to the Space that display shows, on one desktop or on the separate desktops they had.
With exactly one desktop on each display, the windows of a display that goes away join the desktop in view, as macOS does.
With several desktops on any display, each desktop of the display that goes away, also an empty one, stays a separate desktop at the end of the row, and goes back when the display returns.
Sam decided this on 1 January 2027 ([#852](https://github.com/samanyudas/miri/issues/852)).
If macOS leaves a display showing a Space that holds none of its windows, while they sit together in another Space of that display, Miri focuses one of them so macOS shows that Space, then gives focus back ([#265](https://github.com/samanyudas/miri/issues/265)).
Settings > Layout > **Display changes** now exposes **When displays change** (`[options].display_layout_policy`: `restore`, `keep`, or `rules`) and **Reuse layout on a new display** (`[options].portable_display_transfer`), as implemented in [#584](https://github.com/samanyudas/miri/issues/584).
The cable-unplug check passed on 28 October 2026 on engine `e1705af`. Lid close and open, and sleep and wake, passed with stacks on 1 November 2026 on `fabf16d4`, with engine `589b44b` ([#142](https://github.com/samanyudas/miri/issues/142)).
The decision is recorded in [ADR 0008](../docs/adr/0008-follow-macos-space-migration-for-display-changes.md).

## Strip gestures

Strip gestures support three fingers, four fingers, and Off.
Initial setup recommends four fingers but enables it only when the gesture is usable without a macOS conflict.
Otherwise, strip gestures default to Off.
The scrolling strip follows finger movement by default, with a persistent setting to reverse its direction.
Five-finger strip gestures are [postponed](#postponed-work).
When a known conflicting macOS gesture is confirmed, Miri disables its conflicting strip gesture, preserves keyboard window management, and shows manual setup instructions.
Miri never modifies macOS settings automatically.
When Miri reads the macOS gesture settings and finds no conflict, the selected strip gesture is on, with no test.
The swipe goes off when a conflicting setting appears, and comes back on when it goes.
Sam chose this on 12 November 2026 in [#440](https://github.com/samanyudas/miri/issues/440), in place of a required test and a button to report a macOS gesture change.
If gesture conflict detection is unavailable, Miri shows **Unable to verify** and offers a gesture test.
Consistent strip movement without unintended macOS actions, followed by explicit user confirmation, counts as **Verified by user test**.
This result does not claim that the underlying macOS gesture configuration was automatically verified.
Miri persists the gesture preference, and offers the test again whenever the swipe needs one.
Known confirmed conflicts still prevent gesture enablement, and failed or inconclusive tests leave the gesture Off.
User-test results remain valid across ordinary restarts.
Changing the finger count or direction, upgrading macOS, or detecting a relevant macOS gesture change invalidates the result.
An update of the bundled engine does not, because the test checks that macOS does not also act on the swipe, and the engine cannot change that.
The gesture preference remains saved, but the gesture stays Off until another successful test and explicit user confirmation.
Keyboard window management continues while retesting is required.

### Settling after a swipe

Sam accepted this behavior on 19 October 2026.
When the fingers lift, the strip always settles on a column.
It lands on the column nearest the screen center at the point where the flick would naturally stop, counting momentum, and that column takes focus.
The strip then moves only as far as needed to show that column fully, as [Interactions](#interactions) describes.
A settle never leaves empty space beside a strip that overflows the display, so a flick past either end lands with that end on the screen edge.
Landing on a stack focuses the window in that stack that was used last.
A strip that already fits the display slides a little with resistance, then springs back.
Modifier-scroll with a mouse wheel settles the same way after a short pause.
Settling applies to Continuous scrolling, which is the default and which existing configurations keep.
Sam added a Window by window scrolling mode on 11 November 2026 ([#281](https://github.com/samanyudas/miri/issues/281)).
In it, the strip follows the fingers, then lands one column on from where the swipe began, whatever the column widths.
A swipe steps once the fingers have moved the strip 5% of the display width, about 2 cm, or on a quick flick, and a shorter, slower swipe springs back.
The strip moves one to one with the fingers and resists past the next column, so a landing never jumps back across columns.
The column takes focus once the strip has landed, so an app slow to take focus cannot stall the landing.
It never glides past that column on momentum.
The trackpad clicks each time the column it would land on changes, so a swipe that stays on its column, or a strip end, gives no click.
Each modifier-scroll wheel input moves focus one column, with the same focus rules as keyboard focus.
In both scrolling modes, the slide to the column after the fingers lift follows the same critically damped spring as other window motions, which lands a slide from rest in about 237 ms at Miri's animation speed.
The slide carries on the speed the strip had toward that column when the fingers lifted, then slows to a stop on it.
A strip that is still, or moving away from its column, starts the slide gently from rest.
Sam chose a slide that carries on the fingers' speed on 12 November 2026 in [#438](https://github.com/samanyudas/miri/issues/438), after trying an exponential ease-out and an exponential ease-in-out.
Sam asked on 23 November 2026 for Apple's flick behavior: a trackpad flick toward the landing column swings the strip about 2% past it and back, and a slow lift, a spring-back, or the wheel stops without overshooting.
Swiping past either end of a strip that overflows the display stretches it with resistance, as a strip that fits already does.
The spring, the flick, and the stretch reached `main` with [#527](https://github.com/samanyudas/miri/pull/527) on 24 November 2026.

## Interactions

Miri includes keyboard navigation, column resizing, window stacking, floating windows, and trackpad scrolling.
Miri provides Bring floating windows to front (⌃⌥⇧F) to surface buried floating windows, plus Focus tiled window, Focus floating window, Cycle preset widths backward, and Equalize column widths (all unbound by default) in Settings, alongside clicking and macOS window switching.
Fixed-size windows and Miri's settings float automatically.
Mounted disk image (DMG) installer windows in Finder that open without a toolbar also float automatically so branded installers keep their intended dimensions ([#550](https://github.com/samanyudas/miri/issues/550)).
Picture-in-Picture windows float automatically, stay above ordinary windows, and take keyboard focus once when they open, if their app is in front when Miri finds the window above ordinary windows.
A window that a background app opens above ordinary windows floats but leaves keyboard focus with the app in front, as Sam decided on 22 November 2026 ([#515](https://github.com/samanyudas/miri/issues/515)).
Miri treats any window that its app keeps above the normal window level as such a window, so it also floats an app's own always-on-top window.
A Picture-in-Picture window stays on the display where it opened and does not follow focus to another display, as Sam decided on 26 October 2026.
When a player window that entered Picture-in-Picture returns, it takes back its old size and place, or a visible place on the current display if its old workspace is not shown.
Known limitation: the macOS system Picture-in-Picture window, which Safari, QuickTime Player, and IINA use, cannot take keyboard focus.
It ignores the keyboard even when it is frontmost, so Miri leaves it alone, and macOS keeps it above other windows.
Only an app's own Picture-in-Picture window, such as Chrome's, can take keyboard focus when it opens.
When focus moves, the strip defaults to moving only as far as needed to show the focused column fully.
A partly hidden column ends with its edge on the screen edge, and a fully visible column does not move.
Keyboard focus and trackpad or modifier scrolling follow this rule, and the Centre column command still centers on demand.
Sam replaced the earlier default, which centered the focused column whenever the strip overflowed, on 19 October 2026.
Settings > Layout also exposes Always center (`options.auto_center`) for users who prefer automatic centering, and New window width (`options.new_window_width`, or Keep app size when omitted), as Sam decided on 16 December 2026.
**When focusing a column** also offers **Wide displays only** (`options.auto_center = "wide"`), which centers automatically on displays 2:1 or wider and keeps normal reveal on narrower displays ([#586](https://github.com/samanyudas/miri/issues/586)).
The layout reserves space for the visible macOS Dock without a separate Miri setting.
Miri respects macOS Reduce Motion and provides a setting to disable animation.
Either Reduce Motion or the disable-animation setting makes strip movement instant.
Window slides and strip motions follow a critically damped spring (response 0.2 s, landing from rest in about 237 ms at Miri's animation speed) that preserves velocity smoothly across mid-flight target changes, while column resizes follow a short quartic ease-out (~100 ms).
User-configurable duration and damping controls are [postponed](#postponed-work).
Numbered jumps select columns and focus the last-focused window within the selected column.
Moving the pointer alone does not change focus, and Miri keyboard commands do not move the pointer.
Clicks, keyboard commands, and macOS window switching still change focus.
Sam confirmed this rule in [issue #90](https://github.com/samanyudas/miri/issues/90).

Control-Option-Command with an arrow focuses the neighboring display in that direction at once, from any column of the strip.
Adding Shift with Up Arrow or Down Arrow moves the focused column to the display above or below.
Adding Shift with Left Arrow or Right Arrow moves the focused column to the first or last position on its own display, and never crosses to another display ([#331](https://github.com/samanyudas/miri/issues/331)).
Each direction also accepts H, J, K, and L, and W, A, S, and D.
[Keybinding reference](keybinding%20reference.md) records these bindings.
Shortcut recording follows [Binding customization](keybinding%20reference.md#binding-customization).
The minimap is [postponed](#postponed-work), while the per-column floating tab bar UI is dropped in favor of Settings > Layout > Stacks > **Stack layout** (**Split height** / **Full height**) and the unified Column Stack Picker in Miri dock ([#777](https://github.com/samanyudas/miri/issues/777)).
Settings > Window Rules (`#569`) is implemented on `main` for per-app and per-window float/keep-tiled rules, Open in background, display assignment, and initial width (`[windows.*].width`, including `"complement_focused"`).
Display exclusions, fixed-pixel presets, and animation tuning are also [postponed](#postponed-work).
An opt-in focused window border (`decorations.active.border.*`, with color and width controls) is available in Settings > Layout, as Sam decided on 16 December 2026.
Miri records Hyper key chords, as Sam decided on 5 November 2026 in [#302](https://github.com/samanyudas/miri/issues/302).
A switch moves the pointer to windows that Miri focuses, as Sam decided on 8 November 2026 in [#360](https://github.com/samanyudas/miri/issues/360).
A switch focuses the window under the pointer, as Sam decided on 28 November 2026 in [#573](https://github.com/samanyudas/miri/pull/573).
Inactive-window dimming covers all displays, with a Settings option to include or exclude floating and Picture-in-Picture windows, as Sam decided on 3 December 2026.

Miri uses the GNU Affero General Public License version 3 or any later version at the recipient's option.
The SPDX license identifier is `AGPL-3.0-or-later`.

The feature, configuration, shortcut, and setup documents describe Miri's design decisions and proposals.
They do not establish that every listed feature is required for v1.

### Stacks

Sam accepted these stack rules on 19 October 2026.
When a window joins or leaves a stack, every window in that column gets an equal share of its height.
Heights set with the vertical resize shortcuts are kept until the stack's members change.
A window that refuses its share keeps the height it accepts, and the other windows share the rest.
While the windows fit, stacked windows never overlap.

Sam accepted the width rule for windows with size constraints on 25 October 2026 ([#93](https://github.com/samanyudas/miri/issues/93)).
A stacked window that cannot grow to the column's width keeps its own size, aligned with the column's left edge.
The column keeps the width of its wider members, and the space to the right of the narrow window stays empty, so the desktop or other content behind it shows through.
A window that cannot shrink to the column's width widens the column, so the next column never covers it.

Sam accepted the overflow rule on 20 October 2026 ([#42](https://github.com/samanyudas/miri/issues/42)).
When the stacked windows cannot shrink further, each lower window overlaps the window above it, but only below that window's top bar.
A top bar is the window's title bar, toolbar, or navigation bar.
Miri measures each top bar through Accessibility and uses 52 points when it cannot.
The stack extends past the bottom of the screen only when even the top bars do not fit.
The focused window comes to the front and shows its full content.
When focus leaves the stack, the last-selected window stays in front of its stack mates, with no Settings toggle.
It keeps its existing on-screen frame, so no other window moves, and it can cover the top bars of the windows below it.
Sam settled this on 26 November 2026 ([#84](https://github.com/samanyudas/miri/issues/84), [#549](https://github.com/samanyudas/miri/issues/549)).
Miri draws no overlay on an overlapped stack and shaves no height off its windows.
The [Miri dock](#miri-dock) identifies stacked columns, even when the front window fills the whole column height.

A stack holds a limited number of windows, and a Stack command that would exceed the limit starts a new column instead.
Settings > Layout > Stacks exposes **Stack layout** (`[options].stack_layout`): **Split height** (default, dividing column height vertically as described above) or **Full height** (every multi-window column gives the active window 100% column height with no per-column tab bar overlay; [#777](https://github.com/samanyudas/miri/issues/777)).
In **Split height** mode, **Windows per stack** chooses **Fit the display** (`"fit"`, as many windows as fit at the minimum window height) or a set number from 1 up to that, defaulting to `5` and never exceeding what fits on the display ([#44](https://github.com/samanyudas/miri/issues/44)).
In **Full height** mode, **Windows per stack** replaces **Fit the display** with **No limit** (`"fit"`, unlimited) because windows no longer divide vertical height, and numeric caps apply without display-height capping.
Lowering the limit leaves existing stacks unchanged, and the new limit applies to the next Stack command or drop.

### Dragging windows

Sam accepted these drag rules on 19 and 20 October 2026 ([#43](https://github.com/samanyudas/miri/issues/43)).
Dragging a tiled window by its title bar moves it in the layout, on the same display or on another display.
A drag moves only the window it grabs, and moving a whole stack stays a keyboard action.
Floating windows never join the layout by drag, and dragging only moves them.

The pointer picks the display, the column and its zone, and the drop height, so the target is always under the pointer.
The menu bar belongs to its display, so a pointer in the menu bar picks the column below it.
Sam chose this on 6 November 2026 ([#123](https://github.com/samanyudas/miri/issues/123)).
Over the dragged window's own column, a drop only reorders its stack, so a window grabbed near either end of its title bar and dragged straight down stays in its stack.
To take a window out of its stack by drag, drop it over a neighboring column's near quarter or over empty space.
Sam accepted this rule on 1 November 2026 ([#203](https://github.com/samanyudas/miri/issues/203)).
It replaces the earlier rule from 25 October 2026, where the dragged window's centre picked the column ([#72](https://github.com/samanyudas/miri/issues/72)).

- A drop with the pointer over the middle half of a column moves the window into that column, between the two windows it is dropped between.
  A drop above the top window makes it the top window, and a drop at the bottom of the screen makes it the bottom window.
  A drop on a single-window column forms a stack, and a drop within the window's own stack reorders it.
  The window takes that column's width, and the stack shares its height equally.
- A drop with the pointer over the outer quarter of another column moves the window to a new column on that side.
- A drop with the pointer over empty space moves the window to a new column at the nearest end of that strip.
- A window that becomes a new column keeps its width relative to its display.
  It is never wider than the destination's tiling area, so a window that macOS filled fits the new display.

While dragging, a horizontal insertion line shows a drop into a column, and a vertical line shows a new column.
A drop into a stack at its limit, or past what the destination display fits, is refused.
Miri shows a not-allowed indicator, and the window returns to its place.
Holding the pointer near a display edge with no neighboring display for about half a second scrolls the strip.
Holding the pointer for about half a second over the visible part of a column that a display edge cuts off also scrolls the strip, on any edge, including one shared with another display.
That hold counts only within 200 points of the edge, and not over a column that holds the dragged window.
Either hold keeps scrolling one column about every 350 milliseconds while the pointer stays where the hold started.
Sam chose this on 1 November 2026, so a strip beside another display can still scroll during a drag ([#205](https://github.com/samanyudas/miri/issues/205)).
After a drop, the dropped window keeps focus, and the strip moves only as far as needed to show it.
When a window leaves a strip, by a drag or a display command, the strip keeps its scroll, so the columns past the window slide into its space.
A scroll that the window's arrival caused stays after it leaves, but a strip wider than its display never keeps empty space past either end.
Sam chose this on 6 November 2026 ([#320](https://github.com/samanyudas/miri/issues/320)).
If macOS tiles the window instead, the engine returns it to its place in the layout.
After a drop on the same display, that place is where the window was before the drag.
After a drop on another display, it is the place the drop chose, so the window stays on that display.
Sam chose this on 6 November 2026 ([#123](https://github.com/samanyudas/miri/issues/123)).

### Maximizing a window

Sam accepted the first rules on 25 October 2026 ([#88](https://github.com/samanyudas/miri/issues/88)).
On 26 October 2026, Sam replaced the model and the toggle ([#106](https://github.com/samanyudas/miri/issues/106)).

A maximized tiled window is a column as wide as the display's tiled area, keeping the configured screen-edge and inter-window gaps like any other tiled column.
The usable area excludes the menu bar and the visible Dock.
No action creates a native full-screen Space.
The maximized column stays in its row, and its neighbors sit beside it off-screen, as with any wide column.
Focus moves to the left or right and strip swipes scroll past it as usual.
The maximized window slides away and back and stays maximized, and no neighbor shows on top of it.
This matches niri's `maximize-column`.

Control-Option-F and a double-click on a tiled window's title bar, toolbar, or navigation bar are one toggle.
Each maximizes the window, or restores it when it is maximized.
Control-Option-F acts on the focused window, and the double-click acts on the clicked window.
There is no timer.
A double-click on a control in the top bar, such as a button, text field, or tab, stays the control's own.
The separate Make column full width action is no longer one of Miri's defaults or listed actions.
A configuration that binds `window_fullwidth` keeps working, because the engine reads it as the maximize toggle.

Restore returns the column to its width just before maximizing, and the window to its earlier height.
The neighbors keep their sizes.
On a floating window, Control-Option-F fills the usable area over the layout.
A floating window returns to its earlier size, at the same offset from the top-left corner of the usable area, moved and shrunk as needed to stay on the display.
A double-click on a floating window's title bar stays with macOS, which runs the action chosen in the **Double-click a window's title bar** setting in System Settings, such as Zoom with macOS's own animation.
Miri keeps the frame macOS gives the window.
A double-click still restores a floating window that Control-Option-F filled.
Sam chose this on 20 November 2026, because Miri's own fill cut the macOS animation short and the window jumped ([#513](https://github.com/samanyudas/miri/issues/513)).

Maximizing a stacked window moves it out of its stack into a column of its own.
The **Maximized stacked window opens** setting chooses the side, **Left of its stack** or **Right of its stack**.
The default is the right side, and the engine key is `[options].maximized_window_side`.
The stack keeps its width, and focus commands reach it like any neighbor.
On restore, the window returns to its old position in the stack when a window from that stack is still in a column that is not maximized and has room.
Otherwise the window stays a column of its own, at the restored width.
Miri never closes or moves other windows to make room.

Width commands, which grow, shrink, step, or cycle preset widths, restore a maximized window first and then apply.
Stack and unstack commands also restore it first, where it stands, and then apply.
Making a maximized window float restores it first, so it floats at its earlier size.
Dragging the edge of a maximized window with the pointer ends maximization and keeps the new width.
Equalize and balance leave a maximized column alone.
A new window opens beside a maximized window as usual, and the maximized window stays maximized.
A title-bar drag within the window's display works like any tiled drag.
It shows the drop line and reorders the row, and the window stays maximized at its new place.
A drop into a stack restores the window first and then joins that stack.
A window dropped onto a maximized column restores that column first.

A display move does not cancel maximization ([#87](https://github.com/samanyudas/miri/issues/87)).
A maximized window that a display command moves, or that a title-bar drag drops on another display, fills that display's usable area.
The display under the pointer at the drop is the destination.
Its place in the layout moves with it.
A display command puts it at the end of the destination's strip.
While a drag is over another display, Miri shows the same drop line as for any tiled window, and the drop puts the window there.
A floating maximized window has no place in a layout, so a drag shows no line.

The saved session records, for each maximized window, that it is maximized, its width before maximizing, and the stack it came from.
After an engine restart or a session restore, the window fills its display's usable area again, and a later restore works as usual.
A window that comes back on another display fills that display.

macOS also runs its own double-click action, such as Zoom.
For one second after each toggle, Miri puts the window back at the frame the toggle gave it, so that action does not change the result.
A title-bar double-click on a floating window that Miri has just restored ends that second early, so macOS's action stays.

Known limitations:

- A window with a maximum size grows only to that size, at the top-left corner of the usable area.
- Chromium-based browsers can hide their tabs from Accessibility.
  In such a browser, a double-click on a tab also maximizes a tiled window, or restores a floating window that Control-Option-F filled.

## Window overview

On 26 December 2026 Sam chose Option 3 for the window overview in [#574](https://github.com/samanyudas/miri/issues/574) and tracked its acceptance criteria in [#809](https://github.com/samanyudas/miri/issues/809).
Miri adopts the upstream niri-style overview from [karinushka/paneru#477](https://github.com/karinushka/paneru/pull/477) (live ScreenCaptureKit previews up to 4 concurrent by default via `[overview].live_previews`, snapshots for the remaining cards, and the top-right floating shelf) with five Miri adaptations:

- Remove upstream's automatic `CGRequestScreenCaptureAccess()` prompt on overview close and gate previews behind a Settings switch that is on by default only where Screen Recording is already granted (showing icon and title cards and capturing nothing otherwise), as evaluated in [ADR 0002](../docs/adr/0002-limit-system-access.md#screen-recording-for-overview-previews).
- Trigger via a default keyboard shortcut and menu bar control first, keeping the trackpad overview swipe (`[swipe.gesture].overview_fingers`) opt-in in Settings > Gestures with Setup clash checks against Mission Control, App Exposé, and Miri's strip swipe.
- Show one zoomed-out row per display fitted to the strip (using upstream's Fit-All zoom as a reference instead of multi-row virtual workspace scaling), with a minimum card size and horizontal panning for long strips.
- Use Miri's existing ScreenCaptureKit capture path for non-streaming snapshots instead of deprecated `CGWindowListCreateImage`.
- Keep window titles visible on preview cards, respect Reduce Motion and **Animate window movement**, and support VoiceOver, `Return`, and `Escape`.

On 28 December 2026 Sam decided how the overview behaves:

- The selected card is in the middle of the display, a scroll selects the card that it brings there, and a swipe down with the overview fingers focuses that window.
- The background is what is on the display now, blurred by macOS.
- The overview stays open when a display goes to another desktop, and that desktop's windows are ready at once.

## Shortcut cheat sheet

An on-demand shortcut cheat sheet HUD shows active Miri shortcuts on the active display without stealing focus or entering the tiling strip ([#801](https://github.com/samanyudas/miri/issues/801), accepted on 25 December 2026).
Holding exact `⌃⌥` alone for 500 ms while Miri manages windows shows the sheet, keeps it open if `⇧` or `⌘` is added while `⌃⌥` remains held, hides it immediately on release, and cancels the hold on any key press, click, or scroll until both `⌃⌥` keys lift.
Hold-`⌃⌥` is enabled by default via `[miri].cheat_sheet_hold` in Settings > Shortcuts, turns off while paused, and disables itself automatically while VoiceOver runs.
A customizable toggle shortcut (`⌃⌥/` by default via `[miri].cheat_sheet_shortcut`) toggles the sheet while Miri manages windows (including under VoiceOver) and dismisses on a second press, `Escape` (intercepted temporarily without stealing focus or leaking `Escape` to the active app), or clicking outside.
The sheet shows bound shortcuts only, collapses directional aliases and uniform `Jump to column 1-9` rows, hides chords excluded for the active app, respects Reduce Motion, and needs neither Screen Recording nor Input Monitoring permission.

## Command-line tool

On 25 December 2026 Sam accepted a public `miri` CLI ([#802](https://github.com/samanyudas/miri/issues/802)), bundled at `Contents/Resources/bin/miri` and linked by the Homebrew cask, and expanded it on 28 December 2026 to cover full app control and configuration for humans and AI agents.
Each bundle's `miri` binary keeps `Miri.app` and `Miri Developer.app` isolated per bundle with no `--dev` flag: window commands, queries, and event streams talk directly to the bundle's engine Mach service (`io.github.samanyudas.miri.engine` vs `io.github.samanyudas.miri.dev.engine`), while app lifecycle, UI openers, and live configuration talk to the running app over an owner-only (`0600`) local Unix domain socket (`app.sock`) with offline `config.toml` fallback when the app is closed.
It exposes allowlisted `miri window ...` commands (fire-and-forget exit `0`), versioned JSON queries (`miri query state|active|on-screen`), live NDJSON streaming (`miri subscribe [--count <N>]`), app lifecycle (`status`, `start`, `stop`, `restart`, `quit`), UI launchers (`open find-window|cheat-sheet|diagnostics|settings [page]`), full `settings` (`schema|list|get|set|reset`), `rules`, and `shortcuts` management, plus Raycast Script Command examples in [docs/cli.md](../docs/cli.md).

## Miri dock

Sam requested a custom Miri dock on 14 October 2026.
The visual reference is Sam's supplied image, `Screenshot 2026-10-14 at 12.25.28.png`.
It shows a horizontal row of rounded app-icon entries and a highlighted focused entry.

The Miri dock is enabled by default (`[miri].miri_dock = true`) and can be toggled in Settings > Layout ([#587](https://github.com/samanyudas/miri/issues/587)).
It frames the visible run of columns in a viewport lens, highlights the focused column, dims off-screen side entries, softens partly visible edge columns, and supports inactive-window dock dimming (`[miri].miri_dock_dim_inactive`) as a separate visual state.
It supports **Top left**, **Left**, **Right**, and **Bottom** placement (`[miri].miri_dock_placement`) in Settings or via magnetic edge-drag repositioning, pivoting into a vertical side rail on the left and right edges.
Its visibility mode (`[miri].miri_dock_visibility`) defaults to **Contextual peek** (hidden at rest and while typing; revealed during keyboard or trackpad strip navigation, window drags, and edge hover) with an **Always visible** option.
The custom Miri dock is separate from the macOS Dock and Miri's app icon within the macOS Dock, and works without Screen Recording permission.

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

## Virtual desktops

Status: accepted, and partly on `main` ([#852](https://github.com/samanyudas/miri/issues/852)).
Users can switch, add, and close desktops and send windows to them with [shortcuts](keybinding%20reference.md#desktops) and the [`miri` command](../docs/cli.md#window-commands).
The menu bar popover lists the desktops of the display with the keyboard, goes to one with a click, and adds one.
The Miri dock shows a small pill for each desktop of its display, and a click goes there.
Find a Window marks a window on another desktop with the name of that desktop, finds the windows of a desktop by that name, and goes to the desktop of the chosen window.
The [window overview](keybinding%20reference.md#navigation-and-movement) shows every desktop in a bar at the top, where users can go to, add, and close desktops.
Desktops come back after a restart of Miri and after a display was away ([ADR 0008](../docs/adr/0008-follow-macos-space-migration-for-display-changes.md)).
The four-finger swipe, the sliding animation, renaming, reordering, and dragging windows in the overview, the window rules for a desktop, and sending a window to a desktop from Find a Window are not there yet.

A virtual desktop is one of several numbered strips (`Desktop 1` to `Desktop N`) that Miri keeps within one native macOS Space.
Sam dropped them on 1 November 2026, because macOS Spaces already give each display several strips.
On 29 December 2026 Sam brought them back, because Miri cannot add or command native Desktops while SIP is on ([Dropped ideas](#dropped-ideas)).
[ADR 0011](../docs/adr/0011-keep-virtual-desktops-inside-one-macos-space.md) records the design and its costs.
Sam settled these rules between 29 and 31 December 2026:

- Each display switches desktops on its own.
  A swipe acts on the display under the pointer, and a shortcut acts on the focused display.
- Coming back to a desktop shows it as you left it, with the same column focused at the same place.
- Empty desktops stay open.
- A window that enters full screen sits to the right of the desktop it came from, and desktop switching reaches it.
  A window that is already in full screen when Miri starts sits after Desktop 1, or in its saved place.
- The four-finger swipe is off until the user turns it on in Settings > Gestures, which checks for a clash with macOS gestures.
  Shortcuts work from the first day.
- A four-finger sideways swipe moves the desktops one to one with the fingers.
  At the first or last desktop it springs back, and it never moves the strip.
- A switch slides like macOS, in the direction that the desktop bar shows, also to and from a full-screen window.
  Settings can turn this animation off.
- The overview shows a bar with a picture of each desktop.
  Users can add a desktop, rename one with a double-click, reorder desktops by dragging, and drag a window onto a desktop.
- The menu bar can show the desktop number, and the Miri dock shows desktop pills.
  With one desktop, the popover, the menu bar, and the dock look as they did before.
- Settings > Window Rules can send an app to a chosen desktop.
- Stopping, quitting, or a crash returns every window to the screen, as [App controls and window recovery](#app-controls-and-window-recovery) requires.

## Postponed work

Miri has one scope and no separate product versions, as Sam decided on 31 December 2026.
Accepted work lands on `main`, and engine work lands on the fork branch `miri/v0.6.1`.
Postponed work lands there later, when it is ready, and does not hold up a release.
Postponing a proposal does not commit Miri to building it.

- The minimap, a separate surface that shows the current position in the strip.
- A guided tutorial that teaches the strip and essential shortcuts on first run ([#81](https://github.com/samanyudas/miri/issues/81)).
- Grid monitor arrangements and the maximum supported display count.
  The target is eight displays, the most that Apple documents for any current Mac.
  A 3x3 grid needs nine displays and therefore exceeds that limit.
- Five-finger strip gestures.
  The pinned engine's acceptance of the finger count does not establish usable hardware behavior.
- Display exclusions, fixed-pixel presets, and animation tuning, as Sam accepted on 14 October 2026.
- `miri://` action routes, AppleScript / App Intents, and a TypeScript Raycast Store extension.
- Intel support, unless Sam needs it.

## Candidates

Each candidate needs an explicit scope decision from Sam before implementation.

- Recheck background drag and drop when changing pointer focus or strip scrolling.
  Drag a file or text from a visible, unfocused window into another visible window.
  The drop should reach the destination app without Miri moving either window or scrolling the strip during the drag.
  Use the Finder-to-TextEdit image drop as a regression check with **Focus window under pointer** both off and on.
- Gesture controls beyond three fingers, four fingers, Off, and persistent direction reversal.
- Fixed strip-slot placement rules for window rules.

## Dropped ideas

Sam dropped Paneru's Native Desktop commands (`desktop focus`, `move`, `send`, `create`, `destroy`, `reorder`, `swap`, `pin`, `unpin`, `assign`, and `[windows]` desktop rules) on 26 December 2026 ([#574](https://github.com/samanyudas/miri/issues/574)).
Starting with macOS 27.3, `WindowManager` rejects the private `SLSBridged*Operation` calls that those commands depend on when SIP is enabled (upstream Paneru `d800f184`), and Miri keeps SIP enabled ([ADR 0002](../docs/adr/0002-limit-system-access.md)).
Reconsider sending a single window to another native Desktop only if a route that does not rely on `SLSBridged*Operation` passes an [ADR 0002](../docs/adr/0002-limit-system-access.md) evaluation.

Sam dropped the per-column floating tab bar UI on 23 December 2026 ([#777](https://github.com/samanyudas/miri/issues/777), replacing closed [#774](https://github.com/samanyudas/miri/pull/774)).
Per-column floating overlays duplicate Miri dock, collide with app titlebars and browser tabs, shave column height, and add ongoing frame-sync complexity.
Instead, Settings > Layout > Stacks offers **Stack layout** (**Split height** default, or **Full height** where every multi-window stack gives the active window 100% column height), paired with the unified Column Stack Picker in Miri dock, `Control-Option-Up/Down` stack cycling, vertical dock scroll, and Find a Window.

Sam dropped the overflow-stack real-window overview ([#80](https://github.com/samanyudas/miri/issues/80)) on 26 November 2026.
The [Miri dock](#miri-dock), `Control-Option-Up/Down` stack cycling, and Find a Window already let users see and reach hidden stacked windows without moving or resizing live windows.
Accessibility cannot scale real windows down like Mission Control, so spreading unscaled windows across a display still overlaps heavily and triggers reflows on every open and close.

## System access

Miri requires Accessibility permission and keeps SIP enabled.
Screen Recording permission is used by three switches in Settings > Layout (**Show peeking windows on shared display edges** and **Slide pictures of windows**, both off by default, and **Show pictures of windows** in the window overview, on by default only where macOS already allows Screen Recording) and by **Find a Window** when permission is already granted.
Miri asks for Screen Recording permission only when the user turns one of those Settings > Layout switches on, and keeps every capture in memory only without sending anything off the Mac.
With those switches off, the engine captures nothing, while **Find a Window** still shows an in-memory preview of the highlighted window whenever Screen Recording is already granted.
Undocumented APIs require individual compatibility assessments and defined fallback behavior.
The accepted boundary is recorded in [ADR 0002](../docs/adr/0002-limit-system-access.md).
