# Swipe cancellation and landing

[SwipeSettle.tla](SwipeSettle.tla) follows the continuous swipe path in [Paneru PR #315](https://github.com/samanyudas/paneru/pull/315) at `32b76196`.
Paths start at `crates/paneru-engine/src/`.
For the [virtual desktop review](../virtual-desktops/README.md) at `d78d8447`, the table below retains the original PR 2a line numbers, except the explicit 2b-1 row.
The [routing model](../gesture-arbitration/README.md) checks how many fingers moved.

## From input to actions

| Actions | Engine branch |
| --- | --- |
| `Init`, `InputBeginArming`, `InputRejectArming`, `InputEndRejected` | `platform/input/gesture.rs:151-218,254-300` and `platform/input/swipe.rs:619-701,712-747` start, wait, reject and rearm, assigning `TooMany` only on outnumbering. |
| `InputCommitGesture`, `StartSwipe`, `ContinueMovement` | `swipe.rs:749-792` and `gesture.rs:273-288` send Down only on a new commit and route movement through `events.rs:401-416` and `ecs/systems.rs:939-947`, which also route modifier wheel ticks from `platform/input.rs:831,867-940`. |
| `StartSwipe`, `InputCommitGesture`, `TwoStripSwipe` | `ecs/scroll.rs:896-1023,1077-1171,1184-1243` choose a strip, catch its previous target, clear a stale manual offset, save a note and apply the delta unless a fresh manual placement wins, leaving the other strip free to finish. |
| `SameBatchCommitAndCancel`, `TwoStripNoMoveTouchDown` | `scroll.rs:836-885,1060-1076` clears the note on Down or wheel input, while cancel discards pending movement and keeps a previously taken note. |
| `TapReset`, `ConfigReload` | `input.rs:405-410,724-734,945-953` and `gesture.rs:175-184,228-240` reset a disabled tap or finish a swipe incompatible with the next settings. |
| `ReloadDuringRetouch` | `gesture.rs:174-184` and `swipe.rs:644-651,749-761` can resume an interrupted swipe after a change in the configured count. |
| `TwoStripPark` (2b-1) | At `d78d8447`, `ecs/workspace.rs:1366-1432` saves the destination of a swipe, reposition or slide and removes scrolling, reposition and manual offset. In `ecs/scroll.rs:779-785,1348-1358,1463-1476`, a deselection discards the matching note and both native and virtual departures use `headed_for`. |
| `TwoStripShortcut` | `scroll.rs:417-437` clears the shared note on a command even if the command acts on another display. |
| `ScrollBegin`, `ScrollEnd`, `ScrollMomentumEnd` | `gesture.rs:349-409` assigns claims, upgrades a stream, preserves an app's end and handles momentum for continuous input in `input.rs:741-745,831,847-853`. |
| `LiftFingers`, `DroppedLiftNewHand`, `TwoStripLift` | `gesture.rs:194-209,235-240,289-292` and `scroll.rs:848-855,1026-1048` distinguish a reported lift from a replacement hand, for which `TouchpadLost` supplies zero as the lift time. |
| `ReturnWithExtra`, `WaitPastWindow`, `ChangeAfterWindow`, `ExpireRetouch`, `TwoStripEndHand` | `swipe.rs:662-701` resets recognition travel on an early extra return and clears `ended` on a late membership change, while replacement resets the hand in `gesture.rs:194-203`. |
| `RetouchContinue`, `ContinueMovement` | `swipe.rs:691-709,749-792`, `gesture.rs:273-288` and `scroll.rs:844-847,987-996,1078-1084,1119-1171` resume on the same axis and reuse the note after landing, sending the accumulated delta on the next movement. |
| `SwipeCancel`, `TwoStripCancel` | `gesture.rs:244-249,293-296,329-340` transfers ownership to too many fingers or the overview, then `scroll.rs:665-738,856-864,1068-1075` lifts first and applies `take_back` if a note remains. |
| `HeldTick`, `SwipePauseToCoast`, `CoastStep` | `ecs.rs:715-723` and `scroll.rs:1246-1306,1360-1458,1787-1800,2387-2417` handle pauses, held timeout, inertia, snap and stopping. |
| `SettleStep`, `WindowClosed`, `SpaceOrWorkspaceSwitch` | `scroll.rs:758-776,1312-1358,1831-2036` and `ecs/workspace.rs:1361-1363` resolve and clamp the target, land or stop on a hidden display, and discard hidden notes, with closure shrinking the right edge. |
| `TwoStripSettle`, `TwoStripSameFrameLand`, `TwoStripFocus` | `scroll.rs:1899-1930,1992-1998,2026-2032,2302-2317` decides whether to request focus in either landing order before `drop_note_on_focus` at `742-754` consumes a matching request. |
| `KeyboardCommand`, `FinishReposition`, `AfterLandingFrame` | `scroll.rs:599-631,1113-1118,1963-1966` arbitrates fresh and old placements through the next frame, and `ecs/systems/animation.rs:214-256` completes them. |
| `LiftCoverSlide`, cover branches of start, interrupt and settle | `ecs/strip_cover.rs:2111-2178,2226-2337,2339-2533` starts, hands over, finishes or aborts a cover. |
| `MissionControlCancel` | `ecs/triggers.rs:863-871` removes scrolling while `scroll.rs:316-319,368-375` gates new input and checks hidden strips. |
| `SingleNext`, `TwoStripsNext`, `Next`, progress and fairness | TLC interleaves bounded environment inputs and engine work under weak fairness for progress. |

`TwoStripPark` collapses parking and returning before a later cancel.
It models a focus activation without a command, so the other strip keeps its note.
A desktop command still follows `TwoStripShortcut` on the other display.
`cancel_replays_parked_note` in `VirtualDesktops` checks the saved origin when cancel arrives after a return.

Elapsed time alone removes neither hand ownership nor `LatestSwipe`.
A new Down without horizontal movement clears the previous note, so cancel cannot undo an earlier strip.
On simultaneous landings, `Land` records both decisions before `FlushFocus` applies either request.
`FocusAdded` handles each focus change within the strip and consumes the landing exception once.

## Landing under resting fingers

The timeout in `scroll.rs:1261-1278` can end strip tracking while the input swipe stays active.
After the strip lands, `ContinueMovement` starts scrolling without a new Down.
`scroll.rs:1149-1157` writes a note on Down or when gesture scrolling begins without a note for that strip.
The mutant `replace_note_after_held_landing` overwrites the first anchor after landing.
Cancel then undoes only the movement since the pause, breaking `CancelRestoresAnchorAndFocus`.
The engine regression test is in `tests/suite/settling.rs:2163-2193` relative to the engine root.

## Reading a counterexample

The times below illustrate possible orderings at the named source lines.
They are not measurements.
The model checks event order and representative time intervals.
`Mutant = "none"` includes all six paths.
Each named negative run isolates one path from the other five.
`fix_all` checks a hypothetical reference that keeps the original rules.

### An older cancel focuses the newer strip

`earlier_cancel_refocuses_new_strip` breaks `CancelRestoresAnchorAndFocus`.

1. At 0 ms, focus is on A0 and a pointer-targeted swipe moves B.
   `SwipeNote::new` saves A0 when there is no earlier scroll (`scroll.rs:671-683`).
2. At 16 ms, cancel B.
   `way_back` gives B a return target and the landing focus A0 (`703-724`).
   At animation speed 14, a return from rest takes about 237 ms (`ecs/ease.rs:93-104`).
3. After lifting and waiting more than 40 ms, start a new swipe on A at 96 ms.
   Move A past the 5% step threshold and hold it (`scroll.rs:1149-1157,1770-1787`).
4. At 160 ms, focus a visible B window without moving its strip.
   A keeps its note (`742-754`).
5. Around 256 ms, B finishes its return.
   The current focus belongs to B, so `switched_away` is false (`2302-2317`).
   B requests A0 but cannot tag A's note.
   Adding focus to A0 removes A's note (`commands.rs:727-730`, `ecs.rs:1509-1517`, `scroll.rs:747-753`).
6. At 280 ms, a fourth finger moves with A's fingers.
   Cancel lifts them but finds no note (`856-863,1068-1075`).
   A lands at A1 instead of A0 (`1707-1733,1845-1851`).

This path needs neither simultaneous landings nor a cancel in the frame after A lands.
The reference suppresses an older return's request into the newer swipe's strip.

### Cancel in the first frame after landing

`cancel_in_landing_focus_frame` breaks `CancelRestoresAnchorAndFocus`.

1. At 0 ms, lift after moving from A0 toward A1 with animation and window landing enabled.
   At 16 ms, return with an extra contact and wait (`swipe.rs:662-701`).
2. In frame F, the strip lands and requests A1 (`scroll.rs:2026-2032,2309-2317`).
3. In F+1, let all four move.
   `gesture.rs:244-249,293-296` sends cancel.
   `scroll.rs:688-697,703-724` creates a return with `is_user_swiping = false`.
   A fresh landing reposition removes that return in Layout (`scroll.rs:347-354,622-626`).
   The strip stays at A1.
4. As a control, delay the cancel until F+2.
   A stale marker cannot win this arbitration (`628-630`).

The coordinator supplied the marker timing.
The model reproduces its effect on an uncovered strip, without deriving marker creation from window geometry.
The reference lets the return finish.

### Scroll arrives before the new touches

`scroll_before_replacement_touches` breaks `ScrollHasOneOwnerAndBalancedEnd`.

1. At 0 ms, a strip swipe owns the scroll and macOS omits its lift (`gesture.rs:204-216,349-357`).
2. At 80 ms, a fresh two-finger `Began` precedes its touches.
   `any_since` still sees the old fingers (`swipe.rs:316-321`).
   The 120 ms claim stays valid (`gesture.rs:32,388-408`).
   `input.rs:741-745` swallows the begin.
3. At 88 ms, replacement touches reset the hand but leave the stream's claim intact (`gesture.rs:194-203`).
   The violation is the lost new stream, even though no app saw a begin that needs an end.

The reference assigns that fresh stream to the app.
It does not prescribe how to recognize it before the touches arrive.

### A missing lift can preserve held velocity

`lost_lift_keeps_held_velocity` breaks `HeldFingersNeverFlick`.

1. At 0 ms, commit a short, fast window-landing swipe on an interior column.
   With a 16 ms frame, delta 0.06 and sensitivity 0.35, the strip moves 2.1% of a display width at about 1.31 widths per second (`scroll.rs:916-922,947-966`).
2. Hold still for 120 ms and lift without a report.
   The held timeout is two seconds (`1246-1278,1795`).
3. At 200 ms, a new hand with different identities arrives without committing a new swipe.
   `gesture.rs:194-203` emits `TouchpadLost`.
   `scroll.rs:852-855,1032-1046` uses zero for the elapsed-time test.
   The subtraction saturates to zero, so the speed survives.
4. On the next settling frame, the speed can exceed 0.25 despite movement under 5% (`1770-1791,1845-1851`).
   With an ordinary lift at 120 ms, the 50 ms idle threshold clears velocity (`ecs.rs:717-720`, `scroll.rs:1042-1046`).

The reference clears held velocity on replacement.
The model checks the velocity after lift, before the settle consumes it.
It does not calculate the physical flick distance.

### A shortcut on the other display erases the note

`unrelated_command_drops_note` breaks `CancelRestoresAnchorAndFocus` (R4).

1. At 0 ms, focus A and start moving B under the pointer (`scroll.rs:1149-1157,1209-1243`).
2. At 24 ms, run a focus shortcut on A.
   The command clears the shared note even though it does not place B (`417-437`).
3. At 48 ms, a fourth finger moves.
   Cancel lifts the fingers but cannot retrieve B's anchor (`856-864,1068-1075`).
   B can land where the swipe sent it.

The reference keeps B's note for commands that leave B alone.
An ordinary focus change on A also keeps the note in the engine (`742-754`).

### A new finger count resumes an old swipe

`reload_resumes_old_count` breaks `CancelRestoresAnchorAndFocus` (R5).

1. At 0 ms, interrupt a three-finger swipe.
   At 8 ms, return with four contacts and hold until the strip lands (`swipe.rs:662-701`).
2. After 2 seconds, change the configured count to four.
   `Swipe::fits` accepts the arming state without checking the old count (`swipe.rs:644-651`, `gesture.rs:174-184`).
3. Move the four contacts on the same axis without changing membership.
   `commit` resumes the old swipe (`swipe.rs:749-761`).
   The model combines recognition and the next movement report.
4. Add a fifth moving contact.
   Cancel returns to the original three-finger anchor instead of the position at the settings change (`gesture.rs:293-296`, `scroll.rs:665-738`).

The reference starts a new swipe at the landed position for the new count.
