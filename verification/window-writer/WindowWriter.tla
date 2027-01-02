---------------------------- MODULE WindowWriter ----------------------------
(***************************************************************************)
(* Multi-threaded WindowWriters + Mailbox + FrameWrites protocol in Paneru  *)
(* (`vendor/paneru/crates/paneru-engine/src/manager/window_writer.rs`).     *)
(*                                                                          *)
(* Models the main ECS thread pushing writes/questions/external reads and   *)
(* flushing, concurrently with the per-app writer thread taking batches,    *)
(* handling unanswered writes, running questions, finishing, and retiring.  *)
(*                                                                          *)
(* An app can apply the move of a write and leave its size unanswered. The  *)
(* OS frame is then "partial": neither the frame before the write nor the   *)
(* one it asked for. Which part was applied is outside this single-frame    *)
(* abstraction.                                                             *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant
Mutants == {
  "none", "stale_retry_from", "keep_size_limited", "flush_ignores_questions",
  "retire_without_lock", "finish_without_write", "drop_retry_unanswered",
  "skip_rolled_back_frame", "skip_after_stale_read", "clear_unanswered_on_matching_read",
  "clear_on_matching_fifo_read", "cancel_leaves_stale_frame", "cancel_skips_exit_restore"
}
ASSUME Mutant \in Mutants

Frames == {"F0", "F1", "F2"}

VARIABLE s
vars == <<s>>

Init ==
  s = [
    \* Actual frame applied on the OS window, or "partial"
    osFrame |-> "F0",
    \* Up to two FIFO frames (or "partial" from an unanswered combined write's
    \* delayed move) accepted by an async app via AX not yet landed on the OS window
    osQueued1 |-> "none",
    osQueued2 |-> "none",
    \* FrameWrites optimistic state on main thread (window_writer.rs:829-837)
    fwFrame |-> "F0",
    \* Last written frame not yet confirmed by an OS readback (unseen_origin / unseen_size)
    fwUnseen |-> "none",
    \* Whether an unanswered write left the app's queued state ambiguous (Unseen::Ambiguous)
    fwAmbiguous |-> FALSE,
    fwSizeLimited |-> FALSE,
    fwSizeLimitedStale |-> FALSE,
    \* Recorded unanswered retry fallback on Shared (window_writer.rs: `unanswered`)
    hasUnanswered |-> FALSE,
    unansweredFrom |-> "F0",
    unansweredSize |-> FALSE,
    \* Mailbox queue (protected by Mutex<Queue>)
    writerAlive |-> FALSE,
    pendingWrite |-> FALSE,
    pendingFrom |-> "F0",
    pendingTo |-> "F0",
    pendingSize |-> FALSE,
    pendingQuestions |-> 0,
    \* Writer thread execution state: "idle", "writing", "questions"
    workerState |-> "idle",
    inFlight |-> FALSE,
    questionsInFlight |-> FALSE,
    inFlightFrom |-> "F0",
    inFlightTo |-> "F0",
    inFlightSize |-> FALSE,
    workerQuestions |-> 0,
    \* finish() protocol state
    needsFinish |-> FALSE,
    \* Ghost variables for invariant checks
    wroteSinceFinish |-> FALSE,
    lostWork |-> FALSE,
    finishViolation |-> FALSE,
    flushWhileBusy |-> FALSE,
    staleRetryFrom |-> FALSE,
    staleSizeLimitedUse |-> FALSE,
    skippedUnapplied |-> FALSE
  ]

EffectiveFrame(t) == IF t.hasUnanswered THEN t.unansweredFrom ELSE t.fwFrame

\* The frame the OS has applied, or will reach once all queued async writes land.
\* A queued "partial" entry represents an unanswered combined write's delayed move
\* (new position, old size) landing in FIFO order.
EffectiveOsFrame(t) ==
  IF t.osQueued2 # "none" THEN t.osQueued2
  ELSE IF t.osQueued1 # "none" THEN t.osQueued1
  ELSE t.osFrame

\* Whether FrameWrites skips a request for `toFrame` as already in place.
\* No request is, while an unanswered write stands or an unseen write for another
\* frame may still be queued inside an asynchronous app.
\* Mutant "skip_rolled_back_frame" trusts the frame before an unanswered write.
\* Mutant "skip_after_stale_read" ignores `fwUnseen` after a stale readback.
AlreadyInPlace(toFrame) ==
  LET unseenMatches == ~s.fwAmbiguous /\ (s.fwUnseen = "none" \/ s.fwUnseen = toFrame) IN
  IF Mutant = "skip_rolled_back_frame"
  THEN IF s.hasUnanswered
       THEN toFrame = EffectiveFrame(s)
       ELSE toFrame = s.fwFrame /\ unseenMatches
  ELSE IF Mutant = "skip_after_stale_read"
  THEN toFrame = s.fwFrame /\ ~s.hasUnanswered
  ELSE toFrame = s.fwFrame /\ unseenMatches /\ ~s.hasUnanswered

\* Main thread skips a request (FrameWrites::place/reposition/resize).
SkipWrite(toFrame) ==
  /\ AlreadyInPlace(toFrame)
  /\ ~s.pendingWrite
  /\ ~s.inFlight
  /\ s' = [s EXCEPT !.skippedUnapplied = @ \/ (EffectiveOsFrame(s) # toFrame)]

\* Main thread pushes a frame write (FrameWrites::place/reposition/resize).
\* Takes on any unanswered write's `from` and parts under the mailbox lock.
\* Uses `fwUnseen` (when a known frame) as `pendingFrom` so a stale readback before
\* an async app lands queued writes does not poison retry rollback.
\* Marks `fwAmbiguous` whenever an earlier unanswered or different unseen write
\* may still be ahead in the app's FIFO queue (Mutant "clear_on_matching_fifo_read"
\* resets `fwAmbiguous` to FALSE on push, letting a stale matching read clear A -> B -> A).
PushWrite(toFrame, withSize) ==
  LET baseFrame ==
        IF s.hasUnanswered THEN s.unansweredFrom
        ELSE IF s.fwUnseen \in Frames THEN s.fwUnseen
        ELSE s.fwFrame
      unseenMatches == ~s.fwAmbiguous /\ (s.fwUnseen = "none" \/ s.fwUnseen = toFrame)
      nextAmbiguous ==
        IF Mutant = "clear_on_matching_fifo_read"
        THEN FALSE
        ELSE s.hasUnanswered \/ ~unseenMatches
      mergedSize == withSize \/ (s.hasUnanswered /\ s.unansweredSize)
      staleUse == (~mergedSize /\ s.fwSizeLimited /\ s.fwSizeLimitedStale)
  IN
  /\ ~AlreadyInPlace(toFrame)
  /\ ~s.pendingWrite  \* Keep single-slot pending queue finite
  /\ s' = [s EXCEPT
       !.writerAlive = TRUE,
       !.pendingWrite = TRUE,
       !.pendingFrom = baseFrame,
       !.pendingTo = toFrame,
       !.pendingSize = mergedSize,
       !.fwFrame = toFrame,
       !.fwUnseen = toFrame,
       !.fwAmbiguous = nextAmbiguous,
       !.hasUnanswered = FALSE,
       !.fwSizeLimitedStale = IF mergedSize THEN FALSE ELSE @,
       !.staleSizeLimitedUse = @ \/ staleUse]

