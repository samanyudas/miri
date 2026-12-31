---------------------------- MODULE CaptureAccess ----------------------------
(***************************************************************************)
(* Screen Recording refusal latching and preflight flapping invariants in  *)
(* Paneru across the three preview/slice ScreenCaptureKit callers:         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/slice_photos.rs`        *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`         *)
(*   - `vendor/paneru/crates/paneru-engine/src/ecs/overview.rs`            *)
(*     (and `overview_screen.rs` / `overview_screen/live.rs`, covering     *)
(*     overview window previews across shown and `beside` desktop panels:  *)
(*     still photos + live streams; wallpaper capture was removed in       *)
(*     favor of `NSVisualEffectView` live desktop blur)                    *)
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
  "stale_refusal_poisons_epoch",
  "skip_recheck_before_capture",
  "skip_recheck_on_scroll_settle",
  "skip_recheck_on_desktop_switch",
  "keep_beside_photos_on_drop",
  "late_photo_installs_after_drop",
  "skip_idle_revocation_recheck"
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
      \*   3) `Session::follow_settings` keeps `session.generation` unchanged
      \*      across `ConfigReload`, so a pre-reload still refusal still matches
      \*      `session.generation` and drops previews in the fresh epoch.
      \* `Mutant = "fix_all"` models a cross-session `overviewAccess` refusal
      \* latch, live-refusal propagation, and config-epoch separation on reload.
      overviewStage |-> "closed",
      overviewAccess |-> IF caller = "overview" /\ configOn /\ preflight THEN "allowed" ELSE "off",
      overviewBesidePanel |-> FALSE,
      overviewScrolled |-> FALSE,
      overviewShownPhoto |-> FALSE,
      overviewBesidePhoto |-> FALSE,
      overviewLiveActive |-> FALSE,
      overviewStillInFlight |-> FALSE,
      overviewLiveInFlight |-> FALSE,
      overviewPreReloadStill |-> FALSE,
      overviewOrphanCurrent |-> FALSE,
      overviewOrphanStale |-> FALSE,
      \* Ghost variables: whether macOS refused a capture since the last config change,
      \* or an overview capture started without config + Screen Recording permission.
      sliceRefused |-> FALSE,
      coverRefused |-> FALSE,
      overviewRefused |-> FALSE,
      capturedAfterSliceRefusal |-> FALSE,
      capturedAfterCoverRefusal |-> FALSE,
      capturedAfterOverviewRefusal |-> FALSE,
      overviewCapturedWithoutAccess |-> FALSE,
      staleRefusalPoisoned |-> FALSE,
      overviewStaleRefusalPoisoned |-> FALSE
    ]

\* macOS tccd preflight flips (for example transient EMFILE returning false then recovering to true).
PreflightFlips ==
  s' = [s EXCEPT !.preflight = ~@]

