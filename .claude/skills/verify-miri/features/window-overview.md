# Window overview

The window overview shows every window of each display's strip in one row of cards, with the window's title and app icon, and a shelf with the floating windows ([#809](https://github.com/samanyudas/miri/issues/809)).
The engine draws it (`vendor/paneru/crates/paneru-engine/src/overview_screen.rs`), and the app adds the shortcut, the menu item, the settings, and the Setup check.

## Sub-features

- `open-close`: `[bindings].overview` (⌃⌥O by default) or **Window Overview** in the menu bar menu opens it, and the same action closes it.
- `choose`: the arrow keys or the focus shortcuts select a card, and Return or a click focuses its window and closes the overview.
- `map`: the bar at the bottom shows an icon for each window in strip order, a lighter patch around those on the display, and a ring around the selected one.
  A click on an icon focuses that window.
- `cancel`: Escape or a click beside the cards closes it, and focus stays where it was.
- `scroll`: a scroll moves the row, and the card that comes to the middle is the selected one.
- `desktops`: a switch to another desktop keeps the overview open.
  That desktop's row slides in with it, already drawn.
  A desktop with no windows closes the overview, unless another display has some.
- `pictures`: **Show pictures of windows** in Settings > Layout (`[overview].previews`), on by default where macOS allows Screen Recording.
- `swipe`: **Window overview swipe** in Settings > Gestures (`[swipe.gesture].overview_fingers`), off by default.
  Up opens the overview, and down goes to the window in the middle. It needs Sam's trackpad.

## Driving it with verify-miri

Preconditions: the baseline from the [index](README.md).

- **Empty a display.** Run `V empty-display`, open the fixtures, and move each one there, as [Empty a display](../SKILL.md#empty-a-display) says.
  The cards show window titles, so `capture --overview` refuses a display whose strip holds any other window.
- **Open it.** Run `V key "ctrl+alt-o"`, then `V capture open --display 1 --overview`.
  Every fixture has a card in strip order with its title, and the focused one is selected.
- **Read what VoiceOver reads.** Dump the engine's elements with `~/.cache/miri/verify-miri/tools/axdo <engine pid> dump`.
  Never paste titles of other windows from it.
- **Choose.** Press `leftarrow`, then `return`, and check with `V focused --wait-for`.
- **Cancel.** Open it again, press `leftarrow`, then `escape`.
  `V focused --wait-for` still names the window that had focus before.

## Gotchas

- The first launch of a build with this feature adds `overview` to `[bindings]` and raises `default_bindings_version`.
  Put `<run>/backup/config.toml` back after `V end` when Sam's own build is older.
- The overview opens on every display at once, so the other display shows Sam's windows.
  Capture only the emptied display.
- The background is macOS's own blur of what is on the display, Sam's wallpaper and windows included.
  Never upload a capture that shows them.
- A test window that opens on a hidden desktop has no card until that desktop was shown once.
  Switch there and back before you check `desktops`.
- Fixtures share one icon, so their cards look alike.
  `V fixture --icon <file.icns>` gives each its own, and the card takes its tint from it.
- `V record start --overview` adds new windows every 150 ms, so a recording misses the opening animation and shows only the closing one.
- With pictures on, macOS can show its "bypass the system private window picker" dialog once.
  `V capture` leaves it out, so look at the display. Sam answers it, not you.
