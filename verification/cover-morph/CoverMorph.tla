----------------------------- MODULE CoverMorph -----------------------------
(***************************************************************************)
(* Resize-cover morph, maximize waiting/refusal rollback, async capture    *)
(* generations, stale-title invalidation, and width-gated unveil in Paneru *)
(* (`vendor/paneru/crates/paneru-engine/src/ecs/strip_cover/resize.rs` and *)
(* `vendor/paneru/crates/paneru-engine/src/ecs/maximize.rs`).              *)
(*                                                                         *)
(* Models:                                                                 *)
(*  - `Stage::{Waiting, Moving, Landing}` and `CoverScreen` visibility     *)
(*  - Mid-morph direction reversals (`Turn`) with both `refresh_ask`       *)
(*    cleanup (`resize.rs:664-680`) and `photos.supersede`                 *)
(*    (`resize.rs:687-694`, `strip_cover.rs:452-464`)                      *)
(*  - Async ScreenCaptureKit asks separated into in-flight OS asks         *)
(*    (`osAsk`), registered asks (`morphAsked`), and staged `Events`-pass  *)
(*    replies (`staged`) consumed by `apply_morph_replies` after           *)
(*    `cover_resizes`                                                      *)
(*  - `pending_unveil` width-fit gating (`shown.width() <= fits.x`)        *)
(*  - `stale_title` / `title_epoch` invalidation and `photos.retitle`      *)
(*    supersession (`strip_cover.rs:429-433`)                              *)
(*  - `RefusingWidth` maximize wait extension (`REFUSED_WAIT`) and         *)
(*    in-place rollback without moving toward the rejected width           *)
(*  - Per-tick landing settlement sampling (`settled` resets to 0 on an    *)
(*    unsettled tick) with bounded `LANDING_TIMEOUT` fallback              *)
(*  - Capture refusal cleanup and mid-morph window despawn abort           *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" models the fixed code; negative mutants replay real bug classes.

Mutants == {
  "none",
  "unveil_before_width_fits",
  "stale_turn_generation_installs",
  "keep_pending_on_retitle",
  "keep_pending_on_turn",
  "keep_pending_on_refusal",
  "ignore_refusing_wait",
  "turn_waiting_from_target",
  "turn_maximize_without_waiting",
  "unveil_while_waiting",
  "wedge_on_refused_wait",
  "drop_landing_timeout",
  "orphan_cover_on_abort"
}
ASSUME Mutant \in Mutants

Widths == {1, 2, 3}           \* Abstract column widths: 1 = 50%, 2 = 75%, 3 = 100% (maximized)
MaxGen == 2                   \* Bounded async ScreenCaptureKit ask generations per morph
MaxTurns == 2                 \* Bounded mid-morph direction reversals (covers 1->2->3->2 and 1->3->2->1)
MaxTitleEpoch == 1            \* Bounded title-change invalidations per morph
OpenWaitLimit == 1            \* Abstract OPEN_WAIT (0.25s)
RefusedWaitLimit == 2         \* Abstract REFUSED_WAIT (0.80s)
LandedFrames == 2             \* LANDED_FRAMES consecutive settled frames before lift
LandingTimeout == 3           \* Abstract LANDING_TIMEOUT when OS fails to settle consecutively

NoAsk == [active |-> FALSE, size |-> 0, epoch |-> 0, turn |-> 0]
NoReply == [active |-> FALSE, gen |-> 0, size |-> 0, epoch |-> 0, turn |-> 0]

VARIABLE s
vars == <<s>>

Init ==
  \E initW \in {1, 3} :
    s = [
      \* Cover lifecycle: "idle", "waiting", "moving", "landing"
      stage |-> "idle",
      coverShown |-> FALSE,
      \* One bounded morph episode per trace so liveness checks finite interactions.
      morphsLeft |-> 1,
      turnsLeft |-> MaxTurns,
      turnEpoch |-> 0,
      \* Two strip windows: w1 resizes/maximizes; w2 is the neighbor column.
      w1Alive |-> TRUE,
      w2Alive |-> TRUE,
      \* Window w1 geometry: resting width saved during Waiting (`waitFromW`),
      \* target width (`toW`), presented width (`shownW`), and installed picture
      \* width (`picturedW`).
      waitFromW |-> 0,
      toW |-> initW,
      shownW |-> initW,
      picturedW |-> initW,
      \* Maximize wait state (`Stage::Waiting`, `open`, `RefusingWidth`).
      openPending |-> FALSE,
      waitTick |-> 0,
      refusingWidth |-> FALSE,
      \* Landing settle counter (`Stage::Landing { deadline, settled }`) and tick clock.
      landedTicks |-> 0,
      landingTick |-> 0,
      \* Capture access ("allowed", "refused") and title invalidation state.
      access |-> "allowed",
      titleEpoch |-> 0,
      staleTitle |-> FALSE,
      \* Active fresh-picture ask tracked on CoverMorph (`refresh_ask`),
      \* registered asks in `photos.morph_asked`, staged `Events`-pass reply in
      \* `photos.morph_replies`, and accepted-but-not-yet-unveiled photo
      \* (`pending_unveil`).
      nextGen |-> 0,
      refreshGen |-> 0,
      refreshSize |-> 0,
      morphAsked |-> {},
      staged |-> NoReply,
      pendingW |-> 0,
      pendingGen |-> 0,
      pendingEpoch |-> 0,
      pendingTurn |-> 0,
      \* Async in-flight OS ScreenCaptureKit requests (may outlive turns/retitles/aborts).
      osAsk |-> [g \in 1..MaxGen |-> NoAsk],
      \* Ghost flags recording safety invariant violations.
      unveiledTooWide |-> FALSE,
      staleInstalled |-> FALSE,
      movedTowardRefused |-> FALSE,
      unveiledWhileWaiting |-> FALSE
    ]

NeedsPicture(t) ==
  t.staleTitle \/ (t.toW > t.picturedW)

BothAlive(t) == t.w1Alive /\ t.w2Alive

\* Start a regular horizontal resize morph from idle (`cover_resizes`, resize.rs:746-925).
StartResize(targetW) ==
  /\ s.stage = "idle"
  /\ s.morphsLeft > 0
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ targetW \in Widths
  /\ targetW # s.shownW
  /\ s' = [s EXCEPT
       !.stage = "moving",
       !.coverShown = TRUE,
       !.morphsLeft = @ - 1,
       !.waitFromW = 0,
       !.toW = targetW,
       !.picturedW = s.shownW,
       !.openPending = FALSE,
       !.waitTick = 0,
       !.refusingWidth = FALSE,
       !.landedTicks = 0,
       !.landingTick = 0,
       !.staleTitle = FALSE
     ]