\* Main thread queues an async AX question (window_writer.rs:750-762).
PushQuestion ==
  /\ s.pendingQuestions < 1
  /\ s' = [s EXCEPT !.writerAlive = TRUE, !.pendingQuestions = @ + 1]

\* Main thread reads an external frame change and adopts it (update_frame / poll_frame + adopt).
\* Clears `fwSizeLimited` (Mutant "keep_size_limited" leaves it populated).
ExternalFrameRead(newFrame) ==
  /\ newFrame # EffectiveFrame(s)
  /\ ~s.pendingWrite
  /\ ~s.inFlight
  /\ s.osQueued1 = "none"
  /\ s.osQueued2 = "none"
  /\ s' = [s EXCEPT
       !.osFrame = newFrame,
       !.fwFrame = newFrame,
       !.fwUnseen = "none",
       !.fwAmbiguous = FALSE,
       !.hasUnanswered = FALSE,
       !.fwSizeLimited = IF Mutant = "keep_size_limited" THEN @ ELSE FALSE,
       !.fwSizeLimitedStale = IF Mutant = "keep_size_limited" THEN s.fwSizeLimited ELSE FALSE]

\* Main thread reads the pre-write OS frame before an asynchronous app lands `osQueued`
\* or `osPartialQueued` (e.g., `window_resize_verifier` calling `update_frame`).
\* Whenever an unanswered write is cleared by a readback, mark `fwAmbiguous = TRUE`
\* because the unanswered write may still have a partial or staging move queued.
\* Mutant "clear_unanswered_on_matching_read" clears ambiguity when rollback and unseen match `osFrame`.
StaleFrameRead ==
  /\ ~s.pendingWrite
  /\ ~s.inFlight
  /\ s.osQueued1 # "none"
  /\ s.osFrame \in Frames
  /\ LET unseenMatches == ~s.fwAmbiguous /\ (s.fwUnseen = "none" \/ s.fwUnseen = s.osFrame)
         nextAmbiguous ==
           IF s.hasUnanswered
           THEN IF Mutant = "clear_unanswered_on_matching_read"
                THEN s.unansweredFrom # s.osFrame \/ ~unseenMatches
                ELSE TRUE
           ELSE s.fwAmbiguous
         nextUnseen ==
           IF s.hasUnanswered
           THEN IF nextAmbiguous THEN s.unansweredFrom ELSE "none"
           ELSE IF ~s.fwAmbiguous /\ s.fwUnseen = s.osFrame THEN "none" ELSE s.fwUnseen
     IN
     s' = [s EXCEPT
       !.fwFrame = s.osFrame,
       !.fwUnseen = nextUnseen,
       !.fwAmbiguous = nextAmbiguous,
       !.hasUnanswered = FALSE,
       !.fwSizeLimited = IF Mutant = "keep_size_limited" THEN @ ELSE FALSE,
       !.fwSizeLimitedStale = IF Mutant = "keep_size_limited" THEN s.fwSizeLimited ELSE FALSE]

