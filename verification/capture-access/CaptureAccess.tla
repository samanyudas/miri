---------------------------- MODULE CaptureAccess ----------------------------
(***************************************************************************)
(* Screen Recording refusal latching and preflight flapping invariants in  *)
(* Paneru across the three preview/slice ScreenCaptureKit callers:         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/slice_photos.rs`        *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/overview.rs`            *)
(*     (and `overview_screen.rs` / `overview_screen/live.rs`, scoped to    *)
(*     overview window previews: still photos + live streams; wallpaper    *)
(*     capture in `OverviewScreenOS::load_wallpaper` runs independently of *)
(*     `[overview].previews` and is outside this model)                    *)
(*                                                                         *)
(* Because the three callers share only `configOn`, `preflight`, and       *)
(* `ConfigReload`, each trace picks `caller \in {"slice", "cover",         *)
(* "overview"}` (disjoint union instead of an orthogonal Cartesian         *)
(* product) so TLC explores every caller interleaving without state blowup.*)
(***************************************************************************)
EXTENDS Naturals

CONSTANT Mutant  \* "none" models current Paneru code; "fix_all" models latched + epoch-guarded overview previews; negative mutants revert individual fixes.

Mutants == {
  "none",
  "fix_all",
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
  \E caller \in {"slice", "cover", "overview"}, configOn \in BOOLEAN, preflight \in BOOLEAN :
    s = [
      caller |-> caller,
      configOn |-> configOn,
      preflight |-> preflight,
      \* slice_photos::SliceAccess: "off", "on", "refused"
      sliceAccess |-> IF caller = "slice" /\ configOn /\ preflight THEN "on" ELSE "off",
      sliceConfigReloaded |-> FALSE,
      sliceRefusedPreflight |-> FALSE,
      queued |-> 0,
      inFlight |-> "none",       \* "none", "showing", "renewal"
      \* Orphaned asks (superseded, timed out, or still in flight across a
      \* transient preflight Off flip) from the current config epoch vs an
      \* earlier config epoch (`config_epoch_generation`).
      sliceOrphanCurrent |-> FALSE,
      sliceOrphanStale |-> FALSE,
      \* strip_cover (slice_photos::CaptureAccess): "off", "allowed", "refused"
      coverAccess |-> IF caller = "cover" /\ configOn /\ preflight THEN "allowed" ELSE "off",
      coverConfigReloaded |-> FALSE,
      coverInFlight |-> FALSE,
      coverOrphanCurrent |-> FALSE,
      coverOrphanStale |-> FALSE,
      \* overview window previews (`ecs/overview.rs` + `overview_screen/live.rs`):
      \* "closed", "open_no_previews", "open_previews".
      \* Current code (`Mutant = "none"`):
      \*   1) keeps only per-session `previews: bool` with no cross-session latch;
      \*   2) `Live::poll` drops `Err(PhotoError::Refused)` without telling
      \*      `Overview`, so the next selection step retries `set_live`;
      \*   3) `Overview::follow` keeps `session.generation` unchanged across an
      \*      enabled `ConfigReload`, so a pre-reload still refusal still matches
      \*      `session.generation` and drops previews in the fresh epoch.
      \* `Mutant = "fix_all"` models a cross-session `overviewAccess` refusal
      \* latch, live-refusal propagation, and config-epoch separation on reload.
      overviewStage |-> "closed",
      overviewAccess |-> IF caller = "overview" /\ configOn /\ preflight THEN "allowed" ELSE "off",
      overviewStillInFlight |-> FALSE,
      overviewLiveInFlight |-> FALSE,
      overviewPreReloadStill |-> FALSE,
      overviewOrphanCurrent |-> FALSE,
      overviewOrphanStale |-> FALSE,
      \* Ghost variables: whether macOS refused a capture since the last config change
      sliceRefused |-> FALSE,
      coverRefused |-> FALSE,
      overviewRefused |-> FALSE,
      capturedAfterSliceRefusal |-> FALSE,
      capturedAfterCoverRefusal |-> FALSE,
      capturedAfterOverviewRefusal |-> FALSE,
      staleRefusalPoisoned |-> FALSE,
      overviewStaleRefusalPoisoned |-> FALSE
    ]