\* User reloads or toggles config (`reset_slice_config_epoch` / `reset_cover_config_epoch`
\* / `Overview::sync_previews` -> `Session::follow_settings` when `desk.config.is_changed()`).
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
           \* `Session::follow_settings` (`ecs/overview.rs:1035-1044`): flipping
           \* `session.previews` false -> true calls `session.photograph(screen)`
           \* (covering desktops with panels: shown and `beside` when
           \* `overviewBesidePanel`), and `session.set_live(screen, config)` runs
           \* on every config change (starting a live lookup whenever previews
           \* are open and no live stream/pending lookup exists, including right
           \* after `OverviewLiveRefused` cleared `pending`).
           newlyEnabled == s.overviewStage = "open_no_previews" /\ nextStage = "open_previews"
           dropped == s.overviewStage = "open_previews" /\ nextStage = "open_no_previews"
           \* Under current code (`Mutant = "none"`), `session.generation` is never
           \* bumped on `ConfigReload` while the overview stays open (whether
           \* previews stay enabled or toggle off and back on), so an outstanding
           \* pre-reload still ask still matches `session.generation`.
           \* Under `Mutant = "fix_all"`, `ConfigReload` advances the config epoch
           \* and retires prior-epoch asks to `overviewOrphanStale`.
           nextPreReloadStill ==
             IF s.overviewStage # "closed" /\ Mutant # "fix_all"
             THEN s.overviewPreReloadStill \/ s.overviewStillInFlight
             ELSE FALSE
           nextOrphanStale ==
             IF s.overviewStage # "closed" /\ Mutant # "fix_all"
             THEN s.overviewOrphanStale \/ s.overviewOrphanCurrent \/ s.overviewLiveInFlight
             ELSE s.overviewOrphanStale \/ s.overviewOrphanCurrent \/ s.overviewStillInFlight \/ s.overviewLiveInFlight \/ s.overviewPreReloadStill
           startsCapture == newlyEnabled \/ (nextStage = "open_previews")
       IN s' = [s EXCEPT
            !.configOn = enabled,
            !.overviewStage = nextStage,
            !.overviewAccess = nextAccess,
            !.overviewShownPhoto = IF nextStage = "open_previews" THEN @ ELSE FALSE,
            !.overviewBesidePhoto =
              IF nextStage = "open_previews" THEN @
              ELSE IF dropped /\ Mutant = "keep_beside_photos_on_drop" THEN @
              ELSE FALSE,
            !.overviewLiveActive = IF nextStage = "open_previews" THEN @ ELSE FALSE,
            !.overviewStillInFlight = newlyEnabled,
            !.overviewLiveInFlight = (nextStage = "open_previews"),
            !.overviewPreReloadStill = nextPreReloadStill,
            !.overviewOrphanCurrent = FALSE,
            !.overviewOrphanStale = nextOrphanStale,
            !.overviewRefused = FALSE,
            !.overviewCapturedWithoutAccess = @ \/ (startsCapture /\ (~enabled \/ ~s.preflight))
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
(* Window overview previews (`ecs/overview.rs`, `overview_screen.rs`,      *)
(* `overview_screen/live.rs`)                                              *)
(***************************************************************************)

\* `Overview::open` (`ecs/overview.rs:657-697`):
\* computes `previews = desk.config.overview_previews() && screen.may_photograph()`,
\* creates a panel on the shown desktop and tries to place one on each `beside`
\* desktop (`besidePanel \in BOOLEAN`, `OverviewScreenOS::show` at
\* `overview_screen.rs:768-776`). `Session::photograph` (`ecs/overview.rs:1087-1122`)
\* skips any desktop where `OverviewScreen::has_panel` (`overview_screen.rs:833-835`)
\* is false, so a refused `beside` desktop has no capture asked while hidden and
\* is photographed once it becomes shown. Under current code (`Mutant = "none"`),
\* `Overview` has no cross-session refusal latch, so reopening after a refusal
\* starts captures again whenever `preflight` is true.
OverviewOpen(besidePanel) ==
  /\ s.caller = "overview"
  /\ s.overviewStage = "closed"
  /\ besidePanel \in BOOLEAN
  /\ LET latched == (Mutant = "fix_all" /\ s.overviewAccess = "refused")
         previews == s.configOn /\ s.preflight /\ ~latched
     IN s' = [s EXCEPT
          !.overviewStage = IF previews THEN "open_previews" ELSE "open_no_previews",
          !.overviewBesidePanel = besidePanel,
          !.overviewScrolled = FALSE,
          !.overviewShownPhoto = FALSE,
          !.overviewBesidePhoto = FALSE,
          !.overviewLiveActive = FALSE,
          !.overviewStillInFlight = previews,
          !.overviewLiveInFlight = previews,
          !.capturedAfterOverviewRefusal = @ \/ (previews /\ s.overviewRefused),
          !.overviewCapturedWithoutAccess = @ \/ (previews /\ (~s.configOn \/ ~s.preflight))
        ]

\* `Overview::close` / `Overview::leave` (`ecs/overview.rs:699-726`) and
\* full-screen Space immediate close in `Overview::reconcile`
\* (`ecs/overview.rs:949-963, 1015-1019`) -> `OverviewScreenOS::hide`
\* (`overview_screen.rs:805-835`): destroys `Session` and every desktop panel
\* (shown and `beside`), clears `refused`, stops all live streams, and cancels
\* pending still captures. Any in-flight current-epoch ask becomes an orphaned
\* reply for the current config epoch; pre-reload still asks retire to stale.
OverviewClose ==
  /\ s.caller = "overview"
  /\ s.overviewStage # "closed"
  /\ s' = [s EXCEPT
       !.overviewStage = "closed",
       !.overviewBesidePanel = FALSE,
       !.overviewScrolled = FALSE,
       !.overviewShownPhoto = FALSE,
       !.overviewBesidePhoto = FALSE,
       !.overviewLiveActive = FALSE,
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewPreReloadStill = FALSE,
       !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight,
       !.overviewOrphanStale = @ \/ s.overviewPreReloadStill
     ]

