# Changelog

<!-- Generated from published GitHub Releases by scripts/generate-changelog.py. Do not edit by hand. -->

All notable changes to Miri are generated here from published GitHub Releases.

## [v0.1.6](https://github.com/samanyudas/miri/releases/tag/v0.1.6) - 2026-12-22

### Added

- **Minimized windows in Find a Window** ([#744](https://github.com/samanyudas/miri/pull/744))
  Find a Window now lists minimized windows with a Minimized badge, and pressing Return restores the window to its place and focuses it.

### Fixed

- **Floating windows stay floating after a restart** ([#745](https://github.com/samanyudas/miri/pull/745))
  Windows you float by hand no longer return to the tiled strip when Miri or its engine restarts.
- **Window by window swipes with Always center** ([#748](https://github.com/samanyudas/miri/pull/748))
  Trackpad swipes now stop one window at a time when Window by window and Always center are both on, instead of scrolling continuously.
- **Picture timing during window resize animations** ([#740](https://github.com/samanyudas/miri/pull/740))
  Fixes a mismatch of up to 1 pt when a resize animation reverses while the window also moves sideways, where the updated window picture could appear slightly too early.

### Improved

- **Redesigned Find a Window** ([#743](https://github.com/samanyudas/miri/pull/743))
  Find a Window has a new translucent panel with app icons, highlighted matches, grouping by app, window position badges, and a live preview of the selected window when Screen Recording is allowed.
- **Find a Window opens ready to type** ([#746](https://github.com/samanyudas/miri/pull/746))
  The redesigned Find a Window focuses its search field and selects the first row as soon as it opens, and a pointer at rest no longer changes the selection.
- **Compact menu bar popover** ([#742](https://github.com/samanyudas/miri/pull/742))
  The menu bar menu is now a small popover with a window management switch, Find a Window, and Settings up front, and less common tools under More options.
- **Redesigned Window Rules sheets** ([#741](https://github.com/samanyudas/miri/pull/741))
  Window Rules sheets have cleaner alignment, visual placement cards, collapsible advanced options, and a clearer matching windows preview.
- **Shorter Settings text** ([#747](https://github.com/samanyudas/miri/pull/747))
  Settings and License screens drop repeated captions and show modifier keys as ⌃, ⌥, and ⌘, so pages are easier to scan.

## [v0.1.5](https://github.com/samanyudas/miri/releases/tag/v0.1.5) - 2026-12-20

### Fixed

- **Sparkle update dialogs hidden behind floating Settings** ([#699](https://github.com/samanyudas/miri/pull/699))
  Check for Updates dialogs and "You're up to date!" alerts now open above the floating Settings window instead of behind it.
- **Native fullscreen display unplug recovery** ([#700](https://github.com/samanyudas/miri/pull/700))
  Fixed windows becoming jittery, unreachable, or detached after unplugging and reconnecting an external display showing a native macOS fullscreen window.
- **Reversed trackpad gesture verification across launch** ([#704](https://github.com/samanyudas/miri/pull/704))
  Relaunching Miri with Reverse swipe enabled no longer clears your confirmed trackpad gesture verification on startup.
- **Focus handoff when minimizing floating windows and closing tabs** ([#709](https://github.com/samanyudas/miri/pull/709))
  Fixes focus handoff when minimizing a floating window and prevents toggling float from re-tiling a minimized window or a closing off-screen window from pulling focus off a maximized window.
- **License refresh retries and engine lifecycle recovery** ([#710](https://github.com/samanyudas/miri/pull/710))
  Fixes license refresh retries after transient offline periods, prevents window management from getting stuck stopped or restarting over a competing window manager, and prevents engine exit stalls when child processes inherit output pipes.
- **Bracket window rules, regex safety, and config file saving** ([#711](https://github.com/samanyudas/miri/pull/711))
  Fixes window rules for titles containing `]`, eliminates UI freezes from complex hand-written title regexes, fixes CRLF and implicit-table TOML edits, and preserves symlinked `config.toml` files when saving settings.
- **Miri Dock column swaps, stacked display order, and off-top recovery** ([#712](https://github.com/samanyudas/miri/pull/712))
  Fixes Miri Dock contextual peek on column swaps, aligns stacked display numbering with the engine, and ensures window recovery rescues windows stranded above the top edge or on mirrored displays.
- **TOML 1.1 configuration compatibility** ([#713](https://github.com/samanyudas/miri/pull/713))
  Settings now reads and preserves TOML 1.1 syntax accepted by Paneru, including `\xHH` escapes, multiline inline tables, and times without seconds.
- **UTF-8 byte order mark preservation in `config.toml`** ([#715](https://github.com/samanyudas/miri/pull/715))
  Miri keeps a leading UTF-8 byte order mark when loading and saving `config.toml`.
- **Screen Recording refusal latching and stale edge-slice renewals** ([#722](https://github.com/samanyudas/miri/pull/722))
  Fixes a Screen Recording refusal edge case where a transient preflight failure could resume repeated capture prompts, and skips stale queued edge-slice renewals after Space or tab switches.
- **Window recovery after Cancel Automatic Start and revocation shutdown** ([#731](https://github.com/samanyudas/miri/pull/731))
  Recovers pending stranded windows when Accessibility permission is re-granted after clicking Cancel Automatic Start, and stops the engine cleanly on Accessibility revocation or quit.
- **Swipe paging boundary resets and native tab-group focus** ([#732](https://github.com/samanyudas/miri/pull/732))
  Fixes swipe-paging focus verification at strip boundaries and confirms focus accurately across native macOS tab groups.

### Improved

- **Direct Mach port engine communication** ([#718](https://github.com/samanyudas/miri/pull/718))
  Miri now communicates directly with `miri-engine` over macOS Mach ports instead of spawning helper subprocesses, reducing IPC latency and CPU overhead.
- **Direct MessagePack IPC decoding** ([#734](https://github.com/samanyudas/miri/pull/734))
  Decodes engine state updates directly from MessagePack without an intermediate JSON round-trip, lowering per-update app CPU and allocations.
- **Lower Miri Dock CPU during scrolling** ([#721](https://github.com/samanyudas/miri/pull/721))
  Cuts Miri Dock scrolling CPU by eliminating redundant layout passes and sliver visibility flip-flops.
- **Lower app overhead for shortcuts and hidden Miri Dock updates** ([#738](https://github.com/samanyudas/miri/pull/738))
  Defers hidden Miri Dock view updates until reveal and skips global shortcut re-registration when resolved key bindings have not changed.
- **Lower background capture CPU, `tccd` traffic, and smoother scrolling** ([#737](https://github.com/samanyudas/miri/pull/737))
  Updates the bundled Paneru engine to cut edge-slice capture readback CPU and `tccd` permission traffic, remove blocking focus sleeps and resolver spin waits, and pace active animations to 120 Hz.
- **Lower idle engine wakeups and power** ([#739](https://github.com/samanyudas/miri/pull/739))
  Removes unused fixed-timestep engine loops so `miri-engine` wakes less often and uses less power while idle.

## [v0.1.4](https://github.com/samanyudas/miri/releases/tag/v0.1.4) - 2026-12-16

### Added

- **Layout controls for new windows, auto-center, and focused borders** ([#694](https://github.com/samanyudas/miri/pull/694))
  Settings > Layout now lets you set the initial width for new windows (a width preset or the app's own size), turn on auto-centering when switching focus, and enable a customizable border around the focused window without editing `config.toml`.
- **Initial width for window rules** ([#693](https://github.com/samanyudas/miri/pull/693))
  Settings > Window Rules now includes an Initial width picker with your configured width presets and a Fill remaining space option.
- **Additional bindable shortcut actions** ([#691](https://github.com/samanyudas/miri/pull/691))
  Settings > Shortcuts now lists Cycle preset widths backward, Equalize column widths, and Focus floating window so you can bind them without editing `config.toml`.
- **Updated launch pricing** ([#661](https://github.com/samanyudas/miri/pull/661))
  Updated in-app license tier labels to match the tax-inclusive launch pricing ($13.99 for 1 Mac, $24.99 for 3 Macs, $39.99 for 5 Macs, and $139.99 for 20 Macs).

### Fixed

- **Mid-session Accessibility revocation and recovery** ([#663](https://github.com/samanyudas/miri/pull/663))
  Miri now detects when Accessibility permission is revoked mid-session, stops window management cleanly into Waiting for setup, and automatically resumes management and window recovery when permission is re-enabled.
- **Side-by-side display rescale jumps** ([#668](https://github.com/samanyudas/miri/pull/668))
  Fixed windows jumping, flashing, or clipping off-screen when changing display resolution or scaling in a side-by-side multi-monitor setup.
- **Repeated Screen Recording prompts** ([#665](https://github.com/samanyudas/miri/pull/665))
  Fixed repeated macOS Screen Recording permission dialogs while using shared-edge slices by pacing background captures and stopping retries after a refusal.
- **Daily Sparkle update checks on direct installs** ([#648](https://github.com/samanyudas/miri/pull/648))
  Direct DMG installs now enable daily Sparkle update checks automatically on first launch while keeping silent background installation opt-in.
- **Accessibility Settings tooltip on macOS 27** ([#662](https://github.com/samanyudas/miri/pull/662))
  The Open System Settings tooltip for Accessibility now names the matching System Settings pane for your macOS version (`Accessibility`, `Device Control and Data Access`, or `System & App Protection Override`).
- **Fixed: License gate, offline lease, and initial setup edge cases**
  License gate, offline lease, and initial setup edge cases ([#645](https://github.com/samanyudas/miri/pull/645), [#646](https://github.com/samanyudas/miri/pull/646), [#649](https://github.com/samanyudas/miri/pull/649), [#676](https://github.com/samanyudas/miri/pull/676)) Fixed edge cases where keyboard layout changes, offline lease expiry, system clock changes, or revoked licenses pending cleanup could bypass the license gate, skip initial setup, or leave setup polling running.

### Improved

- **Lower background and diagnostics overhead** ([#650](https://github.com/samanyudas/miri/pull/650))
  Copy Diagnostics now gathers logs and window titles off the main thread, and trackpad gesture polling reads only trackpad preferences instead of running a full setup scan every 5 seconds.
- **Consistent license window styling** ([#651](https://github.com/samanyudas/miri/pull/651))
  Aligned the License settings and activation windows with Miri's shared theme tokens and native macOS link pointer styling.

### Changed

- **AGPL-3.0-or-later licensing** ([#669](https://github.com/samanyudas/miri/pull/669))
  Miri and its bundled Paneru fork are now licensed under AGPL-3.0-or-later while retaining upstream Paneru's MIT license notice.

## [v0.1.3](https://github.com/samanyudas/miri/releases/tag/v0.1.3) - 2026-12-12

### Added

- **Added: Quit and reopen Miri on cask upgrades when running** ([#637](https://github.com/samanyudas/miri/pull/637))
  Homebrew update included in pull request #637.

## [v0.1.2](https://github.com/samanyudas/miri/releases/tag/v0.1.2) - 2026-12-12

### Added

- **Added: Publish DMG and inline-notes appcast to Cloudflare R2** ([#636](https://github.com/samanyudas/miri/pull/636))
  Release update included in pull request #636.

## [v0.1.1](https://github.com/samanyudas/miri/releases/tag/v0.1.1) - 2026-12-12

### Fixed

- **Fixed: Skip redundant accessibility prompt on macOS before 27.3** ([#635](https://github.com/samanyudas/miri/pull/635))
  Setup update included in pull request #635.

## [v0.1.0](https://github.com/samanyudas/miri/releases/tag/v0.1.0) - 2026-12-12

First test release of **Miri** - a native macOS scrolling window manager for Apple Silicon (macOS 15+).

### Added

- **Added: Infinite horizontal window strip**
  Infinite horizontal window strip (new windows start at half display width) with spring motion, window-by-window scrolling, and smooth title-bar double-click maximize with uniform gaps.
- **Added: Vertical window stacks**
  Vertical window stacks with configurable stack limits, cascading overflow, and preserved selection order.
- **Added: Drag-and-drop tiling anywhere in the strip or across displays**
  Drag-and-drop tiling anywhere in the strip or across displays with edge-hold auto-scroll and native Liquid Glass drag feedback.
- **Added: Magnetic Miri strip dock**
  Magnetic Miri strip dock with a stack picker for jumping across columns and stacks.
- **Added: Find a Window**
  Find a Window fuzzy window picker, plus Focus back / Focus forward, previous-window toggle, and bring-floating-windows-to-front shortcuts.
- **Added: Optional unfocused-window dimming across all displays**
  Optional unfocused-window dimming across all displays (with a toggle for floating/PiP windows), focus-under-pointer, and optional pointer warp to the focused window.
- **Added: Portable layouts**
  Portable layouts across monitor setups and automatic restoration of windows when displays reconnect.
- **Added: Direct monitor focus and seamless crossing**
  Direct monitor focus and seamless crossing across touching display edges.
- **Added: Opt-in shared display edge previews**
  Opt-in shared display edge previews so you can click or drag off-screen windows peeking from an adjacent edge.
- **Added: Customizable keyboard shortcuts**
  Customizable keyboard shortcuts (interchangeable Arrow, HJKL, and WASD layouts), per-app shortcut exclusions, and fuzzy multilingual shortcut search.
- **Added: Trackpad strip swipes with velocity settling**
  Trackpad strip swipes with velocity settling (swipe the strip under the pointer or the focused strip).
- **Added: Window Rules**
  Window Rules to keep specific apps or window kinds tiled or floating (with helper windows and mounted DMG installers auto-floated).
- **Added: Floating System Settings setup guide**
  Floating System Settings setup guide, macOS tiling/gesture conflict detection, warnings for conflicting managers (Rectangle, Loop, Magnet), and automatic recovery of stranded windows after interrupted sessions.
- **Added: Adaptive Light/Dark app icon**
  Adaptive Light/Dark app icon, animated Strip Uncouple & Lock menu bar icon, Show/Hide in Dock, Launch at Login status, and full localization across 22 languages (including RTL Arabic).
- **Added: Signed and notarized Apple Silicon DMG**
  Signed and notarized Apple Silicon DMG with Sparkle 2 automatic updates for direct installs, Homebrew Cask support (`brew install --cask samanyudas/tap/miri`), and Kelviq license activation.
