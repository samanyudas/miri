---------------------------- MODULE CaptureAccess ----------------------------
(***************************************************************************)
(* Screen Recording refusal latching and preflight flapping invariants in  *)
(* Paneru (`vendor/paneru/crates/paneru-engine/src/ecs/slice_photos.rs`    *)
(* and `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`).       *)
(*                                                                         *)
(* Each action corresponds to one ECS system step, capture reply, or       *)
(* macOS TCC preflight / config change event.                              *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" models the fixed code; negative mutants revert individual fixes.

Mutants == {
  "none",
  "renewal_ignores_refusal",
  "slice_preflight_flap",
  "cover_preflight_flap",
  "drop_delayed_slice_refusal",
  "drop_delayed_cover_refusal",
  "stale_refusal_poisons_epoch"
}
ASSUME Mutant \in Mutants

VARIABLE s
vars == <<s>>

Init ==
  \E configOn, preflight \in BOOLEAN :
    s = [
      configOn |-> configOn,
      preflight |-> preflight,
      \* slice_photos::SliceAccess: "off", "on", "refused"
      sliceAccess |-> IF configOn /\ preflight THEN "on" ELSE "off",
      sliceRefusedPreflight |-> FALSE,
      queued |-> 0,
      inFlight |-> "none",       \* "none", "showing", "renewal"
      \* Orphaned asks (superseded or timed out past timeout) from the current
      \* active epoch vs an earlier ended epoch (`on_since_generation` / `allowed_since_generation`).
      sliceOrphanCurrent |-> FALSE,
      sliceOrphanStale |-> FALSE,
      \* strip_cover::Access: "off", "allowed", "refused"
      coverAccess |-> IF configOn /\ preflight THEN "allowed" ELSE "off",
      coverInFlight |-> FALSE,
      coverOrphanCurrent |-> FALSE,
      coverOrphanStale |-> FALSE,
      \* Ghost variables: whether macOS refused a capture since the last config change
      sliceRefused |-> FALSE,
      coverRefused |-> FALSE,
      capturedAfterSliceRefusal |-> FALSE,
      capturedAfterCoverRefusal |-> FALSE,
      staleRefusalPoisoned |-> FALSE
    ]

\* macOS tccd preflight flips (for example transient EMFILE returning false then recovering to true).
PreflightFlips ==
  s' = [s EXCEPT !.preflight = ~@]

\* User reloads or toggles config (`config.is_changed()`), clearing prior refusal latches.
\* Leaving `on`/`allowed` retires in-flight/current-epoch asks to stale; staying `on`/`allowed`
\* keeps the current epoch continuous.
ConfigReload(enabled) ==
  LET nextSlice == IF enabled /\ s.preflight THEN "on" ELSE "off"
      nextCover == IF enabled /\ s.preflight THEN "allowed" ELSE "off"
      sliceStayedOn == s.sliceAccess = "on" /\ nextSlice = "on"
      coverStayedAllowed == s.coverAccess = "allowed" /\ nextCover = "allowed"
  IN s' = [s EXCEPT
       !.configOn = enabled,
       !.sliceAccess = nextSlice,
       !.sliceRefusedPreflight = FALSE,
       !.queued = IF nextSlice = "on" THEN @ ELSE 0,
       !.inFlight = IF nextSlice = "on" THEN @ ELSE "none",
       !.sliceOrphanCurrent = IF sliceStayedOn THEN @ ELSE FALSE,
       !.sliceOrphanStale = IF sliceStayedOn THEN @ ELSE (@ \/ s.sliceOrphanCurrent \/ (s.inFlight # "none")),
       !.coverAccess = nextCover,
       !.coverInFlight = IF nextCover = "allowed" THEN @ ELSE FALSE,
       !.coverOrphanCurrent = IF coverStayedAllowed THEN @ ELSE FALSE,
       !.coverOrphanStale = IF coverStayedAllowed THEN @ ELSE (@ \/ s.coverOrphanCurrent \/ s.coverInFlight),
       !.sliceRefused = FALSE,
       !.coverRefused = FALSE
     ]

\* slice_photos::refresh_slices: queues showing slices and renewals when On.
SliceRefreshQueues ==
  /\ s.sliceAccess = "on"
  /\ s.queued < 2
  /\ s' = [s EXCEPT !.queued = 2]

\* slice_photos::start_queued_photos: starts next queued ask when On.
SliceStartQueued(kind) ==
  /\ kind \in {"showing", "renewal"}
  /\ s.sliceAccess = "on"
  /\ s.inFlight = "none"
  /\ s.queued > 0
  /\ s' = [s EXCEPT
       !.queued = @ - 1,
       !.inFlight = kind,
       !.capturedAfterSliceRefusal = @ \/ s.sliceRefused
     ]

\* slice_photos::present_slices / renew_kept_on_swipe: starts a direct capture when On.
SliceStartDirect(kind) ==
  /\ kind \in {"showing", "renewal"}
  /\ s.sliceAccess = "on"
  /\ s.inFlight = "none"
  /\ s' = [s EXCEPT
       !.inFlight = kind,
       !.capturedAfterSliceRefusal = @ \/ s.sliceRefused
     ]