\* `Overview::sync_previews` (`ecs/overview.rs:730-739`, called in `drive:624`
\* and `follow:893`) when `!desk.config.is_changed()`: if Screen Recording was
\* revoked while the overview is open (`session.previews && !screen.may_photograph()`),
\* calls `Session::drop_photos` (`ecs/overview.rs:1132-1137`) to stop live
\* streams and clear pictures across all panels (shown and `beside`).
\* Does NOT re-enable previews if `preflight` later flips back true without a
\* config change.
\* Mutant `skip_idle_revocation_recheck` disables this idle-frame recheck.
OverviewSyncPreviews ==
  /\ Mutant # "skip_idle_revocation_recheck"
  /\ s.caller = "overview"
  /\ s.overviewStage = "open_previews"
  /\ ~s.preflight
  /\ s' = [s EXCEPT
       !.overviewStage = "open_no_previews",
       !.overviewShownPhoto = FALSE,
       !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN @ ELSE FALSE,
       !.overviewLiveActive = FALSE,
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight
     ]

\* `Overview::take(Input::Pan)` non-landed (`ecs/overview.rs:624, 785-807`):
\* runs `sync_previews` first on the tick, then arms `session.scrolled` without
\* starting captures while panning.
OverviewScrollPan ==
  /\ s.caller = "overview"
  /\ s.overviewStage # "closed"
  /\ ~s.overviewScrolled
  /\ IF s.overviewStage = "open_previews" /\ ~s.preflight
     THEN s' = [s EXCEPT
            !.overviewStage = "open_no_previews",
            !.overviewScrolled = TRUE,
            !.overviewShownPhoto = FALSE,
            !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN @ ELSE FALSE,
            !.overviewLiveActive = FALSE,
            !.overviewStillInFlight = FALSE,
            !.overviewLiveInFlight = FALSE,
            !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight
          ]
     ELSE s' = [s EXCEPT !.overviewScrolled = TRUE]

\* `Overview::follow` (`ecs/overview.rs:893-899`): runs `sync_previews`, then
\* `reconcile`, and only then `Session::settle_scroll` (`ecs/overview.rs:1070-1083`),
\* which settles onto the selected card only when `self.contents == contents`
\* (no pending desktop switch) and calls `Session::select` -> `Session::set_live`
\* (`ecs/overview.rs:1058-1065, 1124-1130`).
\* Mutant `skip_recheck_on_scroll_settle` omits `sync_previews` before settle.
OverviewScrollSettle ==
  /\ s.caller = "overview"
  /\ s.overviewStage # "closed"
  /\ s.overviewScrolled
  /\ LET revoked == s.overviewStage = "open_previews" /\ ~s.preflight /\ Mutant # "skip_recheck_on_scroll_settle"
     IN IF revoked
        THEN s' = [s EXCEPT
               !.overviewStage = "open_no_previews",
               !.overviewScrolled = FALSE,
               !.overviewShownPhoto = FALSE,
               !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN @ ELSE FALSE,
               !.overviewLiveActive = FALSE,
               !.overviewStillInFlight = FALSE,
               !.overviewLiveInFlight = FALSE,
               !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight
             ]
        ELSE IF s.overviewStage = "open_previews"
        THEN s' = [s EXCEPT
               !.overviewScrolled = FALSE,
               !.overviewLiveInFlight = TRUE,
               !.capturedAfterOverviewRefusal = @ \/ s.overviewRefused,
               !.overviewCapturedWithoutAccess = @ \/ ~s.configOn \/ ~s.preflight
             ]
        ELSE s' = [s EXCEPT !.overviewScrolled = FALSE]

