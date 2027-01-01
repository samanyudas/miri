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
(* Two worlds keep the state space small:                                  *)
(*  - "single": hand ownership (`Gestures`, `Hand`, `Owner::{Undecided,    *)
(*    Strip, Overview, TooMany}`), single-owner `Scroll` (`claim_of_many`, *)
(*    `app_waits`, persistent palm never stealing a two-finger scroll),    *)
(*    per-contact `Role::{New, Resting, Finger, Beside}` / `Role::after` / *)
(*    `Contacts::{are_replaced, is_outnumbered}`, `Swipe` (`Arming`,       *)
(*    `Active`, `Rejected`), `TouchpadRetouch` (also after settle began or *)
(*    landed), `TouchpadLost`, `HELD_FINGERS_TIMEOUT`, held-still lifts    *)
(*    making no flick (also when all fingers lift in one report), coasting,*)
(*    `SettleEase` settling with no 40 ms pre-settle wait, `LatestSwipe` / *)
(*    `SwipeNote` (`take_back`, `way_back`, `drop_note_on_focus`,          *)
(*    `drop_note_of_unshown_strip`), `SwipeCancel` (also when already      *)
(*    coasting, settling, or landed, with or without animation, and in the *)
(*    same batch as a lift), `held_to_ends` clamping on settle and on      *)
(*    mid-cancel Space switch (`land_unshown_strips`), `ManualStripOffset` *)
(*    clearing, `CoverSwipe` -> `CoverSlide` handoff / abort, and          *)
(*    uncovered `Scrolling` vs `RepositionMarker`.                         *)
(*  - "two_strips": two displays/strips ("A" and "B") sharing one          *)
(*    `LatestSwipe` note, checking that a cancel changes only the strip    *)
(*    that the latest swipe moved, changes nothing when the latest         *)
(*    touch-down moved no strip (such as a vertical swipe on another       *)
(*    display), and preserves the note when both strips land in one frame. *)
(***************************************************************************)
EXTENDS Integers

CONSTANT Mutant
\* "none" follows the reviewed engine, including the counterexamples in
\* README.md. "fix_all" checks the reference behavior. Negative runs start
\* from that reference so a known break cannot mask a surviving mutant.
Mutants == {
  "none",
  "fix_all",
  "earlier_cancel_refocuses_new_strip",
  "drop_held_fingers_timeout",
  "wedge_settle_ease",
  "keep_manual_offset_on_swipe",
  "orphan_cover_swipe_on_cancel",
  "keep_scrolling_on_keyboard_reposition",
  "stale_anchor_on_cancel",
  "unclamped_anchor_on_cancel",
  "unclamped_land_on_space_switch",
  "dropped_lift_merges_next_swipe",
  "instant_settle_drops_cancel",
  "cancel_after_animated_land_dropped",
  "retouch_after_settle_resets_anchor",
  "cancel_hits_earlier_strip_after_vertical",
  "cancel_hits_other_strip",
  "other_strip_landing_clobbers_note",
  "outside_focus_drops_note",
  "reuse_landing_focus",
  "remember_unrequested_focus",
  "delayed_retouch_starts_new_swipe",
  "replace_note_after_held_landing",
  "unrelated_command_drops_note",
  "reload_resumes_old_count",
  "cancel_in_landing_focus_frame",
  "scroll_before_replacement_touches",
  "lost_lift_keeps_held_velocity",
  "cancel_lands_like_lift",
  "cancel_ignores_earlier_focus",
  "same_batch_cancel_aborts_settle",
  "lift_and_cancel_in_batch_aborts_settle",
  "double_cancel_in_batch_aborts_settle",
  "lift_in_cancel_batch_drops_cancel",
  "cancel_never_settles",
  "all_lift_after_hold_flicks",
  "swallow_app_scroll_end",
  "stale_claim_steals_app_momentum",
  "persistent_palm_steals_two_finger_scroll"
}
ASSUME Mutant \in Mutants

EngineOr(replay) == Mutant = "none" \/ Mutant = replay

MaxInputs == 3          \* Bounded user/environment interrupts per episode for liveness
HeldFingersLimit == 2   \* Abstract HELD_FINGERS_TIMEOUT ticks (2s in scroll.rs)
SettleTicks == 2        \* Abstract SettleEase steps (bounded by MAX_STEP_SECS)
NoPos == -1             \* Sentinel for unset settle/expected position
NoFocus == -1           \* Sentinel for unset focus target
Strips == {"A", "B"}    \* Two strips for cross-display cancel isolation

Min(a, b) == IF a < b THEN a ELSE b
NextPos(p, hi) == IF p < hi THEN p + 1 ELSE hi
OtherStrip(x) == IF x = "A" THEN "B" ELSE "A"

VARIABLE s
vars == <<s>>