\* An in-flight slice ask is superseded (scrolled off, resized, or timed out) while
\* macOS still finishes the capture asynchronously in the current epoch.
SliceAskSuperseded ==
  /\ s.sliceAccess = "on"
  /\ s.inFlight # "none"
  /\ s' = [s EXCEPT !.inFlight = "none", !.sliceOrphanCurrent = TRUE]

\* slice_photos::receive_photos: capture succeeds.
SliceReplyOk ==
  /\ s.inFlight # "none"
  /\ s' = [s EXCEPT !.inFlight = "none"]

\* slice_photos::receive_photos / receive_renewal: macOS returns PhotoError::Refused.
SliceReplyRefused ==
  /\ s.inFlight # "none"
  /\ IF Mutant = "renewal_ignores_refusal" /\ s.inFlight = "renewal"
     THEN s' = [s EXCEPT !.inFlight = "none", !.sliceRefused = TRUE]
     ELSE IF Mutant = "slice_preflight_flap"
     THEN s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.sliceRefusedPreflight = s.preflight,
            !.queued = 0,
            !.inFlight = "none",
            !.sliceOrphanCurrent = FALSE,
            !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent,
            !.sliceRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.queued = 0,
            !.inFlight = "none",
            !.sliceOrphanCurrent = FALSE,
            !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent,
            !.sliceRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a superseded/timed-out slice ask from
\* the current On epoch (slice_photos.rs: `is_current_epoch`).
SliceOrphanRefused ==
  /\ s.sliceAccess = "on"
  /\ s.sliceOrphanCurrent
  /\ IF Mutant = "drop_delayed_slice_refusal"
     THEN s' = [s EXCEPT !.sliceOrphanCurrent = FALSE, !.sliceRefused = TRUE]
     ELSE s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.queued = 0,
            !.inFlight = "none",
            !.sliceOrphanCurrent = FALSE,
            !.sliceOrphanStale = @ \/ (s.inFlight # "none"),
            !.sliceRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a slice ask from an earlier ended epoch.
SliceStaleOrphanRefused ==
  /\ s.sliceAccess = "on"
  /\ s.sliceOrphanStale
  /\ LET nextAccess == IF Mutant = "stale_refusal_poisons_epoch" THEN "refused" ELSE s.sliceAccess IN
     s' = [s EXCEPT
       !.sliceAccess = nextAccess,
       !.queued = IF nextAccess = "refused" THEN 0 ELSE @,
       !.inFlight = IF nextAccess = "refused" THEN "none" ELSE @,
       !.sliceOrphanStale = FALSE,
       !.staleRefusalPoisoned = @ \/ (nextAccess = "refused")
     ]

\* slice_photos::update_access on periodic REFRESH timer (config unchanged).
SliceUpdateAccess ==
  IF ~s.configOn
  THEN s' = [s EXCEPT
         !.sliceAccess = "off",
         !.queued = 0,
         !.inFlight = "none",
         !.sliceOrphanCurrent = FALSE,
         !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent \/ (s.inFlight # "none")
       ]
  ELSE IF s.sliceAccess = "refused"
  THEN IF Mutant = "slice_preflight_flap" /\ s.preflight # s.sliceRefusedPreflight
       THEN s' = [s EXCEPT !.sliceAccess = IF s.preflight THEN "on" ELSE "off"]
       ELSE UNCHANGED s
  ELSE LET next == IF s.preflight THEN "on" ELSE "off"
           stayedOn == s.sliceAccess = "on" /\ next = "on"
       IN s' = [s EXCEPT
            !.sliceAccess = next,
            !.queued = IF next = "on" THEN @ ELSE 0,
            !.inFlight = IF next = "on" THEN @ ELSE "none",
            !.sliceOrphanCurrent = IF stayedOn THEN @ ELSE FALSE,
            !.sliceOrphanStale = IF stayedOn THEN @ ELSE (@ \/ s.sliceOrphanCurrent \/ (s.inFlight # "none"))
          ]

\* strip_cover::refresh_cover_photos: starts a cover capture when Allowed.
CoverStartCapture ==
  /\ s.coverAccess = "allowed"
  /\ ~s.coverInFlight
  /\ s' = [s EXCEPT
       !.coverInFlight = TRUE,
       !.capturedAfterCoverRefusal = @ \/ s.coverRefused
     ]

\* An in-flight cover ask times out past ASK_TIMEOUT or is superseded by a title change / morph abort.
CoverAskSuperseded ==
  /\ s.coverAccess = "allowed"
  /\ s.coverInFlight
  /\ s' = [s EXCEPT !.coverInFlight = FALSE, !.coverOrphanCurrent = TRUE]

\* strip_cover::apply_cover_reply: cover capture succeeds.
CoverReplyOk ==
  /\ s.coverInFlight
  /\ s' = [s EXCEPT !.coverInFlight = FALSE]

