# Window recovery

When window management stops, crashes, or is interrupted before clean shutdown, Miri moves any standard window left stranded off-screen back into a reachable frame on its display and resets WindowServer dimming brightness (`WindowRestorer.swift`, `WindowRecovery.swift`).
This protects users from losing windows parked past the viewport edge when the engine exits unexpectedly.

## Sub-features

- `stop-recovery`: every engine exit runs `WindowRestorer.recover()`, restoring stranded windows onto visible display bounds and clearing `windowRecoveryPending` when Accessibility is trusted (and pending recovery is also retried in `start()` and on Accessibility trust grant).
- `interrupted-launch-recovery`: at launch, Miri runs recovery when `WindowRecovery.shouldRecoverOnLaunch` is true (`stoppedOrphans || (hadInterruptedSession && !hasCompetingManager)`), moving stranded windows back into view before or independently of engine start.
- `brightness-reset`: `WindowRestorer.resetBrightness()` resets WindowServer brightness to `0.0` across all non-desktop windows (`[.optionAll, .excludeDesktopElements]`) so an abrupt crash never leaves windows stuck dimmed.
- `selftest`: `scripts/test-window-recovery.sh` runs `RecoverySelftest` against a single `AXFixture` window, deliberately stranding it 2,000 pt past the rightmost display edge, recovering it, and asserting reachability without touching any other app.

## How to get to it (user POV)

- Press `Stop Window Management` in the Settings sidebar footer (visible on any Settings page) or the menu bar, or press the Stop shortcut (`ctrl+alt-q`), while off-screen columns exist on a strip.
- Relaunch Miri after an abrupt engine exit or crash (`windowRecoveryPending`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Accessibility granted to `Miri Developer`.

- **Automated single-fixture recovery selftest.** Run `scripts/test-window-recovery.sh` while holding the live-test lock (or run `make e2e` outside a `verify-miri` run).
  Confirm stdout prints `recovered.` and `Evidence <dir>`, and confirm `<dir>/recovery.json` holds `strandedNeededRecovery: true`, `recoveredIsReachable: true`, and `summary: {"moved": 1, "checked": 1}` (the script asserts these fields internally rather than printing them to stdout).
- **Live off-screen strip recovery on Stop.** Open 3 fixtures with `V fixture --count 3` so at least one column sits past the viewport edge, and record their frames with `V snapshot before-stop`.
  Run `V settings`, then `V ax test press General "Stop Window Management"` (selecting `General` exposes `miri.status`, while `Stop Window Management` lives in the sidebar footer).
  Wait until `V ax test status` reads `Stopped manually`.
  Inspect `V ax <fixture-pid> windows` for each fixture and confirm every fixture window now sits inside visible display bounds (none stranded off-screen) and `defaults read io.github.samanyudas.miri.dev windowRecoveryPending` reads `0`.
- **Resume management.** Press `Start Window Management` and confirm `V ax test status` returns to `Managing windows` and `windowRecoveryPending` reads `1`.

## Gotchas

- Never pass another app's PID to `RecoverySelftest`; it is strictly scoped to disposable `AXFixture` windows.
- `make e2e` takes the live-test lock itself, so pass `LIVE_LOCK_OWNER="<owner>"` if calling it while already holding the lock, or run `scripts/test-window-recovery.sh` directly inside an active `verify-miri` run.
- On macOS without Accessibility granted to the test bundle, `scripts/test-window-recovery.sh` reports `skipped-ungranted`, which is expected on ungranted runners.
