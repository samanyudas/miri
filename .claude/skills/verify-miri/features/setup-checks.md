# Setup checks

Settings > Setup lists what Miri needs before it can manage windows.
Three checks block start: Accessibility permission, Displays have separate Spaces, and Other window managers.
Five checks only warn internally: Window-snapping apps, Stage Manager, macOS window tiling, and the four-finger and three-finger strip swipe conflicts.
Settings > Setup and the Setup review badge show only the strip swipe check matching the active `strip_gesture` setting when a built-in trackpad or Magic Trackpad is connected (so Recommended lists 3 checks when no trackpad is connected or the swipe is off, or 4 when a trackpad is connected and three or four fingers is chosen), while Diagnostics reports all 8 evaluated checks.
While waiting for setup, the Setup review badge counts only `startBlockers.count`; otherwise it counts only `.problem` rows in the visible checks (excluding `.notChecked` and `.unableToVerify`).
When Kelviq license enforcement is active and no valid license is present (`isLicenseBlockingStart`), license gating takes precedence over setup checks: `start()` and `restart()` abort early without entering `Waiting for setup` (and stop a running engine), `statusText` reads `License required` or `License check required`, and opening Settings or `V relaunch --initial-setup` redirects to `Activate Miri`.
Otherwise, a check that blocks start keeps the engine stopped at launch, from `Start Window Management`, or from `Restart Engine` (even while the engine is running, `restart()` refreshes setup, stops the engine, and enters `Waiting for setup`), and Miri starts it once the problem is gone.
Mid-session Accessibility revocation also stops a running or restarting engine (`accessibilityPollInterval` 500 ms plus `com.apple.accessibility.api`, 1 s `revocationStopTimeout`) and enters `Waiting for setup`; other blockers (`Displays have separate Spaces` and `Other window managers`) leave a running engine alone until a restart or stop/start.

## Sub-features

- `competing-manager`: a running Paneru, AeroSpace, Amethyst, or yabai shows `Quit <name> before starting Miri.` and exposes `Blocks start` as the row's `accessibilityValue` in Settings > Setup (and prepends `Blocks start.` visually in `InitialSetupView`).
  Miri finds Paneru and AeroSpace by bundle ID or process name, Amethyst by bundle ID only, and yabai by process name only ([SetupChecker.swift](../../../../Sources/MiriCore/SetupChecker.swift)).
- `snapping-app`: a running Rectangle, Loop, or Magnet shows a warning that names it, and does not block start.
  Miri finds each app by bundle ID only, so a stand-in process cannot trigger it. Open the real app, then press `Check Again`.
  To move a window without a key press, use `open -g "rectangle://execute-action?name=maximize"` or `open -g "loop://direction/maximize"`.
- `check-again`: `Check Again` reruns every check. It only refreshes the rows, and does not stop an engine that already runs.
  Whenever a strip swipe is selected (`strip_gesture != "off"`), Miri also polls macOS trackpad gesture preferences every 5 s in the background (`gesturePollInterval`, `refreshGestureSettings()`).
- `auto-start`: Miri reruns the checks every 2 s while it waits, and starts the engine without a click when no check blocks start.
  When waiting on Accessibility trust on macOS 27 (where an in-process `AXIsProcessTrusted()` cache can stay stale after re-grant), Miri probes trust out of process (`--accessibility-trust-probe`) and relaunches itself if trust is restored.
- `unreadable-setup`: `Miri Developer` supports `-miriDevSimulateUnreadableSetup YES` (`V relaunch --unreadable-setup`) to simulate unreadable setup and gesture preferences without changing macOS settings.
- `permissions`: the Accessibility row names the Privacy & Security pane for the running macOS version (`Accessibility` before macOS 27, `Device Control and Data Access` on 27.0 to 27.2, `System & App Protection Override` on 27.3+).
  Pressing `Open System Settings` for Accessibility invokes `SetupProbe.promptAccessibilityTrust()` only on macOS 27.3+ (`SettingsGuideContent.requiresAccessibilitySystemPrompt`) and skips the redundant system prompt on macOS before 27.3.
  Never change it: the command guard blocks `tccutil reset`, and the permission selftest covers it.
  Screen Recording permission is not a Setup row; Miri checks it on demand for Layout's `Slide pictures of windows` and `Show window contents on edges next to another display` switches and turns them off with an inline notice if revoked.
