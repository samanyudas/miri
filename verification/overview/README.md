# The window overview and its desktop bar

[Overview.tla](Overview.tla) checks the [desktop decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
The action map compares Paneru `511e9e74` with the reference, and `30fc58c8` for the rows that it changes.
The earlier four failure sequences come from the review at `95155ec4`.
The two differences found at `511e9e74`, a completed request and a retry after a click, are fixed in `30fc58c8`.
Rust paths start at `crates/paneru-engine/src/`.
The comparison uses source, TLC traces and the reviewer's recorded mock results.
This review did not run the engine or touch the desktop.

## What the check means

The reference (`Mutant = "none"`) checks 9 rules across 524,264 distinct states.
The runner also requires 45 regression mutants and 3 isolated known gaps to fail their named rules.
A green run includes those counterexamples.
No rule has an exception for a gap.

The single-display world includes a lost Space request, full-screen entry and exit and the planned 3b edits.
The two-display world permits either initial keyboard display, two intermediate actions and a final choice.
Directed extensions cover a turn back, Control-Arrow after arrival, a third Space after close and a real window click after a card pick.
Only A changes native Spaces.
An incoming row can already supply the highlighted card while the outgoing cards are still drawn.
A pointer click on those old cards has no effect.

- **Before** `YouAreWhereYouWentTo` checked both stops and the keyboard display after settling.
  Only then did it compare the open overview's display and selection to the user's display and remembered focus.
- **After** it keeps those settled stop and display checks.
  At every open two-display step, the logical stops, keyboard destination and `Place` display and highlight must match the user's choices.
  `Place` owns the choice while open, even when the active markers have not changed.
  The latest strengthening also requires the returning desktop to be unparked at settlement.
  Previously the logical stop and keyboard could both be correct while the windows were still off screen.
  The expected highlight starts at the remembered focus and can change by user input before the Space arrives.
  Creating a window on the chosen stop selects it and updates that stop's remembered focus.
  Creating one elsewhere leaves the current choice alone.
  A focus report for an existing window still has no effect.
- **Before** `KeyboardIsOnYourWindow` checked the settled display and physical keyboard window after close.
- **After** it also checks the engine's focused window and requires agreement as soon as the wait for A expires after the user chose B.
  Escape returns to the remembered window on the chosen stop.
  Return commits the highlight, even during a switch.
  The expected choice comes from the user state, independently of the stored pick.

## Action map at 511e9e74

The short paths `overview.rs`, `desktops.rs` and `space_switch.rs` refer to `ecs/overview.rs`, `ecs/workspace/desktops.rs` and `ecs/workspace/space_switch.rs`.
While open, `two.selDisp` and `two.selected` describe `Place`.
After close, `two.awaitsA` and `two.goalWindow` describe delivery to a stop or picked window on A.
`two.disp` tracks the effective keyboard display separately from the physical keyboard `key`.
`SpaceSwitch` tracks the route, independently of the keyboard goal.

| Model steps | Engine functions |
| --- | --- |
| `OpenOverview`, `TwoOpen` | `drive` and `Overview::open` in `overview.rs:957,1051-1099` choose a visible focus or a fallback row and clear the old goal. `Desk::contents`, `beside` and `selected_in` at 540-630 use the requested stop. `ecs/overview/bar.rs:53` reads stops. |
| `ClickPill`, `TwoClickPill`, `SwipeTo`, `TwoShortcut` | `Bar::hit` at `ecs/overview/bar.rs:281`, a spoken stop, `platform/input/overview.rs:215` or a shortcut goes through `go_to_another_stop` at `overview.rs:887-954`. Shortcuts use `Overview::at`. The swipe uses the pointer row. `desktops.rs:179-243,373-416,471-491` changes the shown strip or starts a switch. `set_place` at `overview.rs:393-409` compares places directly. |
| `TwoSelect` | `Overview::take`, `Session::select`, `settle_scroll` and `go_to` at `overview.rs:1215-1277,1471-1475,1588-1616` move the highlight without moving the markers. |
| `ClickCard`, `ClickOldCardDuringWait`, `TwoClickCard`, `TwoPick`, `TwoClickEmpty` | `Overview::take` at `overview.rs:1278-1309` rejects old cards via `shows_old_cards_at` at 1579. A click uses the card or background row. Return uses the highlight. `hand_over` at `desktops.rs:801-875` passes the picked entity to the goal. |
| `CloseOverview`, `TwoClose` | `close_at_place` and `leave` at `overview.rs:1142-1214` pass the place to `hand_over` without a pick. It considers a newly opened window on that stop, an unmoved float and the desktop focus. `KeyboardGoal::give` at `space_switch.rs:57-97` waits for A or delivers B and retains B during A's slide. |
| `AddDesktop`, `TwoCloseDesktop` | `desktops.rs:179-243,493-657` adds without switching for the plus button. The shortcut also shows the new desktop. `close`, `show_heir` and `forget` move the windows and preserve the shown stop if the closed desktop was hidden. |
| `EnterFullScreen`, `ExitFullScreen` | `ecs/workspace.rs:414,760,867` recognizes Spaces and restores an exited window. `ecs/workspace/row.rs:68` keeps the rows and `ecs/workspace/full_screen.rs:210` follows visits. |
| `SpaceRequestIsLost`, `AskAgain`, `SpaceSwitchGivesUp`, `TwoAskAgain`, `TwoTimeout`, `TwoNeverArrives` | At `30fc58c8`, `SpaceSwitch::begin`, `ask` and `finish_space_switch` at `space_switch.rs:178-227,247-333` request, retry at one second and end the wait at three seconds. A full-screen ask activates and raises the window. Lines 303-315 skip the retry for a full-screen window when the overview is closed and the keyboard goal is not on that display. |
| `SpaceArrives`, `TwoSpaceArrives`, `TwoTurnBack`, `TwoChooseThirdSpace` | `space_switch.rs:229-344` waits up to 500 ms for a turn back on the original Space, shows a desktop beside the keyboard via `ecs/workspace.rs:1546-1575`, delivers the goal or follows macOS on a different route. `deliver` re-adds the marker for a parked strip. |
| `TwoNewWindow`, `TwoAppReport`, `MacMovesTheKeyboard` | `ecs/triggers/spawn.rs:688-736,941-978` assigns the strip and requests focus. `ecs/triggers.rs:574-624,661-752` calls `take_focus_report` at `overview.rs:369-391`. Only the first report of a new entity on the chosen stop updates the choice. `ecs/display.rs:808-852` filters display changes. |
| `TwoClickWindow` | At `30fc58c8`, a mouse down clears the goal in `finish_focus_choice` at `ecs/triggers.rs:793-815`. While a switch is pending and the overview is closed, `KeyboardGoal::adopt_clicked` at `space_switch.rs:103-127` makes a clicked window of the other display the goal, so arrival or timeout delivers it again after a late answer to the first request. |
| `PanelFollows`, `FreshPills`, `FreshCards`, `Redraw`, `TwoControlArrow` | At `30fc58c8`, `follow`, `reconcile`, `Session::replace` and `show` at `overview.rs:1335-1378,1410-1550` reconcile native changes with requested ones. `reconcile` keeps the requests in order. Every Space change of a display uses up its requests, also when the stop already showed the target, and a change that nobody requested moves `Place` as the user's choice. `Desk::waits_for_macos` at 765 preserves outgoing cards. `overview_screen.rs:764` presents the scene. |
| `TwoUserSwitchesApp`, `TwoAppStealsKeyboard` | `KeyPanel::resign_key` at `overview_screen/keys.rs:207`, `keeps_keyboard` and `close_and_follow` at `overview.rs:1378-1410,1134` lead to `follow_macos`. |
| `AllGoesCalm`, `Finish`, `TwoFinish` | The model stops input and combines ticks until delivery and `show_active_workspace` at `ecs/workspace.rs:1578-1694` finish. |
| `PickUp`, `DropOn`, `LetGo`, `DragPill`, `StartName`, `KeepName` | Planned for 3b. |

## Two differences at 511e9e74 and the click goal of 30fc58c8

`30fc58c8` fixes both differences, so both paths are now regression mutants.
The code of `30fc58c8` was read, not run, for this check.

1. `stale_request_hides_control_arrow` breaks `YouAreWhereYouWentTo`.
   Open on A in full screen, select its desktop and wait for arrival.
   Select B's desktop, use Control-Arrow on A to return to full screen and press Return.
   At `511e9e74`, `Session::replace` at `overview.rs:1483-1493` left a request when only the Space changed at arrival.
   It then consumed the user's next change, leaving the selection and keyboard on B.
   At `30fc58c8` the arrival uses up the request, so the Control-Arrow moves `Place` to A.
   The same change without the first slide selects A.
   The standard replay fails at the highlight.
   A separate TLC run through Return also broke `KeyboardIsOnYourWindow` only with the stale request and the earlier slide.
2. `retry_after_window_click` breaks `KeyboardIsOnYourWindow`.
   Request A's full-screen window, click B's card, then click the actual window on B.
   At `511e9e74`, a slide longer than one second let `ask` raise A after the real click cleared the goal.
   With the card alone, the goal survives to restore B at arrival.
   The reference skips the second full-screen request after closing away from A and keeps waiting for arrival or timeout.
   It still checks a late raise with a retained or adopted goal and the retry while open or headed to A.
   The [desktop model](../virtual-desktops/README.md) checks the same retry outside the overview.
   `30fc58c8` skips that retry and also adopts the click as the keyboard goal.
3. `click_drops_goal` breaks `KeyboardIsOnYourWindow`.
   It checks `KeyboardGoal::adopt_clicked` of `30fc58c8`.
   Request A's full-screen window, click B's card, then click the actual window on B.
   macOS answers the first request late and raises A's window.
   With the click as the goal, arrival or timeout gives the keyboard back to B.
   Without a goal, it stays on A.

## Three follow-up regressions

- `closing_hidden_origin_shows_heir` opens on D1, shows D3 and closes the now hidden D1.
  D2 inherits the windows but must not replace D3 on screen.
- `turn_back_keeps_origin_parked` shows D2, requests full screen and turns back to D1 before arrival.
  Press Return while D1 still has its original marker.
  Restoring its keyboard without showing its windows breaks `YouAreWhereYouWentTo`.
- `third_space_keeps_old_display` starts on B, requests full screen on A and closes the overview.
  Choosing a different full-screen Space on A must also move the keyboard display to A.
  See `tests/suite/overview_bar.rs:925-1158` in Paneru for the three schedules.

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
  The engine now updates the place directly.
- `stray_focus_on_any_stop_steals_keyboard` accepts an unsolicited report for a different window on the same desktop.
  Escape then focuses that window.
  The engine now filters these reports while open.
- `floating_card_on_other_display_loses_keyboard` leaves the markers on A after clicking a floating card on B.
  The engine now uses the card's row to hand over the keyboard.
- `late_space_reclaims_card` starts with B active, requests A and clicks B's card.
  Dropping B's goal lets A take the keyboard on arrival.
- `return_forgets_pending_pick` selects a different card on the destination desktop and presses Return before arrival.
  Dropping the pick restores the old focus.
- `pending_selection_ignored` changes the user's highlight during a switch but leaves the session selection behind.
  It exercises the open-place check before settlement.

## Limits of the traces

- `Session::replace` can transfer the place when both the native Space and stop on another display change, including an automatic full-screen exit.
  It can also replace a vanished card.
  A bare focus report cannot do this.
- The model permits one new ordinary window per trace.
  Creation combines spawning and the first accepted focus report.
  During a switch on A, the new window can open on B.
  Only the explicit choice after close explores a third native Space.
- A late focus effect from the first request after an actual click has cleared the goal remains unverified.
  The retry replays check the physical keyboard at settlement.
  They do not require an intermediate engine marker to change when macOS activates the app.
- Only one `SpaceSwitch` can be pending.
  A second cross-display request can replace the first.
  Closing A's pending desktop after selecting B is outside the two ordinary edits.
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
