# Miri CLI

Miri bundles a `miri` command-line tool for window management, app lifecycle control, UI launchers, settings, Window Rules, keyboard shortcuts, state queries, and live event streaming.
It works from shell scripts, AI coding agents, Raycast Script Commands, Alfred, Stream Deck, BetterTouchTool, or status bars.
Window commands, queries, and event subscriptions talk directly to the running engine over Mach IPC without sending synthetic keystrokes, so they work even when a shortcut is rebound or unbound.
App lifecycle, UI launchers, and live configuration commands talk to the running `Miri.app` over an owner-only (`0600`) local Unix domain socket (`app.sock`).
When `Miri.app` is not running, `miri settings`, `miri rules`, and `miri shortcuts` automatically fall back to editing `config.toml` directly so scripts and agents can configure Miri offline.

## Installation

### Homebrew

Installing Miri through Homebrew links `miri` onto your `PATH` automatically:

```sh
brew install --cask samanyudas/tap/miri
miri --version
```

### Direct DMG install

Miri bundles the binary at `/Applications/Miri.app/Contents/Resources/bin/miri`.
Link it into a directory on your `PATH`, such as `/usr/local/bin`:

```sh
sudo mkdir -p /usr/local/bin
sudo ln -sf /Applications/Miri.app/Contents/Resources/bin/miri /usr/local/bin/miri
```

Alternatively, add `/Applications/Miri.app/Contents/Resources/bin` to your shell `PATH`.

### Bundle isolation

Each app bundle's `miri` binary resolves its own `Contents/Info.plist` through symlinks and talks only to that bundle's engine Mach service, app control socket, and `config.toml`:

- `Miri.app/Contents/Resources/bin/miri` targets `io.github.samanyudas.miri.engine` and `~/Library/Application Support/Miri/`.
- `Miri Developer.app/Contents/Resources/bin/miri` targets `io.github.samanyudas.miri.dev.engine` and `~/Library/Application Support/Miri Developer/`.

There is no `--dev` flag.
When developing Miri from source, invoke `.build/app/Miri Developer.app/Contents/Resources/bin/miri` directly.

## Exit codes and semantics

| Exit code | Meaning |
| --- | --- |
| `0` | Success (including idempotent no-ops). For `miri window`, exit `0` means the command was sent over Mach IPC (fire-and-forget), not that window animation or focus has completed. |
| `1` | Runtime error, such as Miri not managing windows, Miri not running for `start`/`restart`/`open`, missing Screen Recording permission, or a setup/license blocker. |
| `2` | Usage or validation error (unknown command, rejected command, invalid setting value, or invalid arguments). |

All data and mutation commands (`query`, `subscribe`, `status`, `start`, `stop`, `restart`, `quit`, `open`, `settings`, `rules`, `shortcuts`) print deterministic sorted-key JSON with `"version": 1`.
When Miri is closed, paused, unlicensed, missing Accessibility permission, or stopped because of a competing window manager, `miri window`, `miri query`, and `miri subscribe` exit `1` and write the following message to stderr:

```text
Miri is not managing windows. Open Miri to see why.
```

Because `miri window` is fire-and-forget, a script that needs updated layout geometry after sending a command should query state with `miri query state` or listen with `miri subscribe`.

## App lifecycle

```sh
miri status
miri start
miri stop
miri restart
miri quit
```

| Command | Action |
| --- | --- |
| `miri status` | Prints JSON with `app_running`, `bundle_id`, `app_version`, `engine_state`, `engine_pid`, `engine_failure`, `stopped_by_user`, `license_state`, `start_blockers`, `setup_checks`, `configuration_issue`, and `config_path`. Succeeds with `app_running: false` when the app is closed. |
| `miri start` | Starts window management (`status`: `started`, `already_running`, or `starting` if the engine is still coming up after the wait budget). Fails with exit `1` if the app is closed, unlicensed, failed to start, or blocked by a setup check. |
| `miri stop` | Stops window management cleanly (`status`: `stopped`, `already_stopped`, `stopping` if the engine is still exiting after the wait budget, or `not_running` when the app is closed). |
| `miri restart` | Restarts the bundled engine cleanly (`status`: `restarted`, or `restarting` if the new engine is still coming up after the wait budget). Fails with exit `1` if the app is closed, unlicensed, failed to start, or blocked by a setup check. |
| `miri quit` | Quits Miri cleanly and recovers off-screen windows (`status`: `quitting`, or `not_running` when already closed). |

