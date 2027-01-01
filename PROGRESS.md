# Progress

Updated: 2027-01-01 on branch `feat/pin-desktops-in-one-space`

This file records in-flight state and session handoffs only.
Product decisions live in `decisions/`, architecture in `docs/adr/`, tasks in GitHub Issues, and older session history in git log.
Keep this file short (<= 140 lines / 20 KB, enforced by `scripts/check-docs.py`) and update it when what is done or next changes.

## Objective

Ship an app that manages windows through the bundled engine, as defined in [release scope](decisions/release-scope.md).
Miri has one scope and no v1 or v2 split, and all accepted work lands on `main`.
The current milestone is the overview follow-up and virtual desktops, then [release delivery (#82)](https://github.com/samanyudas/miri/issues/82), followed by hardware checks, the public release path, and complete acceptance runs.

## Done

- **1 Jan 2027 (`feat/pin-desktops-in-one-space`, [#852](https://github.com/samanyudas/miri/issues/852), engine `4aae219e`):** Pinned the engine with PR 2b-1 of virtual desktops ([paneru#316](https://github.com/samanyudas/paneru/pull/316)).
  One macOS Space can hold several desktops, and every way out brings their windows back.
  Nobody can reach a second desktop yet, and the PR lists the rare cases that are left.
  The desktop rules in `VirtualDesktops` follow the code.
- **1 Jan 2027 (`feat/pin-finger-counts`, [#852](https://github.com/samanyudas/miri/issues/852), engine `e380d4bb`):** Pinned the engine with PR 2a of virtual desktops ([paneru#315](https://github.com/samanyudas/paneru/pull/315)).
  A hand does one thing from the first touch to the last lift, so four fingers never move a three-finger strip.
  The gesture and swipe models follow the code, and the PR lists the rare cases that are left.
- **31 Dec 2026 (`spec/virtual-desktops`, [#852](https://github.com/samanyudas/miri/issues/852)):** Added the TLA+ rules for virtual desktops, the overview's desktop bar, and gesture routing, before any code.
  The [skill](.claude/skills/verify-paneru-invariants/SKILL.md) holds Sam's decisions, the details that follow from them, and the pull request that must make each rule true.
  No rule about desktops is built yet.
- **31 Dec 2026 (`feat/overview-follow-up-809`, [#809](https://github.com/samanyudas/miri/issues/809), engine `3c8da9bf`):** Pinned the engine with the overview follow-up ([paneru#296](https://github.com/samanyudas/paneru/pull/296)).
  The overview keeps the selected card in the middle and stays open when a display goes to another desktop.
  It gets out of the way of full-screen apps, and shows pictures by default where Screen Recording is already allowed.
  The rules in `CaptureAccess` cover the new permission checks and panels.
- **31 Dec 2026 (`docs/one-version-and-agent-rules`):** Merged the v2 roadmap into [release scope](decisions/release-scope.md) and removed the v1 and v2 split from the docs.
  Added Sam's rules for [big tasks](AGENTS.md#plan-big-tasks-first), [specs and code](AGENTS.md#keep-specs-and-code-apart), and [several agents](CONTRIBUTING.md#working-with-several-agents).
- **31 Dec 2026 (`fix/pin-full-screen-start`, engine `b4d5e74c`):** Pinned the engine with four more fixes for windows that are in full screen when it starts, or that left full screen while it was down ([paneru#314](https://github.com/samanyudas/paneru/pull/314)).
  They came from a late review of paneru#311, and only engine tests cover them.
- **31 Dec 2026 (`perf/shorter-agent-handoff`):** The session hook prints the active handoff and points to completed work here.
  The hook test covers active sections and the history pointer.
- **31 Dec 2026 (`fix/pin-crash-fixes`, engine `535ec5a1`):** Pinned the engine with a test that crashes and restarts it at random moments, and the four faults it led to.
  [paneru#310](https://github.com/samanyudas/paneru/pull/310) finds windows when the screen locks during the start, and restores late or moved windows to the desktop they are in.
  [paneru#311](https://github.com/samanyudas/paneru/pull/311) recognizes a window that is in full screen when the engine starts.
- **31 Dec 2026 (`chore/keep-a-changelog`):** Moved [CHANGELOG.md](CHANGELOG.md) to Keep a Changelog 2.0.0 and made it the source of release notes.
  Filled `Unreleased` with the user-visible work merged since v0.1.6.
  Replaced the generator and its workflow with `scripts/changelog.py`.
- **31 Dec 2026 (`test/pin-verification-gaps`, engine `49fbd6cc`):** Pinned the engine with a fuzz check that compares window IDs ([paneru#308](https://github.com/samanyudas/paneru/pull/308)) and three proofs for the fast layout arithmetic ([paneru#309](https://github.com/samanyudas/paneru/pull/309)).
  Pull requests now name weakened checks ([#837](https://github.com/samanyudas/miri/pull/837)) and dropped runtime checks ([#839](https://github.com/samanyudas/miri/pull/839)), and the nightly fuzzes each target for ten minutes ([#840](https://github.com/samanyudas/miri/pull/840)).

- **31 Dec 2026 (`perf/reuse-swift-build`):** Local Swift tests, catalog extraction and the developer build now share compiler arguments.
  All 90 object files from the catalog build retained their timestamps through the developer Swift build, Swift tests and second catalog check.

- **31 Dec 2026 (`docs/miri-file-pr-skill`):** Added the repository [file-pr skill](.claude/skills/file-pr/SKILL.md) for Miri and Paneru fork PRs.
  It covers the fork base branch, the Miri engine pin, and the target repository for evidence in descriptions and comments.
  Codex listed the skill as enabled at repository scope through the existing shared skill directory.

- **31 Dec 2026 (PR evidence, `chore/gh-attach-evidence`):** Replaced browser uploads in `verify-miri` with `gh --attach` for complete PR descriptions and new comments.
  The helper stages only the bytes that match each capture manifest.
  Updated the skill, agent instructions, evidence guide, PR template, and harness tests.

- **31 Dec 2026 (Nightly fault fix #819, `fix/nightly-819`, [#819](https://github.com/samanyudas/miri/issues/819), [engine PR #307](https://github.com/samanyudas/paneru/pull/307), engine `296f0b02`):** Fixed the nightly overlapping-window failure on seed `2200068` where a stale AX frame readback before an asynchronous app applied queued writes overwrote `FrameWrites::frame`, causing a revert back to the original slot to short-circuit as already in place so the delayed write landed last.
  Added `Unseen::{Known, Ambiguous}` origin/size tracking, separated observed staging baseline (`from`) from unanswered rollback (`rollback_from`), rebased unseen and unanswered coordinates on padding/fill changes, cleared unseen state on explicit ECS adoption (`adopt_origin` / `adopt_size`), propagated offscreen staging moves into unanswered position tracking, restored origin after unconfirmed offscreen staging, added the shrunk `#819` sequence and 9 unit tests in `vendor/paneru`, updated `verification/window-writer/WindowWriter.tla` (218,736 states, 7 invariants, 10 mutants) and `scripts/verify-paneru-invariants.py`, and repinned `vendor/paneru` and `sync-commit` to `296f0b02` after [engine PR #307](https://github.com/samanyudas/paneru/pull/307) merged into `miri/v0.6.1`.
- **30 Dec 2026 (Comprehensive Slop Audit Waves 1-7, `chore/repin-paneru-wave7`, engine `87e6e93e`):** Completed a 7-wave repository-wide cleanup across both `samanyudas/miri` (PRs [#820](https://github.com/samanyudas/miri/pull/820), [#821](https://github.com/samanyudas/miri/pull/821), [#822](https://github.com/samanyudas/miri/pull/822), [#823](https://github.com/samanyudas/miri/pull/823), [#824](https://github.com/samanyudas/miri/pull/824), [#825](https://github.com/samanyudas/miri/pull/825), [#826](https://github.com/samanyudas/miri/pull/826), [#827](https://github.com/samanyudas/miri/pull/827), [#828](https://github.com/samanyudas/miri/pull/828), [#829](https://github.com/samanyudas/miri/pull/829), [#830](https://github.com/samanyudas/miri/pull/830), [#831](https://github.com/samanyudas/miri/pull/831), plus this Wave 7 repin) and `samanyudas/paneru` (PRs [#297](https://github.com/samanyudas/paneru/pull/297), [#298](https://github.com/samanyudas/paneru/pull/298), [#299](https://github.com/samanyudas/paneru/pull/299), [#300](https://github.com/samanyudas/paneru/pull/300), [#301](https://github.com/samanyudas/paneru/pull/301), [#302](https://github.com/samanyudas/paneru/pull/302), [#303](https://github.com/samanyudas/paneru/pull/303), [#304](https://github.com/samanyudas/paneru/pull/304), [#305](https://github.com/samanyudas/paneru/pull/305), [#306](https://github.com/samanyudas/paneru/pull/306)).
  Wave 7 hardened Paneru's `unsafe fn` / runtime `CFType` downcast and `#[instrument]` hygiene ([#303](https://github.com/samanyudas/paneru/pull/303)), removed `mockall` (dropping 8 crates from `Cargo.lock`) and replaced the `700ms` exit sleep thread with a deterministic condvar hook ([#304](https://github.com/samanyudas/paneru/pull/304)), retired `TestHarness::on_iteration` and deduplicated 3,097 net lines of test boilerplate while keeping all 1,468 `#[test]` functions ([#305](https://github.com/samanyudas/paneru/pull/305)), formatted `paneru-engine` tests ([#306](https://github.com/samanyudas/paneru/pull/306)), pruned 88 merged local git branches, and repinned `vendor/paneru` and `sync-commit` to `87e6e93e`.
- **29 Dec 2026 (`refactor/better-microcopy`, [#818](https://github.com/samanyudas/miri/pull/818)):** Tightened the product microcopy, translated the new strings into 22 languages, and fixed three UX issues with regression tests in `MicrocopyUXFixTests.swift`.
- **12-28 Dec 2026 (Earlier milestones):** Window overview (`feat/window-overview-809`, [#809](https://github.com/samanyudas/miri/issues/809)), full `miri` CLI control and configuration (`feat/cli-full-control`, [#815](https://github.com/samanyudas/miri/pull/815)), nightly verification fix (`fix/nightly-808`, [#808](https://github.com/samanyudas/miri/issues/808), [engine PR #294](https://github.com/samanyudas/paneru/pull/294), `ce136ada`), selective UI deslop (`refactor/deslop-ui`), post-v0.6.1 upstream testing upgrade ([engine PR #293](https://github.com/samanyudas/paneru/pull/293), `52c3b776`), Paneru v0.6.1 upgrade ([#807](https://github.com/samanyudas/miri/issues/807), [Miri PR #811](https://github.com/samanyudas/miri/pull/811)), and earlier milestones live in `git log`.

- **31 Dec 2026 (`perf/focus-agent-checks`):** Added [guidance for concurrent checks](docs/AI-CONTRIBUTIONS.md#coordinate-checks) and repeat reviews.

## Next

Upstream Paneru [#505](https://github.com/karinushka/paneru/pull/505) remains open and is mergeable at `30e37091` after merging upstream `testing`.

Each phase lands as its own PR or PRs.
Record every acceptance result in the [acceptance ledger](docs/acceptance-ledger.md).

1. Land the overview follow-up and [virtual desktops](decisions/release-scope.md#virtual-desktops) ([#852](https://github.com/samanyudas/miri/issues/852)) as separate PRs on current `main` and `miri/v0.6.1`, in this order.
   The local branch `proto/virtual-desktops-move3` is a read-only reference.
   - The overview follow-up ([#809](https://github.com/samanyudas/miri/issues/809)) is done, except for Sam's one hand check at the end of this list, which also closes #809.
   - Next step: PR 2b-2, the places of full-screen windows among the desktops, on the engine branch `feat/full-screen-desktops`.
   - Then PR 2c, saved desktops, displays that come back, and window rules.
   - Before a shortcut or swipe can reach a second desktop, Miri brings the hidden windows back when another window manager starts, and then stops, within about one second.
     Sam approved this change of `SupStopHandsOff` in `EngineLifecycle` on 1 January 2027, and the rule changes before the code.
   - PR 3, the desktop bar in the overview: thumbnails, empty desktops, card drag, rename, and reorder.
     PR 3 should also look at two overview cases: it closes on both displays when it is opened on a full-screen app and a display goes to another one, and VoiceOver can press a card in the one moment a display goes to full screen.
   - Desktop switch motion, the four-finger swipe, and an ADR 0002 evaluation of the private SkyLight Space calls.
   - The Mac app, the `miri` CLI, and the translations.
   - One hand check by Sam of the trackpad and VoiceOver on `main`.
2. Finish the remaining features.
   - Record acceptance check S-1 on the frozen release candidate (Sam's hand check of both swipe targets passed on 13 November 2026, `#212`).
   - Run the stack overflow (S-5) and stack limit (S-7) hardware checks, and record them against the frozen release candidate.
   - Verify every Strip gestures checklist item and the settling behavior on a real trackpad.
3. Finish the remaining release-readiness items in [#82](https://github.com/samanyudas/miri/issues/82).
   The public release path (Developer ID signing, Apple notarization, Cloudflare R2 DMG/appcast hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap`) is built and live-verified on pre-launch `v0.1.1`-`v0.1.6` (`KELVIQ_ENV=sandbox`), including `#642` release-bundle selftests in CI ([run 49857069784](https://github.com/samanyudas/miri/actions/runs/49857069784), [#395](https://github.com/samanyudas/miri/issues/395) closed).
   Before `v1.0.0`, switch `KELVIQ_ENV` to `production` with production Kelviq credentials, wire `miriwm.app` download links, and freeze the `v1.0.0` release candidate ([#82](https://github.com/samanyudas/miri/issues/82)).
4. Freeze one release candidate, then run the complete app and multi-monitor acceptance checklists on that bundle with Accessibility granted.
5. Define the engine memory-stability rule, complete the endurance period, and have Sam decide Q6 at the final check before publishing `v1.0.0`.

## Blockers

- None.
  Developer ID signing, Apple notarization, Cloudflare R2 release hosting, Sparkle 2 updates, and `samanyudas/homebrew-tap` are live.

## Last verification

- **1 Jan 2027 (`feat/pin-desktops-in-one-space`, engine `d978feb8`, one commit before the final code of paneru#316):** A live run with throwaway windows on two displays passed all 127 checks of several desktops in one Space, and 30 checks of empty desktops passed again on the final code.
  It covered switching, sending, Command-Tab, closing and hiding, floating windows, full screen, a killed engine, and a quit.
  The test sent the commands itself, because no key or swipe reaches a second desktop yet.
- **1 Jan 2027 (`feat/pin-finger-counts`, engines `3c8d1387` and `6a7710c0`, one commit before and after the final code of paneru#315):** A live `verify-miri` run on two displays passed every check of the focus shortcuts, the wheel, the two-finger scroll with and without Option, and the overview.
  The input was synthetic, so real swipes with three and four fingers wait for Sam's hand check.
- **31 Dec 2026 (`feat/overview-follow-up-809`, engine `0d536b35`, the same tree as the pinned `3c8da9bf`):** A live run of the overview with two displays.
  Arrows and Return passed 3 of 3, and Escape passed.
  Picking a window on another desktop passed 38 of 41, and an empty desktop 22 of 22.
  A full-screen app passed 6 of 6 with windows on the other display, and 4 of 4 with nothing there.
  The 3 failed picks were three rounds in a row in which no key arrived for about 12 seconds.
  The Control-Arrow shortcut of macOS did not react either, the cause is unknown, and it did not come back in the next 35 rounds.
  Sam's hand check of the trackpad and VoiceOver is still open.
- **31 Dec 2026 (`perf/reuse-nightly-swift`):** Matched the nightly strings output path to CI.
  All 17 Swift property tests passed locally with both paths.
  The hosted cache hit remains unverified.
- **31 Dec 2026 (`fix/pin-crash-fixes`, engine `535ec5a1`):** A live `verify-miri` run on the built-in and the external display kept a full-screen test window in full screen across a Miri restart and a move shortcut, and tiled it on the shown desktop after it left full screen.
  Split View, an app that hangs during the start, and a screen lock during the start have no live check.

- **31 Dec 2026 (`chore/keep-a-changelog`):** Every `make pre-push` stage passed.
  A trial `0.1.7` release on a scratch copy moved the `Unreleased` entries, and its Sparkle notes rendered all 24 entries without PR links.
  The changed [Release](.github/workflows/release.yml) workflow has not run yet, so the next release is its first real check.

- **31 Dec 2026 (`chore/gh-attach-evidence`):** `make pre-push` passed.
  With GitHub CLI 2.108.0, `verify-miri upload` published a two-image table on [sample PR #834](https://github.com/samanyudas/miri/pull/834) and one image in a [separate comment](https://github.com/samanyudas/miri/pull/834#issuecomment-8247989333).
  GitHub rendered both images in one row, and all three downloads matched the original fixture PNGs byte for byte.
  Closed the sample without merging.
  MP4 uploads have harness coverage only.

- **31 Dec 2026 (`fix/nightly-819`, [#819](https://github.com/samanyudas/miri/issues/819), [engine PR #307](https://github.com/samanyudas/paneru/pull/307), engine `296f0b02`):** Reproduced nightly seed `2200068` locally before the fix; after the fix, [samanyudas/paneru#307](https://github.com/samanyudas/paneru/pull/307) CI went 3/3 green and merged into `miri/v0.6.1` at `296f0b02`, with engine `cargo fmt --all --check`, all 4 Clippy passes (`-D warnings`), `fuzz` check, `--no-default-features --workspace`, `--all-targets`, `PANERU_PROP_SEED=2200000 PANERU_PROP_MULTIPLIER=10` `fault_property_invariants::` (200 nightly seeds + shrunk `#819`), `PANERU_PROP_MULTIPLIER=10` `prop_frame_writes_unanswered_retry_and_convergence`, `make pre-push`, `make verify` (all 7 TLA+ models + mutants, `WindowWriter.tla` 218,736 states / 10 mutants), `make swift-test`, `make engine-lint`, `make engine-test`, signed `make build` (`296f0b02`), and `make package` passing.
  5-round Astra review loop (`gpt-6.3-astra` on `high`) resolved `S1`-`S9` in-loop and implemented `S10`-`S11` with tests and TLC proof at the 5-round budget cap.
- **30 Dec 2026 (`chore/repin-paneru-wave7`, engine `87e6e93e`):** Full local `make lint` (`check-docs: 0 problem(s)`, 189 harness tests, `shellcheck`, `actionlint`, `check-compat: 0 problem(s)`, `check-swift-invariants: 0 problem(s)`), `make verify` (all 7 TLA+ models + mutants), `make native` (`swift format lint --strict`, `make strings` with 0 missing/broken across 22 languages, `make engine-lint`, signed `make build`, `make swift-test`, `make engine-test`, live `make e2e` permission + window-recovery checks, and `make package` DMG), and live `verify-miri` run `20261230-135308` (2-fixture tiling, focus left/right, and 8-window session restoration) all passed.
- **29 Dec 2026 (`refactor/better-microcopy`, [#818](https://github.com/samanyudas/miri/pull/818)):** The local checks, the lifecycle and license models, `make e2e`, and live `verify-miri` runs in English and German passed.
- **22-28 Dec 2026 (Earlier verifications):** Window overview (`feat/window-overview-809`, [engine PR #295](https://github.com/samanyudas/paneru/pull/295)), full `miri` CLI (`feat/cli-full-control`, [#815](https://github.com/samanyudas/miri/pull/815)), nightly verification fix (`fix/nightly-808`, [#808](https://github.com/samanyudas/miri/issues/808), [engine PR #294](https://github.com/samanyudas/paneru/pull/294)), selective UI deslop (`refactor/deslop-ui`), and earlier verification entries live in `git log`.

- **31 Dec 2026 (`perf/trim-dependency-debug`):** A Cargo probe confirmed line tables in development and test builds.
  `CARGO_PROFILE_DEV_DEBUG=full` restored full test debug information.
  The release probe kept optimization level 3 without the development override.
