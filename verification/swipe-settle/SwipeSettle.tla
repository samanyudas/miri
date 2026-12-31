---------------------------- MODULE SwipeSettle ----------------------------
(***************************************************************************)
(* Continuous swipe, coasting, settling, swipe-cancel, scroll ownership,   *)
(* and cover-swipe handoff state machine in Paneru (Miri always strips     *)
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
(*    `TooMany`) and single-owner `Scroll` (`ScrollClaim`, `app_waits`) in *)
(*    `platform/input/gesture.rs`                                          *)
(*  - `Contacts` + `Swipe` (`Arming`, `Active`, `Rejected`),               *)
(*    `SwipeSampleOutcome::Outnumbered`, `Event::TouchpadRetouch`,         *)
(*    `Event::TouchpadLost`, `RETOUCH_WINDOW`, and `Gestures::reset` in    *)
(*    `platform/input/swipe.rs` and `gesture.rs`                           *)
(*  - `Scrolling` (`ScrollInput::{Gesture, Wheel}`), `RETOUCH_WINDOW`      *)
(*    gating in `swiping_timeout`, `HELD_FINGERS_TIMEOUT` fallback for     *)
(*    dropped lifts, inertia coasting, `SettleEase` settling,              *)
(*    `SwipeCancel` (`take_back_swipe`, `began_here` / `taken_back`,       *)
(*    `Touch::{New, Again}`, `Lift::{Reported, Lost}`, `touch_down`        *)
(*    resolving `settle_place`, `held_to_ends` clamping after a window     *)
(*    closes mid-swipe, `settles` with `scroll.settle.is_some()`),         *)
(*    `ManualStripOffset` clearing, `CoverSwipe` -> `CoverSlide` handoff / *)
(*    abort, and uncovered `Scrolling` vs `RepositionMarker`               *)
(***************************************************************************)
EXTENDS Integers

CONSTANT Mutant  \* "none" models the code; negative mutants replay real bug classes.

Mutants == {
  "none",
  "drop_held_fingers_timeout",
  "wedge_settle_ease",
  "keep_manual_offset_on_swipe",
  "orphan_cover_swipe_on_cancel",
  "keep_scrolling_on_keyboard_reposition",
  "stale_anchor_on_cancel",
  "unclamped_anchor_on_cancel",
  "dropped_lift_merges_next_swipe",
  "instant_settle_drops_cancel",
  "cancel_lands_like_lift",
  "cancel_ignores_earlier_focus",
  "same_batch_cancel_aborts_settle",
  "lift_and_cancel_in_batch_aborts_settle",
  "double_cancel_in_batch_aborts_settle",
  "cancel_never_settles",
  "swallow_app_scroll_end",
  "stale_claim_steals_app_momentum"
}
ASSUME Mutant \in Mutants

MaxInputs == 3          \* Bounded user/environment interrupts per episode for liveness
HeldFingersLimit == 2   \* Abstract HELD_FINGERS_TIMEOUT ticks (2s in scroll.rs)
SettleTicks == 2        \* Abstract SettleEase steps (bounded by MAX_STEP_SECS)
NoPos == -1             \* Sentinel for unset settle/expected position
NoFocus == -1           \* Sentinel for unset focus target

Min(a, b) == IF a < b THEN a ELSE b
NextPos(p, hi) == IF p < hi THEN p + 1 ELSE hi

VARIABLE s
vars == <<s>>