\* `Overview::reconcile` desktop switch or multi-display full-screen row drop
\* (`ecs/overview.rs:624, 893-894, 930-1028`) and `OverviewScreenOS::show`
\* (`overview_screen.rs:768-785`): runs `sync_previews` first, stays open across
\* the desktop switch, creates the panel for a previously refused `beside`
\* desktop once it is shown (`overviewBesidePanel` becomes TRUE for the old
\* shown desktop now moved to `beside`), clears `session.scrolled`, stops prior
\* live streams (`live.stop_all()`), and starts still captures for unasked cards
\* (including the newly shown desktop whose refused panel was skipped by
\* `has_panel`) plus live lookups for the newly shown desktop when
\* `session.previews` holds.
\* Mutant `skip_recheck_on_desktop_switch` omits `sync_previews` before switch.
OverviewDesktopSwitch ==
  /\ s.caller = "overview"
  /\ s.overviewStage # "closed"
  /\ LET revoked == s.overviewStage = "open_previews" /\ ~s.preflight /\ Mutant # "skip_recheck_on_desktop_switch"
     IN IF revoked
        THEN s' = [s EXCEPT
               !.overviewStage = "open_no_previews",
               !.overviewBesidePanel = TRUE,
               !.overviewScrolled = FALSE,
               !.overviewShownPhoto = FALSE,
               !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN s.overviewShownPhoto ELSE FALSE,
               !.overviewLiveActive = FALSE,
               !.overviewStillInFlight = FALSE,
               !.overviewLiveInFlight = FALSE,
               !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight
             ]
        ELSE IF s.overviewStage = "open_previews"
        THEN s' = [s EXCEPT
               !.overviewBesidePanel = TRUE,
               !.overviewScrolled = FALSE,
               !.overviewShownPhoto = IF s.overviewBesidePanel THEN s.overviewBesidePhoto ELSE FALSE,
               !.overviewBesidePhoto = s.overviewShownPhoto,
               !.overviewLiveActive = FALSE,
               !.overviewStillInFlight = TRUE,
               !.overviewLiveInFlight = TRUE,
               !.overviewOrphanCurrent = @ \/ s.overviewLiveInFlight,
               !.capturedAfterOverviewRefusal = @ \/ s.overviewRefused,
               !.overviewCapturedWithoutAccess = @ \/ ~s.configOn \/ ~s.preflight
             ]
        ELSE s' = [s EXCEPT
               !.overviewBesidePanel = TRUE,
               !.overviewScrolled = FALSE,
               !.overviewShownPhoto = IF s.overviewBesidePanel THEN s.overviewBesidePhoto ELSE FALSE,
               !.overviewBesidePhoto = s.overviewShownPhoto
             ]

\* `Overview::receive` (`ecs/overview.rs:843-862`) -> `OverviewScreenOS::set_photo`
\* (`overview_screen.rs:876-884`): still preview capture succeeds for a card on
\* either the shown desktop panel or a `beside` desktop that has a panel
\* (`OverviewScreen::has_panel` at `overview_screen.rs:833-835`).
OverviewStillReplyOk(panel) ==
  /\ s.caller = "overview"
  /\ panel \in {"shown", "beside"}
  /\ (panel = "beside" => s.overviewBesidePanel)
  /\ s.overviewStillInFlight
  /\ s' = [s EXCEPT
       !.overviewStillInFlight = FALSE,
       !.overviewShownPhoto = IF panel = "shown" /\ s.overviewStage = "open_previews" THEN TRUE ELSE @,
       !.overviewBesidePhoto = IF panel = "beside" /\ s.overviewStage = "open_previews" THEN TRUE ELSE @
     ]

\* `Overview::receive` (`ecs/overview.rs:859`): macOS returns `PhotoError::Refused`
\* for an open session's still ask (shown or `beside` panel). Current code
\* (`Mutant = "none"`) clears only `session.previews = false` (`drop_photos`)
\* without latching `overviewAccess = "refused"`.
OverviewStillReplyRefused ==
  /\ s.caller = "overview"
  /\ s.overviewStillInFlight
  /\ s' = [s EXCEPT
       !.overviewStage = IF s.overviewStage = "open_previews" THEN "open_no_previews" ELSE @,
       !.overviewAccess = IF Mutant = "fix_all" THEN "refused" ELSE @,
       !.overviewShownPhoto = FALSE,
       !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN @ ELSE FALSE,
       !.overviewLiveActive = FALSE,
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewPreReloadStill = FALSE,
       !.overviewOrphanCurrent = FALSE,
       !.overviewOrphanStale = @ \/ s.overviewPreReloadStill \/ (IF Mutant = "fix_all" THEN s.overviewOrphanCurrent \/ s.overviewLiveInFlight ELSE FALSE),
       !.overviewRefused = TRUE
     ]

