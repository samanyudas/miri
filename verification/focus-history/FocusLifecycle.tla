---------------------------- MODULE FocusLifecycle ----------------------------
(***************************************************************************)
(* Implicit focus, VisitHistory, ApplicationHidden, and floating-survivor   *)
(* invariants in Paneru                                                     *)
(* (`vendor/paneru/crates/paneru-engine/src/ecs/focus.rs` and               *)
(* `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`).               *)
(*                                                                          *)
(* Each action corresponds to one ECS system/trigger step or user/OS event. *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANT Mutant  \* "none" models the fixed code; negative mutants revert individual fixes.

Mutants == {
  "none",
  "stale_stepping",
  "per_entity_hide",
  "no_floating_survivor",
  "forget_keeps_intermediate_stepping",
  "non_step_keeps_stepping"
}
ASSUME Mutant \in Mutants

Windows == {"w1", "w2", "w3"}
\* App 1 owns w1 and w2 (multi-window app); App 2 owns w3.
AppOf(w) == IF w \in {"w1", "w2"} THEN "app1" ELSE "app2"
MaxVisits == 4

VARIABLE s
vars == <<s>>

Init ==
  \E w3Float \in BOOLEAN :
    s = [
      alive |-> Windows,
      \* "tiled", "floating", "hidden"
      kind |-> [w \in Windows |-> IF w = "w3" /\ w3Float THEN "floating" ELSE "tiled"],
      focused |-> "w1",
      \* VisitHistory (focus.rs:99-110)
      visits |-> <<"w1">>,
      cursor |-> 1,
      stepping |-> {},
      batchSuppressed |-> {},
      \* Same-frame WindowFocused(d) waiting for UpdateSet::Focus after PreUpdate FocusBack
      pendingBatchFocus |-> "none",
      \* Active FocusBack step awaiting confirmation or supersession
      pendingStepTarget |-> "none",
      \* Sequential per-entity hide queue under `per_entity_hide`
      hideQueue |-> <<>>,
      \* Ghost variables recording invariant violations
      clickSwallowed |-> FALSE,
      batchOverwroteBack |-> FALSE,
      hiddenAppRaised |-> FALSE,
      closedLeftFocusEmpty |-> FALSE
    ]

VisibleTiled(t) == {w \in t.alive : t.kind[w] = "tiled"}
VisibleFloating(t) == {w \in t.alive : t.kind[w] = "floating"}
Visible(t) == VisibleTiled(t) \cup VisibleFloating(t)

\* VisitHistory::visit (focus.rs:114-133)
Visit(t, w) ==
  IF Len(t.visits) > 0 /\ t.visits[t.cursor] = w
  THEN [t EXCEPT !.stepping = {}]
  ELSE IF w \in t.stepping
  THEN [t EXCEPT !.clickSwallowed = TRUE]
  ELSE IF w \in t.batchSuppressed
  THEN [t EXCEPT !.batchSuppressed = @ \ {w}]
  ELSE LET prefix == SubSeq(t.visits, 1, t.cursor)
           appended == Append(prefix, w)
           capped == IF Len(appended) > MaxVisits THEN Tail(appended) ELSE appended
       IN [t EXCEPT !.stepping = {}, !.batchSuppressed = {}, !.visits = capped, !.cursor = Len(capped)]

\* VisitHistory::forget (focus.rs:193-208): removes `w`, collapses consecutive duplicates,
\* and keeps `cursor` at the filtered prefix length through the old cursor (never jumping forward).
RECURSIVE FilterForget(_, _, _)
FilterForget(seq, w, acc) ==
  IF seq = <<>> THEN acc
  ELSE LET h == Head(seq) IN
       IF h = w \/ (Len(acc) > 0 /\ acc[Len(acc)] = h)
       THEN FilterForget(Tail(seq), w, acc)
       ELSE FilterForget(Tail(seq), w, Append(acc, h))

Forget(t, w) ==
  LET kept == FilterForget(t.visits, w, <<>>)
      keptPrefix == IF t.cursor = 0 THEN <<>> ELSE FilterForget(SubSeq(t.visits, 1, t.cursor), w, <<>>)
      newCursor == IF kept = <<>> THEN 0
                   ELSE IF Len(keptPrefix) > 0 THEN Len(keptPrefix) ELSE 1
      forgettingCursor == Len(t.visits) > 0 /\ t.cursor > 0 /\ t.visits[t.cursor] = w
      newStepping ==
        IF forgettingCursor /\ Mutant # "forget_keeps_intermediate_stepping"
        THEN {}
        ELSE t.stepping \ {w}
  IN [t EXCEPT !.visits = kept, !.cursor = newCursor, !.stepping = newStepping, !.batchSuppressed = @ \ {w}]

\* 1. User clicks a visible window w in a later frame (normal WindowFocused + VisitHistory::visit).
UserClick(w) ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.pendingStepTarget = "none"
  /\ w \in Visible(s)
  /\ w # s.focused
  /\ LET t == [s EXCEPT !.focused = w] IN
     s' = Visit(t, w)

\* 1b. User taps FocusBack (possibly multiple times before the OS confirms).
\*     `stepping` accumulates each window stepped away from until the final
\*     target confirms, is forgotten, fails verification, or is superseded.
StepBack ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.cursor > 1
  /\ LET leaving == s.visits[s.cursor]
         target == s.visits[s.cursor - 1]
     IN s' = [s EXCEPT
          !.cursor = @ - 1,
          !.stepping = @ \cup {leaving},
          !.pendingStepTarget = target
        ]