## App UI

```sh
miri open find-window
miri open cheat-sheet
miri open diagnostics
miri open settings [setup|general|layout|rules|shortcuts|gestures|diagnostics|license]
```

| Command | Action |
| --- | --- |
| `miri open find-window` | Opens the Find a Window picker on the active display (requires active window management; idempotent when already open). |
| `miri open cheat-sheet` | Opens the Shortcut Cheat Sheet HUD (requires active window management; idempotent when already open). |
| `miri open diagnostics` | Opens the standalone Diagnostics window to inspect or copy a redacted report (use `miri open settings diagnostics` for Settings > Diagnostics). |
| `miri open settings [page]` | Opens Settings (on the last-visited page, or directly to `setup`, `general`, `layout`, `rules`, `shortcuts`, `gestures`, `diagnostics`, or `license`). Fails with exit `1` when unlicensed, except `miri open settings license` which opens the license activation window (`"opened": "license_gate"`). |

## Settings (humans and agents)

```sh
miri settings schema
miri settings list
miri settings get <key>
miri settings set <key> <value>
miri settings reset [<key>]
```

Every control exposed in Miri Settings (General, Layout, Shortcuts, Gestures, and Sparkle Updates) can be discovered, inspected, updated, and reset from the CLI.
When `Miri.app` is running, mutations apply live immediately (including login item sync, Dock icon visibility, Miri dock, dimming, and cheat-sheet refresh) and return `"applied_live": true`.
`miri settings list` and `miri settings get` also include `"configuration_issue"` (`null` when the file is clean, or an error string if `config.toml` has an issue).
Live mutations on `launch_at_login` include `"login_item_notice"` (for example if macOS requires Login Items approval or Miri is outside `/Applications`), and live mutations on `strip_gesture` or `reverse_swipe` include `"gesture_active"`, `"gesture_state"` (`off`, `enabled`, `needs_test`, or `conflict`), and `"gesture_detail"`.
Live mutations on `overview_gesture` include `"gesture_detail"`: `null`, or a warning when the swipe clashes with the strip swipe or a macOS trackpad gesture.
When `Miri.app` is not running, read-only commands never create or rewrite `config.toml`, and mutations update `config.toml` directly (`"applied_live": false`) while preserving any verified `[swipe.gesture].fingers_count` when gesture settings do not change.
AI agents can run `miri settings schema` first (works without a running app) to discover every setting key, section, type, allowed values, default, and whether Screen Recording permission is required.
Hyphens and underscores are accepted interchangeably in keys and enum values (for example `inner-gap` and `inner_gap`, or `full-height` and `full_height`).

