# Desktops in one ordinary Space

[VirtualDesktops.tla](VirtualDesktops.tla) checks the [desktop decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
This review covers Paneru `63be4cb7` (published as [paneru#319](https://github.com/samanyudas/paneru/pull/319)) and Miri `30072266` for PR 2c-1 (desktops after a restart and a display change), building on the earlier `d78d8447` / `c67c4f2a` review.
Rust paths below start at `crates/paneru-engine/src/` and Swift paths at `Sources/`.
All 19 rules pass on `Mutant = "none"` across 238,431 distinct states, with 82 regression mutants and 11 named known-gap replays.

## What the check means

`Mutant = "none"` is the reference, including the planned actions.
It must pass every rule.
Each negative run changes one branch and checks a named rule.
The runner labels the eleven paths `known gap` and prints their traces separately from the deliberate faults.
A passing run confirms the expected counterexamples.
It cannot establish that the Rust and Swift programs pass.
All times below are possible event schedules or code limits.
The review used source and TLC, without running the app or the supplied Rust and Swift reproductions.

## Rule change in 2c-1 (1 January 2027)

When an external display is unplugged and each display has exactly one desktop, the earlier model folded the gone display's desktop as desktop 2 on the display that stayed.
On 1 January 2027 Sam approved changing that rule to Option A:

> "Reply A or keep B for one desktop on each display when you unplug one: A (recommended): its windows join the desktop you see, which is closer to what macOS does. Replying "A" also allows me to change the TLA+ rule to match. Keep B: its windows wait on desktop 2."
> "A"

This approval covers only the case where each of two displays has exactly one desktop (`SingleDesktopEach`).
Every other rule keeps its full strength.

- **One desktop on each display, cable unplug (`osMerge = "merged"`):** macOS destroys one of the two Spaces and moves its windows into the other (seen in every recorded cable unplug on Sam's Mac, `#142` and `#265`).
  The gone display's windows go to the end of the strip of the desktop in view, in their order.
  There is no second desktop, also when one of the two desktops is empty.
  When the display returns, each display has its one desktop again with its windows, order, and focus, while any window the user closed or moved meanwhile stays as the user left it.
- **One desktop on each display, software display-off (`osMerge = "kept"`):** on 28 October 2026 (`SLSConfigureDisplayEnabled`, `BuiltinSpace::Survives`), macOS kept both Spaces instead of merging them.
  This was never seen on a cable unplug.
  When macOS keeps both Spaces and one desktop is empty, `ShownSpaceCheck` (`ecs/shown_space.rs`) brings the non-empty Space into view so the display does not look empty and every open window stays on the bar with no rule exception.
  When both Spaces hold windows, the engine does not join them because a frame write cannot move windows between two Spaces of one display; this is not covered by Sam's approval, so no rule has an exception for it and it is replayed as known gap `mac_keeps_both_spaces` breaking `EveryWindowIsOnItsDesktop`.
- **Any display has two or more desktops:** nothing changes.
  Each desktop of the gone display stays its own at the end of the staying display's row, also the empty ones, and returns when the display comes back.
- **Returning display showing a full-screen window (`DeferredB`, approved by Sam on 2 January 2027):**
  > "You plug the display in, and macOS shows a full-screen window there. Its desktops then stay in the laptop's row until you leave full screen. Reply A or B: A (recommended): accept this, and write it into the rules. B: keep the rule strict, and the coder looks for another way."
  > "yes, A" (the "yes" answered another question)

  This approval covers only this case.
  When a returning display comes back showing a full-screen window, the user sees that full-screen window on the returning display while its desktops stay at the end of the other display's bar, and they return to it as soon as the user leaves full screen.
  The engine cannot move those desktops earlier because macOS Accessibility frame writes can only move a window into the Space a display is currently showing (`ecs/display_homes.rs:835-840`, `ecs/display_homes/rows.rs:391-395`), not into a hidden ordinary Space behind a native full-screen Space without pulling the user out of full screen.
- **Full-screen window with one desktop on each display (reported for Sam; no unapproved rule added):** `are_several` (`ecs/display_homes/rows.rs:103-109`) ignores `NativeFullscreenMarker` strips, so a full-screen window does not switch to the several-desktops path.
  On unplug, macOS joins ordinary windows into the single desktop while the full-screen window stays in its own full-screen Space right of the joined desktop (`ecs/workspace/row.rs`), and `ShownSpaceCheck::stranded` (`ecs/shown_space.rs:105`) leaves a full-screen Space in view.
  On replug, `DisplayHomes::settle` restores remembered ordinary columns (waiting via `Plan::Wait` and `settle_deferred` if the returning display shows full screen) and macOS moves the full-screen Space back.
  However, if the full-screen window exits full screen while its display is away, `remember` (`ecs/display_homes.rs:773`) skipped fullscreen strips so it stays on the staying display after replug.

### Invariants touched in 2c-1

Five rule definitions reference `ExpectedHome`, `ExpectedStrip`, or `ExpectedBar` to support Sam's approved single-desktop unplug rule (1 January 2027), `DeferredB` (2 January 2027), and multi-display full-screen slots.
All 14 other rules keep their exact text unchanged.

- `NoHiddenWindowShows`: replaced `s.uHome[w] = s.uDesk[x]` with `ExpectedHome(s, w) = s.uDesk[x]`.
  When `~SingleJoined(s)` (every single-display world, both displays plugged, or any display having 2+ desktops), `ExpectedHome(s, w)` equals `s.uHome[w]`, so the rule is identical everywhere outside Sam's approved case.
- `TheDesktopIsAsYouLeftIt`: replaced `s.uHome[w] = s.uSlot[x]` with `ExpectedHome(s, w) = s.uSlot[x]`.
  Identical whenever `~SingleJoined(s)`.
- `TheScreenIsRight` (inside `TheScreenBecomesRight`): replaced `s.uHome[w] = s.uDesk[x]` and `s.uHome[w] = s.uSlot[x]` with `ExpectedHome(s, w)`.
  Identical whenever `~SingleJoined(s)`.
- `EveryWindowIsOnItsDesktop`: replaced `s.home[w] = s.uHome[w]` with `s.home[w] = ExpectedHome(s, w)` and `s.strip = s.uStrip` with `s.strip = ExpectedStrip(s)`.
  Identical whenever `~SingleJoined(s)`, with no exception allowing any open window off a plugged display's bar.
- `FullScreenSlotsStayWhereYouPutThem`: replaced `\A x \in Displays : {e \in Range(s.bar[x]) : e \in Windows} = IF x = "A" THEN s.fs ELSE {} /\ s.bar[x] = ExpectedBar(s, x)` with `UNION {{e \in Range(s.bar[x]) : e \in Windows} : x \in Displays} = s.fs /\ \A x \in Displays : s.bar[x] = ExpectedBar(s, x)`.
  Equivalent on every world where full-screen windows live on A, and allows display B to own a full-screen slot in `DeferredInit`.
  `ExpectedBar(t, x)` itself changes only under `SingleJoined`, empty-one-side `osMerge = "kept"` (`ShownSpaceCheck`), and `DeferredB` (while B returned in full screen before the user leaves that window).

## Persistence, display changes, and 2c-1 code check (`63be4cb7` / Miri `30072266`)

### Action map for 2c-1

- **Save (`Save`):** `ecs/state.rs:1363-1402` (`save_soon`, 1 s quiet / 5 s max, `Names::LastSave` asks no app), `ecs/state.rs:1316-1329` (`periodic_state_save`, 5 min), and `ecs/state.rs:1404-1448` (`cleanup_on_exit`).
  `ecs.rs:344-347` gates `save_soon` on `not(Initializing)`, `not(restore::is_restoring)`, and `not(conflict_tripped)`.
  All three save paths check `env.displays_change()` (`DisplayReconcileState::is_reconciling()`), so nothing is saved during a display change, also at quit or every 5 minutes.
  `DisplayHomes::away` (`ecs/display_homes.rs:208-228`) saves folded away rows into `PaneruState.displays`.
- **Start and late apps (`Start`):** `ecs/restore.rs`, `ecs/restore/desktops.rs`, `ecs/restore/rows.rs`, and `DisplayHomes::resume` / `complete` (`ecs/display_homes.rs:230-272`).
  `restore/desktops.rs` restores saved desktops per Space (including empty ones) and keeps `SessionRestore` open for 2 minutes (`LATE_APPS`, `ecs/restore.rs:48`) for apps that had no windows at startup, calling `ask_late_app_for_focus` (`ecs/restore.rs:1314-1334`) if a late app is frontmost.
  `load_rows` (`ecs/restore/rows.rs:51-147`) places full-screen stops and calls `DisplayHomes::resume` (then `complete` on later passes).
- **Fold, unfold, and deferred full-screen return (`Unplug`, `Replug`, `SwapDisplays`, `SingleDisplayStep`, `DeferredStep`):** `ecs/display_homes/rows.rs` (`are_several`, `HomeRow::of`, `seat_rows`, `Seats::of`), `ecs/display_homes.rs` (`settle`, `settle_rows`, `settle_deferred`), `ecs/workspace.rs:581-585` (queues `settle_deferred` even on the "already active" early return), and `ecs/shown_space.rs:99-108` (`ShownSpaceCheck`).
  `HomeRow::of` excludes `stops_away` so each desktop belongs to one display home across lid-close then external-unplug handoffs (`clamshell` world).
  `seat_rows` calls `refresh_moved_strip` (`ecs/display.rs:1341-1353`) for every strip whose parent display changed, covering normal display passes, `DisplayHomes::resume`, and `settle_deferred`.
- **Yield and full-screen return fixes (`6fa51d0d`, `2d64356f`, `ebabe7ae`, `45bca23a`, `dc2689b8`):**
  `ecs/systems/exit.rs:61-100` (`ExitDesk::left_in_the_corner`) checks WindowServer frames (`ShownFrames`) so a recently-shown window keeping `Parked` is not moved on yield, matching `RivalMovesOnlyParked`.
  `manager/window_writer.rs:658-666` (`Mailbox::cancel`) and `ecs/systems/exit.rs:164,209-212` cancel queued writes before yielding and wait for any in-flight AX call within the 1 s budget without breaking `WindowWriter.tla` invariants.
  `ecs/workspace/full_screen.rs:107-155` (`window_with_the_keyboard`) asks the frontmost app for its focused window on full-screen return, and `ecs/workspace/focus_hold.rs:93-97,179-189` (`FocusHold::falls_to`) falls back to the last-used heir if a full-screen window closes during a hold.
  `ecs/restore.rs:1156-1170` marks unseen restored anchors and resumes `FocusHistory` for active restored Spaces.

### Differences found against `63be4cb7`

None of the rules were weakened to fit these differences.

1. **Per-Space `several` check on offline display change (`ecs/restore/desktops.rs:256-271`) - model / Sam's decision is right.**
   `SavedDesktops::place` sets `let several = space.numbers.len() > 1;` (checking only the current Space) instead of `self.has_several()` (checking the whole session, matching `are_several` in `ecs/display_homes/rows.rs:103`).
   - *Steps (2 displays, empty desktop on gone display):* Display A has 2 desktops (`d1` with `w1`, `d2` empty); Display B has 1 empty desktop (`d3`).
     Quit Miri, unplug B (macOS destroys B's Space), start Miri.
     `SavedDesktops::place` sees `several == false` and `goal(&windows) == None` for B and skips B, dropping `d3` (breaks `DesktopsStayUntilClosed`) and leaving B with no home in `DisplayHomes::resume`.
   - *Steps (2 displays, late app on gone display):* Display A has 2 desktops (`d1`, `d2`); Display B has 1 desktop (`d3`) holding a slow app's window.
     Quit Miri, unplug B, start Miri before the slow app opens.
     Pass 1 skips B and `DisplayHomes::resume` drops B's empty home; when the slow app opens later, `DisplayHomes::complete` has no folded home for B, so `d3` never returns to B on replug.
   - *Steps (3 displays):* Display A has 1 desktop (`w1`), Display B has 1 desktop (`w2`), Display C has 2 desktops.
     Quit Miri, unplug B (macOS moves `w2` into A's Space), start Miri.
     For B, `!several && here == 1` triggers `join_first`, joining `w2` onto A's desktop 1 even though C has 2 desktops.
2. **One-desktop-per-display replug does not restore focus on the returning display (`ecs/display_homes.rs:150-156,1095-1155`) - spec is right.**
   `RememberedStrip` stores columns and widths but not `DesktopFocus`.
   *Steps:* Each display has 1 desktop; B has `[w1, w2]` with `w2` focused.
   Unplug B (`Merge::DropsExternal`, destroying B's Space), then replug B (macOS creates a new Space with a fresh empty `DesktopFocus`).
   `apply` inserts `[w1, w2]` without restoring focus `w2`, so focusing B falls back to `w1`.
3. **Clean quit during startup grace period (`ecs.rs:348-351`, `ecs/state.rs:1404-1448`) - minor gap vs `notes-2c-1.md`.**
   `save_soon` guards on `not(restore::is_restoring)`, but `cleanup_on_exit` guards only on `Initializing` and `env.displays_change()`.
   *Steps:* Start Miri; after `finish_setup` clears `Initializing` but before all startup windows match during the ~3 s restore grace period, quit Miri cleanly.
   `cleanup_on_exit` overwrites the saved session with the partial layout.
4. **Documented known limits in `paneru#319` / ADR 0008 (not weakened in the model):**
   With 1 desktop on each display, `DisplayHomes::away` only saves folded multi-desktop homes, so restarting Miri while a display is away forgets which windows belonged to it; and if macOS destroys A's Space while Miri is off (`Merge::DropsBuiltin`), `restore/desktops.rs:254` puts the moved windows last (`[B, A]`) rather than the gone display's windows last.
   Under `display_layout_policy` `keep` and `rules`, macOS decides display ownership on replug (model covers default `restore` policy only).
   In `review-2c-1/delta.rs`, limit 1 is replayed below as `deferred_exit_space_destroyed_first`; limit 2 (unplug wide display, quit, start on wide display alone in clamshell -> startup resize around parked x scrolls second window off the edge in `ecs/layout/placement.rs:1327-1342`) depends on pixel-width arithmetic outside the model's abstract `v0`/`v1` views.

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

Seven more mutants cover the 2c-1 display-change rule, late-app offline start, and the three review faults fixed in `f84f54c4`:

- `single_unplug_keeps_desktop_2` folds a hidden desktop 2 when each display had only one desktop and macOS merged the Spaces, breaking `DesktopsStayUntilClosed`.
- `several_unplug_joins` joins the gone display's windows onto desktop 1 although one display had two desktops, breaking `DesktopsStayUntilClosed`.
- `empty_space_stays_in_view` skips `ShownSpaceCheck` when macOS keeps both Spaces on a single-desktop unplug and shows the empty one, breaking `EachDisplayShowsItsSlot`.
- `one_desktop_display_loses_its_home` models `ecs/restore/desktops.rs:256` checking per-Space `numbers.len() > 1` instead of session-wide `has_several()` on a start with display B away (one desktop, late app) while A has two desktops, dropping B's desktop and home and breaking `DesktopsStayUntilClosed`.
- `returning_display_keeps_folded_desktops` copies folded desktops of the laptop into the external display's home during a clamshell-to-laptop swap, so replugging the external display steals the laptop's desktops and breaks `DesktopsStayUntilClosed`.
- `start_skips_placing_rows` seats saved rows after an offline display change without placing moved strips on their display, breaking `TheDesktopIsAsYouLeftIt`.
- `deferred_return_never_happens` skips `settle_deferred` when the user leaves a full-screen window on a returning display, breaking `DesktopsStayUntilClosed`.

## Other counterexamples

Each replay checks the same rules as the reference.
Traces 1 and 4 break `KeyboardIsWhereTheUserIs`.
Traces 3 and 10 break `EachDisplayShowsItsSlot`, traces 2 and 5 to 8 break `StoppedMeansEverythingIsBack`, trace 9 breaks `TheScreenBecomesRight`, and trace 11 breaks `EveryWindowIsOnItsDesktop`.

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
10. `deferred_exit_space_destroyed_first` (`review-2c-1/delta.rs`, known limit in `paneru#319`)
    Display B has a full-screen window `w2` from desktop `d3`.
    Unplug B, replug B with `w2` in view (so `d3` and `d4` wait on A), and exit full screen on `w2` with `SpaceDestroyed` arriving in an earlier frame than `SpaceChanged`.
    `ecs/workspace.rs:805-822,872-877` runs `restore_exited_fullscreen` before queued `DisplayHomes::settle_deferred`, activating `d3` while it is still on A's Space and disturbing A's shown desktop.
    Breaks `EachDisplayShowsItsSlot`.
11. `mac_keeps_both_spaces` (software display-off, never seen on a cable unplug)
    Each display has one desktop and both hold windows.
    When software disables a display (`SLSConfigureDisplayEnabled`, 28 October 2026) and macOS keeps both Spaces instead of merging them, a frame write cannot move windows between two Spaces of one display, so the unshown Space's windows stay out of view until replug.
    Breaks `EveryWindowIsOnItsDesktop`.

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
Eighteen small additional worlds separate command, external activation, hidden closure, display focus, same-display Space focus, focus hold, parking, detached windows, the watched full-screen return, delayed return, saved positions, pending Space switch, exit schedules, the bounded stop for a competing manager, single-desktop and mixed unplug/replug (`singleDisplays`), symmetric clamshell handoffs and offline starts (`clamshell`), offline start with a late app on a one-desktop away display (`lateAway`), and deferred full-screen return (`deferred`).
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

`Save`, `Start`, `Unplug`, `Replug`, `SwapDisplays`, `SingleDisplayStep`, and `DeferredStep` now check 2c-1 (`63be4cb7` / Miri `30072266`), with the three differences above reported for follow-up.
The overview starts in 3a, with `DragSlot` and naming in 3b.
`ClockTicks`, `LiftShield`, slides and desktop swipes need 4.
Settings still need 5.