Init ==
  \/ \E initManual \in BOOLEAN, stripSettles \in BOOLEAN, instantSettle \in BOOLEAN, initPos \in {0, 1} :
       s = [
         world |-> "single",
         \* Active workspace/Space (0 -> 1 on SpaceOrWorkspaceSwitch).
         workspace |-> 0,
         inputsLeft |-> MaxInputs,
         \* Whether `settles()` is normally TRUE without an explicit settle target
         \* (FALSE models `auto_center` without `window_landing`, or fullscreen).
         stripSettles |-> stripSettles,
         \* Whether `!has_animation_speed()` (Reduce Motion / strip animation off).
         instantSettle |-> instantSettle,
         \* Swipe state, including deciding/late while extra contacts wait.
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
         \* Real-world flag: TRUE while the active scroll began as a fresh two-finger scroll
         \* (possibly beside a persistent palm from an earlier swipe).
         twoFingerScroll |-> FALSE,
         \* Swipe / coasting / settling state (`Scrolling` + `SettleEase` + `CoverSwipe`).
         swipePhase |-> "idle",
         scrollInput |-> "none",
         fingersDown |-> FALSE,
         retouchReady |-> FALSE,
         landingFrame |-> FALSE,
         \* TRUE when a dropped lift (`Event::TouchpadLost`) was followed by a new hand.
         staleLift |-> FALSE,
         heldTick |-> 0,
         \* Real-world flag: TRUE if fingers held still before lifting on the current swipe.
         heldBeforeLift |-> FALSE,
         \* Paneru's `Scrolling.velocity != 0` (flick inertia).
         hasVelocity |-> FALSE,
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
         cancelDrifted |-> FALSE,
         \* Unused in "single" world.
         twoPos |-> [x \in Strips |-> 0],
         twoPhase |-> [x \in Strips |-> "idle"],
         twoAnchor |-> [x \in Strips |-> 0],
         twoTarget |-> [x \in Strips |-> NoPos],
         twoExpected |-> [x \in Strips |-> 0],
         twoLatestMoved |-> "none",
         twoHandSwipe |-> "none",
         \* Window identities are pairs of strip and column.
         twoFocus |-> <<"A", 0>>,
         twoFocusAtStart |-> [x \in Strips |-> <<"A", 0>>],
         twoWindow |-> [x \in Strips |-> <<"A", 0>>],
         twoLanding |-> [x \in Strips |-> <<x, 0>>],
         twoLandedOn |-> <<>>
       ]
  \/ \E instantSettle \in BOOLEAN :
       s = [
         world |-> "two_strips",
         workspace |-> 0,
         inputsLeft |-> MaxInputs,
         stripSettles |-> TRUE,
         instantSettle |-> instantSettle,
         accState |-> "idle",
         handOwner |-> "undecided",
         scrollClaim |-> "none",
         scrollState |-> "idle",
         appWaiting |-> FALSE,
         twoFingerScroll |-> FALSE,
         swipePhase |-> "idle",
         scrollInput |-> "none",
         fingersDown |-> FALSE,
         retouchReady |-> FALSE,
         landingFrame |-> FALSE,
         staleLift |-> FALSE,
         heldTick |-> 0,
         heldBeforeLift |-> FALSE,
         hasVelocity |-> FALSE,
         settleTick |-> 0,
         coverState |-> "none",
         maxValidPos |-> 2,
         stripPos |-> 0,
         focus |-> 0,
         anchor |-> 0,
         settleTarget |-> NoPos,
         startFocus |-> NoFocus,
         focusAtStart |-> 0,
         landingFocus |-> NoFocus,
         trueAnchor |-> 0,
         trueFocus |-> 0,
         cancelExpectedPos |-> NoPos,
         cancelExpectedFocus |-> NoFocus,
         manualOffset |-> FALSE,
         repositionActive |-> FALSE,
         cancelDrifted |-> FALSE,
         \* Two strips ("A" and "B") for cross-display cancel isolation.
         twoPos |-> [x \in Strips |-> 0],
         twoPhase |-> [x \in Strips |-> "idle"],
         twoAnchor |-> [x \in Strips |-> 0],
         twoTarget |-> [x \in Strips |-> NoPos],
         twoExpected |-> [x \in Strips |-> 0],
         twoLatestMoved |-> "none",
         twoHandSwipe |-> "none",
         \* Window identities are pairs of strip and column.
         twoFocus |-> <<"A", 0>>,
         twoFocusAtStart |-> [x \in Strips |-> <<"A", 0>>],
         twoWindow |-> [x \in Strips |-> <<"A", 0>>],
         twoLanding |-> [x \in Strips |-> <<x, 0>>],
         twoLandedOn |-> <<>>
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

\* A disabled axis or incoherent motion rejects this touch set. Only
\* Outnumbered gives the hand to TooMany (step_strip / give_strip_back).
InputRejectArming(outnumbered) ==
  /\ s.accState = "arming"
  /\ outnumbered \in BOOLEAN
  /\ s' = [s EXCEPT
       !.accState = "rejected",
       !.handOwner = IF outnumbered THEN "too_many" ELSE @,
       !.scrollClaim = IF outnumbered /\ @ # "nobody" THEN "not_miri" ELSE @,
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
  /\ s.accState \in {"arming", "rearming"}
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
          !.heldBeforeLift = FALSE,
          !.hasVelocity = TRUE,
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
\* one ECS batch (`LatestSwipe` / `SwipeNote` in `collect_swipe_batch`), with or
\* without an intervening lift (`TouchpadUp`) or a second `SwipeCancel`:
\* `TouchpadDown` clears `*note = None`, so the batch changes nothing unless
\* the swipe continued an earlier one (`TouchpadRetouch`).
\* Mutants:
\*  - "same_batch_cancel_aborts_settle": `[Down, Swipe, Cancel]` aborts an earlier settle.
\*  - "lift_and_cancel_in_batch_aborts_settle": `[Down, Swipe, Up, Cancel]` is
\*    misclassified as cancelling an earlier swipe and aborts an earlier settle.
\*  - "double_cancel_in_batch_aborts_settle": `[Down, Swipe, Cancel, Cancel]`
\*    lets the second cancel abort an earlier settle.
SameBatchCommitAndCancel(batchKind) ==
  /\ batchKind \in {"down_cancel", "down_lift_cancel", "down_double_cancel"}
  /\ s.accState \in {"arming", "rearming"}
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
               !.heldBeforeLift = FALSE,
               !.hasVelocity = FALSE,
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
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @
             ]

\* `InputHandler::reset_tap_state` -> `Gestures::reset`:
\* ends active swipe (`TouchpadUp`), clears retouch memory, and clears `Scroll`.
TapReset ==
  /\ (s.accState # "idle" \/ s.retouchReady)
  /\ s.inputsLeft > 0
  /\ LET wasHeld == s.swipePhase = "tracking" /\ s.fingersDown /\ s.heldTick > 0
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "idle",
          !.handOwner = "undecided",
          !.scrollClaim = "none",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldBeforeLift = IF wasHeld THEN TRUE ELSE @,
          !.hasVelocity = IF wasHeld THEN FALSE ELSE @
        ]

(***************************************************************************)
(* Single-owner trackpad scroll (`Gestures::scroll` in `input/gesture.rs`) *)
(***************************************************************************)

\* A fresh continuous `ScrollWheel` (`Began` / `MayBegin`) starts on the trackpad.
\* It takes one owner from `Began` to the end of its momentum: a gesture scroll
\* while a swipe hand is active belongs to that claim, while a fresh two-finger
\* scroll belongs to the app even if a persistent palm stayed from an earlier swipe.
\* Mutants:
\*  - "stale_claim_steals_app_momentum": forgets to clear stale `scrollClaim`.
\*  - "persistent_palm_steals_two_finger_scroll": lets a staying palm claim a
\*    fresh two-finger scroll for the previous swipe (`ScrollClaim::Nobody`).
ScrollBegin(isTwoFinger, beforeTouches) ==
  /\ s.scrollState = "idle"
  /\ ~s.appWaiting
  /\ s.inputsLeft > 0
  /\ isTwoFinger \in BOOLEAN
  /\ IF beforeTouches
     THEN isTwoFinger /\ s.accState = "active" /\ s.fingersDown /\ s.scrollClaim = "nobody"
     ELSE isTwoFinger => s.accState = "idle" /\ ~s.fingersDown
  /\ (~isTwoFinger => s.accState = "active" \/ s.handOwner = "too_many")
  /\ LET palmSteals == isTwoFinger /\ s.scrollClaim = "nobody" /\ Mutant = "persistent_palm_steals_two_finger_scroll"
         \* At +80 ms with no lift, any_since still sees the previous fingers.
         stale == beforeTouches /\ EngineOr("scroll_before_replacement_touches")
         claimed == ((~isTwoFinger \/ stale) /\ s.scrollClaim # "none") \/ palmSteals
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
          !.appWaiting = appGetsBegin,
          !.twoFingerScroll = isTwoFinger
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
           ELSE hasMomentum /\ s.scrollClaim # "nobody"
         nextState ==
           IF ~hasMomentum THEN "idle"
           ELSE IF s.scrollState = "app_active" THEN "app_momentum"
           ELSE "claimed_momentum"
     IN s' = [s EXCEPT
          !.scrollState = nextState,
          !.appWaiting = nextAppWaiting,
          !.twoFingerScroll = IF ~hasMomentum \/ s.scrollState = "app_taken" THEN FALSE ELSE @
        ]