| Key | Section | Type | Allowed values |
| --- | --- | --- | --- |
| `launch_at_login` | `general` | `bool` | `true \| false` |
| `show_in_dock` | `general` | `bool` | `true \| false` |
| `focus_follows_mouse` | `general` | `bool` | `true \| false` |
| `mouse_follows_focus` | `general` | `bool` | `true \| false` |
| `auto_check_updates` | `general` | `bool` | `true \| false` (direct DMG release builds only; requires running app) |
| `auto_install_updates` | `general` | `bool` | `true \| false` (direct DMG release builds only; requires running app) |
| `inner_gap` | `layout` | `int` | `0...32` |
| `outer_gap` | `layout` | `int` | `0...32` |
| `width_presets` | `layout` | `number[]` | 1..10 increasing ratios in `0.05...1.0` (e.g. `0.25,0.33,0.5,0.66,0.75`) |
| `new_window_width` | `layout` | `ratio_or_app` | Ratio in `(0, 1]` or `app` |
| `stack_limit` | `layout` | `int_or_fit` | Integer `>= 1` or `fit` |
| `stack_layout` | `layout` | `enum` | `split \| full_height` |
| `maximized_window_side` | `layout` | `enum` | `left \| right` |
| `focus_on_close` | `layout` | `enum` | `left \| right` |
| `auto_center` | `layout` | `enum` | `off \| wide \| always` (aliases `false`, `true`) |
| `focus_border` | `layout` | `bool` | `true \| false` |
| `focus_border_color` | `layout` | `hex_color` | `#RRGGBB` |
| `focus_border_width` | `layout` | `number` | Number `>= 0` |
| `animations` | `layout` | `bool` | `true \| false` |
| `shared_edge_slices` | `layout` | `bool` | `true \| false` (requires Screen Recording permission to enable; never prompts) |
| `slide_window_pictures` | `layout` | `bool` | `true \| false` (requires Screen Recording permission to enable; never prompts) |
| `overview_previews` | `layout` | `bool` | `true \| false` (requires Screen Recording permission to enable; never prompts) |
| `dim_inactive_windows` | `layout` | `bool` | `true \| false` |
| `dim_inactive_percent` | `layout` | `int` | `10...80` |
| `dim_floating_windows` | `layout` | `bool` | `true \| false` |
| `miri_dock` | `layout` | `bool` | `true \| false` |
| `miri_dock_placement` | `layout` | `enum` | `top_left \| left \| right \| bottom` |
| `miri_dock_visibility` | `layout` | `enum` | `contextual_peek \| always` |
| `miri_dock_hide_delay_ms` | `layout` | `int` | `200...3000` |
| `miri_dock_dim_inactive` | `layout` | `bool` | `true \| false` |
| `keep_empty_desktops` | `layout` | `bool` | `true \| false` |
| `desktop_number_on_switch` | `layout` | `bool` | `true \| false` |
| `menu_bar_desktop_number` | `layout` | `bool` | `true \| false` |
| `display_layout_policy` | `layout` | `enum` | `restore \| keep \| rules` |
| `portable_display_transfer` | `layout` | `bool` | `true \| false` |
| `cheat_sheet_hold` | `shortcuts` | `bool` | `true \| false` |
| `strip_gesture` | `gestures` | `enum` | `off \| three \| four` |
| `reverse_swipe` | `gestures` | `bool` | `true \| false` |
| `strip_scrolling` | `gestures` | `enum` | `continuous \| window` |
| `swipe_target` | `gestures` | `enum` | `pointer \| focused` |
| `overview_gesture` | `gestures` | `enum` | `off \| three \| four` |

Examples:

```sh
miri settings schema
miri settings get inner_gap
miri settings set inner_gap 12
miri settings set stack_layout full_height
miri settings set width_presets 0.33,0.5,0.66
miri settings set miri_dock_placement left
miri settings reset inner_gap
```

Screen Recording settings (`shared_edge_slices`, `slide_window_pictures`, and `overview_previews`) can always be disabled from the CLI, and can be enabled only when `Miri.app` is running and macOS has already granted Screen Recording permission.
`overview_previews` is on by default, so `miri settings reset overview_previews` works without the permission, and the pictures then wait for it.
The CLI never triggers a macOS permission prompt.

## Window Rules

```sh
miri rules list
miri rules add --bundle-id <id> [options...]
miri rules update <rule-id> [options...]
miri rules remove <rule-id>
miri rules move <rule-id> (--up | --down | --offset <int>)
```

Every rule added by Miri carries a stable `id` returned by `miri rules list` and `miri rules add`.
Custom hand-edited `[windows]` entries without a Miri ID are left untouched.

Options for `miri rules add` and `miri rules update`:

| Option | Meaning |
| --- | --- |
| `--bundle-id <id>` | App bundle identifier (required for `add`). |
| `--match-all` | Match every window of the app (default for `add`). |
| `--identifier <value>` | Match exact `AXIdentifier`. |
| `--subrole <value>` | Match exact `AXSubrole`. |
| `--exact-title <value>` | Match exact window title. |
| `--title-contains <value>` | Match window title substring. |
| `--placement <float\|keep-tiled\|none>` | Float the window, force it tiled, or leave placement unset (defaults to `float` on `add` when no other effect is passed). |
| `--open-in-background <true\|false>` | Open matched windows without stealing focus. |
| `--display <built-in\|external\|main\|name-or-uuid>` | Target display for matched windows. |
| `--clear-display` | (`update` only) Remove the display target. |
| `--width <ratio\|complement-focused>` | Initial column width ratio in `(0, 1]` or `complement-focused`. |
| `--clear-width` | (`update` only) Remove the initial width. |

