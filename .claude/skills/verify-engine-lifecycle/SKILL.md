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

It runs `scripts/verify-engine-lifecycle.py --mutants`.
It checks 25,854 distinct states.
The first run downloads TLC 1.7.4 and a Temurin 21 Java runtime, both pinned by SHA-256, into `~/.cache/miri/verification` via `scripts/tlc_runner.py`.
Set `JAVA` and `TLA2TOOLS` to use your own Java 11 or later and `tla2tools.jar` instead.

It prints one line for each rule, then the path of each unexpected result.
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
| `ConflictDoesNotRestart` | An external window-conflict exit (`78`) never schedules an automatic restart. | Miri keeps relaunching the engine in a clash loop against another window manager or snapping tool. |
| `MissingPermissionWaits` | When the engine reports that Accessibility permission is missing, Miri waits for that permission. | macOS can still report the old permission to Miri, so Miri shows engine failures and does not start again after you allow it. |
| `MissingPermissionKeepsRecovery` | While that permission is missing, Miri remembers that windows still need recovery. | Windows left off screen stay there after you allow Accessibility again. |
| `QuitFinishes` | A quit always finishes. | Quit hangs. |
| `BlockedPollStops` | Setup polling does not stay stuck behind the license gate. | Setup polling keeps running forever after a 14-day offline lease expires until a license is activated or verified. |
| `BlockedEngineStops` | When Accessibility or setup becomes blocked while the engine runs or restarts, Miri stops it. | The engine stays running with its event tap active after Accessibility permission is revoked mid-session ([#654](https://github.com/samanyudas/miri/issues/654)). |
| `RivalStopBounded` | Only parked windows justify waiting and the active deadline must be at most one second. | The managers can compete for longer than Sam allowed. |
| `RivalGoneAtDeadline` | The engine is gone when that timer fires, even if an app never answers. | A hung app keeps the engine alive. |
| `RivalSkipsRecovery` | The stop skips general recovery and leaves none pending after exit. | Miri moves windows under the other manager. |
| `RivalNeverRestarts` | The stop arms no restart and queues none for the exit callback. | Miri resumes competing with the new manager. |
| `RivalShowsNotice` | Miri shows the competing manager notice when it requests the stop. | The user cannot tell why Miri stopped. |
| `CompetingManagerStops` | When a competing window manager appears while the engine runs or restarts, Miri stops it. | Miri keeps fighting a competing window manager instead of stopping cleanly into Waiting for setup. |
| `BlockedPollResumes` | Once a blocking setup check clears while Miri waits for setup, Miri leaves polling and resumes management. | Re-enabling Accessibility permission while Miri waits for setup leaves management stuck stopped. |
| `PendingRecoveryCompletes` | Once Accessibility trust returns in process or out of process behind macOS 27's live-PID cache while stranded windows await recovery and no competing manager runs, Miri recovers those windows even after Cancel Automatic Start without restarting management. | Clicking Cancel Automatic Start while Accessibility is revoked leaves parked windows stranded after Accessibility is re-enabled ([#723](https://github.com/samanyudas/miri/issues/723)). |
| `RecoveryPollStops` | Once in-process Accessibility trust returns while pending-recovery polling is active, pending-recovery polling stops even if a competing manager prevents immediate recovery. | Pending-recovery polling keeps running forever after Accessibility trust returns. |

### Status

All 26 reference rules hold across 25,854 distinct states and all 24 negative mutants break their targeted rules.
Earlier findings surfaced by the model (in-flight stop/restart races, license-gate and setup-poll races, mid-session Accessibility revocation, and recovery after Cancel Automatic Start) were fixed in [#234](https://github.com/samanyudas/miri/issues/234)-[#236](https://github.com/samanyudas/miri/issues/236), [#241](https://github.com/samanyudas/miri/pull/241), [#645](https://github.com/samanyudas/miri/pull/645), [#654](https://github.com/samanyudas/miri/issues/654), [#710](https://github.com/samanyudas/miri/pull/710), and [#731](https://github.com/samanyudas/miri/pull/731), and remain guarded by the negative mutants in `scripts/verify-engine-lifecycle.py`.

### Stop for another window manager

On 1 January 2027 Sam answered "A" to returning just the parked windows before stopping within about one second.
At Miri `c67c4f2a`, `Sources/MiriCore/Engine.swift:163-202` sends one request or kills the engine immediately.
The [desktop action map](../../../verification/virtual-desktops/README.md#when-another-window-manager-starts) records the signal, the startup race and the one-second limit.

`AtDetection` samples whether WindowServer frames suggest any window may be parked.
That sample stays fixed through the exit callback.
`SupStopHandsOff` cancels scheduled restarts and kills immediately if the sample is negative or Accessibility trust is absent.
Otherwise it uses the existing one-second deadline, called `revocation` in the model.
Repeated detection sends no second signal or notice.
An earlier deadline still wins.
A normal exit and a stalled engine are both possible.
The fair `KillTimerFires` action models the deadline independently of app responses.
The model checks the chosen deadline and the resulting process set, without measuring real time or the delay before detection.
A new request while the stop is in progress goes through setup polling after exit.
The stop itself schedules no restart, and a running competitor still blocks setup.
`Exited` skips general recovery and clears the pending flag even if Accessibility is unavailable.

`rival_waits_without_bound` uses the longer normal timeout and `rival_waits_when_empty` waits with no parked windows.
`rival_never_kills` lets the engine survive the timer.
`rival_recovers_every_window` enables ordinary cleanup and `rival_defers_recovery` leaves recovery pending.
`rival_restarts` queues a restart and `rival_omits_notice` suppresses the notice.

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
Advance `sync-commit` below only to a commit already on `main` (never an unmerged feature-branch commit, which disappears after squash merge).
`make lint` (`scripts/check-compat.py`) enforces that `sync-commit` resolves in git and that every `### Modeled code` path exists and triggers CI `verify` (`scripts/ci-needs-native.py`).

Source revision last reviewed (`sync-commit`): `4d1321a1`.

Engine exit review (`sync-commit`): `d78d8447` in Paneru, paired with the Swift recovery and stop diff `d45259f3..c67c4f2a`.
The source revision above belongs to the Miri repository.
`Exited` tracks the synchronous callback and the pending flag.
[Virtual desktop recovery](../../../verification/virtual-desktops/README.md) checks window placement inside the callback, including exit 78 and the separate hands-off stop.
A cleared flag alone does not establish that every window returned.

### Modeled code

The model describes these core lifecycle areas:

- `Sources/MiriCore/Engine.swift`: `CrashPolicy`, `EngineState`, and `EngineSupervisor` (`shouldStart`, `isStopping`, `permissionRevokedExitCode`, `start()`, `restartManually()`, `stop(timeout:recoverWindows:completion:)`, and `exited(status:)`).
- `Sources/MiriCore/EngineProcess.swift`: `ProcessEngineLauncher.launch(onExit:)` `RunningEngine.returnHiddenWindows()` and `RunningEngine.kill()`.
- `Sources/MiriCore/AppLifecyclePolicy.swift`: `AccessibilityMonitorMode`, `AccessibilityRevocationAction`, `EngineLifecycleDecision` (`shouldStartEngine`, `shouldRestartOnKeyboardLayoutChange`, `canReturnHiddenWindows`, `stopTimeout`, `accessibilityMonitorMode`, `revocationAction`, `menuIconTarget`), `AccessibilityTrustTracker`, and `AccessibilityRelaunchPolicy`.
- `Sources/MiriCore/KelviqLicense.swift` and `Sources/MiriCore/LicenseManager.swift`: `LicenseAccessState.isAllowedToRun`, 14-day offline lease evaluation, `reconcileGate()`, `checkLease()`, `activate(key:)`, `validate(silentOnNetworkError:)`, and `deactivate()`.
- `Sources/MiriCore/SetupChecker.swift` and `Sources/Miri/SetupProbe.swift`: `SetupProbe.accessibilityTrusted`, `SetupProbe.hasCompetingManager`, `probeAccessibilityTrustOutOfProcess()`, and `relaunchCurrentApp()`.
- `Sources/Miri/AppModel.swift`, `Sources/Miri/AppModelConfiguration.swift`, and `Sources/Miri/AppModelSetup.swift`: `launch(findWindow:)`, `handleLicenseGateChange(_:)`, `enforceLicenseBlock()`, `isLicenseBlockingStart`, `registerApplicationShortcuts()`, `keyboardLayoutChanged()`, `start()`, `stop()`, `stopFromShortcut()`, `restart()`, `prepareToQuit(completion:)`, `syncAccessibilityMonitor()`, `handleAccessibilityTrustChange()`, `checkAccessibilityTrust()`, `enforceAccessibilityRevoked()`, `enforceCompetingManager`, `scheduleTrustResume()`, `refreshSetup()`, `pollSetupUntilReady()`, `probeAccessibilityRegrantOutOfProcess(trigger:)`, and `cancelSetupPoll()`.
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
- `LicenseManager.tla` is covered separately by `.claude/skills/verify-license-manager/SKILL.md` (`make verify-license-manager`), and the five Paneru Rust state-machine models in `verification/` (`FocusLifecycle.tla`, `WindowWriter.tla`, `CaptureAccess.tla`, `CoverMorph.tla`, `SwipeSettle.tla`) are covered separately by `.claude/skills/verify-paneru-invariants/SKILL.md` (`make verify-paneru-invariants`).
- A pass covers this model.
  It is not a test of the Swift code.
  Keep the model in step with the code, or the pass means nothing.