\* macOS tccd preflight flips (for example transient EMFILE returning false then recovering to true).
PreflightFlips ==
  s' = [s EXCEPT !.preflight = ~@]

\* User reloads or toggles config (`reset_slice_config_epoch` / `reset_cover_config_epoch`
\* / `Overview::follow` `desk.config.is_changed()`).
ConfigReload(enabled) ==
  IF s.caller = "slice"
  THEN s' = [s EXCEPT
         !.configOn = enabled,
         !.sliceAccess = IF enabled THEN @ ELSE "off",
         !.sliceConfigReloaded = TRUE,
         !.sliceRefusedPreflight = FALSE,
         !.queued = IF enabled /\ s.sliceAccess = "on" THEN @ ELSE 0,
         !.inFlight = "none",
         !.sliceOrphanCurrent = FALSE,
         !.sliceOrphanStale = @ \/ s.sliceOrphanCurrent \/ (s.inFlight # "none"),
         !.sliceRefused = FALSE
       ]
  ELSE IF s.caller = "cover"
  THEN s' = [s EXCEPT
         !.configOn = enabled,
         !.coverAccess = IF enabled THEN @ ELSE "off",
         !.coverConfigReloaded = TRUE,
         !.coverInFlight = FALSE,
         !.coverOrphanCurrent = FALSE,
         !.coverOrphanStale = @ \/ s.coverOrphanCurrent \/ s.coverInFlight,
         !.coverRefused = FALSE
       ]
  ELSE LET nextAccess == IF enabled /\ s.preflight THEN "allowed" ELSE "off"
           nextStage ==
             IF s.overviewStage = "closed" THEN "closed"
             ELSE IF nextAccess = "allowed" THEN "open_previews"
             ELSE "open_no_previews"
           \* `Overview::follow:578-581`: flipping `session.previews` false -> true
           \* calls `session.photograph(None, screen)`, and `session.set_live(...)`
           \* runs on every config change (starting a live lookup whenever previews
           \* are open and no live stream/pending lookup exists, including right
           \* after `OverviewLiveRefused` cleared `pending`).
           newlyEnabled == s.overviewStage = "open_no_previews" /\ nextStage = "open_previews"
           stayedEnabled == s.overviewStage = "open_previews" /\ nextStage = "open_previews"
           \* Under current code (`Mutant = "none"`), `session.generation` is not
           \* bumped when previews stay enabled across `ConfigReload`, so an
           \* outstanding pre-reload still ask still matches the open session.
           \* Under `Mutant = "fix_all"`, `ConfigReload` advances the config epoch
           \* and retires prior-epoch asks to `overviewOrphanStale`.
           nextPreReloadStill ==
             IF stayedEnabled /\ Mutant # "fix_all"
             THEN s.overviewPreReloadStill \/ s.overviewStillInFlight
             ELSE FALSE
           nextOrphanStale ==
             IF stayedEnabled /\ Mutant # "fix_all"
             THEN s.overviewOrphanStale \/ s.overviewOrphanCurrent
             ELSE s.overviewOrphanStale \/ s.overviewOrphanCurrent \/ s.overviewStillInFlight \/ s.overviewLiveInFlight \/ s.overviewPreReloadStill
       IN s' = [s EXCEPT
            !.configOn = enabled,
            !.overviewStage = nextStage,
            !.overviewAccess = nextAccess,
            !.overviewStillInFlight = newlyEnabled,
            !.overviewLiveInFlight = (nextStage = "open_previews"),
            !.overviewPreReloadStill = nextPreReloadStill,
            !.overviewOrphanCurrent = FALSE,
            !.overviewOrphanStale = nextOrphanStale,
            !.overviewRefused = FALSE
          ]

