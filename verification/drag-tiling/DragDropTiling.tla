---------------------------- MODULE DragDropTiling ----------------------------
(***************************************************************************)
(* Drag/drop, DropUndo, EdgeScroll, and NativeResizeStart async echo        *)
(* invariants in Paneru (`vendor/paneru/src/ecs/drag.rs` and                *)
(* `vendor/paneru/src/ecs/drag/tiling.rs`).                                 *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANT Mutant  \* "none" models current code; "fix_all" models the invariant fixes.

Mutants == {"none", "fix_all"}
ASSUME Mutant \in Mutants

Windows == {"w1", "w2"}
MaxClock == 4
DropWindow == 2  \* TILED_DROP_WINDOW (abstract ticks)

VARIABLE s
vars == <<s>>

Init ==
  s = [
    clock |-> 0,
    \* DragState: "idle" or "dragging"
    drag |-> "idle",
    dragWin |-> "none",
    \* Whether w1 is still alive (can despawn concurrently with MouseUp)
    w1Alive |-> TRUE,
    \* Whether destination column w2 is currently maximized
    w2Maximized |-> TRUE,
    \* Strip scroll offset (0 = initial, 1 = shifted by drag_edge_scroll)
    stripPos |-> 0,
    \* DropUndo resource (drag.rs:670-680)
    hasUndo |-> FALSE,
    undoWin |-> "none",
    undoUntil |-> 0,
    undoOriginPos |-> 0,
    \* NativeResizeStart on w1 (drag/tiling.rs:241-271)
    \* phase: "none", "observing", "holding", "settled"
    nrsPhase |-> "none",
    snapCandidate |-> FALSE,
    \* Ghost flags for invariant violations
    undoCorruptedActiveDrag |-> FALSE,
    undoOriginMismatch |-> FALSE,
    snapCandidateLostToJitter |-> FALSE,
    deadDropUnmaximized |-> FALSE
  ]

\* Start dragging a live window (drag.rs:701-718).
\* Current code does NOT clear DropUndo when a second drag begins!
StartDrag(w) ==
  /\ s.drag = "idle"
  /\ (w = "w2" \/ s.w1Alive)
  /\ s' = [s EXCEPT
       !.drag = "dragging",
       !.dragWin = w,
       !.hasUndo = IF Mutant = "fix_all" THEN FALSE ELSE @]

\* Edge scroll shifts strip Position while dragging (drag.rs:1194).
\* Held window's PresentedOrigin stays at the pre-scroll offset!
DragEdgeScroll ==
  /\ s.drag = "dragging"
  /\ s.stripPos = 0
  /\ s' = [s EXCEPT !.stripPos = 1]

\* w1 despawns mid-drag in UpdateSet::Events before drag_events processes MouseUp.
DespawnW1MidDrag ==
  /\ s.drag = "dragging"
  /\ s.dragWin = "w1"
  /\ s.w1Alive
  /\ s' = [s EXCEPT !.w1Alive = FALSE]

\* MouseUp applies drop onto column w2 (drag.rs:2088-2095, 1958-1966).
\* Current code calls restore_joined_column (unmaximizing w2) BEFORE checking strip.contains(w1),
\* and undo_for records PresentedOrigin (0) without saving stripPos (0 vs 1).
DropMouseUp ==
  /\ s.drag = "dragging"
  /\ IF s.dragWin = "w1" /\ ~s.w1Alive
     THEN IF Mutant = "fix_all"
          THEN s' = [s EXCEPT !.drag = "idle", !.dragWin = "none"]
          ELSE s' = [s EXCEPT !.drag = "idle", !.dragWin = "none",
                              !.w2Maximized = FALSE, !.deadDropUnmaximized = TRUE]
     ELSE s' = [s EXCEPT
            !.drag = "idle",
            !.dragWin = "none",
            !.w2Maximized = FALSE,
            !.hasUndo = TRUE,
            !.undoWin = s.dragWin,
            !.undoUntil = IF s.clock + DropWindow <= MaxClock THEN s.clock + DropWindow ELSE MaxClock,
            \* Current code captures stale PresentedOrigin (0) without stripPos;
            \* fix captures the current stripPos so undo matches layout.
            !.undoOriginPos = IF Mutant = "fix_all" THEN s.stripPos ELSE 0]

