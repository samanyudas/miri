---------------------------- MODULE FocusLifecycle ----------------------------
(***************************************************************************)
(* Implicit focus, VisitHistory, ApplicationHidden, and floating-survivor   *)
(* invariants in Paneru (`vendor/paneru/src/ecs/focus.rs` and               *)
(* `vendor/paneru/src/ecs/triggers.rs`).                                    *)
(*                                                                          *)
(* Each action corresponds to one ECS system/trigger step or user/OS event. *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANT Mutant  \* "none" models current code; "fix_all" models the invariant fixes.

Mutants == {"none", "fix_all"}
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
      \* VisitHistory (focus.rs:99-105)
      visits |-> <<"w1">>,
      cursor |-> 1,
      stepping |-> {},
      \* Same-frame WindowFocused(d) waiting for UpdateSet::Focus after PreUpdate FocusBack
      pendingBatchFocus |-> "none",
      \* Sequential per-entity hide queue from ApplicationHidden (triggers.rs:1145-1153)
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

\* VisitHistory::visit (focus.rs:109-124)
Visit(t, w) ==
  IF Len(t.visits) > 0 /\ t.visits[t.cursor] = w
  THEN [t EXCEPT !.stepping = {}]
  ELSE IF w \in t.stepping
  THEN [t EXCEPT !.clickSwallowed = TRUE]
  ELSE LET prefix == SubSeq(t.visits, 1, t.cursor)
           appended == Append(prefix, w)
           capped == IF Len(appended) > MaxVisits THEN Tail(appended) ELSE appended
       IN [t EXCEPT !.stepping = {}, !.visits = capped, !.cursor = Len(capped)]

\* VisitHistory::forget (focus.rs:174-188): removes `w`, collapses consecutive duplicates,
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
  IN [t EXCEPT !.visits = kept, !.cursor = newCursor, !.stepping = @ \ {w}]

\* 1. User clicks a visible window w in a later frame (normal WindowFocused + VisitHistory::visit).
UserClick(w) ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ w \in Visible(s)
  /\ w # s.focused
  /\ LET t == [s EXCEPT !.focused = w] IN
     s' = Visit(t, w)

\* 2a. Same-frame batch in PreUpdate: WindowFocused(d) + Operation::FocusBack
\*     (commands.rs:390-444, focus.rs:153-169).
\*     `d` is inserted into `stepping` so the pending same-frame WindowFocused(d) notification
\*     in UpdateSet::Focus does not overwrite Back.
SameFrameFocusAndBack(d) ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.focused # "none"
  /\ d \in Visible(s)
  /\ d # s.focused
  /\ LET recorded == Visit(s, d)
         steppedBack == [recorded EXCEPT !.cursor = IF recorded.cursor > 1 THEN recorded.cursor - 1 ELSE 1]
     IN s' = [steppedBack EXCEPT !.stepping = {d}, !.pendingBatchFocus = d]

\* 2b. Same-frame WindowFocused(d) arrives in UpdateSet::Focus (triggers.rs:953, focus.rs:507).
\*     Paneru gives `d` the FocusedMarker, while `stepping` suppresses only the history visit so
\*     it does not overwrite Back. Under `fix_all`, batch suppression clears once consumed.
DeliverPendingBatchFocus ==
  /\ s.pendingBatchFocus # "none"
  /\ LET d == s.pendingBatchFocus
         focusedD == [s EXCEPT !.focused = d] IN
     IF d \in s.stepping
     THEN s' = [focusedD EXCEPT
            !.pendingBatchFocus = "none",
            !.stepping = IF Mutant = "fix_all" THEN @ \ {d} ELSE @]
     ELSE s' = [Visit(focusedD, d) EXCEPT
            !.pendingBatchFocus = "none",
            !.batchOverwroteBack = TRUE]

\* 2c. Same-frame WindowFocused(d) is dropped in UpdateSet::Focus because C is already frontmost.
\*     Current code leaves `d` in `stepping` into future frames; `fix_all` clears batch-only
\*     suppression at frame end so a later genuine UserClick(d) is not swallowed.
DropPendingBatchFocus ==
  /\ s.pendingBatchFocus # "none"
  /\ LET d == s.pendingBatchFocus IN
     s' = [s EXCEPT
       !.pendingBatchFocus = "none",
       !.stepping = IF Mutant = "fix_all" THEN @ \ {d} ELSE @]

\* 3. ApplicationHidden for app1 (which owns w1 and w2) (triggers.rs:1138-1154).
\*    Current code queues per-entity `try_insert(Unmanaged::Hidden)` so Bevy observers
\*    run one window at a time; when w1's observer runs, w2 is still tiled!
AppHideStart ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ "w1" \in VisibleTiled(s)
  /\ "w2" \in VisibleTiled(s)
  /\ IF Mutant = "fix_all"
     \* Fix: mark all windows of app1 hidden atomically before choosing a focus survivor.
     THEN LET hiddenAll == [s EXCEPT !.kind["w1"] = "hidden", !.kind["w2"] = "hidden"]
              survivor == IF "w3" \in Visible(hiddenAll) THEN "w3" ELSE "none"
          IN s' = [hiddenAll EXCEPT !.focused = survivor]
     ELSE s' = [s EXCEPT !.hideQueue = <<"w1", "w2">>]

\* Process one queued entity from ApplicationHidden (triggers.rs:1351-1395).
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

\* 4. Close the focused tiled window (triggers.rs:1907-2004).
\*    Current code only checks remaining tiled windows and ignores visible floating windows.
CloseFocused ==
  /\ s.hideQueue = <<>>
  /\ s.pendingBatchFocus = "none"
  /\ s.focused \in VisibleTiled(s)
  /\ LET w == s.focused
         afterRemove == Forget([s EXCEPT !.alive = @ \ {w}], w)
         tiled == VisibleTiled(afterRemove)
         floats == VisibleFloating(afterRemove)
     IN IF tiled # {}
        THEN LET pick == CHOOSE x \in tiled : TRUE IN
             s' = [afterRemove EXCEPT !.focused = pick]
        ELSE IF floats # {}
        THEN IF Mutant = "fix_all"
             THEN LET pick == CHOOSE x \in floats : TRUE IN
                  s' = [afterRemove EXCEPT !.focused = pick]
             ELSE s' = [afterRemove EXCEPT !.focused = "none", !.closedLeftFocusEmpty = TRUE]
        ELSE s' = [afterRemove EXCEPT !.focused = "none"]

Next ==
  \/ (\E w \in Windows : UserClick(w))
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
