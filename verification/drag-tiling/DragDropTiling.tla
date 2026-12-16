---------------------------- MODULE DragDropTiling ----------------------------
(***************************************************************************)
(* Drag/drop, DropUndo, EdgeScroll, and NativeResizeStart async echo        *)
(* invariants in Paneru (`vendor/paneru/crates/paneru-engine/src/ecs/drag.rs` *)
(* and `vendor/paneru/crates/paneru-engine/src/ecs/drag/tiling.rs`).          *)
(***************************************************************************)
EXTENDS Naturals, FiniteSets

CONSTANT Mutant  \* "none" (fixed code) or one of the negative mutants below

Mutants == {
  "none",
  "keep_undo_on_new_drag",
  "stale_undo_origin",
  "drop_snap_candidate_on_jitter",
  "expire_during_settling",
  "drop_without_home_check"
}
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
    \* Whether w1 is still alive (despawning removes it from its strip, triggers.rs:2839)
    w1Alive |-> TRUE,
    \* Whether destination column w2 is currently maximized
    w2Maximized |-> TRUE,
    \* Strip scroll offset (0 = initial, 1 = shifted by drag_edge_scroll)
    stripPos |-> 0,
    \* Strip offset captured when the drag begins (drag.rs:drag_strip)
    dragStripPos |-> 0,
    \* DropUndo resource (drag.rs:670-690)
    hasUndo |-> FALSE,
    undoWin |-> "none",
    undoUntil |-> 0,
    undoOriginPos |-> 0,
    \* NativeResizeStart on w1 (drag/tiling.rs:241-294)
    \* phase: "none", "observing", "settling", "holding", "settled"
    nrsPhase |-> "none",
    snapCandidate |-> FALSE,
    jittered |-> FALSE,
    \* Ghost flags for invariant violations
    undoCorruptedActiveDrag |-> FALSE,
    undoOriginMismatch |-> FALSE,
    snapCandidateLostToJitter |-> FALSE,
    deadDropUnmaximized |-> FALSE
  ]

\* Start dragging a live window (drag.rs:drag_events).
\* Abstracts mouse-down (capturing pre-drag stripPos) and drag confirmation
\* (clearing stale DropUndo) into one transition.
StartDrag(w) ==
  /\ s.drag = "idle"
  /\ (w = "w2" \/ s.w1Alive)
  /\ IF Mutant = "keep_undo_on_new_drag"
     THEN s' = [s EXCEPT
            !.drag = "dragging",
            !.dragWin = w,
            !.dragStripPos = s.stripPos]
     ELSE s' = [s EXCEPT
            !.drag = "dragging",
            !.dragWin = w,
            !.dragStripPos = s.stripPos,
            !.hasUndo = FALSE,
            !.undoWin = "none",
            !.undoUntil = 0,
            !.undoOriginPos = 0]

\* Edge scroll shifts strip Position while dragging (drag.rs:1194).
\* Held window's PresentedOrigin stays at the pre-scroll offset!
DragEdgeScroll ==
  /\ s.drag = "dragging"
  /\ s.stripPos = 0
  /\ s' = [s EXCEPT !.stripPos = 1]

ObservingSnapCandidate(t) ==
  /\ t.undoWin = "w1"
  /\ t.snapCandidate
  /\ (t.nrsPhase = "observing" \/ (Mutant # "expire_during_settling" /\ t.nrsPhase = "settling"))

\* w1 despawns mid-drag in UpdateSet::Events; triggers.rs:2839 removes it from its strip
\* and despawning the entity also removes any NativeResizeStart observation state on w1.
DespawnW1MidDrag ==
  /\ s.drag = "dragging"
  /\ s.dragWin = "w1"
  /\ s.w1Alive
  /\ s' = [s EXCEPT !.w1Alive = FALSE, !.nrsPhase = "none", !.snapCandidate = FALSE, !.jittered = FALSE]

\* MouseUp applies drop onto column w2 (drag.rs:1413, 1838-1850, 188, 1941, 1958-1966, 2088-2095).
\* When w1 was despawned and removed from its strip, snapshot_of (drag.rs:1844) returns an
\* empty LayoutSnapshot and hit_test (drag.rs:194) returns DropTarget::Home, so
\* restore_joined_column leaves w2 maximized; undo.0 = undo_for(...) (drag.rs:1413, 1941)
\* assigns None and clears any pending undo from an earlier drop.
\* (Mutant "drop_without_home_check" drops the Home guard.)
DropMouseUp ==
  /\ s.drag = "dragging"
  /\ IF s.dragWin = "w1" /\ ~s.w1Alive
     THEN IF Mutant = "drop_without_home_check"
          THEN s' = [s EXCEPT !.drag = "idle", !.dragWin = "none",
                              !.hasUndo = FALSE, !.undoWin = "none",
                              !.undoUntil = 0, !.undoOriginPos = 0,
                              !.w2Maximized = FALSE, !.deadDropUnmaximized = TRUE]
          ELSE s' = [s EXCEPT !.drag = "idle", !.dragWin = "none",
                              !.hasUndo = FALSE, !.undoWin = "none",
                              !.undoUntil = 0, !.undoOriginPos = 0]
     ELSE s' = [s EXCEPT
            !.drag = "idle",
            !.dragWin = "none",
            !.w2Maximized = FALSE,
            !.hasUndo = TRUE,
            !.undoWin = s.dragWin,
            !.undoUntil = IF s.clock + DropWindow <= MaxClock THEN s.clock + DropWindow ELSE MaxClock,
            \* Capture pre-drag stripPos so undo matches restored layout.
            !.undoOriginPos = s.dragStripPos,
            !.nrsPhase = IF s.dragWin = "w1" THEN "none" ELSE s.nrsPhase,
            !.snapCandidate = IF s.dragWin = "w1" THEN FALSE ELSE s.snapCandidate,
            !.jittered = IF s.dragWin = "w1" THEN FALSE ELSE s.jittered]

