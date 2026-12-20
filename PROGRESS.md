# Progress

Updated: 2026-12-20 on branch `fix/pin-engine-4e4ee49b`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the remaining open v1 work, such as [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **20 Dec 2026 (CoverMorph shifted-edge unveil rounding fix and engine pin `4e4ee49b`, [#736](https://github.com/samanyudas/miri/issues/736), [engine PR #259](https://github.com/samanyudas/paneru/pull/259)):** Fixed nightly `CoverMorph` `NeverUnveilWiderThanPresented` failure (seed 175) by gating `unveil_ready_pictures` on continuous `Reframe::size_at(share)` instead of independently rounded edges from `Reframe::at(share)` ([engine PR #259](https://github.com/samanyudas/paneru/pull/259), `4e4ee49b`).
  Pinned `vendor/paneru` to `4e4ee49b` and updated `verify-paneru-invariants` `sync-commit`.
- **20 Dec 2026 (Idle scheduling, hotkey diff, hidden Dock deferral, and engine pin `8698f86a`, [#738](https://github.com/samanyudas/miri/pull/738), [engine PR #258](https://github.com/samanyudas/paneru/pull/258)):** Merged Carbon hotkey binding diffing and hidden Miri Dock SwiftUI deferral ([#738](https://github.com/samanyudas/miri/pull/738), `c27fd5db`) and [engine PR #258](https://github.com/samanyudas/paneru/pull/258) (`8698f86a`: removed unused `RunFixedMainLoop` and `SpawnScene` schedules from `MainScheduleOrder` while setting `MessageRegistry::should_update = ShouldUpdateMessages::Always` to preserve per-frame message rotation).
  Pinned `vendor/paneru` to `8698f86a` and updated `verify-paneru-invariants` `sync-commit`.
- **20 Dec 2026 (Runtime performance wave and engine pin `c17596a0`, [#734](https://github.com/samanyudas/miri/pull/734), [#735](https://github.com/samanyudas/miri/pull/735), [#737](https://github.com/samanyudas/miri/pull/737), [engine PR #257](https://github.com/samanyudas/paneru/pull/257)):** Merged direct Mach MessagePack IPC decoding ([#734](https://github.com/samanyudas/miri/pull/734), `01aa566f`), `fast-release` incremental dev engine builds with aligned CI caches ([#735](https://github.com/samanyudas/miri/pull/735), `7addf555`), and [engine PR #257](https://github.com/samanyudas/paneru/pull/257) (`c17596a0`: monotonic capture `Digest`, `ShareableCache` epoch coalescing, async `focus_without_raise`, zero-spin `WindowResolver`, 120 Hz active animation pacing, and synchronous cached refresh with background edge photos up to about 36 s old).
- **19 Dec 2026 (Wave 2 formal verification, engine decomposition, Kani proofs, and engine pin `1d1aa0c0`, [#731](https://github.com/samanyudas/miri/pull/731), [engine PR #256](https://github.com/samanyudas/paneru/pull/256)):** Merged Accessibility revocation lifecycle hardening ([#731](https://github.com/samanyudas/miri/pull/731), `Refs #723`) and [engine PR #256](https://github.com/samanyudas/paneru/pull/256) (`1d1aa0c0`), adding exit code 77 on `PermissionDenied`, `SwipeSettle.tla` plus stateful scroll/paging property tests and real boundary-reset/native-tab fixes, oversized Paneru module decomposition with `#[allow(dead_code)]` cleanup and expanded `arch_invariants.rs`, and 18 bounded Kani pure-math proofs (`make verify-kani`, nightly `kani-proofs`).
  Pinned `vendor/paneru` to `1d1aa0c0`, added `SwipeSettle.tla` and `verify-kani` targets, and updated `check-compat.py` and the Rust-golden MessagePack fixture for split `config/{schema,keymap}.rs` and flattened `WindowPresence`.
- **19 Dec 2026 (Wave 1 formal verification, invariants, and tooling, [#727](https://github.com/samanyudas/miri/pull/727)-[#730](https://github.com/samanyudas/miri/pull/730)):** Shipped CI formal-verification and Mach/MessagePack wire guards ([#727](https://github.com/samanyudas/miri/pull/727)), zeroed `UNCHECKED_CONCURRENCY_ALLOWLIST` and hardened `GestureState` and `MachEngineTransport` ([#728](https://github.com/samanyudas/miri/pull/728)), added `verify-miri` Dock capture/pointer/benchmark tools, Layout AX identifiers, and `AXFixture` modes ([#729](https://github.com/samanyudas/miri/pull/729)), and pinned `vendor/paneru` to `04233c64` ([engine PR #255](https://github.com/samanyudas/paneru/pull/255)) with `CoverMorph.tla` and nightly mutants ([#730](https://github.com/samanyudas/miri/pull/730)).
- **18-19 Dec 2026 (Earlier engine, Mach IPC, Dock CPU, and TLA+ milestones):** Codebase untangling (`refactor/untangle-codebase`), Miri Dock scrolling CPU fix, Screen Recording refusal latch ([#722](https://github.com/samanyudas/miri/pull/722)), capture pixel readback/digest speedup ([#720](https://github.com/samanyudas/miri/pull/720)), batched TLA+ verification ([#719](https://github.com/samanyudas/miri/pull/719)), direct Mach IPC ([#718](https://github.com/samanyudas/miri/pull/718)), partly applied window writes ([engine PR #252](https://github.com/samanyudas/paneru/pull/252)), and earlier milestones live in `git log`.
- **12-17 Dec 2026 (Earlier milestones):** TOML 1.1 parity, Dock peek/recovery, WindowRule NFA, and lifecycle/TLA+ hardening ([#710](https://github.com/samanyudas/miri/pull/710)-[#713](https://github.com/samanyudas/miri/pull/713)), acceptance ledger updates (98 Pass / 0 Fail / 0 Pending / 7 Skipped), `v0.1.4` release ([#697](https://github.com/samanyudas/miri/pull/697)), and earlier milestones live in `git log`.

## Next

Upstream Paneru [#505](https://github.com/karinushka/paneru/pull/505) remains open and is mergeable at `30e37091` after merging upstream `testing`.

Each phase lands as its own PR or PRs.
Record every acceptance result in the [acceptance ledger](docs/acceptance-ledger.md).

1. Finish the remaining v1 features.
   - Record acceptance check S-1 on the frozen release candidate (Sam's hand check of both swipe targets passed on 13 November 2026, `#212`).
   - Run the stack overflow (S-5) and stack limit (S-7) hardware checks, and record them against the frozen release candidate.
   - Verify every Strip gestures checklist item and the settling behavior on a real trackpad.
2. Finish the remaining v1 release-readiness items in [#82](https://github.com/samanyudas/miri/issues/82).
   The public release path (Developer ID signing, Apple notarization, Cloudflare R2 DMG/appcast hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap`) is built and live-verified on pre-launch `v0.1.1`-`v0.1.4` (`KELVIQ_ENV=sandbox`), including `#642` release-bundle selftests in CI ([run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784), [#395](https://github.com/samanyudas/miri/issues/395) closed).
   Before `v1.0.0`, confirm [#698](https://github.com/samanyudas/miri/issues/698) (fixed in [#699](https://github.com/samanyudas/miri/pull/699)) on a signed release (`v0.1.5`+), switch `KELVIQ_ENV` to `production` with production Kelviq credentials, wire `miriwm.app` download links, and freeze the `v1.0.0` release candidate ([#82](https://github.com/samanyudas/miri/issues/82)).
3. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
4. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing v1.

## Blockers

- None.
  Developer ID signing, Apple notarization, Cloudflare R2 release hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap` are live.

## Last verification

- **20 Dec 2026 (`fix/pin-engine-4e4ee49b`, engine pin `4e4ee49b`):** Verified `make pre-push`, `make verify-paneru-invariants` (all 7 TLA+ specs + 57 mutants), `PANERU_PROP_MULTIPLIER=10` and `25` (500 seeds) `prop_cover_morph_lifecycle_unveil_and_stale_generation_invariants`, minimized shifted-edge unveil regression test, full `vendor/paneru` workspace tests, and `opus-loop` approval (1 round, Claude Opus 5.5 on high).
- **20 Dec 2026 (`perf/pin-engine-8698f86a`, engine pin `8698f86a`):** Verified `make pre-push`, `make verify-paneru-invariants` (all 7 TLA+ specs + 57 mutants), `make swift-test` (410/410), full `vendor/paneru` workspace tests (including 5/5 `lifecycle_and_invariants`), `opus-loop` approval (2 rounds, Claude Opus 5.5 on high), and live `verify-miri` run `20261220-164241` (`bench-scroll`: 20 cycles in 16.65 s; `soak`: 60.2 s pass, RSS 82.6->72.4 MB, FDs 28->28, `tccd=662` at 11.0/s, `emfile=0`, `prompts=0`).
- **20 Dec 2026 (`perf/pin-engine-c17596a0`, engine pin `c17596a0`):** Verified `make check` (`make lint` with 172/172 harness tests and 0 `check-compat` problems, `make swift-lint`, `make strings`, `make engine-lint`, `make build`, `make swift-test`, `make engine-test`, `make e2e` observed-granted and window recovery, `make package`), `make verify-paneru-invariants` (all 7 TLA+ specs + mutants), and live `verify-miri` run `20261220-144207` (`bench-scroll`: 20 cycles in 16.52 s, combined 30.16% CPU / 559.98M instr/cycle; `soak`: 60.2 s pass, RSS 81.4->74.1 MB, FDs 28->28, `tccd=602` at 10.0/s, `emfile=0`, `prompts=0`).
- **19 Dec 2026 (`feat/wave2-swipe-settle-kani-engine-pin`, engine pin `1d1aa0c0`):** Verified `make check` (`make lint` with 168/168 harness tests and 0 `check-compat` problems, `make swift-lint`, `make strings`, `make engine-lint`, `make build`, `make swift-test` 403/403, `make engine-test` 2,068/2,068, `make e2e`, `make package`), `make verify` (all 9 TLA+ specs including `SwipeSettle.tla` 5,846 distinct states / 5 rules / 14 mutants), and `make verify-kani` (18/18 Kani/CBMC proofs verified, 0 failed).
- **19 Dec 2026 ([#731](https://github.com/samanyudas/miri/pull/731) and [engine PR #256](https://github.com/samanyudas/paneru/pull/256)):** Verified all GitHub CI checks green on [#731](https://github.com/samanyudas/miri/pull/731) (7/7 checks) and [engine PR #256](https://github.com/samanyudas/paneru/pull/256) (4/4 checks), plus `sol-loop` / Opus review approvals across Wave 2A-2D.
- **19 Dec 2026 ([#730](https://github.com/samanyudas/miri/pull/730), engine pin `04233c64`):** Verified `CARGO_INCREMENTAL=0 make check` and `make verify` (8 TLA+ models + 63 mutants, including `CoverMorph.tla` 47,939 distinct states / 6 rules / 10 mutants), plus [engine PR #255](https://github.com/samanyudas/paneru/pull/255) CI and `sol-loop` (`gpt-6.2-sol` on `high`, verdict approved).
- **19 Dec 2026 ([#727](https://github.com/samanyudas/miri/pull/727)-[#729](https://github.com/samanyudas/miri/pull/729), engine pin `4c512278`):** Verified `make check`, `make verify`, `sol-loop` (verdict approved), and live `verify-miri` run `20261219-161207` for Dock capture/pointer/benchmark/AXFixture tools.
- **16 Dec 2026 (`v0.1.4` release `c6bc8836`, build `14`, engine `0315f4b8`):** CI Release [run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784) passed Developer ID signing, Apple notarization, stapling, `spctl`, and `#642` release-bundle selftests; `Publish Release` [run 49862250580](https://github.com/samanyudas/miri/actions/runs/49862250580) succeeded; local automated verification passed 57 automated checks and Sam's 5 manual/hardware checks (`AP-1`-`AP-3`, `AG-3`, `HD-6`).
  Earlier verification entries (`#677`-`#722`) live in `git log`.