\* Same-origin thirds snap arrives on w1 within TILED_DROP_WINDOW (drag/tiling.rs:679-684).
ThirdsSnapArrives ==
  /\ s.hasUndo
  /\ s.undoWin = "w1"
  /\ s.clock <= s.undoUntil
  /\ s.nrsPhase = "none"
  /\ s' = [s EXCEPT !.nrsPhase = "observing", !.snapCandidate = TRUE]

\* macOS half/quarter snap immediately enters Holding (drag/tiling.rs).
DirectTileSnapArrives ==
  /\ s.hasUndo
  /\ s.undoWin = "w1"
  /\ s.clock <= s.undoUntil
  /\ s.nrsPhase = "none"
  /\ s' = [s EXCEPT !.nrsPhase = "holding", !.snapCandidate = FALSE]

\* Advance clock by 1 tick.
Tick ==
  /\ s.clock < MaxClock
  /\ s' = [s EXCEPT !.clock = @ + 1]

\* 1px jitter arrives while Observing a thirds snap candidate AFTER TILED_DROP_WINDOW (drag/tiling.rs:846-856).
\* Current code recomputes `third_tile` using `dropped.snaps(now)` (which is FALSE past window)
\* and overwrites `snap_candidate = FALSE`!
JitterWhileObserving ==
  /\ s.nrsPhase = "observing"
  /\ s.snapCandidate
  /\ s.clock > s.undoUntil
  /\ IF Mutant = "fix_all"
     \* Fix: preserve snapCandidate = TRUE once set during Observing.
     THEN s' = s
     ELSE s' = [s EXCEPT !.snapCandidate = FALSE, !.snapCandidateLostToJitter = TRUE]

\* Observation completes -> promotes snapCandidate to Holding (drag/tiling.rs:836).
PromoteSnapCandidate ==
  /\ s.nrsPhase = "observing"
  /\ s.snapCandidate
  /\ s' = [s EXCEPT !.nrsPhase = "holding"]

\* undo_tiled_drop runs when NativeResizeStart is Holding (drag.rs:1971-2040).
UndoTiledDrop ==
  /\ s.hasUndo
  /\ s.nrsPhase = "holding"
  /\ (s.clock <= s.undoUntil \/ s.snapCandidate)
  /\ s' = [s EXCEPT
       !.hasUndo = FALSE,
       !.nrsPhase = "settled",
       !.snapCandidate = FALSE,
       !.undoCorruptedActiveDrag = @ \/ (s.drag = "dragging" /\ s.dragWin # s.undoWin),
       !.undoOriginMismatch = @ \/ (s.undoOriginPos # s.stripPos)]

Next ==
  \/ (\E w \in Windows : StartDrag(w))
  \/ DragEdgeScroll
  \/ DespawnW1MidDrag
  \/ DropMouseUp
  \/ ThirdsSnapArrives
  \/ DirectTileSnapArrives
  \/ Tick
  \/ JitterWhileObserving
  \/ PromoteSnapCandidate
  \/ UndoTiledDrop

Fairness == WF_vars(DropMouseUp)
Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* Invariants & Liveness                                                    *)
(***************************************************************************)

\* undo_tiled_drop never overwrites layout/focus while a newer drag is active.
UndoDoesNotCorruptActiveDrag == ~s.undoCorruptedActiveDrag

\* undo_tiled_drop retargets NativeResizeStart to an origin consistent with stripPos.
UndoOriginMatchesStrip == ~s.undoOriginMismatch

\* A detected thirds-snap candidate is not erased by jitter past TILED_DROP_WINDOW.
SnapCandidateSurvivesJitter == ~s.snapCandidateLostToJitter

\* Dropping a window that vanished mid-drag never unmaximizes the destination column.
DeadWindowDropNoSideEffects == ~s.deadDropUnmaximized

\* An active drag always eventually returns to idle.
DragEventuallyIdle == (s.drag = "dragging") ~> (s.drag = "idle")
=============================================================================
