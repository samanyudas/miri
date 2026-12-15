---------------------------- MODULE CaptureAccess ----------------------------
(***************************************************************************)
(* Screen Recording refusal latching and preflight flapping invariants in  *)
(* Paneru (`vendor/paneru/src/ecs/slice_photos.rs` and                     *)
(* `vendor/paneru/src/ecs/strip_cover.rs`).                                *)
(*                                                                         *)
(* Each action corresponds to one ECS system step, capture reply, or       *)
(* macOS TCC preflight / config change event.                              *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" models the fixed code; negative mutants revert individual fixes.

Mutants == {"none", "renewal_ignores_refusal", "slice_preflight_flap", "cover_preflight_flap"}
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
      \* strip_cover::Access: "off", "allowed", "refused"
      coverAccess |-> IF configOn /\ preflight THEN "allowed" ELSE "off",
      coverInFlight |-> FALSE,
      \* Ghost variables: whether macOS refused a capture since the last config change
      sliceRefused |-> FALSE,
      coverRefused |-> FALSE,
      capturedAfterSliceRefusal |-> FALSE,
      capturedAfterCoverRefusal |-> FALSE
    ]

\* macOS tccd preflight flips (for example transient EMFILE returning false then recovering to true).
PreflightFlips ==
  s' = [s EXCEPT !.preflight = ~@]

\* User reloads or toggles config (`config.is_changed()`), clearing prior refusal latches.
ConfigReload(enabled) ==
  s' = [s EXCEPT
    !.configOn = enabled,
    !.sliceAccess = IF enabled /\ s.preflight THEN "on" ELSE "off",
    !.sliceRefusedPreflight = FALSE,
    !.queued = IF enabled /\ s.preflight THEN @ ELSE 0,
    !.inFlight = IF enabled /\ s.preflight THEN @ ELSE "none",
    !.coverAccess = IF enabled /\ s.preflight THEN "allowed" ELSE "off",
    !.coverInFlight = IF enabled /\ s.preflight THEN @ ELSE FALSE,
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
            !.sliceRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.queued = 0,
            !.inFlight = "none",
            !.sliceRefused = TRUE
          ]

\* slice_photos::update_access on periodic REFRESH timer (config unchanged).
SliceUpdateAccess ==
  IF ~s.configOn
  THEN s' = [s EXCEPT !.sliceAccess = "off", !.queued = 0, !.inFlight = "none"]
  ELSE IF s.sliceAccess = "refused"
  THEN IF Mutant = "slice_preflight_flap" /\ s.preflight # s.sliceRefusedPreflight
       THEN s' = [s EXCEPT !.sliceAccess = IF s.preflight THEN "on" ELSE "off"]
       ELSE UNCHANGED s
  ELSE LET next == IF s.preflight THEN "on" ELSE "off" IN
       s' = [s EXCEPT
         !.sliceAccess = next,
         !.queued = IF next = "on" THEN @ ELSE 0,
         !.inFlight = IF next = "on" THEN @ ELSE "none"
       ]

\* strip_cover::refresh_cover_photos: starts a cover capture when Allowed.
CoverStartCapture ==
  /\ s.coverAccess = "allowed"
  /\ ~s.coverInFlight
  /\ s' = [s EXCEPT
       !.coverInFlight = TRUE,
       !.capturedAfterCoverRefusal = @ \/ s.coverRefused
     ]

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
            !.coverRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.coverAccess = "refused",
            !.coverInFlight = FALSE,
            !.coverRefused = TRUE
          ]

\* strip_cover::check_access on periodic ACCESS_CHECK timer (config unchanged).
CoverCheckAccess ==
  IF ~s.configOn
  THEN s' = [s EXCEPT !.coverAccess = "off", !.coverInFlight = FALSE]
  ELSE IF s.coverAccess = "refused"
  THEN IF Mutant = "cover_preflight_flap" /\ ~s.preflight
       THEN s' = [s EXCEPT !.coverAccess = "off", !.coverInFlight = FALSE]
       ELSE UNCHANGED s
  ELSE LET next == IF s.preflight THEN "allowed" ELSE "off" IN
       s' = [s EXCEPT
         !.coverAccess = next,
         !.coverInFlight = IF next = "allowed" THEN @ ELSE FALSE
       ]

Next ==
  \/ PreflightFlips
  \/ \E enabled \in BOOLEAN : ConfigReload(enabled)
  \/ SliceRefreshQueues
  \/ \E kind \in {"showing", "renewal"} : SliceStartQueued(kind)
  \/ \E kind \in {"showing", "renewal"} : SliceStartDirect(kind)
  \/ SliceReplyOk
  \/ SliceReplyRefused
  \/ SliceUpdateAccess
  \/ CoverStartCapture
  \/ CoverReplyOk
  \/ CoverReplyRefused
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

=============================================================================