\* `ScrollWheel` `CG_MOMENTUM_PHASE_END`: finishes momentum cleanly and delivers
\* the end if the app was waiting.
ScrollMomentumEnd ==
  /\ s.scrollState \in {"app_momentum", "claimed_momentum"}
  /\ s' = [s EXCEPT
       !.scrollState = "idle",
       !.appWaiting = FALSE,
       !.twoFingerScroll = FALSE
     ]

(***************************************************************************)
(* Swipe, coasting, settling, cancel, and cover handoff (`scroll.rs`,      *)
(* `input.rs`, `input/gesture.rs`, `strip_cover.rs`)                       *)
(***************************************************************************)

\* Direct gesture swipe (catching a coast/settle after `RETOUCH_WINDOW`, or
\* starting from idle) or modifier-scroll wheel tick (`handle_scroll_wheel`,
\* `swipe_gesture`). Clears `ManualStripOffset` and any uncovered `RepositionMarker`.
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
StartSwipe(inputKind, withCover) ==
  /\ s.inputsLeft > 0
  /\ inputKind \in {"gesture", "wheel"}
  /\ (inputKind = "gesture" => s.accState = "idle" /\ ~s.retouchReady /\ s.handOwner \in {"undecided", "strip"})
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
         nextAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF inputKind = "wheel" THEN s.anchor
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE IF Mutant = "stale_anchor_on_cancel" THEN s.anchor
           ELSE s.stripPos
         nextStart ==
           IF fresh THEN NoFocus
           ELSE IF inputKind = "wheel" THEN s.startFocus
           ELSE s.landingFocus
         nextFocusAtStart ==
           IF fresh THEN s.focus
           ELSE IF inputKind = "wheel" THEN s.focusAtStart
           ELSE s.focus
         nextTrueAnchor ==
           IF fresh THEN s.stripPos
           ELSE IF s.settleTarget # NoPos THEN s.settleTarget
           ELSE s.stripPos
         nextTrueFocus ==
           IF fresh THEN s.focus
           ELSE IF s.landingFocus # NoFocus THEN s.landingFocus
           ELSE s.focus
         nextScrollState ==
           IF inputKind = "gesture" /\ s.scrollState \in {"app_active", "app_momentum"}
           THEN "app_taken"
           ELSE s.scrollState
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = IF inputKind = "gesture" THEN "active"
                       ELSE IF @ \in {"active", "deciding", "late", "rearming"} THEN "arming" ELSE @,
          !.handOwner = IF inputKind = "gesture" THEN "strip" ELSE @,
          !.scrollClaim = IF inputKind = "gesture" THEN "nobody" ELSE @,
          !.scrollState = nextScrollState,
          !.swipePhase = "tracking",
          !.scrollInput = inputKind,
          !.fingersDown = (inputKind = "gesture"),
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.heldBeforeLift = FALSE,
          !.hasVelocity = (inputKind = "gesture"),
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

\* A rightmost window closes during a swipe/coast/settle or while a recent
\* swipe can still be taken back (`Event::WindowDestroyed`), shrinking the
\* strip's valid range (`maxValidPos`). The stored `settleTarget` does not
\* change; every frame and `land_unshown_strips` clamp it with `held_to_ends`.
WindowClosed(newMax) ==
  /\ (s.swipePhase # "idle" \/ s.retouchReady \/ s.accState = "active")
  /\ s.maxValidPos > 0
  /\ newMax \in 0..(s.maxValidPos - 1)
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.maxValidPos = newMax,
       !.stripPos = Min(@, newMax),
       !.focus = Min(@, newMax),
       !.startFocus = IF @ # NoFocus THEN Min(@, newMax) ELSE NoFocus,
       !.focusAtStart = Min(@, newMax),
       !.landingFocus = IF @ # NoFocus THEN Min(@, newMax) ELSE NoFocus,
       !.trueFocus = Min(@, newMax),
       !.cancelExpectedFocus = IF @ # NoFocus THEN Min(@, newMax) ELSE NoFocus
     ]

\* Fingers lift from the trackpad (`Event::TouchpadUp`), either one finger
\* first (`liftAllAtOnce = FALSE`) or all fingers in a single report
\* (`liftAllAtOnce = TRUE`). Fingers that held still (`heldTick > 0`) make no
\* flick in either case.
\* Mutant "all_lift_after_hold_flicks" misclassifies an all-at-once lift after
\* a hold as `TouchpadLost` (`lifted_at = last_event`), preserving flick velocity.
LiftFingers(liftAllAtOnce) ==
  /\ (s.fingersDown \/ s.accState = "active")
  /\ liftAllAtOnce \in BOOLEAN
  /\ LET wasHeld == s.swipePhase = "tracking" /\ s.fingersDown /\ s.heldTick > 0
         flickBug == wasHeld /\ liftAllAtOnce /\ Mutant = "all_lift_after_hold_flicks"
     IN s' = [s EXCEPT
          !.accState = "idle",
          !.fingersDown = FALSE,
          !.retouchReady = s.accState = "active",
          !.staleLift = FALSE,
          !.heldBeforeLift = wasHeld,
          !.hasVelocity = IF wasHeld /\ ~flickBug THEN FALSE ELSE @
        ]

\* Dropped lift report (`Ended` never arrived while `fingers_down` stayed TRUE):
\* more than `RETOUCH_WINDOW` later, a new hand touches down.
\* `Gestures::step` emits `Event::TouchpadLost`; `lift_fingers` ends the old
\* swipe without opening a fresh retouch window, and a later `TouchpadDown` is
\* always `Touch::New`.
\* Mutant "dropped_lift_merges_next_swipe" leaves `retouchReady = TRUE` so the
\* new hand merges into the old swipe.
DroppedLiftNewHand ==
  /\ s.swipePhase = "tracking"
  /\ s.fingersDown
  /\ s.accState = "active"
  /\ s.inputsLeft > 0
  /\ LET wasHeld == s.heldTick > 0
     IN IF wasHeld /\ EngineOr("lost_lift_keeps_held_velocity")
        THEN \* TouchpadLost supplies ZERO. Inspect the state just after
             \* lift_fingers, before swiping_timeout and settle_place.
             s' = [s EXCEPT !.inputsLeft = @ - 1, !.accState = "arming",
                            !.handOwner = "undecided", !.fingersDown = FALSE,
                            !.heldBeforeLift = TRUE, !.heldTick = 0]
        ELSE IF Mutant = "dropped_lift_merges_next_swipe"
        THEN s' = [s EXCEPT
               !.inputsLeft = @ - 1,
               !.accState = "arming",
               !.handOwner = "undecided",
               !.swipePhase = "coasting",
               !.fingersDown = FALSE,
               !.retouchReady = TRUE,
               !.staleLift = TRUE,
               !.heldTick = 0,
               !.heldBeforeLift = wasHeld,
               !.hasVelocity = IF wasHeld THEN FALSE ELSE @,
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
               !.heldBeforeLift = wasHeld,
               !.hasVelocity = IF wasHeld \/ s.stripSettles THEN FALSE ELSE @,
               !.settleTick = 0,
               !.settleTarget = IF s.stripSettles THEN s.stripPos ELSE NoPos,
               !.landingFocus = IF s.stripSettles THEN s.stripPos ELSE NoFocus
             ]