\* Start a first-time maximize morph from narrow (1) to full (3) without a kept
\* heading picture: enters `Stage::Waiting` (`cover_resizes`, resize.rs:904-923).
StartMaximize ==
  /\ s.stage = "idle"
  /\ s.morphsLeft > 0
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ s.shownW = 1
  /\ s' = [s EXCEPT
       !.stage = "waiting",
       !.coverShown = TRUE,
       !.morphsLeft = @ - 1,
       !.waitFromW = 1,
       !.toW = 3,
       !.shownW = 1,
       !.picturedW = 1,
       !.openPending = TRUE,
       !.waitTick = 0,
       !.refusingWidth = FALSE,
       !.landedTicks = 0,
       !.landingTick = 0,
       !.staleTitle = FALSE
     ]

\* `maximize::hold_frames` observes a narrower OS frame and marks `RefusingWidth`
\* while the maximize cover waits (maximize.rs:810-818).
WindowRefusesWidth ==
  /\ s.stage = "waiting"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ s.openPending
  /\ ~s.refusingWidth
  /\ s' = [s EXCEPT !.refusingWidth = TRUE]

\* `maximize::undo_refused_maximize` restores the refusing window back to `waitFromW`,
\* triggering a turn in `cover_resizes` while the cover is still `Stage::Waiting`
\* (maximize.rs:861-918, resize.rs:650-734).
\* Mutant "turn_waiting_from_target" replays pre-8fad09d2 (`progress()` returning 1.0
\* while Waiting, so the turn started from the rejected maximized width instead of rest).
UndoRefusedMaximize ==
  /\ s.stage = "waiting"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ s.refusingWidth
  /\ LET turnShown == IF Mutant = "turn_waiting_from_target" THEN s.toW ELSE s.waitFromW
         newStage == IF turnShown = s.waitFromW THEN "landing" ELSE "moving"
         badMove == (turnShown # s.waitFromW)
     IN s' = [s EXCEPT
          !.stage = newStage,
          !.turnEpoch = @ + 1,
          !.waitFromW = 0,
          !.toW = s.waitFromW,
          !.shownW = turnShown,
          !.openPending = FALSE,
          !.waitTick = 0,
          !.refusingWidth = FALSE,
          !.landedTicks = 0,
          !.landingTick = 0,
          !.refreshGen = 0,
          !.refreshSize = 0,
          \* Both `refresh_ask` cleanup and `photos.supersede` clear registered asks and
          \* staged replies for w1 on a width-changing turn.
          !.morphAsked = {},
          !.staged = NoReply,
          !.pendingW = 0,
          !.pendingGen = 0,
          !.pendingEpoch = 0,
          !.pendingTurn = 0,
          !.movedTowardRefused = @ \/ badMove
        ]

