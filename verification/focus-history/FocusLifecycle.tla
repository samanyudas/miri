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
      \* Same-frame pending batch: WindowFocused arrived in PreUpdate alongside FocusBack
      pendingBatchFocus |-> "none",
      \* Sequential per-entity hide queue from ApplicationHidden (triggers.rs:1145-1153)
      hideQueue |-> <<>>,
      \* Ghost variables recording invariant violations
      clickSwallowed |-> FALSE,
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

\* VisitHistory::forget (focus.rs:174-188)
RECURSIVE FilterForget(_, _, _)
FilterForget(seq, w, acc) ==
  IF seq = <<>> THEN acc
  ELSE LET h == Head(seq) IN
       IF h = w \/ (Len(acc) > 0 /\ acc[Len(acc)] = h)
       THEN FilterForget(Tail(seq), w, acc)
       ELSE FilterForget(Tail(seq), w, Append(acc, h))

Forget(t, w) ==
  LET kept == FilterForget(t.visits, w, <<>>)
      newCursor == IF kept = <<>> THEN 0
                   ELSE IF t.cursor > Len(kept) THEN Len(kept) ELSE t.cursor
  IN [t EXCEPT !.visits = kept, !.cursor = newCursor, !.stepping = @ \ {w}]

\* 1. User clicks a visible window w (normal WindowFocused + VisitHistory::visit).
UserClick(w) ==
  /\ s.hideQueue = <<>>
  /\ w \in Visible(s)
  /\ w # s.focused
  /\ LET t == [s EXCEPT !.focused = w] IN
     s' = Visit(t, w)

\* 2. Same-frame batch: WindowFocused(d) + Operation::FocusBack in one PreUpdate frame
\*    (commands.rs:390-444, focus.rs:153-169).
\*    Current code inserts `d` into `stepping` even when `target == focused`, and
\*    if `WindowFocused(d)` is dropped in UpdateSet::Focus, `d` stays in `stepping`.
SameFrameFocusAndBack(d) ==
  /\ s.hideQueue = <<>>
  /\ s.focused # "none"
  /\ d \in Visible(s)
  /\ d # s.focused
  /\ LET c == s.focused
         \* command_focus_window records d, then FocusBack steps cursor back to c.
         recorded == Visit(s, d)
         steppedBack == [recorded EXCEPT !.cursor = IF recorded.cursor > 1 THEN recorded.cursor - 1 ELSE 1]
         \* finish_step_batch(target=c, focused=Some(c), batch_visited=[d])
         afterBatch ==
           IF Mutant = "fix_all"
           \* Fix: clear `stepping` after the batch frame instead of leaking `d` across frames
           THEN [steppedBack EXCEPT !.stepping = {}]
           ELSE [steppedBack EXCEPT !.stepping = {d}]
     IN s' = afterBatch

\* 3. ApplicationHidden for app1 (which owns w1 and w2) (triggers.rs:1138-1154).
\*    Current code queues per-entity `try_insert(Unmanaged::Hidden)` so Bevy observers
\*    run one window at a time; when w1's observer runs, w2 is still tiled!
AppHideStart ==
  /\ s.hideQueue = <<>>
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
        THEN \* give_away_focus_for_departing only knows {w} is departing; picks another tiled window
             LET tiledSurvivors == VisibleTiled(hidden)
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

\* A genuine user click on a visible window is never silently swallowed by stale `stepping`.
SteppingNeverSwallowsClick == ~s.clickSwallowed

\* Hiding a multi-window app never raises/focuses another window of that same hiding app.
HiddenAppNeverReactivated == ~s.hiddenAppRaised

\* Closing the last tiled window while a floating window is visible focuses a visible survivor.
CloseFocusesVisibleSurvivor == ~s.closedLeftFocusEmpty
=============================================================================