Examples:

```sh
miri rules add --bundle-id com.apple.calculator --placement float
miri rules add --bundle-id com.apple.Safari --placement keep-tiled --display external --width 0.5
miri rules list
miri rules update miri-rule-1 --open-in-background true --clear-width
miri rules move miri-rule-2 --up
miri rules remove miri-rule-1
```

## Shortcuts

```sh
miri shortcuts list
miri shortcuts add <action> <chord> [--allow-system-conflict]
miri shortcuts remove <action> <chord>
miri shortcuts move <action> <chord> [--allow-system-conflict]
miri shortcuts exclude <chord> <bundle-id>
miri shortcuts unexclude <chord> <bundle-id>
miri shortcuts reset
```

Action names match the engine `[bindings]` keys (such as `window_focus_east` or `window_center`) plus app actions `find_window`, `cheat_sheet`, and `stop`.
Run `miri shortcuts list` to see every valid action name, its current chords, any per-app exclusions, and any custom bindings.
Chords use Miri's `config.toml` syntax (for example `ctrl+alt-h`, `ctrl+alt+shift-leftarrow`, or `ctrl+alt+shift+cmd-c`).
If a chord is already assigned to another action, `miri shortcuts add` fails with exit `1` and tells you to use `miri shortcuts move` to reassign it cleanly.
If a chord conflicts with an enabled macOS system shortcut, `add` and `move` fail with exit `1` unless `--allow-system-conflict` is passed.
`miri shortcuts exclude` requires the chord to be assigned to an action first.

Examples:

```sh
miri shortcuts list
miri shortcuts add window_center ctrl+alt-g
miri shortcuts move find_window ctrl+alt-p
miri shortcuts exclude ctrl+alt-h com.apple.Terminal
miri shortcuts unexclude ctrl+alt-h com.apple.Terminal
miri shortcuts remove window_center ctrl+alt-g
miri shortcuts reset
```

## Window commands

```sh
miri window <command> [args...]
```

The command words match the `[bindings]` keys in `config.toml` (with spaces instead of underscores).
Direct `miri window focus west|east` and `miri window swap west|east` commands stay within the current strip, matching [Keybinding reference](../decisions/keybinding%20reference.md).
To cross between displays from the CLI, use `focusdisplay`, `movedisplay`, `focusedge`, `moveedge`, `nextdisplay`, `nextdisplaysend`, `displaymove`, or `displaysend`.