\* `start_waiting_morphs` (resize.rs:1020-1074): either the OS shows the maximized
\* frame (`osReady = TRUE`, opening onto the window), or `waited` advances until
\* `OPEN_WAIT` (or `REFUSED_WAIT` while `RefusingWidth`).
\* Mutant "ignore_refusing_wait" uses OPEN_WAIT even while `RefusingWidth` is set.
\* Mutant "wedge_on_refused_wait" never times out when `RefusingWidth` is set.
WaitStep(osReady) ==
  /\ s.stage = "waiting"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ (osReady => ~s.refusingWidth)
  /\ IF osReady
     THEN s' = [s EXCEPT
            !.stage = "moving",
            !.waitFromW = 0,
            !.waitTick = 0
          ]
     ELSE IF Mutant = "wedge_on_refused_wait" /\ s.refusingWidth
          THEN /\ s.waitTick < RefusedWaitLimit
               /\ s' = [s EXCEPT !.waitTick = @ + 1]
          ELSE LET nextWaited == s.waitTick + 1
                   limit == IF s.refusingWidth /\ Mutant # "ignore_refusing_wait"
                            THEN RefusedWaitLimit
                            ELSE OpenWaitLimit
               IN IF nextWaited < limit
                  THEN s' = [s EXCEPT !.waitTick = nextWaited]
                  ELSE LET earlyRefusedLaunch == s.refusingWidth /\ nextWaited < RefusedWaitLimit
                       IN s' = [s EXCEPT
                            !.stage = "moving",
                            !.waitFromW = 0,
                            !.openPending = FALSE,
                            !.waitTick = 0,
                            !.movedTowardRefused = @ \/ earlyRefusedLaunch
                          ]