Init ==
  \E initManual \in BOOLEAN, stripSettles \in BOOLEAN, instantSettle \in BOOLEAN, initPos \in {0, 1} :
    s = [
      \* Active workspace/Space (0 -> 1 on SpaceOrWorkspaceSwitch).
      workspace |-> 0,
      inputsLeft |-> MaxInputs,
      \* Whether `settles()` is normally TRUE without an explicit settle target
      \* (FALSE models `auto_center` without `window_landing`, or fullscreen).
      stripSettles |-> stripSettles,
      \* Whether `!has_animation_speed()` (Reduce Motion / strip animation off).
      instantSettle |-> instantSettle,
      \* Trackpad `Swipe` (`idle`/`arming`/`active`/`rejected`) and `Hand` / `Scroll`
      \* (`platform/input/swipe.rs`, `platform/input/gesture.rs`).
      accState |-> "idle",
      handOwner |-> "undecided",
      scrollClaim |-> "none",
      \* Continuous trackpad `ScrollWheel` lifecycle (`Scroll` in `input/gesture.rs`):
      \* "idle", "app_active", "app_taken", "app_momentum", "claimed_active", "claimed_momentum".
      scrollState |-> "idle",
      \* Real app state: TRUE if the app received `Began` / `MomentumBegin` and has not yet
      \* received its matching `Ended` / `Cancelled` / `MomentumEnd`.
      appWaiting |-> FALSE,
      \* Swipe / coasting / settling state (`Scrolling` + `SettleEase` + `CoverSwipe`).
      swipePhase |-> "idle",
      scrollInput |-> "none",
      fingersDown |-> FALSE,
      retouchReady |-> FALSE,
      \* TRUE when a dropped lift (`Event::TouchpadLost`) was followed by a new hand.
      staleLift |-> FALSE,
      heldTick |-> 0,
      settleTick |-> 0,
      coverState |-> "none",
      \* Abstract strip column positions and focus (0..maxValidPos), plus Scrolling fields.
      maxValidPos |-> 2,
      stripPos |-> initPos,
      focus |-> initPos,
      anchor |-> initPos,
      settleTarget |-> NoPos,
      startFocus |-> NoFocus,
      focusAtStart |-> initPos,
      landingFocus |-> NoFocus,
      \* Real-world place and focus that a cancel of the current gesture must
      \* restore (independent of Paneru's own `anchor` / `startFocus` fields).
      trueAnchor |-> initPos,
      trueFocus |-> initPos,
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

\* Fingers touch down on the trackpad and begin arming (`Swipe::sample`).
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
       !.scrollClaim = IF outnumbered THEN "not_miri" ELSE @,
       !.scrollState = IF outnumbered /\ @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @
     ]

\* Rejected touch set lifts (`Ended`) and returns `Swipe` to `Idle`.
InputEndRejected ==
  /\ s.accState = "rejected"
  /\ s' = [s EXCEPT
       !.accState = "idle",
       !.handOwner = "undecided"
     ]

\* `Swipe::commit` commits a horizontal gesture, emitting `Event::TouchpadDown`
\* + `Event::Swipe` into the ECS. `swipe_gesture` clears `ManualStripOffset` and
\* calls `touch_down(Touch::New, ...)`, resolving `settle_place` for any prior
\* unsettled scroll before starting the new swipe.
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
\* Mutant "stale_anchor_on_cancel" leaves `anchor` stale when catching a
\* coasting / pre-settle strip (`settleTarget = NoPos`).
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
                      /\ (~s.staleLift \/ Mutant = "dropped_lift_merges_next_swipe")
         nextAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF continues THEN s.anchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE IF Mutant = "stale_anchor_on_cancel" THEN s.anchor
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
         nextScrollState ==
           IF s.scrollState \in {"app_active", "app_momentum"} THEN "app_taken"
           ELSE s.scrollState
     IN s' = [s EXCEPT
          !.accState = "active",
          !.handOwner = "strip",
          !.scrollClaim = "nobody",
          !.scrollState = nextScrollState,
          !.swipePhase = "tracking",
          !.scrollInput = "gesture",
          !.fingersDown = TRUE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover,
          !.stripPos = NextPos(s.stripPos, s.maxValidPos),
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

