---------------------------- MODULE SwipeSettle ----------------------------
(***************************************************************************)
(* Swipe, paging, coasting, settling, and cover-swipe handoff state        *)
(* machine in Paneru:                                                      *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`              *)
(*   - `vendor/paneru/crates/paneru-engine/src/platform/input.rs`          *)
(*   - `vendor/paneru/crates/paneru-engine/src/commands.rs`                *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`               *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`           *)
(*                                                                         *)
(* Models:                                                                 *)
(*  - `SwipeAccumulator` (`Idle`, `Arming`, `Active`), `SWIPE_RETOUCH_WINDOW`*)
(*    continuation, `clear_swipe_on_tap_reset`, and `cancel_disabled_swipe`*)
(*    in `platform/input.rs`                                               *)
(*  - `PageGestureState` (`pending`, `in_flight::{Dispatched,              *)
(*    AwaitingFocus}`, `generation`, `PAGE_GESTURE_TIMEOUT`,               *)
(*    `VERIFY_FOCUS_TIMEOUT`, bounded net-direction step queue)            *)
(*  - Bevy double-buffered `Messages<PageFocusRequest>` (`reqBuf` with     *)
(*    2-frame TTL) and same-frame keyboard `Operation::Focus` preemption   *)
(*  - Generation / epoch invalidation on `TouchpadDown`, `Config` reload,  *)
(*    Space/workspace switch (`ActiveWorkspaceMarker`), and Mission        *)
(*    Control activation                                                   *)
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
  "stale_generation_dispatches",
  "boundary_after_page_dispatch",
  "keep_paging_on_workspace_switch",
  "keep_paging_on_config_reload",
  "unbounded_pending_queue",
  "drop_touchdown_idle_timer",
  "strand_pending_after_confirm",
  "drop_awaiting_focus_timeout",
  "wedge_dispatched_on_key_preempt",
  "drop_held_fingers_timeout",
  "wedge_settle_ease",
  "keep_manual_offset_on_swipe",
  "orphan_cover_swipe_on_cancel",
  "keep_scrolling_on_keyboard_reposition"
}
ASSUME Mutant \in Mutants

MaxPending == 2         \* Abstract MAX_PENDING_PAGE_STEPS bound (64 in scroll.rs)
MaxGen == 3             \* Bounded PageGestureState::generation epochs
MaxInputs == 3          \* Bounded user/environment interrupts per episode for liveness
PageIdleLimit == 2      \* Abstract PAGE_GESTURE_TIMEOUT ticks (150ms in scroll.rs)
FocusWaitLimit == 2     \* Abstract VERIFY_FOCUS_TIMEOUT ticks (300ms in focus.rs)
HeldFingersLimit == 2   \* Abstract HELD_FINGERS_TIMEOUT ticks (2s in scroll.rs)
SettleTicks == 2        \* Abstract SettleEase steps (bounded by MAX_STEP_SECS)

NoReq == [active |-> FALSE, gen |-> 0, ws |-> 0, ttl |-> 0]

Min(a, b) == IF a <= b THEN a ELSE b
NextGen(g) == IF g < MaxGen THEN g + 1 ELSE g

VARIABLE s
vars == <<s>>

Init ==
  \E initPaging \in BOOLEAN, initManual \in BOOLEAN :
    s = [
      \* Active workspace/Space (0 -> 1 on SpaceOrWorkspaceSwitch) and paging mode.
      workspace |-> 0,
      paging |-> initPaging,
      inputsLeft |-> MaxInputs,
      \* Trackpad gesture accumulator (`SwipeAccumulator` in platform/input.rs).
      accState |-> "idle",
      \* Paging state (`PageGestureState` in scroll.rs).
      gen |-> 0,
      pageActive |-> FALSE,
      pageTimerArmed |-> FALSE,
      pageIdleTick |-> 0,
      pagePending |-> 0,
      pageDir |-> "none",
      inFlight |-> "none",
      inFlightTick |-> 0,
      pageStale |-> FALSE,
      \* Double-buffered Bevy `Messages<PageFocusRequest>` (2-frame TTL) plus
      \* any prior-generation request still sitting ahead of a fresh dispatch.
      reqBuf |-> NoReq,
      staleReq |-> FALSE,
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
      \* Ghost violation flags recording safety breaks at the offending transition.
      staleDispatched |-> FALSE,
      cancelDrifted |-> FALSE
    ]

(***************************************************************************)
(* Trackpad gesture arming (`platform/input.rs::SwipeAccumulator`)         *)
(***************************************************************************)

\* Fingers touch down on the trackpad and begin arming (`begin_or_retouch`,
\* `input.rs:533-557`). Arming alone emits no `TouchpadDown` or `Swipe` yet.
InputBeginArming ==
  /\ s.accState = "idle"
  /\ ~s.retouchReady
  /\ s.inputsLeft > 0
  /\ s.swipePhase # "tracking"
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "arming"
     ]

\* Disqualified arming (resting thumb, wrong finger count, or disabled axis,
\* `input.rs:617-622`, `771-784`) returns to idle without touching ECS state.
InputRejectArming ==
  /\ s.accState = "arming"
  /\ s' = [s EXCEPT !.accState = "idle"]

\* `SwipeAccumulator` commits a horizontal gesture (`commit_axis`, `input.rs:640-668`,
\* `1680-1700`), sending `TouchpadDown` + `Event::Swipe` into the ECS.
\* In paging mode, `TouchpadDown` resets `PageGestureState` before `Event::Swipe`
\* earns steps; in swipe mode, `swipe_gesture` clears `ManualStripOffset` and starts
\* tracking (optionally under `CoverSwipe`).
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
InputCommitGesture(dir, steps, withCover) ==
  /\ s.accState = "arming"
  /\ dir \in {"east", "west"}
  /\ steps \in {1, 2}
  /\ withCover \in BOOLEAN
  /\ IF s.paging
     THEN /\ ~withCover
          /\ LET unbounded == Mutant = "unbounded_pending_queue"
                 earned == IF unbounded THEN Min(MaxPending + 1, steps) ELSE Min(MaxPending, steps)
                 newCover == IF s.coverState = "swipe" THEN "slide" ELSE s.coverState
             IN s' = [s EXCEPT
                  !.accState = "active",
                  !.gen = NextGen(@),
                  !.pageActive = TRUE,
                  !.pageTimerArmed = TRUE,
                  !.pageIdleTick = 0,
                  !.pagePending = earned,
                  !.pageDir = dir,
                  !.inFlight = "none",
                  !.inFlightTick = 0,
                  !.pageStale = FALSE,
                  !.staleReq = @ \/ s.reqBuf.active,
                  !.reqBuf = NoReq,
                  !.swipePhase = "idle",
                  !.scrollInput = "none",
                  !.fingersDown = FALSE,
                  !.retouchReady = FALSE,
                  !.heldTick = 0,
                  !.settleTick = 0,
                  !.coverState = newCover
                ]
     ELSE /\ dir = "east" /\ steps = 1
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

\* `InputHandler::reset_tap_state` -> `clear_swipe_on_tap_reset` (`input.rs:1119-1123`,
\* `1422-1427`): ends active/arming swipe, emits `TouchpadUp` if active, and clears
\* retouch memory so an old swipe cannot resume after tap re-enable/rebuild.
TapReset ==
  /\ (s.accState # "idle" \/ s.retouchReady)
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "idle",
       !.fingersDown = FALSE,
       !.retouchReady = FALSE,
       !.pageActive = FALSE,
       !.pageTimerArmed = FALSE,
       !.pageIdleTick = 0
     ]

(***************************************************************************)
(* Paging actions (`scroll.rs`, `commands.rs`, `focus.rs`)                 *)
(***************************************************************************)

\* `Event::TouchpadDown` in `paging_gesture` (`scroll.rs:403-407`):
\* reachable from idle or mid-gesture; resets accumulated/pending/in-flight state,
\* bumps `generation`, and stamps `last_event` so `PAGE_GESTURE_TIMEOUT` expires
\* even if no `Event::Swipe` or `Event::TouchpadUp` follows. Any unconsumed
\* request in `reqBuf` stays buffered as `staleReq` ahead of a future dispatch so
\* `ConsumePageRequest` must reject it by generation alone.
\* Mutant "drop_touchdown_idle_timer" omits stamping `last_event`.
PagingTouchDown ==
  /\ s.paging
  /\ s.inputsLeft > 0
  /\ s' = [s EXCEPT
       !.inputsLeft = @ - 1,
       !.accState = "active",
       !.gen = NextGen(@),
       !.pageActive = TRUE,
       !.pageTimerArmed = (Mutant # "drop_touchdown_idle_timer"),
       !.pageIdleTick = 0,
       !.pagePending = 0,
       !.pageDir = "none",
       !.inFlight = "none",
       !.inFlightTick = 0,
       !.pageStale = FALSE,
       !.staleReq = @ \/ s.reqBuf.active,
       !.reqBuf = NoReq
     ]

\* `Event::Swipe` in `paging_gesture` (`scroll.rs:413-433`):
\* removes any lingering `Scrolling` on the active strip, earns bounded steps,
\* and cancels opposing queued steps so `pending` stays bounded to one net run.
\* Mutant "unbounded_pending_queue" omits bounding/cancellation, letting steps
\* exceed `MaxPending`.
PagingSwipe(dir, steps) ==
  /\ s.paging
  /\ s.inputsLeft > 0
  /\ dir \in {"east", "west"}
  /\ steps \in {1, 2}
  /\ LET unbounded == Mutant = "unbounded_pending_queue"
         newPending ==
           IF unbounded
           THEN Min(MaxPending + 1, s.pagePending + steps)
           ELSE IF s.pageDir = "none" \/ s.pageDir = dir
                THEN Min(MaxPending, s.pagePending + steps)
                ELSE IF steps < s.pagePending THEN s.pagePending - steps
                ELSE IF steps = s.pagePending THEN 0
                ELSE Min(MaxPending, steps - s.pagePending)
         newDir ==
           IF newPending = 0 THEN "none"
           ELSE IF unbounded THEN dir
           ELSE IF s.pageDir = "none" \/ s.pageDir = dir THEN dir
           ELSE IF steps < s.pagePending THEN s.pageDir
           ELSE dir
         newCover == IF s.coverState = "swipe" THEN "slide" ELSE s.coverState
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "active",
          !.pageActive = TRUE,
          !.pageTimerArmed = TRUE,
          !.pageIdleTick = 0,
          !.pagePending = newPending,
          !.pageDir = newDir,
          !.swipePhase = "idle",
          !.scrollInput = "none",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.heldTick = 0,
          !.settleTick = 0,
          !.coverState = newCover
        ]

\* `Event::TouchpadUp` (`scroll.rs:408-412`):
\* optional user finger lift clearing active/accumulated state while keeping
\* already-earned `pending` and `in_flight`.
PagingTouchUp ==
  /\ s.paging
  /\ s.pageActive
  /\ s' = [s EXCEPT
       !.accState = "idle",
       !.pageActive = FALSE,
       !.pageTimerArmed = FALSE,
       !.pageIdleTick = 0
     ]

\* `PAGE_GESTURE_TIMEOUT` (`scroll.rs:392-399`):
\* system-driven inactivity timer that expires `pageActive` even when the user
\* never lifts fingers or sends a swipe after `TouchpadDown`.
PagingIdleTick ==
  /\ s.paging
  /\ s.pageActive
  /\ s.pageTimerArmed
  /\ IF s.pageIdleTick + 1 >= PageIdleLimit
     THEN s' = [s EXCEPT
            !.accState = "idle",
            !.pageActive = FALSE,
            !.pageTimerArmed = FALSE,
            !.pageIdleTick = 0
          ]
     ELSE s' = [s EXCEPT !.pageIdleTick = @ + 1]

\* `paging_gesture` dispatch (`scroll.rs:439-447`):
\* pops one step when `in_flight` is none and emits `PageFocusRequest` with current `gen`,
\* even while an older-generation `staleReq` remains in Bevy's double buffer.
\* Mutant "strand_pending_after_confirm" stalls dispatch once fingers lift (`~pageActive`).
DispatchPageStep ==
  /\ s.paging
  /\ s.inFlight = "none"
  /\ s.pagePending > 0
  /\ ~s.reqBuf.active
  /\ (Mutant # "strand_pending_after_confirm" \/ s.pageActive)
  /\ LET rem == s.pagePending - 1
     IN s' = [s EXCEPT
          !.pagePending = rem,
          !.pageDir = IF rem = 0 THEN "none" ELSE @,
          !.inFlight = "dispatched",
          !.inFlightTick = 0,
          !.reqBuf = [active |-> TRUE, gen |-> s.gen, ws |-> s.workspace, ttl |-> 2],
          !.staleDispatched = @ \/ s.pageStale
        ]

\* `command_move_focus` (`commands.rs:635-651`) when no dispatch is in flight:
\* drains any stale or unmatched `PageFocusRequest` without executing it.
DrainStaleRequest ==
  /\ s.inFlight # "dispatched"
  /\ (s.staleReq \/ s.reqBuf.active)
  /\ s' = [s EXCEPT !.staleReq = FALSE, !.reqBuf = NoReq]

\* `command_move_focus` (`commands.rs:635-651`) while `inFlight = "dispatched"`:
\* skips any prior-generation `staleReq` sitting ahead in `Messages<PageFocusRequest>`
\* and executes only the request whose generation matches `s.gen`.
\* Mutant "stale_generation_dispatches" omits ONLY the generation comparison
\* while keeping the `inFlight = "dispatched"` gate intact.
ConsumePageRequest(needsConfirm) ==
  /\ s.inFlight = "dispatched"
  /\ (s.reqBuf.active \/ s.staleReq)
  /\ needsConfirm \in BOOLEAN
  /\ IF s.staleReq /\ Mutant = "stale_generation_dispatches"
     THEN s' = [s EXCEPT
            !.staleReq = FALSE,
            !.reqBuf = NoReq,
            !.inFlight = IF needsConfirm THEN "awaiting" ELSE "none",
            !.inFlightTick = 0,
            !.staleDispatched = TRUE
          ]
     ELSE IF s.reqBuf.active
     THEN LET isStale == (s.reqBuf.gen # s.gen \/ s.reqBuf.ws # s.workspace \/ s.pageStale)
          IN s' = [s EXCEPT
               !.staleReq = FALSE,
               !.reqBuf = NoReq,
               !.inFlight = IF needsConfirm THEN "awaiting" ELSE "none",
               !.inFlightTick = 0,
               !.staleDispatched = @ \/ isStale
             ]
     ELSE s' = [s EXCEPT !.staleReq = FALSE]

\* `complete_page_focus` (`focus.rs:422-426`): verified OS focus (`PageFocusConfirmed`)
\* confirms the awaiting target window.
ConfirmPageFocus ==
  /\ s.inFlight = "awaiting"
  /\ s' = [s EXCEPT
       !.inFlight = "none",
       !.inFlightTick = 0
     ]

\* `complete_page_focus` timeout + lost-dispatch recovery (`focus.rs:419-449`,
\* `commands.rs:635-651`):
\* - `AwaitingFocus`: clears via `reset()` once `VERIFY_FOCUS_TIMEOUT` expires.
\* - `Dispatched`: clears immediately when `reqBuf` was evicted by Bevy's double
\*   buffer (or after `VERIFY_FOCUS_TIMEOUT` under sustained keyboard preemption).
\* Mutant "drop_awaiting_focus_timeout" omits deadline expiry for `AwaitingFocus`.
\* Mutant "wedge_dispatched_on_key_preempt" omits lost-request / deadline recovery
\* for `Dispatched`.
PageInFlightTick ==
  /\ s.inFlight \in {"dispatched", "awaiting"}
  /\ (s.inFlight = "dispatched" => ~s.reqBuf.active)
  /\ IF s.inFlight = "awaiting"
     THEN IF Mutant = "drop_awaiting_focus_timeout"
          THEN /\ s.inFlightTick < FocusWaitLimit
               /\ s' = [s EXCEPT !.inFlightTick = @ + 1]
          ELSE IF s.inFlightTick + 1 >= FocusWaitLimit
               THEN s' = [s EXCEPT
                      !.gen = NextGen(@),
                      !.pageActive = FALSE,
                      !.pageTimerArmed = FALSE,
                      !.pageIdleTick = 0,
                      !.pagePending = 0,
                      !.pageDir = "none",
                      !.inFlight = "none",
                      !.inFlightTick = 0,
                      !.pageStale = FALSE,
                      !.staleReq = @ \/ s.reqBuf.active,
                      !.reqBuf = NoReq
                    ]
               ELSE s' = [s EXCEPT !.inFlightTick = @ + 1]
     ELSE IF Mutant = "wedge_dispatched_on_key_preempt"
          THEN /\ s.inFlightTick < FocusWaitLimit
               /\ s' = [s EXCEPT !.inFlightTick = @ + 1]
          ELSE s' = [s EXCEPT
                 !.gen = NextGen(@),
                 !.pageActive = FALSE,
                 !.pageTimerArmed = FALSE,
                 !.pageIdleTick = 0,
                 !.pagePending = 0,
                 !.pageDir = "none",
                 !.inFlight = "none",
                 !.inFlightTick = 0,
                 !.pageStale = FALSE,
                 !.staleReq = @ \/ s.reqBuf.active,
                 !.reqBuf = NoReq
               ]

(***************************************************************************)
(* Swipe, coasting, settling, and cover handoff (`scroll.rs`, `input.rs`,  *)
(* `strip_cover.rs`)                                                       *)
(***************************************************************************)

\* Direct gesture swipe (catching a coast/settle or starting immediately) or
\* modifier-scroll wheel tick (`handle_scroll_wheel`, `input.rs:1443-1533`,
\* `swipe_gesture`, `scroll.rs:368-589`).
\* Clears `ManualStripOffset` and any pre-existing uncovered `RepositionMarker`.
\* Mutant "keep_manual_offset_on_swipe" omits `try_remove::<ManualStripOffset>()`.
StartSwipe(inputKind, withCover) ==
  /\ s.inputsLeft > 0
  /\ inputKind \in {"gesture", "wheel"}
  /\ (inputKind = "gesture" => ~s.paging /\ s.accState = "idle")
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

\* `Event::TouchpadUp` (`scroll.rs:404-454`, `input.rs:1589-1610`):
\* ends `SwipeAccumulator`, clears `fingers_down` / `pageActive`, and opens
\* `RETOUCH_WINDOW` (40ms) when lifting from an active swipe.
LiftFingers ==
  /\ (s.fingersDown \/ s.accState = "active")
  /\ s' = [s EXCEPT
       !.accState = "idle",
       !.fingersDown = FALSE,
       !.retouchReady = (s.swipePhase = "tracking" /\ s.fingersDown),
       !.pageActive = FALSE,
       !.pageTimerArmed = FALSE,
       !.pageIdleTick = 0
     ]

\* `continues_swipe` + `begin_or_retouch` (`scroll.rs:498-505`, `input.rs:533-550`,
\* miri#494): edge-flicker retouch within `SWIPE_RETOUCH_WINDOW` resumes `Active`
\* without re-arming or resetting swipe origin/velocity.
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

\* Fingers held still on trackpad advance toward `HELD_FINGERS_TIMEOUT` (`scroll.rs:692-703`).
HeldTick ==
  /\ s.swipePhase = "tracking"
  /\ s.fingersDown
  /\ s.heldTick < HeldFingersLimit
  /\ s' = [s EXCEPT !.heldTick = @ + 1]

\* `swiping_timeout` (`scroll.rs:674-729`):
\* once `idle_threshold` (after lift / wheel pause) or `HELD_FINGERS_TIMEOUT`
\* (if `TouchpadUp` was dropped) elapses, ends user tracking and transitions
\* either to `coasting` (inertia / auto-center) or directly to `settling`.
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

\* `apply_inertia` + `apply_snap_force` + `swiping_timeout` / `settle_strip`
\* (`scroll.rs:777-861`, `1178-1277`): either enters `SettleEase` settling or
\* decays below `MIN_VELOCITY_PX` and finishes to `idle` (handing any `CoverSwipe`
\* off to a landing `CoverSlide`).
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

\* `settle_strip` (`scroll.rs:1281-1341`): advances `SettleEase` (or instant
\* settle when `animation_speed` is unset) until landing, handing any `CoverSwipe`
\* to a landing `CoverSlide` (`strip_cover.rs:2019-2047`).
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

\* `lift_covers` (`strip_cover.rs:1743-1782`): landing `CoverSlide` lifts once
\* windows settle or `LANDING_TIMEOUT` expires.
LiftCoverSlide ==
  /\ s.coverState = "slide"
  /\ s' = [s EXCEPT !.coverState = "none"]

\* `animate_entities` + `finish_repositions` (`systems.rs:901-941`):
\* completes a deliberate `RepositionMarker`. If an uncovered `Scrolling`
\* component was left alive across the command, `Scrolling` snaps the strip
\* back on the next frame (drift/revert bug).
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
\* 1. `Operation::Focus` preempts `PageFocusRequest` in `command_move_focus`,
\*    decrementing `reqBuf.ttl` (dropping the message after 2 frames).
\* 2. Under `CoverSwipe`, `cover_swipes` hands off cleanly to `CoverSlide` and
\*    removes `Scrolling` (`strip_cover.rs:1958-2000`).
\* 3. On an uncovered strip, `reconcile_scroll_and_reposition` / `settle_strip`
\*    cancels `Scrolling` cleanly before `RepositionMarker` runs.
\* Mutant "orphan_cover_swipe_on_cancel" drops `Scrolling` while leaving `CoverSwipe`.
\* Mutant "keep_scrolling_on_keyboard_reposition" leaves uncovered `Scrolling` alive.
KeyboardCommand(setsManual) ==
  /\ s.inputsLeft > 0
  /\ setsManual \in BOOLEAN
  /\ (s.swipePhase # "idle" \/ s.reqBuf.active \/ s.inFlight # "none" \/ ~s.manualOffset)
  /\ LET nextReq ==
           IF ~setsManual /\ s.reqBuf.active
           THEN IF s.reqBuf.ttl <= 1 THEN NoReq
                ELSE [s.reqBuf EXCEPT !.ttl = @ - 1]
           ELSE s.reqBuf
         coveredCancel == s.coverState = "swipe"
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
          !.reqBuf = nextReq,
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

\* `Event::SpaceChanged` / virtual workspace switch (`workspace.rs`, `scroll.rs:735-774`,
\* `strip_cover.rs:1938-2017`): lands/removes `Scrolling`, clears `ManualStripOffset`,
\* aborts `CoverSwipe`/`CoverSlide`, and resets `PageGestureState`.
\* Mutant "keep_paging_on_workspace_switch" omits `PageGestureState::reset()`.
SpaceOrWorkspaceSwitch ==
  /\ s.inputsLeft > 0
  /\ s.workspace = 0
  /\ (s.swipePhase # "idle" \/ s.pagePending > 0 \/ s.inFlight # "none" \/ s.reqBuf.active \/ s.manualOffset)
  /\ LET resetPaging == Mutant # "keep_paging_on_workspace_switch"
         hadPagingWork == s.pagePending > 0 \/ s.inFlight # "none"
         preUpdateLeak == Mutant = "boundary_after_page_dispatch" /\ (s.pagePending > 0 \/ s.reqBuf.active)
         nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.workspace = 1,
          !.gen = IF resetPaging THEN NextGen(@) ELSE @,
          !.pageActive = IF resetPaging THEN FALSE ELSE @,
          !.pageTimerArmed = IF resetPaging THEN FALSE ELSE @,
          !.pageIdleTick = IF resetPaging THEN 0 ELSE @,
          !.pagePending = IF resetPaging THEN 0 ELSE @,
          !.pageDir = IF resetPaging THEN "none" ELSE @,
          !.inFlight = IF resetPaging THEN "none" ELSE @,
          !.inFlightTick = IF resetPaging THEN 0 ELSE @,
          !.pageStale = IF resetPaging THEN FALSE ELSE (@ \/ hadPagingWork),
          !.staleReq = IF resetPaging THEN (@ \/ s.reqBuf.active) ELSE @,
          !.reqBuf = IF resetPaging THEN NoReq ELSE @,
          !.staleDispatched = @ \/ preUpdateLeak,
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

\* `Event::ConfigRefresh` (`scroll.rs:368-395`, `input.rs:1414-1420`,
\* `strip_cover.rs:779-786`, `1934`): either changes paging parameters in place
\* (`~toggleMode`) or switches between paging and swipe modes (`toggleMode`),
\* resetting `PageGestureState` in `PreUpdate::Demux` before page dispatch,
\* cancelling incompatible active swipe accumulator, and aborting disabled covers.
\* Mutant "keep_paging_on_config_reload" omits `PageGestureState::reset()`.
\* Mutant "boundary_after_page_dispatch" delays the reset until `Update::Events`.
ConfigReload(toggleMode) ==
  /\ s.inputsLeft > 0
  /\ toggleMode \in BOOLEAN
  /\ (s.pagePending > 0 \/ s.inFlight # "none" \/ s.reqBuf.active \/ s.coverState # "none" \/ s.accState # "idle")
  /\ LET resetPaging == Mutant # "keep_paging_on_config_reload"
         hadPagingWork == s.pagePending > 0 \/ s.inFlight # "none"
         preUpdateLeak == Mutant = "boundary_after_page_dispatch" /\ (s.pagePending > 0 \/ s.reqBuf.active)
         nextPaging == IF toggleMode THEN ~s.paging ELSE s.paging
         nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.paging = nextPaging,
          !.accState = "idle",
          !.fingersDown = FALSE,
          !.retouchReady = FALSE,
          !.gen = IF resetPaging THEN NextGen(@) ELSE @,
          !.pageActive = IF resetPaging THEN FALSE ELSE @,
          !.pageTimerArmed = IF resetPaging THEN FALSE ELSE @,
          !.pageIdleTick = IF resetPaging THEN 0 ELSE @,
          !.pagePending = IF resetPaging THEN 0 ELSE @,
          !.pageDir = IF resetPaging THEN "none" ELSE @,
          !.inFlight = IF resetPaging THEN "none" ELSE @,
          !.inFlightTick = IF resetPaging THEN 0 ELSE @,
          !.pageStale = IF resetPaging THEN FALSE ELSE (@ \/ hadPagingWork),
          !.staleReq = IF resetPaging THEN (@ \/ s.reqBuf.active) ELSE @,
          !.reqBuf = IF resetPaging THEN NoReq ELSE @,
          !.staleDispatched = @ \/ preUpdateLeak,
          !.coverState = nextCover
        ]

\* `Event::MissionControlShowAllWindows` (`scroll.rs:368-395`, `triggers.rs:1111-1122`,
\* `strip_cover.rs:1944`): resets `PageGestureState` in `PreUpdate::Demux` before
\* page dispatch/consumption, cancels `Scrolling`, and aborts covers.
\* Mutant "boundary_after_page_dispatch" delays the reset until `Update::Events`.
MissionControlCancel ==
  /\ s.inputsLeft > 0
  /\ (s.swipePhase # "idle" \/ s.coverState # "none" \/ s.pagePending > 0 \/ s.inFlight # "none" \/ s.reqBuf.active)
  /\ LET preUpdateLeak == Mutant = "boundary_after_page_dispatch" /\ (s.pagePending > 0 \/ s.reqBuf.active)
         nextCover ==
           IF s.coverState = "swipe" /\ Mutant = "orphan_cover_swipe_on_cancel"
           THEN "swipe"
           ELSE "none"
     IN s' = [s EXCEPT
          !.inputsLeft = @ - 1,
          !.accState = "idle",
          !.gen = NextGen(@),
          !.pageActive = FALSE,
          !.pageTimerArmed = FALSE,
          !.pageIdleTick = 0,
          !.pagePending = 0,
          !.pageDir = "none",
          !.inFlight = "none",
          !.inFlightTick = 0,
          !.pageStale = FALSE,
          !.staleReq = @ \/ s.reqBuf.active,
          !.reqBuf = NoReq,
          !.staleDispatched = @ \/ preUpdateLeak,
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
  \/ (\E dir \in {"east", "west"}, steps \in {1, 2}, cov \in BOOLEAN : InputCommitGesture(dir, steps, cov))
  \/ TapReset
  \/ PagingTouchDown
  \/ (\E dir \in {"east", "west"}, steps \in {1, 2} : PagingSwipe(dir, steps))
  \/ PagingTouchUp
  \/ PagingIdleTick
  \/ DispatchPageStep
  \/ DrainStaleRequest
  \/ (\E confirm \in BOOLEAN : ConsumePageRequest(confirm))
  \/ ConfirmPageFocus
  \/ PageInFlightTick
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
  \/ (\E toggle \in BOOLEAN : ConfigReload(toggle))
  \/ MissionControlCancel

\* System-driven progress actions that must eventually run even if the user
\* never lifts fingers (`LiftFingers`, `PagingTouchUp` excluded) or the OS drops
\* focus confirmation (`ConfirmPageFocus` excluded).
Progress ==
  \/ PagingIdleTick
  \/ DispatchPageStep
  \/ DrainStaleRequest
  \/ (\E confirm \in BOOLEAN : ConsumePageRequest(confirm))
  \/ PageInFlightTick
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

\* A stale paging generation or a gesture from a prior workspace/Space or
\* config epoch never dispatches a step or mutates focus on the new strip.
StaleGenerationNeverDispatches == ~s.staleDispatched

\* Pending paging steps stay bounded (at most one net direction run up to
\* `MaxPending`) and never linger once paging is disabled or reset.
NoUnboundedPendingQueue ==
  /\ s.pagePending <= MaxPending
  /\ (s.pagePending = 0 <=> s.pageDir = "none")
  /\ (~s.paging => s.pagePending = 0)

\* Interrupting or cancelling a swipe/settle cleanly clears offset/cover handoff:
\* never leaves an orphaned `ManualStripOffset` under active scrolling, never
\* leaves a stale `CoverSwipe` without an active scroll, and never leaves
\* uncovered `Scrolling` fighting or reverting a deliberate reposition.
NoOvershootOrDriftOnCancel ==
  /\ ~s.cancelDrifted
  /\ (s.swipePhase # "idle" => ~s.manualOffset)
  /\ (s.coverState = "swipe" => s.swipePhase # "idle")
  /\ ~(s.swipePhase # "idle" /\ s.repositionActive)

\* Liveness: every active paging gesture, queued pending step, or in-flight
\* (`Dispatched` / `AwaitingFocus`) request eventually dispatches or clears
\* once inputs stop, even if the user never lifts fingers or OS focus
\* confirmation is dropped.
InFlightEventuallyClears ==
  (s.pageActive \/ s.pagePending > 0 \/ s.inFlight # "none")
  ~> (~s.pageActive /\ s.pagePending = 0 /\ s.inFlight = "none")

\* Liveness: every active swipe, coasting phase, `SettleEase`, or cover
\* handoff eventually settles or cancels back to idle with no cover left up.
SettlingEventuallyIdle ==
  (s.swipePhase # "idle" \/ s.coverState # "none") ~> (s.swipePhase = "idle" /\ s.coverState = "none")

=============================================================================