\* Same-origin thirds snap arrives on w1 within TILED_DROP_WINDOW (drag/tiling.rs:679-684).
ThirdsSnapArrives ==
  /\ s.w1Alive
  /\ s.hasUndo
  /\ s.undoWin = "w1"
  /\ s.clock <= s.undoUntil
  /\ s.nrsPhase = "none"
  /\ s' = [s EXCEPT !.nrsPhase = "observing", !.snapCandidate = TRUE]

\* macOS half/quarter snap immediately enters Holding (drag/tiling.rs).
DirectTileSnapArrives ==
  /\ s.w1Alive
  /\ s.hasUndo
  /\ s.undoWin = "w1"
  /\ s.clock <= s.undoUntil
  /\ s.nrsPhase = "none"
  /\ s' = [s EXCEPT !.nrsPhase = "holding", !.snapCandidate = FALSE]

\* Advance clock by 1 tick.
Tick ==
  /\ s.clock < MaxClock
  /\ s' = [s EXCEPT !.clock = @ + 1]

\* 1px jitter arrives while Observing a thirds snap candidate AFTER TILED_DROP_WINDOW (drag/tiling.rs).
\* Once snap_candidate is TRUE during Observing, minor jitter preserves it within thirds tolerance.
JitterWhileObserving ==
  /\ s.hasUndo
  /\ s.undoWin = "w1"
  /\ s.nrsPhase = "observing"
  /\ s.snapCandidate
  /\ s.clock > s.undoUntil
  /\ ~s.jittered
  /\ IF Mutant = "drop_snap_candidate_on_jitter"
     THEN s' = [s EXCEPT !.snapCandidate = FALSE, !.jittered = TRUE, !.snapCandidateLostToJitter = TRUE]
     ELSE s' = [s EXCEPT !.jittered = TRUE]

\* Observation timer elapses and enters Phase::Settling retry (drag/tiling.rs).
RetrySettling ==
  /\ s.nrsPhase = "observing"
  /\ s.snapCandidate
  /\ s' = [s EXCEPT !.nrsPhase = "settling"]

UndoReady(t) ==
  /\ t.hasUndo
  /\ t.undoWin = "w1"
  /\ t.nrsPhase = "holding"
  /\ (t.clock <= t.undoUntil \/ t.snapCandidate)

\* DropUndo expires after TILED_DROP_WINDOW unless undo is already ready or NativeResizeStart is observing/settling a snap candidate.
ExpireUndo ==
  /\ s.hasUndo
  /\ s.clock > s.undoUntil
  /\ ~UndoReady(s)
  /\ ~ObservingSnapCandidate(s)
  /\ s' = [s EXCEPT
       !.hasUndo = FALSE,
       !.undoWin = "none",
       !.undoUntil = 0,
       !.undoOriginPos = 0,
       !.snapCandidateLostToJitter = @ \/ (s.undoWin = "w1" /\ s.snapCandidate /\ s.nrsPhase \in {"observing", "settling"})]

\* Observation or settling completes -> promotes snapCandidate to Holding (drag/tiling.rs).
PromoteSnapCandidate ==
  /\ s.nrsPhase \in {"observing", "settling"}
  /\ s.snapCandidate
  /\ s' = [s EXCEPT !.nrsPhase = "holding"]

\* undo_tiled_drop runs when NativeResizeStart is Holding (drag.rs:undo_tiled_drop).
UndoTiledDrop ==
  /\ UndoReady(s)
  /\ LET nextStripPos == IF Mutant = "stale_undo_origin" THEN s.stripPos ELSE s.undoOriginPos
     IN s' = [s EXCEPT
          !.hasUndo = FALSE,
          !.undoWin = "none",
          !.undoUntil = 0,
          !.undoOriginPos = 0,
          !.nrsPhase = "settled",
          !.snapCandidate = FALSE,
          !.jittered = FALSE,
          !.stripPos = nextStripPos,
          !.undoCorruptedActiveDrag = @ \/ (s.drag = "dragging" /\ s.dragWin # s.undoWin),
          !.undoOriginMismatch = @ \/ (s.undoOriginPos # nextStripPos)]

Next ==
  \/ (\E w \in Windows : StartDrag(w))
  \/ DragEdgeScroll
  \/ DespawnW1MidDrag
  \/ DropMouseUp
  \/ ThirdsSnapArrives
  \/ DirectTileSnapArrives
  \/ Tick
  \/ JitterWhileObserving
  \/ RetrySettling
  \/ ExpireUndo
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
DeadWindowDropPreservesMaximized == ~s.deadDropUnmaximized

\* An active drag always eventually returns to idle.
DragEventuallyIdle == (s.drag = "dragging") ~> (s.drag = "idle")
=============================================================================