\* A touch-down (`Event::TouchpadDown`) and a cancel (`Event::SwipeCancel`) in
\* one ECS batch (`began_here` / `taken_back` in `collect_swipe_batch`), with or
\* without an intervening lift (`TouchpadUp`) or a second `SwipeCancel`:
\* changes nothing unless the swipe continued an earlier one (`TouchpadRetouch`).
\* Mutants:
\*  - "same_batch_cancel_aborts_settle": `[Down, Swipe, Cancel]` aborts an earlier settle.
\*  - "lift_and_cancel_in_batch_aborts_settle": `[Down, Swipe, Up, Cancel]` is
\*    misclassified as cancelling an earlier swipe and aborts an earlier settle.
\*  - "double_cancel_in_batch_aborts_settle": `[Down, Swipe, Cancel, Cancel]`
\*    lets the second cancel abort an earlier settle.
SameBatchCommitAndCancel(batchKind) ==
  /\ batchKind \in {"down_cancel", "down_lift_cancel", "down_double_cancel"}
  /\ s.accState = "arming"
  /\ s.handOwner \in {"undecided", "strip"}
  /\ s.inputsLeft > 0
  /\ LET hasGestureScroll == s.swipePhase # "idle" /\ s.scrollInput = "gesture"
         continues == hasGestureScroll /\ s.settleTarget = NoPos /\ s.retouchReady
                      /\ (~s.staleLift \/ Mutant = "dropped_lift_merges_next_swipe")
         bugAborts ==
           \/ (batchKind = "down_cancel" /\ Mutant = "same_batch_cancel_aborts_settle")
           \/ (batchKind = "down_lift_cancel" /\ Mutant = "lift_and_cancel_in_batch_aborts_settle")
           \/ (batchKind = "down_double_cancel" /\ Mutant = "double_cancel_in_batch_aborts_settle")
         takesBack == hasGestureScroll /\ (continues \/ bugAborts)
         expectedPos ==
           IF s.staleLift THEN s.stripPos
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE s.trueAnchor
         expectedFocus ==
           IF s.staleLift THEN (IF s.stripSettles THEN s.stripPos ELSE s.focus)
           ELSE IF s.landingFocus # NoFocus THEN s.landingFocus
           ELSE IF s.settleTarget # NoPos THEN s.focus
           ELSE s.trueFocus
         nextTarget ==
           IF Mutant = "unclamped_anchor_on_cancel" THEN s.anchor ELSE Min(s.anchor, s.maxValidPos)
         nextLandingFocus ==
           IF s.startFocus # NoFocus THEN s.startFocus ELSE s.focusAtStart
     IN IF takesBack
        THEN s' = [s EXCEPT
               !.inputsLeft = @ - 1,
               !.accState = "rejected",
               !.handOwner = "too_many",
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @,
               !.swipePhase = "settling",
               !.fingersDown = FALSE,
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.heldTick = 0,
               !.settleTick = 0,
               !.settleTarget = nextTarget,
               !.landingFocus = nextLandingFocus,
               !.cancelExpectedPos = expectedPos,
               !.cancelExpectedFocus = expectedFocus
             ]
        ELSE s' = [s EXCEPT
               !.inputsLeft = @ - 1,
               !.accState = "rejected",
               !.handOwner = "too_many",
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @
             ]

\* `InputHandler::reset_tap_state` -> `Gestures::reset`:
\* ends active swipe (`TouchpadUp`), clears retouch memory, and clears `Scroll`.
TapReset ==
  /\ (s.accState # "idle" \/ s.retouchReady)
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "idle",
       !.handOwner = "undecided",
       !.scrollClaim = "none",
       !.fingersDown = FALSE,
       !.retouchReady = FALSE,
       !.staleLift = FALSE
     ]

(***************************************************************************)
(* Single-owner trackpad scroll (`Gestures::scroll` in `input/gesture.rs`) *)
(***************************************************************************)

