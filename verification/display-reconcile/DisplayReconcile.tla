--------------------------- MODULE DisplayReconcile ---------------------------
(***************************************************************************)
(* Multi-display reconciliation, Space migration settling, and DisplayHomes *)
(* invariants in Paneru                                                    *)
(* (`vendor/paneru/crates/paneru-engine/src/ecs/display.rs` and            *)
(* `vendor/paneru/crates/paneru-engine/src/ecs/display_homes.rs`).         *)
(*                                                                         *)
(* Models:                                                                 *)
(*  - `DisplayReconcileState` (`pending`, `verify_again`, `retries_left`)  *)
(*  - `is_settling()` deferral of tiled frame notifications (#656)         *)
(*  - Burst-start `DisplayHomes::freeze` preserving `present_at_freeze`    *)
(*  - Two-pass settle (`Pass::First`, `Pass::Final`), absent-home retention*)
(*  - `portable_display_transfer` gated to `Pass::Final` and new displays  *)
(*  - `DisplayLayoutPolicy::Rules` gated to `Pass::Final`                  *)
(*  - Incomplete OS display-list retries before applying                   *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" models the fixed code; negative mutants revert individual fixes.

Mutants == {
  "none",
  "refreeze_on_burst_restart",
  "process_frames_while_settling",
  "drop_absent_home_on_final",
  "transfer_on_first_pass",
  "rules_on_first_pass",
  "apply_incomplete_immediately",
  "no_reset_retries_on_final"
}
ASSUME Mutant \in Mutants

Displays == {"D1", "D2", "D3"}
MaxRetries == 2

VARIABLE s
vars == <<s>>

IsSettling(t) == t.pending /\ t.verifyAgain

Init ==
  \E policy \in {"restore", "rules"}, portable \in BOOLEAN :
    s = [
      policy |-> policy,
      portable |-> portable,
      \* D1 is built-in (always connected); D2 is the initial external monitor.
      present |-> {"D1", "D2"},
      pending |-> FALSE,
      verifyAgain |-> FALSE,
      retriesLeft |-> 0,
      incompleteRetriesThisPass |-> 0,
      burstsLeft |-> 2,
      \* DisplayHomes state for D2's remembered layout and burst-start display set.
      presentAtFreeze |-> {},
      homeD2 |-> "none",      \* "none", "waiting", "returning", "restored", "transferred"
      \* Ghost flags recording invariant violations.
      freezeOverwritten |-> FALSE,
      frameProcessedWhileSettling |-> FALSE,
      absentHomeDropped |-> FALSE,
      badTransfer |-> FALSE,
      rulesOnFirstPass |-> FALSE,
      appliedIncompleteEarly |-> FALSE
    ]

\* OS topology changes: D2 disconnects, D2 reconnects, or replacement D3 connects/disconnects.
TopologyChange(nextPresent) ==
  /\ nextPresent \in {{"D1"}, {"D1", "D2"}, {"D1", "D3"}, {"D1", "D2", "D3"}}
  /\ nextPresent # s.present
  /\ s.burstsLeft > 0
  /\ s' = [s EXCEPT !.present = nextPresent]

\* `reconcile_displays` receives a CoreGraphics display/wake event and calls `state.restart()`.
\* When `pending` is FALSE, `DisplayHomes::freeze` captures `present_at_freeze` and remembers D2.
\* Later events in the same burst only reset the settle timer without overwriting `present_at_freeze`.
DisplayEventArrives ==
  /\ s.burstsLeft > 0
  /\ LET firstInBurst == ~s.pending
         doFreeze == (firstInBurst \/ Mutant = "refreeze_on_burst_restart") /\ s.policy = "restore"
         newPresentAtFreeze ==
           IF doFreeze
           THEN s.present
           ELSE s.presentAtFreeze
         overwroteFreeze ==
           ~firstInBurst /\ s.presentAtFreeze # {} /\ newPresentAtFreeze # s.presentAtFreeze
         newHomeD2 ==
           IF doFreeze /\ s.homeD2 \in {"none", "restored"} /\ "D2" \in s.present
           THEN "waiting"
           ELSE s.homeD2
     IN s' = [s EXCEPT
          !.pending = TRUE,
          !.verifyAgain = TRUE,
          !.retriesLeft = MaxRetries,
          !.incompleteRetriesThisPass = 0,
          !.burstsLeft = @ - 1,
          !.presentAtFreeze = newPresentAtFreeze,
          !.homeD2 = newHomeD2,
          !.freezeOverwritten = @ \/ overwroteFreeze
        ]

\* A tiled window frame echo arrives from macOS AX during a display rescale (#656).
\* `window_frame_update` defers tiled frame echoes while `DisplayReconcileState::is_settling()`.
TiledFrameEchoArrives ==
  /\ s.pending
  /\ LET processed == ~IsSettling(s) \/ Mutant = "process_frames_while_settling" IN
     s' = [s EXCEPT !.frameProcessedWhileSettling = @ \/ (processed /\ IsSettling(s))]

\* Settle/retry timer fires, but macOS returns an empty or incomplete display list.
\* `reconcile_displays` retries `MaxRetries` times per pass before applying, and resets
\* `retries_left` when scheduling `Pass::Final`.
TimerFiresIncomplete ==
  /\ s.pending
  /\ IF s.retriesLeft > 0 /\ Mutant # "apply_incomplete_immediately"
     THEN s' = [s EXCEPT !.retriesLeft = @ - 1, !.incompleteRetriesThisPass = @ + 1]
     ELSE LET nextPending == s.verifyAgain
              nextRetries ==
                IF nextPending /\ Mutant # "no_reset_retries_on_final"
                THEN MaxRetries
                ELSE s.retriesLeft
          IN s' = [s EXCEPT
               !.pending = nextPending,
               !.verifyAgain = FALSE,
               !.retriesLeft = nextRetries,
               !.incompleteRetriesThisPass = 0,
               !.appliedIncompleteEarly = @ \/ (s.incompleteRetriesThisPass < MaxRetries)
             ]

\* Settle/verify timer fires with a complete OS display scan: applies `Pass::First` or `Pass::Final`.
TimerFiresComplete ==
  /\ s.pending
  /\ LET pass == IF s.verifyAgain THEN "first" ELSE "final"
         d2Present == "D2" \in s.present
         \* D3 is eligible for portable transfer only when present now and NOT present at burst freeze.
         d3Eligible == "D3" \in s.present /\ "D3" \notin s.presentAtFreeze
         allowTransfer ==
           s.policy = "restore" /\ s.portable /\ ~d2Present
           /\ s.homeD2 \in {"waiting", "returning"}
           /\ (pass = "final" \/ Mutant = "transfer_on_first_pass")
         transferTarget ==
           IF allowTransfer /\ d3Eligible THEN "D3"
           ELSE IF allowTransfer /\ Mutant = "transfer_on_first_pass" /\ "D1" \in s.present THEN "D1"
           ELSE "none"
         didTransfer == transferTarget # "none"
         invalidTransfer ==
           didTransfer /\ (pass = "first" \/ transferTarget \in s.presentAtFreeze)
         nextHomeD2 ==
           IF s.policy # "restore" THEN "none"
           ELSE IF s.homeD2 \in {"none", "restored", "transferred"} THEN s.homeD2
           ELSE IF d2Present THEN IF pass = "final" THEN "restored" ELSE s.homeD2
           ELSE IF didTransfer THEN "transferred"
           ELSE IF pass = "final" THEN
             IF Mutant = "drop_absent_home_on_final" THEN "none" ELSE "returning"
           ELSE s.homeD2
         droppedAbsent ==
           s.policy = "restore" /\ ~d2Present /\ ~didTransfer /\ pass = "final"
           /\ s.homeD2 \in {"waiting", "returning"} /\ nextHomeD2 = "none"
         didRunRules ==
           s.policy = "rules" /\ (pass = "final" \/ Mutant = "rules_on_first_pass")
         ranRulesOnFirst ==
           didRunRules /\ pass = "first"
         nextPresentAtFreeze == IF pass = "final" THEN {} ELSE s.presentAtFreeze
         nextRetries ==
           IF pass = "first" /\ Mutant # "no_reset_retries_on_final"
           THEN MaxRetries
           ELSE s.retriesLeft
     IN s' = [s EXCEPT
          !.pending = (pass = "first"),
          !.verifyAgain = FALSE,
          !.retriesLeft = nextRetries,
          !.incompleteRetriesThisPass = 0,
          !.presentAtFreeze = nextPresentAtFreeze,
          !.homeD2 = nextHomeD2,
          !.absentHomeDropped = @ \/ droppedAbsent,
          !.badTransfer = @ \/ invalidTransfer,
          !.rulesOnFirstPass = @ \/ ranRulesOnFirst
        ]

Next ==
  \/ (\E p \in {{"D1"}, {"D1", "D2"}, {"D1", "D3"}, {"D1", "D2", "D3"}} : TopologyChange(p))
  \/ DisplayEventArrives
  \/ TiledFrameEchoArrives
  \/ TimerFiresIncomplete
  \/ TimerFiresComplete

Fairness == WF_vars(TimerFiresComplete \/ TimerFiresIncomplete)
Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* Invariants & Liveness                                                    *)
(***************************************************************************)

\* Tiled frame notifications are deferred while `is_settling()` is true (#656).
SettlingDefersTiledFrames == ~s.frameProcessedWhileSettling

\* Later events in an active burst never overwrite `present_at_freeze`.
BurstPreservesInitialFreeze == ~s.freezeOverwritten

\* A home whose display is absent at `Pass::Final` (and not transferred) stays retained.
AbsentHomeSurvivesFinalPass == ~s.absentHomeDropped

\* Portable display transfer runs only on `Pass::Final` and only targets newly arrived displays.
TransferOnlyOnFinalPass == ~s.badTransfer

\* `DisplayLayoutPolicy::Rules` runs only on `Pass::Final`, never on `Pass::First`.
RulesOnlyOnFinalPass == ~s.rulesOnFirstPass

\* Incomplete OS display scans retry while `retries_left > 0` before applying.
IncompleteScanNeverAppliesBeforeRetriesExhausted == ~s.appliedIncompleteEarly

\* Every finite display burst eventually settles back to idle (`~pending`).
ReconcileEventuallyQuiescent == s.pending ~> ~s.pending
=============================================================================
