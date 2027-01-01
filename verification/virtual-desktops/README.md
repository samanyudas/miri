# Desktops in one ordinary Space

[VirtualDesktops.tla](VirtualDesktops.tla) checks the [desktop decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
This review covers Paneru `aaf55907` and Miri `2919ae63`.
Rust paths below start at `crates/paneru-engine/src/` and Swift paths at `Sources/`.
The first revisions have six regressions under repair.
The model keeps these separate from seven other source paths that need a decision, unusual timing or unusual hardware.

## What the check means

`Mutant = "none"` is the reference, including the planned actions.
It must pass every rule.
Each negative run changes one branch and checks a named rule.
The runner labels the seven remaining code paths `known gap` and prints their traces separately from the deliberate faults.
A passing run confirms the expected counterexamples.
It cannot establish that the Rust and Swift programs pass.
All times below are possible event schedules or code limits.
The review used source and TLC, without running the app or the supplied Rust and Swift reproductions.

## Ordinary Space action map

Read each row in either direction.
A rejected operation leaves the modeled state unchanged.
A column represents one window or a tab group moved as a unit.
A view represents the strip origin needed to expose a particular set of columns.
The model compares the user's choice (`uSlot`, `uFocus`, `uView`, `uStrip`) with selection, saved focus, actual frame and membership separately.

| Model | Source and branches |
| --- | --- |
| `Base`, `Slot`, `DisplayOf`, `WindowsOn` | `ecs/workspace.rs:1185-1199,1260-1281,1520ff` distinguishes the one active workspace from the selected strip of each native Space. Duplicate entities for the same Space and index coalesce. `ecs/display.rs:1155-1226` compacts indices. Entity identity and numbering can change without changing desktop order. |
| `Outside`, `SwitchTo`, `UserGoes` | `../paneru-types/src/types/argv.rs:134-157,287-300` and `commands.rs:377-381` there define direction, number, Follow and Stay. `ecs/systems.rs:1012-1030,1207-1233` isolates commands in the batch. `ecs/workspace/desktops.rs:60-101,145-217` orders strips on the active ordinary Space, with no wrap. Invalid, current, missing and out-of-range destinations, unsupported operations and full-screen contexts do nothing. |
| `AddDesktop(TRUE)`, `CloseOnlyDesktop` | `ecs/workspace/desktops.rs:221-241,246-252` appends and selects an empty desktop, but refuses to remove the last. `AddDesktop(FALSE)` keeps the old selection for the future overview button. `reap_empty_desktops` at lines 114-131,290-296 is opt-in (`config.rs:817-822`, `ecs/workspace.rs:135-142`). The persistence rule requires that it stay off for these desktops. |
| `CloseDesktop`, `Heir`, `Rejoin`, `FollowOrClose`, `CloseLastExtra` | `ecs/workspace/desktops.rs:246-332,391-415` appends columns to the left neighbour or the right one for the first desktop. An empty heir keeps the visible strip and its position. Forgetting a desktop repairs previous strip references and full-screen origins and compacts the numbers. Only the current desktop closes by command. A hidden bar close is future work. |
| `MoveWindow`, `UserLoses`, `MiriLoses`, `Neighbour` | `ecs/workspace/desktops.rs:34-56,337-415` extracts the group and appends it. Stay uses the left neighbour, then right, then no focus. Follow activates and exposes the sent window. The computed source neighbour can be lost in Follow (R3). |
| `ShowDesktop`, `Scroll`, `ReturnToSource`, `ParkSwipedStrip`, `ReturnToSwipedStrip`, `CancelAfterReturn` | `ecs/workspace.rs:1284-1301,1316-1515` saves the departure once, using the swipe destination, reposition or slide target, then current positions. Parking clears motion. Returning snaps to saved positions and may expose a specific incoming window. `ecs/scroll.rs:427-437,779-785,1463-1476` discards the undo note on a command or when its strip loses selection. `SwipeSettle.TwoStripPark` also tests an unrelated note on another strip. |
| `PickWindow`, `ExternalFocusFirst`, `CloseHiddenWindow`, `FocusDisplay` | `ecs/triggers.rs:505-562,591-660,822-907` handles incoming and departing focus. `ecs/workspace.rs:1316-1515` uses current focus, Space history or the nearest column when saving. `commands/display.rs:458-493` changes display and `ecs/maximize.rs:202-215` reads the focused marker. These choices can disagree with the user's saved window and command target (R2 to R4). |
| `KeyFor`, `MacMovesTheKeyboard`, `ChooseWindow`, `ConfirmFocus`, `FocusAfterConfirmation`, `ExpireHold` | `ecs/workspace/focus_hold.rs:38-40,59-122,128-185,192-209` and `ecs/triggers.rs:505-562,591-660,1521,2351` hold the requested focus, ask again on an unrelated known report, accept the target, its tabs or a new window, and replace a departing target. Clicks, focus commands, Mission Control and native Space changes release or redirect the hold. The unanswered timeout is 350 ms, extended to 2 s for pending work. The model groups releases and abstracts elapsed time by event order. |
| `PlannedPlace`, `Ask`, `InPlace`, `LandOnLowerDisplay` | `ecs/layout/placement.rs:1726,1831-1858,2142-2159,2202-2251` leaves a 10 point corner and accommodates the 32 point bottom limit. With another display below, try a bottom tuck, then the right or left edge. If all fail, the original frame can overlap the lower display. `ecs/systems.rs:1656-1664,1687` accepts a small lift. |
| `AppAnswers`, `AppRefuses`, `RefuseMove`, `Land`, `Busy`, `FinishMove` | `manager/window_writer.rs:1106-1134,1330-1374,1452-1520` queues and merges writes, polls frames and drains pending work. A refusal can leave the previous frame. `Land` combines immediate answers. `FinishMove` observes completion. The app can finish a write after the writer exits. |
| `AppMovesItsWindow`, `Stray`, `SecondLook` | `ecs/systems/frame_update.rs:97-137,359-424,516-525,659-705,1003` keeps a parked window out of adoption and clash handling and allows three fast corrections per unchanged slot in a second. `ecs/workspace/parking.rs:18-30,48-114` checks shown and hidden windows once a second only on visible Spaces with a hidden strip. It defers motion, drag, settling, lock and pending writes, checks WindowServer and polls Accessibility (AX) as needed. The model groups accepted position tolerances into `InPlace`. |
| `OnScreenQueryExcludesHidden` | `ecs/state.rs:648-655,826-840,952` masks unselected tiled windows in both query paths. `commands/query.rs:147-154` invalidates the query. A pending frame may still be visible in `Seen`. |
| `Detach`, `ReturnFloatingWindow`, `ShowFormerStrip`, `StopWithMinimizedWindow` | `ecs/layout_ops.rs:1004-1028` and `ecs/triggers.rs:1431-1444,1523-1526` remove the window from tiling. The reference tracks the frame past removal from `Open`. `ecs/systems/exit.rs:180-190` consults the former selection for minimized windows (R5). |
| `Stop`, `Kill`, `BeginExit`, `AskAllBack`, `EngineCheck` | `ecs/systems/exit.rs:148-162,168-223,235-329,345-371` handles trusted Stop, Quit and SIGINT, or only hidden strips for conflict exit 78. It excludes floats and filters hidden and minimized apps, uses prelaunch or fitted frames on the window's display and retries up to five times at 60 ms intervals within a second. An unreadable frame can drop out early. A final writer flush cannot guarantee that the app applied the move. An abrupt kill bypasses this work. |
| `Rescue`, `RescueAgain`, `SwiftLook`, `PatienceEnds`, `Stopped` | `MiriCore/Engine.swift:152-201,214-244` and `Miri/AppModel.swift:471-482,767-815` deliver the exit and gate recovery on trust and stop reason. `Miri/WindowRestorer.swift:6-31` captures the app list once and waits 100 ms between inspections while within a one second budget. `Miri/AccessibilityWindows.swift:17,26-33,61-97` checks regular apps and standard windows, excluding minimized and full-screen windows, with 250 ms AX timeouts. `MiriCore/WindowRecovery.swift:41-62,73-95` checks half visibility and a 28 point title bar, chooses greatest display overlap or main, and fits to 90% of the visible area. The reference requires the frame back before stopping. |

The types paths in the table start at `crates/paneru-types/src/types/` in the engine repository.
`platform/input.rs:1033-1040`, `MiriCore/MiriCLI.swift:397-405,1588` and `MiriCore/EngineCommand.swift:69` leave the ordinary desktop commands out of public shortcuts and CLI routing.
The traces below describe engine operations available to tests and what a person could encounter once the controls ship.
They do not establish that a user can invoke these commands in this build.

## Regressions under repair at the reviewed commits

The original model had no separate saved-focus check before return, no command target distinct from keyboard focus, no detached frame, and no individual AX reads.
It also assumed instant responses for close and successful eventual retries.
These eight mutants restore the failing branch in each case.
The times describe how to exercise the fault, including waits from the supplied review tests.
An ordinary switch or a successful read is the control unless indicated.

| Fault and broken rule | Steps and source | Exposure |
| --- | --- | --- |
| R1 `close_stops_retry`, `TheScreenBecomesRight` | Park w1 by adding d2. At 0 close empty d2 and drop the first return. At +1 through +5 s `ecs/workspace/parking.rs:66-86` finds no hidden strip. Focus returns but the frame stays parked. Switching without closing retains the timer. | One busy app suffices. |
| R2 `incoming_focus_overwrites_source`, `EachDesktopKeepsItsFocus` | Focus w1 with w2 nearer the centre. At 0 macOS selects w3 of the same app on d2 before parking d1. `ecs/triggers.rs:505-562` updates Space history. `ecs/workspace.rs:1316-1392` saves w2. After 2 s return and get w2 instead of w1. A desktop command parks first. | Ordinary Command-Tab or external activation. |
| R3 `follow_saves_centre`, `KeyboardIsWhereTheUserIs` | At 0 send the focused column and follow. `ecs/workspace/desktops.rs:337-386` computes the neighbour but Follow switches. `ecs/workspace.rs:1316-1392` can select the centre instead. Return on the next command. Stay uses the neighbour. | Ordinary follow. The model uses a middle column with a nearer right survivor. The supplied test sends the maximized last column. |
| R3 `hidden_close_keeps_old_view`, `TheDesktopIsAsYouLeftIt` | Maximize two columns, hide the strip and close the focused last window at 0. After 2 s return. `ecs/triggers.rs:822-907` and `ecs/workspace.rs:1396-1515` can restore the neighbour with the old origin, leaving it clipped. | Normal window closure while away. |
| R4 `empty_display_keeps_command_target`, `CommandsFollowTheKeyboard` | From empty A focus B, wait 2 s, focus A, wait 2 s and maximize. `commands/display.rs:458-493` changes display without switching strips. `ecs/workspace.rs:1430ff` can leave the old marker. `ecs/maximize.rs:202-215` acts on B despite no key window. | Two displays and an empty desktop. |
| R5 `float_loses_park`, `FloatingWindowComesBack` | At 0 float a parked window by ID. `ecs/layout_ops.rs:1004-1028` removes strip membership. After 4 s `ecs/workspace/parking.rs:76-86` still has no member to move. | Rare targeted operation, with a stranded window. |
| R5 `minimized_exit_checks_selection`, `StoppedMeansEverythingIsBack` | Minimize the hidden window at 0. After 1 s select its former strip and stop. `ecs/systems/exit.rs:180-190` skips it. Unminimize and see the corner. Leaving its strip hidden retains cleanup. | An app can minimize its windows together. |
| R6 `rescue_misses_frame`, `StoppedMeansEverythingIsBack` | Crash with a parked window. At 0 and again after a 100 ms wait the list answers but the frame times out. With two 250 ms reads the rescue can finish at about 600 ms. `Miri/WindowRestorer.swift:19-23` discards missing frames and counts list replies. `MiriCore/WindowRecovery.swift:80-95` can finish early. A missing list keeps it trying. | A temporarily busy app during crash recovery. |

## Other counterexamples

These seven runs retain the reference rules.
The first two break `KeyboardIsWhereTheUserIs`, the next four break `StoppedMeansEverythingIsBack` and the last breaks `TheScreenBecomesRight`.

1. `hold_refuses_cmd_tab`. At 0 switch to empty d2.
   Finish parking, then at +100 ms use Command-Tab to choose a known window on d1.
   `ecs/workspace/focus_hold.rs:59-122,192-209` and `ecs/triggers.rs:505-562` can refuse that report before 350 ms because an empty target cannot confirm.
   The user stays on d2 and must choose again.
   A mouse click releases the hold.
   A fast user can meet this once the controls exist.
2. `confirmation_ends_hold`. Switch to d2 and land w2 and w3.
   At +15 ms w2 confirms and `ecs/triggers.rs:547-555` ends the hold.
   At +25 ms an unsolicited genuine focus change to w3 arrives before the final park at +60 ms.
   The engine accepts w3.
   Assumption T4 allows this order, but a stale notification alone is insufficient and native occurrence is unverified.
3. `park_after_last_look`. Crash at 0 just after dispatching a park.
   `MiriCore/WindowRecovery.swift:80-95` sees a visible frame at 0 and +100 ms and finishes.
   At +150 ms the app applies the old park.
   A later restart may rescue it, but the last crash can leave it there.
   This requires a slow outstanding write at just the wrong time.
4. `rescue_runs_out_of_time`. Crash after the park.
   Refuse each move from 0 to +1 s, then answer normally.
   `Miri/WindowRestorer.swift:12-30` checks the deadline after each attempt.
   With instant reads this permits about eleven tries 100 ms apart, fewer with slow calls.
   `MiriCore/WindowRecovery.swift:80-95` returns while the window is still parked.
   A hung app can outlast the budget.
5. `clash_exhausts_retries`. The engine detects competing moves and exits with status 78.
   Refuse the initial hidden-window return at 0 and the five retries at +60 through +300 ms.
   `ecs/systems/exit.rs:235-329` finishes, and `MiriCore/Engine.swift:214-244` skips ordinary rescue on conflict.
   A read error or exhausted budget can end retries sooner.
   It takes both a clash and a slow or refusing app.
6. `rival_skips_cleanup`. Park a window, then launch a rival manager.
   On detection, `Miri/AppModel.swift:349-359,684-689,812` requests a stop with recovery disabled.
   `MiriCore/Engine.swift:168-170,195-200` and `MiriCore/EngineProcess.swift:173-175` kill immediately, before any return.
   This is deterministic on that path and distinct from exit 78.
   Sam must decide whether to allow a bounded return of just the parked windows before killing.
7. `surrounded_display`. Put displays below and on both sides of A.
   At 0 move a hidden window back into view.
   At +1 s and every second thereafter `ecs/workspace/parking.rs:66-114` can repeat the same request.
   `ecs/layout/placement.rs:2202-2251` has no free edge and the fallback can land on B again.
   This needs the obstructed geometry.
   `skip_side_parking` instead tests a deliberately ignored free side.

## Boundary with the other models

- `FocusLifecycle` models visit history and application hiding.
  A parked desktop does not hide its app.
  `ecs/workspace/focus_hold.rs:154-180` clears managed focus via `ecs/focus.rs:304-334` without discarding visits.
  The per-desktop choice, including a click during motion, belongs here.
- `WindowWriter` still owns the queue, retry merging, retirement and flush.
  This model covers callers and observed application frames, without reproducing those internals.
- `SwipeSettle` now covers loss of selection and return without a command.
  `GestureArbitration` still reserves desktop swipes and settings for later work.
- `EngineLifecycle.Exited` accounts for callback delivery and the pending flag.
  The synchronous Swift callback can finish with an unseen or delayed frame.
  `CheckCompetingManager` reaches `SupStopHandsOff` through `EnforceAccessibilityRevoked`.
  `CompetingManagerStops` requires eventual stopping, not the immediate kill.
  The lifecycle comment says 2 s, while `Miri/AppModel.swift:684-689` checks every fourth one-second tick for the polling path.
  The lifecycle actions do not encode the polling interval.

## Bounds and remaining work

The three planning worlds remain.
Eight small additional worlds separate command, external activation, hidden closure, display focus, focus hold, parking, detached windows and exit schedules.
`AllGoesCalm` ends outside interference and weak fairness requires work to continue.
A continuously misbehaving app can still flicker once per second.
Missing departure events, arbitrary window creation, tab geometry, AX scheduling, unsupported windows and missing WindowServer samples are outside the check.
The model represents geometry by outcomes and does not derive pixel positions, target display overlap or user intent from OS events.
Swift cannot generally rescue a minimized window or a window in another native Space after a crash.
A restarted engine may still reach it.
The one-window exit schedules assume trust, a listed standard window and a connected display.
They do not model simultaneous death of Miri and the engine.

`EnterFullScreen`, `ExitFullScreen`, `ShowFullScreen` and `SpaceArrives` need 2b-2.
`Save`, `Start`, `Unplug`, `Replug` and the fold and unfold of B, including its empty desktops, need 2c.
The overview starts in 3a, with `DragSlot` and naming in 3b.
`ClockTicks`, `LiftShield`, slides and desktop swipes need 4.
Public bindings and settings need 5.
