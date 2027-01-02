# The window overview and its desktop bar

[Overview.tla](Overview.tla) checks the [overview and desktop bar decisions](../../.claude/skills/verify-paneru-invariants/SKILL.md#decisions) for [#852](https://github.com/samanyudas/miri/issues/852).
This review covers Paneru `b38d28c2` (`63be4cb7..b38d28c2`) for PR 3a (the desktop bar in the window overview).
Rust paths below start at `crates/paneru-engine/src/`.
All 9 rules pass on `Mutant = "none"` across 491,242 distinct states, with 30 regression mutants and 2 isolated known code/platform gaps.

## What the check means

`Mutant = "none"` is the reference, covering both the single-display world (full-screen Space switches plus the planned 3b card drag, pill reorder, and desktop rename actions) and the two-display world (independent rows on two displays, keyboard handoff on bar, card, floating-card, or empty-desktop clicks, closing a desktop with `x`, stray app focus reports on any stop, and leaving for another app).
It must pass every rule.
None of the 9 rules was weakened or deleted to fit the code; `OverviewShowsWhereYouAre`, `YouAreWhereYouWentTo`, `KeyboardIsOnYourWindow`, and `TheOverviewCatchesUp` were strengthened for two displays and one owner of user position while the overview is open.
Each negative run changes one branch and checks a named rule.
The runner labels the two `b38d28c2` platform/timeout paths `known gap` and prints their traces separately from the 30 deliberate regression mutants (including one mutant for each of the three "one owner" faults in `fix-3a-one-place.md`).
A passing run confirms the reference and every mutant or known-gap counterexample.
It does not execute the Rust engine directly.

## Rule strengthenings for two displays and one owner

- `YouAreWhereYouWentTo` now checks both displays and requires that while the overview is open, one place says where the user is (`disp`, `selDisp`, current stop, and selected window or none) and only the user's own input changes it.
- `KeyboardIsOnYourWindow` now checks both the display and the window (tiled, floating, full-screen, or none on an empty desktop) when the overview closes.
- `OverviewShowsWhereYouAre` and `TheOverviewCatchesUp` now quantify over both displays.
- None of the 9 rules was weakened or deleted.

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
| `SpaceArrives`, `TwoSpaceArrives`, `SpaceRequestIsLost`, `AskAgain`, `SpaceSwitchGivesUp` | `ecs/workspace/space_switch.rs:30-38,79-115,157-213` (`SpaceSwitch::begin`, `finish_space_switch`, `ASK_AGAIN = 1 s`, `WAIT = 3 s`). |
| `PanelFollows`, `Redraw`, `FreshCards` | `ecs/overview.rs:1308-1355,1422-1441` (`Overview::reconcile`, `Session::show` keeps old cards while `desk.waits_for_macos(row)`), `overview_screen.rs:760-846`. |
| `MacMovesTheKeyboard`, `TwoAppReport`, `TwoUserSwitchesApp`, `TwoAppStealsKeyboard` | `ecs/triggers.rs:576-637` (`is_out_of_the_overview`, `apply_window_focus`), `ecs/display.rs:836-851` (`display_change_handler`), `overview_screen/keys.rs:197-205` (`KeyPanel::resign_key`), `ecs/overview.rs:975-983,1278-1305` (`keeps_keyboard`, `Left::ForAnotherApp`), `ecs/workspace/space_switch.rs:280-285` (`follow_macos`). |
| `PickUp`, `DropOn`, `LetGo`, `DragPill`, `StartName`, `KeepName` | Planned for PR 3b (no engine code yet). |

## Differences found at `b38d28c2`

None of the rules were weakened to fit these differences.

### Three blocking faults at `b38d28c2` (all three now have regression mutants)

1. **Click the in-view stop on the other display, then Return or a desktop shortcut (mutant `in_view_pill_keeps_old_selection`, code bug - model is right).**
   `Desktops::take_keyboard` (`ecs/workspace/desktops.rs:394-410`) moves `ActiveDisplayMarker` and `ActiveWorkspaceMarker` to the clicked display, so Escape lands there.
   However, `Desk::contents()` (`ecs/overview.rs:479-503`) does not change, so `Overview::reconcile` (`ecs/overview.rs:1338-1350`) leaves `session.display` and `session.scene.selected` on the old display.
   - *Steps:* Two displays, keyboard on Display A (`w1` on Desktop 1), Display B shows Desktop 1 (`w3`, or empty).
     Open the overview, click Display B's in-view pill, then press Return (`Input::Pick`) or a desktop shortcut (`Input::Desktop`).
     Return (`ecs/overview.rs:1171,933-940`) puts the keyboard back on Display A (`w1`), and a shortcut (`ecs/overview.rs:852`) switches Display A instead of Display B (breaks `KeyboardIsOnYourWindow` and `YouAreWhereYouWentTo`).

2. **Stray focus report on another stop or floating window of the same display (mutant `stray_focus_on_any_stop_steals_keyboard`, code bug - model is right).**
   `is_out_of_the_overview` (`ecs/triggers.rs:576-599`) ignores `WindowFocused` only for hidden desktops or other displays, and `Overview::open` starts no `FocusHold`.
   - *Steps:* Open the overview on a display with Desktop 1 and a full-screen window (or a floating window, or two windows on Desktop 1).
     An app reports `WindowFocused` for Desktop 1 while the full-screen window is in view, for the full-screen window while Desktop 1 is in view, for a floating window on that display, or for another window on Desktop 1.
     `is_out_of_the_overview` returns `false`, `apply_window_focus` (`ecs/triggers.rs:635`) overwrites focus while the overview stays open, and after Escape the keyboard is on that stray window (breaks `KeyboardIsOnYourWindow`).

3. **Click a card on the other display after a stray report or while the first display still slides (mutant `floating_card_on_other_display_loses_keyboard`, code bug - model is right).**
   `Desk::display_with` (`ecs/overview.rs:704-709`) searches only tiled strips, so `drive` (`ecs/overview.rs:933-937`) does not insert `ActiveDisplayMarker` for a floating card on Display B.
   In addition, TLC found a matching path for any card (tiled or floating) when Display B already had the keyboard before Display A started sliding (`pending.keyboard == Some(B)`): clicking a card on Display B does not end `FocusHold::waits_for_space`, so when Display A's Space arrives, `show_target` (`ecs/workspace/space_switch.rs:223-239`) still sees `display_with_keyboard == pending.keyboard` and steals the keyboard back to Display A.
   - *Steps:* Display A is active and starts sliding to a full-screen window (or Display B had an ignored stray report, or Display B had the keyboard before Display A started sliding).
     Click a floating (or tiled) card on Display B to close the overview.
     The old display keeps `ActiveDisplayMarker` or Display A's late Space steals the keyboard back (breaks `KeyboardIsOnYourWindow`).

### Two isolated known gaps (timeout and platform limit)

4. **3-second Space switch timeout (`space_switch_gives_up`, known code limit).**
   `finish_space_switch` (`ecs/workspace/space_switch.rs:32,195-212`) asks macOS again every `ASK_AGAIN = 1 s`, then gives up after `WAIT = 3 s` and calls `keep_shown`, reverting the overview to the Space macOS shows.
   `TheOverviewCatchesUp` and `YouAreWhereYouWentTo` are not weakened; `space_switch_gives_up` replays this bounded wait as a known gap.

5. **Unprompted app taking the keyboard closes the overview (`app_steals_keyboard`, known platform limit).**
   `KeyPanel::resign_key` (`overview_screen/keys.rs:197-205`) sends `Input::LostKeyboard`, and `Overview::keeps_keyboard` (`ecs/overview.rs:1292-1297`) closes the overview (`Left::ForAnotherApp`) after `UNKEYED = 250 ms` whenever not `turning` (800 ms) and no `SpaceSwitch` is pending.
   AppKit does not distinguish Cmd-Tab or Spotlight from an unprompted app activating itself, so an unprompted app closes the overview without the user asking.
   `OverviewStaysUntilYouLeave` is not weakened; `app_steals_keyboard` replays this as a known gap.

### Other known limits at `b38d28c2` (not modeled separately)

- `SpaceSwitch(Option<Pending>)` (`ecs/workspace/space_switch.rs:42`) holds one pending switch at a time, so back-to-back full-screen switches on two displays drop the first (`fix-3a-review.md`).
- After an ignored stray focus report sets `missed_focus = true`, opening Spotlight (`Left::ForAnotherApp`) triggers `follow_macos` and can jump to the hidden desktop (`fix-3a-review.md`).
- Split View (two apps sharing one full-screen Space) has no row (`ecs/overview.rs:493`); if it is the only display, `reconcile` closes the overview (`ecs/overview.rs:1323`).
- `unseats(event)` (`ecs/overview.rs:808-820`) closes the overview on Mission Control, display changes, wake, or unlock.
- VoiceOver offers "Close desktop" also where `x` has no room, and the last wallpaper of an unplugged display stays in memory until the next opening (`fix-3a-one-place.md`).

## Cross-model checks (`capture-access` and `focus-history`)

- **`capture-access` (`CaptureAccess.tla`):**
  Every new bar capture path checks `session.previews` after `Overview::open` or `Overview::sync_previews` on the same tick (`Session::photograph_bars` in `ecs/overview/pictures.rs:28-40` via `Session::photograph`, `Session::photograph_wallpapers` in `ecs/overview/pictures.rs:45-67` via `Overview::follow`), so `NoOverviewCaptureWithoutAccess` holds.
  On `PhotoError::Refused` for either a bar window photo (`Overview::receive`, `ecs/overview.rs:1203-1217`) or a wallpaper photo (`Overview::receive_wallpaper`, `ecs/overview/pictures.rs:70-86`), `session.drop_photos(screen)` calls `OverviewScreenOS::clear_photos` (`overview_screen.rs:963-976`), which clears `photos.windows`, `photos.wallpapers`, every card, and every bar's window and wallpaper layers, so no picture stays after refusal.
  `OverviewScreenOS::hide` (`overview_screen.rs:849-855`) keeps the 160 pt wallpaper cache `photos.wallpapers` in memory across close so the next opening draws it immediately, and `Overview::open` (`ecs/overview.rs:1012-1015`) clears it before `screen.show` whenever previews are off or permission is denied; while the overview remains closed, revoking permission or turning previews off does not clear that unused in-memory wallpaper until the next open or engine exit.
  The two existing findings on `Mutant = "none"` remain unchanged (`NoOverviewCaptureAfterRefusal`: `Live::poll` drops refusal without notifying `Overview` and `Overview` has no cross-session refusal latch; `OverviewStaleRefusalNeverPoisonsFreshEpoch`: `follow_settings` keeps `session.generation` across config reload, now also affecting `OverviewWallpaper`).
- **`focus-history` (`FocusLifecycle.tla`):**
  3a does not modify `ecs/focus.rs` or `commands.rs`.
  The changes in `ecs/triggers.rs` (`was_never_in_view` fullscreen check and `is_out_of_the_overview` early return while open) do not break any of the 6 `FocusLifecycle.tla` invariants.
