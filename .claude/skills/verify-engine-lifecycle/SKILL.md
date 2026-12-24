---
name: verify-engine-lifecycle
description: Model-check Miri engine start, stop, restart, and quit with TLA+ when changing EngineSupervisor, CrashPolicy, or AppModel lifecycle.
---

# Verify the engine lifecycle

Tests check the orders of events that someone wrote down.
This check tries every order of clicks, timers, engine exits, license changes, and setup changes in a small model of the lifecycle code, and reports the shortest order that breaks a rule.

## Run it

From the repository root:

```sh
make verify-engine-lifecycle
```

It runs `scripts/verify-engine-lifecycle.py --mutants` and takes about 3 seconds after the first run, which downloads the tools.
It checks 18,312 distinct states.
The first run downloads TLC 1.7.4 and a Temurin 21 Java runtime, both pinned by SHA-256, into `~/.cache/miri/verification`.
Set `JAVA` and `TLA2TOOLS` to use your own Java 11 or later and `tla2tools.jar` instead.

It prints one line for each rule, then the path of each finding and of each unexpected result.
Add `--traces` to the script to see each mutant's path too.

The script's exit status, which `make` prints as `Error 1` or `Error 2` and turns into exit status 2:

- `0`: every rule gives its expected result.
- `1`: a rule gives a result that differs from the expected one.
  Read [Read the result](#read-the-result).
- `2`: a tool or a TLC run failed, or TLC ran longer than 120 seconds.
  The output has TLC's message.
  A run past the limit means that the model has no bound on some value, as when a change lets an action queue completions without `Step`.

## The rules

Each rule is a TLA+ definition at the end of `verification/engine-lifecycle/EngineLifecycle.tla`.

| Rule | It means | The harm when it breaks |
| --- | --- | --- |
| `StopStands` | No engine starts after you stop Miri, until you start or restart it. | Miri moves windows after you told it to stop. |
| `LicenseStands` | No engine starts while license activation or verification blocks start. | Miri launches and runs an engine behind the license gate with no Stop button. |
| `TrustStands` | No engine starts while Accessibility permission is revoked. | Miri relaunches an engine without Accessibility permission after a manual restart, layout change, or crash. |
| `SavedStopMatches` | Miri's saved Stop matches your last Start, Stop, or Restart. | The Stop shortcut does nothing while the engine runs, and the next launch leaves windows unmanaged. |
| `QuitLeavesNoEngine` | When Miri finishes quitting, no engine runs. | An engine outlives the app, and Miri does not recover its windows. |
| `OneEngine` | At most one engine process runs. | Two engines fight over windows and the Mach service. |
| `StoppedMeansNoEngine` | When the status says stopped or failed, no engine runs. | The status hides an engine that still moves windows. |
| `WaitingIsShown` | While Miri waits for setup to start the engine, the status says it is waiting. | Setup polling runs in the background while the status says failed or license required, with no Cancel Automatic Start button. |
| `StoppedNeedsReason` | When Miri is open, you have not stopped it, and the license does not block start, a stopped engine is waiting on setup rather than stranded after an in-flight stop. | Recovering license or Accessibility trust while an earlier stop is still in flight leaves Miri stopped with no setup poll or restart ([#710](https://github.com/samanyudas/miri/pull/710)). |
| `RecoveryPollBounded` | Pending-recovery Accessibility polling runs only while Miri is open, stopped or failed, not waiting for automatic start, and stranded windows await recovery. | Background polling continues after recovery finishes or behind Quit, violating the low-idle design. |
| `RevocationStopProtected` | While an engine process is alive (including during an in-flight Quit or license-gate stop), the active-engine trust monitor stays armed and stops started or rechecked while untrusted use `revocationStopTimeout` (1 s). | Revoking Accessibility during Quit or a license-gate stop waits the full 3 s kill fallback instead of tightening to 1 s ([#723](https://github.com/samanyudas/miri/issues/723)). |
| `MissingPermissionWaits` | When the engine reports that Accessibility permission is missing, Miri waits for that permission. | macOS can still report the old permission to Miri, so Miri shows engine failures and does not start again after you allow it. |
| `MissingPermissionKeepsRecovery` | While that permission is missing, Miri remembers that windows still need recovery. | Windows left off screen stay there after you allow Accessibility again. |
| `QuitFinishes` | A quit always finishes. | Quit hangs. |
| `BlockedPollStops` | Setup polling does not stay stuck behind the license gate. | Setup polling keeps running forever after a 14-day offline lease expires until a license is activated or verified. |
| `BlockedEngineStops` | When Accessibility or setup becomes blocked while the engine runs or restarts, Miri stops it. | The engine stays running with its event tap active after Accessibility permission is revoked mid-session ([#654](https://github.com/samanyudas/miri/issues/654)). |
| `BlockedPollResumes` | Once a blocking setup check clears while Miri waits for setup, Miri leaves polling and resumes management. | Re-enabling Accessibility permission while Miri waits for setup leaves management stuck stopped. |
| `PendingRecoveryCompletes` | Once Accessibility trust returns in process or out of process behind macOS 27's live-PID cache while stranded windows await recovery and no competing manager runs, Miri recovers those windows even after Cancel Automatic Start without restarting management. | Clicking Cancel Automatic Start while Accessibility is revoked leaves parked windows stranded after Accessibility is re-enabled ([#723](https://github.com/samanyudas/miri/issues/723)). |
| `RecoveryPollStops` | Once in-process Accessibility trust returns while pending-recovery polling is active, pending-recovery polling stops even if a competing manager prevents immediate recovery. | Pending-recovery polling keeps running forever after Accessibility trust returns. |

### Known findings

The model found four findings on 2026-11-01, and a live run on a `main` build at `bbe31c28` checked each one the same day.
The fixes for #234, #235, and #236 fixed findings 1 to 4.
A maintenance pass on 2026-12-12 against `fd967152` modeled the Kelviq license gate from [#631](https://github.com/samanyudas/miri/pull/631) (`44fc57ec`, `7eaef29b`) and found findings 5 and 6 (`LicenseStands` and `WaitingIsShown`), both fixed in `AppModel.swift`.
`KNOWN_FINDINGS` in `scripts/verify-engine-lifecycle.py` is empty.
When a new finding appears, list its rule there, so it prints as `finding` and does not fail the run.

1. `StopStands` (fixed): you press Restart and then Stop within 3 seconds, or you press Stop and the keyboard layout changes within 3 seconds.
   Either way a stop is in flight, `engineState` is still `.running`, and `restartManually()` queues `start` in `stopCompletions`.
   The engine exits, `exited(status:)` runs every queued completion, and the queued `start` launches an engine after your Stop.
   Reproduced live: [#234](https://github.com/samanyudas/miri/issues/234).
   Fixed by the fix for #234: `restartManually()` now records the restart in `restartAfterStop`, a later `stop()` clears it, and `keyboardLayoutChanged()` restarts only while the user has not stopped Miri.
2. `SavedStopMatches` (fixed): you press Stop, then Restart within 3 seconds.
   `AppModel.restart()` saw `engineState` still `.running` and called `supervisor.restartManually()` directly, so `stoppedByUser` stayed `true` while the engine ran again.
   `stopFromShortcut()` then ignored the Stop shortcut, and the next launch did not start management.
   Reproduced live, with both harms: [#235](https://github.com/samanyudas/miri/issues/235).
   Fixed for #235: `restart()` now clears and saves `stoppedByUser` first, as `start()` does, and the rule holds.
3. `QuitLeavesNoEngine` (fixed): you press Restart, then quit within 3 seconds.
   `stopCompletions` holds `start` and then the quit reply.
   The engine exits, the queued `start` launches a new engine, and then the app quits with that engine running.
   Reproduced in part: the engine log showed Miri launching an engine after SIGTERM, but that engine was gone within 50 ms of the app's exit.
   It has no issue of its own, because it has the same cause as #234.
   Fixed by the fix for #234: the quit's `stop(completion:)` clears `restartAfterStop`.
4. `WaitingIsShown` (fixed): the engine is `.failed`, a setup check blocks start, and you press Restart.
   `AppModel.start()` begins the setup poll, but `engineState` stays `.failed`, so `statusText` says "Stopped after engine failures" and the menu shows no Stop button to cancel the wait.
   Reproduced live: [#236](https://github.com/samanyudas/miri/issues/236).
   Fixed in [#241](https://github.com/samanyudas/miri/pull/241): `start()` stops a supervisor that does not run before it polls, and Start becomes Stop while a check blocks start, so the rule holds.
5. `LicenseStands` (fixed, introduced in `44fc57ec` / `7eaef29b`): while the engine is `.running` and `!stoppedByUser`, the license lease expires (`checkLicenseLease()`), fails validation (`validateLicense()`), or is deactivated (`deactivateLicense()`), which sets `isLicenseBlockingStart` and calls `supervisor.stop()`.
   For up to 3 seconds while the engine exits, `engineState` stays `.running` and `stoppedByUser` stays `false`.
   If the keyboard layout changes in that window, `keyboardLayoutChanged()` checked `engineState.isRunning && !stoppedByUser` without checking `!isLicenseBlockingStart` and called `supervisor.restartManually()`, setting `restartAfterStop = true`.
   When the old engine exits, `exited(status:)` launches a new engine while `isLicenseBlockingStart` is `true` and the menu bar hides Stop Window Management.
   Fixed in `Sources/Miri/AppModel.swift`: `keyboardLayoutChanged()` now restarts only when `!isLicenseBlockingStart && startBlockers.isEmpty`, and `LicenseStands` holds.
6. `WaitingIsShown` (fixed, introduced in `44fc57ec` / `7eaef29b`): while Miri is stopped and polling for a setup blocker (`setupPoll != nil`, `startBlockers` non-empty), `checkLicenseLease()`, `validateLicense()` (invalid), or `deactivateLicense()` transitioned into the license gate without calling `cancelSetupPoll()`.
   `statusText` (now in `Sources/Miri/AppPresentation.swift`) changed to "License required" or "License check required" and the menu hid `Cancel Automatic Start`, while `setupPoll` kept running and `menuIcon` kept showing the warning triangle from stale `startBlockers`.
   A second path also broke `WaitingIsShown`: if `activateLicense()` succeeded during the 3-second stop window after a license stop while a setup blocker was present, `activateLicense()` called `start()` while `engineState` was still `.running`, starting `setupPoll`; a subsequent `restart()` did not cancel `setupPoll`, and if the relaunch failed (`engineState == .failed`), `setupPoll` kept polling behind "Stopped after engine failures".
   Fixed in [#645](https://github.com/samanyudas/miri/pull/645): `checkLicenseLease()`, `validateLicense()` (invalid), `deactivateLicense()`, `restart()`, and `pollSetupUntilReady()` now cancel setup polling and clear `startBlockers` on those transitions, and `WaitingIsShown` holds.
7. `LicenseStands` (fixed): separating wall-clock 14-day lease expiry (`LicenseClockExpires`) from `checkLicenseLease()` (`CheckLicenseLease`) showed that `EngineSupervisor.start()` could still launch an engine from `pendingRestart` (after a crash) or `restartAfterStop` (during an in-flight manual restart) after `Date()` passed the lease deadline and before `checkLicenseLease()` ran.
   In addition, `AppModel.start()` and `AppModel.restart()` only stopped `.running` and left `.restarting` armed when `isLicenseBlockingStart` was true.
   Fixed in `Sources/MiriCore/Engine.swift` and `Sources/Miri/AppModel.swift`: `EngineSupervisor.start()` now checks a `shouldStart` predicate (`!stoppedByUser && !isLicenseBlockingStart && startBlockers.isEmpty`), and `enforceLicenseBlock()` stops both `.running` and `.restarting` from `checkLicenseLease()`, `start()`, and `restart()`.
8. `WaitingIsShown` (fixed): if `activateLicense()` called `start()` while an engine was still `.running` (for example after wall-clock lease expiry before `checkLicenseLease()` ran) and a setup blocker was present, `AppModel.start()` checked `if engineState.isRunning { return }` only after starting `pollSetupUntilReady()`.
   If that running engine later hit the crash limit, `engineState` became `.failed` while `setupPoll` kept polling behind "Stopped after engine failures".
   Fixed in `Sources/Miri/AppModel.swift`: `start()` now returns early when `engineState.isRunning` before `refreshSetup()` and `pollSetupUntilReady()`, so setup polling only starts when no engine is running.
9. `TrustStands` and `BlockedEngineStops` (fixed, [#654](https://github.com/samanyudas/miri/issues/654)): while the engine was `.running` or `.restarting`, revoking Accessibility permission mid-session left the engine running indefinitely because `AppModel` had no active Accessibility trust monitor once `setupPoll` stopped, and `EngineSupervisor.shouldStart` / `exited(status:)` / `AppModel.restart()` / `keyboardLayoutChanged()` did not check live `AXIsProcessTrusted()`.
   Fixed in `Sources/MiriCore/Engine.swift` and `Sources/Miri/AppModel.swift`: `shouldStart` checks `SetupProbe.accessibilityTrusted` and `!isQuitting`, `EngineSupervisor.exited(status:)` handles `permissionRevokedExitCode` (`77`) and `!shouldStart()` cleanly without consuming a crash retry, `onStartBlocked` arms setup polling even when `state` stays `.stopped`, `AppModel` monitors Accessibility trust while running/restarting (500 ms check plus `com.apple.accessibility.api`), stops the engine with a 1 s revocation timeout into Waiting for setup, and resumes management automatically when trust returns.
10. `StoppedNeedsReason` (fixed, [#710](https://github.com/samanyudas/miri/pull/710)): when license access or Accessibility trust recovered while an earlier engine stop was still in flight (`engineState.isRunning` remained `true` until the process exited), `handleLicenseGateChange(.allowed)`, `start()`, `handleAccessibilityTrustChange()`, and `pollSetupUntilReady()` skipped `start()` / `restartManually()`, leaving Miri stranded in `.stopped` with no active setup poll once the process exited.
    Fixed in `Sources/MiriCore/Engine.swift` and `Sources/Miri/AppModel.swift`: `EngineSupervisor.isStopping` exposes an in-flight stop so those recovery paths call `start()` and schedule `restartAfterStop`, and `StoppedNeedsReason` holds.

Findings 1 to 3 had one cause: for up to 3 seconds after a stop begins, `engineState` stays `.running`, and a restart in that time queued a `start` that no later Stop or Quit removed.
When a fix lands, the rule it fixes prints `UNEXPECTED ... holds`.
Then remove that rule from `KNOWN_FINDINGS` and record the fix in the coverage section below.

## Read the result

Read every result with the pstack `/statechart` skill, typed as `/pstack:statechart` in Claude Code.
Give it `verification/engine-lifecycle/EngineLifecycle.tla` and `EngineLifecycle.cfg`.
It gives the shortest path to each broken rule in plain steps, and a chart of the states when every rule holds.
Write its view module in a scratch folder outside the repository.
The script's own trace lists the TLA+ action of each step and the main fields, which is enough to map a step to code.

When a rule breaks unexpectedly, decide which kind of break it is:

- **A real bug.** Every step of the path is something the Swift code allows.
  Check each step against the code that the comment above its action names.
  Report the path in the code's words, with the rule and the harm from the table.
  Do not weaken the rule or change the model to make it pass.
  Do not change product code to fix it unless the user asks.
- **A modeling error.** A step does something the code cannot do, or two things happen in one step that the code does in separate main-actor jobs.
  Fix the model so that it matches the code, and say which step was wrong.

A mutant that prints `UNEXPECTED ... holds` means the rule can no longer fail on the change it guards against, so the check is weaker than before.
Find out why before you go on.

## Keep the model in step

Each action in the model is one main-actor job or one operating system event, as in the code.
The comment above each operator names the Swift function that it describes.
Every action sets the next state with `Step(...)`, which keeps the state space finite.
A new action must use it too.

When you change engine lifecycle behavior (start, stop, restart, quit, crash policy, license gating, or setup polling):

1. Update the matching operator or action in `verification/engine-lifecycle/EngineLifecycle.tla`.
2. Run `make verify-engine-lifecycle` and read the result as above.

UI copy, layout, and Settings view edits that do not change lifecycle behavior do not need a model update.
For a maintenance review, diff the modeled code and its callers from the reviewed revision below through the revision you are checking, and search for new callers or writes to the modeled state.
In a feature PR that changes a core state-machine file, update `MODELED_SWIFT_STATE_FILES` in `scripts/check-compat.py` alongside the change; advance `sync-commit` below only to a commit already on `main` (never an unmerged feature-branch commit, which disappears after squash merge).
`make lint` (`scripts/check-compat.py`) enforces that `sync-commit` resolves in git, every `### Modeled code` path exists and triggers CI `verify` (`scripts/ci-needs-native.py`), and core state-machine file hashes match the reviewed Swift sources.

Source revision last reviewed (`sync-commit`): `4d1321a1`.

### Modeled code

The model describes these core lifecycle areas:

- `Sources/MiriCore/Engine.swift`: `CrashPolicy`, `EngineState`, and `EngineSupervisor` (`shouldStart`, `isStopping`, `permissionRevokedExitCode`, `start()`, `restartManually()`, `stop(timeout:completion:)`, and `exited(status:)`).
- `Sources/MiriCore/EngineProcess.swift`: `ProcessEngineLauncher.launch(onExit:)` and `RunningEngine.kill()`.
- `Sources/MiriCore/AppLifecyclePolicy.swift`: `AccessibilityMonitorMode`, `AccessibilityRevocationAction`, `EngineLifecycleDecision` (`shouldStartEngine`, `shouldRestartOnKeyboardLayoutChange`, `stopTimeout`, `accessibilityMonitorMode`, `revocationAction`, `menuIconTarget`), `AccessibilityTrustTracker`, and `AccessibilityRelaunchPolicy`.
- `Sources/MiriCore/KelviqLicense.swift` and `Sources/MiriCore/LicenseManager.swift`: `LicenseAccessState.isAllowedToRun`, 14-day offline lease evaluation, `reconcileGate()`, `checkLease()`, `activate(key:)`, `validate(silentOnNetworkError:)`, and `deactivate()`.
- `Sources/MiriCore/SetupChecker.swift` and `Sources/Miri/SetupProbe.swift`: `SetupProbe.accessibilityTrusted`, `SetupProbe.hasCompetingManager`, `probeAccessibilityTrustOutOfProcess()`, and `relaunchCurrentApp()`.
- `Sources/Miri/AppModel.swift`, `Sources/Miri/AppModelConfiguration.swift`, and `Sources/Miri/AppModelSetup.swift`: `launch(findWindow:)`, `handleLicenseGateChange(_:)`, `enforceLicenseBlock()`, `isLicenseBlockingStart`, `registerApplicationShortcuts()`, `keyboardLayoutChanged()`, `start()`, `stop()`, `stopFromShortcut()`, `restart()`, `prepareToQuit(completion:)`, `syncAccessibilityMonitor()`, `handleAccessibilityTrustChange()`, `checkAccessibilityTrust()`, `enforceAccessibilityRevoked()`, `scheduleTrustResume()`, `refreshSetup()`, `pollSetupUntilReady()`, `probeAccessibilityRegrantOutOfProcess(trigger:)`, and `cancelSetupPoll()`.
- `Sources/Miri/App.swift`: `MiriEntry.main()` (`--accessibility-trust-probe`), `applicationDidFinishLaunching`, `applicationShouldTerminate`, and `quitOnTerminationSignal()`.
- `Sources/Miri/ApplicationShortcuts.swift`: the Carbon hot key handler that calls `stopFromShortcut()`.
- `Sources/Miri/AppPresentation.swift`, `Sources/Miri/WindowPresenter.swift`, `Sources/Miri/LicenseGateView.swift`, `Sources/Miri/LicenseSettings.swift`, `Sources/Miri/Views.swift`, `Sources/Miri/SettingsWindow.swift`, `Sources/Miri/GeneralSettings.swift`, `Sources/Miri/DiagnosticsSettings.swift`, and `Sources/Miri/InitialSetup.swift`: status text, license-gate window redirection, and the conditions that enable Start, Stop, or Restart in the menu bar, Settings, and setup.

## What the check does not cover

- Bounds: 3 process identities, at most 3 stop completions waiting at once (`Step` drops a step that would queue a fourth), and the crash limit of 3.
  All crashes count as inside the 5-minute window, so a crash never expires.
- The model assumes that the app exits inside `reply(toApplicationShouldTerminate:)`, so completions after the quit reply never run.
  If AppKit returns first, the later completions run too, and finding 3 still holds because `start` runs before the reply.
- After you choose Quit, the model allows no more clicks or keyboard layout changes.
- The model assumes the kill timer can end the current engine process and that its exit callback eventually runs; it does not cover a failed `SIGKILL` or a lost exit callback.
- Quit during the `--permission-observation` selftest takes a separate path in `App.swift` (`experiment.state == .checking`) that cancels the experiment and cancels app termination; `ExperimentView` was removed in `44fc57ec`, so `--permission-observation` and normal `AppModel.launch` are mutually exclusive process modes.
- Per-shortcut app exclusions unregister the Stop shortcut while an excluded app is frontmost; because `YouPressStopShortcut` is optional, excluding it only narrows the set of user inputs.
- Sparkle 2 updates (`Sources/Miri/AppUpdater.swift`) and out-of-process Accessibility re-grant relaunches (`probeAccessibilityRegrantOutOfProcess`) terminate the app through standard AppKit quit (`NSApp.terminate`) and do not call `EngineSupervisor` directly.
- `otherSetupBlocked` covers competing window managers only through `refreshSetup()`; the model omits the live `SetupProbe.hasCompetingManager` check inside `shouldStart()` (so the model allows starts that Swift refuses when a competing manager appears mid-flight) and omits the 200 ms `scheduleTrustResume()` debounce.
- The model tracks `windowRecoveryPending` across in-process and out-of-process Accessibility re-grants, but does not cover window frame recovery math, the engine's own cleanup, `PANERU_PARENT_PID`, orphaned engines at launch, configuration loading, direct Mach IPC (`MachEngineTransport.swift`), the Miri dock, the Settings guide panel, or the gesture test.
- `LicenseManager.tla` is covered separately by `.claude/skills/verify-license-manager/SKILL.md` (`make verify-license-manager`), and the five Paneru Rust state-machine models in `verification/` (`FocusLifecycle.tla`, `DragDropTiling.tla`, `WindowWriter.tla`, `CaptureAccess.tla`, `DisplayReconcile.tla`) are covered separately by `.claude/skills/verify-paneru-invariants/SKILL.md` (`make verify-paneru-invariants`).
- A pass covers this model.
  It is not a test of the Swift code.
  Keep the model in step with the code, or the pass means nothing.
