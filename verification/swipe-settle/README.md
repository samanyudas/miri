# Swipe cancellation and landing

[SwipeSettle.tla](SwipeSettle.tla) follows the continuous swipe path in [Paneru PR #315](https://github.com/samanyudas/paneru/pull/315) at `3c8d1387`.
Paths start at `crates/paneru-engine/src/`.
The [routing model](../gesture-arbitration/README.md) checks how many fingers moved.

## From input to actions

| Actions | Engine branch |
| --- | --- |
| `Init`, `InputBeginArming`, `InputRejectArming`, `InputEndRejected` | `platform/input/gesture.rs:151-218,254-300` and `platform/input/swipe.rs:619-701,712-747` start, wait, reject and rearm, assigning `TooMany` only on outnumbering. |
| `InputCommitGesture`, `StartSwipe`, `ContinueMovement` | `swipe.rs:749-792` and `gesture.rs:273-288` send Down and Swipe through `events.rs:401-416` and `ecs/systems.rs:939-947`, which also route modifier wheel ticks from `platform/input.rs:831,867-940`. |
| `StartSwipe`, `InputCommitGesture`, `TwoStripSwipe` | `ecs/scroll.rs:896-1023,1077-1167,1180-1239` choose a strip, catch its previous target, clear a stale manual offset, save a note and apply the delta unless a fresh manual placement wins, leaving the other strip free to finish. |
| `SameBatchCommitAndCancel`, `TwoStripNoMoveTouchDown` | `scroll.rs:836-885,1060-1076` clears the note on Down or wheel input, while cancel discards pending movement and keeps a previously taken note. |
| `TapReset`, `ConfigReload` | `input.rs:405-410,724-734,945-953` and `gesture.rs:175-184,228-240` reset a disabled tap or finish a swipe incompatible with the next settings. |
| `ScrollBegin`, `ScrollEnd`, `ScrollMomentumEnd` | `gesture.rs:349-409` assigns claims, upgrades a stream, preserves an app's end and handles momentum for continuous input in `input.rs:741-745,831,847-853`. |
| `LiftFingers`, `DroppedLiftNewHand`, `TwoStripLift` | `gesture.rs:194-209,235-240,289-292` and `scroll.rs:848-855,1026-1048` distinguish a reported lift from a replacement hand, for which `TouchpadLost` supplies zero as the lift time. |
| `ReturnWithExtra`, `WaitPastWindow`, `ChangeAfterWindow`, `ExpireRetouch`, `TwoStripEndHand` | `swipe.rs:662-701` resets recognition travel on an early extra return and clears `ended` on a late membership change, while replacement resets the hand in `gesture.rs:194-203`. |
| `RetouchContinue`, `ContinueMovement` | `swipe.rs:691-709,749-792`, `gesture.rs:273-288` and `scroll.rs:844-847,987-996,1078-1084,1119-1167` resume on the same axis and reuse the note after landing, sending the accumulated delta on the next movement. |
| `SwipeCancel`, `TwoStripCancel` | `gesture.rs:244-249,293-296,329-340` transfers ownership to too many fingers or the overview, then `scroll.rs:665-738,856-864,1068-1075` lifts first and applies `take_back` if a note remains. |
| `HeldTick`, `SwipePauseToCoast`, `CoastStep` | `ecs.rs:715-723` and `scroll.rs:1242-1302,1356-1454,1783-1796,2383-2413` handle pauses, held timeout, inertia, snap and stopping. |
| `SettleStep`, `WindowClosed`, `SpaceOrWorkspaceSwitch` | `scroll.rs:758-776,1308-1354,1827-2032` and `ecs/workspace.rs:1361-1363` resolve and clamp the target, land or stop on a hidden display, and discard hidden notes, with closure shrinking the right edge. |
| `TwoStripSettle`, `TwoStripSameFrameLand`, `TwoStripFocus` | `scroll.rs:1895-1926,1988-1994,2022-2028,2298-2313` decides whether to request focus in either landing order before `drop_note_on_focus` at `742-754` consumes a matching request. |
| `KeyboardCommand`, `FinishReposition`, `AfterLandingFrame` | `scroll.rs:599-631,1113-1118,1959-1962` arbitrates fresh and old placements through the next frame, and `ecs/systems/animation.rs:214-256` completes them. |
| `LiftCoverSlide`, cover branches of start, interrupt and settle | `ecs/strip_cover.rs:2111-2178,2226-2337,2339-2533` starts, hands over, finishes or aborts a cover. |
| `MissionControlCancel` | `ecs/triggers.rs:863-871` removes scrolling while `scroll.rs:316-319,368-375` gates new input and checks hidden strips. |
| `SingleNext`, `TwoStripsNext`, `Next`, progress and fairness | TLC interleaves bounded environment inputs and engine work under weak fairness for progress. |

Elapsed time alone removes neither hand ownership nor `LatestSwipe`.
A new Down without horizontal movement clears the previous note, so cancel cannot undo an earlier strip.
On simultaneous landings, `Land` records both decisions before `FlushFocus` applies either request.
`FocusAdded` handles each focus change within the strip and consumes the landing exception once.

## Reading a counterexample

The times below illustrate possible orderings at the named source lines.
They are not measurements.
The model checks event order and representative time intervals.
`Mutant = "none"` includes all four paths.
Each named negative run isolates one path from the other three.
`fix_all` checks a hypothetical reference that keeps the original rules.

### An older cancel focuses the newer strip

`earlier_cancel_refocuses_new_strip` breaks `CancelRestoresAnchorAndFocus`.

1. At 0 ms, focus is on A0 and a pointer-targeted swipe moves B.
   `SwipeNote::new` saves A0 when there is no earlier scroll (`scroll.rs:671-683`).
2. At 16 ms, cancel B.
   `way_back` gives B a return target and the landing focus A0 (`703-724`).
   At animation speed 14, a return from rest takes about 237 ms (`ecs/ease.rs:93-104`).
3. After lifting and waiting more than 40 ms, start a new swipe on A at 96 ms.
   Move A past the 5% step threshold and hold it (`scroll.rs:1149-1153,1766-1783`).
4. At 160 ms, focus a visible B window without moving its strip.
   A keeps its note (`742-754`).
5. Around 256 ms, B finishes its return.
   The current focus belongs to B, so `switched_away` is false (`2298-2313`).
   B requests A0 but cannot tag A's note.
   Adding focus to A0 removes A's note (`commands.rs:727-730`, `ecs.rs:1509-1517`, `scroll.rs:747-753`).
6. At 280 ms, a fourth finger moves with A's fingers.
   Cancel lifts them but finds no note (`856-863,1068-1075`).
   A lands at A1 instead of A0 (`1703-1729,1841-1847`).

This path needs neither simultaneous landings nor a cancel in the frame after A lands.
The reference suppresses an older return's request into the newer swipe's strip.

### Cancel in the first frame after landing

`cancel_in_landing_focus_frame` breaks `CancelRestoresAnchorAndFocus`.

1. At 0 ms, lift after moving from A0 toward A1 with animation and window landing enabled.
   At 16 ms, return with an extra contact and wait (`swipe.rs:662-701`).
2. In frame F, the strip lands and requests A1 (`scroll.rs:2022-2028,2305-2313`).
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
   The held timeout is two seconds (`1242-1274,1791`).
3. At 200 ms, a new hand with different identities arrives without committing a new swipe.
   `gesture.rs:194-203` emits `TouchpadLost`.
   `scroll.rs:852-855,1032-1046` uses zero for the elapsed-time test.
   The subtraction saturates to zero, so the speed survives.
4. On the next settling frame, the speed can exceed 0.25 despite movement under 5% (`1766-1787,1841-1847`).
   With an ordinary lift at 120 ms, the 50 ms idle threshold clears velocity (`ecs.rs:717-720`, `scroll.rs:1042-1046`).

The reference clears held velocity on replacement.
The model checks the velocity after lift, before the settle consumes it.
It does not calculate the physical flick distance.