\* Writer thread pops next batch under lock (window_writer.rs:480-520).
\* Sets `needsFinish` only when a write batch is taken (Mutant "finish_without_write" sets it on question-only batches too).
WorkerTakeBatch ==
  /\ s.writerAlive
  /\ s.workerState = "idle"
  /\ (s.pendingWrite \/ s.pendingQuestions > 0)
  /\ s' = [s EXCEPT
       !.workerState = IF s.pendingWrite THEN "writing" ELSE "questions",
       !.inFlight = s.pendingWrite,
       !.questionsInFlight = (Mutant # "flush_ignores_questions") /\ (s.pendingQuestions > 0),
       !.inFlightFrom = s.pendingFrom,
       !.inFlightTo = s.pendingTo,
       !.inFlightSize = s.pendingSize,
       !.pendingWrite = FALSE,
       !.workerQuestions = s.pendingQuestions,
       !.pendingQuestions = 0,
       !.needsFinish = IF Mutant = "finish_without_write" THEN TRUE ELSE (@ \/ s.pendingWrite),
       !.wroteSinceFinish = @ \/ s.pendingWrite]

\* Writer completes write: succeeds immediately or appends to an async app's
\* 2-slot FIFO queue (`delayed`), preserving any earlier queued full or "partial"
\* entry in FIFO order (S8, S11).
WorkerWriteSucceed(limited, delayed) ==
  /\ s.workerState = "writing"
  /\ (delayed =>
        /\ s.osQueued2 = "none"
        /\ (s.osQueued1 = "none" => (s.osFrame \in Frames /\ s.inFlightTo # s.osFrame))
        /\ (s.osQueued1 # "none" => s.inFlightTo # s.osQueued1))
  /\ s' = [s EXCEPT
       !.osFrame = IF delayed THEN s.osFrame ELSE s.inFlightTo,
       !.osQueued1 =
         IF ~delayed THEN "none"
         ELSE IF s.osQueued1 = "none" THEN s.inFlightTo
         ELSE s.osQueued1,
       !.osQueued2 =
         IF ~delayed THEN "none"
         ELSE IF s.osQueued1 # "none" THEN s.inFlightTo
         ELSE "none",
       !.fwSizeLimited = IF s.inFlightSize THEN limited ELSE @,
       !.fwSizeLimitedStale = IF s.inFlightSize THEN FALSE ELSE @,
       \* mailbox.land() clears in_flight BEFORE questions run; questionsInFlight stays TRUE until questions finish.
       !.inFlight = FALSE,
       !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]

\* Asynchronous app applies its next queued AX write (full frame or "partial")
\* in FIFO order, leaving any later entry queued (S5, S8, S11).
AppLandDelayedWrite ==
  /\ s.osQueued1 # "none"
  /\ s' = [s EXCEPT
       !.osFrame = s.osQueued1,
       !.osQueued1 = s.osQueued2,
       !.osQueued2 = "none"]

\* Wholly unapplied unanswered write (app did NOT apply inFlightTo; OS is still at inFlightFrom).
\* Merges into pending write if one arrived meanwhile, preserving `inFlightFrom` (Mutant "stale_retry_from" keeps unapplied `pendingFrom`)
\* and marking `pendingAmbiguous = TRUE` (S6).
WorkerWriteUnanswered ==
  /\ s.workerState = "writing"
  /\ IF s.pendingWrite
     THEN LET mergedFrom == IF Mutant = "stale_retry_from" THEN s.pendingFrom ELSE s.inFlightFrom IN
          s' = [s EXCEPT
            !.pendingSize = @ \/ s.inFlightSize,
            !.pendingFrom = mergedFrom,
            !.staleRetryFrom = @ \/ (EffectiveOsFrame(s) # "partial" /\ mergedFrom # s.osFrame /\ mergedFrom # EffectiveOsFrame(s)),
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]
     ELSE \* No newer write queued: retries once and succeeds.
          s' = [s EXCEPT
            !.osFrame = s.inFlightTo,
            !.osQueued1 = "none",
            !.osQueued2 = "none",
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]

\* Unanswered write where the retry ALSO goes unanswered with no newer write queued.
\* `mode = "none"`: app applied nothing.
\* `mode = "partly"`: app applied move immediately and left size unanswered (`osFrame = "partial"`).
\* `mode = "delayed_part"`: app accepted move asynchronously (`"partial"` FIFO entry) and left size unanswered (S5/S6/S11).
WorkerWriteRetryUnanswered(mode) ==
  /\ s.workerState = "writing"
  /\ ~s.pendingWrite
  /\ (mode # "none" => s.inFlightSize)
  /\ (mode = "delayed_part" =>
        /\ s.osFrame \in Frames
        /\ s.osQueued2 = "none"
        /\ s.osQueued1 # "partial"
        /\ s.inFlightTo # s.osFrame)
  /\ IF Mutant = "drop_retry_unanswered"
     THEN s' = [s EXCEPT
            !.osFrame = IF mode = "partly" THEN "partial" ELSE @,
            !.osQueued1 =
              IF mode = "partly" THEN "none"
              ELSE IF mode = "delayed_part" /\ s.osQueued1 = "none" THEN "partial"
              ELSE @,
            !.osQueued2 =
              IF mode = "partly" THEN "none"
              ELSE IF mode = "delayed_part" /\ s.osQueued1 # "none" THEN "partial"
              ELSE @,
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]
     ELSE s' = [s EXCEPT
            !.osFrame = IF mode = "partly" THEN "partial" ELSE @,
            !.osQueued1 =
              IF mode = "partly" THEN "none"
              ELSE IF mode = "delayed_part" /\ s.osQueued1 = "none" THEN "partial"
              ELSE @,
            !.osQueued2 =
              IF mode = "partly" THEN "none"
              ELSE IF mode = "delayed_part" /\ s.osQueued1 # "none" THEN "partial"
              ELSE @,
            !.hasUnanswered = TRUE,
            !.unansweredFrom = s.inFlightFrom,
            !.unansweredSize = s.inFlightSize,
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]

\* Writer executes drained questions after mailbox.land() (window_writer.rs:628-630).
WorkerRunQuestions ==
  /\ s.workerState = "questions"
  /\ s' = [s EXCEPT !.workerQuestions = 0, !.questionsInFlight = FALSE, !.workerState = "idle"]

\* Writer finishes active batch after settle timeout (window_writer.rs:632-635).
WorkerFinish ==
  /\ s.writerAlive
  /\ s.workerState = "idle"
  /\ ~s.pendingWrite
  /\ s.pendingQuestions = 0
  /\ s.needsFinish
  /\ s' = [s EXCEPT
       !.needsFinish = FALSE,
       !.wroteSinceFinish = FALSE,
       !.finishViolation = @ \/ ~s.wroteSinceFinish]