\* A fresh continuous `ScrollWheel` (`Began` / `MayBegin`) starts on the trackpad.
\* It takes one owner from `Began` to the end of its momentum: if a swipe hand is
\* active and claiming scrolls it belongs to that claim, otherwise to the app.
ScrollBegin ==
  /\ s.scrollState = "idle"
  /\ ~s.appWaiting
  /\ s.inputsLeft > 0
  /\ LET swipes == s.accState = "active" \/ s.handOwner = "too_many"
         claimed == swipes /\ s.scrollClaim # "none"
         nextClaim ==
           IF claimed THEN s.scrollClaim
           ELSE IF Mutant = "stale_claim_steals_app_momentum" THEN s.scrollClaim
           ELSE "none"
         nextState == IF claimed THEN "claimed_active" ELSE "app_active"
         appGetsBegin == ~claimed \/ s.scrollClaim = "not_miri"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.scrollState = nextState,
          !.scrollClaim = nextClaim,
          !.appWaiting = appGetsBegin
        ]

\* `ScrollWheel` `Ended` / `Cancelled`: if an app saw `Began` (`app_waits`),
\* `Gestures::scroll` passes the end through (`ScrollClaim::NotMiri`) even if a
\* swipe took over mid-scroll, then optionally enters momentum.
\* Mutant "swallow_app_scroll_end" drops `Ended` when a swipe took over, leaving
\* `appWaiting = TRUE` after the scroll ends.
ScrollEnd(hasMomentum) ==
  /\ s.scrollState \in {"app_active", "app_taken", "claimed_active"}
  /\ hasMomentum \in BOOLEAN
  /\ LET swallowedEnd == s.scrollState = "app_taken" /\ Mutant = "swallow_app_scroll_end"
         nextAppWaiting ==
           IF swallowedEnd THEN s.appWaiting
           ELSE IF hasMomentum /\ s.scrollState = "app_active" /\ s.scrollClaim = "none" THEN TRUE
           ELSE IF hasMomentum /\ s.scrollState = "claimed_active" /\ s.scrollClaim = "not_miri" THEN TRUE
           ELSE FALSE
         nextState ==
           IF ~hasMomentum THEN "idle"
           ELSE IF s.scrollState = "app_active" THEN "app_momentum"
           ELSE "claimed_momentum"
     IN s' = [s EXCEPT
          !.scrollState = nextState,
          !.appWaiting = nextAppWaiting
        ]

\* `ScrollWheel` `CG_MOMENTUM_PHASE_END`: finishes momentum cleanly and delivers
\* the end if the app was waiting.
ScrollMomentumEnd ==
  /\ s.scrollState \in {"app_momentum", "claimed_momentum"}
  /\ s' = [s EXCEPT
       !.scrollState = "idle",
       !.appWaiting = FALSE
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
                      /\ (~s.staleLift \/ Mutant = "dropped_lift_merges_next_swipe")
         nextAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF inputKind = "wheel" THEN s.anchor
           ELSE IF continues THEN s.anchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE IF Mutant = "stale_anchor_on_cancel" THEN s.anchor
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
         nextScrollState ==
           IF inputKind = "gesture" /\ s.scrollState \in {"app_active", "app_momentum"}
           THEN "app_taken"
           ELSE s.scrollState
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = IF inputKind = "gesture" THEN "active" ELSE @,
          !.handOwner = IF inputKind = "gesture" THEN "strip" ELSE @,
          !.scrollClaim = IF inputKind = "gesture" THEN "nobody" ELSE @,
          !.scrollState = nextScrollState,
          !.swipePhase = "tracking",
          !.scrollInput = inputKind,
          !.fingersDown = (inputKind = "gesture"),
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover,
          !.stripPos = NextPos(s.stripPos, s.maxValidPos),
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

\* A rightmost window closes during a swipe/coast/settle (`Event::WindowDestroyed`),
\* shrinking the strip's valid range (`maxValidPos`) so an earlier saved `anchor`
\* may now lie past the strip's valid end.
WindowClosed(newMax) ==
  /\ s.swipePhase # "idle"
  /\ s.maxValidPos > 0
  /\ newMax \in 0..(s.maxValidPos - 1)
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.maxValidPos = newMax,
       !.stripPos = Min(@, newMax),
       !.focus = Min(@, newMax),
       !.settleTarget = IF @ # NoPos THEN Min(@, newMax) ELSE NoPos,
       !.startFocus = IF @ # NoFocus THEN Min(@, newMax) ELSE NoFocus,
       !.focusAtStart = Min(@, newMax),
       !.landingFocus = IF @ # NoFocus THEN Min(@, newMax) ELSE NoFocus,
       !.trueFocus = Min(@, newMax),
       !.cancelExpectedFocus = IF @ # NoFocus THEN Min(@, newMax) ELSE NoFocus
     ]

