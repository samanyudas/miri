---
name: verify-paneru-invariants
description: Model-check Paneru focus history, async window writer, capture access, resize-cover morph, swipe/settling, virtual desktops, the overview desktop bar, and gesture routing with TLA+ when changing vendor/paneru focus, window_writer, capture/overview, strip_cover/resize, scroll/input, or virtual desktop code.
---

# Verify Paneru invariants

Unit tests check the sequences of events someone wrote down.
This check runs TLC over eight TLA+ state-machine models and verifies every invariant, step property, liveness property, and negative mutant.
Five models follow Paneru's core Rust subsystems (focus history, async window writes, Screen Recording capture access, resize-cover morphing, and continuous swipe/settling).
Three models are [specifications for virtual desktops](#the-virtual-desktop-specifications), written from Sam's decisions before the code.

## Run it

From the repository root:

```sh
make verify-paneru-invariants
```

It runs `python3 scripts/verify-paneru-invariants.py` with one TLC process per core.
When other agents or a person use the Mac, run `PYTHON_CPU_COUNT=4 nice -n 15 make verify-paneru-invariants`.
On an M3 MacBook Air that took 99 seconds while another agent worked there.
CI splits the models over two shards, which took 78 and 98 seconds there in the same way, and the longest single TLC run took 55 of its 120 seconds.
It reuses the pinned TLC 1.7.4 jar and Temurin 21 Java runtime cached in `~/.cache/miri/verification` by `scripts/tlc_runner.py`.
Set `JAVA` and `TLA2TOOLS` to use your own Java 11 or later binary and `tla2tools.jar` instead.

Add `--traces` to print full state values for every counterexample and mutant path:

```sh
python3 scripts/verify-paneru-invariants.py --traces
```

The script's exit status:

- `0`: every rule and mutant across all eight models gives its expected result.
- `1`: at least one rule or mutant gives an `UNEXPECTED` result.
  Read [Read the result](#read-the-result).
- `2`: a tool or TLC run failed, or TLC ran longer than 120 seconds.
  The output has TLC's message.

## The models

| Model | Spec | Distinct states | Rules | Mutants |
| --- | --- | ---: | --- | ---: |
| `focus-history` | `verification/focus-history/FocusLifecycle.tla` | 3,258 | 6 invariants | 5 |
| `window-writer` | `verification/window-writer/WindowWriter.tla` | 218,736 | 7 invariants (reference), 2 known gaps | 10 |
| `capture-access` | `verification/capture-access/CaptureAccess.tla` | 12,504 | 9 invariants (2 known findings), 1 liveness property | 15 |
| `cover-morph` | `verification/cover-morph/CoverMorph.tla` | 119,255 | 6 invariants, 1 liveness property | 12 |
| `swipe-settle` | `verification/swipe-settle/SwipeSettle.tla` | 191,409 | 4 invariants (3 known findings), 1 liveness property | 37 |
| `virtual-desktops` | `verification/virtual-desktops/VirtualDesktops.tla` | 238,440 | 15 invariants, 5 liveness properties (reference), 11 known gaps | 85 |
| `overview` | `verification/overview/Overview.tla` | 524,264 | 8 invariants, 1 liveness property (reference), 3 known gaps | 45 |
| `gesture-arbitration` | `verification/gesture-arbitration/GestureArbitration.tla` | 273,524 | 7 invariants (2 known findings), 2 step properties, 2 liveness properties | 41 |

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

Two isolated replays cover the same cancellation on exit 78 at `511e9e74`.
Queue a move from a parked frame F0 to the visible frame F1.
`FrameWrites::request` records F1 optimistically.
If another manager takes over before the writer starts that move, `Mailbox::cancel` removes the request but leaves the remembered F1 and an unseen write.
The OS still has F0 (`cancel_leaves_stale_frame`).
An identical request from `place_exit_windows` can then be skipped (`cancel_skips_exit_restore`).
A successful read by `settle_exit_frames` lets the engine retry after 60 ms.
A read error or the one-second deadline can prevent that recovery.
The model checks the stale frame and skip separately, without asserting a permanent offscreen window.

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

See the [action map and counterexamples](../../../verification/swipe-settle/README.md) for [Paneru PR #315](https://github.com/samanyudas/paneru/pull/315).
`SwipeSettle` follows hand ownership, scroll claims, lifts, cancellation, coasting, settling and cover handoff.
A matching return within 40 ms promotes all contacts immediately, even a stationary thumb.
An early return with an extra contact resets the recognition distance and leaves the strip free to land.
If the original fingers move alone, `Swipe::commit` emits `Resumed` on the same axis.
`Gestures::step_strip` then sends `TouchpadRetouch`, even after 40 ms.
The next movement includes the commit frame only if the hand keeps moving before it lifts.
If the extra contact moves along, `SwipeCancel` returns to the first anchor.
A change in hand membership after 40 ms clears `Swipe.ended`.

If the strip lands under resting fingers, continued movement keeps the first note for that strip.
Only a new Down or a gesture beginning without a note for that strip writes a new note.
A landing records `landed_on` only when its own strip requests focus.
The first focus change within that strip consumes the exception.
Focus elsewhere preserves the note.
The model checks both orders of deferred focus requests from the same frame.
A touch that moves no strip must leave every strip unchanged.
Miri strips `[swipe.gesture].paging` in `Sources/MiriCore/Settings.swift`, so paging mode is intentionally omitted.

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> TrackingFingers: Continuous swipe commits or wheel tick
    TrackingFingers --> TrackingFingers: Resumed
    TrackingFingers --> Coasting: Lift, idle pause, or HELD_FINGERS_TIMEOUT
    TrackingFingers --> Settling: Lift directly to SettleEase or SwipeCancel
    Coasting --> Settling: Enter SettleEase onto landing column or SwipeCancel
    Coasting --> Idle: Inertia decays below threshold
    Settling --> TrackingFingers: Resumed or a new hand catches
    Settling --> Settling: SwipeCancel back to anchor
    Settling --> Idle: SettleEase lands and cover lifts
    Idle --> Settling: SwipeCancel after landing
    Idle --> TrackingFingers: Resumed or continued movement after landing
    TrackingFingers --> Idle: Keyboard command, Space switch, or Mission Control
    Coasting --> Idle: Keyboard command, Space switch, or Mission Control
    Settling --> Idle: Keyboard command, Space switch, or Mission Control
```

| Rule | It means |
| --- | --- |
| `NoOvershootOrDriftOnCancel` | Interrupting or cancelling a swipe or settle never leaves an orphaned `ManualStripOffset` under active scrolling, a stale `CoverSwipe` without an active scroll, or uncovered `Scrolling` fighting a deliberate `RepositionMarker`. |
| `CancelRestoresAnchorAndFocus` | Cancel restores the previous target and focus within current bounds, even after retouch, landing, closure or Space switch, and leaves other strips alone. |
| `ScrollHasOneOwnerAndBalancedEnd` | A continuous trackpad scroll keeps one owner from begin to the end of its momentum, an app that received `Began` or `MomentumBegin` always receives its matching end before the scroll finishes (even if a swipe took over mid-scroll), and a persistent palm from an earlier swipe never steals a fresh two-finger scroll. |
| `HeldFingersNeverFlick` | Fingers that held still before lifting (including when all fingers lift in one report) carry no flick velocity once lifted. |
| `SettlingEventuallyIdle` | Every active swipe, coasting phase, `SettleEase`, `SwipeCancel`, or `CoverSwipe`/`CoverSlide` handoff eventually settles or cancels back to idle with no cover left up (in both single-strip and two-strip worlds), even if a lift is dropped or `auto_center`/fullscreen is active. |

Mutants: `drop_held_fingers_timeout` (`SettlingEventuallyIdle`), `wedge_settle_ease` (`SettlingEventuallyIdle`), `keep_manual_offset_on_swipe` (`NoOvershootOrDriftOnCancel`), `orphan_cover_swipe_on_cancel` (`NoOvershootOrDriftOnCancel`), `keep_scrolling_on_keyboard_reposition` (`NoOvershootOrDriftOnCancel`), `stale_anchor_on_cancel` (`CancelRestoresAnchorAndFocus`), `unclamped_anchor_on_cancel` (`CancelRestoresAnchorAndFocus`), `unclamped_land_on_space_switch` (`CancelRestoresAnchorAndFocus`), `dropped_lift_merges_next_swipe` (`CancelRestoresAnchorAndFocus`), `instant_settle_drops_cancel` (`CancelRestoresAnchorAndFocus`), `cancel_after_animated_land_dropped` (`CancelRestoresAnchorAndFocus`), `retouch_after_settle_resets_anchor` (`CancelRestoresAnchorAndFocus`), `cancel_hits_earlier_strip_after_vertical` (`CancelRestoresAnchorAndFocus`), `cancel_hits_other_strip` (`CancelRestoresAnchorAndFocus`), `other_strip_landing_clobbers_note` (`CancelRestoresAnchorAndFocus`), `cancel_lands_like_lift` (`CancelRestoresAnchorAndFocus`), `cancel_ignores_earlier_focus` (`CancelRestoresAnchorAndFocus`), `same_batch_cancel_aborts_settle` (`CancelRestoresAnchorAndFocus`), `lift_and_cancel_in_batch_aborts_settle` (`CancelRestoresAnchorAndFocus`), `double_cancel_in_batch_aborts_settle` (`CancelRestoresAnchorAndFocus`), `lift_in_cancel_batch_drops_cancel` (`CancelRestoresAnchorAndFocus`), `cancel_never_settles` (`SettlingEventuallyIdle`), `all_lift_after_hold_flicks` (`HeldFingersNeverFlick`), `swallow_app_scroll_end` (`ScrollHasOneOwnerAndBalancedEnd`), `stale_claim_steals_app_momentum` (`ScrollHasOneOwnerAndBalancedEnd`), `persistent_palm_steals_two_finger_scroll` (`ScrollHasOneOwnerAndBalancedEnd`).

Additional mutants for `CancelRestoresAnchorAndFocus` are `outside_focus_drops_note`, `reuse_landing_focus`, `remember_unrequested_focus`, `delayed_retouch_starts_new_swipe` and `replace_note_after_held_landing`.
The existing `other_strip_landing_clobbers_note` now writes a wrong focus target before deferred commands run.

At `73da1e3b`, `Mutant = "none"` breaks three invariants on six paths.
The runner checks each known finding separately and checks the remaining engine rules together.
Each replay below isolates one failure so the other failures cannot satisfy its check.
`fix_all` checks all five rules over 144,623 states with only those six paths corrected.
Each negative run starts from that reference and enables one fault.
A new failure in the shared transitions fails the reference even when the same rule has a known finding.

| Replay | Broken rule |
| --- | --- |
| `earlier_cancel_refocuses_new_strip` | `CancelRestoresAnchorAndFocus` |
| `cancel_in_landing_focus_frame` | `CancelRestoresAnchorAndFocus` |
| `unrelated_command_drops_note` | `CancelRestoresAnchorAndFocus` |
| `reload_resumes_old_count` | `CancelRestoresAnchorAndFocus` |
| `scroll_before_replacement_touches` | `ScrollHasOneOwnerAndBalancedEnd` |
| `lost_lift_keeps_held_velocity` | `HeldFingersNeverFlick` |

## The virtual desktop specifications

`virtual-desktops`, `overview`, and `gesture-arbitration` specify the feature in [#852](https://github.com/samanyudas/miri/issues/852).
A spec agent wrote them from Sam's decisions before anyone wrote the code.
The agent that writes the code must not edit them, and only Sam can approve weakening or deleting a rule.

Each state has separate fields for what the user asked for, what macOS and the apps really show, what Miri remembers, and what the disk holds.
A rule compares these fields.
No field exists only to record that something went wrong.
A user action reads only what the user sees or does, and a rule never takes what it expects from Miri's own fields.
To check this after a change, make a copy in which Miri ignores one user action, and confirm that a rule breaks.

### Decisions

| Id | Decision |
| --- | --- |
| D1 | Coming back to a desktop shows the same column, focused, at the same place. |
| D2 | A four-finger swipe never moves the strip, also at the first or last desktop. Only three fingers move it. Exception approved by Sam on 31 December 2026 ("A"): only fingers that move count, so a fourth finger or thumb that touches without moving never blocks a three-finger swipe (nor a fifth contact a four-finger strip swipe); four fingers that really swipe still never move the strip. |
| D3 | A window that enters full screen opens directly right of the desktop it came from, and switching reaches it and leaves it. After that the user can drag its slot anywhere in the bar. |
| D4 | The overview works on a full-screen window. It shows only that window's card, and every pill of the desktop bar and every swipe works from there. |
| D5 | Nothing of a hidden desktop shows on the current desktop, also when the current one is empty. |
| D6 | A slide goes in the direction that the bar shows, also to and from a full-screen window. |
| D7 | A desktop slides only when the desktop animation setting is on, Reduce Motion is off, and macOS allows Screen Recording. Miri never asks for Screen Recording because of this setting; otherwise the switch is instant. Users reorder the bar by dragging any slot. |
| D8 | A double-click renames a desktop. |
| D9 | Users add desktops in the overview, and drag a window from one desktop to another. |
| D10 | The overview stays open when the desktop changes, and shows the new desktop's windows. |
| D11 | After a switch from full screen, a shield hides the display for about 110 ms. Miri checks the windows at +80 ms, parks strays again under the shield, then lifts it. |
| D12 | Empty desktops stay open. A window already in full screen when Miri starts sits after Desktop 1, or in its saved place. |
| D13 | Each display switches on its own. A swipe moves the display under the pointer, and a shortcut moves the focused display. |
| D14 | Shortcuts work from the first day. The four-finger swipe is off until the user turns it on, with a clash check. |
| D15 | Stopping, quitting, or a crash returns every window to its display. Desktops, also empty ones, and the active desktop of each display survive restarts, sleep, and display changes. Exceptions approved by Sam: (1 January 2027, "A") when each display has exactly one desktop and one display goes away, its windows join the end of the strip of the desktop in view in their order with no second desktop (also when one is empty), and return when the display comes back, while when any display has two or more desktops each desktop of the gone display stays its own at the end of the row; (2 January 2027, "yes, A") when a display is plugged back in and macOS shows a full-screen window there, its desktops stay at the end of the other display's row until the user leaves full screen, then return. |
| D16 | Rules check real state, not flags that only the bug sets. |

### Details that follow from the tested prototype

On 31 December 2026 Sam decided to "Keep everything you already tested, rebuilt cleanly on main".
These details come from that prototype and from his answers of that day, and the models check them.

- The windows of a closed desktop go to the end of the strip of the desktop on its left, or on its right when it was the first one.
  They keep their order.
- A window that the user sends to another desktop goes to the right end of that strip.
- The last desktop cannot be closed.
- When the focused window leaves a desktop and the user stays, the neighbour on its left gets the focus, or the one on its right when there is none on the left.
  It is not the column that slides into the free place.
- While a display is gone and any display has two or more desktops, its desktops sit at the end of the bar of the remaining display.
  The empty ones are there too.
  They return when the display is back.
  When each display has exactly one desktop, macOS joins the windows onto the desktop in view (no second desktop), and they return when the display is back (Sam's 1 January 2027 decision "A").
- The bar is one list of desktops and full-screen windows.
  Dragging a slot moves only that slot, and its place is saved.
- A window that leaves full screen returns to the desktop it came from, wherever its slot was.
- A full-screen window that Miri has never seen gets a slot right of the first desktop, and returns there.
- On an empty desktop, no window has the keyboard.
- When the user closes a desktop, its full-screen windows keep their slots, and belong to the desktop that takes the other windows.
- When a second window of the same desktop enters full screen, its slot opens directly right of the desktop, before the slot of the first one.
- The shield lifts on time, also when an app is slow.

The prototype does two of these differently: it moves the slot when its desktop closes, and it puts the second full-screen window after the first one.
The coordinating agent chose the behavior above on 31 December 2026, so the new code must not copy the prototype there.

### Status

"PR" is the pull request that must make the rule true, in the split 2a, 2b, 2c, 3a, 3b, 4, 5 agreed for [#852](https://github.com/samanyudas/miri/issues/852).
After each pull request, a fresh spec agent checks the code against the rules and updates this table.

| Rule | PR | Status |
| --- | --- | --- |
| `EachDesktopKeepsItsFocus` | 2b-1 | Each strip retains its own choice across incoming focus, send and hidden close. |
| `ParkedUntilSeen` | 2b-1 | The engine retains the mark across a move request or detachment until it sees the window back. |
| `CommandsFollowTheKeyboard` | 2b-1 | Empty displays ignore the invisible input helper. On return to an empty desktop, only a float centred on this display and listed in this Space can keep focus. |
| `FloatingWindowComesBack` | 2b-1 | A parked float returns when its frame is observable and its app responds. |
| `OnScreenQueryExcludesHidden` | 2b-1 | Both query paths exclude unselected tiled windows, including during a pending move. |
| `NoHiddenWindowShows` | 2b-1, 2b-2, 4 | The engine rechecks parked windows 80 ms after desktops reappear. The shield needs 4. |
| `TheDesktopIsAsYouLeftIt` | 2b-1, 2b-2 | The origin returns unless a changed focus or position needs exposure. |
| `KeyboardIsWhereTheUserIs` | 2b-1, 2b-2 | A newer choice overrides the returning video. The display command uses recency before width after replug. The Finder and late focus limits remain. A full-screen retry can take focus after a real click on another display. |
| `EachDisplayShowsItsSlot` | 2b-1, 2b-2, 2c | Missed departures, refused choices, and `deferred_exit_space_destroyed_first` (rare `SpaceDestroyed`-before-`SpaceChanged` on deferred fullscreen return) can select the wrong desktop; restart and display recovery checked at `511e9e74`. |
| `FullScreenSlotsStayWhereYouPutThem` | 2b-2, 2c, 3b | Each display keeps a row including videos and persists them over restarts and display changes (`511e9e74`). Dragging needs 3b. |
| `DesktopsStayUntilClosed` | 2b-1, 2c | Session-wide `has_several` keeps a lone empty desktop when another display has several, including during a restart while unplugged. |
| `DesktopsKeepTheUsersOrder` | 2b-1, 2c, 3b | Add appends, close compacts, and restart places resident desktops before folded desktops. Reordering needs 3b. |
| `EveryWindowIsOnItsDesktop` | 2b-1, 2b-2, 2c, 3b | Closing a column updates saved video positions. Late apps return to folded homes. Card drops need 3b. |
| `StoppedMeansEverythingIsBack` | 2b-1 | Marked windows include floats and minimized windows, with five exit counterexamples including startup and the one-second limit. |
| `RivalMovesOnlyParked` | After 2b-2 | Exit 78 cancels queued writes and checks WindowServer frames so only parked windows left in the corner move (`511e9e74`). |
| `TheScreenBecomesRight` | 2b-1, 2b-2, 4 | Retries survive the last close and `seat_rows` lays out moved strips (`511e9e74`), while a surrounded display can defeat parking; the shield is due in 4. |
| `EveryWindowComesBack` | 2b-1 | Cleanup terminates under bounded calls even when the stopped-state rule catches a window left behind. |
| `HiddenWindowsAreLeftAlone` | 2b-1 | Near-corner moves within 40 points on both axes stop correction. |
| `ChangesReachTheDisk` | 2c | `save_soon` saves after one quiet second or five seconds at most. All three save paths defer during display changes and initial restore. |
| `StartupQuitKeepsSavedLayout` | 2c | `cleanup_on_exit` skips a partial layout during startup grace. |
| `OverviewShowsWhereYouAre` | 3a, and 3b after a card drop | The model checks bars, outgoing cards during a switch and a newly opened window. Split View has no row. Card drops need 3b. |
| `OverviewStaysUntilYouLeave` | 3a | Stays open across switches, empty desktops, `+` and `x`. An app taking the keyboard can close it after 250 ms. Mission Control, display changes, wake, unlock and sole-display Split View are outside the traces. |
| `YouAreWhereYouWentTo` | 3a | The model catches a stale selection when the user clicks B's current pill while A slides. It distinguishes a newly created window from a focus report. A finished slide can hide the next Control-Arrow on that display. |
| `KeyboardIsOnYourWindow` | 3a, and 3b after a card drop | The model replays Return after a slide, a retry that moves focus, a late response after timeout and Escape after window creation. A retry can take the keyboard after a card pick followed by a window click. Card drops need 3b. |
| `ADroppedCardLandsThere` | 3b | not built yet (PR 3b) |
| `ACardInHandNeedsTheOverview` | 3b | not built yet (PR 3b) |
| `NamesStayWithTheirDesktop` | 3b | not built yet (PR 3b) |
| `BarIsTheUsersBar` | 3a, and 3b after a reorder | The bar reads the row in order. The plus button appends without switching. Closing a desktop merges it into its neighbour. Reordering needs 3b. |
| `TheOverviewCatchesUp` | 3a | A lost request must be retried. Giving up and permanent refusal remain separate counterexamples. |
| `FourFingersNeverMoveTheStrip` | 2a | A fourth finger can leave the strip moved if it lands as all three fingers disappear after more than 40 ms without reports. |
| `CancelRestoresAnchorAndFocus` | 2a | The first note survives a held landing, but cancellation can still fail in the next focus frame, on refocus by an older cancel, after a shortcut on another display or when the finger setting changes during an interrupted swipe. |
| `ScrollHasOneOwnerAndBalancedEnd` | 2a | Miri can swallow a two-finger scroll that arrives before its touches 40 to 120 ms after a missed lift. |
| `HeldFingersNeverFlick` | 2a | A swipe can flick after a hold if the next hand reveals a missed lift before the two-second timeout. |
| `ThreeFingersMoveTheStrip` | 2a | A still thumb can take a missing finger’s place and cause a cancel, or an extra contact can delay the last movement until the hand has lifted. |
| `EachDisplayIsWhereYouSentIt` | 2b-1, 2b-2, 4, 5 | Shortcuts follow the focused display through the row. Pointer swipes need 4. |
| `FourFingersAreOffUntilYouTurnThemOn` | 2a for the default, 4 and 5 for the setting | At `73da1e3b` there is no desktop swipe action yet. |
| `OnlyFourFingersMoveTheDesktops` | 4 | not built yet |
| `DesktopsFollowYourFingers` | 4 | not built yet |
| `SlidesFollowTheBar` | 4 | not built yet |
| `ShortcutsSlide` | 4 | not built yet |
| `NoSlideWhenAnimationIsOff` | 4 | not built yet |
| `EveryMotionEnds` | 2a for the strip, 4 for desktops | The strip reaches rest at `73da1e3b`, while desktop motion remains a specification. |
| `TheClashIsNamed` | 5 | not built yet |

`NoHiddenWindowShows` needs the shield, which arrives in PR 4.
PR 2b-2 looks at the windows at +80 ms after a full-screen Space goes away, and parks strays again, without the shield.
Until PR 4, a browser window of a hidden desktop can flash during that time.
TLC confirms that every other `virtual-desktops` rule holds without the shield: all of them pass with `Mutant = "no_shield"`.

### Timing assumptions

The code must make these true, or the rules that name them do not hold.
Measure each one on the real product.

| Id | Assumption | Used by |
| --- | --- | --- |
| T1 | Miri raises the shield before a browser can move a window after the Space change. | `NoHiddenWindowShows` |
| T2 | A prompt browser moves its parked windows within 48 ms of the Space change, so before the check at +80 ms. | `NoHiddenWindowShows` |
| T3 | A prompt app answers a frame write within the 30 ms between the check and the lift. | `NoHiddenWindowShows` |
| T4 | A focus report that macOS sends by itself comes while the switch is still under way. A later report is a choice of the user, such as Command-Tab. | `KeyboardIsWhereTheUserIs` |
| T5 | macOS removes the shield when the engine process dies. | `StoppedMeansEverythingIsBack` |
| G1 | macOS reports all four moving fingers at least once before the hand lifts. | `FourFingersNeverMoveTheStrip` |
| G2 | A false "all fingers gone" report is shorter than the pause after which Miri ends a swipe, and a person's next swipe starts after that pause. | `FourFingersNeverMoveTheStrip` |
| G3 | Miri can recognize the scroll events that macOS sends for a four-finger swipe. | `FourFingersNeverMoveTheStrip` |

The reference requires eventual correction even if an app breaks T2 or T3.
The implementation needs observable frames, a usable edge and eventual cooperation from the app.

### `virtual-desktops` (`VirtualDesktops.tla`)

The [action map and timed counterexamples](../../../verification/virtual-desktops/README.md) compare the restart fixes through Paneru `511e9e74` and Miri `d84b444f` with the decisions, and the retry fix of `30fc58c8`.
Here `none` is the reference and must satisfy all 20 rules.
The runner prints eleven isolated paths as `known gap` and requires each to break its own rule.
It counts these separately from deliberate faults.
The [decision of 1 January 2027](../../../verification/virtual-desktops/README.md#when-another-window-manager-starts) adds a bounded stop for a competing manager.
Only this stop assumes the apps answer within about one second.
`rival_during_startup` replays an early exit with leftover parked windows and `rival_runs_out_of_time` replays one app outlasting the bound.
Both break `StoppedMeansEverythingIsBack`.
The former immediate kill, `rival_skips_cleanup`, must now fail as a regression mutant.
`retry_after_display_choice` is now a regression mutant: a full-screen request on A that retries after a click on B breaks `KeyboardIsWhereTheUserIs`.
Since `30fc58c8` the engine does not ask again for a full-screen window when the overview is closed and the keyboard goal is not on that display.
The review also checks a delayed video return, a closed column, a transient display change, arrival after a user choice and return from the Dock.
`rival_moves_every_window` breaks `RivalMovesOnlyParked`.
The action map lists the eight regression mutants for R1 to R6 and eight more for the park mark, the full-screen return, the input helper, Finder and the command target after a Space change.
The other five new faults are `add_stays_behind` (`EachDisplayShowsItsSlot`), `empty_heir_resets_view` (`TheDesktopIsAsYouLeftIt`), `query_includes_parked` (`OnScreenQueryExcludesHidden`), and `cancel_replays_parked_note` and `skip_side_parking` (`TheScreenBecomesRight`).

Models switching, parking, the shield and its clock, full-screen slots, the order of the bar, stop, crash and rescue, the saved desktops, and display changes.

```mermaid
stateDiagram-v2
    [*] --> Settled
    Settled --> Moving: Switch between two desktops
    Moving --> Settled: Every window answered
    Settled --> Asking: Switch between a desktop and a full-screen window
    Asking --> Moving: macOS shows the full-screen Space
    Asking --> Shield0: macOS shows the desktop Space (+0 ms)
    Shield0 --> Shield1: +48 ms, a browser can have moved its windows
    Shield1 --> Shield2: +80 ms, check and park again
    Shield2 --> Settled: +110 ms, the shield lifts
    Asking --> Shield0: User turns back while the shield is up
    Settled --> Rescue: Stop, quit, or crash, from every state
    Rescue --> Stopped: Every window is on screen
    Stopped --> Settled: Start with the saved desktops
```

| Rule | It means |
| --- | --- |
| `EachDesktopKeepsItsFocus` | A desktop keeps its own window or the surviving neighbour when focus moves elsewhere, including before the return. |
| `ParkedUntilSeen` | In the close and detach cases a window still in the corner keeps its mark. |
| `CommandsFollowTheKeyboard` | A command on an empty desktop targets the focused float in view, or nothing if the old focus is elsewhere. |
| `FloatingWindowComesBack` | A hidden window floated by ID eventually returns to its display. |
| `OnScreenQueryExcludesHidden` | A query for on-screen windows excludes tiled windows of hidden desktops even before a park lands. |
| `NoHiddenWindowShows` | The user never sees a window of a hidden desktop, except while an ordinary switch is still moving windows (D5, D11). |
| `TheDesktopIsAsYouLeftIt` | A settled desktop shows all its windows at the scroll position the user left (D1, D9). |
| `KeyboardIsWhereTheUserIs` | The keyboard is on the column the user left there, on the full-screen window, or on nothing when the desktop is empty. When that column left the desktop, it is on the neighbour on the left, or else on the right (D1, D5). |
| `EachDisplayShowsItsSlot` | A settled display shows the slot the user last went to on that display (D1, D3, D13, D15). |
| `FullScreenSlotsStayWhereYouPutThem` | The bar is one list in the user's order, with one slot for each full-screen window. A slot opens right of its desktop, or of the first desktop when Miri has never seen the window, and moves only when the user drags it (D3, D7, D12, D15). |
| `DesktopsStayUntilClosed` | A desktop exists until the user closes it, also when it is empty, and also while its display is gone (D12, D15). |
| `DesktopsKeepTheUsersOrder` | The desktops are in the order the user gave them. While a display is gone, its desktops come last in the other bar (D7, D15). |
| `EveryWindowIsOnItsDesktop` | Every window is on the desktop the user put it on, with the columns in the user's order, and that desktop is in the bar of a connected display. The windows of a closed desktop are at the end of the strip on its left, or on its right for the first desktop, and a sent window is at the right end. A window that left full screen is on the desktop it came from (D7, D9, D15). |
| `StoppedMeansEverythingIsBack` | When Miri has stopped for any reason, every window is on screen on its display, and no shield is left (D15). |
| `RivalMovesOnlyParked` | During and after the stop for a competing manager, a visible window stays where it was and receives no move request. |
| `TheScreenBecomesRight` | Also with slow apps and refused writes, the shield lifts and the display ends up on the right slot with its windows at the expected scroll position (D1, D5, D11, D15). |
| `EveryWindowComesBack` | A stop or a rescue always finishes (D15). |
| `HiddenWindowsAreLeftAlone` | Miri does not write again and again to a parked window that macOS holds a little higher (D5, D16). |
| `StartupQuitKeepsSavedLayout` | Quitting while the initial restore is waiting for a window preserves the last complete saved layout (D15). |
| `ChangesReachTheDisk` | A change to the desktops is saved while Miri runs, not only at quit (D15). |

Mutants: `replug_prefers_width_to_recency` (`KeyboardIsWhereTheUserIs`), `quit_saves_partial_restore` (`StartupQuitKeepsSavedLayout`), `empty_desktop_skips_parking` (`NoHiddenWindowShows`), `no_shield` (`NoHiddenWindowShows`), `check_at_once` (`NoHiddenWindowShows`), `lift_at_the_check` (`NoHiddenWindowShows`), `background_exit_not_parked` (`NoHiddenWindowShows`), `sent_window_not_parked` (`NoHiddenWindowShows`), `recentre_on_return` (`TheDesktopIsAsYouLeftIt`), `adopt_focus_during_switch` (`KeyboardIsWhereTheUserIs`), `click_lost_in_switch` (`KeyboardIsWhereTheUserIs`), `empty_desktop_keeps_old_focus` (`KeyboardIsWhereTheUserIs`), `focus_takes_the_next_column` (`KeyboardIsWhereTheUserIs`), `leaving_full_screen_needs_a_window` (`EachDisplayShowsItsSlot`), `exit_stays_on_last_desktop` (`EachDisplayShowsItsSlot`), `switch_moves_every_display` (`EachDisplayShowsItsSlot`), `start_shows_first_desktop` (`EachDisplayShowsItsSlot`), `start_leaves_full_screen` (`EachDisplayShowsItsSlot`), `reorder_keeps_active_position` (`EachDisplayShowsItsSlot`), `full_screen_goes_to_the_end` (`FullScreenSlotsStayWhereYouPutThem`), `reorder_takes_full_screen_along` (`FullScreenSlotsStayWhereYouPutThem`), `full_screen_slot_cannot_be_dragged` (`FullScreenSlotsStayWhereYouPutThem`), `start_ignores_full_screen` (`FullScreenSlotsStayWhereYouPutThem`), `start_forgets_the_dragged_place` (`FullScreenSlotsStayWhereYouPutThem`), `unknown_full_screen_goes_to_the_end` (`FullScreenSlotsStayWhereYouPutThem`), `unknown_full_screen_goes_to_desktop_1` (`FullScreenSlotsStayWhereYouPutThem`), `reap_empty_on_leave` (`DesktopsStayUntilClosed`), `start_drops_empty_desktops` (`DesktopsStayUntilClosed`), `unplug_forgets_empty_desktops` (`DesktopsStayUntilClosed`), `unplugged_empty_desktop_is_hidden` (`DesktopsStayUntilClosed`), `single_unplug_keeps_desktop_2` (`DesktopsStayUntilClosed`), `several_unplug_joins` (`DesktopsStayUntilClosed`), `empty_space_stays_in_view` (`EachDisplayShowsItsSlot`), `one_desktop_display_loses_its_home` (`DesktopsStayUntilClosed`), `returning_display_keeps_folded_desktops` (`DesktopsStayUntilClosed`), `start_skips_placing_rows` (`TheDesktopIsAsYouLeftIt`), `deferred_return_never_happens` (`DesktopsStayUntilClosed`), `last_desktop_closes` (`DesktopsStayUntilClosed`), `start_sorts_desktops` (`DesktopsKeepTheUsersOrder`), `unplugged_desktops_go_first` (`DesktopsKeepTheUsersOrder`), `close_drops_windows` (`EveryWindowIsOnItsDesktop`), `close_sends_windows_right` (`EveryWindowIsOnItsDesktop`), `closed_windows_go_first` (`EveryWindowIsOnItsDesktop`), `sent_window_goes_first` (`EveryWindowIsOnItsDesktop`), `exit_goes_to_the_desktop_beside_its_slot` (`EveryWindowIsOnItsDesktop`), `reorder_keeps_home_position` (`EveryWindowIsOnItsDesktop`), `stop_forgets_hidden_desktops` (`StoppedMeansEverythingIsBack`), `rescue_trusts_the_screen` (`StoppedMeansEverythingIsBack`), `rescue_uses_the_main_display` (`StoppedMeansEverythingIsBack`), `no_second_look` (`TheScreenBecomesRight`), `second_look_forgets_the_scroll` (`TheScreenBecomesRight`), `shield_waits_for_every_app` (`TheScreenBecomesRight`), `shield_loses_its_clock` (`TheScreenBecomesRight`), `rescue_tries_once` (`EveryWindowComesBack`), `fight_the_corner` (`HiddenWindowsAreLeftAlone`), `save_only_on_quit` (`ChangesReachTheDisk`).

### `overview` (`Overview.tla`)

The [action map and counterexamples](../../../verification/overview/README.md) compare `Place` and `KeyboardGoal` at `30fc58c8` with the user's choices.
Here `none` must satisfy all 9 rules across 524,264 distinct states.
The runner counts 45 regression mutants separately from three known gaps.
The two differences found at `511e9e74` are fixed in `30fc58c8` and are now regression mutants.
`stale_request_hides_control_arrow` breaks `YouAreWhereYouWentTo` when a request consumed at an earlier arrival hides a later Control-Arrow.
`retry_after_window_click` breaks `KeyboardIsOnYourWindow` when a second full-screen request overrides a click on B.
`click_drops_goal` breaks `KeyboardIsOnYourWindow` when a click on B during the slide leaves no keyboard goal, so the late answer to the first request keeps the keyboard on A.
`space_switch_gives_up` and `other_space_never_arrives` check lost destinations.
`app_steals_keyboard` checks an involuntary close.

| Rule | It means |
| --- | --- |
| `OverviewShowsWhereYouAre` | The open overview is drawn on the current Space and shows exactly the windows of the current slot on each display. For a full-screen window that is only its own card. It always draws the whole desktop bar, also there (D4, D5, D10). |
| `OverviewStaysUntilYouLeave` | Only the user closes the overview (D10). |
| `YouAreWhereYouWentTo` | Every click and swipe arrives on its display. A return after cancelling a slide also brings the parked windows back on screen. While open, both destinations and the highlighted card agree with the user throughout a switch. A new window on the chosen stop becomes selected. A new window elsewhere or a focus report alone cannot move the selection (D1, D4, D10). |
| `KeyboardIsOnYourWindow` | After close, the engine and macOS agree at settlement and at the timeout on the other display. The keyboard is on the display and window the user clicked (tiled, floating, or full-screen), or on the one they left there (or none on an empty desktop). When that one was dropped on another desktop, it is on its neighbour (D1, D4). |
| `ADroppedCardLandsThere` | A dropped card moves that window to that desktop, and moves nothing else (D9). |
| `ACardInHandNeedsTheOverview` | Closing the overview leaves no card in hand (D9). |
| `NamesStayWithTheirDesktop` | A name stays with its desktop, also when the bar changes while the user types (D8). |
| `BarIsTheUsersBar` | The bar has the user's desktops and the full-screen window in the user's order (D3, D7, D9). |
| `TheOverviewCatchesUp` | When macOS loses a request for a Space, Miri asks again and arrives (D4, D10). |

Mutants: `closing_hidden_origin_shows_heir` (`YouAreWhereYouWentTo`), `turn_back_keeps_origin_parked` (`YouAreWhereYouWentTo`), `third_space_keeps_old_display` (`KeyboardIsOnYourWindow`), `pending_pill_skips_sync` (`KeyboardIsOnYourWindow`), `retry_steals_keyboard` (`KeyboardIsOnYourWindow`), `timeout_forgets_handoff` (`KeyboardIsOnYourWindow`), `late_desktop_after_timeout_loses_keyboard` (`KeyboardIsOnYourWindow`), `new_window_is_ignored` (`KeyboardIsOnYourWindow`), `new_window_elsewhere_steals_selection` (`YouAreWhereYouWentTo`), `pending_selection_ignored` (`YouAreWhereYouWentTo`), `late_space_reclaims_card` (`KeyboardIsOnYourWindow`), `return_forgets_pending_pick` (`KeyboardIsOnYourWindow`), `stale_request_hides_control_arrow` (`YouAreWhereYouWentTo`), `retry_after_window_click` (`KeyboardIsOnYourWindow`), `click_drops_goal` (`KeyboardIsOnYourWindow`), `panel_stays_behind` (`OverviewShowsWhereYouAre`), `empty_desktop_keeps_old_cards` (`OverviewShowsWhereYouAre`), `cards_not_refreshed_after_drop` (`OverviewShowsWhereYouAre`), `full_screen_shows_no_bar` (`OverviewShowsWhereYouAre`), `full_screen_pill_is_not_drawn` (`OverviewShowsWhereYouAre`), `close_on_space_change` (`OverviewStaysUntilYouLeave`), `close_on_empty_desktop` (`OverviewStaysUntilYouLeave`), `click_old_cards_during_space_switch` (`OverviewStaysUntilYouLeave`), `full_screen_ignores_clicks` (`YouAreWhereYouWentTo`), `full_screen_ignores_swipes` (`YouAreWhereYouWentTo`), `follow_focus_while_open` (`YouAreWhereYouWentTo`), `pill_click_by_position` (`YouAreWhereYouWentTo`), `app_report_moves_place_while_open` (`YouAreWhereYouWentTo`), `close_keeps_old_focus` (`KeyboardIsOnYourWindow`), `click_focuses_the_remembered_window` (`KeyboardIsOnYourWindow`), `drop_focuses_the_first_column` (`KeyboardIsOnYourWindow`), `other_display_click_leaves_keyboard` (`KeyboardIsOnYourWindow`), `close_into_empty_loses_focus` (`KeyboardIsOnYourWindow`), `in_view_pill_keeps_old_selection` (`KeyboardIsOnYourWindow`), `stray_focus_on_any_stop_steals_keyboard` (`KeyboardIsOnYourWindow`), `floating_card_on_other_display_loses_keyboard` (`KeyboardIsOnYourWindow`), `drop_by_position` (`ADroppedCardLandsThere`), `drop_sends_the_focused_window` (`ADroppedCardLandsThere`), `close_keeps_the_card_in_hand` (`ACardInHandNeedsTheOverview`), `name_by_position` (`NamesStayWithTheirDesktop`), `add_goes_after_the_current_desktop` (`BarIsTheUsersBar`), `reorder_skips_full_screen_pills` (`BarIsTheUsersBar`), `full_screen_pill_cannot_be_dragged` (`BarIsTheUsersBar`), `reorder_takes_full_screen_along` (`BarIsTheUsersBar`), `never_asks_again` (`TheOverviewCatchesUp`).

### `gesture-arbitration` (`GestureArbitration.tla`)

Models three against four fingers (and a `strip4` world where four fingers move the strip and three and five never do, with desktop swipes off), uneven landing and lifting, resting and drifting palms, both ends of the bar, two displays, the settings, and the direction of a slide.
The [action map and counterexamples](../../../verification/gesture-arbitration/README.md) separate strip routing from the future desktop actions.
`swipe-settle` checks the effect of a cancel after routing, including across two displays.

| Rule | It means |
| --- | --- |
| `FourFingersNeverMoveTheStrip` | Once more fingers than the strip takes (four on a three-finger strip, five on a four-finger strip) have moved with the hand, the strip is where the strip swipe last left it; a stationary extra contact that never moved is no finger (D2, Sam's 31 December 2026 decision "A"). |
| `ThreeFingersMoveTheStrip` | Configured strip fingers (three in `swipes`, four in `strip4`) move the strip of the display under the pointer, including after a stationary extra contact touched and left (with or without a lost moment in between), after a 1-frame resting blip on a real finger, and with a palm staying across hands after a lost lift report, while fewer fingers never move it (D2, Sam's 31 December 2026 decision "A"). |
| `EachDisplayIsWhereYouSentIt` | A swipe moves the display under the pointer by one slot, a shortcut moves the focused display, and nothing else changes (D2, D3, D13, D14). |
| `FourFingersAreOffUntilYouTurnThemOn` | Four fingers move the desktops only while the user has the setting on (D14). |
| `OnlyFourFingersMoveTheDesktops` | While the setting is off, fingers never displace a desktop on the display. While it is on, only four fingers do. A slide that is still running goes to its end (D2, D14). |
| `DesktopsFollowYourFingers` | With the animation on, the desktops move as far as the fingers. Past either end they move less than the fingers, and never the other way (D2). |
| `SlidesFollowTheBar` | The two slots in view lie side by side as in the bar (D6). |
| `ShortcutsSlide` | With the animation on, a shortcut slides to its desktop and does not jump (D6, D7). |
| `NoSlideWhenAnimationIsOff` | With the animation off, Reduce Motion on, or Screen Recording denied, a desktop never leaves its place, also not under the fingers (D7). |
| `EveryMotionEnds` | Every swipe and slide ends at rest, also when macOS never reports the lift (D2). |
| `TheClashIsNamed` | While four fingers are on in Miri and in macOS, the settings page names the clash (D14). |

Mutants: `tail_becomes_a_strip_swipe` (`FourFingersNeverMoveTheStrip`), `flicker_starts_a_new_swipe` (`FourFingersNeverMoveTheStrip`), `late_finger_keeps_the_strip_pulled` (`FourFingersNeverMoveTheStrip`), `momentum_moves_the_strip` (`FourFingersNeverMoveTheStrip`), `edge_swipe_moves_the_strip` (`FourFingersNeverMoveTheStrip`), `late_finger_resets_most` (`FourFingersNeverMoveTheStrip`), `dropped_lift_merges_next_swipe` (`FourFingersNeverMoveTheStrip`), `instant_settle_drops_cancel` (`FourFingersNeverMoveTheStrip`), `five_moves_four_finger_strip` (`FourFingersNeverMoveTheStrip`), `three_fingers_wait_forever` (`ThreeFingersMoveTheStrip`), `palm_blocks_three_fingers` (`ThreeFingersMoveTheStrip`), `drifting_palm_cancels_strip` (`ThreeFingersMoveTheStrip`), `lost_lift_blocks_next_hand` (`ThreeFingersMoveTheStrip`), `three_moves_four_finger_strip` (`ThreeFingersMoveTheStrip`), `brushing_touch_blocks_three_fingers` (`ThreeFingersMoveTheStrip`), `stationary_extra_cancels_after_flicker` (`ThreeFingersMoveTheStrip`), `resting_blip_ends_swipe` (`ThreeFingersMoveTheStrip`), `persistent_palm_blocks_next_swipe` (`ThreeFingersMoveTheStrip`), `swipe_uses_the_focused_display` (`EachDisplayIsWhereYouSentIt`), `shortcut_uses_the_pointer` (`EachDisplayIsWhereYouSentIt`), `edge_swipe_wraps_around` (`EachDisplayIsWhereYouSentIt`), `swipe_only_catches_a_slide` (`EachDisplayIsWhereYouSentIt`), `swipe_needs_the_animation` (`EachDisplayIsWhereYouSentIt`), `ignores_the_setting` (`FourFingersAreOffUntilYouTurnThemOn`), `on_by_default` (`FourFingersAreOffUntilYouTurnThemOn`), `fingers_drag_while_turned_off` (`OnlyFourFingersMoveTheDesktops`), `three_fingers_drag_the_desktop_too` (`OnlyFourFingersMoveTheDesktops`), `catch_starts_from_rest` (`DesktopsFollowYourFingers`), `edge_gives_no_resistance` (`DesktopsFollowYourFingers`), `edge_gives_way_backwards` (`DesktopsFollowYourFingers`), `slide_uses_the_macos_space_order` (`SlidesFollowTheBar`), `finger_reveals_the_wrong_side` (`SlidesFollowTheBar`), `shortcut_never_slides` (`ShortcutsSlide`), `ignores_the_animation_setting` (`NoSlideWhenAnimationIsOff`), `fingers_ignore_the_animation_setting` (`NoSlideWhenAnimationIsOff`), `waits_for_the_lift_report` (`EveryMotionEnds`), `edge_stays_pulled` (`EveryMotionEnds`), `clash_is_checked_once` (`TheClashIsNamed`).

The engine run has three known contact paths at `73da1e3b`.
`lose_all_as_fourth_lands` breaks `FourFingersNeverMoveTheStrip`.
At rest the same discrepancy breaks `ThreeFingersMoveTheStrip`, which checks the final position after every hand.
`promote_thumb_on_return` and `defer_first_return_delta` each break `ThreeFingersMoveTheStrip` on a legitimate strip swipe.
`fix_all` corrects these three paths and must pass all eleven rules over 263,308 states.
Each negative run starts from this reference and enables one fault.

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

A break in one of the three virtual desktop specifications is a break of a decision by Sam.
The code is wrong, or the decision has changed.
Ask Sam before you change such a rule.

## Pair review outside the desktop and overview models

The review compared the modeled paths from `d78d8447` through `511e9e74`.
A later check compared `511e9e74..30fc58c8`, which changes only the overview, the Space switch, the focus trigger and the full-screen return.

- Focus history matches. Restoring a missing last-managed entry keeps visit history separate. Filtering reports during the overview preserves the existing stepping and survivor rules. A focused return from the Dock updates recency without adding a visit. At `30fc58c8` a focused window that leaves full screen updates the last-managed entry and recency of its Space, also without adding a visit.
- Window writer has the two cancellation counterexamples above.
- Capture access matches the existing findings. Bars and wallpapers use the same preview gate. Refusal and reload handling still have the two documented limits.
- Cover morph matches. The resize, maximize and cover transitions did not change.
- Swipe settling matches the existing three findings. Changes to placement and saved origins do not change strip easing or cancellation.
- Gesture arbitration matches the existing two findings. The optional overview swipe route in `Gestures::step_overview` is separate from the planned desktop swipe outside the overview.
- Engine lifecycle and license manager match. The Swift sources are unchanged since Miri `30072266`. Writer cancellation on exit 78 does not change the supervisor signal.

## Keep the models in step

When you change Paneru focus history, async window-writer, capture-access, overview capture, resize-cover morph, or swipe/settling state transitions on `samanyudas/paneru` branch `miri/v0.6.1` (and repin `vendor/paneru/`):

1. Update the matching action or invariant in the corresponding `.tla` file under `verification/`.
2. Update `MODELS` in `scripts/verify-paneru-invariants.py` if you add a rule or mutant.
3. Run `make verify-paneru-invariants` and `make harness-tests`.

For virtual desktops, compare the Swift rescue paths in the [action map](../../../verification/virtual-desktops/README.md) with the Miri revision recorded there as well.
For a maintenance review, diff the modeled Rust files in `vendor/paneru/` from the reviewed engine revision below through the pinned submodule commit (`git -C vendor/paneru diff <sync-commit>..HEAD`), check for new callers or writes to the modeled state, rerun `make verify-paneru-invariants`, and update the reviewed revision.
`make lint` (`scripts/check-compat.py`) fails if any modeled file in `vendor/paneru/` changes past `sync-commit` without an updated review record, and `scripts/ci-needs-native.py` runs CI `verify` on every `vendor/paneru` change.

Source revision last reviewed (`sync-commit`): `d78d8447fd8661c9bb20a60294674cf43e54d181` (`vendor/paneru`).

### Modeled code

- `virtual-desktops` commands, selection and focus: `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/desktops.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/focus_hold.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems.rs`, `vendor/paneru/crates/paneru-engine/src/commands/display.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input.rs`, `vendor/paneru/crates/paneru-engine/src/config.rs`, `vendor/paneru/crates/paneru-engine/src/config/schema.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers/spawn.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/maximize.rs`.
- Full-screen stops and Space changes use `vendor/paneru/crates/paneru-engine/src/ecs/workspace/row.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/full_screen.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/space_switch.rs`, `vendor/paneru/crates/paneru-engine/src/manager/space_hop.rs`.
- A competing manager triggers cleanup through `vendor/paneru/src/main.rs`, `vendor/paneru/crates/paneru-engine/src/parent_watch.rs`, `vendor/paneru/crates/paneru-engine/src/lib.rs`, `vendor/paneru/crates/paneru-engine/src/events.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/conflict.rs`.
- Parking, position and exit: `vendor/paneru/crates/paneru-engine/src/ecs/workspace/parking.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/layout/placement.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems/frame_update.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems/exit.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`, `vendor/paneru/crates/paneru-engine/src/manager/window_writer.rs`.
- Display return and session restore use `vendor/paneru/crates/paneru-engine/src/ecs/restore/desktops.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/restore/rows.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/display_homes.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/display_homes/rows.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/shown_space.rs`.
- Membership and queries: `vendor/paneru/crates/paneru-engine/src/manager.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/display.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/layout_ops.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/restore.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/state.rs`, `vendor/paneru/crates/paneru-engine/src/commands/query.rs`, `vendor/paneru/crates/paneru-types/src/types/argv.rs` and `vendor/paneru/crates/paneru-types/src/types/commands.rs`.
- `overview` desktop bar (see [verification/overview/README.md](../../../verification/overview/README.md)): `vendor/paneru/crates/paneru-engine/src/ecs/overview.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/overview/layout.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/desktops.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/space_switch.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace/focus_hold.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/display.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen/keys.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input/overview.rs`, and `vendor/paneru/crates/paneru-engine/src/platform/input/gesture.rs`.
- Bar layout, pictures and accessibility use `vendor/paneru/crates/paneru-engine/src/ecs/overview/bar.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/overview/pictures.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/overview/map.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen/bar.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen/spoken.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen/stage.rs`.
- `gesture-arbitration`: `vendor/paneru/crates/paneru-engine/src/platform/input/gesture.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input/swipe.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`, and `vendor/paneru/crates/paneru-engine/src/events.rs` for the PR 2a strip-isolation rules (`Gestures`, `Hand`, `Owner`, `Scroll`, `ScrollClaim`, `claim_of_many`, `can_move_strip`, `Contacts`, `Role`, `Sign`, `Role::after`, `are_replaced`, `is_outnumbered`, `Lead`, `Swipe::sample`, `Swipe::activate`, `Swipe::commit`, `Swipe::go_on`, `SwipeSampleOutcome::Resumed`, `SwipeCancel`, `TouchpadLost`, `TouchpadRetouch`, `LatestSwipe`, `SwipeNote`, `SwipeNote::take_back`); ordinary command routing uses `Desktops::in_view`, while swipes and settings need PR 4 and 5.
- `focus-history`: `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers.rs`, and `vendor/paneru/crates/paneru-engine/src/commands.rs` (`VisitHistory`, `batchSuppressed`, `stepping`, `ApplicationHidden`, and close-focus survivor selection).
- `window-writer`: `vendor/paneru/crates/paneru-engine/src/manager/window_writer.rs` and `vendor/paneru/crates/paneru-engine/src/manager/windows.rs` (`WindowWriters`, `Mailbox`, `Queue`, `FrameWrites`, `flush()`, retry merging, and thread retirement).
- `capture-access`: `vendor/paneru/crates/paneru-engine/src/ecs/slice_photos.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/overview.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen.rs`, `vendor/paneru/crates/paneru-engine/src/overview_screen/live.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/triggers/rules.rs`, `vendor/paneru/crates/paneru-engine/src/slice_screen.rs`, and `vendor/paneru/crates/paneru-engine/src/screen_capture.rs` (`SliceAccess`, `CaptureAccess`, `CaptureEpoch`, `Overview::open`, `Overview::close`, `Overview::sync_previews`, `Overview::receive`, `Overview::follow`, `Overview::keeps_keyboard`, `Overview::reconcile`, `Session::follow_settings`, `Session::settle_scroll`, `Session::photograph`, `Session::set_live`, `Session::drop_photos`, `OverviewScreen::has_panel`, `OverviewScreenOS`, `Live::poll`, `reset_slice_config_epoch`, `reset_cover_config_epoch`, `update_access`, `check_access`, `receive_photos`, `receive_renewal`, `keep_cover_photos`, `refresh_configuration_trigger`, `PreflightCache`, `ShareableCache`, and `RecentPhotoCache`).
- `cover-morph`: `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover/resize.rs` and `vendor/paneru/crates/paneru-engine/src/ecs/maximize.rs` (`CoverMorph`, `Stage`, `cover_resizes`, `start_waiting_morphs`, `refresh_morph_pictures`, `apply_morph_replies`, `unveil_ready_pictures`, `lift_morphs`, `hold_frames`, and `undo_refused_maximize`).
- `swipe-settle`: `vendor/paneru/crates/paneru-engine/src/ecs.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/scroll.rs`, `vendor/paneru/crates/paneru-engine/src/events.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input/gesture.rs`, `vendor/paneru/crates/paneru-engine/src/platform/input/swipe.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/strip_cover.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/workspace.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/systems/animation.rs`, `vendor/paneru/crates/paneru-engine/src/ecs/layout.rs`, and `vendor/paneru/crates/paneru-engine/src/ecs/layout/placement.rs` (`Gestures`, `Hand`, `Owner`, `Scroll`, `ScrollClaim`, `claim_of_many`, `can_move_strip`, `Contacts`, `Role`, `Sign`, `Role::after`, `are_replaced`, `is_outnumbered`, `Lead`, `Swipe::sample`, `Swipe::activate`, `Swipe::commit`, `Swipe::go_on`, `SwipeSampleOutcome::Resumed`, `SwipeCancel`, `TouchpadLost`, `TouchpadRetouch`, `Touch`, `LatestSwipe`, `SwipeNote`, `SwipeNote::take_back`, `SwipeNote::way_back`, `SwipeNote::landed_on`, `drop_note_on_focus`, `drop_note_of_unshown_strip`, `collect_swipe_batch`, `lift_fingers`, `touch_down`, `settle_place`, `held_to_ends`, `resolve_settle_target`, `focus`, `swipe_gesture`, `swiping_timeout`, `land_unshown_strips`, `settle_strip`, `SettleEase`, `ManualStripOffset`, `CoverSwipe`, `reconcile_scroll_and_reposition`, input demux, reposition completion, and layout ordering).

## What the check does not cover

- `FocusLifecycle.tla` bounds the world to 3 windows across 2 apps and `MaxVisits = 4`.
- `WindowWriter.tla` uses a 3-frame domain (`F0`, `F1`, `F2`), a single-slot pending write queue, and a single-frame abstraction: a partly applied write leaves the OS frame `partial`, without saying which part the app applied.
- `CaptureAccess.tla` checks each independent caller (`slice`, `cover`, `overview`) as a disjoint union sharing `configOn`, `preflight`, and `ConfigReload`, abstracts queued slice captures to a small bounded count, tracks one in-flight capture per caller at a time, models shown and `beside` overview panels as one shown slot and one `beside` slot (whose panel placement may be refused while hidden), and collapses config epoch generations into current-epoch vs stale-epoch orphan flags.
  The overview background uses `NSVisualEffectView` live blur.
  The desktop bar uses window snapshots and 160 pt wallpaper captures (`capture_wallpaper`).
  Both require `session.previews` after `Overview::open` or `Overview::sync_previews`.
  Refusal, switch-off or revocation clears them while open.
  `OverviewScreenOS::hide` keeps the small wallpaper cache in memory for the next opening (cleared before `show` if reopened without previews or permission), and revoking permission while closed does not clear that unused cache until next open or engine exit.
  It does not yet model `ShareableCache` lookup coalescing across a config reload in `screen_capture.rs`, where a post-reload ask that joins an in-flight pre-reload lookup returning `Refused` could receive that refusal under the new epoch.
- `CoverMorph.tla` bounds the strip to 2 windows (`w1` resizing/maximizing plus neighbor `w2`), 3 abstract widths (`1..3`), `MaxGen = 2` async capture generations, `MaxTurns = 2` reversals, `MaxTitleEpoch = 1`, and 1 morph episode per trace.
- `SwipeSettle.tla` uses three columns, two workspaces, one continuous scroll stream and a budget of three inputs per trace.
  It checks cross-display cancellation separately from single-strip motion, window closure and scroll ownership.
  It represents contact classification and timing by outcomes and intervals.
  It omits touch coordinates, velocity arithmetic, easing curves, arbitrary batch orderings and the native focus response.
  `CancelRestoresAnchorAndFocus` includes the first frame after a focus-changing landing with animation and `window_landing` enabled.
  The model replays the supplied effect of a fresh `RepositionMarker` on an uncovered strip.
  It does not derive that marker from geometry or predict which frame macOS delivers.
  A cancel one frame later can return normally.
  An older cancel can also return focus to the newer strip and erase its undo note.
  A shortcut on the other display can clear the note even if it leaves the swiped strip alone.
  A change from three to four fingers while the hand waits after a flicker can resume the three-finger swipe and undo it on the next cancel.
  `ScrollHasOneOwnerAndBalancedEnd` includes a two-finger begin before replacement touches after a missed lift.
  The model uses a representative 80 ms delay and does not measure how often that order occurs.
  A missed lift can leave flick speed after a hold when a new hand arrives before the two-second timeout.
  `HeldFingersNeverFlick` tests that speed after `TouchpadLost` without computing the next column.
- Card drags, pill reorders, and desktop names in `Overview.tla` (PR 3b), and desktop swipes and settings in `GestureArbitration.tla` (PR 4 and 5) remain specifications.
  For everything not yet built, a pass says that the decisions fit together, not that Miri follows them.
- `VirtualDesktops.tla` has three planning worlds plus eighteen small worlds for commands, external focus, hidden closure, display focus, same-display Space focus, the focus hold, parking, detachment, the watched full-screen return, delayed return, saved positions, pending Space switch, exit, the stop for a competing manager, single-desktop and mixed display unplug/replug (`singleDisplays`), symmetric clamshell handoffs and offline starts (`clamshell`), offline start with a late app on a one-desktop away display (`lateAway`), and deferred full-screen return (`deferred`).
  "switch" has one display, two desktops, up to three windows, and at most one full-screen window.
  Its slow apps have two windows and no clicks or scrolling.
  "displays" has two displays with two desktops and one window each, no full-screen windows, and only crashes, not clean stops; "clamshell" adds symmetric A/B unplug, swap, replug, and clean stops with offline display changes up to 4 steps.
  "edit" has one display with up to three desktops, three windows, and two full-screen windows, instant writes, and 4 steps by the user or by accidents per trace (`MaxEdits`).
- `VirtualDesktops.tla` does not cover: bar edits while a display is gone or a switch is under way, a move to a desktop of another display, arbitrary window opens and closes beyond the hidden-close, single-desktop-away, and missed-departure cases, a full-screen window that leaves full screen while Miri is not running, pixel-width startup scroll geometry across different display widths (`review-2c-1/delta.rs` #2), and a crash of the Mac app together with the engine.
  It also leaves out a crash before Miri has saved a window for the first time, when that window is not in full screen.
  It has one scroll view per desktop, so it does not cover a remembered window out of sight on a shown desktop, which `deliver` scrolls into view at `30fc58c8`.
  It treats sleep, wake, and the lid as display changes.
  The reference uses the neighbour rule on full-screen entry and on send with follow.
  The follow regression mutant reconstructs the old nearest-column fallback.
  It covers only the default of the "Keep empty desktops" setting, which is on.
- `Overview.tla` has a single-display world (two or three desktops, three windows, one of which goes in and out of full screen, and `MaxEdits = 2` drops, additions, reorders, or names per trace) and a two-display world (two displays with independent rows, a full-screen window and floating windows on both displays, and `TwoEdits = 2` mid-session actions covering bar clicks, card and floating-card clicks, empty-desktop clicks, Return, desktop shortcuts, closing a desktop with `x`, stray app focus reports on any stop, and leaving for another app).
  A can have three desktops, or an extra full-screen stop for a new choice after close.
  The two-display world also covers logical card selection, one window creation, retry or continued waiting, timeout, late arrival and permanent refusal.
  Directed steps add a turn back, Control-Arrow after arrival and a click on a real window after a card pick.
  The columns of a desktop always have the same order there, so `VirtualDesktops.tla` checks where they arrive.
  It does not cover two requests on one display before macOS moves, where macOS skips the first or never leaves: at `30fc58c8` the skipped request stays in `Session::requested` and can hide a later Control-Arrow to that Space while the overview is open on the other display (read from the code, not replayed).
  It does not cover back-to-back Space switches across two displays, Split View, stale `missed_focus` followed by Spotlight, desktop pictures, the look of the cards, the exact order of navigation by key or VoiceOver, or how fast the overview changes.
- `GestureArbitration.tla` has a fixed bar per display, whole and half desktop widths, two strip positions, and at most one display that slides while animation is on.
  Its `strip4` world checks the four-finger strip configuration (`[swipe.gesture].fingers_count = 4`, desktop swipe off: four move the strip, three and five never do), while `swipes` checks the three-finger strip with four-finger desktop swipes from decision D2.
  A still thumb arriving before a missing finger returns can make that finger count as one too many.
  With an extra contact on return, the deciding movement waits for a later report and can be lost at lift.
  After a pause longer than 40 ms without reports, the trackpad can lose all three fingers as a fourth lands, leaving no strip owner to cancel.
  These are final input sequences in the model.
  It represents the order of reports and the effect on position without calculating contact identities, physical distances or the time between frames.
  It does not check that a four-finger swipe slides on from where the fingers let go: a build that jumps to the new desktop at the lift passes, so the live test of PR 4 must show that slide.
  It does not cover physical travel distances and speeds in mm (such as `ARM_DISTANCE_MM`, `MIN_FINGER_ARM_MM`, `ALONG_RATIO`, `UNDO_RATIO`, and palm-drift thresholds), exact wall-clock durations (such as 40 ms `RETOUCH_WINDOW`, 60 ms `RECENT_MOTION_WINDOW` and 120 ms `SCROLL_BEGINS_WITHIN`), vertical swipes, the direction setting, slide speed and easing, or what macOS does with a swipe while its own four-finger gesture is still on.
- A pass covers these models, not the Rust implementation directly.
  Keep each model in step with `vendor/paneru/`, or the pass means nothing.