\* `Live::poll` (`overview_screen/live.rs:297-314`): live preview lookup succeeds
\* and starts streams on the shown desktop.
OverviewLiveReplyOk ==
  /\ s.caller = "overview"
  /\ s.overviewLiveInFlight
  /\ s' = [s EXCEPT
       !.overviewLiveInFlight = FALSE,
       !.overviewLiveActive = (s.overviewStage = "open_previews")
     ]

\* `Live::poll` (`overview_screen/live.rs:297-305`): `with_shareable_content`
\* returns `Err(PhotoError::Refused)`. Current code (`Mutant = "none"`) clears
\* `self.pending` and does NOT notify `Overview`, leaving `session.previews = true`
\* so the next selection step, scroll settle, or desktop switch retries
\* ScreenCaptureKit within the same session.
\* `Mutant = "fix_all"` reports the refusal to `Overview`, latching `overviewAccess`.
OverviewLiveRefused ==
  /\ s.caller = "overview"
  /\ s.overviewLiveInFlight
  /\ IF Mutant = "fix_all"
     THEN s' = [s EXCEPT
            !.overviewStage = IF s.overviewStage = "open_previews" THEN "open_no_previews" ELSE @,
            !.overviewAccess = "refused",
            !.overviewShownPhoto = FALSE,
            !.overviewBesidePhoto = FALSE,
            !.overviewLiveActive = FALSE,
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

\* `Overview::take` (`Input::Step` / `Input::Select` / landed `Input::Pan`,
\* `ecs/overview.rs:624, 769, 777, 798`) -> `Session::select` -> `Session::set_live`
\* (`ecs/overview.rs:1058-1065, 1124-1130`): runs `sync_previews` first on the
\* tick, then asks `Live::start` again while `session.previews` holds.
\* Mutant `skip_recheck_before_capture` omits `sync_previews` before `take`.
OverviewSelectLiveRetry ==
  /\ s.caller = "overview"
  /\ s.overviewStage = "open_previews"
  /\ ~s.overviewLiveInFlight
  /\ IF ~s.preflight /\ Mutant # "skip_recheck_before_capture"
     THEN s' = [s EXCEPT
            !.overviewStage = "open_no_previews",
            !.overviewScrolled = FALSE,
            !.overviewShownPhoto = FALSE,
            !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN @ ELSE FALSE,
            !.overviewLiveActive = FALSE,
            !.overviewStillInFlight = FALSE,
            !.overviewLiveInFlight = FALSE,
            !.overviewOrphanCurrent = @ \/ s.overviewStillInFlight \/ s.overviewLiveInFlight
          ]
     ELSE s' = [s EXCEPT
            !.overviewScrolled = FALSE,
            !.overviewLiveInFlight = TRUE,
            !.capturedAfterOverviewRefusal = @ \/ s.overviewRefused,
            !.overviewCapturedWithoutAccess = @ \/ ~s.configOn \/ ~s.preflight
          ]

\* Pre-reload still capture returning `PhotoError::Refused` while the same overview
\* session stayed open across `ConfigReload` (`Session::follow_settings`
\* `ecs/overview.rs:1035-1044` keeps `session.generation` unchanged, so
\* `Overview::receive:853` accepts the pre-reload refusal and drops previews
\* in the fresh config epoch).
OverviewPreReloadStillRefused ==
  /\ s.caller = "overview"
  /\ s.overviewStage = "open_previews"
  /\ s.overviewPreReloadStill
  /\ s' = [s EXCEPT
       !.overviewStage = "open_no_previews",
       !.overviewShownPhoto = FALSE,
       !.overviewBesidePhoto = IF Mutant = "keep_beside_photos_on_drop" THEN @ ELSE FALSE,
       !.overviewLiveActive = FALSE,
       !.overviewStillInFlight = FALSE,
       !.overviewLiveInFlight = FALSE,
       !.overviewPreReloadStill = FALSE,
       !.overviewStaleRefusalPoisoned = TRUE
     ]