\* `Event::TouchpadUp` (`SwipeSampleOutcome::Ended`): ends active `Swipe`,
\* clears `fingers_down`, and opens `RETOUCH_WINDOW` (40ms) when lifting from an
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
\* more than `RETOUCH_WINDOW` later, a new hand touches down.
\* `Gestures::step` emits `Event::TouchpadLost`; `lift_fingers` stamps
\* `lifted_at = Some(last_event)` so `swiping_timeout` ends the old swipe without
\* opening a fresh retouch window, and a later `TouchpadDown` is always `Touch::New`.
\* Mutant "dropped_lift_merges_next_swipe" stamps `lifted_at = now` and leaves
\* `retouchReady = TRUE` so the new hand merges into the old swipe.
DroppedLiftNewHand ==
  /\ s.swipePhase = "tracking"
  /\ s.fingersDown
  /\ s.accState = "active"
  /\ s.inputsLeft > 0
  /\ IF Mutant = "dropped_lift_merges_next_swipe"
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

\* `Event::SwipeCancel` (`take_back_swipe` in `scroll.rs`):
\* emitted when an extra finger joins mid-swipe (`SwipeSampleOutcome::Outnumbered`),
\* when the overview swipe takes ownership, or when > strip fingers reappear within
\* `RETOUCH_WINDOW` after a flicker.
\* Sends the strip to `settling` with `held_to_ends` clamping `scroll.settle` to
\* current valid bounds and `scroll.landing_focus = scroll.start.or(scroll.focus_at_start)`.
\* Mutants:
\*  - "unclamped_anchor_on_cancel": uses `s.anchor` without clamping to `maxValidPos`.
\*  - "cancel_lands_like_lift": settles onto pulled `stripPos` instead of `anchor`.
\*  - "cancel_ignores_earlier_focus": uses `focusAtStart` instead of `startFocus`.
SwipeCancel(newOwner) ==
  /\ newOwner \in {"too_many", "overview"}
  /\ \/ (s.accState = "active" /\ s.swipePhase = "tracking" /\ s.scrollInput = "gesture")
     \/ (s.handOwner = "strip" /\ s.retouchReady /\ s.swipePhase \in {"tracking", "coasting", "settling"} /\ s.scrollInput = "gesture")
     \/ (s.handOwner = "strip" /\ s.retouchReady /\ s.swipePhase = "idle")
  /\ LET clampedAnchor ==
           IF Mutant = "unclamped_anchor_on_cancel" THEN s.anchor ELSE Min(s.anchor, s.maxValidPos)
         nextTarget ==
           IF Mutant = "cancel_lands_like_lift" THEN s.stripPos ELSE clampedAnchor
         nextFocus ==
           IF Mutant = "cancel_lands_like_lift" THEN s.stripPos
           ELSE IF Mutant = "cancel_ignores_earlier_focus" THEN s.focusAtStart
           ELSE IF s.startFocus # NoFocus THEN s.startFocus
           ELSE s.focusAtStart
     IN IF s.swipePhase = "idle"
        THEN \* `Scrolling` was already removed before `SwipeCancel` arrived (`instant_settle_drops_cancel`).
             s' = [s EXCEPT
               !.accState = "rejected",
               !.handOwner = newOwner,
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @,
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.cancelExpectedPos = s.trueAnchor,
               !.cancelExpectedFocus = s.trueFocus
             ]
        ELSE s' = [s EXCEPT
               !.accState = "rejected",
               !.handOwner = newOwner,
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @,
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

