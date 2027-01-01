---------------------------- MODULE EngineLifecycle ----------------------------
(***************************************************************************)
(* How Miri starts, stops, restarts, and quits its engine.                  *)
(*                                                                          *)
(* Each action is one job on the main actor, or one event of the operating  *)
(* system, so nothing else runs inside an action. The comment above each     *)
(* operator names the Swift code that it describes.                          *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANT Mutant  \* "none" models the reviewed code. Other values break one rule on purpose.

Mutants == {"none", "restart_without_waiting", "stop_reports_stopped_early", "no_kill_timer", "activate_ignores_stopped", "supervisor_ignores_license", "license_keeps_poll", "supervisor_ignores_trust", "no_trust_monitor", "layout_ignores_quitting", "license_recovery_ignores_stopping", "cancel_blocks_recovery_probe", "quit_drops_trust_monitor", "license_stop_ignores_revocation", "conflict_restarts", "no_competing_monitor", "missing_permission_fails", "missing_permission_drops_recovery", "rival_never_kills", "rival_waits_without_bound", "rival_recovers_every_window", "rival_restarts", "rival_waits_when_empty", "rival_omits_notice", "rival_defers_recovery"}
ASSUME Mutant \in Mutants

Ids == 1..3        \* Process identities. An identity is reused only after the process is gone.
Limit == 3         \* CrashPolicy.limit. The model assumes that every crash is inside CrashPolicy.window.
MaxPending == 3    \* Bound: Step drops any step that leaves more than 3 stop completions waiting.

VARIABLE s
vars == <<s>>

\* Miri can launch with either saved Stop value, with or without Accessibility trust,
\* with or without another setup blocker (Separate Spaces or competing manager),
\* and with or without license activation blocking start.
Init == \E saved, trustRevokedAtLaunch, licenseAtLaunch \in BOOLEAN :
        \E otherBlockerAtLaunch \in {"none", "separateSpaces", "competing"} : s = [
    \* AppDelegate (Sources/Miri/App.swift) and AppModel.launch.
    app |-> "launching",          \* "launching", "open", "quitting", "quit"
    \* AppModel (Sources/Miri/AppModel.swift).
    stoppedByUser |-> saved,      \* The saved value from the last session.
    polling |-> FALSE,            \* setupPoll != nil
    blockersShown |-> FALSE,      \* !startBlockers.isEmpty
    trustRevoked |-> trustRevokedAtLaunch,       \* Live !AXIsProcessTrusted() in this PID.
    trustStale |-> FALSE,         \* macOS 27 live-PID cache: trustRevoked is TRUE in-process, but OS TCC re-granted.
    engineLacksTrust |-> FALSE,   \* engineLacksAccessibility: the engine exited with 77 while trustRevoked is FALSE in-process.
    otherSetupBlocker |-> otherBlockerAtLaunch,  \* "none", "separateSpaces" (blocks start only), "competing" (blocks start and recovery).
    licenseBlocked |-> licenseAtLaunch, \* isLicenseBlockingStart
    leaseCheckPending |-> FALSE,  \* Date() passed the 14-day deadline, before checkLicenseLease() fires.
    recoveryPending |-> FALSE,    \* windowRecoveryPending in UserDefaults.
    canceledAutoStart |-> FALSE,  \* User pressed Cancel Automatic Start while waiting for setup blockers.
    monitorMode |-> "none",       \* accessibilityPollMode: "none", "activeEngine", "pendingRecovery"
    \* EngineSupervisor (Sources/MiriCore/Engine.swift).
    engine |-> "stopped",         \* EngineState without its payload: "stopped", "running", "restarting", "failed"
    proc |-> 0,                   \* process, or 0 for nil
    stopRequested |-> FALSE,
    skipRecovery |-> FALSE,
    parked |-> FALSE,             \* Sampled when the competitor is detected.
    rival |-> FALSE,              \* Stop for a competitor, through delivery of the exit.
    completions |-> <<>>,         \* stopCompletions: "quitReply"
    restartArmed |-> FALSE,       \* pendingRestart exists and is not cancelled
    stopDeadline |-> "none",      \* activeStopDeadline / pendingKill: "none", "normal" (3 s), "revocation" (1 s)
    stopUntightened |-> FALSE,    \* Trust was revoked after a "normal" stop started, before trust was rechecked.
    normalKillWhileUntrusted |-> FALSE, \* A stalled engine waited out the 3 s fallback after revocation.
    crashes |-> 0,                \* policy.crashes.count, capped at Limit
    permExits |-> 0,              \* permissionRevokedPolicy.crashes.count, capped at Limit
    restartAfterStop |-> FALSE,
    \* The operating system.
    alive |-> {},                 \* Engine processes that run.
    exitQueued |-> {},            \* Processes that ended. Their onExit job waits for the main actor.
    permRevokedExits |-> {},      \* Subset of exitQueued that exited with permissionRevokedExitCode (77).
    conflictExits |-> {},         \* Subset of exitQueued that exited with windowConflictExitCode (78).
    \* Ghost variables. They change no behavior.
    generalRecoveryAfterRival |-> FALSE,
    missedRivalNotice |-> FALSE,
    survivedRivalDeadline |-> FALSE,
    wantsStopped |-> saved,       \* Your last Start, Stop, or Restart was a Stop.
    launchedWhileStopped |-> FALSE,
    launchedWhileUnlicensed |-> FALSE,
    launchedWhileUntrusted |-> FALSE,
    restartedAfterConflict |-> FALSE
  ]

Free(t) == CHOOSE i \in Ids : i \notin t.alive \cup t.exitQueued /\ i # t.proc
SetupBlocked(t) == t.trustRevoked \/ t.engineLacksTrust \/ t.otherSetupBlocker # "none"
CompetingManager(t) == t.otherSetupBlocker = "competing"
StopDeadlineForTrust(t) == IF t.trustRevoked THEN "revocation" ELSE "normal"

\* attemptPendingWindowRecoveryIfPossible() + syncAccessibilityMonitor(), AppModel.swift.
\* Kept flat so TLC's ENABLED check for fairness never nests call-by-name re-evaluations.
SyncRecoveryAndMonitor(t) ==
  LET clears == t.app = "open" /\ t.engine \in {"stopped", "failed"}
                /\ t.recoveryPending /\ ~t.trustRevoked /\ ~t.engineLacksTrust /\ ~CompetingManager(t)
      rec == IF clears THEN FALSE ELSE t.recoveryPending
      can == IF clears THEN FALSE ELSE t.canceledAutoStart
      mode ==
        IF t.app = "quit" THEN "none"
        ELSE IF t.app = "quitting" THEN
          IF t.proc # 0 /\ t.stopRequested /\ Mutant # "quit_drops_trust_monitor"
          THEN "activeEngine" ELSE "none"
        ELSE IF t.engine \in {"running", "restarting"} THEN "activeEngine"
        ELSE IF ~t.polling /\ rec
                /\ ~(Mutant = "cancel_blocks_recovery_probe" /\ can)
        THEN "pendingRecovery"
        ELSE "none"
  IN [t EXCEPT !.recoveryPending = rec, !.canceledAutoStart = can, !.monitorMode = mode]

\* EngineLifecycleDecision.accessibilityMonitorMode(), AppLifecyclePolicy.swift / syncAccessibilityMonitor(), AppModel.swift.
SyncMonitor(t) ==
  LET mode ==
    IF t.app = "quit" THEN "none"
    ELSE IF t.app = "quitting" THEN
      IF t.proc # 0 /\ t.stopRequested /\ Mutant # "quit_drops_trust_monitor"
      THEN "activeEngine" ELSE "none"
    ELSE IF t.engine \in {"running", "restarting"} THEN "activeEngine"
    ELSE IF ~t.polling /\ t.recoveryPending
            /\ ~(Mutant = "cancel_blocks_recovery_probe" /\ t.canceledAutoStart)
    THEN "pendingRecovery"
    ELSE "none"
  IN [t EXCEPT !.monitorMode = mode]

(***************************************************************************)
(* EngineSupervisor, Sources/MiriCore/Engine.swift.                         *)
(* Each operator maps one state record to the next, in the order the Swift  *)
(* code runs. `ok` says whether launcher.launch succeeds.                    *)
(***************************************************************************)

\* cancelSetupPoll(), AppModel.swift.
CancelPoll(t) == [t EXCEPT !.polling = FALSE, !.blockersShown = FALSE]

\* Launch a process now, with no guard. Body of start() after its guard.
Launch(t, ok) ==
  LET u == [t EXCEPT !.restartArmed = FALSE, !.stopRequested = FALSE, !.skipRecovery = FALSE, !.stopUntightened = FALSE] IN
  IF ok
  THEN LET i == Free(u) IN
       SyncMonitor([u EXCEPT !.proc = i, !.alive = @ \cup {i}, !.engine = "running",
                             !.recoveryPending = TRUE,
                             !.launchedWhileStopped = @ \/ u.wantsStopped,
                             !.launchedWhileUnlicensed = @ \/ u.licenseBlocked,
                             !.launchedWhileUntrusted = @ \/ u.trustRevoked])
  ELSE SyncMonitor([u EXCEPT !.engine = "failed"])

\* Runs stopCompletions in order. AppDelegate's completion replies to
\* applicationShouldTerminate, and the app exits inside that reply.
RECURSIVE RunAll(_, _, _)
RunAll(t, cs, ok) ==
  IF cs = <<>> THEN t
  ELSE IF Head(cs) = "quitReply" THEN SyncMonitor([t EXCEPT !.app = "quit"])
  ELSE RunAll(t, Tail(cs), ok)

\* stop(timeout:recoverWindows:completion:), Engine.swift. A later stop cancels a restart that waits for the exit
\* and tightens activeStopDeadline when given a shorter timeout without relaxing an earlier one.
SupStop(t, deadline, c, ok) ==
  LET u == [t EXCEPT !.restartArmed = FALSE, !.restartAfterStop = FALSE] IN
  IF u.proc = 0
  THEN RunAll(SyncMonitor([u EXCEPT !.engine = "stopped", !.stopDeadline = "none", !.stopUntightened = FALSE]), <<c>>, ok)
  ELSE LET nextDeadline ==
             IF Mutant = "no_kill_timer" THEN "none"
             ELSE IF u.stopRequested
             THEN IF u.stopDeadline = "revocation" \/ deadline = "revocation" THEN "revocation" ELSE "normal"
             ELSE deadline
           nextUntightened == IF nextDeadline = "revocation" THEN FALSE ELSE u.stopUntightened
       IN SyncMonitor([u EXCEPT !.stopRequested = TRUE,
                                !.completions = IF c = "none" THEN @ ELSE Append(@, c),
                                !.stopDeadline = nextDeadline,
                                !.stopUntightened = nextUntightened,
                                !.engine = IF Mutant = "stop_reports_stopped_early" THEN "stopped" ELSE @])

\* Sam's "A", 1 January 2027. Show the notice and cancel restarts.
\* Only parked windows may return. Kill at once without trust or possible parked windows,
\* otherwise by one second even if an app hangs. Never run general recovery.
\* The existing one-second revocation timer also bounds this stop.
SupStopHandsOff(t, deadline, ok) ==
  LET bound == IF Mutant = "rival_waits_without_bound" THEN deadline ELSE "revocation"
      stopped == SupStop(t, bound, "none", ok)
      u == [stopped EXCEPT !.rival = TRUE, !.skipRecovery = Mutant # "rival_recovers_every_window",
                           !.restartAfterStop = @ \/ Mutant = "rival_restarts"]
  IN IF t.proc = 0 THEN stopped
     ELSE IF t.rival \/ (t.parked /\ ~t.trustRevoked) \/ Mutant = "rival_waits_when_empty" THEN u
     ELSE [u EXCEPT !.alive = @ \ {t.proc},
                    !.exitQueued = IF t.proc \in t.alive THEN @ \cup {t.proc} ELSE @]

\* enforceLicenseBlock(), AppModel.swift. Stops running or restarting engines and notifies the gate UI.
EnforceLicenseBlock(t, ok) ==
  LET c == IF Mutant = "license_keeps_poll"
           THEN [t EXCEPT !.leaseCheckPending = FALSE]
           ELSE CancelPoll([t EXCEPT !.leaseCheckPending = FALSE])
  IN IF c.engine \in {"running", "restarting"}
     THEN SupStop(c, StopDeadlineForTrust(c), "none", ok)
     ELSE SyncRecoveryAndMonitor(c)

\* enforceAccessibilityRevoked() / enforceCompetingManager(), AppModel.swift.
EnforceAccessibilityRevoked(t, ok) ==
  IF t.app # "open" \/ t.stoppedByUser
  THEN SyncMonitor(t)
  ELSE IF t.licenseBlocked
  THEN EnforceLicenseBlock(t, ok)
  ELSE IF SetupBlocked(t)
  THEN LET base == [t EXCEPT !.blockersShown = TRUE, !.stopUntightened = FALSE, !.polling = TRUE]
       IN IF CompetingManager(t)
          THEN LET u == SupStopHandsOff(base, StopDeadlineForTrust(t), ok)
                   \* showConflictBanner(.competingManager(...)) follows the stop call.
                   notice == IF Mutant = "rival_omits_notice" THEN "none" ELSE "competing"
               IN IF t.rival THEN u ELSE [u EXCEPT !.missedRivalNotice = @ \/ notice # "competing"]
          ELSE SupStop(base, StopDeadlineForTrust(t), "none", ok)
  ELSE SyncMonitor(t)

\* checkAccessibilityTrust() untrusted branch, AppModel.swift / EngineLifecycleDecision.revocationAction().
\* Tightens in-flight Quit, user Stop, or license-gate stops to revocationStopTimeout (1 s).
HandleUntrustedWhileActive(t, ok) ==
  IF t.app = "quitting"
  THEN IF t.proc # 0 /\ t.stopRequested
       THEN SupStop([t EXCEPT !.stopUntightened = FALSE], "revocation", "none", ok)
       ELSE t
  ELSE IF t.app # "open"
  THEN t
  ELSE IF t.licenseBlocked
  THEN IF Mutant = "license_stop_ignores_revocation"
       THEN [t EXCEPT !.stopUntightened = FALSE]
       ELSE EnforceLicenseBlock([t EXCEPT !.stopUntightened = FALSE], ok)
  ELSE IF t.stoppedByUser
  THEN SupStop([t EXCEPT !.stopUntightened = FALSE], "revocation", "none", ok)
  ELSE EnforceAccessibilityRevoked(t, ok)

\* supervisor.onStartBlocked, AppModel.swift.
\* Runs even when state stays .stopped (for example if trust drops between refreshSetup() and shouldStart()).
OnStartBlocked(t, ok) ==
  IF t.app = "open" /\ ~t.stoppedByUser /\ ~t.licenseBlocked
  THEN EnforceAccessibilityRevoked(t, ok)
  ELSE SyncMonitor(t)

\* shouldStart(), AppModel.swift. Checks live Accessibility trust and !isQuitting, not non-live setup checks.
ShouldStartBlocked(t) ==
  (Mutant # "layout_ignores_quitting" /\ t.app # "open")
  \/ (Mutant # "supervisor_ignores_license" /\ (t.stoppedByUser \/ t.licenseBlocked \/ t.blockersShown))
  \/ (Mutant # "supervisor_ignores_trust" /\ t.trustRevoked)

\* start(), Engine.swift. `guard process == nil else { return }` then `guard shouldStart() else { state = .stopped; onStartBlocked(); return }`.
SupStart(t, ok) ==
  IF t.proc # 0 THEN t
  ELSE IF ShouldStartBlocked(t)
  THEN OnStartBlocked([t EXCEPT !.restartArmed = FALSE, !.stopRequested = FALSE, !.engine = "stopped"], ok)
  ELSE Launch(t, ok)

\* restartManually(), Engine.swift.
RestartManually(t, ok) ==
  LET u == [t EXCEPT !.crashes = 0, !.permExits = 0] IN
  \* A fresh request can use setup polling once this stop has finished.
  IF u.rival THEN SyncMonitor([u EXCEPT !.polling = TRUE, !.blockersShown = TRUE])
  ELSE IF Mutant = "restart_without_waiting" /\ u.proc # 0
  THEN Launch(SupStop(u, "normal", "none", ok), ok)
  ELSE IF u.proc # 0 THEN [SupStop(u, "normal", "none", ok) EXCEPT !.restartAfterStop = TRUE] ELSE SupStart(u, ok)

(***************************************************************************)
(* AppModel, Sources/Miri/AppModel.swift.                                   *)
(***************************************************************************)

\* start(), AppModel.swift. Checks isQuitting and isLicenseBlockingStart, returns if already running,
\* then refreshSetup() reads SetupBlocked(t).
\* While blocked, the supervisor is stopped (which cancels a pending crash restart) before polling begins.
AppStart(t, ok) ==
  IF t.app # "open" THEN t
  ELSE LET u == [t EXCEPT !.stoppedByUser = FALSE, !.canceledAutoStart = FALSE] IN
       IF u.licenseBlocked
       THEN EnforceLicenseBlock(u, ok)
       ELSE IF u.engine = "running" /\ ~u.stopRequested THEN u
       ELSE LET v == [u EXCEPT !.blockersShown = SetupBlocked(u)] IN
            IF SetupBlocked(v)
            THEN SupStop([v EXCEPT !.polling = TRUE], StopDeadlineForTrust(v), "none", ok) \* pollSetupUntilReady keeps a running poll.
            ELSE LET r == IF ~v.stopRequested /\ v.recoveryPending
                          THEN [v EXCEPT !.recoveryPending = FALSE, !.polling = FALSE]
                          ELSE [v EXCEPT !.polling = FALSE]
                 IN RestartManually(r, ok)

\* exited(status:), Engine.swift.
\* recoverWindows() clears recoveryPending only when Accessibility is trusted at exit;
\* conflict exits and hands-off competing-manager stops reset brightness and clear recoveryPending without moving windows.
\* Unrequested exits when shouldStart() is false stop cleanly and invoke onStartBlocked().
\* EX_NOPERM (77) exits while shouldStart() is true use a separate bounded delayed-restart policy, then
\* onPermissionMissing() waits for Accessibility like a revoked permission and keeps recoveryPending,
\* because recovery at this exit trusted the stale in-process value and could not move windows.
\* windowConflictExitCode (78) exits while shouldStart() is true stop into .failed without restarting.
Exited(t, permRevoked, conflictExit, ok) ==
  LET isConflict == ~t.stopRequested /\ conflictExit
      skipRec == t.skipRecovery \/ isConflict
      pending == IF t.rival /\ Mutant = "rival_defers_recovery" THEN t.recoveryPending
                 ELSE IF skipRec \/ ~t.trustRevoked THEN FALSE ELSE t.recoveryPending
      u == [t EXCEPT !.generalRecoveryAfterRival = @ \/ (t.rival /\ (~skipRec \/ pending)),
                     !.rival = FALSE, !.parked = FALSE, !.proc = 0, !.stopDeadline = "none",
                     !.stopUntightened = FALSE, !.skipRecovery = FALSE, !.recoveryPending = pending] IN
  IF u.stopRequested
  THEN LET w == RunAll(SyncMonitor([u EXCEPT !.stopRequested = FALSE, !.engine = "stopped", !.completions = <<>>,
                                             !.restartAfterStop = FALSE]), u.completions, ok)
       IN IF u.restartAfterStop THEN SupStart(w, ok) ELSE w
  ELSE IF ShouldStartBlocked(u)
  THEN OnStartBlocked([u EXCEPT !.engine = "stopped"], ok)
  ELSE IF isConflict
  THEN IF Mutant = "conflict_restarts"
       THEN SyncMonitor([u EXCEPT !.engine = "restarting", !.restartArmed = TRUE, !.restartedAfterConflict = TRUE])
       ELSE SyncMonitor([u EXCEPT !.engine = "failed"])
  ELSE IF permRevoked
  THEN IF u.permExits + 1 >= Limit
       THEN IF Mutant = "missing_permission_fails"
            THEN SyncMonitor([u EXCEPT !.permExits = Limit, !.engine = "failed", !.engineLacksTrust = TRUE])
            ELSE EnforceAccessibilityRevoked([u EXCEPT !.permExits = Limit, !.engine = "stopped",
                                                       !.recoveryPending = @ \/ Mutant # "missing_permission_drops_recovery",
                                                       !.engineLacksTrust = TRUE], ok)
       ELSE SyncMonitor([u EXCEPT !.permExits = @ + 1, !.engine = "restarting", !.restartArmed = TRUE])
  ELSE IF u.crashes + 1 >= Limit
  THEN SyncMonitor([u EXCEPT !.crashes = Limit, !.engine = "failed"])
  ELSE SyncMonitor([u EXCEPT !.crashes = @ + 1, !.engine = "restarting", !.restartArmed = TRUE])

\* stop(), AppModel.swift.
AppStop(t, ok) ==
  SyncRecoveryAndMonitor(SupStop(CancelPoll([t EXCEPT !.stoppedByUser = TRUE]), StopDeadlineForTrust(t), "none", ok))

\* restart(), AppModel.swift.
AppRestart(t, ok) ==
  IF t.app # "open" THEN t
  ELSE LET u == [t EXCEPT !.stoppedByUser = FALSE, !.canceledAutoStart = FALSE] IN
       IF u.licenseBlocked
       THEN EnforceLicenseBlock(u, ok)
       ELSE IF SetupBlocked(u)
       THEN SupStop([u EXCEPT !.blockersShown = TRUE, !.polling = TRUE], StopDeadlineForTrust(u), "none", ok)
       ELSE IF u.engine = "running" THEN RestartManually(CancelPoll(u), ok) ELSE AppStart(u, ok)

\* prepareToQuit(completion:), AppModel.swift, with AppDelegate's reply as the completion.
PrepareToQuit(t, ok) ==
  SupStop(CancelPoll([t EXCEPT !.canceledAutoStart = FALSE, !.otherSetupBlocker = "none"]), StopDeadlineForTrust(t), "quitReply", ok)

(***************************************************************************)
(* Actions.                                                                 *)
(***************************************************************************)

Open == s.app = "open"
\* Every action sets the next state through Step. Step drops a step that leaves more than
\* MaxPending stop completions waiting, so that the state space stays finite.
Step(t) == \E next \in {t} : Len(next.completions) <= MaxPending /\ s' = next
\* Records your command before the code runs, so the rules can compare the result with it.
You(command) == [s EXCEPT !.wantsStopped = (command = "stop")]

\* applicationDidFinishLaunching -> AppModel.launch(findWindow:), AppModel.swift.
AppLaunches == s.app = "launching" /\ \E ok \in BOOLEAN :
  Step(IF s.stoppedByUser THEN SyncMonitor([s EXCEPT !.app = "open"]) ELSE AppStart([s EXCEPT !.app = "open"], ok))

\* The menu, the Settings sidebar, Settings > General, and Set Up Miri show Start only
\* while the license is not blocking start (or before LicenseManager.checkLease() has redrawn the UI),
\* the engine is stopped, and nothing blocks start.
YouPressStart == Open /\ (~s.licenseBlocked \/ s.leaseCheckPending) /\ s.engine = "stopped" /\ ~s.blockersShown
                 /\ \E ok \in BOOLEAN : Step(AppStart(You("start"), ok))

\* Stop (or Cancel Automatic Start) shows while the license is not blocking start
\* (or before LicenseManager.checkLease() has redrawn the UI) and the engine runs or restarts,
\* or while it is stopped and Miri waits for setup.
YouPressStop == Open /\ (~s.licenseBlocked \/ s.leaseCheckPending)
                /\ (s.engine \in {"running", "restarting"} \/ (s.engine = "stopped" /\ s.blockersShown))
                /\ \E ok \in BOOLEAN :
                   LET base == IF s.engine = "stopped" /\ s.blockersShown /\ s.recoveryPending
                               THEN [You("stop") EXCEPT !.canceledAutoStart = TRUE]
                               ELSE You("stop")
                   IN Step(AppStop(base, ok))

\* Restart is enabled only while the license is not blocking start (or before LicenseManager.checkLease() has redrawn the UI)
\* and the engine runs or has failed.
YouPressRestart == Open /\ (~s.licenseBlocked \/ s.leaseCheckPending) /\ s.engine \in {"running", "failed"}
                   /\ \E ok \in BOOLEAN : Step(AppRestart(You("restart"), ok))

\* The Stop window manager shortcut, ApplicationShortcuts.swift, calls stopFromShortcut(), AppModel.swift.
YouPressStopShortcut == Open /\ ~s.stoppedByUser /\ \E ok \in BOOLEAN : Step(AppStop(You("stop"), ok))

\* keyboardLayoutChanged(), AppModelConfiguration.swift. Can arrive while open or while quitting if observer wasn't gated.
LayoutChanges == s.app \in {"open", "quitting"} /\ \E ok \in BOOLEAN :
  Step(IF (Mutant = "layout_ignores_quitting" \/ s.app = "open")
          /\ s.engine = "running" /\ ~s.stoppedByUser /\ ~s.licenseBlocked /\ ~s.blockersShown
       THEN IF s.trustRevoked THEN EnforceAccessibilityRevoked(s, ok)
            ELSE IF Mutant = "layout_ignores_quitting" /\ s.app = "quitting"
            THEN [SupStop(s, "normal", "none", ok) EXCEPT !.restartAfterStop = TRUE]
            ELSE RestartManually(s, ok)
       ELSE s)

\* Sample WindowRecovery.mayHaveHiddenWindows once. Rechecking never resets the deadline.
AtDetection(parked) ==
  IF Open /\ ~s.stoppedByUser /\ ~s.licenseBlocked
     /\ CompetingManager(s) /\ s.proc \in s.alive /\ ~s.rival
  THEN [s EXCEPT !.parked = parked] ELSE s

\* checkAccessibilityTrust(), AppModel.swift. Runs every second while monitorMode = "activeEngine"
\* (running, restarting, or an in-flight Quit stop) and on com.apple.accessibility.api.
CheckAccessibilityTrust ==
  Mutant # "no_trust_monitor"
  /\ s.monitorMode = "activeEngine"
  /\ s.trustRevoked
  /\ ((Open /\ s.engine \in {"running", "restarting"}) \/ (s.app = "quitting" /\ s.proc # 0 /\ s.stopRequested))
  /\ \E ok, parked \in BOOLEAN : Step(HandleUntrustedWhileActive(AtDetection(parked), ok))

\* checkCompetingManagers(), AppModel.swift. Runs on NSWorkspace.didLaunchApplicationNotification
\* and every fourth one-second tick while monitorMode = "activeEngine" to stop Miri hands-off when a competing WM launches.
CheckCompetingManager ==
  Mutant # "no_competing_monitor"
  /\ Open
  /\ s.monitorMode = "activeEngine"
  /\ CompetingManager(s)
  /\ ~s.stoppedByUser
  /\ ~s.licenseBlocked
  /\ s.engine \in {"running", "restarting"}
  /\ \E ok, parked \in BOOLEAN : Step(EnforceAccessibilityRevoked(AtDetection(parked), ok))

\* pendingRecovery poll tick when in-process AXIsProcessTrusted() is TRUE, AppModel.swift.
\* Requires an armed pendingRecovery monitor; recovers pending windows (when no competing manager blocks)
\* without starting management when stoppedByUser is true, and stops polling once recoveryPending clears.
HandleTrustRestoredInProcess ==
  Open /\ ~s.trustRevoked /\ ~s.engineLacksTrust /\ ~CompetingManager(s) /\ s.monitorMode = "pendingRecovery"
  /\ Step(SyncRecoveryAndMonitor(s))

\* probeAccessibilityRegrantOutOfProcess(), AppModel.swift / AccessibilityRelaunchPolicy, AppLifecyclePolicy.swift.
\* Detects restored Accessibility behind macOS 27's stale live-PID cache via setupPoll or pendingRecovery
\* and relaunches Miri into a fresh PID that recovers pending windows on launch while preserving stoppedByUser.
OutOfProcessTrustRelaunch ==
  Open /\ s.trustRevoked /\ s.trustStale /\ s.engine \in {"stopped", "failed"}
  /\ ((s.polling /\ ((~s.stoppedByUser /\ ~s.licenseBlocked) \/ s.recoveryPending))
      \/ (s.monitorMode = "pendingRecovery"
          /\ ~(Mutant = "cancel_blocks_recovery_probe" /\ s.canceledAutoStart)))
  /\ \E ok \in BOOLEAN :
     LET relaunched == [s EXCEPT !.trustRevoked = FALSE,
                                 !.trustStale = FALSE,
                                 !.polling = FALSE,
                                 !.blockersShown = FALSE,
                                 !.engine = "stopped",
                                 !.crashes = 0,
                                 !.permExits = 0,
                                 !.recoveryPending = IF CompetingManager(s) THEN s.recoveryPending ELSE FALSE]
     IN Step(IF relaunched.stoppedByUser THEN SyncMonitor(relaunched) ELSE AppStart(relaunched, ok))

\* probeAccessibilityRegrantOutOfProcess(), AppModel.swift, when a fresh process reports trust and the in-process
\* value was never revoked. Miri recovers pending windows, then starts the engine if it waits for setup, without a relaunch.
\* A probe that says no or gives no readable answer changes nothing here.
EngineTrustReturns ==
  Open /\ s.engineLacksTrust /\ (s.polling \/ s.monitorMode = "pendingRecovery") /\ ~s.trustRevoked
  /\ LET u == SyncRecoveryAndMonitor([s EXCEPT !.engineLacksTrust = FALSE]) IN
     \E ok \in BOOLEAN : Step(IF ~u.polling \/ u.stoppedByUser \/ u.licenseBlocked \/ SetupBlocked(u) THEN u ELSE AppStart(u, ok))

\* Wall-clock 14-day offline lease expiry: Date() passes offlineLeaseDuration before leaseTimer or wake runs.
LicenseClockExpires == Open /\ ~s.licenseBlocked /\
  Step([s EXCEPT !.licenseBlocked = TRUE, !.leaseCheckPending = TRUE])

\* LicenseManager.checkLease() -> AppModel.handleLicenseGateChange(.blocked) -> enforceLicenseBlock().
CheckLicenseLease == Open /\ s.leaseCheckPending /\ \E ok \in BOOLEAN :
  Step(EnforceLicenseBlock(s, ok))

\* LicenseManager.validate() invalid branch or deactivate() -> enforceLicenseBlock().
LicenseRevoked == Open /\ ~s.licenseBlocked /\ \E ok \in BOOLEAN :
  Step(EnforceLicenseBlock([s EXCEPT !.licenseBlocked = TRUE, !.leaseCheckPending = FALSE], ok))

\* LicenseManager.activate() -> AppModel.handleLicenseGateChange(.allowed).
LicenseActivated == Open /\ s.licenseBlocked /\ \E ok \in BOOLEAN :
  LET u == [s EXCEPT !.licenseBlocked = FALSE, !.leaseCheckPending = FALSE]
      needsStart == IF Mutant = "license_recovery_ignores_stopping"
                    THEN u.engine # "running"
                    ELSE u.engine # "running" \/ u.stopRequested
  IN Step(IF (Mutant = "activate_ignores_stopped" \/ ~u.stoppedByUser) /\ needsStart THEN AppStart(u, ok) ELSE SyncMonitor(u))

\* LicenseManager.validate() valid branch or checkLease() clock restoration clears the gate.
LicenseVerified == Open /\ s.licenseBlocked /\ \E ok \in BOOLEAN :
  LET u == [s EXCEPT !.licenseBlocked = FALSE, !.leaseCheckPending = FALSE]
      needsStart == IF Mutant = "license_recovery_ignores_stopping"
                    THEN u.engine # "running"
                    ELSE u.engine # "running" \/ u.stopRequested
  IN Step(IF ~u.stoppedByUser /\ needsStart THEN AppStart(u, ok) ELSE SyncMonitor(u))

\* Quit Miri or SIGTERM -> applicationShouldTerminate, App.swift. A second quit does nothing.
YouQuit == Open /\ \E ok \in BOOLEAN : Step(PrepareToQuit([s EXCEPT !.app = "quitting"], ok))

\* Accessibility permission is granted or revoked in macOS TCC at any time.
\* When revoked, re-granting can either update in-process AXIsProcessTrusted() directly (trustRevoked' = FALSE)
\* or leave macOS 27's live-PID cache stale while fresh processes see trust restored (trustStale' = TRUE).
TrustChanges == s.app \in {"open", "quitting"} /\
  (IF ~s.trustRevoked
   THEN Step([s EXCEPT !.trustRevoked = TRUE,
                       !.engineLacksTrust = FALSE, \* observeSetup() drops it once the in-process value agrees.
                       !.trustStale = FALSE,
                       !.stopUntightened = (s.proc # 0 /\ s.stopDeadline = "normal")])
   ELSE IF ~s.trustStale
   THEN (Step([s EXCEPT !.trustRevoked = FALSE, !.trustStale = FALSE, !.stopUntightened = FALSE])
         \/ Step([s EXCEPT !.trustStale = TRUE]))
   ELSE (Step([s EXCEPT !.trustRevoked = FALSE, !.trustStale = FALSE, !.stopUntightened = FALSE])
         \/ Step([s EXCEPT !.trustStale = FALSE])))

\* A non-live setup check (Separate Spaces or competing window manager) changes state while open.
OtherSetupChanges == Open
  /\ \E b \in {"none", "separateSpaces", "competing"} \ {s.otherSetupBlocker} :
       Step([s EXCEPT !.otherSetupBlocker = b])

\* The engine process ends: a crash, a clean exit after interrupt(), EX_NOPERM (77), or windowConflictExitCode (78).
EngineEnds == s.app # "quit" /\ \E i \in s.alive : \E kind \in {"normal", "perm", "conflict"} :
  Step([s EXCEPT !.alive = @ \ {i},
                 !.exitQueued = @ \cup {i},
                 !.permRevokedExits = IF kind = "perm" THEN @ \cup {i} ELSE @,
                 !.conflictExits = IF kind = "conflict" THEN @ \cup {i} ELSE @])

\* The terminationHandler's main-actor job runs onExit, EngineProcess.swift.
ExitDelivered == s.app # "quit" /\ \E i \in s.exitQueued : \E ok \in BOOLEAN :
  Step(Exited([s EXCEPT !.exitQueued = @ \ {i}, !.permRevokedExits = @ \ {i}, !.conflictExits = @ \ {i}],
              i \in s.permRevokedExits, i \in s.conflictExits, ok))

\* stop()'s kill timer wakes after stopTimeout (or revocationStopTimeout), Engine.swift. It kills only the same process.
\* Firing the 3 s normal kill timer on a live engine after revocation violates the revocation deadline
\* whenever either the active-engine monitor was dropped or a trust check already ran without tightening it.
KillTimerFires ==
  s.app # "quit" /\ s.stopDeadline # "none"
  /\ LET expired == [s EXCEPT !.stopDeadline = "none", !.stopUntightened = FALSE]
         after == IF s.proc \notin s.alive \/ (s.rival /\ Mutant = "rival_never_kills")
                  THEN expired
                  ELSE [expired EXCEPT
                         !.normalKillWhileUntrusted = @ \/ (s.stopDeadline = "normal" /\ s.trustRevoked
                                                            /\ (~s.stopUntightened \/ s.monitorMode # "activeEngine")),
                         !.alive = @ \ {s.proc},
                         !.exitQueued = @ \cup {s.proc}]
     IN Step([after EXCEPT !.survivedRivalDeadline = @ \/ (s.rival /\ s.proc \in after.alive)])

\* pendingRestart wakes after restartDelay, Engine.swift.
RestartTimerFires == s.app # "quit" /\ s.restartArmed /\ \E ok \in BOOLEAN :
  Step(SupStart([s EXCEPT !.restartArmed = FALSE], ok))

\* pollSetupUntilReady() wakes after setupPollInterval, AppModel.swift.
PollTick == s.app # "quit" /\ s.polling /\ \E ok \in BOOLEAN :
  Step(IF s.licenseBlocked
       THEN SyncRecoveryAndMonitor(CancelPoll(s))
       ELSE IF s.engine = "running" /\ ~s.stopRequested
       THEN s
       ELSE IF SetupBlocked(s)
       THEN IF s.app = "open" /\ s.engine \in {"stopped", "failed"}
               /\ s.recoveryPending /\ ~s.trustRevoked /\ ~s.engineLacksTrust /\ ~CompetingManager(s)
            THEN [s EXCEPT !.blockersShown = TRUE, !.recoveryPending = FALSE, !.canceledAutoStart = FALSE]
            ELSE [s EXCEPT !.blockersShown = TRUE]
       ELSE AppStart([s EXCEPT !.blockersShown = FALSE, !.polling = FALSE], ok))

\* The app has exited. Nothing more happens.
Quit == s.app = "quit" /\ UNCHANGED vars

Next ==
  AppLaunches \/ YouPressStart \/ YouPressStop \/ YouPressRestart \/ YouPressStopShortcut
  \/ LayoutChanges \/ CheckAccessibilityTrust \/ CheckCompetingManager
  \/ HandleTrustRestoredInProcess \/ EngineTrustReturns \/ OutOfProcessTrustRelaunch
  \/ LicenseClockExpires \/ CheckLicenseLease \/ LicenseRevoked
  \/ LicenseActivated \/ LicenseVerified
  \/ YouQuit \/ TrustChanges \/ OtherSetupChanges \/ EngineEnds \/ ExitDelivered
  \/ KillTimerFires \/ RestartTimerFires \/ PollTick \/ Quit

\* Timers and onExit jobs run eventually. You, macOS settings, and the engine itself owe nothing.
Spec == Init /\ [][Next]_vars
        /\ WF_vars(ExitDelivered) /\ WF_vars(KillTimerFires)
        /\ WF_vars(RestartTimerFires) /\ WF_vars(PollTick)
        /\ WF_vars(CheckLicenseLease) /\ WF_vars(CheckAccessibilityTrust)
        /\ WF_vars(CheckCompetingManager)
        /\ WF_vars(HandleTrustRestoredInProcess) /\ WF_vars(OutOfProcessTrustRelaunch)
        /\ WF_vars(AppLaunches)

(***************************************************************************)
(* Rules.                                                                   *)
(***************************************************************************)

\* No engine starts after you stop Miri, until you start or restart it.
StopStands == ~s.launchedWhileStopped

\* No engine starts while license activation or verification blocks start.
LicenseStands == ~s.launchedWhileUnlicensed

\* No engine starts while Accessibility permission is revoked.
TrustStands == ~s.launchedWhileUntrusted

\* Miri's saved Stop matches your last Start, Stop, or Restart.
SavedStopMatches == s.stoppedByUser = s.wantsStopped

\* When Miri finishes quitting, no engine runs.
QuitLeavesNoEngine == s.app = "quit" => s.alive = {}

\* At most one engine process runs.
OneEngine == Cardinality(s.alive) <= 1

\* When the status says stopped or failed, no engine runs.
StoppedMeansNoEngine == s.engine \in {"stopped", "failed"} => s.alive = {}

\* While Miri waits for setup to start the engine, the status says it is waiting
\* (once a wall-clock lease check is not still pending).
WaitingIsShown == (s.polling /\ s.engine \in {"stopped", "failed"} /\ ~s.leaseCheckPending)
                  => (s.engine = "stopped" /\ ~s.licenseBlocked /\ s.blockersShown)

\* When Miri is open, you have not stopped it, and the license does not block start,
\* a stopped engine is always waiting on setup rather than stranded stopped after an in-flight stop finishes.
StoppedNeedsReason ==
  (s.app = "open" /\ s.engine = "stopped")
  => (s.stoppedByUser \/ s.licenseBlocked \/ s.polling)

\* Pending-recovery polling runs only while open, stopped or failed, not waiting for automatic start,
\* and stranded windows remain pending recovery (ADR 0002 low-idle design).
RecoveryPollBounded ==
  (s.monitorMode = "pendingRecovery") =>
    (s.app = "open" /\ s.engine \in {"stopped", "failed"} /\ ~s.polling /\ s.recoveryPending)

\* A stalled engine never waits out the 3 s normal kill timer after Accessibility revocation,
\* and any stop started or rechecked while untrusted tightens to revocationStopTimeout (1 s).
RevocationStopProtected ==
  ~s.normalKillWhileUntrusted
  /\ ((s.app \in {"open", "quitting"} /\ s.proc \in s.alive /\ s.trustRevoked
       /\ s.stopRequested /\ ~s.stopUntightened)
      => s.stopDeadline = "revocation")

\* Only parked windows justify waiting. The fair timer kills even a hung engine.
RivalStopBounded == (s.rival /\ s.proc \in s.alive) => (s.parked /\ s.stopDeadline = "revocation")
RivalGoneAtDeadline == ~s.survivedRivalDeadline
RivalSkipsRecovery == ~s.generalRecoveryAfterRival /\ (s.rival => s.skipRecovery)
RivalNeverRestarts == s.rival => (~s.restartAfterStop /\ ~s.restartArmed)
RivalShowsNotice == ~s.missedRivalNotice

\* A quit always finishes.
QuitFinishes == s.app = "quitting" ~> s.app = "quit"

\* Setup polling does not stay stuck behind the license gate (it clears on checkLicenseLease() or the next poll tick,
\* unless the user activates or verifies a license first).
BlockedPollStops == (s.polling /\ s.licenseBlocked) ~> (~s.polling \/ ~s.licenseBlocked)

\* When Accessibility permission is revoked while the engine runs or restarts, Miri stops it
\* (unless permission returns or the app starts quitting first).
BlockedEngineStops == (s.app = "open" /\ s.trustRevoked /\ s.engine \in {"running", "restarting"})
                      ~> (s.engine \in {"stopped", "failed"} \/ ~s.trustRevoked \/ s.app # "open")

\* Once all blocking setup checks clear while Miri is waiting for setup, Miri leaves polling and resumes
\* (unless a blocker returns, the user stops Miri, the license blocks start, or the app quits).
BlockedPollResumes == (s.app = "open" /\ s.polling /\ ~SetupBlocked(s) /\ ~s.stoppedByUser /\ ~s.licenseBlocked)
                      ~> (~s.polling \/ SetupBlocked(s) \/ s.stoppedByUser \/ s.licenseBlocked \/ s.app # "open")

\* Once Accessibility trust is restored (in-process or out-of-process behind a stale live-PID cache)
\* while Miri is stopped with pending window recovery and no competing manager, Miri recovers the
\* stranded windows (even after Cancel Automatic Start or with Separate Spaces off) without starting
\* management when stoppedByUser is true.
PendingRecoveryCompletes ==
  (s.app = "open" /\ s.engine \in {"stopped", "failed"} /\ s.recoveryPending
   /\ (~s.trustRevoked \/ s.trustStale) /\ ~s.engineLacksTrust /\ ~CompetingManager(s))
  ~> (~s.recoveryPending \/ s.engine = "running" \/ s.engineLacksTrust \/ (s.trustRevoked /\ ~s.trustStale) \/ CompetingManager(s) \/ s.app # "open")

\* When the engine reports a missing permission, Miri waits for that permission instead of reporting engine failures
\* (unless you stop Miri or the license blocks start).
MissingPermissionWaits ==
  s.engineLacksTrust => (s.engine = "stopped"
                         /\ ((s.polling /\ s.blockersShown) \/ s.stoppedByUser \/ s.licenseBlocked \/ s.app # "open"))

\* While that permission is missing, stranded windows stay pending recovery, also after you stop Miri.
MissingPermissionKeepsRecovery == s.engineLacksTrust => s.recoveryPending

\* An external window-conflict exit (78) never schedules an automatic restart.
ConflictDoesNotRestart == ~s.restartedAfterConflict

\* When a competing window manager appears while the engine runs or restarts, Miri stops it
\* (unless the competitor quits, the user stops Miri, the license blocks start, or the app quits).
CompetingManagerStops ==
  (s.app = "open" /\ CompetingManager(s) /\ ~s.stoppedByUser /\ ~s.licenseBlocked
   /\ s.engine \in {"running", "restarting"})
  ~> (s.engine \in {"stopped", "failed"} \/ ~CompetingManager(s) \/ s.stoppedByUser \/ s.licenseBlocked \/ s.app # "open")

\* Once in-process Accessibility trust returns and no competing manager blocks recovery,
\* pending-recovery polling recovers the windows and stops immediately even if Separate Spaces is off.
RecoveryPollStops ==
  (s.monitorMode = "pendingRecovery" /\ ~s.trustRevoked /\ ~s.engineLacksTrust /\ ~CompetingManager(s))
  ~> (s.monitorMode # "pendingRecovery" \/ s.trustRevoked \/ s.engineLacksTrust \/ CompetingManager(s))
=============================================================================