\* `Event::SwipeCancel` (`LatestSwipe` / `SwipeNote::take_back` in `scroll.rs`),
\* either alone (`withLift = FALSE`) or in the same batch as `Event::TouchpadUp`
\* (`withLift = TRUE`): emitted when an extra finger joins and moves mid-swipe
\* (`Outnumbered`), when the overview swipe takes ownership, or when the extra
\* contact moves along after a flicker, even after a long wait.
\* Must return the strip to its place and focus also when the strip already
\* coasts, settles, or landed (with or without animation), and a lift in the
\* same batch must never drop or override the cancel (`lift_fingers` runs before
\* `note.take_back`).
\* Mutants:
\*  - "instant_settle_drops_cancel": drops cancel when instant settle already landed.
\*  - "cancel_after_animated_land_dropped": drops cancel when animated coast/settle already landed.
\*  - "lift_in_cancel_batch_drops_cancel": a lift in the same batch as cancel drops the cancel.
\*  - "cancel_lands_like_lift": settles onto pulled `stripPos` instead of `anchor`.
\*  - "cancel_ignores_earlier_focus": uses `focusAtStart` instead of `startFocus`.
SwipeCancel(newOwner, withLift) ==
  /\ newOwner \in {"too_many", "overview"}
  /\ withLift \in BOOLEAN
  /\ \/ (s.accState = "active" /\ s.handOwner = "strip")
     \/ (s.handOwner = "strip" /\ (s.retouchReady \/ s.accState = "rearming"))
  /\ LET dropOnLand ==
           s.swipePhase = "idle"
           /\ \/ (s.instantSettle /\ Mutant = "instant_settle_drops_cancel")
              \/ (~s.instantSettle /\ Mutant = "cancel_after_animated_land_dropped")
              \* Net result of a fresh landing reposition removing way_back
              \* in Layout. A delayed fourth finger can hit this exact frame.
              \/ (s.landingFrame /\ newOwner = "too_many"
                  /\ ~withLift /\ EngineOr("cancel_in_landing_focus_frame"))
         dropOnLiftBatch == withLift /\ Mutant = "lift_in_cancel_batch_drops_cancel"
         nextTarget ==
           IF Mutant = "cancel_lands_like_lift" THEN s.stripPos ELSE s.anchor
         nextFocus ==
           IF Mutant = "cancel_lands_like_lift" THEN s.stripPos
           ELSE IF Mutant = "cancel_ignores_earlier_focus" THEN s.focusAtStart
           ELSE IF s.startFocus # NoFocus THEN s.startFocus
           ELSE s.focusAtStart
     IN IF dropOnLand \/ dropOnLiftBatch
        THEN s' = [s EXCEPT
               !.accState = "rejected",
               !.handOwner = newOwner,
               !.landingFrame = FALSE,
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @,
               !.fingersDown = FALSE,
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.cancelExpectedPos = s.trueAnchor,
               !.cancelExpectedFocus = s.trueFocus
             ]
        ELSE s' = [s EXCEPT
               !.accState = "rejected",
               !.handOwner = newOwner,
               !.landingFrame = FALSE,
               !.scrollClaim = "nobody",
               !.scrollState = IF @ \in {"app_active", "app_momentum"} THEN "app_taken" ELSE @,
               !.swipePhase = "settling",
               !.scrollInput = "gesture",
               !.fingersDown = FALSE,
               !.retouchReady = FALSE,
               !.staleLift = FALSE,
               !.heldTick = 0,
               !.heldBeforeLift = FALSE,
               !.hasVelocity = FALSE,
               !.settleTick = 0,
               !.settleTarget = nextTarget,
               !.landingFocus = nextFocus,
               !.cancelExpectedPos = s.trueAnchor,
               !.cancelExpectedFocus = s.trueFocus
             ]

\* Swipe::sample: one more contact than wanted returned within 40 ms.
\* Reset the recognition distance (the next report classifies motion from
\* zero). Keep the displacement, anchor, owner and lift. Nothing catches
\* the strip yet, so it can land even if nobody moves.
ReturnWithExtra ==
  /\ s.accState = "idle" /\ s.handOwner = "strip" /\ s.retouchReady
  /\ ~s.staleLift /\ ~s.fingersDown
  /\ s' = [s EXCEPT !.accState = "deciding"]

\* No membership change. Time alone cannot clear Swipe.ended.
WaitPastWindow ==
  /\ s.accState = "deciding" /\ s.retouchReady
  /\ s' = [s EXCEPT !.accState = "late"]

\* TouchpadRetouch -> Touch::Again. Either exactly the required fingers
\* return in time, or Swipe::commit recognizes them beside a stationary
\* contact on the same axis. Only the return must be within 40 ms.
\* Resumed sends no delta. The next go_on includes the commit frame.
\* Mutant "retouch_after_settle_resets_anchor" starts a new swipe when settle
\* has already begun (`s.swipePhase = "settling"`), overwriting `anchor`.
RetouchContinue ==
  /\ s.swipePhase \in {"tracking", "coasting", "settling", "idle"}
  /\ ~s.fingersDown
  /\ s.retouchReady
  /\ ~s.staleLift
  /\ s.accState \in {"idle", "deciding", "late"}
  /\ s.handOwner = "strip"
  /\ s.inputsLeft > 0
  /\ LET resetBug ==
           \/ (s.swipePhase = "settling" /\ Mutant = "retouch_after_settle_resets_anchor")
           \/ (s.accState = "late" /\ Mutant = "delayed_retouch_starts_new_swipe")
         nextAnchor == IF ~resetBug THEN s.anchor
                       ELSE IF s.settleTarget = NoPos THEN s.stripPos ELSE s.settleTarget
         nextStart == IF resetBug THEN s.landingFocus ELSE s.startFocus
         nextFocusAtStart == IF resetBug THEN s.focus ELSE s.focusAtStart
         nextCover == IF s.coverState = "slide" THEN "swipe" ELSE s.coverState
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "active",
          !.swipePhase = "tracking",
          !.scrollInput = "gesture",
          !.fingersDown = TRUE,
          !.retouchReady = FALSE,
          !.heldTick = 0,
          !.heldBeforeLift = FALSE,
          !.hasVelocity = IF resetBug THEN FALSE ELSE @,
          !.settleTick = 0,
          !.settleTarget = NoPos,
          !.landingFocus = NoFocus,
          !.anchor = nextAnchor,
          !.startFocus = nextStart,
          !.focusAtStart = nextFocusAtStart,
          !.coverState = nextCover
        ]