\* strip_cover::apply_cover_reply: macOS returns PhotoError::Refused.
CoverReplyRefused ==
  /\ s.coverInFlight
  /\ IF Mutant = "cover_preflight_flap"
     THEN s' = [s EXCEPT
            !.coverAccess = IF s.preflight THEN "refused" ELSE "off",
            !.coverInFlight = FALSE,
            !.coverOrphanCurrent = FALSE,
            !.coverOrphanStale = @ \/ s.coverOrphanCurrent,
            !.coverRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.coverAccess = "refused",
            !.coverInFlight = FALSE,
            !.coverOrphanCurrent = FALSE,
            !.coverOrphanStale = @ \/ s.coverOrphanCurrent,
            !.coverRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a timed-out/retitled/aborted cover ask from
\* the current Allowed epoch (strip_cover.rs: `is_current_epoch`).
CoverOrphanRefused ==
  /\ s.coverAccess = "allowed"
  /\ s.coverOrphanCurrent
  /\ IF Mutant = "drop_delayed_cover_refusal"
     THEN s' = [s EXCEPT !.coverOrphanCurrent = FALSE, !.coverRefused = TRUE]
     ELSE s' = [s EXCEPT
            !.coverAccess = "refused",
            !.coverInFlight = FALSE,
            !.coverOrphanCurrent = FALSE,
            !.coverOrphanStale = @ \/ s.coverInFlight,
            !.coverRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a cover ask from an earlier ended epoch.
CoverStaleOrphanRefused ==
  /\ s.coverAccess = "allowed"
  /\ s.coverOrphanStale
  /\ LET nextAccess == IF Mutant = "stale_refusal_poisons_epoch" THEN "refused" ELSE s.coverAccess IN
     s' = [s EXCEPT
       !.coverAccess = nextAccess,
       !.coverInFlight = IF nextAccess = "refused" THEN FALSE ELSE @,
       !.coverOrphanStale = FALSE,
       !.staleRefusalPoisoned = @ \/ (nextAccess = "refused")
     ]

\* strip_cover::check_access on periodic ACCESS_CHECK timer (config unchanged).
CoverCheckAccess ==
  IF ~s.configOn
  THEN s' = [s EXCEPT
         !.coverAccess = "off",
         !.coverInFlight = FALSE,
         !.coverOrphanCurrent = FALSE,
         !.coverOrphanStale = @ \/ s.coverOrphanCurrent \/ s.coverInFlight
       ]
  ELSE IF s.coverAccess = "refused"
  THEN IF Mutant = "cover_preflight_flap" /\ ~s.preflight
       THEN s' = [s EXCEPT !.coverAccess = "off", !.coverInFlight = FALSE]
       ELSE UNCHANGED s
  ELSE LET next == IF s.preflight THEN "allowed" ELSE "off"
           stayedAllowed == s.coverAccess = "allowed" /\ next = "allowed"
       IN s' = [s EXCEPT
            !.coverAccess = next,
            !.coverInFlight = IF next = "allowed" THEN @ ELSE FALSE,
            !.coverOrphanCurrent = IF stayedAllowed THEN @ ELSE FALSE,
            !.coverOrphanStale = IF stayedAllowed THEN @ ELSE (@ \/ s.coverOrphanCurrent \/ s.coverInFlight)
          ]

Next ==
  \/ PreflightFlips
  \/ \E enabled \in BOOLEAN : ConfigReload(enabled)
  \/ SliceRefreshQueues
  \/ \E kind \in {"showing", "renewal"} : SliceStartQueued(kind)
  \/ \E kind \in {"showing", "renewal"} : SliceStartDirect(kind)
  \/ SliceAskSuperseded
  \/ SliceReplyOk
  \/ SliceReplyRefused
  \/ SliceOrphanRefused
  \/ SliceStaleOrphanRefused
  \/ SliceUpdateAccess
  \/ CoverStartCapture
  \/ CoverAskSuperseded
  \/ CoverReplyOk
  \/ CoverReplyRefused
  \/ CoverOrphanRefused
  \/ CoverStaleOrphanRefused
  \/ CoverCheckAccess

Spec == Init /\ [][Next]_vars

(***************************************************************************)
(* Invariants.                                                             *)
(***************************************************************************)

\* Once macOS refuses any slice photo or kept-photo renewal, no further slice
\* capture starts until Config reloads.
NoSliceCaptureAfterRefusal == ~s.capturedAfterSliceRefusal

\* Once macOS refuses a cover capture, no further cover capture starts until
\* Config reloads.
NoCoverCaptureAfterRefusal == ~s.capturedAfterCoverRefusal

\* Any slice refusal immediately latches Refused and empties queued/in-flight work.
RefusalClearsSliceQueue ==
  s.sliceRefused => (s.sliceAccess = "refused" /\ s.queued = 0 /\ s.inFlight = "none")

\* Transient preflight flaps (false -> true) never reopen a refused latch.
RefusedStandsAcrossPreflightFlap ==
  /\ (s.sliceRefused => s.sliceAccess = "refused")
  /\ (s.coverRefused => s.coverAccess = "refused")

\* A delayed Refused reply from a prior Off or Refused epoch never poisons a freshly reopened epoch.
StaleRefusalNeverPoisonsFreshEpoch == ~s.staleRefusalPoisoned

=============================================================================