\* slice_photos::refresh_slices: queues showing slices and renewals when On.
SliceRefreshQueues ==
  /\ s.caller = "slice"
  /\ s.sliceAccess = "on"
  /\ s.queued < 2
  /\ s' = [s EXCEPT !.queued = 2]

\* slice_photos::start_queued_photos: starts next queued ask when On.
SliceStartQueued(kind) ==
  /\ s.caller = "slice"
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
  /\ s.caller = "slice"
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
  /\ s.caller = "slice"
  /\ s.sliceAccess = "on"
  /\ s.inFlight # "none"
  /\ s' = [s EXCEPT !.inFlight = "none", !.sliceOrphanCurrent = TRUE]

\* slice_photos::receive_photos: capture succeeds.
SliceReplyOk ==
  /\ s.caller = "slice"
  /\ s.inFlight # "none"
  /\ s' = [s EXCEPT !.inFlight = "none"]

\* slice_photos::receive_photos / receive_renewal: macOS returns PhotoError::Refused.
SliceReplyRefused ==
  /\ s.caller = "slice"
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
\* (`slice_photos.rs: CaptureEpoch::is_current_epoch`). Latches even while sliceAccess = "off".
SliceOrphanRefused ==
  /\ s.caller = "slice"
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
  /\ s.caller = "slice"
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
  /\ s.caller = "slice"
  /\ IF ~s.configOn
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
  /\ s.caller = "cover"
  /\ s.coverAccess = "allowed"
  /\ ~s.coverInFlight
  /\ s' = [s EXCEPT
       !.coverInFlight = TRUE,
       !.capturedAfterCoverRefusal = @ \/ s.coverRefused
     ]

\* An in-flight cover ask times out past ASK_TIMEOUT or is superseded by a title change / morph abort.
CoverAskSuperseded ==
  /\ s.caller = "cover"
  /\ s.coverAccess = "allowed"
  /\ s.coverInFlight
  /\ s' = [s EXCEPT !.coverInFlight = FALSE, !.coverOrphanCurrent = TRUE]

\* strip_cover::apply_cover_reply: cover capture succeeds.
CoverReplyOk ==
  /\ s.caller = "cover"
  /\ s.coverInFlight
  /\ s' = [s EXCEPT !.coverInFlight = FALSE]

\* strip_cover::keep_cover_photos: macOS returns PhotoError::Refused.
CoverReplyRefused ==
  /\ s.caller = "cover"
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
\* (`slice_photos.rs: CaptureEpoch::is_current_epoch`, via `strip_cover.rs`). Latches even while coverAccess = "off".
CoverOrphanRefused ==
  /\ s.caller = "cover"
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
  /\ s.caller = "cover"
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
  /\ s.caller = "cover"
  /\ IF ~s.configOn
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

(***************************************************************************)
(* Window overview previews (`ecs/overview.rs`, `overview_screen/live.rs`) *)
(***************************************************************************)

\* `Overview::open` (`ecs/overview.rs:471-476`):
\* computes `previews = desk.config.overview_previews() && screen.may_photograph()`
\* and starts still (`session.photograph`) and live (`session.set_live`)
\* window preview captures when `previews` is true. Under current code
\* (`Mutant = "none"`), `Overview` has no cross-session refusal latch, so
\* reopening after a refusal starts captures again whenever `preflight` is true.
OverviewOpen ==
  /\ s.caller = "overview"
  /\ s.overviewStage = "closed"
  /\ LET latched == (Mutant = "fix_all" /\ s.overviewAccess = "refused")
         previews == s.configOn /\ s.preflight /\ ~latched
     IN s' = [s EXCEPT
          !.overviewStage = IF previews THEN "open_previews" ELSE "open_no_previews",
          !.overviewStillInFlight = previews,
          !.overviewLiveInFlight = previews,
          !.capturedAfterOverviewRefusal = @ \/ (previews /\ s.overviewRefused)
        ]

