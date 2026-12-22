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

CONSTANT Mutant  \* "none", "stale_retry_from", "keep_size_limited", "flush_ignores_questions", "retire_without_lock", "finish_without_write", "drop_retry_unanswered", or "skip_rolled_back_frame"

Mutants == {"none", "stale_retry_from", "keep_size_limited", "flush_ignores_questions", "retire_without_lock", "finish_without_write", "drop_retry_unanswered", "skip_rolled_back_frame"}
ASSUME Mutant \in Mutants

Frames == {"F0", "F1", "F2"}

VARIABLE s
vars == <<s>>

Init ==
  s = [
    \* Actual frame applied on the OS window, or "partial"
    osFrame |-> "F0",
    \* FrameWrites optimistic state on main thread (window_writer.rs:829-837)
    fwFrame |-> "F0",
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

\* Whether FrameWrites skips a request for `toFrame` as already in place.
\* No request is, while an unanswered write stands: the app may have applied any part of it.
\* Mutant "skip_rolled_back_frame" trusts the frame before that write instead.
AlreadyInPlace(toFrame) ==
  IF Mutant = "skip_rolled_back_frame"
  THEN toFrame = EffectiveFrame(s)
  ELSE toFrame = s.fwFrame /\ ~s.hasUnanswered

\* Main thread skips a request (FrameWrites::place/reposition/resize).
SkipWrite(toFrame) ==
  /\ AlreadyInPlace(toFrame)
  /\ ~s.pendingWrite
  /\ ~s.inFlight
  /\ s' = [s EXCEPT !.skippedUnapplied = @ \/ (s.osFrame # toFrame)]

\* Main thread pushes a frame write (FrameWrites::place/reposition/resize).
\* Takes on any unanswered write's `from` and parts under the mailbox lock.
PushWrite(toFrame, withSize) ==
  LET baseFrame == EffectiveFrame(s)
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
       !.hasUnanswered = FALSE,
       !.fwSizeLimitedStale = IF mergedSize THEN FALSE ELSE @,
       !.staleSizeLimitedUse = @ \/ staleUse]

\* Main thread queues an async AX question (window_writer.rs:750-762).
PushQuestion ==
  /\ s.pendingQuestions < 1
  /\ s' = [s EXCEPT !.writerAlive = TRUE, !.pendingQuestions = @ + 1]

\* Main thread reads an external frame change (update_frame / poll_frame / track, window_writer.rs).
\* Clears `fwSizeLimited` (Mutant "keep_size_limited" leaves it populated).
ExternalFrameRead(newFrame) ==
  /\ newFrame # EffectiveFrame(s)
  /\ ~s.pendingWrite
  /\ ~s.inFlight
  /\ s' = [s EXCEPT
       !.osFrame = newFrame,
       !.fwFrame = newFrame,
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

\* Writer completes write: succeeds (optionally size-limited) (window_writer.rs:593-608).
WorkerWriteSucceed(limited) ==
  /\ s.workerState = "writing"
  /\ s' = [s EXCEPT
       !.osFrame = s.inFlightTo,
       !.fwSizeLimited = IF s.inFlightSize THEN limited ELSE @,
       !.fwSizeLimitedStale = IF s.inFlightSize THEN FALSE ELSE @,
       \* mailbox.land() clears in_flight BEFORE questions run; questionsInFlight stays TRUE until questions finish.
       !.inFlight = FALSE,
       !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]

\* Wholly unapplied unanswered write (app did NOT apply inFlightTo; OS is still at inFlightFrom).
\* Merges into pending write if one arrived meanwhile, preserving `inFlightFrom` (Mutant "stale_retry_from" keeps unapplied `pendingFrom`).
WorkerWriteUnanswered ==
  /\ s.workerState = "writing"
  /\ IF s.pendingWrite
     THEN LET mergedFrom == IF Mutant = "stale_retry_from" THEN s.pendingFrom ELSE s.inFlightFrom IN
          s' = [s EXCEPT
            !.pendingSize = @ \/ s.inFlightSize,
            !.pendingFrom = mergedFrom,
            !.staleRetryFrom = @ \/ (s.osFrame # "partial" /\ mergedFrom # s.osFrame),
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]
     ELSE \* No newer write queued: retries once and succeeds.
          s' = [s EXCEPT
            !.osFrame = s.inFlightTo,
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]

\* Unanswered write where the retry ALSO goes unanswered with no newer write queued. The app applied none
\* of it, or (`partly`) its move but not its size.
\* Fixed code records `unanswered` under the mailbox lock so the next push takes on its `from` and parts;
\* `drop_retry_unanswered` leaves `fwFrame` stuck at `inFlightTo`.
WorkerWriteRetryUnanswered(partly) ==
  /\ s.workerState = "writing"
  /\ ~s.pendingWrite
  /\ partly => s.inFlightSize
  /\ IF Mutant = "drop_retry_unanswered"
     THEN s' = [s EXCEPT
            !.osFrame = IF partly THEN "partial" ELSE @,
            !.inFlight = FALSE,
            !.workerState = IF s.workerQuestions > 0 THEN "questions" ELSE "idle"]
     ELSE s' = [s EXCEPT
            !.osFrame = IF partly THEN "partial" ELSE @,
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

Next ==
  \/ (\E f \in Frames, sz \in BOOLEAN : PushWrite(f, sz))
  \/ (\E f \in Frames : SkipWrite(f))
  \/ PushQuestion
  \/ (\E f \in Frames : ExternalFrameRead(f))
  \/ WorkerTakeBatch
  \/ (\E lim \in BOOLEAN : WorkerWriteSucceed(lim))
  \/ WorkerWriteUnanswered
  \/ (\E partly \in BOOLEAN : WorkerWriteRetryUnanswered(partly))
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

\* When no write is queued or in flight, FrameWrites::frame() matches the actual OS frame
\* (even after a double-unanswered retry), unless the app applied only part of an unanswered write.
QuiescentFrameMatchesOS ==
  (~s.pendingWrite /\ ~s.inFlight) =>
    \/ EffectiveFrame(s) = s.osFrame
    \/ (s.osFrame = "partial" /\ s.hasUnanswered)

\* A request skipped as already in place, with no write queued or in flight, is for the frame the window has.
SkippedRequestIsInPlace == ~s.skippedUnapplied
=============================================================================