\* Mid-morph direction reversal (`cover_resizes`, resize.rs:646-735): retargets
\* from the currently presented width `shownW` to `newW`, running both
\* `morph.refresh_ask.retain` (`resize.rs:664-680`) and `photos.supersede`
\* (`resize.rs:687-694`, `strip_cover.rs:452-464`) on width change, plus draining
\* any same-frame staged reply during this frame's `apply_morph_replies` pass.
\* Mutant "stale_turn_generation_installs" omits width-change supersession
\* (`refresh_ask.retain` and `photos.supersede`), so an in-flight OS request
\* (`osAsk[g]`) remains registered across a turn away and back and delivers after
\* returning to the old width, installing a pre-turn photo.
\* Mutant "keep_pending_on_turn" retains a mismatched `pending_unveil` across the turn.
\* A `maximize` that grows the window while the pictures rest waits for the
\* window, as `StartMaximize` does (`turn_active_morph`, `morph_open_windows`).
\* Mutant "turn_maximize_without_waiting" replays the turn that moved at once
\* toward a width the app had yet to accept.
Turn(newW, maximize) ==
  /\ s.stage \in {"waiting", "moving", "landing"}
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ s.turnsLeft > 0
  /\ newW \in Widths
  /\ newW # s.toW
  /\ (maximize => newW = 3)
  /\ LET turnShown ==
           IF s.stage = "waiting"
           THEN IF Mutant = "turn_waiting_from_target" THEN s.toW ELSE s.waitFromW
           ELSE s.shownW
         mustWait == maximize /\ s.stage # "moving" /\ turnShown < newW
         waits == mustWait /\ Mutant # "turn_maximize_without_waiting"
         newStage == IF turnShown = newW THEN "landing"
                     ELSE IF waits THEN "waiting"
                     ELSE "moving"
         runTurnSupersede == Mutant # "stale_turn_generation_installs"
         \* `resize.rs:664-680` (`refresh_ask.retain`) and `resize.rs:687-694` (`photos.supersede`)
         \* both clear w1's registered asks on a width-changing turn.
         cleanRefreshAsk == runTurnSupersede
         supersedeWindow == runTurnSupersede
         keepAsk == (s.refreshGen > 0 /\ (s.refreshSize = newW \/ ~cleanRefreshAsk))
         nextAsked ==
           IF supersedeWindow THEN {}
           ELSE IF cleanRefreshAsk /\ s.refreshGen > 0 /\ ~keepAsk THEN s.morphAsked \ {s.refreshGen}
           ELSE s.morphAsked
         \* Any reply already staged in this frame's Events pass is either dropped by
         \* `cover_resizes` or drained by `apply_morph_replies` at the end of this turn's
         \* Layout pass; `stale_turn_generation_installs` models an in-flight OS request
         \* delivered after a turn away and back to the original width.
         nextStaged == NoReply
         keepPending == (s.pendingW > 0 /\ (s.pendingW = newW \/ Mutant = "keep_pending_on_turn"))
         badWaitingTurn ==
           s.stage = "waiting" /\ s.refusingWidth /\ newW = s.waitFromW /\ turnShown # s.waitFromW
     IN s' = [s EXCEPT
          !.stage = newStage,
          !.turnsLeft = @ - 1,
          !.turnEpoch = @ + 1,
          !.waitFromW = IF waits THEN turnShown ELSE 0,
          !.toW = newW,
          !.shownW = turnShown,
          !.openPending = waits,
          !.waitTick = 0,
          !.refusingWidth = FALSE,
          !.landedTicks = 0,
          !.landingTick = 0,
          !.refreshGen = IF keepAsk THEN @ ELSE 0,
          !.refreshSize = IF keepAsk THEN @ ELSE 0,
          !.morphAsked = nextAsked,
          !.staged = nextStaged,
          !.pendingW = IF keepPending THEN @ ELSE 0,
          !.pendingGen = IF keepPending THEN @ ELSE 0,
          !.pendingEpoch = IF keepPending THEN @ ELSE 0,
          !.pendingTurn = IF keepPending THEN @ ELSE 0,
          !.movedTowardRefused = @ \/ badWaitingTurn \/ (mustWait /\ ~waits)
        ]

\* Core Animation advances the cover's presented width one step toward `toW`.
StepMorph ==
  /\ s.stage = "moving"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ s.shownW # s.toW
  /\ LET nextW == IF s.shownW < s.toW THEN s.shownW + 1 ELSE s.shownW - 1
     IN s' = [s EXCEPT !.shownW = nextW]

\* Cover animation reaches `toW` and transitions `Moving -> Landing` (resize.rs:736-742).
MorphLand ==
  /\ s.stage = "moving"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ s.shownW = s.toW
  /\ s' = [s EXCEPT
       !.stage = "landing",
       !.landedTicks = 0,
       !.landingTick = 0
     ]

\* `lift_morphs` (resize.rs:1249-1319): samples settlement independently on every
\* landing tick (`settledNow = TRUE` increments `settled`; `settledNow = FALSE`
\* resets `settled` to 0 even after prior settled ticks) and falls back to
\* `LANDING_TIMEOUT` (`LandingTimeout`).
\* Mutant "drop_landing_timeout" omits the `LANDING_TIMEOUT` fallback, allowing a
\* settled -> unsettled oscillation to wedge the cover over live windows forever.
LiftMorph(settledNow) ==
  /\ s.stage = "landing"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ settledNow \in BOOLEAN
  /\ LET nextSettled == IF settledNow THEN s.landedTicks + 1 ELSE 0
         nextWait == IF s.landingTick < LandingTimeout THEN s.landingTick + 1 ELSE LandingTimeout
         timedOut == (s.landingTick + 1 >= LandingTimeout) /\ (Mutant # "drop_landing_timeout")
     IN IF nextSettled >= LandedFrames \/ timedOut
        THEN s' = [s EXCEPT
               !.stage = "idle",
               !.coverShown = FALSE,
               !.turnsLeft = 0,
               !.waitFromW = 0,
               !.shownW = s.toW,
               !.picturedW = s.toW,
               !.openPending = FALSE,
               !.waitTick = 0,
               !.refusingWidth = FALSE,
               !.landedTicks = 0,
               !.landingTick = 0,
               !.staleTitle = FALSE,
               !.refreshGen = 0,
               !.refreshSize = 0,
               !.morphAsked = {},
               !.staged = NoReply,
               !.pendingW = 0,
               !.pendingGen = 0,
               !.pendingEpoch = 0,
               !.pendingTurn = 0
             ]
        ELSE /\ (nextSettled # s.landedTicks \/ nextWait # s.landingTick)
             /\ s' = [s EXCEPT
                  !.landedTicks = nextSettled,
                  !.landingTick = nextWait
                ]

