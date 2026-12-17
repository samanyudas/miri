---------------------------- MODULE LicenseManager ----------------------------
(***************************************************************************)
(* Concurrency, storage-failure, revocation, and offline-lease state       *)
(* machine of Sources/MiriCore/LicenseManager.swift.                       *)
(*                                                                          *)
(* Each action models one MainActor job or one external event (clock        *)
(* change, app relaunch) under enforcementActive = TRUE. The comment above  *)
(* each operator names the Swift function it describes.                     *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" checks the code as written. Other values replay past bugs.

Mutants == {
  "none",
  "drop_stale_validate_guard",
  "drop_generation_guard",
  "validate_revoked_pending_cleanup",
  "drop_revoked_store",
  "skip_pending_cache",
  "swallow_silent_save_error",
  "skip_reconcile_on_clock",
  "keep_timer_when_blocked",
  "skip_refresh_retry_when_due"
}
ASSUME Mutant \in Mutants

Instances == {"inst1", "inst2"}
OptInstances == {"none"} \cup Instances
LeaseStates == {"fresh", "due", "expired", "backdated"}
MaxGen == 2

VARIABLE s
vars == <<s>>

EffectiveBlocked(t) ==
  t.cleanupPending
  \/ (t.stored # "none" /\ t.stored = t.revoked)
  \/ t.stored = "none"
  \/ t.lease \notin {"fresh", "due"}

\* reconcileGate(), LicenseManager.swift.
ReconcileGate(t) ==
  LET blocked == EffectiveBlocked(t) IN
  [t EXCEPT !.gate = IF blocked THEN "blocked" ELSE "allowed",
            !.timer = IF blocked /\ Mutant # "keep_timer_when_blocked" THEN "none" ELSE @,
            !.reconciled = TRUE]

\* scheduleNextCheck(), LicenseManager.swift.
ScheduleNextCheck(t) ==
  IF t.stored # "none" /\ ~EffectiveBlocked(t)
  THEN [t EXCEPT !.timer = IF t.lease = "due" /\ Mutant = "skip_refresh_retry_when_due"
                           THEN "deadline_only"
                           ELSE "refresh"]
  ELSE [t EXCEPT !.timer = IF Mutant = "keep_timer_when_blocked" THEN @ ELSE "none"]

\* markRevokedAndClearLocal(instanceId:), LicenseManager.swift.
MarkRevokedAndClear(t, inst, deleteOk) ==
  IF deleteOk
  THEN [t EXCEPT !.stored = "none", !.lease = "fresh", !.revoked = "none", !.cleanupPending = FALSE]
  ELSE IF Mutant = "drop_revoked_store"
  THEN t
  ELSE [t EXCEPT !.revoked = inst, !.cleanupPending = TRUE]

\* init(...), LicenseManager.swift: reconciles persisted revokedStore against Keychain storage,
\* followed by startMonitoring() scheduling the lease timer.
InitFromDisk(loaded, lease, savedRevoked, deleteOk, revokedGhost) ==
  LET needsCleanup == savedRevoked # "none" /\ (loaded = "none" \/ loaded = savedRevoked)
      resolvedStored == IF needsCleanup /\ deleteOk THEN "none" ELSE loaded
      resolvedLease == IF resolvedStored = "none" THEN "fresh" ELSE lease
      resolvedRevoked == IF needsCleanup /\ ~deleteOk THEN savedRevoked ELSE "none"
      resolvedCleanup == needsCleanup /\ ~deleteOk
      base == [
        stored |-> resolvedStored,
        lease |-> resolvedLease,
        revoked |-> resolvedRevoked,
        cleanupPending |-> resolvedCleanup,
        pendingCache |-> "none",
        gate |-> "blocked",
        reconciled |-> TRUE,
        timer |-> "none",
        opGen |-> 0,
        bgActive |-> FALSE,
        bgInst |-> "none",
        bgGen |-> 0,
        notice |-> "none",
        revokedOnServer |-> revokedGhost,
        resurrectedStale |-> FALSE,
        revokedNewer |-> FALSE,
        doubleSeatBurned |-> FALSE,
        swallowedSilentSaveErr |-> FALSE
      ]
  IN ScheduleNextCheck(ReconcileGate(base))

Init ==
  \E loaded \in OptInstances, lease \in LeaseStates, savedRevoked \in OptInstances, deleteOk \in BOOLEAN :
    /\ (loaded = "none" => lease = "fresh")
    /\ (savedRevoked # "none" => savedRevoked = loaded \/ loaded = "none")
    /\ LET ghost == IF savedRevoked # "none" THEN {savedRevoked} ELSE {}
       IN s = InitFromDisk(loaded, lease, savedRevoked, deleteOk, ghost)

\* validate(silentOnNetworkError: true) start, LicenseManager.swift.
StartBgValidate ==
  /\ ~s.bgActive
  /\ s.stored # "none"
  /\ (Mutant = "validate_revoked_pending_cleanup" \/ (~s.cleanupPending /\ s.stored # s.revoked))
  /\ s' = [s EXCEPT !.bgActive = TRUE, !.bgInst = s.stored, !.bgGen = s.opGen]

\* validate(silentOnNetworkError: true) resumes with result.valid = true, LicenseManager.swift.
FinishBgValidateValid ==
  /\ s.bgActive
  /\ \E saveOk \in BOOLEAN :
       LET genMatch == s.bgGen = s.opGen
           instMatch == s.stored = s.bgInst
           passesGuard ==
             IF Mutant = "drop_stale_validate_guard" THEN TRUE
             ELSE IF Mutant = "drop_generation_guard" THEN instMatch
             ELSE genMatch /\ instMatch
           cleared == [s EXCEPT !.bgActive = FALSE, !.bgInst = "none", !.bgGen = 0]
       IN IF ~passesGuard
          THEN s' = cleared
          ELSE IF saveOk
          THEN LET wrote == [cleared EXCEPT
                   !.stored = s.bgInst,
                   !.lease = "fresh",
                   !.resurrectedStale = @ \/ (s.stored # s.bgInst) \/ s.cleanupPending \/ (s.revoked = s.bgInst)]
               IN s' = ScheduleNextCheck(ReconcileGate(wrote))
          ELSE IF Mutant = "swallow_silent_save_error"
          THEN s' = [cleared EXCEPT !.swallowedSilentSaveErr = TRUE]
          ELSE s' = [cleared EXCEPT !.notice = "warning"]

\* validate(silentOnNetworkError: true) resumes with result.valid = false, LicenseManager.swift.
FinishBgValidateInvalid ==
  /\ s.bgActive
  /\ \E deleteOk \in BOOLEAN :
       LET genMatch == s.bgGen = s.opGen
           instMatch == s.stored = s.bgInst
           passesGuard ==
             IF Mutant = "drop_stale_validate_guard" THEN TRUE
             ELSE IF Mutant = "drop_generation_guard" THEN instMatch
             ELSE genMatch /\ instMatch
           cleared == [s EXCEPT !.bgActive = FALSE, !.bgInst = "none", !.bgGen = 0]
       IN IF ~passesGuard
          THEN s' = cleared
          ELSE LET hitNewer == s.stored # "none" /\ s.stored # s.bgInst
                   revokedState == MarkRevokedAndClear(cleared, s.bgInst, deleteOk)
                   updated == [revokedState EXCEPT
                     !.notice = "warning",
                     !.revokedOnServer = @ \cup {s.bgInst},
                     !.revokedNewer = @ \/ hitNewer]
               IN s' = ScheduleNextCheck(ReconcileGate(updated))

\* validate(silentOnNetworkError: true) resumes with a network error, LicenseManager.swift.
FinishBgValidateNetworkError ==
  /\ s.bgActive
  /\ s' = [s EXCEPT !.bgActive = FALSE, !.bgInst = "none", !.bgGen = 0]

\* activate(key:), LicenseManager.swift.
Activate ==
  /\ s.opGen < MaxGen
  /\ \E target \in Instances, saveOk \in BOOLEAN :
       LET hitCache == s.pendingCache = target
           burnedDouble == hitCache /\ Mutant = "skip_pending_cache"
           bumped == [s EXCEPT !.opGen = @ + 1, !.doubleSeatBurned = @ \/ burnedDouble]
       IN IF saveOk
          THEN LET saved == [bumped EXCEPT
                   !.stored = target,
                   !.lease = "fresh",
                   !.pendingCache = "none",
                   !.revoked = "none",
                   !.cleanupPending = FALSE,
                   !.revokedOnServer = @ \ {target},
                   !.notice = "none"]
               IN s' = ScheduleNextCheck(ReconcileGate(saved))
          ELSE s' = [bumped EXCEPT !.pendingCache = target, !.notice = "error"]

\* deactivate(), LicenseManager.swift.
Deactivate ==
  /\ s.stored # "none"
  /\ s.opGen < MaxGen
  /\ \E deleteOk \in BOOLEAN :
       LET bumped == [s EXCEPT !.opGen = @ + 1]
           afterClear == MarkRevokedAndClear(bumped, s.stored, deleteOk)
           withNotice == [afterClear EXCEPT
             !.revokedOnServer = @ \cup {s.stored},
             !.notice = IF deleteOk THEN "info" ELSE "error"]
       IN s' = ScheduleNextCheck(ReconcileGate(withNotice))

\* retryCleanup(), LicenseManager.swift.
RetryCleanup ==
  /\ s.cleanupPending
  /\ s.opGen < MaxGen
  /\ \E deleteOk \in BOOLEAN :
       LET bumped == [s EXCEPT !.opGen = @ + 1] IN
       IF deleteOk
       THEN LET cleared == [bumped EXCEPT
                !.stored = "none",
                !.lease = "fresh",
                !.revoked = "none",
                !.cleanupPending = FALSE,
                !.notice = "none"]
            IN s' = ScheduleNextCheck(ReconcileGate(cleared))
       ELSE s' = [bumped EXCEPT !.notice = "error"]

\* Wall-clock 14-day expiry or NSSystemClockDidChange backdate/restore.
ClockChanges ==
  /\ s.stored # "none"
  /\ \E nextLease \in LeaseStates :
       /\ nextLease # s.lease
       /\ s' = [s EXCEPT !.lease = nextLease, !.reconciled = FALSE]

\* checkLease(), LicenseManager.swift.
CheckLease ==
  /\ ~s.reconciled
  /\ IF Mutant = "skip_reconcile_on_clock"
     THEN s' = [s EXCEPT !.reconciled = TRUE]
     ELSE s' = ScheduleNextCheck(ReconcileGate(s))

\* App relaunch -> LicenseManager.init(...), LicenseManager.swift.
Relaunch ==
  /\ \E deleteOk \in BOOLEAN :
       LET next == InitFromDisk(s.stored, s.lease, s.revoked, deleteOk, s.revokedOnServer) IN
       s' = [next EXCEPT
         !.resurrectedStale = s.resurrectedStale,
         !.revokedNewer = s.revokedNewer,
         !.doubleSeatBurned = s.doubleSeatBurned,
         !.swallowedSilentSaveErr = s.swallowedSilentSaveErr]

Next ==
  StartBgValidate
  \/ FinishBgValidateValid
  \/ FinishBgValidateInvalid
  \/ FinishBgValidateNetworkError
  \/ Activate
  \/ Deactivate
  \/ RetryCleanup
  \/ ClockChanges
  \/ CheckLease
  \/ Relaunch

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Rules.                                                                   *)
(***************************************************************************)

\* A stale background validation never resurrects a deactivated, superseded, or revoked-pending-cleanup license.
StaleValidationNeverResurrects == ~s.resurrectedStale

\* A stale background validation never revokes a newly activated license.
StaleValidationNeverRevokesNewer == ~s.revokedNewer

\* A revoked or deactivated license is never allowed by the gate, even after Keychain delete failure and relaunch.
RevokedLicenseNeverAllowed ==
  (s.stored # "none" /\ s.stored \in s.revokedOnServer) => s.gate = "blocked"

\* Retrying activate for a key whose activation succeeded on Kelviq but failed local save never burns a second seat.
PendingCachePreventsDoubleSeat == ~s.doubleSeatBurned

\* Silent background validation never swallows a local storage write failure.
SilentValidationSurfacesStorageError == ~s.swallowedSilentSaveErr

\* Whenever reconciled, gateState agrees with effective blocking state (including expired and backdated leases).
GateMatchesEffectiveBlockWhenReconciled ==
  s.reconciled => (s.gate = "blocked") = EffectiveBlocked(s)

\* Once reconciled into a blocked gate, no lease refresh timer remains armed.
BlockedGateHasNoLeaseTimer ==
  (s.reconciled /\ s.gate = "blocked") => s.timer = "none"

\* While an allowed license is due for refresh, scheduling keeps retrying every refresh interval
\* instead of jumping straight to the 14-day offline deadline.
\* (Models the state-machine retry mode; exact 12h/14d timestamp arithmetic is verified in LicenseManagerTests.)
DueLeaseSchedulesRefreshRetry ==
  (s.reconciled /\ s.gate = "allowed" /\ s.lease = "due") => s.timer = "refresh"
=============================================================================