\* `Event::TouchpadRetouch` (`Touch::Again` in `touch_down`, miri#494): edge-flicker
\* retouch within `RETOUCH_WINDOW` resumes `Active` without re-arming or resetting
\* swipe origin/anchor/velocity.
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

\* `swiping_timeout`: waits until at least `RETOUCH_WINDOW` (40ms) after `lifted_at`
\* AND `idle_threshold` (after lift / wheel pause) or `HELD_FINGERS_TIMEOUT` (if lift
\* was dropped) elapses, then transitions to `coasting` or `settling`.
\* Mutant "drop_held_fingers_timeout" never fires timeout while `fingersDown` is TRUE.
\* Mutant "instant_settle_drops_cancel" fires before `RETOUCH_WINDOW` closes under
\* Reduce Motion (`instantSettle`), letting instant `settle_strip` remove `Scrolling`
\* before a returning `SwipeCancel` arrives.
SwipePauseToCoast(directSettle) ==
  /\ s.swipePhase = "tracking"
  /\ directSettle \in BOOLEAN
  /\ (directSettle => s.stripSettles)
  /\ (~s.fingersDown \/ (s.heldTick >= HeldFingersLimit /\ Mutant # "drop_held_fingers_timeout"))
  /\ LET keepRetouch == s.instantSettle /\ s.retouchReady /\ Mutant = "instant_settle_drops_cancel"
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
\* `held_to_ends`-clamped `settleTarget` and `landingFocus` and handing any
\* `CoverSwipe` to `CoverSlide`.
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
          THEN LET keepRetouch == s.instantSettle /\ s.retouchReady /\ Mutant = "instant_settle_drops_cancel"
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

\* `Event::ConfigRefresh`: finishes incompatible active strip swipe (`TouchpadUp`),
\* resets `Owner::Strip` to `Undecided`, and aborts disabled covers.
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
  \/ (\E bk \in {"down_cancel", "down_lift_cancel", "down_double_cancel"} : SameBatchCommitAndCancel(bk))
  \/ TapReset
  \/ ScrollBegin
  \/ (\E mom \in BOOLEAN : ScrollEnd(mom))
  \/ ScrollMomentumEnd
  \/ (\E kind \in {"gesture", "wheel"}, cov \in BOOLEAN : StartSwipe(kind, cov))
  \/ (\E nm \in 0..1 : WindowClosed(nm))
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
  \/ (\E mom \in BOOLEAN : ScrollEnd(mom))
  \/ ScrollMomentumEnd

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

\* After a `SwipeCancel`, once the strip comes to rest it sits at a place that
\* is valid for the strip as it is now (`<= maxValidPos`) and matches the place
\* from before the cancelled swipe (including the target of an earlier
\* unfinished swipe, clamped to current bounds), and focus goes to the window
\* that earlier swipe was heading for or stays unchanged.
CancelRestoresAnchorAndFocus ==
  (s.cancelExpectedPos # NoPos /\ s.swipePhase = "idle") =>
    /\ s.stripPos <= s.maxValidPos
    /\ s.stripPos = Min(s.cancelExpectedPos, s.maxValidPos)
    /\ s.focus = s.cancelExpectedFocus

\* A trackpad scroll has one owner from begin to the end of its momentum, and
\* an app that received `Began` / `MomentumBegin` always receives its matching
\* end before the scroll finishes (even if a swipe took over mid-scroll).
ScrollHasOneOwnerAndBalancedEnd ==
  /\ (s.scrollState = "idle" => ~s.appWaiting)
  /\ (s.scrollState = "app_momentum" => s.scrollClaim = "none")

\* Liveness: every active swipe, coasting phase, `SettleEase`, or cover
\* handoff eventually settles or cancels back to idle with no cover left up.
SettlingEventuallyIdle ==
  (s.swipePhase # "idle" \/ s.coverState # "none") ~> (s.swipePhase = "idle" /\ s.coverState = "none")

=============================================================================
