# The window overview and its desktop bar

[Overview.tla](Overview.tla) checks the [overview and desktop bar decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
This review covers Paneru `b38d28c2` (`63be4cb7..b38d28c2`) for PR 3a (the desktop bar in the window overview).
Rust paths below start at `crates/paneru-engine/src/`.
All 9 rules pass on `Mutant = "none"` across 489,788 distinct states, with 27 regression mutants and 4 isolated known code gaps.

## What the check means

`Mutant = "none"` is the reference, covering both the single-display world (full-screen Space switches plus the planned 3b card drag, pill reorder, and desktop rename actions) and the two-display world (two displays with independent rows, keyboard handoff on bar or empty-desktop clicks, closing a desktop with `x`, stray app focus reports, and leaving for another app).
It must pass every rule.
None of the 9 rules was weakened or deleted to fit the code.
Each negative run changes one branch and checks a named rule.
The runner labels the four `b38d28c2` paths `known gap` and prints their traces separately from deliberate regression mutants.
A passing run confirms the reference and every mutant or known-gap counterexample.
It does not execute the Rust engine directly.

## Action map for 3a (`b38d28c2`)

| Actions | Engine path or status |
| --- | --- |
| `OpenOverview`, `TwoOpen` | `ecs/overview.rs:965-1028` (`Overview::open`, `Desk::contents`, `Desk::beside`), `ecs/overview/bar.rs:54-71` (`bar::read_stops`), `overview_screen.rs:760-846` (`OverviewScreenOS::show`). |
| `CloseOverview`, `TwoClose` | `ecs/overview.rs:895-983,1034-1052,1122-1190` (`drive`, `leave`, `take(Input::Close)`), `ecs/workspace/desktops.rs:725-755` (`return_keyboard`). |
| `ClickPill`, `TwoClickPill` | `ecs/overview.rs:823-870` (`go_to_another_stop`), `ecs/overview/bar.rs:278-292` (`Bar::hit`, `StopId`), `ecs/workspace/desktops.rs:212-239,372-410` (`go_to`, `stop_of`, `Desktops::show`, `Desktops::take_keyboard`). |
| `ClickCard`, `ClickOldCardDuringWait`, `TwoClickCard`, `TwoPick` | `ecs/overview.rs:922-941,1171-1189,1444-1452` (`drive`, `take`, `shows_old_cards_at`), `ecs/workspace/space_switch.rs:216-267` (`show_target`, `picked_on_the_way`), `ecs/workspace.rs:1591-1665` (`show_active_workspace`). |
| `TwoClickEmpty` | `ecs/overview.rs:1185-1189` (`Left::Closed(Some(display))`), `ecs/workspace/desktops.rs:725-735,394-410` (`return_keyboard` -> `take_keyboard`). |
| `SwipeTo`, `TwoShortcut` | `ecs/overview.rs:845-866` (`go_to_another_stop`), `platform/input/overview.rs:211-235` (`OverviewTap::swiped`), `platform/input/gesture.rs:335-343`, `ecs/workspace/desktops.rs:163-173,328-358` (`change_desktops_of`, `Desktops::change`). |
| `AddDesktop` | `ecs/overview.rs:846` (`BarHit::Add`), `ecs/workspace/desktops.rs:180-186,412-427` (`add_desktop_to`, `Desktops::add`). `ecs/workspace.rs:151` skips empty-desktop reaping while `overview.is_open()`. |
| `TwoCloseDesktop` | `ecs/overview.rs:845` (`BarHit::Close`), `ecs/workspace/desktops.rs:189-200,430-544` (`close_desktop`, `Desktops::close`, `show_heir`, `forget`). |
| `SpaceArrives`, `SpaceRequestIsLost`, `AskAgain`, `SpaceSwitchGivesUp` | `ecs/workspace/space_switch.rs:30-38,79-115,157-213` (`SpaceSwitch::begin`, `finish_space_switch`, `ASK_AGAIN = 1 s`, `WAIT = 3 s`). |
| `PanelFollows`, `Redraw`, `FreshCards` | `ecs/overview.rs:1308-1355,1422-1441` (`Overview::reconcile`, `Session::show` keeps old cards while `desk.waits_for_macos(row)`), `overview_screen.rs:760-846`. |
| `MacMovesTheKeyboard`, `TwoAppReport`, `TwoUserSwitchesApp`, `TwoAppStealsKeyboard` | `ecs/triggers.rs:576-637` (`is_out_of_the_overview`, `apply_window_focus`), `ecs/display.rs:836-851` (`display_change_handler`), `overview_screen/keys.rs:197-205` (`KeyPanel::resign_key`), `ecs/overview.rs:975-983,1278-1305` (`keeps_keyboard`, `Left::ForAnotherApp`), `ecs/workspace/space_switch.rs:280-285` (`follow_macos`). |
| `PickUp`, `DropOn`, `LetGo`, `DragPill`, `StartName`, `KeepName` | Planned for PR 3b (no engine code yet). |

## Differences and known gaps at `b38d28c2`

None of the rules were weakened to fit these differences.

1. **Clicking the in-view stop on the other display leaves `Session::display` and `selected` on the old display (`in_view_pill_keeps_old_selection`, code bug - model is right).**
   `Desktops::take_keyboard` (`ecs/workspace/desktops.rs:394-410`) moves `ActiveDisplayMarker` and `ActiveWorkspaceMarker` to the clicked display, so Escape lands there.
   However, `Desk::contents()` (`ecs/overview.rs:479-503`) does not change when the clicked stop is already shown on that display, so `Overview::reconcile` (`ecs/overview.rs:1338-1350`) sees `contents == session.contents` and never updates `session.display` or `session.scene.selected`.
   - *Steps (Return):* Two displays, keyboard on Display A (`w1` on Desktop 1), Display B shows Desktop 1 (`w3`, or empty).
     Open the overview, click Display B's in-view pill ("Desktop 1"), then press Return (`Input::Pick`).
     `Overview::take` (`ecs/overview.rs:1171`) picks `session.scene.selected` (`w1`) and `drive` (`ecs/overview.rs:933-940`) puts the keyboard back on Display A (`w1`) instead of Display B (breaks `KeyboardIsOnYourWindow`).
   - *Steps (desktop shortcut):* Same setup, click Display B's in-view pill, then press a desktop shortcut (next desktop, add, or close).
     `go_to_another_stop` (`ecs/overview.rs:852`) reads `overview.display()` (`session.display`, still Display A) and switches Display A instead of Display B (breaks `YouAreWhereYouWentTo`).

2. **A stray focus report for another window on the same in-view desktop overwrites focus while the overview stays open (`same_desktop_report_steals_focus`, code bug - model is right).**
   `is_out_of_the_overview` (`ecs/triggers.rs:576-599`) ignores `WindowFocused` only for windows on hidden desktops or other displays, and `Overview::open` starts no `FocusHold`.
   - *Steps:* Desktop 1 has `w1` (focused) and `w2`.
     Open the overview; another window `w2` on Desktop 1 emits `WindowFocused(w2)` without taking `KeyPanel` for 250 ms.
     `is_out_of_the_overview` returns `false`, so `apply_window_focus` (`ecs/triggers.rs:635`) moves `FocusedMarker` and `DesktopFocus` to `w2` while the overview stays open.
     Press Escape: `return_keyboard` (`ecs/workspace/desktops.rs:736-750`, or the single-desktop early return at `732-735`) leaves the keyboard on `w2` instead of `w1` (breaks `KeyboardIsOnYourWindow`).

3. **3-second Space switch timeout (`space_switch_gives_up`, known code limit).**
   `finish_space_switch` (`ecs/workspace/space_switch.rs:32,195-212`) asks macOS again every `ASK_AGAIN = 1 s`, then gives up after `WAIT = 3 s` and calls `keep_shown`, reverting the overview to the Space macOS shows.
   `TheOverviewCatchesUp` and `YouAreWhereYouWentTo` keep their full strength and are not weakened; `space_switch_gives_up` replays this bounded wait as a known gap.

4. **Unprompted app taking the keyboard closes the overview (`app_steals_keyboard`, known platform limit).**
   `KeyPanel::resign_key` (`overview_screen/keys.rs:197-205`) sends `Input::LostKeyboard`, and `Overview::keeps_keyboard` (`ecs/overview.rs:1292-1297`) closes the overview (`Left::ForAnotherApp`) after `UNKEYED = 250 ms` whenever not `turning` (800 ms) and no `SpaceSwitch` is pending.
   AppKit does not distinguish Cmd-Tab or Spotlight from an unprompted app activating itself, so an unprompted app closes the overview without the user asking.
   `OverviewStaysUntilYouLeave` is not weakened; `app_steals_keyboard` replays this as a known gap.

5. **Other known limits noted at `b38d28c2` (not modeled separately).**
   - `SpaceSwitch(Option<Pending>)` (`ecs/workspace/space_switch.rs:42`) holds one pending switch at a time, so back-to-back full-screen switches on two displays drop the first (`fix-3a-review.md`).
   - After an ignored stray focus report sets `missed_focus = true`, opening Spotlight (`Left::ForAnotherApp`) triggers `follow_macos` and can jump to the hidden desktop (`fix-3a-review.md`).
   - Split View (two apps sharing one full-screen Space) has no row (`ecs/overview.rs:493`); if it is the only display, `reconcile` closes the overview (`ecs/overview.rs:1323`).
   - `unseats(event)` (`ecs/overview.rs:808-820`) closes the overview on Mission Control, display changes, wake, or unlock.
   - Closing the in-view desktop of the non-active display (`x` into a non-empty heir) keeps `ActiveWorkspaceMarker` on the active display (`show_beside_the_keyboard`) while `Session::replace` (`ecs/overview.rs:1372-1375`) moves `session.display` and `selected` to that display's heir.
   - Clicking a floating window card on another display when macOS already considered that display active skips `ActiveDisplayMarker` in `drive` because `Desk::display_with` (`ecs/overview.rs:704-709`) checks only tiled strips.

## Cross-model checks (`capture-access` and `focus-history`)

- **`capture-access` (`CaptureAccess.tla`):**
  Every new bar capture path checks `session.previews` after `Overview::open` or `Overview::sync_previews` on the same tick (`Session::photograph_bars` in `ecs/overview/pictures.rs:28-40` via `Session::photograph`, `Session::photograph_wallpapers` in `ecs/overview/pictures.rs:45-67` via `Overview::follow`), so `NoOverviewCaptureWithoutAccess` holds.
  On `PhotoError::Refused` for either a bar window photo (`Overview::receive`, `ecs/overview.rs:1203-1217`) or a wallpaper photo (`Overview::receive_wallpaper`, `ecs/overview/pictures.rs:70-86`), `session.drop_photos(screen)` calls `OverviewScreenOS::clear_photos` (`overview_screen.rs:963-976`), which clears `photos.windows`, `photos.wallpapers`, every card, and every bar's window and wallpaper layers, so no picture stays after refusal.
  `OverviewScreenOS::hide` (`overview_screen.rs:849-855`) keeps the 160 pt wallpaper cache `photos.wallpapers` in memory across close so the next opening draws it immediately, and `Overview::open` (`ecs/overview.rs:1012-1015`) clears it before `screen.show` whenever previews are off or permission is denied; while the overview remains closed, revoking permission or turning previews off does not clear that unused in-memory wallpaper until the next open or engine exit.
  The two existing findings on `Mutant = "none"` remain unchanged (`NoOverviewCaptureAfterRefusal`: `Live::poll` drops refusal without notifying `Overview` and `Overview` has no cross-session refusal latch; `OverviewStaleRefusalNeverPoisonsFreshEpoch`: `follow_settings` keeps `session.generation` across config reload, now also affecting `OverviewWallpaper`).
- **`focus-history` (`FocusLifecycle.tla`):**
  3a does not modify `ecs/focus.rs` or `commands.rs`.
  The changes in `ecs/triggers.rs` (`was_never_in_view` fullscreen check and `is_out_of_the_overview` early return while open) do not break any of the 6 `FocusLifecycle.tla` invariants.
