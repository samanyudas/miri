---
name: verify-paneru-invariants
description: Model-check Paneru focus history, drag-drop tiling, async window writer, capture access, display reconciliation, resize-cover morph, and swipe/paging/settling invariants with TLA+ when changing vendor/paneru focus, drag/tiling, window_writer, capture, display, strip_cover/resize, or scroll/input code.
---

# Verify Paneru invariants

Unit tests check the sequences of events someone wrote down.
This check runs TLC over seven TLA+ state-machine models of Paneru's core Rust subsystems (focus history, drag-drop tiling, async window writes, Screen Recording capture access, multi-display reconciliation, resize-cover morphing, and swipe/paging/settling) and verifies every invariant, liveness property, and negative mutant.

## Run it

From the repository root:

```sh
make verify-paneru-invariants
```

It runs `python3 scripts/verify-paneru-invariants.py` and takes about 4 seconds after the first run.
It reuses the pinned TLC 1.7.4 jar and Temurin 21 Java runtime cached in `~/.cache/miri/verification` by `scripts/verify-engine-lifecycle.py`.
Set `JAVA` and `TLA2TOOLS` to use your own Java 11 or later binary and `tla2tools.jar` instead.

Add `--traces` to print full state values for every counterexample and mutant path:

```sh
python3 scripts/verify-paneru-invariants.py --traces
```

The script's exit status:

- `0`: every rule and mutant across all seven models gives its expected result.
- `1`: at least one rule or mutant gives an `UNEXPECTED` result.
  Read [Read the result](#read-the-result).
- `2`: a tool or TLC run failed, or TLC ran longer than 120 seconds.
  The output has TLC's message.

## The models

| Model | Spec | Distinct states | Rules | Mutants |
| --- | --- | --- | --- | --- |
| `focus-history` | `verification/focus-history/FocusLifecycle.tla` | 3,258 | 6 invariants | 5 |
| `drag-tiling` | `verification/drag-tiling/DragDropTiling.tla` | 840 | 4 invariants, 1 liveness property | 5 |
| `window-writer` | `verification/window-writer/WindowWriter.tla` | 25,110 | 7 invariants | 7 |
| `capture-access` | `verification/capture-access/CaptureAccess.tla` | 4,296 | 5 invariants | 9 |
| `display-reconcile` | `verification/display-reconcile/DisplayReconcile.tla` | 1,484 | 7 invariants, 1 liveness property | 8 |
| `cover-morph` | `verification/cover-morph/CoverMorph.tla` | 119,255 | 6 invariants, 1 liveness property | 12 |
| `swipe-settle` | `verification/swipe-settle/SwipeSettle.tla` | 5,846 | 3 invariants, 2 liveness properties | 14 |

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

### `drag-tiling` (`DragDropTiling.tla`)

Models drag/drop, `DropUndo`, `drag_edge_scroll`, mid-drag despawn, and `NativeResizeStart` async snap observation.

| Rule | It means |
| --- | --- |
| `UndoDoesNotCorruptActiveDrag` | `undo_tiled_drop` never overwrites layout or focus while a newer drag is active. |
| `UndoOriginMatchesStrip` | `undo_tiled_drop` retargets `NativeResizeStart` to an origin matching `stripPos`. |
| `SnapCandidateSurvivesJitter` | A detected thirds-snap candidate is not lost to jitter or expiry past `TILED_DROP_WINDOW`. |
| `DeadWindowDropPreservesMaximized` | Dropping a window that vanished mid-drag never unmaximizes the destination column. |
| `DragEventuallyIdle` | An active drag always eventually returns to idle. |

Mutants: `keep_undo_on_new_drag` (`UndoDoesNotCorruptActiveDrag`), `stale_undo_origin` (`UndoOriginMatchesStrip`), `drop_snap_candidate_on_jitter` (`SnapCandidateSurvivesJitter`), `expire_during_settling` (`SnapCandidateSurvivesJitter`), `drop_without_home_check` (`DeadWindowDropPreservesMaximized`).

### `window-writer` (`WindowWriter.tla`)

Models the multi-threaded `WindowWriters`, `Mailbox`, and `FrameWrites` protocol.

| Rule | It means |
| --- | --- |
| `NoLostWorkOnRetire` | Retiring a writer thread never drops pending writes or questions. |
| `FinishOncePerWriteBurst` | `sink.finish()` runs once after each burst that wrote, never without a write before it (or twice in a row), and `flush()` or thread retirement never completes with unfinished writes. |
| `FlushImpliesQuiescent` | `flush()` returning true implies the writer thread is idle (not executing a question). |
| `RetryPreservesAppliedFrom` | Merging a wholly unapplied unanswered write into a newer queued write preserves the applied `from` frame. |
| `ExternalReadClearsSizeLimited` | An external frame read clears stale `size_limited` before a later position-only reposition. |
| `QuiescentFrameMatchesOS` | When no write is queued or in flight, `FrameWrites::frame()` matches the actual OS frame (rolling back optimistic state after a double-unanswered retry), unless the app applied only part of an unanswered write. |
| `SkippedRequestIsInPlace` | A frame request skipped as already in place, with no write queued or in flight, is for the frame the window has. |

Mutants: `retire_without_lock` (`NoLostWorkOnRetire`), `finish_without_write` (`FinishOncePerWriteBurst`), `flush_ignores_questions` (`FlushImpliesQuiescent`), `stale_retry_from` (`RetryPreservesAppliedFrom`), `keep_size_limited` (`ExternalReadClearsSizeLimited`), `drop_retry_unanswered` (`QuiescentFrameMatchesOS`), `skip_rolled_back_frame` (`SkippedRequestIsInPlace`).

### `capture-access` (`CaptureAccess.tla`)

Models Screen Recording refusal latching and preflight flapping across `slice_photos` and `strip_cover`.

| Rule | It means |
| --- | --- |
| `NoSliceCaptureAfterRefusal` | Once macOS refuses a showing-slice photo or kept-photo renewal, no further slice capture starts until the config changes. |
| `NoCoverCaptureAfterRefusal` | Once macOS refuses a strip-cover capture, no further cover capture starts until the config changes. |
| `RefusalClearsSliceQueue` | Any slice refusal latches `Refused` and clears queued and in-flight slice captures. |
| `RefusedStandsAcrossPreflightFlap` | Transient `CGPreflightScreenCaptureAccess()` flips (`false` -> `true`) never reopen a refused latch. |
| `StaleRefusalNeverPoisonsFreshEpoch` | A delayed `PhotoError::Refused` reply from an earlier ended epoch never poisons a freshly reopened capture epoch. |

Mutants: `renewal_ignores_refusal` (`NoSliceCaptureAfterRefusal`), `slice_preflight_flap` (`RefusedStandsAcrossPreflightFlap`), `cover_preflight_flap` (`NoCoverCaptureAfterRefusal`), `drop_delayed_slice_refusal` (`NoSliceCaptureAfterRefusal`), `drop_delayed_cover_refusal` (`NoCoverCaptureAfterRefusal`), `drop_slice_refusal_when_off` (`NoSliceCaptureAfterRefusal`), `drop_cover_refusal_when_off` (`NoCoverCaptureAfterRefusal`), `keep_reload_flag_on_refusal` (`NoCoverCaptureAfterRefusal`), `stale_refusal_poisons_epoch` (`StaleRefusalNeverPoisonsFreshEpoch`).

### `display-reconcile` (`DisplayReconcile.tla`)

Models `DisplayReconcileState` (`is_settling()` deferral, retries, two-pass settle), `DisplayHomes` burst-start freezing, absent-home retention, `portable_display_transfer`, and `DisplayLayoutPolicy::Rules`.

| Rule | It means |
| --- | --- |
| `SettlingDefersTiledFrames` | Tiled frame echoes are deferred while `DisplayReconcileState::is_settling()` is true ([#656](https://github.com/samanyudas/miri/issues/656)). |
| `BurstPreservesInitialFreeze` | Later display events during an active burst never overwrite `present_at_freeze`. |
| `AbsentHomeSurvivesFinalPass` | A home whose display is absent at `Pass::Final` without transfer stays retained as returning. |
| `TransferOnlyOnFinalPass` | Portable display transfer runs only on `Pass::Final` and targets only newly arrived displays. |
| `RulesOnlyOnFinalPass` | `DisplayLayoutPolicy::Rules` applies only on `Pass::Final`, never on `Pass::First`. |
| `IncompleteScanNeverAppliesBeforeRetriesExhausted` | Incomplete OS display scans retry while `retry_index < MaxRetries` before applying. |
| `EmptyScanNeverWipesDisplays` | Empty OS display scans never wipe existing displays even after retries are exhausted. |
| `ReconcileEventuallyQuiescent` | Every finite display reconfiguration burst eventually settles back to idle. |

Mutants: `refreeze_on_burst_restart` (`BurstPreservesInitialFreeze`), `process_frames_while_settling` (`SettlingDefersTiledFrames`), `drop_absent_home_on_final` (`AbsentHomeSurvivesFinalPass`), `transfer_on_first_pass` (`TransferOnlyOnFinalPass`), `rules_on_first_pass` (`RulesOnlyOnFinalPass`), `apply_incomplete_immediately` (`IncompleteScanNeverAppliesBeforeRetriesExhausted`), `no_reset_retries_on_final` (`IncompleteScanNeverAppliesBeforeRetriesExhausted`), `apply_empty_on_exhaustion` (`EmptyScanNeverWipesDisplays`).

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

Models trackpad gesture arming (`SwipeAccumulator`), `PageGestureState` (`PageInFlight::{Dispatched, AwaitingFocus}`, `PAGE_GESTURE_TIMEOUT`, `VERIFY_FOCUS_TIMEOUT`, bounded net-direction queue), Bevy's double-buffered `PageFocusRequest` preemption, `Scrolling` (`ScrollInput::{Gesture, Wheel}`, `RETOUCH_WINDOW`, `HELD_FINGERS_TIMEOUT`), `SettleEase`, `ManualStripOffset` clearing, `CoverSwipe` to `CoverSlide` handoff, and generation/epoch invalidation across workspace switches, config reloads, keyboard commands, and Mission Control.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Paging: Paging mode touches down or earns focus step
    Paging --> Paging: Verified OS focus confirmed and next step pending
    Paging --> Idle: All steps cleared, timeout, or boundary interrupt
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
| `StaleGenerationNeverDispatches` | A stale paging generation or a gesture from a prior workspace, Space, or config epoch never dispatches a step or mutates focus on the new strip, including on boundary frames. |
| `NoUnboundedPendingQueue` | Pending paging steps stay bounded to one net-direction run up to `MaxPending` and never linger once paging is disabled or reset. |
| `NoOvershootOrDriftOnCancel` | Interrupting or cancelling a swipe or settle never leaves an orphaned `ManualStripOffset` under active scrolling, a stale `CoverSwipe` without an active scroll, or uncovered `Scrolling` fighting a deliberate `RepositionMarker`. |
| `InFlightEventuallyClears` | Every active paging gesture, queued step, or `PageInFlight` (`Dispatched` or `AwaitingFocus`) eventually dispatches or clears once inputs stop, even if fingers never lift, OS focus confirmation is dropped, or keyboard focus preempts the double-buffered `PageFocusRequest`. |
| `SettlingEventuallyIdle` | Every active swipe, coasting phase, `SettleEase`, or `CoverSwipe`/`CoverSlide` handoff eventually settles or cancels back to idle with no cover left up, even if `TouchpadUp` is dropped. |

Mutants: `stale_generation_dispatches` (`StaleGenerationNeverDispatches`), `boundary_after_page_dispatch` (`StaleGenerationNeverDispatches`), `keep_paging_on_workspace_switch` (`StaleGenerationNeverDispatches`), `keep_paging_on_config_reload` (`StaleGenerationNeverDispatches`), `unbounded_pending_queue` (`NoUnboundedPendingQueue`), `drop_touchdown_idle_timer` (`InFlightEventuallyClears`), `strand_pending_after_confirm` (`InFlightEventuallyClears`), `drop_awaiting_focus_timeout` (`InFlightEventuallyClears`), `wedge_dispatched_on_key_preempt` (`InFlightEventuallyClears`), `drop_held_fingers_timeout` (`SettlingEventuallyIdle`), `wedge_settle_ease` (`SettlingEventuallyIdle`), `keep_manual_offset_on_swipe` (`NoOvershootOrDriftOnCancel`), `orphan_cover_swipe_on_cancel` (`NoOvershootOrDriftOnCancel`), `keep_scrolling_on_keyboard_reposition` (`NoOvershootOrDriftOnCancel`).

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

When you change Paneru focus history, drag/tiling, async window-writer, capture-access, display-reconcile, resize-cover morph, or swipe/paging/settling state transitions on `samanyudas/paneru` branch `miri/v0.6.1` (and repin `vendor/paneru/`):

1. Update the matching action or invariant in the corresponding `.tla` file under `verification/`.
2. Update `MODELS` in `scripts/verify-paneru-invariants.py` if you add a rule or mutant.
3. Run `make verify-paneru-invariants` and `make harness-tests`.

For a maintenance review, diff the modeled Rust files in `vendor/paneru/` from the reviewed engine revision below through the pinned submodule commit (`git -C vendor/paneru diff <sync-commit>..HEAD`), check for new callers or writes to the modeled state, rerun `make verify-paneru-invariants`, and update the reviewed revision.
`make lint` (`scripts/check-compat.py`) fails if any modeled file in `vendor/paneru/` changes past `sync-commit` without an updated review record, and `scripts/ci-needs-native.py` runs CI `verify` on every `vendor/paneru` change.

Source revision last reviewed (`sync-commit`): `2d86ca502124818615a6c79a3cfc0847a80f7e3d` (`vendor/paneru`).

### Modeled code

- `focus-history`: `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, and `vendor/paneru/crates/paneru-engine/src/commands.rs` (`VisitHistory`, `batchSuppressed`, `stepping`, `ApplicationHidden`, and close-focus survivor selection).
- `drag-tiling`: `vendor/paneru/crates/paneru-engine/src/ecs/drag.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/drag/tiling.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers/resize_verify.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems/frame_update.rs`, and `vendor/paneru/crates/paneru-engine/src/commands/resize.rs` (`DropUndo`, `drag_edge_scroll`, mid-drag despawn, `NativeResizeStart`, and `undo_tiled_drop`).
- `window-writer`: `vendor/paneru/crates/paneru-engine/src/manager/window_writer.rs` (`WindowWriters`, `Mailbox`, `Queue`, `FrameWrites`, `flush()`, retry merging, and thread retirement).
- `capture-access`: `vendor/paneru/crates/paneru-engine/src/ecs/slice_photos.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers/rules.rs`, and `vendor/paneru/crates/paneru-engine/src/slice_screen.rs` (`SliceAccess`, `Access`, `reset_slice_config_epoch`, `reset_cover_config_epoch`, `update_access`, `check_access`, `receive_photos`, `receive_renewal`, `keep_cover_photos`, `refresh_configuration_trigger`, `PreflightCache`, `ShareableCache`, and `RecentPhotoCache`).
- `display-reconcile`: `vendor/paneru/crates/paneru-engine/src/ecs/display.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/display_homes.rs`, and `vendor/paneru/crates/paneru-engine/src/ecs/systems/frame_update.rs` (`DisplayReconcileState`, `reconcile_displays`, `finish_display_reconcile`, `DisplayHomes::freeze`, and `DisplayHomes::settle`).
- `cover-morph`: `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover/resize.rs` and `vendor/paneru/crates/paneru-engine/src/ecs/maximize.rs` (`CoverMorph`, `Stage`, `cover_resizes`, `start_waiting_morphs`, `refresh_morph_pictures`, `apply_morph_replies`, `unveil_ready_pictures`, `lift_morphs`, `hold_frames`, and `undo_refused_maximize`).
- `swipe-settle`: `vendor/paneru/crates/paneru-engine/src/ecs.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input/swipe.rs`, `vendor/paneru/crates/paneru-engine/src/commands.rs`, `vendor/paneru/crates/paneru-engine/src/commands/resize.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers/rules.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems/animation.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/layout.rs`, and `vendor/paneru/crates/paneru-engine/src/ecs/layout/placement.rs` (`SwipeAccumulator`, `PageGestureState`, `PageInFlight`, `PageFocusConfirmed`, `reset_paging_on_boundary_events`, `refresh_configuration_trigger`, `paging_gesture`, `swipe_gesture`, `swiping_timeout`, `land_unshown_strips`, `settle_strip`, `SettleEase`, `ManualStripOffset`, `CoverSwipe`, `complete_page_focus`, `apply_window_focus`, `command_move_focus`, schedule ordering, input demux, reposition completion, and layout ordering).

## What the check does not cover

- `FocusLifecycle.tla` bounds the world to 3 windows across 2 apps and `MaxVisits = 4`.
- `DragDropTiling.tla` abstracts wall-clock timers into `MaxClock = 4` ticks with `DropWindow = 2`, and uses 2 windows with `w2` starting maximized.
- `WindowWriter.tla` uses a 3-frame domain (`F0`, `F1`, `F2`), a single-slot pending write queue, and a single-frame abstraction: a partly applied write leaves the OS frame `partial`, without saying which part the app applied.
- `CaptureAccess.tla` abstracts queued slice captures to a small bounded count, tracks one in-flight slice capture and one in-flight cover capture at a time, and collapses config epoch generations into current-epoch vs stale-epoch orphan flags.
  It does not yet model `ShareableCache` lookup coalescing across a config reload in `slice_screen.rs`, where a post-reload ask that joins an in-flight pre-reload lookup returning `Refused` could receive that refusal under the new epoch.
- `DisplayReconcile.tla` bounds the topology to 3 displays (`D1` built-in plus `D2`/`D3` external), `MaxRetries = 4`, and 2 reconfiguration bursts.
- `CoverMorph.tla` bounds the strip to 2 windows (`w1` resizing/maximizing plus neighbor `w2`), 3 abstract widths (`1..3`), `MaxGen = 2` async capture generations, `MaxTurns = 2` reversals, `MaxTitleEpoch = 1`, and 1 morph episode per trace.
- `SwipeSettle.tla` abstracts wall-clock timeouts (`PAGE_GESTURE_TIMEOUT`, `VERIFY_FOCUS_TIMEOUT`, `HELD_FINGERS_TIMEOUT`, `SettleEase`) into 2-tick counters, bounds pending paging steps to `MaxPending = 2`, generations to `MaxGen = 3`, workspaces to `{0, 1}`, and user/environment inputs to `MaxInputs = 3` per trace.
- A pass covers these models, not the Rust implementation directly.
  Keep each model in step with `vendor/paneru/`, or the pass means nothing.