\* Late `Ok(photo)` reply arrives after `Overview::close` or `drop_photos`
\* (`ecs/overview.rs:850-861` drops it because `self.session` is `None`,
\* `generation` changed, or `session.previews` is `false`).
\* Mutant `late_photo_installs_after_drop` omits the `&& session.previews` guard.
OverviewLateStillOk(panel) ==
  /\ s.caller = "overview"
  /\ panel \in {"shown", "beside"}
  /\ (panel = "beside" => s.overviewBesidePanel)
  /\ s.overviewOrphanCurrent
  /\ IF Mutant = "late_photo_installs_after_drop" /\ s.overviewStage = "open_no_previews"
     THEN s' = [s EXCEPT
            !.overviewOrphanCurrent = FALSE,
            !.overviewShownPhoto = IF panel = "shown" THEN TRUE ELSE @,
            !.overviewBesidePhoto = IF panel = "beside" THEN TRUE ELSE @
          ]
     ELSE s' = [s EXCEPT !.overviewOrphanCurrent = FALSE]

\* Delayed `PhotoError::Refused` arrives after `Overview::close` or `drop_photos`
\* for an ask started in the current config epoch (`ecs/overview.rs:850-856`
\* drops it because `self.session` is `None`, its generation changed, or
\* `session.previews` is `false`; `fix_all` latches it).
OverviewOrphanRefused ==
  /\ s.caller = "overview"
  /\ s.configOn
  /\ s.overviewOrphanCurrent
  /\ s' = [s EXCEPT
       !.overviewStage = IF Mutant = "fix_all" /\ s.overviewStage = "open_previews" THEN "open_no_previews" ELSE @,
       !.overviewAccess = IF Mutant = "fix_all" THEN "refused" ELSE @,
       !.overviewShownPhoto = IF Mutant = "fix_all" THEN FALSE ELSE @,
       !.overviewBesidePhoto = IF Mutant = "fix_all" THEN FALSE ELSE @,
       !.overviewLiveActive = IF Mutant = "fix_all" THEN FALSE ELSE @,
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
  \/ (\E besidePanel \in BOOLEAN : OverviewOpen(besidePanel))
  \/ OverviewClose
  \/ OverviewSyncPreviews
  \/ OverviewScrollPan
  \/ OverviewScrollSettle
  \/ OverviewDesktopSwitch
  \/ (\E panel \in {"shown", "beside"} : OverviewStillReplyOk(panel))
  \/ OverviewStillReplyRefused
  \/ OverviewLiveReplyOk
  \/ OverviewLiveRefused
  \/ OverviewSelectLiveRetry
  \/ OverviewPreReloadStillRefused
  \/ (\E panel \in {"shown", "beside"} : OverviewLateStillOk(panel))
  \/ OverviewOrphanRefused
  \/ OverviewStaleOrphanRefused

Spec == Init /\ [][Next]_vars /\ WF_vars(OverviewSyncPreviews)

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
\* close/reopen until Config reloads.
NoOverviewCaptureAfterRefusal == ~s.capturedAfterOverviewRefusal

\* ADR 0002 ("With the switch off or without Screen Recording permission, the
\* overview captures nothing and renders cards with each window's app icon and
\* title"): no overview capture starts unless `[overview].previews` is on and
\* Screen Recording permission is granted.
NoOverviewCaptureWithoutAccess == ~s.overviewCapturedWithoutAccess

\* ADR 0002 ("All streams stop and in-memory captures are released when the
\* overview closes, when the switch turns off, or when permission is revoked"):
\* whenever the overview is closed or has previews off, neither the shown panel
\* nor any `beside` desktop panel holds pictures, no live stream runs, and no
\* preview capture stays in flight.
OverviewClearsAllPanelsWithoutPreviews ==
  s.overviewStage # "open_previews" =>
    (~s.overviewShownPhoto /\ ~s.overviewBesidePhoto /\ ~s.overviewLiveActive
     /\ ~s.overviewStillInFlight /\ ~s.overviewLiveInFlight)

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

\* Liveness: when Screen Recording permission is revoked while the overview
\* shows previews, the idle-frame `Overview::follow` -> `sync_previews` recheck
\* clears pictures and stops live streams even if the user does nothing
\* (unless permission returns first).
OverviewRevocationEventuallyClears ==
  (s.overviewStage = "open_previews" /\ ~s.preflight)
    ~> ((s.overviewStage # "open_previews"
         /\ ~s.overviewShownPhoto
         /\ ~s.overviewBesidePhoto
         /\ ~s.overviewLiveActive
         /\ ~s.overviewStillInFlight
         /\ ~s.overviewLiveInFlight)
        \/ s.preflight)

=============================================================================
