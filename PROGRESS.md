# Progress

Updated: 2026-11-30 on branch `feat/84-keep-stack-window-in-front`, based on `main` at `1ccb13c9`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the open v1 work under the [`v1 blocker` label](https://github.com/samanyudas/miri/issues?q=is%3Aopen+label%3A%22v1+blocker%22), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **30 Nov 2026 (Keep selected stack window in front):** Implemented [#84](https://github.com/samanyudas/miri/issues/84) ([engine PR #223](https://github.com/samanyudas/paneru/pull/223), `7218727`) so each overlapping stack keeps its most recently explicitly selected window raised in front of its stack mates after focus leaves, with stationary frames, startup-snapshot exclusion, column-move retention, and pruning on close/unstack/float/maximize, verified with `sol-loop` (2 rounds with `gpt-6.2-sol`, approved) and live `verify-miri` runs `20261130-000103` and `20261130-000257`.

- **29 Nov 2026 (Surface floating windows shortcut):** Added **Bring floating windows to front** (`window_raise_floating`, default `⌃⌥⇧F`, `default_bindings_version = 7`) and listed **Focus tiled window** (`window_focus_managed`, unbound by default) in Settings > Shortcuts, with preview scenes, 22-language translations, version-7 upgrade tests, and live `verify-miri` proof (`20261129-231116`).
- **29 Nov 2026 (Menu bar icon animation):** Added a display-synced (`CADisplayLink`) spring animation to the menu bar icon on window management Stop and Start ([#581](https://github.com/samanyudas/miri/pull/581)), keeping the original solid/hollow fill (`1.6pt` / `1.4pt` stroke, `0.45` / `0.30` right-pane opacity) while springing the horizontal movement of the two panes (`-0.5pt` / `+0.5pt`), with velocity-preserving mid-flight interruption and opacity-only Reduce Motion fallback.
- **29 Nov 2026 (Window Rules):** Added Settings > Window Rules ([#569](https://github.com/samanyudas/miri/issues/569), [engine PR #220](https://github.com/samanyudas/paneru/pull/220), `7e629213`) with open-window picking, reliable-match suggestion (`AXIdentifier`, distinctive subrole, static title) and unreliable fallbacks (**All windows of this app**, **Title contains**, atomic **Float once** via `window float id <id>`), live preview of matching open windows, specificity-first and Settings-order tie-breaking, immediate live reloads honoring manual Float and Tile overrides, basic **Open in background** (`dont_focus`), and 22-language translations.
  Split the update-restart and zero-keystroke-loss macOS feasibility investigation into [#578](https://github.com/samanyudas/miri/issues/578).
- **29 Nov 2026 (Per-shortcut app exclusions):** Added per-shortcut app exceptions in Settings > Shortcuts ([#566](https://github.com/samanyudas/miri/issues/566), pinning [engine PR #219](https://github.com/samanyudas/paneru/pull/219), `816a75d9`) using Miri-managed `[windows."miri-shortcut-exception-<bundleID>"]` rules with Paneru's `bindings_passthrough`, frontmost-app filtering for Miri's Carbon shortcuts (`Stop window manager`, `Find a window`), an **Except in apps** popover app picker with inline exception pills, and 22-language translations.
- **28 Nov 2026 (Paneru upstream backports):** Merged [engine PR #217](https://github.com/samanyudas/paneru/pull/217) and [engine PR #218](https://github.com/samanyudas/paneru/pull/218) into `miri/v0.5.3` (`6740b197`) and pinned them in Miri, mirroring `window_consume`, `window_expel`, `window_displaymove_<id>`, `window_displaysend_<id>`, and `mouse_display_<id>` in `EngineCommand.swift`, and adding the **Focus window under pointer** (`[options].focus_follows_mouse`) switch in Settings > General > Pointer.
- **28 Nov 2026 (Window navigation):** Added **Focus previous window** (`window_focus_previous`) and **Find a window** (menu bar + `[miri].find_window_shortcut`, pinning [engine PR #216](https://github.com/samanyudas/paneru/pull/216), `b6963094`), with fuzzy title/app search, nonactivating AppKit search field, and keyboard navigation.
- App foundation, engine integration, configuration, default shortcuts, shortcut customization, gesture controls, drag insertion (hand-checked 31 Oct 2026), swipe-target hand check (13 Nov 2026, `#212`), and TLA+ engine lifecycle verification (`verification/engine-lifecycle/`) are merged.
- **28 Nov 2026 (Settings menu focus):** Fixed choosing **Settings…** from the menu bar leaving keyboard focus in another app ([#565](https://github.com/samanyudas/miri/issues/565), [engine PR #215](https://github.com/samanyudas/paneru/pull/215), `af6dc443`) by counting visible floating windows as surviving focused windows and restricting the no-focused-survivor fallback in `window_destroyed_trigger` to active-strip windows.
- **28 Nov 2026 (Paneru v0.5.3 upgrade):** Merged upstream Paneru `v0.5.3` (`24edaa97`) into new fork branch `miri/v0.5.3` (`45003652`), preserving Miri's swipe physics, thumb rejection, `focus_on_close`, and `PendingWidthSettlement`, and updated Miri's submodule pin, compatibility checks, build script, and docs.
- **27 Nov 2026 (Close and quit focus direction):** Fixed closing a window or quitting an app jumping to the leftmost column or dropping focus ([#562](https://github.com/samanyudas/miri/issues/562), [engine PR #214](https://github.com/samanyudas/paneru/pull/214), `8657eeb4`), and added the **When a window closes, focus** (**Left** / **Right**) setting in Settings > Layout (`[options].focus_on_close`).
- **27 Nov 2026 (Codebase untangling):** Merged [#558](https://github.com/samanyudas/miri/pull/558) and [#559](https://github.com/samanyudas/miri/pull/559) (pinning [engine PR #213](https://github.com/samanyudas/paneru/pull/213), `6d7f6e7`), deleting unused Swift files, simplifying Miri/MiriCore/Paneru subsystems, fixing FFI/overlay/edge-slice bugs, and syncing `EngineLifecycle.tla`.
- **27 Nov 2026 (Maximize refusal and unknown bindings):** Merged [#557](https://github.com/samanyudas/miri/pull/557) ([#554](https://github.com/samanyudas/miri/issues/554), [engine PR #212](https://github.com/samanyudas/paneru/pull/212), `1af42c07`) adding a `350 ms` refusal grace window and `MaximizeRefused` recovery, and [#556](https://github.com/samanyudas/miri/pull/556) ([#555](https://github.com/samanyudas/miri/issues/555), [engine PR #211](https://github.com/samanyudas/paneru/pull/211), `8fbe890`) skipping unknown `[bindings]` commands on startup while reporting the notice.
- **25-26 Nov 2026 (Recent fixes):** Auto-floating mounted DMG installer windows ([#550](https://github.com/samanyudas/miri/issues/550), [engine PR #210](https://github.com/samanyudas/paneru/pull/210)), preserving stacked column width on relaunch ([#517](https://github.com/samanyudas/miri/issues/517), [engine PR #209](https://github.com/samanyudas/paneru/pull/209)), multilingual and fuzzy shortcut search across 22 `.lproj` localizations, menu bar Show Logs in Finder activation ([#534](https://github.com/samanyudas/miri/issues/534)), and trackpad resting thumb and palm rejection ([engine PR #208](https://github.com/samanyudas/paneru/pull/208)).

## Next

Upstream Paneru [#505](https://github.com/karinushka/paneru/pull/505) remains open and is mergeable at `30e37091` after merging upstream `testing`.
Paneru formatting, strict Clippy, and all-target tests passed on that commit.

Each phase lands as its own PR or PRs.
Record every acceptance result in the [acceptance ledger](docs/acceptance-ledger.md).

1. Finish the remaining v1 features.
   - Record acceptance check S-1 on the frozen release candidate (Sam's hand check of both swipe targets passed on 13 November 2026, `#212`).
   - Run the stack overflow (S-5) and stack limit (S-7) hardware checks, and record them against the frozen release candidate.
   - Verify every Strip gestures checklist item and the settling behavior on a real trackpad.
2. Build the public release path, in parallel with phase 1.
   Integrate Sparkle updates, then production signing, notarization, the release DMG, and the Homebrew cask.
   Verify install, upgrade, and Accessibility attribution on the released bundle.
3. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
4. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing v1.

## Blockers

- Developer ID enrollment is pending and blocks signed, notarized releases.

## Last verification

- **29 Nov 2026 (`feat/menubar-icon-animation`, [#581](https://github.com/samanyudas/miri/pull/581)):** Passed `make pre-push` (`check-docs`, 83 harness tests, ShellCheck, `actionlint`, `check-compat`, `swift-format`, `cargo fmt`), `make strings` (22 languages, 0 missing), `make swift-test` (245 tests in 29 suites), `make build`, `make e2e` (`observed-granted`, `recovered`), and `make package` (`Miri-Developer-8b7c018c.dmg`, 20M).
  Live `verify-miri` run `20261129-214712` verified the classic-fill + spring-pane-movement transition on both **Stop Window Management** and **Start Window Management** on the real macOS menu bar, restored the 9-window session cleanly (`layout check passed`), and released the live-test lock.
- **29 Nov 2026 (`feat/569-window-rules`, engine `7e629213`):** Merged [engine PR #220](https://github.com/samanyudas/paneru/pull/220) into `miri/v0.5.3` (`7e629213`, tree identical to `a1e09904`).
  Passed `make engine-lint`, default-feature `cargo clippy --all-targets -- -D warnings`, `make engine-test` (45 lib + 1,736 bin tests), `make swift-lint`, `make strings` (22 languages, 0 missing), `make swift-test` (241 tests), `make docs`, `make harness-tests` (83 tests), `make build`, and all 3 GitHub Actions checks on [engine PR #220](https://github.com/samanyudas/paneru/pull/220).
  Live `verify-miri` runs `20261129-115635`, `20261129-120323`, and `20261129-124340` verified `V cutoff` (0 cut off across 6 pages at 880x640), Settings > Window Rules empty state, **Pick Window…** listing live fixtures, unreliable fallback showing **All windows of this app**, **Title contains**, and **Float once**, **Float Once** atomically floating only `fixture-1` (`window float id <id>`) while `fixture-2` stayed focused and tiled without creating a rule, saving a **Float** rule floating `fixture-2` immediately via live reload, and removing the rule returning `fixture-2` to tiled while `fixture-1`'s manual Float override stayed intact, then restored the 11-window session cleanly and released the live-test lock.
- **29 Nov 2026 (Finder background drag hand check):** Sam dragged the test image from Finder into TextEdit with **Focus window under pointer** off and on.
  In both trials, TextEdit received the image and neither window moved.
  Sam used the stable `main-e8dabc0e-finder-hand` bundle at app commit `e8dabc0e` and engine commit `816a75d9`.
- **29 Nov 2026 (Content drag between tiled windows):** On `main` at `e8dabc0e` with engine `816a75d9`, synthetic HID drags delivered the exact test file and text with **Focus window under pointer** off and on.
  All 220 WindowServer samples in run `20261129-042113` kept both fixture frames unchanged.
  The destination had focus before each drag, and the source fixture reported itself active at each mouse-down callback.
  In Finder follow-up `20261129-042506`, independent samples found the destination frontmost while the button was held under either setting.
  All 110 pointer-tool samples kept both frames unchanged, and the receiver recorded no drop in either Finder trial.
  Both runs restored the prior build, configuration, and 10-window layout, then released the live-test lock.
- **29 Nov 2026 (`feat/566-shortcut-app-exclusions`, engine `49a90f02`):** Passed `make swift-lint`, `scripts/sync-strings.sh --check` (22 languages), `make swift-test` (236 tests), `make engine-lint`, `make engine-test` (45 lib + 1,729 bin tests), and `make build`.
  Live `verify-miri` run `20261129-022210` verified per-shortcut `ctrl-h` exclusion on `fixture-2` with `fixture-1` and `fixture-3` tiled beside it: `ctrl-h` focused `fixture-2` from non-excluded `fixture-3`, stayed on excluded `fixture-2`, `ctrl+alt-leftarrow` (second shortcut for Focus column left) still focused `fixture-1` from `fixture-2`, `ctrl-h` stayed passed through to `fixture-2` across `V relaunch` (quit and reopen Miri), and removing the exception in Settings > Shortcuts immediately restored `ctrl-h` focusing `fixture-1` from `fixture-2`.
  Live `verify-miri` run `20261129-023117` verified `V cutoff` passed with 0 cut off across all 6 Settings pages at 880x640, restored the 9-window session, and released the live-test lock.
- **28 Nov 2026 (`chore/pin-paneru-upstream-backports`, engine `6740b197`):** Merged [engine PR #217](https://github.com/samanyudas/paneru/pull/217) (`cd6ce0d3`) and [engine PR #218](https://github.com/samanyudas/paneru/pull/218) (`6740b197`) into `miri/v0.5.3`.
  Passed `make pre-push` (`check-docs`, 83 harness tests, ShellCheck, `actionlint`, `check-compat`, `swift-format`, `cargo fmt`), `make strings` across 22 languages, `make swift-test` (232 tests), `make engine-lint`, `make engine-test` (1,728 tests `--no-default-features`), `make build`, `make e2e`, and `make package`.
  Live `verify-miri` run `20261128-230257` confirmed `window consume`, `window tabbeddisplay`, and `window expel` (including raising and focusing the remaining tabbed sibling in both the engine and macOS) with fixture captures and video.
  Live `verify-miri` run `20261128-230442` confirmed `window displaymove` (display 3 to 1 and back with focus following), `window displaysend` (display 3 to 1 while keeping focus on display 3), and `mouse display` round-trip, restoring the 8-window session cleanly and releasing the live-test lock.
  Live `verify-miri` runs `20261129-000017` and `20261129-000349` confirmed `V cutoff` (0 cut off across 6 pages at 880x640), Settings > General > Pointer **Focus window under pointer** toggling `[options].focus_follows_mouse` in `config.toml`, live pointer hover focusing `fixture-1` without scrolling when on, and hover leaving focus unchanged when off, restoring the session and releasing the live-test lock.
- **28 Nov 2026 (Window navigation, engine `b6963094`):** Merged [engine PR #216](https://github.com/samanyudas/paneru/pull/216), fixed picker end-editing submit regression, active-screen centering, shortcut toggle, multi-word fuzzy matching, hidden-app floating window filtering, same-frame frontmost focus handling, and rejected-focus history cleanup.
  Live run `20261128-131439` confirmed previous-window round trip, typed query + Escape cancellation without submitting, fuzzy query + Return, Down-arrow selection + Return, shortcut toggle closed, and picker UI screenshot inspection, then restored configuration and session and released the live-test lock.
- **28 Nov 2026 (`fix/565-settings-focus-on-menu-close`, engine `af6dc443`):** Reproduced [#565](https://github.com/samanyudas/miri/issues/565) on unmodified `main` (`c2502e79`, engine `45003652`, `verify-miri` run `20261128-114611`) with both Accessibility and pointer menu selection, confirmed it disappeared with the engine stopped (`20261128-114719`), and verified it fixed on the rebuilt bundle (`20261128-115240` and `20261128-115357`, covering visible control AX and pointer, partly off-screen AX recovery, and direct `cmd-w` keyboard delivery without another click).
  Passed `make engine-lint`, `cargo clippy --all-targets -- -D warnings`, `make engine-test` (1,682 tests `--no-default-features`), and default-feature `cargo test` with `lua` (1,797 tests).
- **28 Nov 2026 (Fully off-screen Settings):** In run `20261128-110621`, test-only placement put the open Settings window outside both displays on `c2502e79` with engine `45003652`.
  The normal Settings menu returned the same window to the visible area with both Accessibility and synthetic pointer input.
  Follow-up run `20261128-111520` confirmed that macOS sent focus to another app after both fully off-screen recoveries and the fully visible control.
  Retry `20261128-112350` briefly reported Miri as focused in Accessibility while the fixture was still foreground.
  Ardia owned focus from the first fully visible sample through the end of the 5 s observation.
  [#565](https://github.com/samanyudas/miri/issues/565) tracks the focus failure and records the visible control.
  The run restored the saved session and released the live-test lock.
- **28 Nov 2026 (`chore/upgrade-paneru-v0.5.3`, engine `45003652`):** Passed `make pre-push` (`make lint`, `check-compat`, `swift-format`, `cargo fmt`), `make swift-lint`, `make engine-lint`, default-feature `cargo clippy --all-targets -- -D warnings`, `make engine-test` (1,680 tests `--no-default-features`), `cargo test` with `lua` (1,781 tests), `make build`, `make swift-test` (229 tests), `make e2e`, `make package`, and live `verify-miri` run (`20261128-024419`) verifying keyboard focus east/west, stack/unstack with `v0.5.3` `column`/`row` state, dual-display `movedisplay` (display 3 to display 1), and clean exit recovery.

- **27 Nov 2026 (`fix/close-window-focus-direction`, engine `8657eeb4`):** Passed `make check` (`make lint`, `make compat`, `make swift-lint`, `make strings` across 22 languages, `make engine-lint`, `make build`, `make swift-test`, `make engine-test`, `make e2e`, `make package`) and live `verify-miri` runs (`20261127-185203`, `20261127-185350`) covering close-window (Left), quit-app (Left and Right), Settings > Layout toggle, and `verify-miri cutoff`.
- **27 Nov 2026 (`#558`/`#559`, engine `6d7f6e7`):** Passed `make pre-push`, `make swift-test` (229 tests), `make strings`, `make engine-lint`, `make engine-test` (1,643 tests `--no-default-features`, 1,754 tests with `lua`), `make verify-engine-lifecycle` (198 states, exit 0), `make build`, `make package`, `make e2e`, and live `verify-miri` single- and dual-display runs.
- **27 Nov 2026 (`chore/trim-guard-and-lifecycle-sync`):** Passed `make pre-push` (`check-docs`, 82 harness tests, ShellCheck, `actionlint`, `check-compat`, `swift-format`, `cargo fmt`) and `make verify-engine-lifecycle` (198 states, exit 0).
  `make native` was skipped because no Swift or Rust product code changed.
- **27 Nov 2026 (`docs/trim-agent-context`):** Passed `make lint` (`check-docs`, harness tests, ShellCheck, `actionlint`, `check-compat`) and `git diff --check`.
  `make native` was skipped because only Markdown documentation and skill frontmatter changed.
