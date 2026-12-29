# Start, stop, and restart window management

The person using Miri starts, stops, and restarts window management from the Settings window or the menu bar menu, and stops it with the Stop shortcut.
The status line says what the engine does, and Miri remembers a Stop across launches.

## Sub-features

- `stop`: `Stop Window Management` stops the engine, and the status reads `Stopped manually`.
- `start`: `Start Window Management` starts it, and the status reads `Managing windows`.
- `restart`: `Restart Engine` replaces the engine process.
- `stop-shortcut`: ⌃⌥Q stops window management from any app that does not exclude it. After a Stop, the shortcut does nothing until Start.
  Setting `[miri].stop_shortcut = []` disables it, and engine `[bindings]` take precedence over `[miri].stop_shortcut`.
- `saved-stop`: after a Stop, the next launch leaves windows unmanaged until Start.
- `crash-limit`: after 3 engine crashes within five minutes, the status reads `Stopped after engine failures`, with the reason `The engine stopped unexpectedly 3 times within five minutes. Miri stopped restarting it.`
- `waiting`: while a setup check blocks start, the status reads `Waiting for setup: <check title>`, and `Cancel Automatic Start` shows where Start would be. It stops Miri as `Stop Window Management` does. [Setup checks](setup-checks.md) drives it.
- `license-gate`: when Kelviq license enforcement is active (release builds, or `Miri Developer` builds with `KelviqClientAPIKey` from `.env.local` or `KELVIQ_CLIENT_API_KEY` in the environment without `MIRI_SKIP_LICENSE=1`) and no valid local license passes validation (`isLicenseBlockingStart`), `start()` and `restart()` refuse to launch the engine (and stop it if running or restarting), `statusText` reads `License required` or `License check required` (unless `engineState` is `.failed`), deactivating or revoking stops the engine, and `WindowPresenter.show(_:)` redirects Settings, Diagnostics, and Set Up Miri to `Activate Miri`.
- `menu-icon`: the menu bar icon animates between managing and stopped (Strip Uncouple & Lock, or a fade under Reduce Motion) and switches to a warning triangle when failed or waiting for setup (suppressed in `.stopped` whenever `isLicenseBlockingStart` is true).
  Stopping, restarting, or failing also tears down the Miri dock and resets dimmed window brightness; running sets `windowRecoveryPending = true` in `UserDefaults`, every engine exit (plus `start()` and Accessibility re-grant) runs `WindowRestorer.recover()` and clears `windowRecoveryPending` when Accessibility is trusted, and relaunching after an interrupted session or orphaned engine recovers stranded windows on launch.

## How to get to it (user POV)

- The Settings sidebar button, on every page. It reads `Stop Window Management`, `Start Window Management`, `Cancel Automatic Start`, or `Restart Engine`, the same titles as the page and menu buttons.
- Settings > General: the banner buttons while management is paused, waiting for setup, or failed, plus the `Updates` section (`Developer build` in `Miri Developer`, Sparkle 2 controls in direct release builds, or Homebrew upgrade command in Cask installs).
- Settings > Diagnostics: `Restart Engine` while the engine runs or restarts (disabled while restarting), in the failure banner after it failed, and `Show Logs in Finder` in the `Engine log` header at all times.
- Set Up Miri (`InitialSetupView`): `Start Window Management` when stopped with no blockers, or `Restart Engine` when failed.
- The menu bar popover, which Sam's bar manager hides on this Mac.
  When licensed (or with enforcement bypassed), it shows the app logo, live status, a master `Window management` switch (`miri.menu.toggle`), contextual warning/failure cards (a configuration-error card showing `Configuration error on line N: …` or `Configuration error: …` with `View Error…`, plus failure, start-blocker, and setup-review cards with `Restart Engine`, `Open Settings…` for Accessibility blockers, or `Open Setup`), `Find a Window…` (`miri.menu.find_window`, disabled when the engine is not running), `Window Overview` (`miri.menu.overview`, disabled when the engine is not running), `Settings…` (`miri.menu.settings`), a `More options` menu (`miri.menu.more`, holding `Restart Engine`, `Setup Checker…`, `Cancel Automatic Start` while stopped with start blockers, `Show Logs in Finder` when failed, `Review Diagnostics…`, Sparkle `Check for Updates…` on direct release builds, and `Send Feedback…`), and `Quit Miri` (`miri.menu.quit`).
  When `isLicenseBlockingStart` is true, it collapses to `statusText`, `Activate Miri…` (`miri.menu.activate`), and `Quit Miri` (`miri.menu.quit`).
- The Stop shortcut, ⌃⌥Q unless `[miri].stop_shortcut` sets another chord or `[]`, unregistered while an excluded app is frontmost.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md).
- Settings is open through `V settings` (`V settings` logs `status not shown on this page` if Settings reopens on Setup, Layout, Window Rules, Shortcuts, Diagnostics, or License).