\* `refresh_morph_pictures` (resize.rs:1331-1426): requests a fresh capture when
\* `needs_picture(w1, toW)` and no active `refresh_ask` matches `toW`.
\* Calls `photos.supersede(subject)` before registering `g` in both
\* `photos.morph_asked` and `morph.refresh_ask`, and starts `osAsk[g]`.
AskFreshPhoto ==
  /\ s.stage \in {"waiting", "moving", "landing"}
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ NeedsPicture(s)
  /\ ~(s.refreshGen > 0 /\ s.refreshSize = s.toW)
  /\ s.nextGen < MaxGen
  /\ LET g == s.nextGen + 1
     IN s' = [s EXCEPT
          !.nextGen = g,
          !.refreshGen = g,
          !.refreshSize = s.toW,
          !.morphAsked = {g},
          !.staged = NoReply,
          !.osAsk = [@ EXCEPT ![g] = [active |-> TRUE, size |-> s.toW, epoch |-> s.titleEpoch, turn |-> s.turnEpoch]]
        ]

\* `WindowTitleChanged` (`keep_cover_photos` + `photos.retitle` + `CoverMorph::invalidate_title`,
\* strip_cover.rs:429-433, 809-824, resize.rs:237-252): bumps `title_epoch`,
\* calls `photos.supersede` (immediately dropping registered `morphAsked` and
\* staged replies while letting in-flight OS requests finish and discard), marks
\* `stale_title`, and drops `refresh_ask` and `pending_unveil`.
\* Mutant "keep_pending_on_retitle" leaves `pending_unveil` queued across the title change.
TitleChanged ==
  /\ s.stage \in {"waiting", "moving", "landing"}
  /\ BothAlive(s)
  /\ s.titleEpoch < MaxTitleEpoch
  /\ LET dropPending == Mutant # "keep_pending_on_retitle"
     IN s' = [s EXCEPT
          !.titleEpoch = @ + 1,
          !.staleTitle = TRUE,
          !.refreshGen = 0,
          !.refreshSize = 0,
          !.morphAsked = {},
          !.staged = NoReply,
          !.pendingW = IF dropPending THEN 0 ELSE @,
          !.pendingGen = IF dropPending THEN 0 ELSE @,
          !.pendingEpoch = IF dropPending THEN 0 ELSE @,
          !.pendingTurn = IF dropPending THEN 0 ELSE @
        ]

\* `keep_cover_photos` (`UpdateSet::Events`, strip_cover.rs:864-887): receives an
\* async OS ScreenCaptureKit reply for `g`. Only replies whose generation is still
\* registered in `photos.morph_asked` are staged into `photos.morph_replies` for
\* `apply_morph_replies`; unregistered replies are discarded immediately.
StagePhotoReply(g) ==
  /\ g \in 1..MaxGen
  /\ s.osAsk[g].active
  /\ ~s.staged.active
  /\ LET ask == s.osAsk[g]
         registered == (s.access = "allowed" /\ g \in s.morphAsked)
     IN s' = [s EXCEPT
          !.osAsk = [@ EXCEPT ![g] = NoAsk],
          !.morphAsked = @ \ {g},
          !.staged =
            IF registered
            THEN [active |-> TRUE, gen |-> g, size |-> ask.size, epoch |-> ask.epoch, turn |-> ask.turn]
            ELSE NoReply
        ]