\* `Overview::close` (`ecs/overview.rs:480`): destroys `Session` (losing per-session
\* `previews = false`). Any in-flight current-epoch still capture becomes an
\* orphaned reply for the current config epoch; pre-reload still asks retire to stale.
OverviewClose ==
  /\ s.caller = "overview"
  /\ s.overviewStage # "closed"
  /\ s' = [s EXCEPT
       !.overviewStage = "closed",
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewPreReloadStill = FALSE,
       !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight,
       !.overviewOrphanStale = @ \/ s.overviewPreReloadStill
     ]

\* `Overview::receive` (`ecs/overview.rs:545-561`): still preview capture succeeds.
OverviewStillReplyOk ==
  /\ s.caller = "overview"
  /\ s.overviewStillInFlight
  /\ s' = [s EXCEPT !.overviewStillInFlight = FALSE]

\* `Overview::receive`: macOS returns `PhotoError::Refused` for an open session's still ask.
\* Current code (`Mutant = "none"`) clears only `session.previews = false`
\* (`drop_photos`) without latching `overviewAccess = "refused"`.
OverviewStillReplyRefused ==
  /\ s.caller = "overview"
  /\ s.overviewStillInFlight
  /\ s' = [s EXCEPT
       !.overviewStage = IF s.overviewStage = "open_previews" THEN "open_no_previews" ELSE @,
       !.overviewAccess = IF Mutant = "fix_all" THEN "refused" ELSE @,
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewPreReloadStill = FALSE,
       !.overviewOrphanCurrent = FALSE,
       !.overviewOrphanStale = @ \/ s.overviewPreReloadStill \/ (IF Mutant = "fix_all" THEN s.overviewOrphanCurrent \/ s.overviewLiveInFlight ELSE FALSE),
       !.overviewRefused = TRUE
     ]

\* `Live::poll` (`overview_screen/live.rs:284-289`): live preview lookup succeeds.
OverviewLiveReplyOk ==
  /\ s.caller = "overview"
  /\ s.overviewLiveInFlight
  /\ s' = [s EXCEPT !.overviewLiveInFlight = FALSE]

\* `Live::poll` (`overview_screen/live.rs:284-289`): `with_shareable_content`
\* returns `Err(PhotoError::Refused)`. Current code (`Mutant = "none"`) clears
\* `self.pending` and does NOT notify `Overview`, leaving `session.previews = true`
\* so the next selection step retries ScreenCaptureKit within the same session.
\* `Mutant = "fix_all"` reports the refusal to `Overview`, latching `overviewAccess`.
OverviewLiveRefused ==
  /\ s.caller = "overview"
  /\ s.overviewLiveInFlight
  /\ IF Mutant = "fix_all"
     THEN s' = [s EXCEPT
            !.overviewStage = IF s.overviewStage = "open_previews" THEN "open_no_previews" ELSE @,
            !.overviewAccess = "refused",
            !.overviewStillInFlight = FALSE,
            !.overviewLiveInFlight = FALSE,
            !.overviewOrphanCurrent = FALSE,
            !.overviewOrphanStale = @ \/ s.overviewOrphanCurrent \/ s.overviewStillInFlight,
            !.overviewRefused = TRUE
          ]
     ELSE s' = [s EXCEPT
            !.overviewLiveInFlight = FALSE,
            !.overviewRefused = TRUE
          ]

\* `Overview::select` -> `Session::set_live` (`ecs/overview.rs:607`): moving the
\* selection while `session.previews` is still true asks `Live::start` again.
OverviewSelectLiveRetry ==
  /\ s.caller = "overview"
  /\ s.overviewStage = "open_previews"
  /\ ~s.overviewLiveInFlight
  /\ s' = [s EXCEPT
       !.overviewLiveInFlight = TRUE,
       !.capturedAfterOverviewRefusal = @ \/ s.overviewRefused
     ]