\* 1c. The OS confirms the FocusBack target: Visit(target) sees visits[cursor] = target and clears stepping.
StepBackConfirm ==
  /\ s.pendingStepTarget # "none"
  /\ s.pendingStepTarget \in Visible(s)
  /\ LET target == s.pendingStepTarget
         t == [s EXCEPT !.focused = target, !.pendingStepTarget = "none"]
     IN s' = Visit(t, target)

\* 1d. A non-step command (FocusId(focused)) or VerifyFocus rejection supersedes an in-flight FocusBack.
\*     Fixed code clears `stepping`; `non_step_keeps_stepping` leaves stale entries behind.
StepBackSuperseded ==
  /\ s.pendingStepTarget # "none"
  /\ s' = [s EXCEPT
       !.pendingStepTarget = "none",
       !.stepping = IF Mutant = "non_step_keeps_stepping" THEN @ ELSE {}
     ]

\* 1e. The active FocusBack target closes while the step is in flight.
CloseStepTarget ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.pendingStepTarget # "none"
  /\ s.pendingStepTarget \in s.alive
  /\ LET w == s.pendingStepTarget
         afterRemove == Forget([s EXCEPT !.alive = @ \ {w}, !.pendingStepTarget = "none"], w)
         tiled == VisibleTiled(afterRemove)
         floats == VisibleFloating(afterRemove)
         nextFocused ==
           IF s.focused # w THEN s.focused
           ELSE IF tiled # {} THEN CHOOSE x \in tiled : TRUE
           ELSE IF floats # {} /\ Mutant # "no_floating_survivor" THEN CHOOSE x \in floats : TRUE
           ELSE "none"
     IN s' = [afterRemove EXCEPT !.focused = nextFocused]

\* 2a. Same-frame batch in PreUpdate: WindowFocused(d) + Operation::FocusBack
\*     (commands.rs:390-444, focus.rs:162-179).
\*     `d` is inserted into `batchSuppressed` (cleared at frame end in Bookkeeping)
\*     so the pending same-frame WindowFocused(d) notification does not overwrite Back.
\*     Under `stale_stepping`, `d` is inserted into `stepping` instead.
SameFrameFocusAndBack(d) ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.pendingStepTarget = "none"
  /\ s.focused # "none"
  /\ d \in Visible(s)
  /\ d # s.focused
  /\ LET recorded == Visit(s, d)
         steppedBack == [recorded EXCEPT !.cursor = IF recorded.cursor > 1 THEN recorded.cursor - 1 ELSE 1]
     IN IF Mutant = "stale_stepping"
        THEN s' = [steppedBack EXCEPT !.stepping = {d}, !.pendingBatchFocus = d]
        ELSE s' = [steppedBack EXCEPT !.stepping = {}, !.batchSuppressed = {d}, !.pendingBatchFocus = d]

\* 2b. Same-frame WindowFocused(d) arrives in UpdateSet::Focus (triggers.rs:1052, focus.rs:521).
\*     Paneru gives `d` the FocusedMarker, while `batchSuppressed` suppresses only the
\*     history visit so it does not overwrite Back, and clears once consumed.
DeliverPendingBatchFocus ==
  /\ s.pendingBatchFocus # "none"
  /\ LET d == s.pendingBatchFocus
         focusedD == [s EXCEPT !.focused = d] IN
     IF Mutant = "stale_stepping"
     THEN IF d \in s.stepping
          THEN s' = [focusedD EXCEPT !.pendingBatchFocus = "none"]
          ELSE s' = [Visit(focusedD, d) EXCEPT !.pendingBatchFocus = "none", !.batchOverwroteBack = TRUE]
     ELSE IF d \in s.batchSuppressed
          THEN s' = [focusedD EXCEPT !.pendingBatchFocus = "none", !.batchSuppressed = @ \ {d}]
          ELSE s' = [Visit(focusedD, d) EXCEPT !.pendingBatchFocus = "none", !.batchOverwroteBack = TRUE]

\* 2c. Same-frame WindowFocused(d) is dropped in UpdateSet::Focus because C is already frontmost.
\*     Bookkeeping clears `batchSuppressed` at frame end so a later genuine UserClick(d) is
\*     not swallowed; `stale_stepping` leaves `d` in `stepping`.
DropPendingBatchFocus ==
  /\ s.pendingBatchFocus # "none"
  /\ IF Mutant = "stale_stepping"
     THEN s' = [s EXCEPT !.pendingBatchFocus = "none"]
     ELSE s' = [s EXCEPT !.pendingBatchFocus = "none", !.batchSuppressed = {}]