\* go_on includes any deferred movement. After a held landing,
\* swipe_gesture creates Scrolling but keeps LatestSwipe for that strip
\* (scroll.rs:1149-1157). No new TouchpadDown.
ContinueMovement ==
  /\ s.accState = "active" /\ s.handOwner = "strip" /\ s.inputsLeft > 0
  /\ LET replace == s.swipePhase = "idle" /\ Mutant = "replace_note_after_held_landing"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1, !.accState = "active",
          !.swipePhase = "tracking", !.scrollInput = "gesture",
          !.fingersDown = TRUE, !.heldTick = 0, !.heldBeforeLift = FALSE,
          !.hasVelocity = TRUE, !.stripPos = NextPos(@, s.maxValidPos),
          !.settleTick = 0, !.settleTarget = NoPos, !.landingFocus = NoFocus,
          !.coverState = IF @ = "slide" THEN "swipe" ELSE @,
          !.anchor = IF replace THEN s.stripPos ELSE @,
          !.startFocus = IF replace THEN NoFocus ELSE @,
          !.focusAtStart = IF replace THEN s.focus ELSE @
        ]

\* Fingers held still on trackpad advance toward `HELD_FINGERS_TIMEOUT`.
HeldTick ==
  /\ s.swipePhase = "tracking"
  /\ s.fingersDown
  /\ s.heldTick < HeldFingersLimit
  /\ s' = [s EXCEPT !.heldTick = @ + 1]

\* `swiping_timeout`: transitions to `coasting` or `settling` without waiting
\* 40 ms before settling, so `retouchReady` stays open across coasting/settling.
\* When `HELD_FINGERS_TIMEOUT` fires (`s.fingersDown`), velocity is zeroed.
\* Mutant "drop_held_fingers_timeout" never fires timeout while `fingersDown` is TRUE.
SwipePauseToCoast(directSettle) ==
  /\ s.swipePhase = "tracking"
  /\ directSettle \in BOOLEAN
  /\ (directSettle => s.stripSettles)
  /\ (~s.fingersDown \/ (s.heldTick >= HeldFingersLimit /\ Mutant # "drop_held_fingers_timeout"))
  /\ s' = [s EXCEPT
       \* Timeout ends Scrolling, but the input swipe can remain Active.
       !.swipePhase = IF directSettle THEN "settling" ELSE "coasting",
       !.fingersDown = FALSE,
       !.retouchReady = IF s.fingersDown THEN FALSE ELSE @,
       !.heldTick = 0,
       !.heldBeforeLift = IF s.fingersDown THEN TRUE ELSE IF directSettle THEN FALSE ELSE @,
       !.hasVelocity = IF s.fingersDown \/ directSettle THEN FALSE ELSE @,
       !.settleTick = 0,
       !.settleTarget = IF directSettle THEN s.stripPos ELSE NoPos,
       !.landingFocus = IF directSettle THEN s.stripPos ELSE NoFocus
     ]

\* `apply_inertia` + `apply_snap_force` + `swiping_timeout` / `settle_strip`:
\* either enters `SettleEase` settling (when `stripSettles`) or decays below
\* `MIN_VELOCITY_PX` and finishes to `idle` (handing any `CoverSwipe` off to a
\* landing `CoverSlide`). `retouchReady` can stay TRUE past 40 ms.
CoastStep(finishNow) ==
  /\ s.swipePhase = "coasting"
  /\ finishNow \in BOOLEAN
  /\ (~finishNow => s.stripSettles)
  /\ IF finishNow
     THEN s' = [s EXCEPT
            !.swipePhase = "idle",
            !.scrollInput = "none",
            !.staleLift = FALSE,
            !.heldBeforeLift = FALSE,
            !.hasVelocity = FALSE,
            !.settleTick = 0,
            !.settleTarget = NoPos,
            !.landingFocus = NoFocus,
            !.coverState = IF @ = "swipe" THEN "slide" ELSE @
          ]
     ELSE s' = [s EXCEPT
            !.swipePhase = "settling",
            !.staleLift = FALSE,
            !.heldBeforeLift = FALSE,
            !.hasVelocity = FALSE,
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
\* Mutants:
\*  - "unclamped_anchor_on_cancel": skips `held_to_ends` clamping on landing.
\*  - "cancel_never_settles": omits `scroll.settle.is_some()` from `settles()`.
\*  - "wedge_settle_ease": stalls `SettleEase` before reaching completion.
SettleStep ==
  /\ s.swipePhase = "settling"
  /\ (Mutant = "cancel_never_settles" => s.stripSettles)
  /\ IF Mutant = "wedge_settle_ease" /\ ~s.instantSettle
     THEN /\ s.settleTick + 1 < SettleTicks
          /\ s' = [s EXCEPT !.settleTick = @ + 1]
     ELSE IF s.instantSettle \/ s.settleTick + 1 >= SettleTicks
          THEN LET landPos ==
                     IF s.settleTarget = NoPos THEN s.stripPos
                     ELSE IF Mutant = "unclamped_anchor_on_cancel" THEN s.settleTarget
                     ELSE Min(s.settleTarget, s.maxValidPos)
               IN s' = [s EXCEPT
                    !.swipePhase = "idle",
                    !.scrollInput = "none",
                    !.staleLift = FALSE,
                    !.heldBeforeLift = FALSE,
                    !.hasVelocity = FALSE,
                    !.settleTick = 0,
                    !.stripPos = landPos,
                    !.landingFrame = ~s.instantSettle /\ s.coverState = "none"
                                     /\ (s.accState = "active" \/ (s.accState = "late" /\ s.retouchReady))
                                     /\ s.landingFocus # NoFocus /\ s.landingFocus # s.focus,
                    !.focus = IF s.landingFocus # NoFocus THEN s.landingFocus ELSE @,
                    !.settleTarget = NoPos,
                    !.landingFocus = NoFocus,
                    !.coverState = IF @ = "swipe" THEN "slide" ELSE @
                  ]
          ELSE s' = [s EXCEPT !.settleTick = @ + 1]

\* A change after 40 ms with fingers still present clears Swipe.ended,
\* but not Owner::Strip. A new commit sends Down. Outnumbered still cancels.
ChangeAfterWindow ==
  /\ s.accState = "late" /\ s.retouchReady /\ s.handOwner = "strip"
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT !.inputsLeft = @ - 1, !.accState = "rearming", !.retouchReady = FALSE]