\* Pre-reload still capture returning `PhotoError::Refused` while the same overview
\* session stayed open across an enabled `ConfigReload` (`Overview::follow:573`
\* keeps `session.generation` unchanged, so `Overview::receive:548` accepts the
\* pre-reload refusal and drops previews in the fresh config epoch).
OverviewPreReloadStillRefused ==
  /\ s.caller = "overview"
  /\ s.overviewStage = "open_previews"
  /\ s.overviewPreReloadStill
  /\ s' = [s EXCEPT
       !.overviewStage = "open_no_previews",
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewPreReloadStill = FALSE,
       !.overviewStaleRefusalPoisoned = TRUE
     ]

\* Delayed `PhotoError::Refused` arrives after `Overview::close` for an ask
\* started in the current config epoch (`ecs/overview.rs:548` drops it because
\* `self.session` is `None` or its generation changed; `fix_all` latches it).
OverviewOrphanRefused ==
  /\ s.caller = "overview"
  /\ s.configOn
  /\ s.overviewOrphanCurrent
  /\ s' = [s EXCEPT
       !.overviewStage = IF Mutant = "fix_all" /\ s.overviewStage = "open_previews" THEN "open_no_previews" ELSE @,
       !.overviewAccess = IF Mutant = "fix_all" THEN "refused" ELSE @,
       !.overviewStillInFlight = IF Mutant = "fix_all" THEN FALSE ELSE @,
       !.overviewLiveInFlight = IF Mutant = "fix_all" THEN FALSE ELSE @,
       !.overviewOrphanCurrent = FALSE,
       !.overviewRefused = TRUE
     ]

\* Delayed `PhotoError::Refused` arrives for an overview preview ask from a prior config epoch.
OverviewStaleOrphanRefused ==
  /\ s.caller = "overview"
  /\ s.configOn
  /\ s.overviewAccess \in {"allowed", "off"}
  /\ s.overviewOrphanStale
  /\ LET nextAccess == IF Mutant = "stale_refusal_poisons_epoch" THEN "refused" ELSE s.overviewAccess IN
     s' = [s EXCEPT
       !.overviewAccess = nextAccess,
       !.overviewStillInFlight = IF nextAccess = "refused" THEN FALSE ELSE @,
       !.overviewLiveInFlight = IF nextAccess = "refused" THEN FALSE ELSE @,
       !.overviewOrphanStale = FALSE,
       !.overviewStaleRefusalPoisoned = @ \/ (nextAccess = "refused")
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
  \/ OverviewOpen
  \/ OverviewClose
  \/ OverviewStillReplyOk
  \/ OverviewStillReplyRefused
  \/ OverviewLiveReplyOk
  \/ OverviewLiveRefused
  \/ OverviewSelectLiveRetry
  \/ OverviewPreReloadStillRefused
  \/ OverviewOrphanRefused
  \/ OverviewStaleOrphanRefused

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

\* Once macOS refuses an overview window preview capture (still or live), no
\* further overview preview capture starts within the session or across
\* close/reopen until Config reloads. (Excludes wallpaper capture.)
NoOverviewCaptureAfterRefusal == ~s.capturedAfterOverviewRefusal

\* Any slice refusal immediately latches Refused and empties queued/in-flight work.
RefusalClearsSliceQueue ==
  s.sliceRefused => (s.sliceAccess = "refused" /\ s.queued = 0 /\ s.inFlight = "none")

\* Transient preflight flaps (false -> true) never reopen a refused latch.
RefusedStandsAcrossPreflightFlap ==
  /\ (s.sliceRefused => s.sliceAccess = "refused")
  /\ (s.coverRefused => s.coverAccess = "refused")
  /\ (Mutant = "fix_all" => (s.overviewRefused => s.overviewAccess = "refused"))

\* A delayed Refused reply from a prior Off or Refused epoch never poisons a freshly reopened slice/cover epoch.
StaleRefusalNeverPoisonsFreshEpoch == ~s.staleRefusalPoisoned

\* A pre-reload overview preview Refused reply never disables previews in a freshly reloaded config epoch.
OverviewStaleRefusalNeverPoisonsFreshEpoch == ~s.overviewStaleRefusalPoisoned

=============================================================================
