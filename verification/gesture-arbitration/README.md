# How the trackpad chooses a swipe

[GestureArbitration.tla](GestureArbitration.tla) compares the user's hand with the reported contacts and the resulting strip position.
The strip paths below refer to Paneru `3c8d1387` in [engine PR #315](https://github.com/samanyudas/paneru/pull/315).
Paths start at `crates/paneru-engine/src/`.
The [skill](../../.claude/skills/verify-paneru-invariants/SKILL.md) owns decisions D1 to D16.

## From reports to actions

| Actions | Engine or environment |
| --- | --- |
| `Init`, `HandDown`, `PointerMoves`, `FocusMoves` | The environment supplies settings, fingers, pointer and focus to `platform/input/gesture.rs:65-79,194-210`, which separates a replacement hand by identity and drops old roles through `platform/input/swipe.rs:325-346`. |
| `Report` | `platform/input.rs:945-969,1055-1087` matches identities for `platform/input/swipe.rs:49-76,349-424`, which handles touches, leaves, resting flags and distances while ignoring empty phases. |
| `Report` with strip fingers | `Swipe::sample`, `arm`, `commit` and `go_on` at `swipe.rs:654-792` classify movement for `gesture.rs:254-317`, which emits Down and movement, movement alone, or Retouch for the pointer target in `ecs/scroll.rs:1077-1104,1180-1239`. |
| `Report` with extra fingers | `swipe.rs:478-504,680-687` counts contacts that went along so that `gesture.rs:244-249,264-266,293-296` cancels a strip owner once and blocks the tail. |
| `PalmTurnsResting`, `DriftingPalm`, `FingerRestsOneFrame` | `Role::after`, `Contacts::follow`, `land`, `Lead::check` and `go_on` at `swipe.rs:169-180,349-397,431-443,584-616,769-777` distinguish a resting contact from a committed finger without necessarily changing the route. |
| `Flicker`, `HandUp`, `SwipeEnds` | `gesture.rs:185-218,289-292` and `swipe.rs:662-701` handle loss, lift and return for `scroll.rs:1026-1048,1242-1290,1930-2032`, including `TouchpadLost` on a replacement hand, timeout and landing. |
| `MacSendsScroll` | `gesture.rs:349-409` and `input.rs:741-745,831` pass `NotMiri` to macOS or swallow `Nobody` without moving the strip. |
| `TurnOn`, `TurnOff`, `MacSettingChanges`, `CheckTheClash` | Future desktop settings and the macOS preference. |
| `Shortcut`, `SlideTo`, `Dragged`, `SlideMoves`, desktop branches of `Report`, `HandDown` and `SwipeEnds` | Future desktop routing, slide direction, resistance and completion. |
| `Outside`, `AllGoesCalm`, `Progress`, `Next`, `Spec` | The test environment stops sending input and lets pending work finish. |

## What counts as movement

On a three-finger strip, a fourth contact can stay still while the three fingers move.
The same distinction applies to a fifth contact on a four-finger strip.
A nonzero `Report` counts the contacts that move together.
A zero report can include the undecided contact.
A flicker followed by that zero report keeps the original pull.
The mutant `stationary_extra_cancels_after_flicker` discards it and breaks `ThreeFingersMoveTheStrip` when the hand lifts.

The model treats the strip's return as one routing decision.
[SwipeSettle](../swipe-settle/README.md) checks the delay, the landing and the return to the original position.
A pass here cannot establish that the return animation finishes.
The model does not generate identities, distances, or partial movement below the recognition thresholds.

At this revision, `Contacts::follow` also sends `StayedBehind` to a new contact already present when a finger left (`swipe.rs:382-387`).
On a matching count after a flicker, `Swipe::activate` sends `WentAlong` to every contact in the hand before movement confirms it (`swipe.rs:691-709`).
The model assumes movement decides membership and cannot detect this early promotion.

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