\* `apply_morph_replies` (`UpdateSet::Layout`, after `cover_resizes`, resize.rs:1434-1522):
\* validates the staged reply against `title_epoch`, `refresh_ask` generation/size,
\* and current `toW`, queueing valid replies in `pending_unveil`.
ApplyMorphReplies ==
  /\ s.staged.active
  /\ s.stage \in {"waiting", "moving", "landing"}
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ LET reply == s.staged
         epochMatches == reply.epoch = s.titleEpoch
         askMatches == (s.refreshGen = reply.gen /\ s.refreshSize = reply.size)
         sizeMatches == reply.size = s.toW
         accepted == epochMatches /\ askMatches /\ sizeMatches /\ NeedsPicture(s)
     IN s' = [s EXCEPT
          !.staged = NoReply,
          !.pendingW = IF accepted THEN s.toW ELSE @,
          !.pendingGen = IF accepted THEN reply.gen ELSE @,
          !.pendingEpoch = IF accepted THEN reply.epoch ELSE @,
          !.pendingTurn = IF accepted THEN reply.turn ELSE @
        ]

\* Async ScreenCaptureKit reply returns `PhotoError::Refused` (`keep_cover_photos`,
\* strip_cover.rs:836-852): latches `Access::Refused`, clears `photos.morph_asked`
\* and `photos.morph_replies` (`photos.clear()`), and calls `morph.clear_pending()`.
\* Mutant "keep_pending_on_refusal" forgets `morph.clear_pending()` for `pending_unveil`.
DeliverPhotoRefused(g) ==
  /\ g \in 1..MaxGen
  /\ s.osAsk[g].active
  /\ s.access = "allowed"
  /\ LET clearPending == Mutant # "keep_pending_on_refusal"
     IN s' = [s EXCEPT
          !.osAsk = [@ EXCEPT ![g] = NoAsk],
          !.access = "refused",
          !.refreshGen = 0,
          !.refreshSize = 0,
          !.morphAsked = {},
          !.staged = NoReply,
          !.pendingW = IF clearPending THEN 0 ELSE @,
          !.pendingGen = IF clearPending THEN 0 ELSE @,
          !.pendingEpoch = IF clearPending THEN 0 ELSE @,
          !.pendingTurn = IF clearPending THEN 0 ELSE @
        ]

\* `unveil_ready_pictures` (resize.rs:1524-1573): runs at the end of `apply_morph_replies`
\* strictly while `access == Allowed`, unveiling a queued fresh picture via
\* `screen.replace_picture` once `shown.width() <= fits.x`.
\* Pictures of a waiting morph rest, so nothing unveils until it moves.
\* Mutant "unveil_before_width_fits" unveils even while `shownW > pendingW`.
\* Mutant "unveil_while_waiting" unveils under a waiting maximize.
UnveilPending ==
  /\ \/ s.stage \in {"moving", "landing"}
     \/ s.stage = "waiting" /\ Mutant = "unveil_while_waiting"
  /\ BothAlive(s)
  /\ s.access = "allowed"
  /\ ~s.staged.active
  /\ s.pendingW > 0
  /\ (s.shownW <= s.pendingW \/ Mutant = "unveil_before_width_fits")
  /\ LET tooWide == s.shownW > s.pendingW
         staleGen == s.pendingGen # s.refreshGen
         staleEpoch == s.pendingEpoch < s.titleEpoch
         staleTurn == s.pendingTurn < s.turnEpoch
         wrongTarget == s.pendingW # s.toW
     IN s' = [s EXCEPT
          !.picturedW = s.pendingW,
          !.staleTitle = FALSE,
          !.pendingW = 0,
          !.pendingGen = 0,
          !.pendingEpoch = 0,
          !.pendingTurn = 0,
          !.unveiledTooWide = @ \/ tooWide,
          !.unveiledWhileWaiting = @ \/ s.stage = "waiting",
          !.staleInstalled = @ \/ staleGen \/ staleEpoch \/ staleTurn \/ wrongTarget
        ]

\* Either the resizing window (w1) or neighbor column (w2) despawns mid-morph.
DespawnWindow(w) ==
  /\ s.stage \in {"waiting", "moving", "landing"}
  /\ BothAlive(s)
  /\ w \in {"w1", "w2"}
  /\ IF w = "w1"
     THEN s' = [s EXCEPT !.w1Alive = FALSE]
     ELSE s' = [s EXCEPT !.w2Alive = FALSE]

