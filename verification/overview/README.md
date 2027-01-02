# The window overview and its desktop bar

[Overview.tla](Overview.tla) checks the [desktop decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
The action map records the implementation before the next keyboard change.
The four failure sequences below come from the review tests at `95155ec4`.
Comparison with the replacement engine is pending.
Rust paths start at `crates/paneru-engine/src/`.
The evidence is source and TLC traces, without running the engine or macOS.

## What the check means

The reference (`Mutant = "none"`) checks 9 rules across 499,856 distinct states.
The runner also requires 39 regression mutants and 3 isolated known gaps to fail their named rules.
A green run includes those counterexamples.
No rule has an exception for a gap.

The single-display world includes a lost Space request, full-screen entry and exit and the planned 3b edits.
The two-display world permits either initial keyboard display, two intermediate actions and a final choice.
Only A changes native Spaces.
An incoming row can already supply the highlighted card while the outgoing cards are still drawn.
A pointer click on those old cards has no effect.

- **Before** `YouAreWhereYouWentTo` checked both stops and the keyboard display after settling.
  Only then did it compare the open overview's display and selection to the user's display and remembered focus.
- **After** it keeps those settled stop and display checks.
  At every open two-display step, the logical stops, keyboard destination and `Place` display and highlight must match the user's choices.
  A switch that still takes the keyboard owns the destination until arrival.
  Otherwise the markers own it.
  The expected highlight starts at the remembered focus and can change by user input before the Space arrives.
  Creating a window on the chosen stop selects it and updates that stop's remembered focus.
  Creating one elsewhere leaves the current choice alone.
  A focus report for an existing window still has no effect.
- **Before** `KeyboardIsOnYourWindow` checked the settled display and physical keyboard window after close.
- **After** it also checks the engine's focused window and requires agreement as soon as the wait for A expires after the user chose B.
  Escape returns to the remembered window on the chosen stop.
  Return commits the highlight, even during a switch.
  The expected choice comes from the user state, independently of the stored pick.

## Previous action map at 95155ec4

The input and session functions are in `ecs/overview.rs`.
The desktop and switch functions are in `ecs/workspace/desktops.rs` and `ecs/workspace/space_switch.rs`.

| Model steps | Engine functions |
| --- | --- |
| `OpenOverview`, `TwoOpen` | `drive`, `Overview::open`, `Desk::contents`, `Desk::beside`, `Desk::selected_in`, `bar::read_stops` and `OverviewScreenOS::show`. |
| `ClickPill`, `TwoClickPill` | `Bar::hit` or a spoken stop supplies a `StopId`. `go_to_another_stop`, `go_to` and `stop_of` dispatch to `Desktops::show` or `take_keyboard`. `Overview::sync_place` sets the session's place. |
| `SwipeTo`, `TwoShortcut` | `OverviewTap::swiped` uses the pointer row. `go_to_another_stop` reads `Overview::at` for shortcuts and calls `change_desktops_of` and `Desktops::change`. |
| `TwoSelect` | `Overview::take` handles Step, Select and Pan. `Session::select` and `settle_scroll` use `Session::go_to`, which queues `seat_stop` on a stop change. `claim_stop` updates markers or the pending request. |
| `ClickCard`, `ClickOldCardDuringWait`, `TwoClickCard`, `TwoPick` | `Overview::take` rejects pointer hits on `shows_old_cards_at`. Return reads `session.at.window`. `Rows::row_of` handles floats too. `hand_over` with a pick claims the stop and focuses by ID or records `Pending.picked`. |
| `TwoClickEmpty` | `Overview::take` uses `row_at` and `Session::go_to`, then closes at that place. |
| `CloseOverview`, `TwoClose` | `drive`, `Overview::close_at_place`, `leave`, `hand_over` without a pick, `claim_stop`, `keep_focus_in_stop` or `focus_of`, and `focus_or_nothing`. |
| `AddDesktop`, `TwoCloseDesktop` | `add_desktop_to` and `Desktops::add` append without switching for the plus button. The add shortcut also shows the new desktop. `close_desktop`, `Desktops::close`, `show_heir` and `forget` transfer the windows and remove the old stop. |
| `EnterFullScreen`, `ExitFullScreen` | `recognize_fullscreen_spaces`, `row::keep_rows`, `workspace_destroyed_handler`, `restore_exited_fullscreen` and `full_screen::follow_visits`. |
| `SpaceRequestIsLost`, `AskAgain`, `SpaceSwitchGivesUp` | `SpaceSwitch::begin` requests a Space. If macOS does not deliver it, `finish_space_switch` retries or calls `keep_shown`. |
| `TwoAskAgain`, `TwoTimeout`, `TwoNeverArrives` | `finish_space_switch` can call `ask` again, then stop waiting. The model separates the focus effect of that request, the deadline and the absence of an answer. |
| `TwoNewWindow` | The review uses `SpawnWindowTrigger` and a focus report for a newly created window. The model adds a card and checks the choice separately from `TwoAppReport`. |
| `SpaceArrives`, `TwoSpaceArrives` | `finish_space_switch` and `show_target` honor `takes_keyboard` and `picked`. A yielded switch completes through `show_beside_the_keyboard`. |
| `PanelFollows`, `FreshPills`, `FreshCards`, `Redraw` | `Overview::follow`, `reconcile`, `Session::replace`, `show` and `OverviewScreenOS::show` refresh the rows and panels. `Desk::waits_for_macos` keeps the outgoing cards. |
| `MacMovesTheKeyboard`, `TwoAppReport` | `apply_window_focus` and `display_change_handler` ignore unrelated reports while open. `FocusHold::accepts` recognizes a requested focus. `Overview::missed_focus` records the need to restore focus. |
| `TwoUserSwitchesApp`, `TwoAppStealsKeyboard` | `KeyPanel::resign_key`, `Overview::keeps_keyboard`, `Left::ForAnotherApp` and `follow_macos`. |
| `AllGoesCalm`, `Finish`, `TwoFinish` | A model assumption stops further user input and gives the engine time to complete pending work, including `show_active_workspace` and focus delivery. These steps combine ticks. |
| `PickUp`, `DropOn`, `LetGo`, `DragPill`, `StartName`, `KeepName` | Planned for 3b. |

## Four directed checks

The reference passes each sequence.
Changing one branch at a time gives the following counterexamples.
The first and fourth also fail the open-place rule before the overview closes.

1. **Return after arrival** (`pending_pill_skips_sync`).
   Open with A in full screen and B focused.
   Click A's desktop, then B's visible desktop pill before A arrives.
   B still has both markers.
   If that suppresses the selection update, the highlight stays on A.
   Let A arrive and press Return.
   The keyboard goes to A instead of B.
2. **Second request** (`retry_steals_keyboard`).
   Ask for A's full-screen window and pick B's card while A slides.
   The keyboard reaches B.
   Asking macOS again after one second can focus the full-screen window on A.
   Counting the first handoff as final leaves the keyboard there after arrival.
3. **Desktop arrives after timeout** (`late_desktop_after_timeout_loses_keyboard`).
   Leave full screen on A and click B's card before arrival.
   Wait three seconds, then let A's desktop appear.
   The engine still names B but macOS has no front window if Miri fails to restore the choice.
4. **Window opens before Escape** (`new_window_is_ignored`).
   Open the overview, let an app create a window on the selected desktop and press Escape.
   Treating creation like an unsolicited report restores the previous window.
   The model exercises this on one row with the other display idle.

`new_window_elsewhere_steals_selection` separately checks creation on another display or a hidden desktop.
`timeout_forgets_handoff` checks that the user need not wait for a late answer to get the keyboard back.

## Isolated limits

- `other_space_never_arrives` ends the two-display wait with no response.
  TLC separately verifies `KeyboardIsOnYourWindow` for that schedule.
  B gets the keyboard but `TheOverviewCatchesUp` fails because A never shows the requested stop.
  The model keeps the user's destination intact.
- `space_switch_gives_up` replays a request that macOS does not honor.
  `finish_space_switch` retries after one second and keeps the shown Space after three seconds, breaking eventual arrival.
- `app_steals_keyboard` replays an app activating without a user request.
  Outside the 800 ms turn interval with no pending switch, losing the key panel for 250 ms closes the overview.
  AppKit gives the same signal for an intentional app switch.

## Regression traces

The model keeps the earlier regressions from the `b38d28c2` review.

- `in_view_pill_keeps_old_selection` leaves the selection on A when a click moves the markers to B.
  Return picks A again.
  The engine now synchronizes the place when markers move.
- `stray_focus_on_any_stop_steals_keyboard` accepts an unsolicited report for a different window on the same desktop.
  Escape then focuses that window.
  The engine now filters these reports while open.
- `floating_card_on_other_display_loses_keyboard` leaves the markers on A after clicking a floating card on B.
  The engine now uses the card's row to hand over the keyboard.
- `late_space_reclaims_card` starts with B active, requests A and clicks B's card.
  Without a yield, A takes the keyboard on arrival even though B owned the markers all along.
- `return_forgets_pending_pick` selects a different card on the destination desktop and presses Return before arrival.
  Dropping the pick restores the old focus.
- `pending_selection_ignored` changes the user's highlight during a switch but leaves the session selection behind.
  It exercises the open-place check before settlement.

## Limits of the traces

- `Session::replace` can transfer the place when both the native Space and stop on another display change, including an automatic full-screen exit.
  It can also replace a vanished card.
  A bare focus report cannot do this.
- The model permits one new ordinary window per trace.
  During a switch on A, the new window can open on B.
  A switch either reaches its destination or times out, without an intervening third native Space.
- Only one `SpaceSwitch` can be pending.
  A second cross-display request can replace the first.
  A third action closing A's pending desktop after selecting B can also reach `show_heir` while A is still a target.
- After a missed focus report, opening Spotlight can run `follow_macos` on a hidden window.
  Split View has no row and removing the only row closes the overview.
  `unseats` also closes it for Mission Control, display changes, wake or unlock.
- The model checks the selected card, without modeling hit geometry, key navigation order, animation timing or VoiceOver announcements.
  VoiceOver can offer Close even where the button does not fit.
  An unplugged display's wallpaper can remain cached until the next opening.

## Capture access

Both bar windows and wallpapers use `session.previews` after `Overview::open` or `sync_previews`.
`Session::photograph` calls `photograph_bars`, and `Overview::follow` calls `photograph_wallpapers`.
A refusal received by `Overview::receive` or `receive_wallpaper` calls `drop_photos` and `OverviewScreenOS::clear_photos` for cards, bars and wallpaper layers.
`hide` retains small wallpapers while closed.
Opening without access clears them before drawing.
The two existing findings remain.
`Live::poll` can drop a refusal without notifying the overview, which has no cross-session refusal latch.
`follow_settings` can reuse a generation across reloads, including for wallpaper replies.