\* A delayed return with four contacts is still Arming. Swipe::fits
\* cannot see the old count. The user changes three to four after landing,
\* then all four move. commit resumes instead of beginning a new swipe.
\* A later five-finger cancel should undo only the four-finger movement.
ReloadDuringRetouch ==
  /\ s.accState = "late" /\ s.retouchReady /\ s.swipePhase = "idle"
  /\ s.inputsLeft > 0
  /\ LET old == EngineOr("reload_resumes_old_count")
     IN s' = [s EXCEPT !.inputsLeft = @ - 1, !.accState = "active",
                       !.retouchReady = FALSE, !.fingersDown = TRUE,
                       !.swipePhase = "tracking", !.scrollInput = "gesture",
                       !.coverState = IF @ = "slide" THEN "swipe" ELSE @,
                       !.anchor = IF old THEN @ ELSE s.stripPos,
                       !.focusAtStart = IF old THEN @ ELSE s.focus,
                       !.startFocus = IF old THEN @ ELSE NoFocus,
                       !.trueAnchor = s.stripPos, !.trueFocus = s.focus,
                       !.stripPos = NextPos(@, s.maxValidPos), !.hasVelocity = TRUE]

\* The next membership change after 40 ms can end the hand.
\* This is an input, never a timer.
ExpireRetouch ==
  /\ (s.retouchReady \/ s.accState \in {"active", "rearming"}) /\ ~s.fingersDown
  /\ s.accState # "deciding"
  /\ s' = [s EXCEPT
       !.retouchReady = FALSE,
       !.staleLift = FALSE,
       !.accState = IF @ \in {"active", "late", "rearming"} THEN "idle" ELSE @,
       !.handOwner = IF s.accState \in {"active", "idle", "late", "rearming"} THEN "undecided" ELSE @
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
         nextHeldBefore == IF keepScrolling THEN s.heldBeforeLift ELSE FALSE
         nextVel == IF keepScrolling THEN s.hasVelocity ELSE FALSE
         nextSettle == IF keepScrolling THEN s.settleTick ELSE 0
         nextReposition == IF coveredCancel /\ nextCover = "slide" THEN FALSE ELSE TRUE
         nextManual == IF setsManual THEN TRUE ELSE s.manualOffset
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          \* Once the command supersedes the note, rearming can still
          \* commit a new swipe but cannot take the previous one back.
          !.accState = IF @ \in {"active", "deciding", "late", "rearming"} /\ ~keepScrolling THEN "arming" ELSE @,
          !.swipePhase = nextPhase,
          !.scrollInput = nextInput,
          !.fingersDown = nextFingers,
          !.retouchReady = nextRetouch,
          !.staleLift = FALSE,
          !.heldTick = nextHeld,
          !.heldBeforeLift = nextHeldBefore,
          !.hasVelocity = nextVel,
          !.settleTick = nextSettle,
          !.settleTarget = IF keepScrolling THEN @ ELSE NoPos,
          !.landingFocus = IF keepScrolling THEN @ ELSE NoFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
          !.coverState = nextCover,
          !.repositionActive = nextReposition,
          !.manualOffset = nextManual
        ]

\* `Event::SpaceChanged` / virtual workspace switch (`land_unshown_strips`):
\* lands/removes `Scrolling` with `held_to_ends` clamping (also mid-cancel),
\* clears `ManualStripOffset`, and aborts `CoverSwipe`/`CoverSlide`.
\* Mutant "unclamped_land_on_space_switch" lands at raw `settleTarget` without
\* `held_to_ends` clamping.
SpaceOrWorkspaceSwitch ==
  /\ s.inputsLeft > 0
  /\ s.workspace = 0
  /\ (s.swipePhase # "idle" \/ s.manualOffset)
  /\ LET nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
         landingTarget ==
           IF s.swipePhase = "settling" /\ s.settleTarget # NoPos
           THEN IF Mutant = "unclamped_land_on_space_switch" THEN s.settleTarget
                ELSE Min(s.settleTarget, s.maxValidPos)
           ELSE s.stripPos
         keepCancelCheck == s.swipePhase = "settling" /\ s.cancelExpectedPos # NoPos
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.workspace = 1,
          !.accState = IF @ \in {"active", "deciding", "late", "rearming"} THEN "arming" ELSE @,
          !.swipePhase = "idle",
          !.scrollInput = "none",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldTick = 0,
          !.heldBeforeLift = FALSE,
          !.hasVelocity = FALSE,
          !.settleTick = 0,
          !.stripPos = landingTarget,
          !.settleTarget = NoPos,
          !.landingFocus = NoFocus,
          !.cancelExpectedPos = IF keepCancelCheck THEN @ ELSE NoPos,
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
         wasHeld == s.swipePhase = "tracking" /\ s.fingersDown /\ s.heldTick > 0
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "idle",
          !.handOwner = "undecided",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.staleLift = FALSE,
          !.heldBeforeLift = IF wasHeld THEN TRUE ELSE @,
          !.hasVelocity = IF wasHeld THEN FALSE ELSE @,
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
          !.heldBeforeLift = FALSE,
          !.hasVelocity = FALSE,
          !.settleTick = 0,
          !.settleTarget = NoPos,
          !.landingFocus = NoFocus,
          !.cancelExpectedPos = NoPos,
          !.cancelExpectedFocus = NoFocus,
          !.coverState = nextCover
        ]

(***************************************************************************)
(* Two-strip world: cancel isolation across displays                       *)
(***************************************************************************)

\* A horizontal strip swipe moves strip x. Any previously tracking strip on the
\* other display begins settling to where it was headed.
TwoStripSwipe(x) ==
  /\ s.inputsLeft > 0
  /\ x \in Strips
  /\ s.twoPhase[x] # "tracking"
  /\ LET y == OtherStrip(x)
         startPos == IF s.twoPhase[x] = "settling" THEN s.twoTarget[x] ELSE s.twoPos[x]
         nextPos == NextPos(startPos, 2)
         otherTracking == s.twoPhase[y] = "tracking"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.twoPos[x] = nextPos,
          !.twoPhase = [z \in Strips |->
                         IF z = x THEN "tracking"
                         ELSE IF otherTracking THEN "settling"
                         ELSE s.twoPhase[z]],
          !.twoAnchor[x] = startPos,
          !.twoTarget = [z \in Strips |->
                          IF z = x THEN NoPos
                          ELSE IF otherTracking THEN s.twoPos[y]
                          ELSE s.twoTarget[z]],
          !.twoExpected[x] = nextPos,
          !.twoFocusAtStart[x] = s.twoFocus,
          !.twoWindow[x] = IF s.twoPhase[x] = "settling" THEN s.twoLanding[x] ELSE s.twoFocus,
          !.twoLanding[x] = <<x, nextPos>>,
          !.twoLandedOn = <<>>,
          !.twoLatestMoved = x,
          !.twoHandSwipe = x
        ]

