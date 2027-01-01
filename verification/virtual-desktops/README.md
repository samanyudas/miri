# Desktops in one ordinary Space

[VirtualDesktops.tla](VirtualDesktops.tla) checks the [desktop decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
This review covers Paneru `fc0867ce` and `d78d8447` with Miri `c67c4f2a`.
Rust paths below start at `crates/paneru-engine/src/` and Swift paths at `Sources/`.
The pair adds states and steps for full-screen windows and the stop for another window manager.
All 19 rule texts remain unchanged.
The regression mutants preserve the old failures separately from nine counterexamples.

## What the check means

`Mutant = "none"` is the reference, including the planned actions.
It must pass every rule.
Each negative run changes one branch and checks a named rule.
The runner labels the nine paths `known gap` and prints their traces separately from the deliberate faults.
A passing run confirms the expected counterexamples.
It cannot establish that the Rust and Swift programs pass.
All times below are possible event schedules or code limits.
The review used source and TLC, without running the app or the supplied Rust and Swift reproductions.

## Rule changes in 2b-1

All 13 original rules remain.
Two of them have stronger conclusions.

- `TheScreenBecomesRight` previously required `w \in Seen(x)` for a window on the selected desktop after calm.
  It now requires `w \in Seen(x) /\ s.at[w] = s.uView[s.uSlot[x]]`.
  A slow return at the wrong scroll position fails even when the window is visible.
- `StoppedMeansEverythingIsBack` previously checked the tiled set and the shield.
  All previous clauses remain, with `s.world = "release" => s.at["w1"] \in OnScreen /\ s.mon["w1"] = "A"` added.
  Minimizing w1 removes it from the tiled set but cannot remove the obligation to return it.

Five new rules check states that the original ones could miss.

- `EachDesktopKeepsItsFocus` compares the strip's saved choice with the user's choice before the return in the send, external activation and hidden-close cases.
- `CommandsFollowTheKeyboard` compares the command target with the expected keyboard window on a display change and after a same-display Space return.
- `ParkedUntilSeen` requires a window still in the corner to retain its mark across the last close, floating and minimization.
- `OnScreenQueryExcludesHidden` excludes hidden tiles before a pending move lands.
- `FloatingWindowComesBack` requires the detached float to return to its display once the app cooperates.

## When another window manager starts

On 1 January 2027 Sam answered "A" to allowing Miri about one second to return parked windows and stop when another window manager starts.
The supervisor shows the notice and cancels pending restarts.
With no Accessibility trust or no sign of a parked window the supervisor kills the engine immediately.
Otherwise it sends one request to return only parked windows.
`Miri/WindowRestorer.swift:41-55` and `MiriCore/WindowRecovery.swift:43-61` sample WindowServer frames without asking the apps.
A bottom sliver, a narrow side sliver with a display below, or an unavailable list can allow the wait.
That estimate can include a visible desktop's window.
The engine selects by the park mark independently.
`MiriCore/Engine.swift:163-202` starts the one-second timer after this check and the request, keeping any earlier deadline.
At the deadline the supervisor kills the engine even if an app has not answered.
It skips general recovery at exit and clears the flag that would request recovery later.
This stop cannot restart the engine.

The reference assumes an answer within that bound only for this stop.
`RivalInit` starts with w1 and w3 parked on display B and w2 visible on A.
`BeginRival` uses `AskAllBack` with the parked set.
`AppAnswers` can return either window first.
`StoppedMeansEverythingIsBack` still requires both windows back on B when the engine stops.
`RivalMovesOnlyParked` checks that w2 stays at its original position on A and receives no move request, even before stopping.
`rival_moves_every_window` sends a request to w2 and breaks that rule.
`RivalDeadline` replays one app answering and another outlasting the deadline.
This case breaks the unchanged stopped-state rule.

`Miri/AppModel.swift:794-846,860-884` detects the competitor and requests the stop.
`MiriCore/AppLifecyclePolicy.swift:129-135` gates the wait on trust.
`MiriCore/EngineProcess.swift:173-180` sends SIGUSR1.
Paneru registers the signal in `src/main.rs` and `parent_watch.rs:42-61` delivers one `Event::Yield`.
`ecs/systems.rs:1213` and `ecs/conflict.rs:103-109` select exit 78.
`ecs/systems/exit.rs:81-185,231-325` limits this cleanup to parked windows.
`rival_skips_cleanup` restores the former immediate kill with parked windows and must break `StoppedMeansEverythingIsBack`.
The old killed-engine path with Swift recovery remains in `BeginExit` as `interrupted`.
The approved stop has its own path and never calls `SwiftLook`.

## Ordinary Space action map

Each entry maps a model action to the code and its branches.
A rejected operation leaves the modeled state unchanged.
A column represents one window or a tab group moved as a unit.
A view represents the strip origin needed to expose a particular set of columns.
The model compares the user's choice (`uSlot`, `uFocus`, `uView`, `uStrip`) with selection, saved focus, actual frame and membership separately.

### Selection and membership

- `Base`, `Slot`, `DisplayOf`, `WindowsOn`
  `ecs/workspace.rs:1230-1249,1310-1329,1626ff` distinguishes one active workspace from the selected strip of each native Space.
  Duplicate entities for the same Space and index coalesce.
  `ecs/display.rs:1164-1235` compacts indices without changing desktop order.
- `Outside`, `SwitchTo`, `UserGoes`
  `argv.rs:134-157,287-300` and `commands.rs:377-381` in `crates/paneru-types/src/types/` define direction, number, Follow and Stay.
  `ecs/systems.rs:1012-1030,1208-1235` isolates commands in the batch.
  `ecs/workspace/row.rs:53-128` keeps the row on each display and inserts a new full-screen stop to the right of its home or the first desktop if unknown.
  Split View is outside this row.
  `ecs/workspace/desktops.rs:113-154,202-287` follows the row without wraparound and counts only desktops for numbered commands.
  Missing or unchanged targets leave selection alone.
- `AddDesktop(TRUE)`, `CloseOnlyDesktop`
  `ecs/workspace/desktops.rs:288-325` appends and selects an empty desktop and refuses to remove the last.
  `AddDesktop(FALSE)` retains the selection for the future overview button.
  `reap_empty_desktops` at lines 169-187 and 362-373 is opt-in (`config.rs:817-822`, `config/schema.rs:373-376`, `ecs/workspace.rs:140-150`).
  The model checks the default, which retains empty desktops.
- `CloseDesktop`, `Heir`, `Rejoin`, `FollowOrClose`, `CloseLastExtra`
  `ecs/workspace/desktops.rs:312-410,466-484` appends columns to the left neighbour or the right one for the first desktop.
  An empty heir keeps the visible strip and its position.
  Otherwise the engine clears the old marker and shows the heir.
  Forgetting a desktop repairs previous strip references and full-screen origins and compacts the numbers.
  Only the current desktop closes by command.
- `MoveWindow`, `UserLoses`, `MiriLoses`, `Neighbour`
  `ecs/workspace/desktops.rs:411-465` requires a focused member, extracts its tab group, marks the moved windows and appends them.
  Stay uses the surviving focus or clears it on an empty strip.
  Follow activates and exposes the sent window.
  A planned card drop can also send a different column.

### Focus and position

- `PickWindow`, `ExternalFocusFirst`, `CloseHiddenWindow`, `ReturnToSource`
  `ecs/layout.rs:225-230` requires `DesktopFocus` on each strip.
  `ecs/workspace/desktops.rs:35-108` updates the order when a marker arrives or membership changes.
  It prefers the focused window, then its column by recency, columns to the left nearest first, then the right.
  An unknown choice falls back to the first column.
  The model retains the first survivor of this order for individual columns.
  An incoming focus on another strip cannot replace that survivor.
- `ShowDesktop`, `Scroll`, `ParkSwipedStrip`, `ReturnToSwipedStrip`, `CancelAfterReturn`
  `ecs/workspace.rs:1366-1434,1545-1621` saves the destination of a swipe, reposition or slide, otherwise the current origin.
  It saves the seen window and its horizontal position once, then removes motion.
  An arriving, inherited or displaced focus gets the minimum correction to bring it into view and a follow-up snap.
  An unchanged focus keeps the saved origin even if the user scrolled it away.
  `ecs/scroll.rs:427-437,779-785,1463-1476` drops the undo note on a command or deselection of its strip.
  `SwipeSettle.TwoStripPark` also tests an unrelated note.
- `FocusDisplay`, `CommandsFollowTheKeyboard`
  `commands/display.rs:458-493` changes display.
  `ecs/workspace.rs:1532-1533` clears focus on a switch to an empty strip.
- `SpaceFocusInit`, `FinishMove`, `EmptyStripTarget`, `CommandsFollowTheKeyboard`
  When an already selected empty strip with siblings becomes active, `ecs/workspace.rs:1516-1543` clears the command target if any strip contains the old window.
  A float keeps focus only if its centre is on this display and macOS lists it in the active Space (`ecs/workspace.rs:1346-1363`).
  A missing frame or failed lookup clears the marker.
  `manager.rs:688-690,1080-1126` asks for Space membership including minimized windows.
  The check assumes a previously focused float with a readable frame and a current listing.
  It does not test a simultaneous minimize or an unavailable WindowServer sample.
  The model gives the keyboard to the visible float alone and checks the marker separately because `ecs/maximize.rs:202-215` consumes it.
  The other cases cover a tile or float on another Space of this display and a listed float centred on the other display.
  Paneru's `tests/suite/desktop_focus.rs:607-672` exercises both kinds of window on another Space and the visible float.
- `InvisibleHelper`, `LostWindow`
  `ecs.rs:848-854`, `ecs/triggers/spawn.rs:769-798` and `ecs/triggers.rs:517-591` exclude a float that opened unordered and is still unordered when any strip has a nonzero index.
  The marker alone does not exclude an ordered window and a failed ordering query is not proof of invisibility.
  With one desktop the existing behavior remains.
  For a hidden successor, the engine checks whether the previous window has gone before accepting the report.
  `LostWindow` folds subsequent membership reconciliation into that step.
- `KeyFor`, `MacMovesTheKeyboard`, `ChooseWindow`, `ConfirmFocus`, `FocusAfterConfirmation`, `ExpireHold`
  `ecs/workspace/focus_hold.rs:38-155,188-232,256-274` and `ecs/triggers.rs:569-606,695-708,902-922,2389` hold focus, ask again on an unrelated known report, accept the target, its tabs or a new window, and replace a departing target.
  A click, focus command, Mission Control exit or native Space change releases or redirects the hold.
  The model groups the releases by effect.
- `FinderAnswers`
  `ecs.rs:999-1011` and `ecs/triggers.rs:182-224,254-261,288-335` treat an error other than `CannotComplete` as an answer naming no window.
  `ecs/workspace.rs:161-172` and `ecs/workspace/focus_hold.rs:234-274` release a hold with no target when that answer comes from frontmost Finder.
  The outstanding question otherwise extends the 350 ms wait to 2 s.
  The model distinguishes confirmation from timeout by event order.
- `SpaceWaitInit`, `DisplayDuringWait`, `SpaceArrives`, `EndSpaceWait`
  `ecs/workspace/space_switch.rs:68-116,133-216` and `manager/space_hop.rs:26-82` request a Space before moving windows.
  The model starts a switch between videos on A with no writes.
  `ecs/workspace/focus_hold.rs:83-150` and `ecs/display.rs:798-819` ignore focus reports and transient display activation while waiting.
  A real choice on B releases the wait for focus, so A arrives beside the keyboard (`ecs/workspace.rs:1458ff`).
  The switch ends on arrival, on a departure from the route, or after 3 s with no answer.
  The model groups the routes by outcome and omits the intermediate Spaces and the 500 ms turn-back test.
  `transient_display_takes_keyboard` and `arrival_steals_keyboard` break `KeyboardIsWhereTheUserIs`.
- `NativeInit`, `DesktopsArriveFirst`, `PickBeforeReturn`, `ExitFullScreen` (S1)
  The earlier `NativeInit` assumes the window is already listed when the desktop arrives.
  Its single return step left no opportunity to pick another window, so the keyboard rule could not expose S1.
  In `VisitInit` the desktop appears at 0, the user can click w3 on d1 or choose it on d2 at +150 ms, and w2 returns at +300 ms.
  `ecs/workspace/full_screen.rs:81-158,190-320` remembers the visit for up to one second.
  A click or another focused window while the video remains open can override the visit.
  The model records that decision independently of the user's expected choice.
  Without a newer choice the watched video gets the keyboard.
  With one, the video goes home and the chosen window stays in view.
  `late_video_takes_keyboard` ignores the choice and breaks `KeyboardIsWhereTheUserIs`.
  After a close, macOS can choose a successor itself, so only an explicit click counts there.
  The model takes choices as inputs and does not infer intent from focus notifications after a close.
  `HidesDesktops` schedules one check for strays at +80 ms without a shield.
- `PositionsInit`, `CloseEarlierVideo`, `InsertReturning` (S2)
  `ecs/triggers.rs:2665-2684` queues `close_gap` when a column disappears.
  `ecs/workspace/full_screen.rs:322-400` maintains the saved positions used on return there and in `ecs/workspace.rs:791-827`.
  The old logical strip kept a placeholder for every video and never exercised this calculation.
  Now w1 closes while w2 is also in full screen, moving w2's saved index from 1 to 0.
  `closed_video_leaves_gap` puts w2 after w3 and breaks `EveryWindowIsOnItsDesktop`, which compares column order.
  `TheDesktopIsAsYouLeftIt` checks the display and scroll position.
  The model omits tile width and the full-screen maximize guard in `ecs/focus.rs:807-823` and `ecs/maximize.rs:452-464`.
- `Layout`, `Start`
  `ecs/state.rs:438-485` uses the per-strip focus for a parked view.
  `ecs/restore.rs:897-930,1001-1007,1078-1124` restores an anchor, its offset and initial focus when matched.
  Other parked strips can start without a seen focus, including `ecs/layout_ops.rs:963-976`.
  The model's complete saved bar is still future work.

### Frame writes and recovery

- `PlannedPlace`, `Ask`, `InPlace`, `LandOnLowerDisplay`
  `ecs/layout/placement.rs:57,1726,1831-1858,2142-2159,2202-2255` leaves a 10 point corner and accommodates the 32 point bottom limit.
  With another display below, the engine tries a bottom tuck, then the right or left edge.
  If all fail, the original frame can overlap the lower display.
  `ecs/systems.rs:1659-1667,1690` accepts a small lift.
- `AppAnswers`, `AppRefuses`, `RefuseMove`, `Land`, `Busy`, `FinishMove`
  `manager/window_writer.rs:1106-1134,1330-1374,1452-1520` queues and merges writes, polls frames and drains pending work.
  A refusal can leave the previous frame.
  `Land` combines immediate answers and `FinishMove` observes completion.
  The app can finish a write after the writer exits.
- `AppMovesItsWindow`, `Stray`, `SecondLook`, `ObserveReturn`
  `ecs/systems/frame_update.rs:97-137,359-424,514-522,655-702,999` excludes hidden tiles from adoption and clash handling and allows three fast corrections per unchanged slot in a second.
  `ecs/workspace/parking.rs:22-75,88-174` marks hidden ordinary windows and checks marked windows once per second, even after the last extra strip closes.
  Motion, drag, display settling, mouse down and screen lock defer the check.
  Missing frames, inactive Spaces and minimized windows wait.
  A WindowServer frame within 40 points on each axis clears the mark only if the window belongs in view.
  Otherwise a ready AX frame outside tolerance triggers another move if no write is pending.
  `ReleaseInit` starts after marking and checks the mark separately from actual position.
- `OnScreenQueryExcludesHidden`
  `ecs/state.rs:650-657,828-842,954` masks unselected tiled windows in both query paths.
  `commands/query.rs:147-154` invalidates the query.
  A pending frame may still be visible in `Seen`.
- `Detach`, `ReturnFloatingWindow`, `ShowFormerStrip`, `DockReturn`, `StopWithMinimizedWindow`
  `ecs/layout_ops.rs:1004-1038` and `ecs/triggers.rs:1255-1290,1459-1472,1487-1587` detach the window or return it from the Dock.
  The mark survives detachment.
  In the Dock replay from seed 2410, a return to hidden d1 follows a switch to empty d2 by about 40 ms.
  `ecs/triggers.rs:1994-2043` shows the hidden desktop even if the focus report came first.
  `dock_return_during_hold` keeps d2 showing despite the Dock choice and breaks `EachDisplayShowsItsSlot`.
  `ecs/workspace/parking.rs:141-149,169-174` chooses an exit frame for a float without more than 40 points showing in each dimension.
  The model tracks the frame even outside the tiled set `Open`.
- `Stop`, `Kill`, `BeginExit`, `AskAllBack`, `EngineCheck`
  `ecs/systems/frame_update.rs:514-522` preserves writers while any marked window needs cleanup.
  `ecs/systems/exit.rs:146-160,166-219,231-325,341-367` handles trusted Stop, Quit and SIGINT, or just marked windows for conflict exit 78.
  It skips windows opened hidden, and includes marked floats and minimized windows regardless of previous strip selection.
  It uses prelaunch or fitted frames on the window's display and retries up to five times at 60 ms intervals within a second.
  An unreadable frame can drop out early.
  The final writer flush cannot guarantee that the app applied the move.
  A kill bypasses this work.
- `Rescue`, `RescueAgain`, `SwiftLook`, `PatienceEnds`, `Stopped`
  `MiriCore/Engine.swift:163-217,228-258` and `Miri/AppModel.swift:482-504,794-846` deliver the exit and gate recovery on trust and stop reason.
  `Miri/WindowRestorer.swift:6-38` captures the app list once and waits 100 ms between looks while within a one second budget.
  `Miri/AccessibilityWindows.swift:17,26-33,61-97` checks regular apps and standard windows, excluding minimized and full-screen windows, with 250 ms AX timeouts.
  `MiriCore/WindowRecovery.swift:64-134` checks half visibility and the title bar, chooses greatest display overlap or main, and fits to 90% of the visible area.
  A missing list or unreadable frame now prevents a clean look.
  The reference requires the frame back before stopping.

`platform/input.rs:1024-1035` lets shortcuts reach desktop commands and suppresses repeated add and close events.
The model starts with a delivered command and does not check key repeat, settings or CLI registration.

## Regression replays

The first eight replays reconstruct the old behavior at Paneru `aaf55907` and Miri `2919ae63`.
Line numbers in those eight replays refer to those revisions.
The current code paths appear in the map above.
The original model had no separate saved-focus check before return, no command target distinct from keyboard focus, no detached frame and no individual AX reads.
It also assumed instant responses for close and successful eventual retries.
The times describe how to exercise the fault, including waits from the supplied review tests.
An ordinary switch or a successful read is the control unless indicated.

- R1 `close_stops_retry`, `TheScreenBecomesRight`
  Park w1 by adding d2.
  At 0 close empty d2 and drop the first return.
  At +1 through +5 s `ecs/workspace/parking.rs:66-86` finds no hidden strip.
  Focus returns but the frame stays parked.
  Switching without closing retains the timer.
  One busy app suffices.
- R2 `incoming_focus_overwrites_source`, `EachDesktopKeepsItsFocus`
  Focus w1 with w2 nearer the centre.
  At 0 macOS selects w3 of the same app on d2 before parking d1.
  `ecs/triggers.rs:505-562` updates Space history.
  `ecs/workspace.rs:1316-1392` saves w2.
  After 2 s return and get w2 instead of w1.
  A desktop command parks first.
  Ordinary Command-Tab can trigger this order.
- R3 `follow_saves_centre`, `KeyboardIsWhereTheUserIs`
  At 0 send the focused column and follow.
  `ecs/workspace/desktops.rs:337-386` computes the neighbour but Follow switches.
  `ecs/workspace.rs:1316-1392` can select the centre instead.
  Return on the next command.
  Stay uses the neighbour.
  The model uses a middle column with a nearer right survivor.
  The supplied test sends the maximized last column.
- R3 `hidden_close_keeps_old_view`, `TheDesktopIsAsYouLeftIt`
  Maximize two columns, hide the strip and close the focused last window at 0.
  After 2 s return.
  `ecs/triggers.rs:822-907` and `ecs/workspace.rs:1396-1515` can restore the neighbour with the old origin, leaving it clipped.
  An app can close a window while the user is away.
- R4 `empty_display_keeps_command_target`, `CommandsFollowTheKeyboard`
  From empty A focus B, wait 2 s, focus A, wait 2 s and maximize.
  `commands/display.rs:458-493` changes display without switching strips.
  `ecs/workspace.rs:1430ff` can leave the old marker.
  `ecs/maximize.rs:202-215` acts on B despite no key window.
  This needs two displays and an empty desktop.
- R5 `float_loses_park`, `FloatingWindowComesBack`
  At 0 float a parked window by ID.
  `ecs/layout_ops.rs:1004-1028` removes strip membership.
  After 4 s `ecs/workspace/parking.rs:76-86` still has no member to move.
  This rare targeted operation can strand the window.
- R5 `minimized_exit_checks_selection`, `StoppedMeansEverythingIsBack`
  Minimize the hidden window at 0.
  After 1 s select its former strip and stop.
  `ecs/systems/exit.rs:180-190` skips it.
  Unminimize and see the corner.
  Leaving its strip hidden retains cleanup.
  An app can minimize its windows together.
- R6 `rescue_misses_frame`, `StoppedMeansEverythingIsBack`
  Crash with a parked window.
  At 0 and again after a 100 ms wait the list answers but the frame times out.
  With two 250 ms reads the rescue can finish at about 600 ms.
  `Miri/WindowRestorer.swift:19-23` discards missing frames and counts list replies.
  `MiriCore/WindowRecovery.swift:80-95` can finish early.
  A missing list keeps it trying.
  This requires only a temporarily busy app during crash recovery.

Eight more mutants check the changes since that review.

- `forget_park_on_request` breaks `ParkedUntilSeen` by clearing the mark at the request while the actual frame remains in the corner.
- `return_loses_keyboard` breaks `KeyboardIsWhereTheUserIs` by returning w2 to d1 but focusing w1 instead.
- `invisible_helper_takes_focus` breaks `CommandsFollowTheKeyboard` by making the invisible input helper a command target.
- `finder_answer_ignored` breaks `KeyboardIsWhereTheUserIs` by refusing Command-Tab after Finder has answered.
- `same_display_keeps_other_space_target` breaks `CommandsFollowTheKeyboard` on the return from a different macOS Space.
  At 0 a tiled window on Space B has the keyboard.
  Return to empty d2 on Space A of the same display.
  At the next settled frame, maximize still acts on B if the old marker survives.
  The old check used only the frame centre, so a second Space was sufficient.
  `ecs/workspace.rs:1520-1543` now drops that marker.
- `float_ignores_space` keeps the target of a float whose centre is here but whose Space is hidden.
- `float_ignores_display` keeps the target of a listed float centred on the other display.
- `empty_strip_drops_visible_float` discards the target even though macOS left the key on a float in view.
  All three float mutants break `CommandsFollowTheKeyboard`.

## Other counterexamples

Each replay checks the same rules as the reference.
Traces 1 and 4 break `KeyboardIsWhereTheUserIs`.
Trace 3 breaks `EachDisplayShowsItsSlot`, traces 2 and 5 to 8 break `StoppedMeansEverythingIsBack` and trace 9 breaks `TheScreenBecomesRight`.

1. `hold_refuses_cmd_tab` requires an unanswered hold.
   At 0 switch to empty d2.
   Finish parking, then at +100 ms use Command-Tab to choose a known window on d1 while Finder has not answered.
   `ecs/workspace/focus_hold.rs:67-155,234-274` and `ecs/triggers.rs:569-585` can refuse a choice for up to 2 s with an outstanding question.
   The user must choose again.
   A click or a confirming Finder answer releases the hold.
2. `rival_during_startup`
   After a crash, an unresponsive app defeats Swift recovery and a window remains parked.
   A request while the replacement engine starts exits through `lib.rs:69` or `ecs/systems.rs:1340` before cleanup.
   The replay starts with the leftover frames and the engine still unready.
   The next successful start can bring them back.
3. `missed_departure` follows the wrong desktop.
   At 0 w1 disappears without a close report.
   In the next frame its app reports w3 on d2, before the disappearance is reconciled on d1.
   If the ordering query does not confirm w1 is gone, `ecs/triggers.rs:534-548,585-591,620-672` can activate d2 without a user choice.
   A confirmed departure suppresses this successor report.
4. `confirmation_ends_hold` needs a second, unsolicited focus.
   Switch to d2 and land w2 and w3.
   At +15 ms w2 confirms and `ecs/triggers.rs:573-584` ends the hold.
   At +25 ms an unsolicited genuine focus change to w3 arrives before the final park at +60 ms.
   The engine accepts w3.
   Assumption T4 allows this order, but a stale notification alone is insufficient and native occurrence is unverified.
5. `park_after_last_look`
   Crash at 0 just after dispatching a park.
   `MiriCore/WindowRecovery.swift:97-134` sees a visible frame at 0 and +100 ms and finishes.
   At +150 ms the app applies the old park.
   A later restart may rescue it, but the last crash can leave it there.
   This requires a slow outstanding write at just the wrong time.
6. `rescue_runs_out_of_time`
   Crash after the park.
   Refuse each move from 0 to +1 s, then answer normally.
   `Miri/WindowRestorer.swift:15-38` checks the deadline after each attempt.
   With instant reads this permits about eleven tries 100 ms apart, fewer with slow calls.
   `MiriCore/WindowRecovery.swift:97-134` returns while the window is still parked.
   A hung app can outlast the budget.
7. `clash_exhausts_retries`
   The engine detects competing moves and exits with status 78.
   Refuse the initial hidden-window return at 0 and the five retries at +60 through +300 ms.
   `ecs/systems/exit.rs:231-325` finishes, and `MiriCore/Engine.swift:205-217` skips ordinary rescue on conflict.
   A read error or exhausted budget can end retries sooner.
   It takes both a clash and a slow or refusing app.
8. `rival_runs_out_of_time`
   At 0 the engine asks both parked apps on B to return their windows.
   One answers before the deadline.
   At about +1 s the supervisor kills the engine while the other app has still not answered.
   Its window stays in the corner until Miri starts again or another actor moves it.
9. `surrounded_display`
   Put displays below and on both sides of A.
   At 0 move a hidden window back into view.
   At +1 s and every second thereafter `ecs/workspace/parking.rs:106-166` can repeat the same request.
   `ecs/layout/placement.rs:2202-2251` has no free edge and the fallback can land on B again.
   This needs the obstructed geometry.
   `skip_side_parking` instead tests a deliberately ignored free side.

## Boundary with the other models

- `FocusLifecycle` models visit history and application hiding.
  A parked desktop does not hide its app.
  `ecs/workspace/focus_hold.rs:197-222` clears the focused marker and pending same-app choice while preserving Space history and visits.
  The per-desktop choice, including a click during motion, belongs here.
- `WindowWriter` still owns the queue, retry merging, retirement and flush.
  This model covers callers and observed application frames, without reproducing those internals.
- `SwipeSettle` now covers loss of selection and return without a command.
  `GestureArbitration` still reserves desktop swipes and settings for later work.
- `EngineLifecycle.Exited` accounts for callback delivery and the pending flag.
  The synchronous Swift callback can finish with an unseen or delayed frame.
  `CheckCompetingManager` reaches `SupStopHandsOff` through `EnforceAccessibilityRevoked`.
  `CompetingManagerStops` requires eventual stopping.
  `SupStopHandsOff` models the bounded wait or immediate kill.
  `RivalStopBounded` and `RivalGoneAtDeadline` check the deadline and the process separately.
  `RivalSkipsRecovery`, `RivalNeverRestarts` and `RivalShowsNotice` check the other promises.
  `Miri/AppModel.swift:706-717` checks every fourth one-second tick for the polling path.
  The lifecycle actions do not encode the polling interval.

## Bounds and remaining work

The three planning worlds remain.
Fourteen small additional worlds separate command, external activation, hidden closure, display focus, same-display Space focus, focus hold, parking, detached windows, the watched full-screen return, delayed return, saved positions, pending Space switch, exit schedules and the bounded stop for a competing manager.
`AllGoesCalm` ends outside interference and weak fairness requires work to continue.
A continuously misbehaving app can still flicker once per second.
The repeating steps `Stray`, `SecondLook` and `AppAnswers` model that flicker before calm.
Arbitrary window creation, tab geometry, AX scheduling, unsupported windows and missing WindowServer samples are outside the check.
The model represents geometry by outcomes and does not derive pixel positions, target display overlap or user intent from OS events.
Swift cannot generally rescue a minimized window or a window in another native Space after a crash.
For ordinary recovery `Miri/WindowRestorer.swift:10-38` records a possible miss behind a full-screen window.
`Miri/AppModel.swift:482-504` can look again when the Space changes and clears that request on conflict.
The exit traces omit this later rescue.
The one-window exit schedules assume trust, a listed standard window and a connected display.
They do not model simultaneous death of Miri and the engine.

`Save`, `Start`, `Unplug`, `Replug` and the fold and unfold of B, including its empty desktops, need 2c.
The overview starts in 3a, with `DragSlot` and naming in 3b.
`ClockTicks`, `LiftShield`, slides and desktop swipes need 4.
Settings still need 5.
