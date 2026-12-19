# Progress

Updated: 2026-12-19 on branch `fix/capture-refusal-latch-and-renewal-eligibility`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the remaining open v1 work, such as [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **19 Dec 2026 (Screen Recording refusal latch across false preflight and queued renewal eligibility):** Pinned `vendor/paneru` to `4c512278` (`miri/v0.5.3`, [engine PR #254](https://github.com/samanyudas/paneru/pull/254)): unconditionally advance `config_epoch_generation` on every `Config` reload via `reset_slice_config_epoch` and `reset_cover_config_epoch` in `UpdateSet::Events` (before swipe renewals and cover morph captures can start), latch current-config `PhotoError::Refused` replies even when transient `may_photograph() == false` flips access to `Off`, retire stale pre-reload refusals without latching (rescheduling interrupted slice captures in the current epoch and re-epoching queued captures started after a reload), and re-check kept-photo renewal eligibility in `start_queued_photos` before starting queued renewals after Space or tab switches.
  Updated `verification/capture-access/CaptureAccess.tla` (4,296 distinct states, 5 invariants, 9 mutants including `drop_slice_refusal_when_off`, `drop_cover_refusal_when_off`, and `keep_reload_flag_on_refusal`), `scripts/verify-paneru-invariants.py`, and `.claude/skills/verify-paneru-invariants/SKILL.md` (`sync-commit` `4c512278`).
- **19 Dec 2026 (Capture pixel readback and digest speedup):** Pinned `vendor/paneru` to `b44caa0f` (`miri/v0.5.3`, [engine PR #253](https://github.com/samanyudas/paneru/pull/253)): added `CaptureOptions::check_blank` (`false` for `CoverScreenOS::photograph_desktop`, `true` for window captures) so desktop covers skip `CGDataProviderCopyData` and `blank()` (`29.41 ms` median / `55.08 MiB` on fresh GPU-backed 5K `CGImage`s -> `0.00 ms` / `0` bytes), and replaced `DefaultHasher` (`SipHash-1-3`) in `slice_screen::digest` with an 8-lane folded 128-bit multiply over 64-byte chunks (`13.44 ms` -> `1.98 ms` release [6.8x faster], `93.69 ms` -> `31.46 ms` debug [3.0x faster] on 5K framebuffers).
- **19 Dec 2026 (Batched TLA+ verification, [#719](https://github.com/samanyudas/miri/pull/719)):** Batched baseline `Mutant = "none"` invariants into a single TLC JVM per model (with automatic per-rule fallback on violation and parallel temporal properties when a model has multiple properties), tuned short-lived parallel TLC JVMs to `-XX:+UseSerialGC -Xms64m -Xmx256m -XX:TieredStopAtLevel=1`, and anchored distinct-state parsing to TLC's final completion line so intermediate progress lines cannot shadow final counts across `scripts/verify-engine-lifecycle.py`, `scripts/verify-license-manager.py`, and `scripts/verify-paneru-invariants.py`.
  Cut `make verify` from 100 JVMs to 60 JVMs and wall time from `35.85 s` to `15.52 s` - `17.13 s` (`2.1x`-`2.3x` faster) with byte-identical summary tables and 10 new batching/fallback unit tests.
- **19 Dec 2026 (Direct Mach IPC in EngineClient, [#718](https://github.com/samanyudas/miri/pull/718)):** Added `MessagePack` codec (`Sources/MiriCore/MessagePack.swift`) and `MachEngineTransport` (`Sources/MiriCore/MachEngineTransport.swift`) using `Synchronization.Mutex` and `DispatchSource.makeMachReceiveSource` to speak Paneru's existing `async-mach-ports` + `MessagePack` protocol directly from `Miri.app` (`AppModel` now uses `EngineClient(machService:)`), eliminating per-request `miri-engine` subprocess spawning and the background `subscribe` child process.
  Verified live against the running `miri-engine` (`equal=true` `EngineQueryState` parity, `queryState()` `11.58 ms` -> `1.88 ms` [6.2x faster], `focusWindow()` `6.122 ms` -> `0.016 ms` [382x faster], `subscribeEvents()` connect/cancel OK), plus 10 new codec, property, and real in-process Mach server tests (`make swift-test` 408/408) and `make pre-push`.
- **19 Dec 2026 (Engine format check):** `make engine-format` now checks every crate in the engine workspace with `cargo fmt --all`.
  It checked only the root `paneru` package before, so a format error in `paneru-engine` passed `make pre-push` and `make check` and failed only in engine CI.
- **19 Dec 2026 (Partly applied window writes):** Pinned `vendor/paneru` to `e99c766e` ([engine PR #252](https://github.com/samanyudas/paneru/pull/252)), which fixes a regression from [engine PR #251](https://github.com/samanyudas/paneru/pull/251).
  When an app applied the move of a frame write but left its resize unanswered twice, a later request for the old frame was skipped and the window stayed in the wrong place.
  `WindowWriter.tla` now models partly applied writes, with the new rule `SkippedRequestIsInPlace` and the mutant `skip_rolled_back_frame` for the old behavior.
  Engine fix verified by a regression test that fails on `bd39d8e4`, 2 rounds of Opus review, and 1 Gemini 4 Neon review, not against a real app that times out.
- **19 Dec 2026 (Byte order mark lost on load, follow-up to [#713](https://github.com/samanyudas/miri/pull/713)):** `ConfigurationStore` read `config.toml` through Foundation calls that drop a leading UTF-8 byte order mark, so opening or saving the file removed it despite the `#713` editor support.
  The store now keeps it and compares raw bytes before a save.
  Verified with a regression test that fails without the fix, `make swift-test` (399/399), and 2 rounds of Opus review, not in the running app.
- **18 Dec 2026 (Paneru invariant, hidden-assumption, property-test, and TLA+ hardening):** Pinned `vendor/paneru` to `bd39d8e4` (`miri/v0.5.3`, [engine PR #251](https://github.com/samanyudas/paneru/pull/251)): tracked active capture epochs in `slice_photos` and `strip_cover` so delayed `PhotoError::Refused` replies on timed-out/superseded asks still latch `Refused` without poisoning reopened epochs, reset `retries_left` on `Pass::Final` in `display.rs`, cleared orphaned `stepping` on cursor `forget` and non-step `FocusBack` supersession in `focus.rs`/`commands.rs`, recorded unanswered retries under the mailbox lock in `window_writer.rs` so `FrameWrites` rolls back its optimistic frame, sanitized `NaN`/non-finite/non-positive config numerics, presets, touch samples, `binpack_heights`, and contradictory single/stacked `MinimumHeight > MaximumHeight`, and added regression and randomized property tests.
  Strengthened `CaptureAccess.tla`, `DisplayReconcile.tla`, `FocusLifecycle.tla`, and `WindowWriter.tla` with 2 new invariants (`StaleRefusalNeverPoisonsFreshEpoch`, `QuiescentFrameMatchesOS`) and 7 new negative mutants, and verified all 7 TLA+ models (`make verify`).
- **17 Dec 2026 (TOML 1.1 parity, Dock peek/recovery, WindowRule NFA, and lifecycle/TLA+ hardening, [#710](https://github.com/samanyudas/miri/pull/710)-[#713](https://github.com/samanyudas/miri/pull/713)):** Landed TOML 1.1 parser/editor parity with Paneru (`#713`), Dock column-swap peek + stacked display Y-axis + titlebar window recovery (`#712`), Thompson NFA `WindowRuleRegex` + symlink-preserving `ConfigurationStore` (`#711`), and `LicenseManager`/`AppModel`/TLA+ hardening (`#710`).
- **12-17 Dec 2026 (Earlier milestones):** Acceptance ledger updates (`AG-9`, `AS-2`, `HD-7`, waivers `AG-14`/`HA-6`/`HD-1`-`HE-2`, 98 Pass / 0 Fail / 0 Pending / 7 Skipped), `#692` minimized float/dead-tab fix (`3fe5418`, [engine PR #250](https://github.com/samanyudas/paneru/pull/250)), reversed-gesture launch fix, `v0.1.4` release ([#697](https://github.com/samanyudas/miri/pull/697)), Sparkle floating alerts ([#699](https://github.com/samanyudas/miri/pull/699)), native fullscreen unplug/replug ([#700](https://github.com/samanyudas/miri/pull/700)), and earlier milestones live in `git log`.

## Next

Upstream Paneru [#505](https://github.com/karinushka/paneru/pull/505) remains open and is mergeable at `30e37091` after merging upstream `testing`.

Each phase lands as its own PR or PRs.
Record every acceptance result in the [acceptance ledger](docs/acceptance-ledger.md).

1. Finish the remaining v1 features.
   - Record acceptance check S-1 on the frozen release candidate (Sam's hand check of both swipe targets passed on 13 November 2026, `#212`).
   - Run the stack overflow (S-5) and stack limit (S-7) hardware checks, and record them against the frozen release candidate.
   - Verify every Strip gestures checklist item and the settling behavior on a real trackpad.
2. Finish the remaining v1 release-readiness items in [#82](https://github.com/samanyudas/miri/issues/82) and [#395](https://github.com/samanyudas/miri/issues/395).
   The public release path (Developer ID signing, Apple notarization, Cloudflare R2 DMG/appcast hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap`) is built and live-verified on pre-launch `v0.1.1`-`v0.1.4` (`KELVIQ_ENV=sandbox`), including `#642` release-bundle selftests in CI ([run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784), [#395](https://github.com/samanyudas/miri/issues/395)).
   Before `v1.0.0`, confirm [#698](https://github.com/samanyudas/miri/issues/698) (fixed in [#699](https://github.com/samanyudas/miri/pull/699)) on a signed release (`v0.1.5`+), switch `KELVIQ_ENV` to `production` with production Kelviq credentials, wire `miriwm.app` download links, and freeze the `v1.0.0` release candidate ([#82](https://github.com/samanyudas/miri/issues/82)).
3. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
4. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing v1.

## Blockers

- None.
  Developer ID signing, Apple notarization, Cloudflare R2 release hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap` are live.

## Last verification

- **19 Dec 2026 (`fix/capture-refusal-latch-and-renewal-eligibility`, engine pin `4c512278`):** Verified `make pre-push` (140/140 harness tests, `check-docs: 0`, `check-compat: 0`, `check-swift-invariants: 0`), `make verify` (7 TLA+ models + 53 mutants, including `CaptureAccess.tla` 4,296 distinct states / 5 invariants / 9 mutants), `make swift-lint`, `make strings`, `make swift-test` (408/408), `make engine-lint`, `make engine-test` (2,022/2,022) + `PANERU_PROP_MULTIPLIER=5` `strip_cover_and_slices` (227/227, plus default-feature clippy + 227/227), `make build` (`Miri Developer.app` bundling `4c512278`), `make package` (27M DMG), and `make e2e` (`observed-granted`, `recovered`).
  No live macOS TCC Screen Recording denial injection test on the desktop; refusal/preflight races are proven by unit tests, randomized property tests, and TLC model checking.
- **19 Dec 2026 (`chore/pin-paneru-capture-perf`, engine pin `b44caa0f`):** Verified every `make check` stage (`make pre-push` 140/140 harness tests, `make verify` 7 TLA+ models + 50 mutants in `15.52 s` - `17.13 s`, `make swift-test` 408/408, `make engine-lint`, `make engine-test` 2,014/2,014, `make build` bundling `b44caa0f`, `make package` 27M DMG, `make e2e` with `observed-granted` and `recovered`) and live disposable-fixture focus verification (`verify-miri` `20261219-022326`, zero `miri-engine` child subprocesses).
- **19 Dec 2026 (`chore/pin-paneru-partial-writes`, engine pin `e99c766e`):** Verified every `make check` stage (`make lint`, `make swift-lint`, `make strings`, `make engine-lint`, `make build`, `make swift-test` 399/399, `make engine-test` 2,011/2,011, `make e2e` with `observed-granted` and `recovered`, `make package`) and `make verify`.
  No live window check of the partial-write fix itself.
- **18 Dec 2026 (`fix/pin-paneru-invariants-and-tla`, engine pin `bd39d8e4`):** Verified `make pre-push` (130/130 harness tests, `check-docs: 0`, `check-compat: 0`, `check-swift-invariants: 0`), `make verify` (all 7 TLA+ models + mutants, including 5 Paneru models + 29 mutants), `make swift-lint`, `make swift-test` (398/398), `make engine-lint`, `make engine-test` (2,009/2,009), `PANERU_PROP_MULTIPLIER=10` property-test stress runs, `make build` (`Miri Developer.app` bundling `bd39d8e4`), `make package` (26M DMG), `make e2e` (`observed-granted`, `recovered`), and live disposable-fixture focus/`FocusBack`/resize check (`verify-miri` `20261219-002907`).
- **16 Dec 2026 (`v0.1.4` release `c6bc8836`, build `14`, engine `0315f4b8`):** CI Release [run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784) passed Developer ID signing, Apple notarization, stapling, `spctl`, and `#642` release-bundle selftests; `Publish Release` [run 49862250580](https://github.com/samanyudas/miri/actions/runs/49862250580) succeeded; local automated verification passed 57 automated checks and Sam's 5 manual/hardware checks (`AP-1`-`AP-3`, `AG-3`, `HD-6`).
  Earlier verification entries (`#677`-[#690](https://github.com/samanyudas/miri/pull/690)) live in `git log`.
