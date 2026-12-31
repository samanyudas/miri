---------------------------- MODULE SwipeSettle ----------------------------
(***************************************************************************)
(* Continuous swipe, coasting, settling, swipe-cancel, and cover-swipe     *)
(* handoff state machine in Paneru (Miri always strips                     *)
(* `[swipe.gesture].paging` in `Sources/MiriCore/Settings.swift`):         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`              *)
(*   - `vendor/paneru/crates/paneru-engine/src/events.rs`                  *)
(*   - `vendor/paneru/crates/paneru-engine/src/platform/input.rs`          *)
(*   - `vendor/paneru/crates/paneru-engine/src/platform/input/gesture.rs`  *)
(*   - `vendor/paneru/crates/paneru-engine/src/platform/input/swipe.rs`    *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`           *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/systems.rs`             *)
(*                                                                         *)
(* Models:                                                                 *)
(*  - `Gestures` hand ownership (`Undecided`, `Strip`, `Overview`,         *)
(*    `TooMany`), resting-palm tracking, and `ScrollClaim` in              *)
(*    `platform/input/gesture.rs`                                          *)
(*  - `SwipeAccumulator` (`Idle`, `Arming`, `Active`, `Rejected`),         *)
(*    `SwipeSampleOutcome::Outnumbered`, `SwipeEnd::{Nothing, Lifted,      *)
(*    Outnumbered}`, `SWIPE_RETOUCH_WINDOW` continuation, and              *)
(*    `Gestures::reset` in `platform/input/swipe.rs` and `gesture.rs`      *)
(*  - `Scrolling` (`ScrollInput::{Gesture, Wheel}`), `RETOUCH_WINDOW`,     *)
(*    `HELD_FINGERS_TIMEOUT` fallback for dropped `TouchpadUp`, inertia    *)
(*    coasting, `SettleEase` settling, `SwipeCancel` (`take_back_swipe`,   *)
(*    `Cancelled::{AtOnce, Later}`, `settles` with `scroll.settle.is_some`,*)
(*    anchor and focus restoration), `ManualStripOffset` clearing,         *)
(*    `CoverSwipe` -> `CoverSlide` handoff / abort, and uncovered          *)
(*    `Scrolling` vs deliberate `RepositionMarker` reconciliation          *)
(*                                                                         *)
(* `Mutant = "none"` models Paneru commit `e7d1e5b0`, which has three      *)
(* active findings on `CancelRestoresAnchorAndFocus`:                      *)
(*   1) `dropped_lift_merges_next_swipe`: after a dropped lift report,     *)
(*      `follow_hand` emits a late `TouchpadUp` when a new hand arrives,   *)
(*      and `ecs/scroll.rs` stamps `lifted_at = now` so `continues_swipe`  *)
(*      merges the new swipe into the old one.                             *)
(*   2) `instant_settle_drops_cancel`: without animation (`Reduce Motion`),*)
(*      `swiping_timeout` measures `idle_threshold` (50ms) from            *)
(*      `last_event` rather than `lifted_at`, so a brief pause before a    *)
(*      <= 40ms flicker lets instant `settle_strip` remove `Scrolling`     *)
(*      before the retouch window closes and drops a returning             *)
(*      `SwipeCancel`.                                                     *)
(*   3) `stale_anchor_on_cancel`: catching a coasting strip with           *)
(*      `settle = None` skips updating `scrolling.anchor`, so cancelling   *)
(*      the new swipe sends the strip back to the prior swipe's anchor.    *)
(* `Mutant = "fix_all"` models fixing all three; each other mutant starts  *)
(* from the fixed baseline and injects one bug class.                      *)
(***************************************************************************)
EXTENDS Integers

CONSTANT Mutant

Mutants == {
  "none",
  "fix_all",
  "drop_held_fingers_timeout",
  "wedge_settle_ease",
  "keep_manual_offset_on_swipe",
  "orphan_cover_swipe_on_cancel",
  "keep_scrolling_on_keyboard_reposition",
  "stale_anchor_on_cancel",
  "dropped_lift_merges_next_swipe",
  "instant_settle_drops_cancel",
  "cancel_lands_like_lift",
  "cancel_ignores_earlier_focus",
  "same_batch_cancel_aborts_settle",
  "cancel_never_settles"
}
ASSUME Mutant \in Mutants

MaxInputs == 3          \* Bounded user/environment interrupts per episode for liveness
HeldFingersLimit == 2   \* Abstract HELD_FINGERS_TIMEOUT ticks (2s in scroll.rs)
SettleTicks == 2        \* Abstract SettleEase steps (bounded by MAX_STEP_SECS)
NoPos == -1             \* Sentinel for unset settle/expected position
NoFocus == -1           \* Sentinel for unset focus target

\* Findings present in `e7d1e5b0` (`Mutant = "none"`) and isolated by their mutants.
BugDroppedLiftMerges == Mutant \in {"none", "dropped_lift_merges_next_swipe"}
BugInstantSettleDropsCancel == Mutant \in {"none", "instant_settle_drops_cancel"}
BugStaleAnchorOnCoast == Mutant \in {"none", "stale_anchor_on_cancel"}

NextPos(p) == IF p < 2 THEN p + 1 ELSE 2

VARIABLE s
vars == <<s>>

Init ==
  \E initManual \in BOOLEAN, stripSettles \in BOOLEAN, instantSettle \in BOOLEAN :
    s = [
      \* Active workspace/Space (0 -> 1 on SpaceOrWorkspaceSwitch).
      workspace |-> 0,
      inputsLeft |-> MaxInputs,
      \* Whether `settles()` is normally TRUE without an explicit settle target
      \* (FALSE models `auto_center` without `window_landing`, or fullscreen).
      stripSettles |-> stripSettles,
      \* Whether `!has_animation_speed()` (Reduce Motion / animation off).
      instantSettle |-> instantSettle,
      \* Trackpad gesture accumulator (`SwipeAccumulator` in input/swipe.rs)
      \* and hand ownership / scroll claim (`Gestures` in input/gesture.rs).
      accState |-> "idle",
      handOwner |-> "undecided",
      scrollClaim |-> "none",
      \* Swipe / coasting / settling state (`Scrolling` + `SettleEase` + `CoverSwipe`).
      swipePhase |-> "idle",
      scrollInput |-> "none",
      fingersDown |-> FALSE,
      retouchReady |-> FALSE,
      \* TRUE when `follow_hand` emitted a late `TouchpadUp` for an earlier
      \* swipe whose lift macOS never reported.
      staleLift |-> FALSE,
      heldTick |-> 0,
      settleTick |-> 0,
      coverState |-> "none",
      \* Abstract strip column positions and focus (0..2), plus Scrolling fields.
      stripPos |-> 0,
      focus |-> 0,
      anchor |-> 0,
      settleTarget |-> NoPos,
      startFocus |-> NoFocus,
      focusAtStart |-> 0,
      landingFocus |-> NoFocus,
      \* Real-world place and focus that a cancel of the current gesture must
      \* restore (independent of Paneru's own `anchor` / `startFocus` fields).
      trueAnchor |-> 0,
      trueFocus |-> 0,
      cancelExpectedPos |-> NoPos,
      cancelExpectedFocus |-> NoFocus,
      \* Deliberate placement (`ManualStripOffset`) and keyboard move (`RepositionMarker`).
      manualOffset |-> initManual,
      repositionActive |-> FALSE,
      \* Ghost violation flag recording drift when uncovered Scrolling fights RepositionMarker.
      cancelDrifted |-> FALSE
    ]

(***************************************************************************)
(* Trackpad gesture arming (`input/gesture.rs`, `input/swipe.rs`)          *)
(***************************************************************************)

\* Fingers touch down on the trackpad and begin arming (`begin_or_retouch`).
\* Arming alone emits no `TouchpadDown` or `Swipe` yet.
InputBeginArming ==
  /\ s.accState \in {"idle", "rejected"}
  /\ ~s.retouchReady
  /\ s.inputsLeft > 0
  /\ s.swipePhase # "tracking"
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "arming",
       !.handOwner = "undecided"
     ]

\* Disqualified arming (resting thumb, disabled axis, or `Outnumbered` before
\* commit) enters `Rejected` (or `Idle`) without touching ECS state.
InputRejectArming(outnumbered) ==
  /\ s.accState = "arming"
  /\ outnumbered \in BOOLEAN
  /\ s' = [s EXCEPT
       !.accState = IF outnumbered THEN "rejected" ELSE "idle",
       !.handOwner = IF outnumbered THEN "too_many" ELSE @,
       !.scrollClaim = IF outnumbered THEN "not_miri" ELSE @
     ]

\* Rejected touch set lifts (`Ended`) and returns `SwipeAccumulator` to `Idle`.
InputEndRejected ==
  /\ s.accState = "rejected"
  /\ s' = [s EXCEPT
       !.accState = "idle",
       !.handOwner = "undecided"
     ]

\* `SwipeAccumulator` commits a horizontal gesture (`commit_axis`), sending
\* `TouchpadDown` + `Event::Swipe` into the ECS. `swipe_gesture` clears
\* `ManualStripOffset` and starts tracking (optionally under `CoverSwipe`).
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
InputCommitGesture(withCover) ==
  /\ s.accState = "arming"
  /\ s.handOwner \in {"undecided", "strip"}
  /\ withCover \in BOOLEAN
  /\ (withCover => ~s.repositionActive)
  /\ LET newCover ==
           IF withCover THEN "swipe"
           ELSE IF s.coverState = "slide" THEN "swipe"
           ELSE s.coverState
         nextManual == IF Mutant = "keep_manual_offset_on_swipe" THEN s.manualOffset ELSE FALSE
         fresh == s.swipePhase = "idle"
         continues == ~fresh /\ s.settleTarget = NoPos /\ s.retouchReady
                      /\ (~s.staleLift \/ BugDroppedLiftMerges)
         nextAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF continues THEN s.anchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE IF BugStaleAnchorOnCoast THEN s.anchor
           ELSE s.stripPos
         nextStart ==
           IF fresh THEN NoFocus
           ELSE IF continues THEN s.startFocus
           ELSE s.landingFocus
         nextFocusAtStart ==
           IF fresh THEN s.focus
           ELSE IF continues THEN s.focusAtStart
           ELSE s.focus
         nextTrueAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF continues /\ ~s.staleLift THEN s.trueAnchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE s.stripPos
         nextTrueFocus ==
           IF fresh THEN s.focus
           ELSE IF continues /\ ~s.staleLift THEN s.trueFocus
           ELSE IF s.landingFocus # NoFocus THEN s.landingFocus
           ELSE IF s.staleLift /\ s.stripSettles THEN s.stripPos
           ELSE s.focus
     IN s' = [s EXCEPT
          !.accState = "active",
          !.handOwner = "strip",
          !.scrollClaim = "nobody",
          !.swipePhase = "tracking",
          !.scrollInput = "gesture",
          !.fingersDown = TRUE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover,
          !.stripPos = NextPos(s.stripPos),
          !.anchor = nextAnchor,
          !.settleTarget = NoPos,
          !.startFocus = nextStart,
          !.focusAtStart = nextFocusAtStart,
          !.landingFocus = NoFocus,
          !.trueAnchor = nextTrueAnchor,
          !.trueFocus = nextTrueFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
          !.manualOffset = nextManual,
          !.repositionActive = FALSE
        ]

\* `[TouchpadDown, Swipe, SwipeCancel]` arriving in one ECS batch
\* (`Cancelled::AtOnce` in `ecs/scroll.rs`): changes nothing unless the swipe
\* continues an earlier one (`continues_swipe`), in which case it takes that
\* earlier swipe back.
\* Mutant "same_batch_cancel_aborts_settle" ignores `!continues_swipe` and
\* takes back an unrelated settling strip to its old anchor.
SameBatchCommitAndCancel ==
  /\ s.accState = "arming"
  /\ s.handOwner \in {"undecided", "strip"}
  /\ s.inputsLeft > 0
  /\ LET hasGestureScroll == s.swipePhase # "idle" /\ s.scrollInput = "gesture"
         continues == hasGestureScroll /\ s.settleTarget = NoPos /\ s.retouchReady
                      /\ (~s.staleLift \/ BugDroppedLiftMerges)
         takesBack == hasGestureScroll /\ (continues \/ Mutant = "same_batch_cancel_aborts_settle")
         expectedPos ==
           IF s.staleLift THEN s.stripPos
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE s.trueAnchor
         expectedFocus ==
           IF s.staleLift THEN (IF s.stripSettles THEN s.stripPos ELSE s.focus)
           ELSE IF s.landingFocus # NoFocus THEN s.landingFocus
           ELSE IF s.settleTarget # NoPos THEN s.focus
           ELSE s.trueFocus
         nextLandingFocus ==
           IF s.startFocus # NoFocus THEN s.startFocus ELSE s.focusAtStart
     IN IF takesBack
        THEN s' = [s EXCEPT
               !.inputsLeft = @ - 1,
               !.accState = "rejected",
               !.handOwner = "too_many",
               !.scrollClaim = "nobody",
               !.swipePhase = "settling",
               !.fingersDown = FALSE,
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.heldTick = 0,
               !.settleTick = 0,
               !.settleTarget = s.anchor,
               !.landingFocus = nextLandingFocus,
               !.cancelExpectedPos = expectedPos,
               !.cancelExpectedFocus = expectedFocus
             ]
        ELSE s' = [s EXCEPT
               !.inputsLeft = @ - 1,
               !.accState = "rejected",
               !.handOwner = "too_many",
               !.scrollClaim = "nobody"
             ]

\* `InputHandler::reset_tap_state` -> `Gestures::reset`:
\* ends active/arming swipe, emits `TouchpadUp` if active, and clears retouch
\* memory so an old swipe cannot resume after tap re-enable/rebuild.
TapReset ==
  /\ (s.accState # "idle" \/ s.retouchReady)
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "idle",
       !.handOwner = "undecided",
       !.fingersDown = FALSE,
       !.retouchReady = FALSE,
       !.staleLift = FALSE
     ]

(***************************************************************************)
(* Swipe, coasting, settling, cancel, and cover handoff (`scroll.rs`,      *)
(* `input.rs`, `input/gesture.rs`, `strip_cover.rs`)                       *)
(***************************************************************************)

\* Direct gesture swipe (catching a coast/settle or starting immediately) or
\* modifier-scroll wheel tick (`handle_scroll_wheel`, `swipe_gesture`).
\* Clears `ManualStripOffset` and any pre-existing uncovered `RepositionMarker`.
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
StartSwipe(inputKind, withCover) ==
  /\ s.inputsLeft > 0
  /\ inputKind \in {"gesture", "wheel"}
  /\ (inputKind = "gesture" => s.accState = "idle" /\ s.handOwner \in {"undecided", "strip"})
  /\ withCover \in BOOLEAN
  /\ (withCover => inputKind = "gesture" /\ ~s.repositionActive)
  /\ s.swipePhase # "tracking"
  /\ LET newCover ==
           IF withCover THEN "swipe"
           ELSE IF s.coverState = "slide"
                THEN IF inputKind = "gesture" THEN "swipe" ELSE "none"
                ELSE s.coverState
         nextManual == IF Mutant = "keep_manual_offset_on_swipe" THEN s.manualOffset ELSE FALSE
         fresh == s.swipePhase = "idle"
         continues == inputKind = "gesture" /\ ~fresh /\ s.settleTarget = NoPos /\ s.retouchReady
                      /\ (~s.staleLift \/ BugDroppedLiftMerges)
         nextAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF inputKind = "wheel" THEN s.anchor
           ELSE IF continues THEN s.anchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE IF BugStaleAnchorOnCoast THEN s.anchor
           ELSE s.stripPos
         nextStart ==
           IF fresh THEN NoFocus
           ELSE IF inputKind = "wheel" \/ continues THEN s.startFocus
           ELSE s.landingFocus
         nextFocusAtStart ==
           IF fresh THEN s.focus
           ELSE IF inputKind = "wheel" \/ continues THEN s.focusAtStart
           ELSE s.focus
         nextTrueAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF continues /\ ~s.staleLift THEN s.trueAnchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE s.stripPos
         nextTrueFocus ==
           IF fresh THEN s.focus
           ELSE IF continues /\ ~s.staleLift THEN s.trueFocus
           ELSE IF s.landingFocus # NoFocus THEN s.landingFocus
           ELSE IF s.staleLift /\ s.stripSettles THEN s.stripPos
           ELSE s.focus
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = IF inputKind = "gesture" THEN "active" ELSE @,
          !.handOwner = IF inputKind = "gesture" THEN "strip" ELSE @,
          !.scrollClaim = IF inputKind = "gesture" THEN "nobody" ELSE @,
          !.swipePhase = "tracking",
          !.scrollInput = inputKind,
          !.fingersDown = (inputKind = "gesture"),
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover,
          !.stripPos = NextPos(s.stripPos),
          !.anchor = nextAnchor,
          !.settleTarget = NoPos,
          !.startFocus = nextStart,
          !.focusAtStart = nextFocusAtStart,
          !.landingFocus = NoFocus,
          !.trueAnchor = nextTrueAnchor,
          !.trueFocus = nextTrueFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
          !.manualOffset = nextManual,
          !.repositionActive = FALSE
        ]

\* `Event::TouchpadUp` (`SwipeEnd::Lifted`): ends `SwipeAccumulator`, clears
\* `fingers_down`, and opens `RETOUCH_WINDOW` (40ms) when lifting from an
\* active swipe.
LiftFingers ==
  /\ (s.fingersDown \/ s.accState = "active")
  /\ s' = [s EXCEPT
       !.accState = "idle",
       !.fingersDown = FALSE,
       !.retouchReady = (s.swipePhase = "tracking" /\ s.fingersDown),
       !.staleLift = FALSE
     ]

\* Dropped lift report (`Ended` never arrived while `fingers_down` stayed TRUE):
\* more than `SWIPE_RETOUCH_WINDOW` later, a new hand touches down (`all_began`).
\* `Gestures::follow_hand` emits a late `TouchpadUp`, clears `SwipeAccumulator`
\* retouch, resets `Hand`, and begins arming the new hand.
\* In `e7d1e5b0` (`BugDroppedLiftMerges`), `ecs/scroll.rs` stamps `lifted_at = now`
\* and `swiping_timeout` clears `is_user_swiping` after `settle_strip` ran, leaving
\* `settle = None` and `retouchReady = TRUE` so the new hand's `TouchpadDown`
\* erroneously satisfies `continues_swipe`.
DroppedLiftNewHand ==
  /\ s.swipePhase = "tracking"
  /\ s.fingersDown
  /\ s.accState = "active"
  /\ s.inputsLeft > 0
  /\ IF BugDroppedLiftMerges
     THEN s' = [s EXCEPT
            !.inputsLeft = @ - 1,
            !.accState = "arming",
            !.handOwner = "undecided",
            !.swipePhase = "coasting",
            !.fingersDown = FALSE,
            !.retouchReady = TRUE,
            !.staleLift = TRUE,
            !.heldTick = 0,
            !.settleTick = 0
          ]
     ELSE s' = [s EXCEPT
            !.inputsLeft = @ - 1,
            !.accState = "arming",
            !.handOwner = "undecided",
            !.swipePhase = IF s.stripSettles THEN "settling" ELSE "coasting",
            !.fingersDown = FALSE,
            !.retouchReady = FALSE,
            !.staleLift = FALSE,
            !.heldTick = 0,
            !.settleTick = 0,
            !.settleTarget = IF s.stripSettles THEN s.stripPos ELSE NoPos,
            !.landingFocus = IF s.stripSettles THEN s.stripPos ELSE NoFocus
          ]

\* `Event::SwipeCancel` (`Cancelled::Later` -> `take_back_swipe` in `scroll.rs`):
\* emitted when a 4th finger joins mid-swipe (`SwipeSampleOutcome::Outnumbered`
\* or `SwipeEnd::Outnumbered`), when the overview swipe takes ownership, or when
\* > strip fingers reappear within `SWIPE_RETOUCH_WINDOW` after a flicker.
\* Sends the strip to `settling` with `scroll.settle = Some(scroll.anchor)` and
\* `scroll.landing_focus = scroll.start.or(scroll.focus_at_start)`.
SwipeCancel(newOwner) ==
  /\ newOwner \in {"too_many", "overview"}
  /\ \/ (s.accState = "active" /\ s.swipePhase = "tracking" /\ s.scrollInput = "gesture")
     \/ (s.handOwner = "strip" /\ s.retouchReady /\ s.swipePhase \in {"tracking", "coasting", "settling"} /\ s.scrollInput = "gesture")
     \/ (s.handOwner = "strip" /\ s.retouchReady /\ s.swipePhase = "idle")
  /\ LET nextTarget ==
           IF Mutant = "cancel_lands_like_lift" THEN s.stripPos ELSE s.anchor
         nextFocus ==
           IF Mutant = "cancel_lands_like_lift" THEN s.stripPos
           ELSE IF Mutant = "cancel_ignores_earlier_focus" THEN s.focusAtStart
           ELSE IF s.startFocus # NoFocus THEN s.startFocus
           ELSE s.focusAtStart
     IN IF s.swipePhase = "idle"
        THEN \* `Scrolling` was already removed before `SwipeCancel` arrived (Bug 2).
             s' = [s EXCEPT
               !.accState = "rejected",
               !.handOwner = newOwner,
               !.scrollClaim = "nobody",
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.cancelExpectedPos = s.trueAnchor,
               !.cancelExpectedFocus = s.trueFocus
             ]
        ELSE s' = [s EXCEPT
               !.accState = "rejected",
               !.handOwner = newOwner,
               !.scrollClaim = "nobody",
               !.swipePhase = "settling",
               !.fingersDown = FALSE,
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.heldTick = 0,
               !.settleTick = 0,
               !.settleTarget = nextTarget,
               !.landingFocus = nextFocus,
               !.cancelExpectedPos = s.trueAnchor,
               !.cancelExpectedFocus = s.trueFocus
             ]

\* `continues_swipe` + `begin_or_retouch` (miri#494): edge-flicker retouch
\* within `SWIPE_RETOUCH_WINDOW` resumes `Active` without re-arming or
\* resetting swipe origin/anchor/velocity.
RetouchContinue ==
  /\ s.swipePhase = "tracking"
  /\ ~s.fingersDown
  /\ s.retouchReady
  /\ ~s.staleLift
  /\ s.accState = "idle"
  /\ s.handOwner = "strip"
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
\* In `e7d1e5b0` (`BugInstantSettleDropsCancel`), `swiping_timeout` checks
\* `last_event` rather than `lifted_at`, so under Reduce Motion (`instantSettle`)
\* it can fire while `gesture.rs`'s 40ms retouch window is still open.
SwipePauseToCoast(directSettle) ==
  /\ s.swipePhase = "tracking"
  /\ directSettle \in BOOLEAN
  /\ (directSettle => s.stripSettles)
  /\ (~s.fingersDown \/ (s.heldTick >= HeldFingersLimit /\ Mutant # "drop_held_fingers_timeout"))
  /\ LET keepRetouch == s.instantSettle /\ s.retouchReady /\ BugInstantSettleDropsCancel
     IN s' = [s EXCEPT
          !.accState = IF s.fingersDown THEN "idle" ELSE @,
          !.swipePhase = IF directSettle THEN "settling" ELSE "coasting",
          !.fingersDown = FALSE,
          !.retouchReady = keepRetouch,
          !.heldTick = 0,
          !.settleTick = 0,
          !.settleTarget = IF directSettle THEN s.stripPos ELSE NoPos,
          !.landingFocus = IF directSettle THEN s.stripPos ELSE NoFocus
        ]

\* `apply_inertia` + `apply_snap_force` + `swiping_timeout` / `settle_strip`:
\* either enters `SettleEase` settling (when `stripSettles`) or decays below
\* `MIN_VELOCITY_PX` and finishes to `idle` (handing any `CoverSwipe` off to a
\* landing `CoverSlide`).
CoastStep(finishNow) ==
  /\ s.swipePhase = "coasting"
  /\ finishNow \in BOOLEAN
  /\ (~finishNow => s.stripSettles)
  /\ IF finishNow
     THEN s' = [s EXCEPT
            !.swipePhase = "idle",
            !.scrollInput = "none",
            !.retouchReady = FALSE,
            !.staleLift = FALSE,
            !.settleTick = 0,
            !.settleTarget = NoPos,
            !.landingFocus = NoFocus,
            !.coverState = IF @ = "swipe" THEN "slide" ELSE @
          ]
     ELSE s' = [s EXCEPT
            !.swipePhase = "settling",
            !.retouchReady = FALSE,
            !.staleLift = FALSE,
            !.settleTick = 0,
            !.settleTarget = s.stripPos,
            !.landingFocus = s.stripPos
          ]

\* `settle_strip`: advances `SettleEase` (or settles immediately when
\* `instantSettle` / `!has_animation_speed()`) until landing, applying
\* `settleTarget` and `landingFocus` and handing any `CoverSwipe` to `CoverSlide`.
\* `settles()` is TRUE whenever `scroll.settle.is_some()` (including after
\* `SwipeCancel` on an `auto_center` or fullscreen strip).
\* Mutant "cancel_never_settles" omits `scroll.settle.is_some()` from `settles()`.
\* Mutant "wedge_settle_ease" stalls `SettleEase` before reaching completion.
SettleStep ==
  /\ s.swipePhase = "settling"
  /\ (Mutant = "cancel_never_settles" => s.stripSettles)
  /\ IF Mutant = "wedge_settle_ease" /\ ~s.instantSettle
     THEN /\ s.settleTick + 1 < SettleTicks
          /\ s' = [s EXCEPT !.settleTick = @ + 1]
     ELSE IF s.instantSettle \/ s.settleTick + 1 >= SettleTicks
          THEN LET keepRetouch == s.instantSettle /\ s.retouchReady /\ BugInstantSettleDropsCancel
               IN s' = [s EXCEPT
                    !.swipePhase = "idle",
                    !.scrollInput = "none",
                    !.retouchReady = keepRetouch,
                    !.staleLift = FALSE,
                    !.settleTick = 0,
                    !.stripPos = IF s.settleTarget # NoPos THEN s.settleTarget ELSE @,
                    !.focus = IF s.landingFocus # NoFocus THEN s.landingFocus ELSE @,
                    !.settleTarget = NoPos,
                    !.landingFocus = NoFocus,
                    !.coverState = IF @ = "swipe" THEN "slide" ELSE @
                  ]
          ELSE s' = [s EXCEPT !.settleTick = @ + 1]

\* Retouch window expires after an instant settle already cleared `Scrolling`.
ExpireRetouch ==
  /\ s.swipePhase = "idle"
  /\ s.retouchReady
  /\ s' = [s EXCEPT
       !.retouchReady = FALSE,
       !.staleLift = FALSE,
       !.handOwner = "undecided"
     ]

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
          !.staleLift = FALSE,
          !.heldTick = nextHeld,
          !.settleTick = nextSettle,
          !.settleTarget = IF keepScrolling THEN @ ELSE NoPos,
          !.landingFocus = IF keepScrolling THEN @ ELSE NoFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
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
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.settleTarget = NoPos,
          !.landingFocus = NoFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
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
          !.handOwner = "undecided",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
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
          !.handOwner = "undecided",
          !.swipePhase = "idle",
          !.scrollInput = "none",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.settleTarget = NoPos,
          !.landingFocus = NoFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
          !.coverState = nextCover
        ]

Next ==
  \/ InputBeginArming
  \/ (\E out \in BOOLEAN : InputRejectArming(out))
  \/ InputEndRejected
  \/ (\E cov \in BOOLEAN : InputCommitGesture(cov))
  \/ SameBatchCommitAndCancel
  \/ TapReset
  \/ (\E kind \in {"gesture", "wheel"}, cov \in BOOLEAN : StartSwipe(kind, cov))
  \/ LiftFingers
  \/ DroppedLiftNewHand
  \/ (\E owner \in {"too_many", "overview"} : SwipeCancel(owner))
  \/ RetouchContinue
  \/ HeldTick
  \/ (\E direct \in BOOLEAN : SwipePauseToCoast(direct))
  \/ (\E finish \in BOOLEAN : CoastStep(finish))
  \/ SettleStep
  \/ ExpireRetouch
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
  \/ ExpireRetouch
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

\* After a `SwipeCancel`, once the strip comes to rest it sits at the place
\* from before the cancelled swipe (including the target of an earlier
\* unfinished swipe), and focus is either on the window that earlier swipe was
\* heading for or unchanged from before the cancelled swipe.
CancelRestoresAnchorAndFocus ==
  (s.cancelExpectedPos # NoPos /\ s.swipePhase = "idle") =>
    /\ s.stripPos = s.cancelExpectedPos
    /\ s.focus = s.cancelExpectedFocus

\* Liveness: every active swipe, coasting phase, `SettleEase`, or cover
\* handoff eventually settles or cancels back to idle with no cover left up.
SettlingEventuallyIdle ==
  (s.swipePhase # "idle" \/ s.coverState # "none") ~> (s.swipePhase = "idle" /\ s.coverState = "none")

=============================================================================