\* `cover_resizes` early abort on `!same_windows` or `!has_access` (resize.rs:571-645):
\* cleans pending asks/replies/unveils, hides the cover, and removes `CoverMorph`.
\* Mutant "orphan_cover_on_abort" removes `CoverMorph` without calling `screen.hide`.
AbortMorph ==
  /\ s.stage \in {"waiting", "moving", "landing"}
  /\ (~BothAlive(s) \/ s.access # "allowed")
  /\ s' = [s EXCEPT
       !.stage = "idle",
       !.coverShown = IF Mutant = "orphan_cover_on_abort" THEN TRUE ELSE FALSE,
       !.turnsLeft = 0,
       !.waitFromW = 0,
       !.openPending = FALSE,
       !.waitTick = 0,
       !.refusingWidth = FALSE,
       !.landedTicks = 0,
       !.landingTick = 0,
       !.staleTitle = FALSE,
       !.refreshGen = 0,
       !.refreshSize = 0,
       !.morphAsked = {},
       !.staged = NoReply,
       !.pendingW = 0,
       !.pendingGen = 0,
       !.pendingEpoch = 0,
       !.pendingTurn = 0
     ]

Next ==
  \/ (\E w \in Widths : StartResize(w))
  \/ StartMaximize
  \/ WindowRefusesWidth
  \/ UndoRefusedMaximize
  \/ (\E ready \in BOOLEAN : WaitStep(ready))
  \/ (\E w \in Widths, maximize \in BOOLEAN : Turn(w, maximize))
  \/ StepMorph
  \/ MorphLand
  \/ (\E ok \in BOOLEAN : LiftMorph(ok))
  \/ AskFreshPhoto
  \/ TitleChanged
  \/ (\E g \in 1..MaxGen : StagePhotoReply(g))
  \/ ApplyMorphReplies
  \/ (\E g \in 1..MaxGen : DeliverPhotoRefused(g))
  \/ UnveilPending
  \/ (\E w \in {"w1", "w2"} : DespawnWindow(w))
  \/ AbortMorph

Progress ==
  \/ AbortMorph
  \/ WaitStep(FALSE)
  \/ StepMorph
  \/ MorphLand
  \/ (\E ok \in BOOLEAN : LiftMorph(ok))

Fairness == WF_vars(Progress)
Spec == Init /\ [][Next]_vars /\ Fairness

(***************************************************************************)
(* Safety Invariants & Liveness                                            *)
(***************************************************************************)

\* A fresh picture never replaces the cover's picture while the presented
\* frame is still wider than the new picture (`shown.width() <= fits.x`).
NeverUnveilWiderThanPresented == ~s.unveiledTooWide

\* A photo from a superseded turn epoch, an earlier title epoch, a mismatched
\* ask generation, or a previous turn's target width never installs onto the cover.
StaleAskNeverInstalls == ~s.staleInstalled

\* Once Screen Recording access is refused, no queued unveil, active refresh ask,
\* registered morph ask, or staged reply remains pending.
NoPendingWithoutAccess ==
  (s.access # "allowed") =>
    (s.pendingW = 0 /\ s.refreshGen = 0 /\ s.morphAsked = {} /\ ~s.staged.active)

\* While a waiting maximize has `RefusingWidth`, the cover neither launches
\* before `REFUSED_WAIT` nor turns from the rejected maximized width. A maximize
\* that turns a resting cover waits too, as its app may refuse the width.
RefusedMaximizeNeverMovesTowardRejectedWidth == ~s.movedTowardRefused

\* The pictures of a waiting cover rest: a fresh one would show the window at a
\* size its frame has yet to open to.
WaitingPicturesRest == ~s.unveiledWhileWaiting

\* The cover overlay is shown iff a morph is active, and idle leaves no
\* active wait, ask, or pending-unveil state behind.
CoverOverlayMatchesStage ==
  /\ (s.coverShown <=> (s.stage # "idle"))
  /\ (s.stage = "idle" =>
        ~s.openPending /\ ~s.refusingWidth /\ s.refreshGen = 0 /\ s.pendingW = 0)

\* Every active morph eventually finishes or aborts back to idle with its
\* cover overlay hidden (never wedged hiding live windows, even if landing
\* ticks oscillate between settled and unsettled).
CoverEventuallyDrops ==
  (s.stage # "idle") ~> (s.stage = "idle" /\ ~s.coverShown)

=============================================================================
