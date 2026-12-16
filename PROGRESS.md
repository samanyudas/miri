# Progress

Updated: 2026-12-16 on branch `feat/window-rules-initial-width`, based on `main` at `973ae8d`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Reach a working v1 app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
The current milestone is the remaining open v1 work, such as [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **16 Dec 2026 (Window Rules initial width):** Exposed `[windows.*].width` (`WindowRule.InitialWidth`: width presets, preserved hand-written ratios, and `"complement_focused"` as Fill remaining space) in `Sources/MiriCore/WindowRules.swift` and `Sources/Miri/WindowRulesSettings.swift`, added unit tests and 21-language catalog translations, and verified live rule creation and window sizing on disposable fixtures ([#693](https://github.com/samanyudas/miri/pull/693)).
- **16 Dec 2026 (Shortcuts tab missing unbound actions):** Listed `Cycle preset widths backward` (`window_resize_shrink`), `Equalize column widths` (`window_balance`), and `Focus floating window` (`window_focus_unmanaged`) in `Sources/MiriCore/Bindings.swift` without default chords, added before/after scenes in `ShortcutSceneCatalog.swift`, added 21-language catalog translations, updated `decisions/keybinding reference.md` and `decisions/release-scope.md`, and verified live recording and execution on disposable fixtures (`verify-miri` run `20261216-180931`, [#691](https://github.com/samanyudas/miri/pull/691)).
- **16 Dec 2026 (Cloudflare R2 sccache in CI):** Added `.github/actions/setup-sccache-r2/action.yml` (direct SHA-256-verified `sccache v0.21.0` download, graceful fallback if startup fails) and `.github/actions/stop-sccache-r2/action.yml` (`--stop-server`, `RUSTC_WRAPPER` cleanup, and `READ_WRITE` error warnings) wired into `.github/workflows/ci.yml` (`engine` and `app`, [#690](https://github.com/samanyudas/miri/pull/690)) and Paneru [#248](https://github.com/samanyudas/paneru/pull/248), backed by the private `miri-ci-cache` R2 bucket (`READ_WRITE` on `main`/`workflow_dispatch`, `READ_ONLY` on PRs, disabled when credentials are absent).
- **16 Dec 2026 (CI profiling and overhead reduction):** Profiled 18 completed CI runs and updated `.github/workflows/ci.yml`, `scripts/ci-needs-native.py`, `scripts/build-app.sh`, and `scripts/sync-strings.sh` ([#682](https://github.com/samanyudas/miri/pull/682)): skipped macOS jobs for non-macOS files and `make strings` for `Tests/`-only PRs, merged `engine-lint` and `engine-test` onto one runner with `line-tables-only` debuginfo, added exact-pin Paneru crate caches on top of `Swatinem/rust-cache` in `engine` and `app`, pinned Sparkle's mtime to preserve SwiftPM's cache, cached `actool` icon outputs by contents/flags/SDK/tool version, and restricted `selftest-evidence` uploads to failures.
- **16 Dec 2026 (Agent-environment hardening wave 2 across Paneru and Miri):**
  - Paneru ([engine PR #244](https://github.com/samanyudas/paneru/pull/244), [engine PR #245](https://github.com/samanyudas/paneru/pull/245), pinned at `454b9868`): denied non-test `clippy::expect_used`/`panic`/`todo`/`unimplemented`, enabled `clippy::undocumented_unsafe_blocks` with `// SAFETY:` comments, fixed multi-line `#[allow(clippy::...)]` scanning, allowlisted ECS AX IPC and production `thread::sleep`, added multi-display randomized property tests and `PaneruState` JSON fuzzing, added `fuzz_windowset` (fixing `WindowSet` self/floating-stack drops), added hot-path perf budgets (`src/tests/perf_budget.rs`), and added rate-limited `paneru::perf` slow-tick logging.
  - Miri ([#683](https://github.com/samanyudas/miri/pull/683)-[#687](https://github.com/samanyudas/miri/pull/687)): added `settings_options_parity_problems` in `scripts/check-compat.py`, enabled `NeverUseImplicitlyUnwrappedOptionals`, replaced `Task.sleep` process polling with `terminationHandler` + `Mutex`, added `[allowlisted-unchecked-sendable]`/`[allowlisted-process-spawn]`/`[no-silent-try-optional-command]` and `PROGRESS.md` size caps, extracted `AppLifecyclePolicy.swift` and local redacted `.ips`/`paneru::perf` diagnostics into `MiriCore`, added `DisplayReconcile.tla` + checked-in `.cfg` files + CI `$GITHUB_STEP_SUMMARY` tables, added `verify-miri fuzz` + `rc-sweep` + 4 feature recipes, and expanded `.github/workflows/nightly.yml` with `engine-libfuzzer`, a 4-file `cargo-mutants` matrix, and failure tracking issues.
- **16 Dec 2026 (Agent-environment hardening wave 1):** Landed deterministic lints, ECS boundaries, `LicenseManager.tla`, `verify-miri soak` + `axdo set-value` + 5 feature recipes, and initial nightly property/mutation CI across Miri ([#676](https://github.com/samanyudas/miri/pull/676)-[#681](https://github.com/samanyudas/miri/pull/681)) and Paneru ([engine PR #242](https://github.com/samanyudas/paneru/pull/242), [engine PR #243](https://github.com/samanyudas/paneru/pull/243)).
- **15 Dec 2026 (Accessibility revocation, AGPL-3.0-or-later, display rescale jumps, and Screen Recording refusal loop):** Fixed mid-session Accessibility revocation ([#654](https://github.com/samanyudas/miri/issues/654), [#663](https://github.com/samanyudas/miri/pull/663), [engine PR #239](https://github.com/samanyudas/paneru/pull/239)), macOS 27 pane tooltip ([#655](https://github.com/samanyudas/miri/issues/655)), `AGPL-3.0-or-later` licensing ([ADR 0010](docs/adr/0010-use-agpl-v3.md), [engine PR #241](https://github.com/samanyudas/paneru/pull/241)), display rescale jumps ([#656](https://github.com/samanyudas/miri/issues/656), [engine PR #238](https://github.com/samanyudas/paneru/pull/238)), and Screen Recording refusal loops ([#664](https://github.com/samanyudas/miri/issues/664), [engine PR #240](https://github.com/samanyudas/paneru/pull/240), `CaptureAccess.tla`).
- **12-14 Dec 2026 (Release pipeline, architecture untangling, and `v0.1.3` RC ledger sweep):** Shipped Developer ID signing, Apple notarization, Cloudflare R2 Sparkle 2 updates, Homebrew tap, release-bundle selftests ([#632](https://github.com/samanyudas/miri/pull/632)-[#642](https://github.com/samanyudas/miri/pull/642)), Waves 1-3 architecture untangling ([engine PR #237](https://github.com/samanyudas/paneru/pull/237)), and recorded the `v0.1.3` acceptance ledger sweep (82 Pass, 4 Fail, 19 Pending in [docs/acceptance-ledger.md](docs/acceptance-ledger.md)).
  Earlier milestones (Nov-Dec 2026) live in `git log`.

## Next

Upstream Paneru [#505](https://github.com/karinushka/paneru/pull/505) remains open and is mergeable at `30e37091` after merging upstream `testing`.

Each phase lands as its own PR or PRs.
Record every acceptance result in the [acceptance ledger](docs/acceptance-ledger.md).

1. Finish the remaining v1 features.
   - Record acceptance check S-1 on the frozen release candidate (Sam's hand check of both swipe targets passed on 13 November 2026, `#212`).
   - Run the stack overflow (S-5) and stack limit (S-7) hardware checks, and record them against the frozen release candidate.
   - Verify every Strip gestures checklist item and the settling behavior on a real trackpad.
2. Finish the remaining v1 release-readiness items in [#82](https://github.com/samanyudas/miri/issues/82) and [#395](https://github.com/samanyudas/miri/issues/395).
   The public release path (Developer ID signing, Apple notarization, Cloudflare R2 DMG/appcast hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap`) is built and live-verified on pre-launch `v0.1.1`-`v0.1.3` (`KELVIQ_ENV=sandbox`).
   Before `v1.0.0`, run one `Release` workflow on `main` to confirm the landed `#642` release-bundle selftests in CI ([#395](https://github.com/samanyudas/miri/issues/395)), switch `KELVIQ_ENV` to `production` with production Kelviq credentials, wire `miriwm.app` download links, and freeze the `v1.0.0` release candidate ([#82](https://github.com/samanyudas/miri/issues/82)).
3. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
4. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing v1.

## Blockers

- None.
  Developer ID signing, Apple notarization, Cloudflare R2 release hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap` are live.

## Last verification

- **16 Dec 2026 (`ci/sccache-r2`, merged `main` at `cc721ed`, PR [#690](https://github.com/samanyudas/miri/pull/690)):** Passed all 6 GitHub Actions checks on `330cfd8`: `workflow_dispatch` `READ_WRITE` run `49793310506` wrote 497/497 objects to `miri-ci-cache` (`engine` 325/325, `app` 172/172, 0 read/write errors), and warm-R2 `READ_ONLY` PR rerun `49793325160` hit **100.00%** on both `engine` (325/325 hits, 0 read errors, 10m33s) and `app` (173/173 hits, 0 read errors, 5m05s).
- **16 Dec 2026 (`ci/reduce-ci-overhead`, merged `main` at `77dce82`, PR [#682](https://github.com/samanyudas/miri/pull/682)):** Passed all 6 GitHub Actions checks on `5074a8b` (all runs started with empty caches, so cache-hit paths are pending the first save on `main`).
- **16 Dec 2026 (`main` `14977668`, engine pin `454b9868`, Paneru [#244](https://github.com/samanyudas/paneru/pull/244)-[#245](https://github.com/samanyudas/paneru/pull/245), Miri [#683](https://github.com/samanyudas/miri/pull/683)-[#687](https://github.com/samanyudas/miri/pull/687)):** Passed all GitHub Actions checks on Paneru PRs [#244](https://github.com/samanyudas/paneru/pull/244)-[#245](https://github.com/samanyudas/paneru/pull/245) and Miri PRs [#683](https://github.com/samanyudas/miri/pull/683)-[#687](https://github.com/samanyudas/miri/pull/687).
  Local verification passed full `make check` (`make lint` with 126/126 harness tests, `make swift-lint`, `make strings` across 22 languages, `make engine-lint`, `make build` signed with engine `454b9868`, `make swift-test` 370/370, `make engine-test` 1,983/1,983, `make e2e` permission + window recovery, `make package`) and `make verify` (all 7 TLA+ models including `DisplayReconcile`).
  Live desktop `verify-miri` run `20261216-101449` on `.build/app/Miri Developer.app` (`454b9868`) passed `rc-sweep` 4/4 stages (`focus-tiling` agreement, `cutoff-default` 0/8 cut off at 880x640, `fuzz` 6/6 with `--config-faults` banner recovery, `soak` 15s RSS `65.6->66.8 MB` FDs `27->27` `emfile=0` `prompts=0`), live Diagnostics page check (`Engine 454b986`, 2 displays), and 8-window layout restore.
- **16 Dec 2026 (`main` `4a54af1b`, engine pin `d64de5b1`, PRs [#677](https://github.com/samanyudas/miri/pull/677)-[#681](https://github.com/samanyudas/miri/pull/681)):** Live `verify-miri` run `20261216-014404` passed `ax set-value`, 8-page `cutoff` (0 cut off), and `soak --seconds 25 --interval 4` (RSS `65.7->67.5 MB`, FDs `30->30`, `emfile=0`, `prompts=0`, clean 6-window restore).
