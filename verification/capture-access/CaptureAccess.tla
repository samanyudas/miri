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
  "drop_slice_refusal_when_off",
  "drop_cover_refusal_when_off",
  "keep_reload_flag_on_refusal",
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
      sliceConfigReloaded |-> FALSE,
      sliceRefusedPreflight |-> FALSE,
      queued |-> 0,
      inFlight |-> "none",       \* "none", "showing", "renewal"
      \* Orphaned asks (superseded, timed out, or still in flight across a
      \* transient preflight Off flip) from the current config epoch vs an
      \* earlier config epoch (`config_epoch_generation`).
      sliceOrphanCurrent |-> FALSE,
      sliceOrphanStale |-> FALSE,
      \* strip_cover::Access: "off", "allowed", "refused"
      coverAccess |-> IF configOn /\ preflight THEN "allowed" ELSE "off",
      coverConfigReloaded |-> FALSE,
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

\* User reloads or toggles config (`reset_slice_config_epoch` / `reset_cover_config_epoch`).
\* Runs in UpdateSet::Events before `renew_kept_on_swipe`, `keep_cover_photos`,
\* and PostUpdate access checks: advances `config_epoch_generation` unconditionally,
\* sets pending reload flags for `update_access`/`check_access`, and turns access
\* `off` immediately when disabled while leaving enabled access intact until the
\* next access check consumes the reload flag.
ConfigReload(enabled) ==
  s' = [s EXCEPT
    !.configOn = enabled,
    !.sliceAccess = IF enabled THEN @ ELSE "off",
    !.sliceConfigReloaded = TRUE,
    !.sliceRefusedPreflight = FALSE,
    !.queued = IF enabled /\ s.sliceAccess = "on" THEN @ ELSE 0,
    !.inFlight = "none",
    !.sliceOrphanCurrent = FALSE,
    !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent \/ (s.inFlight # "none"),
    !.coverAccess = IF enabled THEN @ ELSE "off",
    !.coverConfigReloaded = TRUE,
    !.coverInFlight = FALSE,
    !.coverOrphanCurrent = FALSE,
    !.coverOrphanStale = @ \/ s.coverOrphanCurrent \/ s.coverInFlight,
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
  /\ LET nextReloaded == IF Mutant = "keep_reload_flag_on_refusal" THEN s.sliceConfigReloaded ELSE FALSE IN
     IF Mutant = "renewal_ignores_refusal" /\ s.inFlight = "renewal"
     THEN s' = [s EXCEPT !.inFlight = "none", !.sliceRefused = TRUE]
     ELSE IF Mutant = "slice_preflight_flap"
     THEN s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.sliceConfigReloaded = nextReloaded,
            !.sliceRefusedPreflight = s.preflight,
            !.queued = 0,
            !.inFlight = "none",
            !.sliceOrphanCurrent = FALSE,
            !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent,
            !.sliceRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.sliceConfigReloaded = nextReloaded,
            !.queued = 0,
            !.inFlight = "none",
            !.sliceOrphanCurrent = FALSE,
            !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent,
            !.sliceRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a superseded, timed-out, or
\* preflight-interrupted slice ask from the current config epoch
\* (`slice_photos.rs: is_current_epoch`). Latches even while sliceAccess = "off".
SliceOrphanRefused ==
  /\ s.configOn
  /\ s.sliceAccess \in {"on", "off"}
  /\ s.sliceOrphanCurrent
  /\ LET nextReloaded == IF Mutant = "keep_reload_flag_on_refusal" THEN s.sliceConfigReloaded ELSE FALSE IN
     IF Mutant = "drop_delayed_slice_refusal"
        \/ (Mutant = "drop_slice_refusal_when_off" /\ s.sliceAccess = "off")
     THEN s' = [s EXCEPT !.sliceOrphanCurrent = FALSE, !.sliceRefused = TRUE]
     ELSE s' = [s EXCEPT
            !.sliceAccess = "refused",
            !.sliceConfigReloaded = nextReloaded,
            !.queued = 0,
            !.inFlight = "none",
            !.sliceOrphanCurrent = FALSE,
            !.sliceOrphanStale = @ \/ (s.inFlight # "none"),
            !.sliceRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a slice ask from a prior config epoch.
SliceStaleOrphanRefused ==
  /\ s.configOn
  /\ s.sliceAccess \in {"on", "off"}
  /\ s.sliceOrphanStale
  /\ LET nextAccess == IF Mutant = "stale_refusal_poisons_epoch" THEN "refused" ELSE s.sliceAccess IN
     s' = [s EXCEPT
       !.sliceAccess = nextAccess,
       !.queued = IF nextAccess = "refused" THEN 0 ELSE @,
       !.inFlight = IF nextAccess = "refused" THEN "none" ELSE @,
       !.sliceOrphanStale = FALSE,
       !.staleRefusalPoisoned = @ \/ (nextAccess = "refused")
     ]

\* slice_photos::update_access on pending reload or periodic REFRESH timer.
\* Consumes `sliceConfigReloaded`; transient preflight Off flips clear queued
\* work but keep in-flight asks in the current config epoch (`sliceOrphanCurrent`).
SliceUpdateAccess ==
  IF ~s.configOn
  THEN s' = [s EXCEPT
         !.sliceAccess = "off",
         !.sliceConfigReloaded = FALSE,
         !.queued = 0,
         !.inFlight = "none",
         !.sliceOrphanCurrent = FALSE,
         !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent \/ (s.inFlight # "none")
       ]
  ELSE IF s.sliceAccess = "refused" /\ ~s.sliceConfigReloaded
  THEN IF Mutant = "slice_preflight_flap" /\ s.preflight # s.sliceRefusedPreflight
       THEN s' = [s EXCEPT !.sliceAccess = IF s.preflight THEN "on" ELSE "off"]
       ELSE UNCHANGED s
  ELSE LET next == IF s.preflight THEN "on" ELSE "off"
       IN s' = [s EXCEPT
            !.sliceAccess = next,
            !.sliceConfigReloaded = FALSE,
            !.queued = IF next = "on" THEN @ ELSE 0,
            !.inFlight = IF next = "on" THEN @ ELSE "none",
            !.sliceOrphanCurrent = IF next = "on" THEN @ ELSE (@ \/ (s.inFlight # "none"))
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

\* strip_cover::keep_cover_photos: macOS returns PhotoError::Refused.
CoverReplyRefused ==
  /\ s.coverInFlight
  /\ LET nextReloaded == IF Mutant = "keep_reload_flag_on_refusal" THEN s.coverConfigReloaded ELSE FALSE IN
     IF Mutant = "cover_preflight_flap"
     THEN s' = [s EXCEPT
            !.coverAccess = IF s.preflight THEN "refused" ELSE "off",
            !.coverConfigReloaded = nextReloaded,
            !.coverInFlight = FALSE,
            !.coverOrphanCurrent = FALSE,
            !.coverOrphanStale = @ \/ s.coverOrphanCurrent,
            !.coverRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.coverAccess = "refused",
            !.coverConfigReloaded = nextReloaded,
            !.coverInFlight = FALSE,
            !.coverOrphanCurrent = FALSE,
            !.coverOrphanStale = @ \/ s.coverOrphanCurrent,
            !.coverRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a timed-out, retitled, aborted, or
\* preflight-interrupted cover ask from the current config epoch
\* (`strip_cover.rs: is_current_epoch`). Latches even while coverAccess = "off".
CoverOrphanRefused ==
  /\ s.configOn
  /\ s.coverAccess \in {"allowed", "off"}
  /\ s.coverOrphanCurrent
  /\ LET nextReloaded == IF Mutant = "keep_reload_flag_on_refusal" THEN s.coverConfigReloaded ELSE FALSE IN
     IF Mutant = "drop_delayed_cover_refusal"
        \/ (Mutant = "drop_cover_refusal_when_off" /\ s.coverAccess = "off")
     THEN s' = [s EXCEPT !.coverOrphanCurrent = FALSE, !.coverRefused = TRUE]
     ELSE s' = [s EXCEPT
            !.coverAccess = "refused",
            !.coverConfigReloaded = nextReloaded,
            !.coverInFlight = FALSE,
            !.coverOrphanCurrent = FALSE,
            !.coverOrphanStale = @ \/ s.coverInFlight,
            !.coverRefused = TRUE
          ]

\* Delayed PhotoError::Refused arrives for a cover ask from a prior config epoch.
CoverStaleOrphanRefused ==
  /\ s.configOn
  /\ s.coverAccess \in {"allowed", "off"}
  /\ s.coverOrphanStale
  /\ LET nextAccess == IF Mutant = "stale_refusal_poisons_epoch" THEN "refused" ELSE s.coverAccess IN
     s' = [s EXCEPT
       !.coverAccess = nextAccess,
       !.coverInFlight = IF nextAccess = "refused" THEN FALSE ELSE @,
       !.coverOrphanStale = FALSE,
       !.staleRefusalPoisoned = @ \/ (nextAccess = "refused")
     ]

\* strip_cover::check_access on pending reload or periodic ACCESS_CHECK timer.
\* Consumes `coverConfigReloaded`; transient preflight Off flips keep in-flight
\* asks in the current config epoch (`coverOrphanCurrent`).
CoverCheckAccess ==
  IF ~s.configOn
  THEN s' = [s EXCEPT
         !.coverAccess = "off",
         !.coverConfigReloaded = FALSE,
         !.coverInFlight = FALSE,
         !.coverOrphanCurrent = FALSE,
         !.coverOrphanStale = @ \/ s.coverOrphanCurrent \/ s.coverInFlight
       ]
  ELSE IF s.coverAccess = "refused" /\ ~s.coverConfigReloaded
  THEN IF Mutant = "cover_preflight_flap" /\ ~s.preflight
       THEN s' = [s EXCEPT !.coverAccess = "off", !.coverInFlight = FALSE]
       ELSE UNCHANGED s
  ELSE LET next == IF s.preflight THEN "allowed" ELSE "off"
       IN s' = [s EXCEPT
            !.coverAccess = next,
            !.coverConfigReloaded = FALSE,
            !.coverInFlight = IF next = "allowed" THEN @ ELSE FALSE,
            !.coverOrphanCurrent = IF next = "allowed" THEN @ ELSE (@ \/ s.coverInFlight)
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
