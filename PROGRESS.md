# Progress

Updated: 2026-12-19 on branch `fix/issue-723-lifecycle-recovery`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the remaining open v1 work, such as [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **19 Dec 2026 (Accessibility revocation lifecycle hardening on `fix/issue-723-lifecycle-recovery`, [#723](https://github.com/samanyudas/miri/issues/723)):** Hardened pending window recovery after Cancel Automatic Start and Separate Spaces blockers (including macOS 27 stale live-PID `AXIsProcessTrusted()` caches via out-of-process probing in `Sources/Miri/AppModel.swift` and `Sources/MiriCore/AppLifecyclePolicy.swift`), kept the active-engine trust monitor running during in-flight Quit and license-gate stops so mid-stop revocation tightens `EngineSupervisor.stop()` from 3 s to 1 s (`Sources/MiriCore/Engine.swift`), added unit tests across `AppLifecyclePolicyTests.swift`, `EngineTests.swift`, and `SetupCheckerTests.swift`, and expanded `verification/engine-lifecycle/EngineLifecycle.tla` (9,249 distinct states, 17 rules, 13 mutants).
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
2. Finish the remaining v1 release-readiness items in [#82](https://github.com/samanyudas/miri/issues/82) and [#395](https://github.com/samanyudas/miri/issues/395).
   The public release path (Developer ID signing, Apple notarization, Cloudflare R2 DMG/appcast hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap`) is built and live-verified on pre-launch `v0.1.1`-`v0.1.4` (`KELVIQ_ENV=sandbox`), including `#642` release-bundle selftests in CI ([run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784), [#395](https://github.com/samanyudas/miri/issues/395)).
   Before `v1.0.0`, confirm [#698](https://github.com/samanyudas/miri/issues/698) (fixed in [#699](https://github.com/samanyudas/miri/pull/699)) on a signed release (`v0.1.5`+), switch `KELVIQ_ENV` to `production` with production Kelviq credentials, wire `miriwm.app` download links, and freeze the `v1.0.0` release candidate ([#82](https://github.com/samanyudas/miri/issues/82)).
3. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
4. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing v1.

## Blockers

- None.
  Developer ID signing, Apple notarization, Cloudflare R2 release hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap` are live.

## Last verification

- **19 Dec 2026 (`fix/issue-723-lifecycle-recovery`, engine pin `04233c64`):** Verified `make check` (`make lint`, `make swift-lint`, `make strings`, `make engine-lint`, `make build`, `make swift-test` 403/403, `make engine-test`, `make e2e`, `make package`), `make verify-engine-lifecycle` (9,249 distinct states, 17/17 rules hold, 13/13 mutants break), and `sol-loop` (3 rounds with `gpt-6.2-sol` on `high`, verdict approved).
- **19 Dec 2026 ([#730](https://github.com/samanyudas/miri/pull/730), engine pin `04233c64`):** Verified `CARGO_INCREMENTAL=0 make check` and `make verify` (8 TLA+ models + 63 mutants, including `CoverMorph.tla` 47,939 distinct states / 6 rules / 10 mutants), plus [engine PR #255](https://github.com/samanyudas/paneru/pull/255) CI and `sol-loop` (`gpt-6.2-sol` on `high`, verdict approved).
- **19 Dec 2026 ([#727](https://github.com/samanyudas/miri/pull/727)-[#729](https://github.com/samanyudas/miri/pull/729), engine pin `4c512278`):** Verified `make check`, `make verify`, `sol-loop` (verdict approved), and live `verify-miri` run `20261219-161207` for Dock capture/pointer/benchmark/AXFixture tools.
- **16 Dec 2026 (`v0.1.4` release `c6bc8836`, build `14`, engine `0315f4b8`):** CI Release [run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784) passed Developer ID signing, Apple notarization, stapling, `spctl`, and `#642` release-bundle selftests; `Publish Release` [run 49862250580](https://github.com/samanyudas/miri/actions/runs/49862250580) succeeded; local automated verification passed 57 automated checks and Sam's 5 manual/hardware checks (`AP-1`-`AP-3`, `AG-3`, `HD-6`).
  Earlier verification entries (`#677`-`#722`) live in `git log`.
