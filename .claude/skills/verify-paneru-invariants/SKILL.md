---
name: verify-paneru-invariants
description: Model-check Paneru focus history, async window writer, capture access, resize-cover morph, and swipe/settling invariants with TLA+ when changing vendor/paneru focus, window_writer, capture/overview, strip_cover/resize, or scroll/input code.
---

# Verify Paneru invariants

Unit tests check the sequences of events someone wrote down.
This check runs TLC over five TLA+ state-machine models of Paneru's core Rust subsystems (focus history, async window writes, Screen Recording capture access, resize-cover morphing, and continuous swipe/settling) and verifies every invariant, liveness property, and negative mutant.

## Run it

From the repository root:

```sh
make verify-paneru-invariants
```

It runs `python3 scripts/verify-paneru-invariants.py` and takes about 12 seconds after the first run.
It reuses the pinned TLC 1.7.4 jar and Temurin 21 Java runtime cached in `~/.cache/miri/verification` by `scripts/tlc_runner.py`.
Set `JAVA` and `TLA2TOOLS` to use your own Java 11 or later binary and `tla2tools.jar` instead.

Add `--traces` to print full state values for every counterexample and mutant path:

```sh
python3 scripts/verify-paneru-invariants.py --traces
```

The script's exit status:

- `0`: every rule and mutant across all five models gives its expected result.
- `1`: at least one rule or mutant gives an `UNEXPECTED` result.
  Read [Read the result](#read-the-result).
- `2`: a tool or TLC run failed, or TLC ran longer than 120 seconds.
  The output has TLC's message.

## The models

| Model | Spec | Distinct states | Rules | Mutants |
| --- | --- | ---: | --- | ---: |
| `focus-history` | `verification/focus-history/FocusLifecycle.tla` | 3,258 | 6 invariants | 5 |
| `window-writer` | `verification/window-writer/WindowWriter.tla` | 218,736 | 7 invariants | 10 |
| `capture-access` | `verification/capture-access/CaptureAccess.tla` | 12,504 | 9 invariants (2 known findings), 1 liveness property | 15 |
| `cover-morph` | `verification/cover-morph/CoverMorph.tla` | 119,255 | 6 invariants, 1 liveness property | 12 |
| `swipe-settle` | `verification/swipe-settle/SwipeSettle.tla` | 261 | 1 invariant, 1 liveness property | 5 |

### `focus-history` (`FocusLifecycle.tla`)

Models implicit focus, `VisitHistory`, `ApplicationHidden`, and floating-survivor fallback.

| Rule | It means |
| --- | --- |
| `FocusSingletonValid` | A focused window is always live and visible (never hidden). |
| `VisitHistoryWellFormed` | `VisitHistory` has no consecutive duplicates and its cursor stays in bounds. |
| `BatchNotificationSuppressed` | A same-frame `WindowFocused` notification after `FocusBack` never overwrites Back. |
| `SteppingNeverSwallowsClick` | A later user click on a visible window is never swallowed by stale `stepping`. |
| `HiddenAppNeverReactivated` | Hiding a multi-window app never raises or focuses another window of that same hiding app. |
| `CloseFocusesVisibleSurvivor` | Closing the last tiled window while a floating window is visible focuses a visible survivor. |

Mutants: `stale_stepping` (`SteppingNeverSwallowsClick`), `per_entity_hide` (`HiddenAppNeverReactivated`), `no_floating_survivor` (`CloseFocusesVisibleSurvivor`), `forget_keeps_intermediate_stepping` (`SteppingNeverSwallowsClick`), `non_step_keeps_stepping` (`SteppingNeverSwallowsClick`).

### `window-writer` (`WindowWriter.tla`)

Models the multi-threaded `WindowWriters`, `Mailbox`, and `FrameWrites` protocol.

| Rule | It means |
| --- | --- |
| `NoLostWorkOnRetire` | Retiring a writer thread never drops pending writes or questions. |
| `FinishOncePerWriteBurst` | `sink.finish()` runs once after each burst that wrote, never without a write before it (or twice in a row), and `flush()` or thread retirement never completes with unfinished writes. |
| `FlushImpliesQuiescent` | `flush()` returning true implies the writer thread is idle (not executing a question). |
| `RetryPreservesAppliedFrom` | Merging a wholly unapplied unanswered write into a newer queued write preserves the applied `from` frame. |
| `ExternalReadClearsSizeLimited` | An external frame read clears stale `size_limited` before a later position-only reposition. |
| `QuiescentFrameMatchesOS` | When no write is queued, in flight, or pending async landing, `FrameWrites::frame()` (or an unseen write whose landing has not yet been read back) matches the actual OS frame (rolling back optimistic state after a double-unanswered retry), unless the app applied only part of an unanswered write. |
| `SkippedRequestIsInPlace` | A frame request skipped as already in place, with no write queued or in flight, is for the frame the window has (and will keep once any delayed async write lands). |

Mutants: `retire_without_lock` (`NoLostWorkOnRetire`), `finish_without_write` (`FinishOncePerWriteBurst`), `flush_ignores_questions` (`FlushImpliesQuiescent`), `stale_retry_from` (`RetryPreservesAppliedFrom`), `keep_size_limited` (`ExternalReadClearsSizeLimited`), `drop_retry_unanswered` (`QuiescentFrameMatchesOS`), `skip_rolled_back_frame` (`SkippedRequestIsInPlace`), `skip_after_stale_read` (`SkippedRequestIsInPlace`), `clear_unanswered_on_matching_read` (`SkippedRequestIsInPlace`), `clear_on_matching_fifo_read` (`SkippedRequestIsInPlace`).

### `capture-access` (`CaptureAccess.tla`)

Models Screen Recording refusal latching, permission rechecks, per-desktop panel cleanup, and preflight flapping across `slice_photos`, `strip_cover`, and `overview` window previews (disjoint union over the three independent callers).

| Rule | It means |
| --- | --- |
| `NoSliceCaptureAfterRefusal` | Once macOS refuses a showing-slice photo or kept-photo renewal, no further slice capture starts until the config changes. |
| `NoCoverCaptureAfterRefusal` | Once macOS refuses a strip-cover capture, no further cover capture starts until the config changes. |
| `NoOverviewCaptureAfterRefusal` | Once macOS refuses an overview window preview capture (still or live), no further overview window preview capture starts within the session or across close/reopen until the config changes (active finding on `Mutant = "none"`: `Live::poll` drops refusal without notifying `Overview` so selection, scroll settle, or desktop switches retry in-session, and `Overview` stores only per-session `previews: bool` with no cross-session refusal latch). |
| `NoOverviewCaptureWithoutAccess` | No overview preview capture starts unless `[overview].previews` is on and Screen Recording permission is granted, including on open, selection, scroll settle, desktop switch, and config reload. |
| `OverviewClearsAllPanelsWithoutPreviews` | Whenever the overview is closed or previews are off (after switch-off, revocation while open, or still refusal), neither the shown panel nor any `beside` desktop panel holds pictures, no live stream runs, and no preview capture stays in flight. |
| `RefusalClearsSliceQueue` | Any slice refusal latches `Refused` and clears queued and in-flight slice captures. |
| `RefusedStandsAcrossPreflightFlap` | Transient `CGPreflightScreenCaptureAccess()` flips (`false` -> `true`) never reopen a refused latch. |
| `StaleRefusalNeverPoisonsFreshEpoch` | A delayed `PhotoError::Refused` reply from an earlier ended epoch never poisons a freshly reopened slice or cover capture epoch. |
| `OverviewStaleRefusalNeverPoisonsFreshEpoch` | A pre-reload overview window preview refusal never disables previews in a freshly reloaded config epoch (active finding on `Mutant = "none"`: `Session::follow_settings` keeps `session.generation` unchanged across config reload while the overview stays open). |
| `OverviewRevocationEventuallyClears` | When Screen Recording permission is revoked while the overview shows previews, the idle-frame `Overview::follow` -> `sync_previews` recheck clears pictures and stops live streams even if the user does nothing (unless permission returns first). |

Mutants: `renewal_ignores_refusal` (`NoSliceCaptureAfterRefusal`), `slice_preflight_flap` (`RefusedStandsAcrossPreflightFlap`), `cover_preflight_flap` (`NoCoverCaptureAfterRefusal`), `drop_delayed_slice_refusal` (`NoSliceCaptureAfterRefusal`), `drop_delayed_cover_refusal` (`NoCoverCaptureAfterRefusal`), `drop_slice_refusal_when_off` (`NoSliceCaptureAfterRefusal`), `drop_cover_refusal_when_off` (`NoCoverCaptureAfterRefusal`), `keep_reload_flag_on_refusal` (`NoCoverCaptureAfterRefusal`), `stale_refusal_poisons_epoch` (`StaleRefusalNeverPoisonsFreshEpoch`), `skip_recheck_before_capture` (`NoOverviewCaptureWithoutAccess`), `skip_recheck_on_scroll_settle` (`NoOverviewCaptureWithoutAccess`), `skip_recheck_on_desktop_switch` (`NoOverviewCaptureWithoutAccess`), `keep_beside_photos_on_drop` (`OverviewClearsAllPanelsWithoutPreviews`), `late_photo_installs_after_drop` (`OverviewClearsAllPanelsWithoutPreviews`), `skip_idle_revocation_recheck` (`OverviewRevocationEventuallyClears`).
The runner also checks `Mutant = "fix_all"` (`all_hold`), verifying that a cross-session `overviewAccess` refusal latch, live-refusal propagation, and config-epoch separation on reload satisfy all 9 invariants and 1 liveness property across 1,264 distinct states.

### `cover-morph` (`CoverMorph.tla`)

Models `CoverMorph` resize-cover animation (`Stage::{Waiting, Moving, Landing}`), mid-morph direction reversals (`Turn`), async ScreenCaptureKit photo asks and generation matching (`refresh_ask`), `pending_unveil` width-fit gating, `stale_title` invalidation, `RefusingWidth` maximize rollback, capture refusal cleanup, and mid-morph window despawn aborts.

```mermaid
flowchart LR
    Idle["Idle (Live Windows)"] -->|"Resize starts"| Moving["Moving (Cropping/Filling + PendingUnveil)"]
    Idle -->|"Maximize (no kept photo)"| Waiting["Waiting (Maximize)"]
    Waiting -->|"Window shows new frame or wait limit"| Moving
    Waiting -->|"RefusingWidth rollback"| Landing["Landing (Settling)"]
    Waiting -->|"Turn / Reversal"| Moving
    Landing -->|"Maximize under the cover"| Waiting
    Moving -->|"Turn / Reversal"| Moving
    Moving -->|"Presented width reaches target"| Landing
    Landing -->|"Turn / Reversal"| Moving
    Landing -->|"LANDED_FRAMES or timeout"| Idle
    Waiting -->|"Refusal Abort / Despawn"| Idle
    Moving -->|"Refusal Abort / Despawn"| Idle
    Landing -->|"Refusal Abort / Despawn"| Idle
```

| Rule | It means |
| --- | --- |
| `NeverUnveilWiderThanPresented` | A fresh capture never replaces the cover's picture while the presented frame is still wider than the new picture (`shown.width() <= fits.x`). |
| `StaleAskNeverInstalls` | No capture from a superseded turn generation, an earlier `title_epoch`, or a prior turn's target width ever installs onto the cover. |
| `NoPendingWithoutAccess` | Once Screen Recording capture access is refused, no `pending_unveil` picture, active `refresh_ask`, registered `morph_asked` entry, or staged reply remains pending. |
| `RefusedMaximizeNeverMovesTowardRejectedWidth` | A waiting maximize whose app sets `RefusingWidth` waits through `REFUSED_WAIT` and rolls back from rest without moving toward the rejected width. A maximize that turns a resting cover waits too. |
| `WaitingPicturesRest` | No fresh capture shows on the cover while a maximize still waits for its window. |
| `CoverOverlayMatchesStage` | The cover overlay stays shown iff a morph is active, and returning to `Idle` leaves no dangling wait, ask, or pending-unveil state. |
| `CoverEventuallyDrops` | Every active morph eventually lands (via settled frames or `LANDING_TIMEOUT`) or aborts back to `Idle` with the cover hidden (never wedged over live windows). |

Mutants: `unveil_before_width_fits` (`NeverUnveilWiderThanPresented`), `stale_turn_generation_installs` (`StaleAskNeverInstalls`), `keep_pending_on_retitle` (`StaleAskNeverInstalls`), `keep_pending_on_turn` (`StaleAskNeverInstalls`), `keep_pending_on_refusal` (`NoPendingWithoutAccess`), `ignore_refusing_wait` (`RefusedMaximizeNeverMovesTowardRejectedWidth`), `turn_waiting_from_target` (`RefusedMaximizeNeverMovesTowardRejectedWidth`), `turn_maximize_without_waiting` (`RefusedMaximizeNeverMovesTowardRejectedWidth`), `unveil_while_waiting` (`WaitingPicturesRest`), `wedge_on_refused_wait` (`CoverEventuallyDrops`), `drop_landing_timeout` (`CoverEventuallyDrops`), `orphan_cover_on_abort` (`CoverOverlayMatchesStage`).

### `swipe-settle` (`SwipeSettle.tla`)

Models trackpad gesture arming (`SwipeAccumulator`), continuous `Scrolling` (`ScrollInput::{Gesture, Wheel}`, `RETOUCH_WINDOW`, `HELD_FINGERS_TIMEOUT`), `SettleEase`, `ManualStripOffset` clearing, `CoverSwipe` to `CoverSlide` handoff, and interrupts from workspace switches, config reloads, keyboard commands, and Mission Control.
Miri strips `[swipe.gesture].paging` in `Sources/MiriCore/Settings.swift`, so paging mode is intentionally omitted.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> TrackingFingers: Continuous swipe commits or wheel tick
    TrackingFingers --> TrackingFingers: Retouch within RETOUCH_WINDOW
    TrackingFingers --> Coasting: Lift, idle pause, or HELD_FINGERS_TIMEOUT
    TrackingFingers --> Settling: Lift directly to SettleEase
    Coasting --> Settling: Enter SettleEase onto landing column
    Coasting --> Idle: Inertia decays below threshold
    Settling --> TrackingFingers: Fingers catch mid-settle
    Settling --> Idle: SettleEase lands and cover lifts
    TrackingFingers --> Idle: Keyboard command, Space switch, or Mission Control
    Coasting --> Idle: Keyboard command, Space switch, or Mission Control
    Settling --> Idle: Keyboard command, Space switch, or Mission Control
```

| Rule | It means |
| --- | --- |
| `NoOvershootOrDriftOnCancel` | Interrupting or cancelling a swipe or settle never leaves an orphaned `ManualStripOffset` under active scrolling, a stale `CoverSwipe` without an active scroll, or uncovered `Scrolling` fighting a deliberate `RepositionMarker`. |
| `SettlingEventuallyIdle` | Every active swipe, coasting phase, `SettleEase`, or `CoverSwipe`/`CoverSlide` handoff eventually settles or cancels back to idle with no cover left up, even if `TouchpadUp` is dropped. |

Mutants: `drop_held_fingers_timeout` (`SettlingEventuallyIdle`), `wedge_settle_ease` (`SettlingEventuallyIdle`), `keep_manual_offset_on_swipe` (`NoOvershootOrDriftOnCancel`), `orphan_cover_swipe_on_cancel` (`NoOvershootOrDriftOnCancel`), `keep_scrolling_on_keyboard_reposition` (`NoOvershootOrDriftOnCancel`).

## Read the result

Run with `--traces` to inspect the full state transitions for any unexpected break, or pass any spec and its checked-in `.cfg` file to the pstack `/statechart` skill (writing any view module in a scratch folder outside the repository).

When a rule breaks unexpectedly on `Mutant = "none"`, decide which kind of break it is:

- **A real bug.** Every step of the path is something the Rust code in `vendor/paneru/` allows.
  Check each step against the source locations named in the spec comments.
  Report the path in the code's words and the invariant it violates.
  Do not weaken the rule or alter the model to make it pass.
  Do not change engine code unless the user asks.
- **A modeling error.** A step does something the Rust code cannot do, or conflates separate ECS stages or lock acquisitions.
  Fix the model to match the code and note which step was wrong.

A mutant that prints `UNEXPECTED ... holds` means the rule can no longer catch the regression that mutant represents, so the check is weaker than before.
Find out why before proceeding.

## Keep the models in step

When you change Paneru focus history, async window-writer, capture-access, overview capture, resize-cover morph, or swipe/settling state transitions on `samanyudas/paneru` branch `miri/v0.6.1` (and repin `vendor/paneru/`):

1. Update the matching action or invariant in the corresponding `.tla` file under `verification/`.
2. Update `MODELS` in `scripts/verify-paneru-invariants.py` if you add a rule or mutant.
3. Run `make verify-paneru-invariants` and `make harness-tests`.

For a maintenance review, diff the modeled Rust files in `vendor/paneru/` from the reviewed engine revision below through the pinned submodule commit (`git -C vendor/paneru diff <sync-commit>..HEAD`), check for new callers or writes to the modeled state, rerun `make verify-paneru-invariants`, and update the reviewed revision.
`make lint` (`scripts/check-compat.py`) fails if any modeled file in `vendor/paneru/` changes past `sync-commit` without an updated review record, and `scripts/ci-needs-native.py` runs CI `verify` on every `vendor/paneru` change.

Source revision last reviewed (`sync-commit`): `0d536b35dee497689db24e2ddad3e9bab413ede2` (`vendor/paneru`).

### Modeled code

- `focus-history`: `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, and `vendor/paneru/crates/paneru-engine/src/commands.rs` (`VisitHistory`, `batchSuppressed`, `stepping`, `ApplicationHidden`, and close-focus survivor selection).
- `window-writer`: `vendor/paneru/crates/paneru-engine/src/manager/window_writer.rs` (`WindowWriters`, `Mailbox`, `Queue`, `FrameWrites`, `flush()`, retry merging, and thread retirement).
- `capture-access`: `vendor/paneru/crates/paneru-engine/src/ecs/slice_photos.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/overview.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen/live.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers/rules.rs`, `vendor/paneru/crates/paneru-engine/src/slice_screen.rs`, and `vendor/paneru/crates/paneru-engine/src/screen_capture.rs` (`SliceAccess`, `CaptureAccess`, `CaptureEpoch`, `Overview::open`, `Overview::close`, `Overview::sync_previews`, `Overview::receive`, `Overview::follow`, `Overview::keeps_keyboard`, `Overview::reconcile`, `Session::follow_settings`, `Session::settle_scroll`, `Session::photograph`, `Session::set_live`, `Session::drop_photos`, `OverviewScreen::has_panel`, `OverviewScreenOS`, `Live::poll`, `reset_slice_config_epoch`, `reset_cover_config_epoch`, `update_access`, `check_access`, `receive_photos`, `receive_renewal`, `keep_cover_photos`, `refresh_configuration_trigger`, `PreflightCache`, `ShareableCache`, and `RecentPhotoCache`).
- `cover-morph`: `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover/resize.rs` and `vendor/paneru/crates/paneru-engine/src/ecs/maximize.rs` (`CoverMorph`, `Stage`, `cover_resizes`, `start_waiting_morphs`, `refresh_morph_pictures`, `apply_morph_replies`, `unveil_ready_pictures`, `lift_morphs`, `hold_frames`, and `undo_refused_maximize`).
- `swipe-settle`: `vendor/paneru/crates/paneru-engine/src/ecs.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input/swipe.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems/animation.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/layout.rs`, and `vendor/paneru/crates/paneru-engine/src/ecs/layout/placement.rs` (`SwipeAccumulator`, `swipe_gesture`, `swiping_timeout`, `land_unshown_strips`, `settle_strip`, `SettleEase`, `ManualStripOffset`, `CoverSwipe`, `reconcile_scroll_and_reposition`, input demux, reposition completion, and layout ordering).

## What the check does not cover

- `FocusLifecycle.tla` bounds the world to 3 windows across 2 apps and `MaxVisits = 4`.
- `WindowWriter.tla` uses a 3-frame domain (`F0`, `F1`, `F2`), a single-slot pending write queue, and a single-frame abstraction: a partly applied write leaves the OS frame `partial`, without saying which part the app applied.
- `CaptureAccess.tla` checks each independent caller (`slice`, `cover`, `overview`) as a disjoint union sharing `configOn`, `preflight`, and `ConfigReload`, abstracts queued slice captures to a small bounded count, tracks one in-flight capture per caller at a time, models shown and `beside` overview panels as one shown slot and one `beside` slot (whose panel placement may be refused while hidden), and collapses config epoch generations into current-epoch vs stale-epoch orphan flags.
  Wallpaper capture was removed from the overview in favor of `NSVisualEffectView` live blur, so overview window previews (still photos across shown and `beside` panels plus live streams on the shown desktop) are the only Screen Recording captures in the overview.
  It does not yet model `ShareableCache` lookup coalescing across a config reload in `screen_capture.rs`, where a post-reload ask that joins an in-flight pre-reload lookup returning `Refused` could receive that refusal under the new epoch.
- `CoverMorph.tla` bounds the strip to 2 windows (`w1` resizing/maximizing plus neighbor `w2`), 3 abstract widths (`1..3`), `MaxGen = 2` async capture generations, `MaxTurns = 2` reversals, `MaxTitleEpoch = 1`, and 1 morph episode per trace.
- `SwipeSettle.tla` abstracts wall-clock timeouts (`HELD_FINGERS_TIMEOUT`, `SettleEase`) into 2-tick counters, workspaces to `{0, 1}`, and user/environment inputs to `MaxInputs = 3` per trace.
- A pass covers these models, not the Rust implementation directly.
  Keep each model in step with `vendor/paneru/`, or the pass means nothing.
