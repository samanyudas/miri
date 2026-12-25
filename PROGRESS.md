# Progress

Updated: 2026-12-25 on branch `feat/public-miri-cli-802`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the remaining open v1 work, such as [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **25 Dec 2026 (Public `miri` CLI, `feat/public-miri-cli-802`, [#802](https://github.com/samanyudas/miri/issues/802)):** Shipped a thin, Miri-owned `miri` CLI (`MiriCLI` target bundled at `Contents/Resources/bin/miri` in `Miri.app` and `Miri Developer.app`, with Homebrew cask `binary` stanza in `scripts/render-homebrew-cask.py`) communicating directly over Mach IPC with the bundle's own `miri-engine` (`io.github.samanyudas.miri.engine` vs `.dev.engine`, no `--dev` flag and no new `Miri.app` IPC).
  Supports allowlisted `miri window ...` commands (fire-and-forget exit `0`, rejecting non-`window`, `virtual*`, and `tabbeddisplay` commands with exit `2`), `miri query state` versioned JSON (`version: 1`, `strips`, and nullable `display_id` per window), and Miri-owned runtime error wording (`Miri is not managing windows. Open Miri to see why.`), plus [docs/cli.md](docs/cli.md) with Raycast Script Command examples.
- **25 Dec 2026 (Profile Miri and reduce CPU/wakeups, `perf/profile-hotspots`, [engine PR #287](https://github.com/samanyudas/paneru/pull/287), [#288](https://github.com/samanyudas/paneru/pull/288)):** Profiled idle and 25-cycle `bench-scroll` runs on `Miri Developer.app` and cut combined idle CPU from 1.02% to 0.24-0.27% (-74% to -76%) and combined active `bench-scroll` CPU from 25.11% to 12.99-13.45% (-46% to -48%), with `Miri` app active CPU down 70% (11.14% to 3.30-3.36%), instructions/cycle down 51% (307.9M to 149.3M), and wakeups down 78% (2,476 to 534-557).
  Engine changes: cached `screen_locked()` via `WorkspaceObserver` lock/unlock notifications with a 2 s TTL and added an uncached `screen_locked_fresh()` re-check right before destructive window removal, cached display UUIDs and gated `showing_edge_slices`/`present_slices` when shared edge slices or DEBUG logging are off, coalesced mid-motion geometry-only `OnScreenChanged` broadcasts (80 ms), added fast paths for disabled covers and window dimming, switched CLI `QueryPayload` rendering to direct `serde_json::to_string`, and skipped `tracing_subscriber` setup for pure client CLI subcommands.
  App changes: moved periodic competing-WM process scanning off `@MainActor` with zero per-PID string allocations (covering all competing managers including `Amethyst`), filtered `didLaunchApplicationNotification` in O(1), raised fallback trust poll to 1 s, moved Miri dock lens and focus-rail spring animations from SwiftUI's 120 Hz CPU loop to GPU-composited `CALayer` `CASpringAnimation` with dynamic Light/Dark color resolution, isolated outer chrome shadows onto the backdrop pill, made `DockColumnSlotView` `Equatable`, and coalesced same-strip dock refreshes.
  Pinned `vendor/paneru` to `76657a74` and moved `sync-commit` to it.
- **25 Dec 2026 (Localized license pricing with offline fallback, `feat/localized-license-pricing-776`, [#776](https://github.com/samanyudas/miri/issues/776)):** The Buy a lifetime license cards in `Activate Miri` now fetch localized prices from Kelviq's `monetization/product-offering` endpoint on sheet open using the build's environment (`sandbox` or `production`) and format them for the active locale.
  Bundled USD defaults (`$13.99`, `$24.99`, `$39.99`, `$139.99`) render on frame one, successful responses cache `{ currency, prices, fetchedAt }` per environment and product in `UserDefaults`, and network failures show a subtle offline note with automatic 5-second retry while the sheet stays open.
- **24 Dec 2026 (Window Rules buttons in German, `fix/window-rules-buttons-cut-off`):** The two buttons at the top of Settings > Window Rules keep their full titles, and the subtitle wraps instead.
- **24 Dec 2026 (License page matches the other Settings pages, `feat/license-strip-hero`):** Settings > License now uses the shared hero card, labelled sections, and standard buttons, with a strip picture that shows one column per Mac on the license.
  Sam chose this layout from five prototypes.
- **24 Dec 2026 (1-click license activation deep link, `feat/license-activation-deep-link-775`, [#775](https://github.com/samanyudas/miri/issues/775)):** Registered the `miri://` URL scheme in `Info.plist` and added `miri://activate?key=MIR...` handling in `MiriCore` and the app.
  Opening a valid link brings Miri to the front, pre-fills the key field, and activates automatically when unlicensed (or re-verifies an expired offline lease for the same key), while showing a 1-click **Replace License** confirmation that frees the superseded seat when already activated with a different key.
  Invalid links surface a clear error without touching the stored license, and the manual Paste button and `MIR`-prefix checks remain intact.
- **24 Dec 2026 (Missing permission message, `fix/missing-permission-message`, stacked on `fix/clash-notice-ui`):** Right after Accessibility is turned off, macOS can still tell Miri that it is on, while each new engine sees that it is off.
  Miri then showed "Stopped after engine failures" and did not start again.
  Now the engine's answer wins after three such exits: Miri waits for the permission, asks a fresh process, and starts by itself.
  Live runs `20261224-185550` (Sam switched the permission) and `20261224-190437` (forced case) pass with engine #282.
  Pinned `vendor/paneru` to `b64dc916`, so the engine no longer opens Paneru's own permission dialog inside Miri ([engine PR #282](https://github.com/samanyudas/paneru/pull/282)).
- **24 Dec 2026 (Window clash notices, `fix/clash-notice-ui`):** The clash banner and the System Settings guide measured themselves as 0 by 0, so the banner opened 320 pt wide instead of 440 pt and was cut off.
  Both panels now take the size of their content, and a new `MiriTests` target imports the app and checks that size.
  The menu bar popover and the banner now use the macOS layout, text colors, symbols, accent color, and buttons (Sam's request), and a window clash is a warning instead of a crash.
  The popover header keeps the Miri icon (Sam, 24 Dec).
  Each popover notice is one line with one button, and titles are one weight lighter (Sam, 24 Dec). **Cancel Automatic Start** and **Show Logs in Finder** moved to **More options**.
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
- **12-23 Dec 2026 (Earlier milestones):** `v0.1.6` release and [#698](https://github.com/samanyudas/miri/issues/698), `WriteSink::begin` removal ([#758](https://github.com/samanyudas/miri/issues/758)), nightly checks, maximize preview fix, replaced-config reload ([#765](https://github.com/samanyudas/miri/issues/765)), smooth dim fade ([#752](https://github.com/samanyudas/miri/issues/752)), permanent latest DMG URL, auto-stop on competing window managers and external window clashes, trackpadless setup ([#759](https://github.com/samanyudas/miri/issues/759)), VoiceOver Caps Lock note ([#755](https://github.com/samanyudas/miri/issues/755)), per-display auto-center ([#586](https://github.com/samanyudas/miri/issues/586)), clean-copy UI pass ([#747](https://github.com/samanyudas/miri/pull/747)), Window by window + Always center swipes ([#748](https://github.com/samanyudas/miri/pull/748)), Find a Window Spotlight redesign ([#743](https://github.com/samanyudas/miri/pull/743)), and earlier milestones live in `git log`.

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

- **25 Dec 2026 (`feat/public-miri-cli-802`, [#802](https://github.com/samanyudas/miri/issues/802)):** `make check` (lint, Swift lint, 22-language strings, engine lint/tests, signed app build with `Contents/Resources/bin/miri`, 457 `MiriCoreTests` + 5 `MiriTests`, `e2e` selftests, DMG package with CLI signature verification) passes.
  Live `verify-miri` run `20261225-224020` on `Miri Developer.app` verified pre-begin bundle isolation against running `/Applications/Miri.app`, symlink invocation (`miri 0.0.1`), `miri query state` (`version: 1`, `strips`, `display_id`), `miri window focus west|east|id`, `maximize` toggle (`1021 -> 2042 -> 1021`), `center`, exit-`2` rejections (`quit`, `restart`, `state`, `window tabbeddisplay`, `window virtual 1`, `--dev`, `query active`), paused-management exit-`1` Miri error, resume, and 6-window layout restoration.
  Opus review loop (`claude-opus-5-6` on `high`) approved code in 2 rounds (`S1`-`S4`, `S6` fixed; `S5` release-workflow smoke check deferred as follow-up).
- **25 Dec 2026 (`perf/profile-hotspots`, [engine PR #287](https://github.com/samanyudas/paneru/pull/287), [#288](https://github.com/samanyudas/paneru/pull/288), engine `76657a74`):** `make check` (lint, Swift lint, 22-language strings, engine lint/tests, signed app build, 445 `MiriCoreTests` + 5 `MiriTests`, 2,201 engine tests, `e2e` selftests, DMG package), default-feature engine CI (2,309 tests, fuzz check), `make verify-engine-lifecycle` (18,726 states), and `make verify-paneru-invariants` (all 7 models) pass.
  Live `verify-miri` runs `20261225-082108`, `20261225-083340`, `20261225-093359`, and `20261225-093519` verified `bench-scroll` (25 cycles, 150 keys on emptied Display 1, 0 failures), 10 s idle `procrusage`, before/after `--dock` video recordings, and 7-window layout restoration.
  Opus review loop (`claude-opus-5-6` on `high`) approved in 2 rounds (`S1`, `S2`, `S4`, `S5` fixed in Miri; `S3` fixed in [#288](https://github.com/samanyudas/paneru/pull/288)).
- **25 Dec 2026 (`feat/localized-license-pricing-776`, [#776](https://github.com/samanyudas/miri/issues/776)):** `make check` (lint, Swift lint, 22-language strings, engine lint/tests, signed app build, 447 Swift tests including 12 pricing and view tests, `e2e` selftests, DMG package) and `make verify-license-manager` (2,729 states) pass.
  Live run `20261225-083158` on `Miri Developer.app` verified the `origin/main` USD baseline, offline USD fallback with the offline note (`sandbox-exec` outbound IP deny), live Kelviq sandbox `AED` fetch and `UserDefaults` cache persistence, offline cached `AED` display with the offline note, and byte-for-byte `license.dat` and 6-window layout restoration.
  Opus review loop (`claude-opus-5-6` on `high`) approved in 3 rounds.
- **24 Dec 2026 (`feat/license-activation-deep-link-775`, [#775](https://github.com/samanyudas/miri/issues/775)):** `make check` (lint, Swift lint, 22-language strings, engine lint/tests, 433 Swift tests including 8 deep-link tests, e2e selftests, DMG package) and `make verify-license-manager` (2,729 states) pass.
  Live runs `20261224-204354` and `20261224-205936` on `Miri Developer.app` verified cold-launch and warm-launch `miri://activate?key=...`, invalid-key rejection, 1-click replacement confirmation with retry preservation on error and Cancel dismissal, and byte-for-byte `license.dat` and 7-window layout restoration.
  Opus review loop (`claude-opus-5-6` on `high`) approved in 2 rounds.
- **24 Dec 2026 (`fix/clash-notice-ui`):** `make lint`, `make swift-lint`, `make strings` (22 languages), and `make swift-test` (425 tests) pass.
  The new size tests fail in all 5 cases with the old sizing.
  Live runs `20261224-070333` (after) and `20261224-070415` (before), on this branch merged with `main` plus engine `fdde2038` and paneru#282: a real fight over two test windows stopped the engine, the whole banner showed, its close button and the popover's `Restart Engine` worked, and Miri resumed after a stand-in `yabai` quit.
  Those runs show the first wording. Run `20261224-080006` repeated the check with the one-line notices, and the banner's own `Restart Engine` button worked too.
  Runs `20261224-174829` and `20261224-182013` checked the final popover and the banner in Dark, also in German and Russian (395 of at most 400 pt wide).
  `gpt-6.3-astra` approved after 2 rounds.
  Run `20261224-072650` (paneru#282): with the Accessibility permission off, the engine exited 4 times with 77 and opened no dialog of its own.
- **24 Dec 2026 (`fix/late-slide-start-785`, [#785](https://github.com/samanyudas/miri/issues/785), engine `663ede79`):** Every engine CI command passes on Sam's Mac (2,194 tests, 2,302 with default features), as GitHub had no free macOS runner for one job.
  Slides filmed with test windows: 3 of 70 started late before (`20261224-145802`, `20261224-151711`), and 0 of 100 after (`20261224-150106`, `20261224-150349`, `20261224-151936`).
- **24 Dec 2026 (`feat/full-height-stacks-dock-picker-777`, [#777](https://github.com/samanyudas/miri/issues/777), engine `0edb88cf`):** Engine tests pass (2,191 and 2,299 with default features), and so do all Paneru models.
  Live runs `20261224-120135` (12 slides, landed in 258 to 295 ms) and `20261224-120352` (picker for 2, 3, and 5 apps and 5 windows of one app) used test windows, and Sam approved the pace.
  Sam checked that a fast two-finger scroll over Miri dock no longer brings up the clash message.
  A 3-round review with `gpt-6.3-astra` ended in approval.
- **22-23 Dec 2026 (`v0.1.6`, `feat/auto-stop-window-clash`, `feat/latest-dmg-url`, and earlier):** Earlier verification entries live in `git log`.