\* Writer retires after idle timeout (window_writer.rs:636-641, retire holds writers -> queue lock).
WorkerRetire ==
  /\ s.writerAlive
  /\ s.workerState = "idle"
  /\ ~s.needsFinish
  /\ (Mutant = "retire_without_lock" \/ (~s.pendingWrite /\ s.pendingQuestions = 0))
  /\ s' = [s EXCEPT
       !.writerAlive = FALSE,
       !.lostWork = @ \/ s.pendingWrite \/ (s.pendingQuestions > 0),
       !.finishViolation = @ \/ s.wroteSinceFinish]

\* Main thread checks flush() -> Queue::is_finished() (window_writer.rs:461, 806-818).
MainCheckFlush ==
  LET finished == ~s.pendingWrite /\ ~s.inFlight /\ ~s.questionsInFlight /\ ~s.needsFinish /\ s.pendingQuestions = 0 IN
  /\ finished
  /\ s' = [s EXCEPT
       !.flushWhileBusy = @ \/ (s.workerState # "idle"),
       !.finishViolation = @ \/ s.wroteSinceFinish]

\* Conflict exit only (systems/exit.rs, Mailbox::cancel). Cancel a queued
\* move before the writer takes it. Queue::discard does not roll back
\* FrameWrites. Check the quiet frame and a repeat of the same target
\* separately so the first violation cannot mask the second.
CancelQueuedMove ==
  /\ Mutant \in {"cancel_leaves_stale_frame", "cancel_skips_exit_restore"}
  /\ s.pendingWrite /\ ~s.inFlight /\ ~s.pendingSize
  /\ s.osQueued1 = "none" /\ s.osQueued2 = "none"
  /\ s' = [s EXCEPT !.pendingWrite = FALSE, !.pendingQuestions = 0]

