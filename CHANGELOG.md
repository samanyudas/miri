# Changelog

<!-- Generated from published GitHub Releases by scripts/generate-changelog.py. Do not edit by hand. -->

All notable changes to Miri are generated here from published GitHub Releases.

## [v0.1.3](https://github.com/samanyudas/miri/releases/tag/v0.1.3) - 2026-12-12

### Added

- **Added: Quit and reopen Miri on cask upgrades when running** ([#637](https://github.com/samanyudas/miri/pull/637))
  During `brew upgrade --cask miri`, Homebrew previously replaced `Miri.app` on disk without quitting the running `Miri.app` / `miri-engine` process, leaving the old version running in memory until the user manually quit and reopened Miri.

## [v0.1.2](https://github.com/samanyudas/miri/releases/tag/v0.1.2) - 2026-12-12

### Added

- **Added: Publish DMG and inline-notes appcast to Cloudflare R2** ([#636](https://github.com/samanyudas/miri/pull/636))
  Sparkle updates were loading the full GitHub release webpage inside the update window (which also breaks once the source repo becomes private), Homebrew 5 emitted a deprecation warning for `depends_on macos: ">= :sequoia"`, and publishing a `workflow_dispatch` draft release created a `v*` tag that triggered a duplicate `release.yml` build.

## [v0.1.1](https://github.com/samanyudas/miri/releases/tag/v0.1.1) - 2026-12-12

### Fixed

- **Fixed: Skip redundant accessibility prompt on macOS before 27.3** ([#635](https://github.com/samanyudas/miri/pull/635))
  On macOS 15 through 27.2, clicking **Open System Settings** for Accessibility calls `SetupProbe.promptAccessibilityTrust()` (`AXTrustedCheckOptionPrompt: true`) at the same time it opens System Settings and Miri's bottom drag-and-drop guide bar.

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