\* focus() decides before commands flush. An already focused window or a
\* switch away from this strip suppresses the request. Only the strip of
\* the latest swipe may record the window it actually asks to focus.
\* An earlier undo on B can have saved a window on A. The reference
\* prevents it from refocusing A while a newer A swipe owns the note.
RequestsFocus(x) ==
  /\ (EngineOr("earlier_cancel_refocuses_new_strip")
      \/ s.twoLatestMoved # s.twoLanding[x][1] \/ s.twoLatestMoved = x)
  /\ s.twoFocus # s.twoLanding[x]
  /\ (s.twoFocus = s.twoFocusAtStart[x] \/ s.twoFocus[1] = x)

Land(t, x) ==
  LET tag ==
        \/ (t.twoLatestMoved = x /\ (RequestsFocus(x) \/ Mutant = "remember_unrequested_focus"))
        \/ (t.twoLatestMoved \in Strips /\ Mutant = "other_strip_landing_clobbers_note")
  IN [t EXCEPT !.twoPos[x] = t.twoTarget[x], !.twoPhase[x] = "idle",
               !.twoTarget[x] = NoPos,
               !.twoLandedOn = IF tag THEN s.twoLanding[x] ELSE @]

\* drop_note_on_focus: a focus change outside the strip leaves even the
\* pending exception alone. Inside, take() consumes it on the first use.
FocusAdded(t, w) ==
  LET inside == t.twoLatestMoved = w[1]
      drop == IF inside THEN t.twoLandedOn # w ELSE Mutant = "outside_focus_drops_note"
  IN IF t.twoFocus = w THEN t
     ELSE [t EXCEPT !.twoFocus = w,
                    !.twoLatestMoved = IF drop THEN "none" ELSE @,
                    !.twoLandedOn = IF drop \/ (inside /\ Mutant # "reuse_landing_focus")
                                    THEN <<>> ELSE @]

FlushFocus(t, x) == IF RequestsFocus(x) THEN FocusAdded(t, s.twoLanding[x]) ELSE t

\* A user chooses a visible window. Only a choice on the swiped strip
\* supersedes the gesture. This expectation never reads the engine note.
TwoStripFocus(x, column) ==
  /\ s.inputsLeft > 0 /\ s.twoHandSwipe \in Strips
  /\ s.twoFocus # <<x, column>>
  /\ LET t == FocusAdded(s, <<x, column>>)
     IN s' = [t EXCEPT !.inputsLeft = @ - 1,
                       !.twoHandSwipe = IF x = s.twoHandSwipe THEN "no_move" ELSE @]

\* A non-command activation parks x before a later cancel. Commands
\* separately clear the global note (TwoStripShortcut). park_other_strips
\* saves headed_for, removes motion and never requests a landing focus.
\* Removing SelectedVirtualMarker drops only x's note. Collapse the return
\* to x into this step so a stale note can still move it on TwoStripCancel.
TwoStripPark(x) ==
  /\ s.inputsLeft > 0 /\ s.twoHandSwipe \in Strips
  /\ LET pos == IF s.twoPhase[x] = "settling" THEN s.twoTarget[x] ELSE s.twoPos[x]
     IN s' = [s EXCEPT !.inputsLeft = @ - 1,
                       !.twoPos[x] = pos, !.twoPhase[x] = "idle", !.twoTarget[x] = NoPos,
                       !.twoHandSwipe = IF @ = x THEN "no_move" ELSE @,
                       !.twoLatestMoved = IF @ = x THEN "none" ELSE @,
                       !.twoLandedOn = IF s.twoLatestMoved = x THEN <<>> ELSE @]

\* A keyboard command on the focused display while fingers move
\* the other strip. reset_paging_on_boundary_events clears LatestSwipe
\* on any Command, even one that does not place the swiped strip.
TwoStripShortcut ==
  /\ s.inputsLeft > 0 /\ s.twoHandSwipe \in Strips
  /\ s.twoPhase[s.twoHandSwipe] = "tracking" /\ s.twoFocus[1] # s.twoHandSwipe
  /\ s' = [s EXCEPT !.inputsLeft = @ - 1,
                    !.twoLatestMoved = IF EngineOr("unrelated_command_drops_note") THEN "none" ELSE @]

\* Fingers lift. Even an instant settle goes through focus() before idle.
TwoStripLift(x) ==
  /\ x \in Strips
  /\ s.twoPhase[x] = "tracking"
  /\ LET t == [s EXCEPT !.twoPhase[x] = "settling", !.twoTarget[x] = s.twoPos[x]]
     IN s' = IF s.instantSettle THEN FlushFocus(Land(t, x), x) ELSE t

\* A new touch-down moves no strip (for example a vertical swipe on another
\* display). An earlier swipe on the other display keeps settling to where it
\* was headed, and `twoLatestMoved` clears so a cancel changes nothing.
\* Mutant "cancel_hits_earlier_strip_after_vertical" keeps the earlier strip
\* as `twoLatestMoved` (as `max_by_key(last_event)` did in `95062fef`).
TwoStripNoMoveTouchDown ==
  /\ s.inputsLeft > 0
  /\ s.twoHandSwipe \in Strips
  /\ LET nextPhase == [z \in Strips |-> IF s.twoPhase[z] = "tracking" THEN "settling" ELSE s.twoPhase[z]]
         nextTarget == [z \in Strips |-> IF s.twoPhase[z] = "tracking" THEN s.twoPos[z] ELSE s.twoTarget[z]]
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.twoPhase = nextPhase,
          !.twoTarget = nextTarget,
          !.twoLatestMoved = IF Mutant = "cancel_hits_earlier_strip_after_vertical" THEN @ ELSE "none",
          !.twoLandedOn = <<>>,
          !.twoHandSwipe = "no_move"
        ]

\* `Event::SwipeCancel` in the two-strip world: changes only the strip that the
\* latest swipe moved (even if already settling or landed), and changes nothing
\* when the latest touch-down moved no strip.
\* Mutant "cancel_hits_other_strip" cancels the other strip instead.
TwoStripCancel ==
  /\ s.twoHandSwipe # "none"
  /\ LET realTarget == IF s.twoHandSwipe \in Strips THEN s.twoHandSwipe ELSE "none"
         codeTarget ==
           IF s.twoLatestMoved \in Strips
           THEN IF Mutant = "cancel_hits_other_strip" THEN OtherStrip(s.twoLatestMoved)
                ELSE s.twoLatestMoved
           ELSE "none"
     IN s' = [s EXCEPT
          !.twoExpected = [z \in Strips |-> IF z = realTarget THEN s.twoAnchor[z] ELSE s.twoExpected[z]],
          !.twoPhase = [z \in Strips |->
                         IF z = codeTarget \/ s.twoPhase[z] = "tracking" THEN "settling" ELSE s.twoPhase[z]],
          !.twoTarget = [z \in Strips |->
                          IF z = codeTarget THEN s.twoAnchor[z]
                          ELSE IF s.twoPhase[z] = "tracking" THEN s.twoPos[z] ELSE s.twoTarget[z]],
          !.twoLanding = [z \in Strips |-> IF z = codeTarget THEN s.twoWindow[z] ELSE s.twoLanding[z]],
          !.twoLandedOn = <<>>,
          !.twoLatestMoved = "none",
          !.twoHandSwipe = "none"
        ]