Next ==
  \/ CancelQueuedMove
  \/ (\E f \in Frames, sz \in BOOLEAN : PushWrite(f, sz))
  \/ (\E f \in Frames : SkipWrite(f))
  \/ PushQuestion
  \/ (\E f \in Frames : ExternalFrameRead(f))
  \/ StaleFrameRead
  \/ WorkerTakeBatch
  \/ (\E lim \in BOOLEAN, delayed \in BOOLEAN : WorkerWriteSucceed(lim, delayed))
  \/ AppLandDelayedWrite
  \/ WorkerWriteUnanswered
  \/ (\E mode \in {"none", "partly", "delayed_part"} : WorkerWriteRetryUnanswered(mode))
  \/ WorkerRunQuestions
  \/ WorkerFinish
  \/ WorkerRetire
  \/ MainCheckFlush

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Invariants                                                               *)
(***************************************************************************)

\* Retiring a writer thread never drops pending writes or questions.
NoLostWorkOnRetire == ~s.lostWork

\* sink.finish() runs once after each burst that wrote, never without a write
\* before it (or twice in a row), and flush() or retirement never completes
\* with unfinished writes.
FinishOncePerWriteBurst == ~s.finishViolation

\* flush() returning true implies the writer thread is truly idle (not executing a question).
FlushImpliesQuiescent == ~s.flushWhileBusy

\* Merging a wholly unapplied unanswered write into a newer queued write preserves applied `from`.
RetryPreservesAppliedFrom == ~s.staleRetryFrom

\* An external frame read clears stale `size_limited` before a later position-only reposition.
ExternalReadClearsSizeLimited == ~s.staleSizeLimitedUse

\* When no write is queued, in flight, or pending async landing in the app,
\* FrameWrites::frame() (or an unseen write whose landing has not yet been read back)
\* matches the actual OS frame (even after a double-unanswered retry), unless the app
\* applied only part of an unanswered write.
QuiescentFrameMatchesOS ==
  (~s.pendingWrite /\ ~s.inFlight /\ s.osQueued1 = "none" /\ s.osQueued2 = "none") =>
    \/ EffectiveFrame(s) = s.osFrame
    \/ (~s.hasUnanswered /\ (s.fwUnseen = s.osFrame \/ s.fwAmbiguous))
    \/ (s.hasUnanswered /\ s.osFrame = "partial")

\* A request skipped as already in place, with no write queued or in flight, is for the
\* frame the window has (and will keep once any delayed app write lands).
SkippedRequestIsInPlace == ~s.skippedUnapplied
=============================================================================
