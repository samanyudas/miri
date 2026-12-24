# Progress

Updated: 2026-12-24 on branch `fix/late-slide-start-785`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the remaining open v1 work, such as [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **24 Dec 2026 (Late window slides, `fix/late-slide-start-785`, [#785](https://github.com/samanyudas/miri/issues/785), [engine PR #285](https://github.com/samanyudas/paneru/pull/285)):** With **Slide pictures of windows** on, some slides started late and jumped most of the way.
  Pictures now rest one frame while macOS draws the cover, and routine window pictures wait while a modifier key is held.
  A slide can still start late when no key is held or right as the keys go down.
  Pinned `vendor/paneru` to `663ede79` and moved `sync-commit` to it.
- **24 Dec 2026 (Full-height stacks and one Column Stack Picker, `feat/full-height-stacks-dock-picker-777`, [#777](https://github.com/samanyudas/miri/issues/777), [engine PR #280](https://github.com/samanyudas/paneru/pull/280)):** Added **Stack layout** (`Split height` / `Full height`) to Settings with a live preview, and one **Column Stack Picker** in Miri dock, the wider list with a tinted **Active** row that Sam chose.
  With **Slide pictures of windows** on, `⌃⌥↑` and `⌃⌥↓` slide the windows of a full-height stack, and layout changes and moves beside it slide pictures too.
  Pictures now show the focus each window has and sit in shared memory.
  Pinned `vendor/paneru` to `0edb88cf` and moved `sync-commit` to it.
- **24 Dec 2026 (Random engine tests with misbehaving apps and displays, `test/random-faults-760`, [#760](https://github.com/samanyudas/miri/issues/760), [engine PR #283](https://github.com/samanyudas/paneru/pull/283)):** Random engine tests only pressed Miri's own commands, so they never tried a hung app, a late move, or a display unplugged at a bad moment.
  They do now, and they find [#754](https://github.com/samanyudas/miri/issues/754), [#657](https://github.com/samanyudas/miri/issues/657), and [#377](https://github.com/samanyudas/miri/issues/377) again when those fixes are turned off.
  The pin fixes the bugs they found: [#769](https://github.com/samanyudas/miri/issues/769), [#770](https://github.com/samanyudas/miri/issues/770), [#771](https://github.com/samanyudas/miri/issues/771), [#779](https://github.com/samanyudas/miri/issues/779), [#780](https://github.com/samanyudas/miri/issues/780), and 17 that were not reproduced in the app.
  Known gap: about 1 in 6,000 random sequences still fails, so about one nightly run in 25 can fail with a seed to replay.
  Pinned `vendor/paneru` to `fdde2038` and moved `sync-commit` to it.
- **24 Dec 2026 (Clash guard stopped Miri with no other window manager, `chore/pin-clash-tuck-281`, engine PR [#281](https://github.com/samanyudas/paneru/pull/281)):** The engine tucked hidden columns at 5 pt, macOS lifted them to 32 pt, and the guard read that as another app moving windows.
  The engine now tucks at 32 pt. Pinned `vendor/paneru` to `22f82019` and moved `sync-commit` to it.
  Live run `20261224-043041` (engine `e18ce134`, which contains the fix): 250 fast scroll steps over Miri dock on two displays, 0 stops.
- **23 Dec 2026 (Auto-stop on competing window managers and external window clashes, `feat/auto-stop-window-clash`, [engine PR #277](https://github.com/samanyudas/paneru/pull/277), [engine PR #278](https://github.com/samanyudas/paneru/pull/278), [engine PR #279](https://github.com/samanyudas/paneru/pull/279)):** Added ChainYourMac (`com.ahmedgagan.paneru`, `ChainYourMac`, `PaneruHelper`) to `SetupChecker.competingManagers`, runtime competing-WM watching (`NSWorkspace.didLaunchApplicationNotification` plus a 2 s CLI process check) that yields hands-off into Waiting for setup and auto-resumes when the competing app quits, an always-on engine `WindowConflictGuard` circuit breaker (exit code `78`) that stops without auto-restarting or repositioning windows when another app repeatedly fights Miri's writes, a 5 s non-activating floating conflict banner with 22-language translations, and `ConflictDoesNotRestart` / `CompetingManagerStops` rules in `EngineLifecycle.tla`.
  Pinned `vendor/paneru` to `faa7a97b` and moved `sync-commit` to it.
- **23 Dec 2026 (Permanent latest DMG download URL on R2, `feat/latest-dmg-url`):** Updated `.github/workflows/publish-release.yml` to upload a mutable `latest/Miri.dmg` copy (`public, max-age=60, must-revalidate` with a versioned `Content-Disposition` filename) alongside `appcast.xml` on every stable release, documented it in `docs/release.md`, and added coverage in `scripts/tests/test_release_tooling.py`.
- **23 Dec 2026 (Smooth fade when unfocused windows dim and brighten, `feat/smooth-dim-fade-752`, [#752](https://github.com/samanyudas/miri/issues/752), [engine PR #276](https://github.com/samanyudas/paneru/pull/276)):** Unfocused window dimming now crossfades smoothly over 150 ms with a quadratic ease-out curve when animations are enabled, continues from current brightness on mid-fade reversals, snaps in one step when animations are off or Reduce Motion is on, and restores full brightness immediately on disable, stop, or quit.
  Pinned `vendor/paneru` to `e0c2e607` and moved `sync-commit` to it.
- **23 Dec 2026 (Focus test that failed on a busy machine, `test/pin-late-focus-click`, [engine PR #275](https://github.com/samanyudas/paneru/pull/275)):** `deferred_focus_question_from_back_frame_does_not_overwrite_back_or_swallow_fresh_click` failed once in CI on `main`.
  Only the test changed.
- **23 Dec 2026 (Config saves the engine ignored, `fix/config-replaced-file-765`, [#765](https://github.com/samanyudas/miri/issues/765), [engine PR #274](https://github.com/samanyudas/paneru/pull/274)):** The engine ignored a `config.toml` that a program replaced, and after `git checkout` or `ln -f` it stopped watching the file, so changes in Settings did nothing until a restart.
  It now reloads whenever the file is there after a change, and keeps watching a file that is gone.
  Pinned `vendor/paneru` to `ed246c0b` and moved `sync-commit` to it.
- **23 Dec 2026 (Maximize preview stretches to a width the app refuses, `fix/maximize-preview-refused-width`, [engine PR #273](https://github.com/samanyudas/paneru/pull/273)):** Maximize, restore, and maximize again under one cover moved the preview to full width without waiting for the window.
  A maximize that turns a resting cover now waits, as the first one does, and no fresh picture shows on a waiting cover.
  Pinned `vendor/paneru` to `ce03b91b`, moved `sync-commit` to it, and added both rules to `CoverMorph.tla`.
- **23 Dec 2026 (Nightly checks that test nothing, `ci/nightly-checks-run`):** The nightly mutation jobs built 0 mutants and still passed, and the property tests used the same seeds every night.
  `.github/workflows/nightly.yml` now mutates the engine crates, fails when no mutant reaches the tests, and starts the property tests at a new seed each night (`gh workflow run nightly.yml -f seed=<N>` repeats one).
  Pinned `vendor/paneru` to `d921e34d` ([engine PR #268](https://github.com/samanyudas/paneru/pull/268), [#270](https://github.com/samanyudas/paneru/pull/270), [#271](https://github.com/samanyudas/paneru/pull/271)) and moved `sync-commit` to it.
- **23 Dec 2026 (Empty `WriteSink::begin` step removed, `refactor/writer-drop-begin`, [#758](https://github.com/samanyudas/miri/issues/758), [engine PR #269](https://github.com/samanyudas/paneru/pull/269)):** Removed the window writer's `begin` step, which had done nothing since [#751](https://github.com/samanyudas/miri/issues/751), from the engine, its tests, and `WindowWriter.tla`.
  Pinned `vendor/paneru` to `7ea3b1d5` and moved `sync-commit` to it.
- **22 Dec 2026 (Skip trackpad gesture setup when no trackpad is connected, `fix/no-trackpad-setup-759`, [#759](https://github.com/samanyudas/miri/issues/759)):** Added IOKit trackpad detection (`AppleMultitouchTrackpadHIDEventDriver` and `BNBTrackpadDevice`, excluding Magic Mouse) in `SetupProbe` and `SetupObservation.hasTrackpad`.
  When no trackpad is connected, first launch leaves `strip_gesture = "off"`, `Set Up Miri` omits the Strip swipe section, and `Settings > Setup` and the Setup review badge omit trackpad gesture checks while `Settings > Gestures` remains available.
- **22 Dec 2026 (Windows of apps that are busy when Miri starts, `fix/busy-app-at-start`, [#754](https://github.com/samanyudas/miri/issues/754), [engine PR #267](https://github.com/samanyudas/paneru/pull/267)):** The engine skipped listing an app's windows when the app was too busy to answer at startup, and never listed them later.
  It now waits for the app off the main loop, with longer waits between tries (up to 30 s), then lists and tiles its windows.
  Pinned `vendor/paneru` to `39f399aa` and moved `sync-commit` to it.
- **22 Dec 2026 (VoiceOver and the default shortcuts, `docs/voiceover-caps-lock`, [#755](https://github.com/samanyudas/miri/issues/755)):** Recorded Sam's choice to keep the Control-Option defaults and point VoiceOver users to Caps Lock, in the keybinding reference and known limitations.
  Sam's hand check passed: Caps Lock with Right Arrow, H, and Q reaches VoiceOver while Miri runs, and Miri does not react.
- **22 Dec 2026 (Chrome windows sliding when a tool turns on `AXEnhancedUserInterface` mid-burst, `fix/enhanced-ui-mid-burst`, [#751](https://github.com/samanyudas/miri/issues/751), [engine PR #265](https://github.com/samanyudas/paneru/pull/265)):** The engine checked the setting only when a burst of window writes began and trusted an off value for 5 s, so Chrome animated every later move.
  The engine now checks it before each position and size write, and gives it back when writes settle or the engine stops.
  Pinned `vendor/paneru` to `2d78e94c` and moved `sync-commit` to it.
- **22 Dec 2026 (Per-display auto-center for wide displays, `feat/auto-center-wide-displays`, [#586](https://github.com/samanyudas/miri/issues/586), [engine PR #264](https://github.com/samanyudas/paneru/pull/264)):** Triaged [#586](https://github.com/samanyudas/miri/issues/586) to `ready-for-agent` and replaced Paneru's global boolean `options.auto_center` with a 3-mode per-display `AutoCenter` (`false`, `"wide"` for 2:1 or wider display bounds below the menu bar, `true`) in `vendor/paneru` (`158ef588`, merged in [engine PR #264](https://github.com/samanyudas/paneru/pull/264)).
  Fixed cross-display focus transitions in `autocenter_window_on_focus` so focus resolves the target window's own strip and display before `ActiveDisplayMarker` moves, and clamped oversized columns into the viewport.
- **22 Dec 2026 (`v0.1.6` release and [#698](https://github.com/samanyudas/miri/issues/698) closed):** Published [`v0.1.6`](https://github.com/samanyudas/miri/releases/tag/v0.1.6) (`4443500d`, build `18`, engine `b515599a`, `KELVIQ_ENV=sandbox`) with [#740](https://github.com/samanyudas/miri/pull/740)-[#748](https://github.com/samanyudas/miri/pull/748).
  Closed [#698](https://github.com/samanyudas/miri/issues/698) (Sparkle update windows behind Settings, fixed in [#699](https://github.com/samanyudas/miri/pull/699)) after Sam's check on the signed `v0.1.5` to `v0.1.6` update.
- **12-21 Dec 2026 (Earlier milestones):** Clean-copy UI pass ([#747](https://github.com/samanyudas/miri/pull/747)), Window by window + Always center swipes ([#748](https://github.com/samanyudas/miri/pull/748), [engine PR #263](https://github.com/samanyudas/paneru/pull/263)), Find a Window search focus, persistent manual float overrides ([engine PR #262](https://github.com/samanyudas/paneru/pull/262)), minimized windows in Find a Window ([engine PR #260](https://github.com/samanyudas/paneru/pull/260), [engine PR #261](https://github.com/samanyudas/paneru/pull/261)), Find a Window Spotlight redesign ([#743](https://github.com/samanyudas/miri/pull/743)), menu bar popover, Window Rules sheet, CoverMorph fix ([#736](https://github.com/samanyudas/miri/issues/736)), runtime perf wave ([#734](https://github.com/samanyudas/miri/pull/734)-[#739](https://github.com/samanyudas/miri/pull/739)), formal verification Waves 1-2 ([#727](https://github.com/samanyudas/miri/pull/727)-[#731](https://github.com/samanyudas/miri/pull/731)), direct Mach IPC ([#718](https://github.com/samanyudas/miri/pull/718)), and earlier milestones live in `git log`.

## Next

Upstream Paneru [#505](https://github.com/karinushka/paneru/pull/505) remains open and is mergeable at `30e37091` after merging upstream `testing`.

Each phase lands as its own PR or PRs.
Record every acceptance result in the [acceptance ledger](docs/acceptance-ledger.md).

1. Finish the remaining v1 features.
   - Record acceptance check S-1 on the frozen release candidate (Sam's hand check of both swipe targets passed on 13 November 2026, `#212`).
   - Run the stack overflow (S-5) and stack limit (S-7) hardware checks, and record them against the frozen release candidate.
   - Verify every Strip gestures checklist item and the settling behavior on a real trackpad.
2. Finish the remaining v1 release-readiness items in [#82](https://github.com/samanyudas/miri/issues/82).
   The public release path (Developer ID signing, Apple notarization, Cloudflare R2 DMG/appcast hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap`) is built and live-verified on pre-launch `v0.1.1`-`v0.1.6` (`KELVIQ_ENV=sandbox`), including `#642` release-bundle selftests in CI ([run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784), [#395](https://github.com/samanyudas/miri/issues/395) closed).
   Before `v1.0.0`, switch `KELVIQ_ENV` to `production` with production Kelviq credentials, wire `miriwm.app` download links, and freeze the `v1.0.0` release candidate ([#82](https://github.com/samanyudas/miri/issues/82)).
3. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
4. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing v1.

## Blockers

- None.
  Developer ID signing, Apple notarization, Cloudflare R2 release hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap` are live.

## Last verification

- **24 Dec 2026 (`fix/late-slide-start-785`, [#785](https://github.com/samanyudas/miri/issues/785), engine `663ede79`):** Every engine CI command passes on Sam's Mac (2,194 tests, 2,302 with default features), as GitHub had no free macOS runner for one job.
  Slides filmed with test windows: 3 of 70 started late before (`20261224-145802`, `20261224-151711`), and 0 of 100 after (`20261224-150106`, `20261224-150349`, `20261224-151936`).
- **24 Dec 2026 (`feat/full-height-stacks-dock-picker-777`, [#777](https://github.com/samanyudas/miri/issues/777), engine `0edb88cf`):** Engine tests pass (2,191 and 2,299 with default features), and so do all Paneru models.
  Live runs `20261224-120135` (12 slides, landed in 258 to 295 ms) and `20261224-120352` (picker for 2, 3, and 5 apps and 5 windows of one app) used test windows, and Sam approved the pace.
  Sam checked that a fast two-finger scroll over Miri dock no longer brings up the clash message.
  A 3-round review with `gpt-6.3-astra` ended in approval.
- **23 Dec 2026 (`feat/auto-stop-window-clash`, engine pin `faa7a97b`):** Verified every engine CI command locally (`fmt`, all 4 `clippy` passes, `--no-default-features` and default-features workspace tests across [engine PR #277](https://github.com/samanyudas/paneru/pull/277), [#278](https://github.com/samanyudas/paneru/pull/278), and [#279](https://github.com/samanyudas/paneru/pull/279)), `make check` (lint, Swift lint/build/tests, engine lint/build/tests, e2e selftests, DMG packaging), `make verify-engine-lifecycle` (19/19 rules across 18,375 states; 15/15 mutants), and `make verify-paneru-invariants` (7 specs + 57 mutants); live `verify-miri` run `20261223-172445` verified on `b0a2d856` (pending re-run on `faa7a97b` when Sam is hands-off).
- **23 Dec 2026 (`feat/latest-dmg-url`):** Verified `make lint` (docs, harness tests including `test_release_tooling.py`, ShellCheck, actionlint, compat, swift-invariants) and `scripts/ci-needs-native.py` (`lint`-only).
  Live R2 upload of `latest/Miri.dmg` requires running `Publish Release (R2 & Homebrew)` via `workflow_dispatch` after merge (Sam owns release runs and R2 credentials).
- **23 Dec 2026 (`feat/smooth-dim-fade-752`, [#752](https://github.com/samanyudas/miri/issues/752), engine pin `e0c2e607`):** Verified engine CI (4/4 green on [engine PR #276](https://github.com/samanyudas/paneru/pull/276)), `make check`, `make verify-paneru-invariants`, 1-round Opus review approval (`claude-opus-5-6` on `high`), and live `verify-miri` runs `20261223-121437` (before) and `20261223-121555` (after): 3-5 intermediate brightness levels per window finishing in 116.7-166.7 ms (0 before), smooth mid-fade reversal at 94-118 ms, 1-step change with Animate window movement off, full brightness restored mid-fade on disable/stop/quit, and 8 s idle CPU 0.240% vs 0.267% before.
- **23 Dec 2026 (`refactor/writer-drop-begin`, [#758](https://github.com/samanyudas/miri/issues/758), engine pin `7ea3b1d5`):** Verified every engine CI command locally (GitHub had no free macOS runners), `make verify-paneru-invariants`, and 1-round Opus review approval (`claude-opus-5-6` on `high`).
- **22 Dec 2026 (`fix/no-trackpad-setup-759`, [#759](https://github.com/samanyudas/miri/issues/759)):** Verified `make pre-push`, `make strings` (0 missing/broken across 22 languages), `make swift-test` (417/417 in 39 suites), signed `make build`, 1-round `opus-loop` approval (`claude-opus-5-6` on `high`), host MacBook Air `verify-miri` run `20261222-220542` (built-in trackpad behavior intact), and before/after Tart macOS 15.7.7 (`24G720`) VM checks with both `AppleMultitouchTrackpadHIDEventDriver` and `BNBTrackpadDevice` empty (conflicting prefs, missing prefs, and seeded `strip_gesture = "four"` all kept `strip_gesture = "off"` on first launch and hid Strip swipe and Setup trackpad rows).
- **22 Dec 2026 (`fix/busy-app-at-start`, [#754](https://github.com/samanyudas/miri/issues/754), engine pin `39f399aa`):** Verified engine CI (3/3 green on [engine PR #267](https://github.com/samanyudas/paneru/pull/267)), the full engine suite on the merged tree, `make verify-paneru-invariants`, 2-round Opus review approval (`claude-opus-5-6` on `high`), and `verify-miri` runs with Chrome paused during start: 0 of 5 rounds tiled before (`20261222-161109`), 5 of 5 paused rounds tiled within 1 s of resuming after (`20261222-183022`, engine `969cdb85`).
- **22 Dec 2026 (`v0.1.6`, `4443500d`, engine `b515599a`):** [Release run 50967887458](https://github.com/samanyudas/miri/actions/runs/50967887458) passed signing, notarization, Gatekeeper, and release selftests (`observed-ungranted` on the runner), and [Publish Release run 50971198286](https://github.com/samanyudas/miri/actions/runs/50971198286) passed.
  The public DMG checksum, appcast (build `18`), Homebrew cask, and `CHANGELOG.md` all match `v0.1.6`.
  Sam updated a Mac from `v0.1.5` through Sparkle: the update dialog and progress window opened in front of Settings, and Miri reopened as `0.1.6`.
  No acceptance-ledger checks ran on `v0.1.6`.
  Earlier verification entries (`#586`, `#677`-`#748`, `#751`, `v0.1.4`-`v0.1.5`) live in `git log`.
