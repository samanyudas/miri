# How the trackpad chooses a swipe

[GestureArbitration.tla](GestureArbitration.tla) compares the user's hand with the reported contacts and the resulting strip position.
The strip paths below refer to Paneru `32b76196` in [engine PR #315](https://github.com/samanyudas/paneru/pull/315).
Paths start at `crates/paneru-engine/src/`.
The [skill](../../.claude/skills/verify-paneru-invariants/SKILL.md) owns decisions D1 to D16.

## From reports to actions

| Actions | Engine or environment |
| --- | --- |
| `Init`, `HandDown`, `PointerMoves`, `FocusMoves` | The environment supplies settings, fingers, pointer and focus to `platform/input/gesture.rs:65-79,194-210`, which separates a replacement hand by identity and drops old roles through `platform/input/swipe.rs:325-346`. |
| `Report` | `platform/input.rs:945-969,1055-1087` matches identities for `platform/input/swipe.rs:49-76,349-424`, which handles touches, leaves, resting flags and distances while ignoring empty phases. |
| `Report` with strip fingers | `Swipe::sample`, `arm`, `commit` and `go_on` at `swipe.rs:654-792` classify movement for `gesture.rs:254-317`, which emits Down and movement, movement alone, or Retouch for the pointer target in `ecs/scroll.rs:1077-1104,1184-1243`. |
| `Report` with extra fingers | `swipe.rs:478-504,680-687` counts contacts that went along so that `gesture.rs:244-249,264-266,293-296` cancels a strip owner once and blocks the tail. |
| `PalmTurnsResting`, `DriftingPalm`, `FingerRestsOneFrame` | `Role::after`, `Contacts::follow`, `land`, `Lead::check` and `go_on` at `swipe.rs:169-180,349-397,431-443,584-616,769-777` distinguish a resting contact from a committed finger without necessarily changing the route. |
| `Flicker`, `HandUp`, `SwipeEnds` | `gesture.rs:185-218,289-292` and `swipe.rs:662-701` handle loss, lift and return for `scroll.rs:1026-1048,1246-1294,1934-2036`, including `TouchpadLost` on a replacement hand, timeout and landing. |
| `EndAfterReturn` | `swipe.rs:662-709,749-792` and `gesture.rs:273-296` decide whether the last movement cancels the strip, moves it or waits for a later frame. |
| `LossWithExtra` | `gesture.rs:194-218,235-255,293-296` checks for a replacement hand through `swipe.rs:325-338` before updating touch identities. |
| `MacSendsScroll` | `gesture.rs:349-409` and `input.rs:741-745,831` pass `NotMiri` to macOS or swallow `Nobody` without moving the strip. |
| `TurnOn`, `TurnOff`, `MacSettingChanges`, `CheckTheClash` | Future desktop settings and the macOS preference. |
| `Shortcut`, instant ordinary `SlideTo` | At `d78d8447` the command part uses `ecs/workspace/desktops.rs:126-154,202-287` to choose the focused display and stop at the ends. `platform/input.rs:1024-1035` lets desktop keys through and suppresses repeat for add and close. The model starts with a delivered shortcut. See the [ordinary Space model](../virtual-desktops/README.md). |
| Animated `SlideTo`, `Dragged`, `SlideMoves`, desktop branches of `Report`, `HandDown` and `SwipeEnds` | Future desktop routing, slide direction, resistance and completion. |
| `Outside`, `AllGoesCalm`, `Progress`, `Next`, `Spec` | The test environment stops sending input and lets pending work finish. |

## What counts as movement

On a three-finger strip, a fourth contact can stay still while the three fingers move.
The same distinction applies to a fifth contact on a four-finger strip.
A nonzero `Report` counts the contacts that move together.
A zero report can include a contact that has not moved.
A flicker followed by that zero report keeps the original pull.
The mutant `stationary_extra_cancels_after_flicker` discards it and breaks `ThreeFingersMoveTheStrip` when the hand lifts.

The model treats the strip's return as one routing decision.
[SwipeSettle](../swipe-settle/README.md) checks the delay, the landing and the return to the original position.
A pass here cannot establish that the return animation finishes.
The model does not generate identities, distances, or partial movement below the recognition thresholds.

At this revision, `Contacts::follow` also sends `StayedBehind` to a new contact already present when a finger left (`swipe.rs:382-387`).
On a matching count after a flicker, `Swipe::activate` sends `WentAlong` to every contact in the hand before movement confirms it (`swipe.rs:691-709`).
The model remembers the number of contacts on return in `returnCount`.
An ordinary `Report` represents movement that reaches the strip, including movement carried to a later frame.
`EndAfterReturn` and `LossWithExtra` combine the last reports through lift, then let `SwipeEnds` and pending slides finish.
The times below illustrate the order of reports in the source.
They are not hardware measurements.

## A thumb fills a missing finger's place

`promote_thumb_on_return` breaks `ThreeFingersMoveTheStrip` (R1).

1. At 0 ms, three fingers pull toward column 1.
   At 8 ms, one finger disappears and the swipe ends (`swipe.rs:662-668`).
2. At 16 ms, a still thumb lands beside the two remaining fingers.
   The matching count resumes the swipe and makes the thumb a finger (`691-709`).
3. At 24 ms, the missing finger returns.
   At 32 ms, the real fingers move together.
   The thumb still counts, so `is_outnumbered` counts four (`478-504,669-690`).
4. The strip owner sends cancel (`gesture.rs:244-249,293-296`).
   At rest, TLC finds column 0 instead of 1.

The reference counts only the moving fingers.
The same problem can occur after a full loss if the thumb arrives before the last finger.

## The last movement waits for a frame that never comes

`defer_first_return_delta` breaks `ThreeFingersMoveTheStrip` (R3).

1. At 0 ms, three fingers pull one model step toward column 1.
   At 8 ms the hand disappears, then the fingers and a stationary extra contact return together at 16 ms (`swipe.rs:662-701`).
2. At 24 ms the fingers move one step back on the same axis.
   `commit` emits `Resumed` and saves the movement for `go_on` (`749-792`).
   `gesture.rs:273-288` sends only `TouchpadRetouch`.
3. At 32 ms the fingers lift before another movement report (`swipe.rs:662-668`).
   TLC finds the old pull still present and the strip lands at 1 instead of 0.

The reference sends the deciding movement immediately.
TLC uses a reversal to make the lost distance visible in the two-position model.
It does not calculate how much a same-direction swipe falls short.

## The fourth contact arrives as the whole hand disappears

`lose_all_as_fourth_lands` breaks `FourFingersNeverMoveTheStrip` and the shared position check at rest in `ThreeFingersMoveTheStrip`.

1. At 0 ms, three fingers pull toward column 1, then stop sending reports.
2. At 80 ms, the trackpad loses all three in the report where a fourth contact lands.
   With no surviving finger, `are_replaced` treats it as a different hand (`swipe.rs:325-338`).
   `Gestures::step` sends `TouchpadLost` and resets ownership (`gesture.rs:194-203,235-240`).
3. At 88 ms, the missing fingers return.
   At 104 ms, all four move and then lift.
   The new hand has no strip to cancel (`gesture.rs:244-249,293-296`).
   The original pull can land at 1 (`scroll.rs:852-855,1026-1048,1770-1791,1831-1851`).

The reference preserves the original owner through this loss.
The model also checks partial loss after a matching return.
A surviving finger retains ownership because `activate` already promoted every returned contact at this revision.

## Rule comparison with main

Sam approved counting only moving fingers in `FourFingersNeverMoveTheStrip`.
The old test was `s.most = 4 => s.strip = s.uStrip /\ s.pull = 0`.
The new test is `s.most = OverFingers => s.strip = s.uStrip /\ s.pull = 0`.
`OverFingers` is four on a three-finger strip and five on a four-finger strip.
The unchanged `ThreeFingersMoveTheStrip` also checks a hand with a stationary extra contact.

The branch uses the same count in the future desktop specification.
For a four-contact report without movement, `FourFingersDrive` no longer starts the `DesktopsFollowYourFingers` check until all four move.
In that interval `OnlyFourFingersMoveTheDesktops` still restricts desktop movement, but an existing slide may continue.
The change in timing predates this review.
