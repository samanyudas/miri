# Miri CLI

Miri bundles a `miri` command-line tool for sending window-management commands and querying strip state from shell scripts, Raycast Script Commands, Alfred, Stream Deck, BetterTouchTool, or status bars.
The CLI talks directly to the running engine over Mach IPC and does not send synthetic keystrokes, so it works even when a shortcut is rebound or unbound.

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

Each app bundle's `miri` binary resolves its own `Contents/Info.plist` through symlinks and talks only to that bundle's engine Mach service:

- `Miri.app/Contents/Resources/bin/miri` connects to `io.github.samanyudas.miri.engine`.
- `Miri Developer.app/Contents/Resources/bin/miri` connects to `io.github.samanyudas.miri.dev.engine`.

There is no `--dev` flag.
When developing Miri from source, invoke `.build/app/Miri Developer.app/Contents/Resources/bin/miri` directly.

## Exit codes and semantics

| Exit code | Meaning |
| --- | --- |
| `0` | Success. For `miri window`, exit `0` means the command was sent over Mach IPC (fire-and-forget), not that window animation or focus has completed. |
| `1` | Runtime error, such as Miri not managing windows. |
| `2` | Usage or invalid-argument error (unknown command, rejected command, or invalid arguments). |

When Miri is closed, paused, unlicensed, missing Accessibility permission, or stopped because of a competing window manager, `miri` exits `1` and writes the following message to stderr:

```text
Miri is not managing windows. Open Miri to see why.
```

Because `miri window` is fire-and-forget, a script that needs updated layout geometry after sending a command should query state with `miri query state`.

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

Non-window engine commands (`quit`, `restart`, `showmenu`, `hidemenu`, `printstate`, `mouse`, `state`, `subscribe`) and dropped Paneru commands (`tabbeddisplay`, `virtual*`) are rejected with exit code `2`.

## Querying state

```sh
miri query state
```

Prints a single compact JSON document to stdout with deterministic key ordering.
Other query subcommands are not supported and exit `2`.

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

### Send column to next display

```sh
#!/bin/bash

# Required parameters:
# @raycast.schemaVersion 1
# @raycast.title Send Window to Next Display
# @raycast.mode silent

# Optional parameters:
# @raycast.packageName Miri

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
miri window nextdisplay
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
state=$(miri query state) || exit $?
python3 -c '
import json, sys
active = json.loads(sys.argv[1]).get("active", {})
app = active.get("focused_app_name") or "No focused window"
title = active.get("focused_window_title") or ""
print(f"{app}: {title}" if title else app)
' "$state"
```