- `settings-guide`: pressing `Open System Settings`, `Open Trackpad Settings`, `Open Screen Recording Settings`, or `Open Login Items` opens System Settings and docks a non-activating floating guide panel (`SettingsGuideController.swift`) with a `Dismiss guide` button that auto-hides behind modal sheets and security prompts.
  For Accessibility, the guide docks below System Settings with a draggable app tile on macOS before 27.3, and above System Settings without a drag tile on 27.3+.
  Non-passing gesture checks on Settings > Setup also expose `Open Gestures`; when Three Finger Drag is on, `Three-finger strip swipe` links to Pointer Control with `Open System Settings` instead of `Open Trackpad Settings`.

## How to get to it (user POV)

- Settings > Setup.
- The Set Up Miri window on first launch, which shows the status, the checks that blocked a start, the strip swipe choice when a trackpad is connected, and `Show in Dock`.
  `V relaunch --initial-setup` shows it (and recommends four-finger swipe if `strip_gesture` is currently `off` and a trackpad is connected).
- While Miri waits for setup, `Waiting for setup` shows in the General banner (with `Cancel Automatic Start` and `Open Setup`), the Setup banner, the Settings sidebar status and footer button (`Cancel Automatic Start`), the Diagnostics `Engine` fact card, and as a warning triangle in the menu bar.
  `V ax test status` and the menu bar menu read `Waiting for setup: <title of the first blocking check>`.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.
- No real competing window manager runs. `V doctor` lists only Miri processes, so also check with `pgrep -lx yabai`.

- **Clean state and active-gesture filtering.** Run `V ax test press Setup`, then `V ax test dump`. Verify the 3 required checks (`Accessibility permission`, `Displays have separate Spaces`, `Other window managers` as `Passed`) and that Recommended lists `Window-snapping apps`, `Stage Manager`, `macOS window tiling`, plus only the strip swipe check matching `strip_gesture` in `config.toml` when a trackpad is connected (neither if `off` or no trackpad is connected).
- **Add a blocker.** Run `V standin yabai`, then `V ax test press "Check Again"`. The dump shows `Quit yabai before starting Miri. Miri leaves yabai's configuration untouched.` and `Blocks start`.
- **Check Again leaves the engine running.** Run `V ax test press General`. `V ax test status` still prints `Managing windows`.
- **Blocked start or restart.** Either press `Diagnostics` then `Restart Engine` directly while the stand-in runs, or run `V ax test press "Stop Window Management"`, wait until `V ax test status` prints `Stopped by you`, then run `V ax test press "Start Window Management"` in a separate call.
  Either way, `V ax test status` on `General` prints `Waiting for setup: Other window managers`, the General page shows `Open Setup` and `Cancel Automatic Start` (in both the banner and sidebar), the Setup page shows its `Waiting for setup` banner, Diagnostics shows `Waiting for setup` in its `Engine` fact card, and `V doctor` reports no running engine (expected exit 1).
- **Auto-start.** Stop the stand-in by its process ID, which `log.txt` records. Within 4 s a new engine runs, and the status reads `Managing windows`. On 2026-11-25, 2026-12-05, and 2026-12-12 it took about 1 s.

## Gotchas

- Never copy an Apple binary to make the stand-in. macOS kills the copy at launch with exit status 137, so the check never sees it. `V standin` compiles its own.
- A stand-in started in a tool call's background job dies when that call ends. `V standin` detaches it and records it for `V end`.
- A stand-in cannot trigger the Amethyst check, which matches only a bundle ID.
- `V ax test status` prints nothing while the Setup page shows, because that page has no status text. Press `General` first.
- `Start Window Management` shows only after the engine has exited, up to 3 s after Stop. A press of both titles in one call fails with `no element titled Start Window Management`.
- `Check Again` reads `Checked` for 2 s after a press (or until you leave the Setup page), so a second press within 2 s on Setup finds no `Check Again` button.
- The dump text is in the app's language. Run these checks without `--language`.
