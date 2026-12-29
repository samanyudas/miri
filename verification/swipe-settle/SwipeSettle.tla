---------------------------- MODULE SwipeSettle ----------------------------
(***************************************************************************)
(* Continuous swipe, coasting, settling, and cover-swipe handoff state     *)
(* machine in Paneru (Miri always strips `[swipe.gesture].paging` in       *)
(* `Sources/MiriCore/Settings.swift`):                                     *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`              *)
(*   - `vendor/paneru/crates/paneru-engine/src/platform/input.rs`          *)
(*   - `vendor/paneru/crates/paneru-engine/src/platform/input/swipe.rs`    *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`           *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/systems.rs`             *)
(*                                                                         *)
(* Models:                                                                 *)
(*  - `SwipeAccumulator` (`Idle`, `Arming`, `Active`), `SWIPE_RETOUCH_WINDOW`*)
(*    continuation, `clear_swipe_on_tap_reset`, and `cancel_disabled_swipe`*)
(*    in `platform/input.rs`                                               *)
(*  - `Scrolling` (`ScrollInput::{Gesture, Wheel}`), `RETOUCH_WINDOW`,     *)
(*    `HELD_FINGERS_TIMEOUT` fallback for dropped `TouchpadUp`, inertia    *)
(*    coasting, `SettleEase` settling, `ManualStripOffset` clearing,       *)
(*    `CoverSwipe` -> `CoverSlide` handoff / abort, and uncovered          *)
(*    `Scrolling` vs deliberate `RepositionMarker` reconciliation          *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" models the fixed code; negative mutants replay real bug classes.

Mutants == {
  "none",
  "drop_held_fingers_timeout",
  "wedge_settle_ease",
  "keep_manual_offset_on_swipe",
  "orphan_cover_swipe_on_cancel",
  "keep_scrolling_on_keyboard_reposition"
}
ASSUME Mutant \in Mutants

MaxInputs == 3          \* Bounded user/environment interrupts per episode for liveness
HeldFingersLimit == 2   \* Abstract HELD_FINGERS_TIMEOUT ticks (2s in scroll.rs)
SettleTicks == 2        \* Abstract SettleEase steps (bounded by MAX_STEP_SECS)

VARIABLE s
vars == <<s>>

Init ==
  \E initManual \in BOOLEAN :
    s = [
      \* Active workspace/Space (0 -> 1 on SpaceOrWorkspaceSwitch).
      workspace |-> 0,
      inputsLeft |-> MaxInputs,
      \* Trackpad gesture accumulator (`SwipeAccumulator` in platform/input.rs).
      accState |-> "idle",
      \* Swipe / coasting / settling state (`Scrolling` + `SettleEase` + `CoverSwipe`).
      swipePhase |-> "idle",
      scrollInput |-> "none",
      fingersDown |-> FALSE,
      retouchReady |-> FALSE,
      heldTick |-> 0,
      settleTick |-> 0,
      coverState |-> "none",
      \* Deliberate placement (`ManualStripOffset`) and keyboard move (`RepositionMarker`).
      manualOffset |-> initManual,
      repositionActive |-> FALSE,
      \* Ghost violation flag recording drift when uncovered Scrolling fights RepositionMarker.
      cancelDrifted |-> FALSE
    ]

(***************************************************************************)
(* Trackpad gesture arming (`platform/input.rs::SwipeAccumulator`)         *)
(***************************************************************************)

\* Fingers touch down on the trackpad and begin arming (`begin_or_retouch`).
\* Arming alone emits no `TouchpadDown` or `Swipe` yet.
InputBeginArming ==
  /\ s.accState = "idle"
  /\ ~s.retouchReady
  /\ s.inputsLeft > 0
  /\ s.swipePhase # "tracking"
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "arming"
     ]

\* Disqualified arming (resting thumb, wrong finger count, or disabled axis)
\* returns to idle without touching ECS state.
InputRejectArming ==
  /\ s.accState = "arming"
  /\ s' = [s EXCEPT !.accState = "idle"]

\* `SwipeAccumulator` commits a horizontal gesture (`commit_axis`), sending
\* `TouchpadDown` + `Event::Swipe` into the ECS. `swipe_gesture` clears
\* `ManualStripOffset` and starts tracking (optionally under `CoverSwipe`).
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
InputCommitGesture(withCover) ==
  /\ s.accState = "arming"
  /\ withCover \in BOOLEAN
  /\ (withCover => ~s.repositionActive)
  /\ LET newCover ==
           IF withCover THEN "swipe"
           ELSE IF s.coverState = "slide" THEN "swipe"
           ELSE s.coverState
         nextManual == IF Mutant = "keep_manual_offset_on_swipe" THEN s.manualOffset ELSE FALSE
     IN s' = [s EXCEPT
          !.accState = "active",
          !.swipePhase = "tracking",
          !.scrollInput = "gesture",
          !.fingersDown = TRUE,
          !.retouchReady = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover,
          !.manualOffset = nextManual,
          !.repositionActive = FALSE
        ]

\* `InputHandler::reset_tap_state` -> `clear_swipe_on_tap_reset`:
\* ends active/arming swipe, emits `TouchpadUp` if active, and clears retouch
\* memory so an old swipe cannot resume after tap re-enable/rebuild.
TapReset ==
  /\ (s.accState # "idle" \/ s.retouchReady)
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "idle",
       !.fingersDown = FALSE,
       !.retouchReady = FALSE
     ]

(***************************************************************************)
(* Swipe, coasting, settling, and cover handoff (`scroll.rs`, `input.rs`,  *)
(* `strip_cover.rs`)                                                       *)
(***************************************************************************)

\* Direct gesture swipe (catching a coast/settle or starting immediately) or
\* modifier-scroll wheel tick (`handle_scroll_wheel`, `swipe_gesture`).
\* Clears `ManualStripOffset` and any pre-existing uncovered `RepositionMarker`.
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
StartSwipe(inputKind, withCover) ==
  /\ s.inputsLeft > 0
  /\ inputKind \in {"gesture", "wheel"}
  /\ (inputKind = "gesture" => s.accState = "idle")
  /\ withCover \in BOOLEAN
  /\ (withCover => inputKind = "gesture" /\ ~s.repositionActive)
  /\ s.swipePhase # "tracking"
  /\ LET newCover ==
           IF withCover THEN "swipe"
           ELSE IF s.coverState = "slide"
                THEN IF inputKind = "gesture" THEN "swipe" ELSE "none"
                ELSE s.coverState
         nextManual == IF Mutant = "keep_manual_offset_on_swipe" THEN s.manualOffset ELSE FALSE
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = IF inputKind = "gesture" THEN "active" ELSE @,
          !.swipePhase = "tracking",
          !.scrollInput = inputKind,
          !.fingersDown = (inputKind = "gesture"),
          !.retouchReady = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover,
          !.manualOffset = nextManual,
          !.repositionActive = FALSE
        ]

\* `Event::TouchpadUp`: ends `SwipeAccumulator`, clears `fingers_down`, and
\* opens `RETOUCH_WINDOW` (40ms) when lifting from an active swipe.
LiftFingers ==
  /\ (s.fingersDown \/ s.accState = "active")
  /\ s' = [s EXCEPT
       !.accState = "idle",
       !.fingersDown = FALSE,
       !.retouchReady = (s.swipePhase = "tracking" /\ s.fingersDown)
     ]

\* `continues_swipe` + `begin_or_retouch` (miri#494): edge-flicker retouch
\* within `SWIPE_RETOUCH_WINDOW` resumes `Active` without re-arming or
\* resetting swipe origin/velocity.
RetouchContinue ==
  /\ s.swipePhase = "tracking"
  /\ ~s.fingersDown
  /\ s.retouchReady
  /\ s.accState = "idle"
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "active",
       !.fingersDown = TRUE,
       !.retouchReady = FALSE,
       !.heldTick = 0
     ]

\* Fingers held still on trackpad advance toward `HELD_FINGERS_TIMEOUT`.
HeldTick ==
  /\ s.swipePhase = "tracking"
  /\ s.fingersDown
  /\ s.heldTick < HeldFingersLimit
  /\ s' = [s EXCEPT !.heldTick = @ + 1]

\* `swiping_timeout`: once `idle_threshold` (after lift / wheel pause) or
\* `HELD_FINGERS_TIMEOUT` (if `TouchpadUp` was dropped) elapses, ends user
\* tracking and transitions to `coasting` (inertia / auto-center) or `settling`.
\* Mutant "drop_held_fingers_timeout" never fires timeout while `fingersDown` is TRUE.
SwipePauseToCoast(directSettle) ==
  /\ s.swipePhase = "tracking"
  /\ directSettle \in BOOLEAN
  /\ (~s.fingersDown \/ (s.heldTick >= HeldFingersLimit /\ Mutant # "drop_held_fingers_timeout"))
  /\ s' = [s EXCEPT
       !.accState = IF s.fingersDown THEN "idle" ELSE @,
       !.swipePhase = IF directSettle THEN "settling" ELSE "coasting",
       !.fingersDown = FALSE,
       !.retouchReady = FALSE,
       !.heldTick = 0,
       !.settleTick = 0
     ]

\* `apply_inertia` + `apply_snap_force` + `swiping_timeout` / `settle_strip`:
\* either enters `SettleEase` settling or decays below `MIN_VELOCITY_PX` and
\* finishes to `idle` (handing any `CoverSwipe` off to a landing `CoverSlide`).
CoastStep(finishNow) ==
  /\ s.swipePhase = "coasting"
  /\ finishNow \in BOOLEAN
  /\ IF finishNow
     THEN s' = [s EXCEPT
            !.swipePhase = "idle",
            !.scrollInput = "none",
            !.settleTick = 0,
            !.coverState = IF @ = "swipe" THEN "slide" ELSE @
          ]
     ELSE s' = [s EXCEPT
            !.swipePhase = "settling",
            !.settleTick = 0
          ]

\* `settle_strip`: advances `SettleEase` (or instant settle when
\* `animation_speed` is unset) until landing, handing any `CoverSwipe` to a
\* landing `CoverSlide`.
\* Mutant "wedge_settle_ease" stalls `SettleEase` before reaching completion.
SettleStep ==
  /\ s.swipePhase = "settling"
  /\ IF Mutant = "wedge_settle_ease"
     THEN /\ s.settleTick + 1 < SettleTicks
          /\ s' = [s EXCEPT !.settleTick = @ + 1]
     ELSE IF s.settleTick + 1 >= SettleTicks
          THEN s' = [s EXCEPT
                 !.swipePhase = "idle",
                 !.scrollInput = "none",
                 !.settleTick = 0,
                 !.coverState = IF @ = "swipe" THEN "slide" ELSE @
               ]
          ELSE s' = [s EXCEPT !.settleTick = @ + 1]

\* `lift_covers`: landing `CoverSlide` lifts once windows settle or
\* `LANDING_TIMEOUT` expires.
LiftCoverSlide ==
  /\ s.coverState = "slide"
  /\ s' = [s EXCEPT !.coverState = "none"]

\* `animate_entities` + `finish_repositions`: completes a deliberate
\* `RepositionMarker`. If an uncovered `Scrolling` component was left alive
\* across the command, `Scrolling` snaps the strip back on the next frame.
FinishReposition ==
  /\ s.repositionActive
  /\ s' = [s EXCEPT
       !.repositionActive = FALSE,
       !.cancelDrifted = @ \/ (s.swipePhase # "idle")
     ]

(***************************************************************************)
(* Interrupts: keyboard commands, workspace switch, config reload, MC      *)
(***************************************************************************)

\* Deliberate keyboard command (`Operation::Focus` when `~setsManual`, or
\* `Operation::Center` / `Operation::Snap` when `setsManual`):
\* 1. Under `CoverSwipe`, `cover_swipes` hands off cleanly to `CoverSlide` and
\*    removes `Scrolling`.
\* 2. On an uncovered strip, `reconcile_scroll_and_reposition` / `settle_strip`
\*    cancels `Scrolling` cleanly before `RepositionMarker` runs.
\* Mutant "orphan_cover_swipe_on_cancel" drops `Scrolling` while leaving `CoverSwipe`.
\* Mutant "keep_scrolling_on_keyboard_reposition" leaves uncovered `Scrolling` alive.
KeyboardCommand(setsManual) ==
  /\ s.inputsLeft > 0
  /\ setsManual \in BOOLEAN
  /\ (s.swipePhase # "idle" \/ ~s.manualOffset)
  /\ LET coveredCancel == s.coverState = "swipe"
         keepScrolling == ~coveredCancel /\ s.swipePhase # "idle" /\ Mutant = "keep_scrolling_on_keyboard_reposition"
         nextCover ==
           IF coveredCancel
           THEN IF Mutant = "orphan_cover_swipe_on_cancel" THEN "swipe" ELSE "slide"
           ELSE s.coverState
         nextPhase == IF keepScrolling THEN s.swipePhase ELSE "idle"
         nextInput == IF keepScrolling THEN s.scrollInput ELSE "none"
         nextFingers == IF keepScrolling THEN s.fingersDown ELSE FALSE
         nextRetouch == IF keepScrolling THEN s.retouchReady ELSE FALSE
         nextHeld == IF keepScrolling THEN s.heldTick ELSE 0
         nextSettle == IF keepScrolling THEN s.settleTick ELSE 0
         nextReposition == IF coveredCancel /\ nextCover = "slide" THEN FALSE ELSE TRUE
         nextManual == IF setsManual THEN TRUE ELSE s.manualOffset
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.swipePhase = nextPhase,
          !.scrollInput = nextInput,
          !.fingersDown = nextFingers,
          !.retouchReady = nextRetouch,
          !.heldTick = nextHeld,
          !.settleTick = nextSettle,
          !.coverState = nextCover,
          !.repositionActive = nextReposition,
          !.manualOffset = nextManual
        ]

\* `Event::SpaceChanged` / virtual workspace switch: lands/removes `Scrolling`,
\* clears `ManualStripOffset`, and aborts `CoverSwipe`/`CoverSlide`.
SpaceOrWorkspaceSwitch ==
  /\ s.inputsLeft > 0
  /\ s.workspace = 0
  /\ (s.swipePhase # "idle" \/ s.manualOffset)
  /\ LET nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.workspace = 1,
          !.swipePhase = "idle",
          !.scrollInput = "none",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = nextCover,
          !.manualOffset = FALSE,
          !.repositionActive = FALSE
        ]

\* `Event::ConfigRefresh`: cancels incompatible active swipe accumulator and
\* aborts disabled covers.
ConfigReload ==
  /\ s.inputsLeft > 0
  /\ (s.coverState # "none" \/ s.accState # "idle")
  /\ LET nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "idle",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.coverState = nextCover
        ]

\* `Event::MissionControlShowAllWindows`: cancels `Scrolling` and aborts covers.
MissionControlCancel ==
  /\ s.inputsLeft > 0
  /\ (s.swipePhase # "idle" \/ s.coverState # "none")
  /\ LET nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "idle",
          !.swipePhase = "idle",
          !.scrollInput = "none",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = nextCover
        ]

Next ==
  \/ InputBeginArming
  \/ InputRejectArming
  \/ (\E cov \in BOOLEAN : InputCommitGesture(cov))
  \/ TapReset
  \/ (\E kind \in {"gesture", "wheel"}, cov \in BOOLEAN : StartSwipe(kind, cov))
  \/ LiftFingers
  \/ RetouchContinue
  \/ HeldTick
  \/ (\E direct \in BOOLEAN : SwipePauseToCoast(direct))
  \/ (\E finish \in BOOLEAN : CoastStep(finish))
  \/ SettleStep
  \/ LiftCoverSlide
  \/ FinishReposition
  \/ (\E manual \in BOOLEAN : KeyboardCommand(manual))
  \/ SpaceOrWorkspaceSwitch
  \/ ConfigReload
  \/ MissionControlCancel

\* System-driven progress actions that must eventually run even if the user
\* never lifts fingers (`LiftFingers` excluded).
Progress ==
  \/ HeldTick
  \/ (\E direct \in BOOLEAN : SwipePauseToCoast(direct))
  \/ (\E finish \in BOOLEAN : CoastStep(finish))
  \/ SettleStep
  \/ LiftCoverSlide
  \/ FinishReposition

Fairness == WF_vars(Progress)
Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* Safety Invariants & Liveness Properties                                 *)
(***************************************************************************)

\* Interrupting or cancelling a swipe/settle cleanly clears offset/cover handoff:
\* never leaves an orphaned `ManualStripOffset` under active scrolling, never
\* leaves a stale `CoverSwipe` without an active scroll, and never leaves
\* uncovered `Scrolling` fighting or reverting a deliberate reposition.
NoOvershootOrDriftOnCancel ==
  /\ ~s.cancelDrifted
  /\ (s.swipePhase # "idle" => ~s.manualOffset)
  /\ (s.coverState = "swipe" => s.swipePhase # "idle")
  /\ ~(s.swipePhase # "idle" /\ s.repositionActive)

\* Liveness: every active swipe, coasting phase, `SettleEase`, or cover
\* handoff eventually settles or cancels back to idle with no cover left up.
SettlingEventuallyIdle ==
  (s.swipePhase # "idle" \/ s.coverState # "none") ~> (s.swipePhase = "idle" /\ s.coverState = "none")

=============================================================================