| Command | Action |
| --- | --- |
| `miri window focus <west\|east\|north\|south\|first\|last>` | Focus a window in the given direction or strip end within the current strip. |
| `miri window focus <1..N>` | Jump to 1-based column `N` on the active strip. |
| `miri window focus <previous\|back\|forward>` | Focus the previous window or step backward/forward in focus history. |
| `miri window focus <managed\|unmanaged>` | Focus the last-focused tiled (`managed`) or floating (`unmanaged`) window. |
| `miri window focus id <window-id>` | Focus a tracked window by its positive window ID. |
| `miri window swap <west\|east\|north\|south\|first\|last>` | Move the focused column or stacked window within the current strip. |
| `miri window center` | Center the focused column on its display. |
| `miri window resize [grow\|shrink]` | Cycle preset column widths forward (`grow`, default) or backward (`shrink`). |
| `miri window grow` / `miri window shrink` | Shorthand for `miri window resize grow` and `miri window resize shrink`. |
| `miri window step [grow\|shrink]` | Step column width wider (`grow`, default) or narrower (`shrink`). |
| `miri window vertical [resize\|step] [grow\|shrink]` | Cycle or step stacked window height (`grow` default). |
| `miri window maximize` / `miri window fullwidth` | Toggle full strip width on the focused column. |
| `miri window manage` | Toggle floating vs tiled state on the focused window. |
| `miri window float id <window-id>` | Float a tracked window by its positive window ID without changing focus. |
| `miri window equalize` | Equalize window heights inside the focused stack. |
| `miri window balance` | Match all column widths on the active strip to the focused column. |
| `miri window stack [west\|east]` | Move the focused window into the neighboring column (default `west`). |
| `miri window unstack [west\|east]` | Pop the focused window out of its stack into a new column (default `east`). |
| `miri window consume` | Consume the column to the right into the focused stack. |
| `miri window expel` | Pull the focused window out of its stack to the right while keeping focus in the stack. |
| `miri window nextdisplay` | Move the focused column to the next display and follow focus. |
| `miri window nextdisplaysend` | Send the focused column to the next display while keeping focus on the current display. |
| `miri window displaymove <display-id>` | Move the focused column to a display ID and follow focus. |
| `miri window displaysend <display-id>` | Send the focused column to a display ID without moving focus. |
| `miri window focusdisplay <north\|south\|west\|east>` | Focus the neighboring display in the given direction. |
| `miri window movedisplay <north\|south\|west\|east>` | Move the focused column to the neighboring display. |
| `miri window focusedge <west\|east>` | Focus the strip edge, or cross to the neighboring display if already at that edge. |
| `miri window moveedge <west\|east>` | Move the focused column to the strip edge, or cross to the neighboring display if already there. |
| `miri window raise floating` | Raise floating windows on the active display and focus the last floating window. |
| `miri window togglefloatlayer` | Switch between the floating and tiled layers on the active workspace. |
| `miri window snap` | Fit the focused window within the visible viewport. |
| `miri window copyrule` | Copy a `[windows]` rule for the focused window to the clipboard. |
| `miri window virtual <west\|east\|north\|south\|first\|last\|1..N>` | Show another [desktop](../decisions/keybinding%20reference.md#desktops) on the focused display: the previous (`west` or `north`), the next (`east` or `south`), the first, the last, or desktop `N`. All except `N` also go to full-screen windows, which sit directly to the right of the desktop they came from. |
| `miri window virtualadd` | Add an empty desktop after the last one and show it. |
| `miri window virtualclose` | Close the current desktop and move its windows to the desktop on its left, or on its right when it is the first. Does nothing while a full-screen window is in view. |
| `miri window virtualmove <west\|east\|north\|south\|first\|last\|1..N>` | Move the focused window to another desktop, never to a full-screen window, and go with it. Does nothing while a full-screen window is in view. |
| `miri window virtualsend <west\|east\|north\|south\|first\|last\|1..N>` | Send the focused window to another desktop, never to a full-screen window, and stay on the current one. Does nothing while a full-screen window is in view. |
| `miri window virtualnum <1..N>`, `virtualmovenum <1..N>`, `virtualsendnum <1..N>` | The same as `virtual`, `virtualmove`, and `virtualsend` with a number. |

Disallowed internal engine commands (`showmenu`, `hidemenu`, `printstate`, `mouse`, `state`, `send-cmd`) and unsupported Paneru commands (`tabbeddisplay`, `virtualfocus`, `window quit`, `window restart`) are rejected with exit code `2`.

## Querying state

```sh
miri query state
miri query active
miri query on-screen
```

Each query prints a single compact JSON document to stdout with deterministic key ordering and `"version": 1`.

| Command | Payload |
| --- | --- |
| `miri query state` | Full snapshot: `version`, `timestamp`, `active`, and `strips`. |
| `miri query active` | Active display, Space, and focused window only: `version`, `timestamp`, and `active`. |
| `miri query on-screen` | Currently visible windows ordered left-to-right per display (`display_id`, `frame.x`, `window_id`): `version`, `timestamp`, and `windows`. |

### JSON schema (`version: 1`)

```json
{
  "active": {
    "display_id": 1,
    "focused_app_name": "Safari",
    "focused_bundle_id": "com.apple.Safari",
    "focused_window_id": 55,
    "focused_window_title": "Miri",
    "native_workspace_id": 9
  },
  "strips": [
    {
      "active": true,
      "native_workspace_id": 9,
      "shown": true,
      "windows": [
        {
          "app_name": "Safari",
          "bundle_id": "com.apple.Safari",
          "column": 0,
          "column_active": true,
          "display_id": 1,
          "floating": false,
          "focused": true,
          "frame": {
            "height": 900,
            "width": 1200,
            "x": 10,
            "y": 38
          },
          "minimized": false,
          "row": 0,
          "title": "Miri",
          "visible": true,
          "window_id": 55
        }
      ]
    }
  ],
  "timestamp": 1760000000,
  "version": 1
}
```

Field summary:

- `version` (integer): Miri CLI JSON schema version (`1`).
- `timestamp` (integer): Snapshot Unix timestamp in seconds from the engine.
- `active` (object): Active display, Space, and focused window (`display_id`, `native_workspace_id`, `focused_window_id`, `focused_bundle_id`, `focused_app_name`, `focused_window_title`; nullable when absent).
- `strips` (array): One entry per tracked macOS Space strip, each with `native_workspace_id`, `active`, `shown`, and `windows`.
  A Space with no windows appears with an empty `windows` array, so its display ID is not available from that strip.
- `strips[].windows[]` (object): Tracked windows on that strip with `window_id`, `bundle_id`, `app_name`, `title`, `focused`, `floating`, `minimized`, `visible`, `display_id` (the display showing the largest part of the window, or `null` when the window overlaps no display), `column` (0-based or `null` when floating), `row` (0-based or `null` when floating), `column_active` (boolean or `null`), and `frame` (`{x, y, width, height}` or `null`).

Example using `jq` to focus the first Safari window:

```sh
window_id=$(miri query state | jq -r '.strips[].windows[] | select(.bundle_id == "com.apple.Safari") | .window_id' | head -n 1)
[ -n "$window_id" ] && miri window focus id "$window_id"
```

## Live event streaming

```sh
miri subscribe [--count <N>]
```

Streams live Miri state events as newline-delimited JSON (NDJSON), one compact JSON object per line with `"version": 1`.
Pass `--count <N>` to stop cleanly with exit `0` after receiving `N` events.
Pressing `Ctrl-C` (`SIGINT`), sending `SIGTERM`, or closing the downstream pipe (`SIGPIPE`) stops cleanly with exit `0`.
If the engine is not running or disconnects unexpectedly, `miri subscribe` exits `1`.

Events follow an allowlisted `version: 1` schema (internal HUD hold events, unknown engine events, and engine-internal fields are dropped):

| Event | Fields (in addition to `version` and `event`) |
| --- | --- |
| `window_focused` | `window_id`, `bundle_id`, `title` (each nullable). |
| `on_screen_changed` | `active` (same shape as `query active`) and `windows` (same window shape as `query on-screen`). |
| `windows_changed` | `active` (same shape as `query active`). |
| `strip_changed` | `active` (same shape as `query active`). |
| `window_title_changed` | `window_id`, `title`. |
| `display_changed` | `display_id` (nullable). |

Example printing focused bundle IDs as focus moves:

```sh
miri subscribe | jq -r --unbuffered 'select(.event == "window_focused") | .bundle_id // empty'
```

## Raycast Script Commands

Save any of the scripts below into your Raycast Script Commands directory and mark them executable (`chmod +x <script>.sh`).
If `miri` is not in Raycast's default `PATH`, replace `miri` with `/opt/homebrew/bin/miri` or `/Applications/Miri.app/Contents/Resources/bin/miri`.

### Center focused column

```sh
#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Center Focused Window
# @raycast.mode silent

# Optional parameters:
# @raycast.packageName Miri

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
miri window center
```

### Toggle Miri dock

```sh
#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Toggle Miri Dock
# @raycast.mode silent

# Optional parameters:
# @raycast.packageName Miri

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
current=$(miri settings get miri_dock | python3 -c 'import json,sys; print("false" if json.load(sys.stdin)["value"] else "true")')
miri settings set miri_dock "$current" >/dev/null
```

### Open Find a Window

```sh
#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Miri: Find a Window
# @raycast.mode silent

# Optional parameters:
# @raycast.packageName Miri

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
miri open find-window >/dev/null
```

### Show focused window summary

```sh
#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Focused Miri Window
# @raycast.mode compact

# Optional parameters:
# @raycast.packageName Miri

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
state=$(miri query active) || exit $?
python3 -c '
import json, sys
active = json.loads(sys.argv[1]).get("active", {})
app = active.get("focused_app_name") or "No focused window"
title = active.get("focused_window_title") or ""
print(f"{app}: {title}" if title else app)
' "$state"
```