\* 3. ApplicationHidden for app1 (which owns w1 and w2) (triggers.rs:1231-1394).
\*    `dispatch_application_messages` excludes all windows of the hiding app atomically
\*    before choosing a focus survivor. Under `per_entity_hide`, per-entity observers run
\*    sequentially while w2 is still tiled!
AppHideStart ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.pendingStepTarget = "none"
  /\ "w1" \in VisibleTiled(s)
  /\ "w2" \in VisibleTiled(s)
  /\ IF Mutant = "per_entity_hide"
     THEN s' = [s EXCEPT !.hideQueue = <<"w1", "w2">>]
     ELSE LET hiddenAll == [s EXCEPT !.kind["w1"] = "hidden", !.kind["w2"] = "hidden"]
              needHandoff == ~(s.focused \in Visible(hiddenAll))
              tiled == VisibleTiled(hiddenAll)
              floats == VisibleFloating(hiddenAll)
              survivor == IF ~needHandoff THEN s.focused
                          ELSE IF tiled # {} THEN CHOOSE x \in tiled : TRUE
                          ELSE IF floats # {} /\ Mutant # "no_floating_survivor" THEN CHOOSE x \in floats : TRUE
                          ELSE "none"
          IN s' = [hiddenAll EXCEPT !.focused = survivor]

\* Process one queued entity from ApplicationHidden (only reachable under `per_entity_hide`).
AppHideStep ==
  /\ s.hideQueue # <<>>
  /\ LET w == Head(s.hideQueue)
         rest == Tail(s.hideQueue)
         hidden == [s EXCEPT !.kind[w] = "hidden", !.hideQueue = rest]
     IN IF s.focused = w
        THEN LET tiledSurvivors == VisibleTiled(hidden)
             IN IF tiledSurvivors # {}
                THEN LET pick == CHOOSE x \in tiledSurvivors : TRUE IN
                     s' = [hidden EXCEPT !.focused = pick,
                                         !.hiddenAppRaised = @ \/ (AppOf(pick) = AppOf(w))]
                ELSE s' = [hidden EXCEPT !.focused = "none"]
        ELSE s' = hidden

\* 4. Close the focused tiled window (triggers.rs:1972-2363).
\*    Falls back to visible floating survivors when no tiled window remains;
\*    `no_floating_survivor` ignores visible floating windows and leaves focus empty.
CloseFocused ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.pendingStepTarget = "none"
  /\ s.focused \in VisibleTiled(s)
  /\ LET w == s.focused
         afterRemove == Forget([s EXCEPT !.alive = @ \ {w}], w)
         tiled == VisibleTiled(afterRemove)
         floats == VisibleFloating(afterRemove)
         nextFocused ==
           IF tiled # {} THEN CHOOSE x \in tiled : TRUE
           ELSE IF floats # {} /\ Mutant # "no_floating_survivor" THEN CHOOSE x \in floats : TRUE
           ELSE "none"
         leftEmpty == nextFocused = "none" /\ (tiled # {} \/ floats # {})
     IN s' = [afterRemove EXCEPT
          !.focused = nextFocused,
          !.closedLeftFocusEmpty = @ \/ leftEmpty]

Next ==
  \/ (\E w \in Windows : UserClick(w))
  \/ StepBack
  \/ StepBackConfirm
  \/ StepBackSuperseded
  \/ CloseStepTarget
  \/ (\E d \in Windows : SameFrameFocusAndBack(d))
  \/ DeliverPendingBatchFocus
  \/ DropPendingBatchFocus
  \/ AppHideStart
  \/ AppHideStep
  \/ CloseFocused

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Invariants                                                               *)
(***************************************************************************)

\* A focused window must always be live and visible (never hidden).
FocusSingletonValid ==
  s.focused = "none" \/ (s.focused \in s.alive /\ s.kind[s.focused] # "hidden")

\* VisitHistory has no consecutive duplicates and cursor stays in bounds.
VisitHistoryWellFormed ==
  /\ (s.visits = <<>> => s.cursor = 0)
  /\ (s.visits # <<>> => s.cursor \in 1..Len(s.visits))
  /\ \A i \in 1..Len(s.visits) : i < Len(s.visits) => s.visits[i] # s.visits[i + 1]

\* Same-frame WindowFocused(d) after FocusBack never overwrites Back.
BatchNotificationSuppressed == ~s.batchOverwroteBack

\* A genuine user click on a visible window in a later frame is never swallowed by stale `stepping`.
SteppingNeverSwallowsClick == ~s.clickSwallowed

\* Hiding a multi-window app never raises/focuses another window of that same hiding app.
HiddenAppNeverReactivated == ~s.hiddenAppRaised

\* Closing the last tiled window while a floating window is visible focuses a visible survivor.
CloseFocusesVisibleSurvivor == ~s.closedLeftFocusEmpty
=============================================================================