- **Show General.** Run `V ax test press General`. Then `V ax test status` prints `Managing windows`.
- **Watch.** Start `V watch 90` in the background, with its output in a file, so it logs every engine `start` and `exit` during the steps below.
- **Restart.** Run `V ax test press Diagnostics "Restart Engine"`. The watch log shows the old engine's `exit` and a new engine's `start`. Switch back with `V ax test press General` before reading status, because Diagnostics does not expose `miri.status`.
- **Stop shortcut.** Run `V key ctrl+alt-q`.
  The status on General reads `Stopped manually`, the watch log shows the engine's `exit`, and `defaults read io.github.samanyudas.miri.dev managementStopped` prints `1`.
  Only `Start Window Management` shows as the management action.
  Press ⌃⌥Q again: nothing changes, and no engine starts.
- **Start.** Run `V ax test press "Start Window Management"`. The status returns to `Managing windows`, the watch log shows a new engine, and `managementStopped` prints `0`.
- **Stop.** Run `V ax test press "Stop Window Management"`.
  Within 4 s, `V ax test status` prints `Stopped manually`, and `managementStopped` prints `1`.
- **Saved Stop.** While stopped, run `V relaunch`.
  It logs `relaunched test build pid <n> with no engine`, and `V doctor` shows no engine.
  Run `V settings`, press `General`, and check that the status reads `Stopped manually`.
  Then press `Start Window Management`.
- **Crash limit.** Kill only the test engine three times, about 3 s apart, with `kill -9 <engine pid>`. Take each process ID from `V doctor`, or from `ps -axo pid=,comm=` where the executable is `<test bundle>/Contents/Helpers/miri-engine`. The status reads `Stopped after engine failures`, the General banner shows the reason with `Restart Engine` and `Show Logs in Finder`, and the sidebar button reads `Restart Engine`.
- **Show logs.** In the failed state, list the Finder window IDs, then press `Show Logs in Finder` in Settings > General. Finder becomes the frontmost app, with a new `Logs` window and `engine.log` selected. Close only the Finder window whose ID is new.
  [#534](https://github.com/samanyudas/miri/issues/534) fixed Finder activation from the menu bar menu (`SetupProbe.revealInFinder`), so Finder opening behind another app is a regression.
- **Recover.** Press `Restart Engine`. The status reads `Managing windows`.
- **Menu bar icon (optional).** Run `V capture menu-bar-icon --menu-bar` (or `V record start menu-bar-toggle --menu-bar` around Stop and Start) to capture only Miri's own menu bar status item.

## Gotchas

- For timed sequences, press several buttons in one call, such as `V ax test press "Stop Window Management" "Restart Engine"`. Separate calls add about 100 ms each. `axdo` looks for each title again after the previous press, so `V ax test press General "Stop Window Management"` works from another page.
  A button that shows only after the engine exits, such as `Start Window Management` after Stop, needs its own call once the status reads `Stopped manually`.
- `V settings` and `V ax test status` print the status text that Settings marks with the accessibility identifier `miri.status`, on the page that shows. Settings reopens on the last page, which can be Gestures, whose status reads `Off until tested: not tested yet`. Press `General` before you read the status.
- Never find the engine by matching a whole command line. A shell whose command holds the engine path matches too, and a `kill` then stops that shell.
- Quit the test build with `kill -TERM <test pid>` for a timed quit. `osascript quit` arrived 3.8 s late in the #234-#236 run.
- [#234](https://github.com/samanyudas/miri/issues/234), [#235](https://github.com/samanyudas/miri/issues/235), and [#236](https://github.com/samanyudas/miri/issues/236) closed on 2026-11-01.
  Stop right after Restart now keeps Miri stopped, Restart clears a saved Stop, and Restart while a setup check blocks start shows `Waiting for setup: <check title>`.
  Report any of the old results as a regression.
- Every engine restart re-applies the window session and can move Sam's windows. Keep these rounds short.
- The guard blocks `defaults write`. Clear a saved Stop with `Start Window Management` before `V end`. Never end a run while stopped when the previous build shares the same bundle ID: the previous build reads the same saved Stop and starts no engine, so Sam's windows stay unmanaged. When swapping from `/Applications/Miri.app` (`io.github.samanyudas.miri`) to `Miri Developer.app` (`io.github.samanyudas.miri.dev`), each bundle has its own `managementStopped` default.
- `V capture <label> --notice` captures the open popover or the clash banner alone, also while the engine is stopped. It also captures the System Settings guide, and fails when more than one of the three is open.
  Click the icon at the center of the frame that `~/.cache/miri/verify-miri/tools/axdo <test pid> menu-bar` prints to open or close the popover. The popover stays open after its `Restart Engine` button.
- The menu bar popover opens through System Events as `menu bar item 1 of menu bar 2` of the test app's process, even while the bar manager hides it, and exposes `miri.menu.toggle`, `miri.menu.find_window`, `miri.menu.overview`, `miri.menu.settings`, `miri.menu.more`, `miri.menu.quit`, `miri.menu.restart`, `miri.menu.allow`, `miri.menu.setup`, and `miri.menu.activate` to `V ax test`.
  A System Events click on a popover control does not always activate Miri in front of another app; to check frontmost activation, click its center with a mouse event posted at the HID event tap.