TwoStripSettle(x) ==
  /\ x \in Strips
  /\ s.twoPhase[x] = "settling"
  /\ s' = FlushFocus(Land(s, x), x)

\* settle_strip queues both requests against the same original focus.
\* Either strip can be visited first. Flush only after both calls to focus().
TwoStripSameFrameLand(x) ==
  /\ \A z \in Strips : s.twoPhase[z] = "settling"
  /\ LET y == OtherStrip(x)
         landed == Land(Land(s, x), y)
     IN s' = FlushFocus(FlushFocus(landed, x), y)

\* A new hand supersedes the old one. Elapsed time alone does not drop
\* LatestSwipe. The next TouchpadDown clears it before recording a new one.
TwoStripEndHand ==
  /\ s.twoHandSwipe # "none"
  /\ \A x \in Strips : s.twoPhase[x] # "tracking"
  /\ s' = [s EXCEPT !.twoHandSwipe = "none"]

\* The input immediately after a focus-changing landing can coincide
\* with a fresh reposition from that focus. One frame later it cannot.
AfterLandingFrame ==
  /\ s.landingFrame
  /\ s' = [s EXCEPT !.landingFrame = FALSE]

SingleNext ==
  /\ s.world = "single"
  /\ IF s.landingFrame
     THEN \/ AfterLandingFrame
          \/ \E owner \in {"too_many", "overview"}, wl \in BOOLEAN : SwipeCancel(owner, wl)
     ELSE
       \/ InputBeginArming
       \/ (\E out \in BOOLEAN : InputRejectArming(out))
       \/ InputEndRejected
       \/ (\E cov \in BOOLEAN : InputCommitGesture(cov))
       \/ (\E bk \in {"down_cancel", "down_lift_cancel", "down_double_cancel"} : SameBatchCommitAndCancel(bk))
       \/ TapReset
       \/ (\E two, early \in BOOLEAN : ScrollBegin(two, early))
       \/ (\E mom \in BOOLEAN : ScrollEnd(mom))
       \/ ScrollMomentumEnd
       \/ (\E kind \in {"gesture", "wheel"}, cov \in BOOLEAN : StartSwipe(kind, cov))
       \/ (\E nm \in 0..1 : WindowClosed(nm))
       \/ (\E all \in BOOLEAN : LiftFingers(all))
       \/ DroppedLiftNewHand
       \/ (\E owner \in {"too_many", "overview"}, wl \in BOOLEAN : SwipeCancel(owner, wl))
       \/ ReturnWithExtra
       \/ WaitPastWindow
       \/ ReloadDuringRetouch
       \/ ChangeAfterWindow
       \/ RetouchContinue
       \/ ContinueMovement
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

TwoStripsNext ==
  /\ s.world = "two_strips"
  /\ \/ (\E x \in Strips : TwoStripSwipe(x))
     \/ (\E x \in Strips : TwoStripLift(x))
     \/ (\E x \in Strips, p \in 0..2 : TwoStripFocus(x, p))
     \/ TwoStripNoMoveTouchDown
     \/ (\E x \in Strips : TwoStripPark(x))
     \/ TwoStripShortcut
     \/ TwoStripCancel
     \/ (\E x \in Strips : TwoStripSettle(x))
     \/ (\E x \in Strips : TwoStripSameFrameLand(x))
     \/ TwoStripEndHand

Next == SingleNext \/ TwoStripsNext

\* System-driven progress actions that must eventually run even if the user
\* never lifts fingers (`LiftFingers` excluded in "single").
SingleProgress ==
  /\ s.world = "single"
  /\ \/ AfterLandingFrame
     \/ HeldTick
     \/ (\E direct \in BOOLEAN : SwipePauseToCoast(direct))
     \/ (\E finish \in BOOLEAN : CoastStep(finish))
     \/ SettleStep
     \/ LiftCoverSlide
     \/ FinishReposition
     \/ (\E mom \in BOOLEAN : ScrollEnd(mom))
     \/ ScrollMomentumEnd

TwoStripsProgress ==
  /\ s.world = "two_strips"
  /\ \/ (\E x \in Strips : TwoStripLift(x))
     \/ (\E x \in Strips : TwoStripSettle(x))
     \/ (\E x \in Strips : TwoStripSameFrameLand(x))

Progress == SingleProgress \/ TwoStripsProgress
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
\* unfinished swipe, clamped to current bounds, also across a Space switch, a
\* retouch after settle began, or when the strip already coasted, settled, or
\* landed with or without animation), and focus goes to the window that earlier
\* swipe was heading for or stays unchanged.
\* Across two strips, a cancel changes only the strip the latest swipe moved,
\* and changes nothing when the latest touch-down moved no strip.
CancelRestoresAnchorAndFocus ==
  /\ (s.world = "single" /\ s.cancelExpectedPos # NoPos /\ s.swipePhase = "idle") =>
       /\ s.stripPos <= s.maxValidPos
       /\ s.stripPos = Min(s.cancelExpectedPos, s.maxValidPos)
       /\ (s.cancelExpectedFocus # NoFocus => s.focus = s.cancelExpectedFocus)
  /\ (s.world = "two_strips") =>
       \A x \in Strips : s.twoPhase[x] = "idle" => s.twoPos[x] = s.twoExpected[x]

\* A trackpad scroll has one owner from begin to the end of its momentum, an
\* app that received `Began` / `MomentumBegin` always receives its matching end
\* before the scroll finishes (even if a swipe took over mid-scroll), and a
\* persistent palm from an earlier swipe never steals a fresh two-finger scroll.
ScrollHasOneOwnerAndBalancedEnd ==
  /\ (s.scrollState = "idle" => ~s.appWaiting)
  /\ (s.scrollState = "app_momentum" => s.scrollClaim = "none")
  /\ (s.twoFingerScroll =>
        /\ s.scrollState \in {"app_active", "app_taken", "app_momentum"}
        /\ (s.scrollState = "app_active" => s.appWaiting /\ s.scrollClaim = "none"))

\* Fingers that held still before lifting (including when all fingers lift in
\* one report) carry no flick velocity once lifted.
HeldFingersNeverFlick ==
  (s.world = "single" /\ s.heldBeforeLift /\ ~s.fingersDown /\ s.swipePhase # "idle") => ~s.hasVelocity

\* Liveness: every active swipe, coasting phase, `SettleEase`, or cover
\* handoff eventually settles or cancels back to idle with no cover left up.
SettlingEventuallyIdle ==
  /\ (s.swipePhase # "idle" \/ s.coverState # "none") ~> (s.swipePhase = "idle" /\ s.coverState = "none")
  /\ (\E x \in Strips : s.twoPhase[x] # "idle") ~> (\A x \in Strips : s.twoPhase[x] = "idle")

=============================================================================
