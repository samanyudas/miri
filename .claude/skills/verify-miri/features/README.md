# Miri Developer verification map

This directory is the maintained source for proving Miri Developer's user-facing behavior on the real desktop.
Read the index, then use the matching feature file as the recipe.
`V` is `.claude/skills/verify-miri/scripts/verify-miri`, run from the checkout under test.

## Baseline preconditions

- A test bundle built by `make build` in the checkout under test, or one passed with `V begin --app`.
- `V doctor` reports every line `ok`.
- `V begin --owner "<thread>"` succeeded, so this run holds the live-test lock and the test build runs.
- Management runs: the Settings status is `Managing windows`, and `managementStopped` is `0`.
- Sam's configuration keeps the default shortcuts that a recipe names. Check `[bindings]` in `~/Library/Application Support/Miri Developer/config.toml` and use the chord it lists.

## Driving conventions

- Start every recipe from the baseline. Open new fixtures for each recipe instead of reusing another recipe's windows.
- Drive only fixtures and Miri's own windows. Never focus, move, or close Sam's windows on purpose.
- Name fixtures by `fixture-N` and window ID, Settings controls by title, and shortcuts by their `config.toml` chord.
- Snapshot before the action and after each action.
- End every run with `V end`, also after a failure.

## Proof and skip reporting

- Proof is the run folder in `~/.cache/miri/verify-miri/runs/<run id>/`: `log.txt`, the snapshots, and any second view of a side effect.
- A focus or layout proof needs the engine's view and macOS's view to agree.
- Report an entry point you could not drive as skipped, with the command you tried and the unmet precondition.
  Do not report it as verified through a different entry point.
- Trackpad swipes, title-bar drags, and Space switches need Sam's hands. List them as hand checks for Sam.

## Features

| Feature | Proven by this skill |
| --- | --- |
| [Focus a window with a shortcut](focus-window-shortcut.md) | Yes, on 2026-12-12 at `main` fd967152, run `20261212-232000`: column, letter, `query state` column number, stack, focus back/forward, `Bring floating windows to front`, the Settings > Shortcuts focus rows, and dual-display focus north/south (`VX2758A-2K` display 2 above `Built-in Display` display 1). Side-by-side display focus (west/east) needs horizontally arranged displays and was last proved in run `20261104-225455`. |
| [Start, stop, and restart window management](window-management-controls.md) | Yes, on 2026-12-12 at `main` fd967152, run `20261212-232000`: every sub-feature, `windowRecoveryPending`, General `Updates` (`Developer build`), `Show Logs in Finder` from Settings, and `V capture --menu-bar`, plus 8-page `V cutoff` (`0 cut off`), but not the menu bar menu. |
| [Setup checks](setup-checks.md) | Yes, on 2026-12-12 at `main` fd967152, run `20261212-232000`: active-gesture filtering, the `yabai` stand-in, `Check Again` while managing, Waiting (General, Setup, and Diagnostics surfaces), and auto-start. |
| [Customize shortcuts](shortcut-customization.md) | Yes, on 2026-12-12 at `main` fd967152, run `20261212-232000`: remove, add, invalid-press recording persistence, action/duplicate/macOS conflicts, Escape/app-switch/`Cancel Recording` cancels, per-shortcut app exclusions, and reset. Not the search filter. |
| [New window width](new-window-width.md) | Yes, on 2026-12-12 at `main` fd967152, run `20261212-232000`, on two displays (`Built-in Display` 1 and `VX2758A-2K` 2): half width (`1021 pt`), wide opener, background opener, cross-display `ctrl+alt-n` scaling (`1021 pt` -> `1277 pt`), and the tiling-area limit (`2042 pt`). |

## Surfaces without a map entry

These user-facing surfaces have no recipe yet.
`axdo press` reaches buttons, tabs, radio buttons, and switches only, so a control marked "config" needs a `config.toml` edit as setup and a `V ax test dump` or `V snapshot` as proof.

- Configuration error: the menu line and the Settings banner with `Show Configuration File in Finder` ([Views.swift](../../../../Sources/Miri/Views.swift), [Settings.swift](../../../../Sources/MiriCore/Settings.swift)). Drivable with a broken `config.toml`.
- Diagnostics page and `Copy Diagnostics…` window ([DiagnosticsSettings.swift](../../../../Sources/Miri/DiagnosticsSettings.swift), [Views.swift](../../../../Sources/Miri/Views.swift)). Drivable with `ax press`.
- Window recovery: windows that management stops leave on screen, dimmed window brightness reset, and launch-time recovery after an interrupted session (`windowRecoveryPending`) ([WindowRestorer.swift](../../../../Sources/Miri/WindowRestorer.swift), [WindowRecovery.swift](../../../../Sources/MiriCore/WindowRecovery.swift)). Drivable with fixtures and Stop.
- License gate and License page: dedicated `Activate Miri` / `Verify your Miri license` activation gate when enforcement is active without a valid license, and Settings > `License` (`miri.page.license`, showing plan/seat details, `Copy`, `Verify`, and `Deactivate…`, or the development bypass banner) ([LicenseSettings.swift](../../../../Sources/Miri/LicenseSettings.swift), [KelviqLicense.swift](../../../../Sources/MiriCore/KelviqLicense.swift)). The Settings page is drivable with `ax press License`; the activation gate needs a build with `KelviqClientAPIKey` and no valid local license.
- Window Rules page: `Pick Window…`, `Add App Rule…`, placement/width/background/display targets, and rule removal ([WindowRulesSettings.swift](../../../../Sources/Miri/WindowRulesSettings.swift), [WindowRules.swift](../../../../Sources/MiriCore/WindowRules.swift)). Drivable with `ax press` and fixtures.
- `Find a Window` picker: global shortcut (`[miri].find_window_shortcut`) and menu bar `Find a Window…` ([WindowPicker.swift](../../../../Sources/Miri/WindowPicker.swift), [WindowSearch.swift](../../../../Sources/MiriCore/WindowSearch.swift)). Drivable with `V key` when bound, though `axdo` cannot type into its search field.
- Layout page: gaps, width presets, `Animate window movement`, `Slide pictures of windows`, `When a window closes, focus` (`Left` / `Right`), `Dim unfocused windows` (amount and floating/PiP toggle), windows per stack, maximized window side, `Show Miri dock` (placement, visibility, hide delay, dim when inactive), `Display changes` (`When displays change` and `Reuse layout on a new display`), and the shared-edge switch ([LayoutSettings.swift](../../../../Sources/Miri/LayoutSettings.swift), [MiriDockController.swift](../../../../Sources/Miri/MiriDockController.swift)). Config and `ax press`. `Slide pictures of windows` and the shared-edge switch need Screen Recording permission; the shared-edge switch and display-change policies also need two displays.
- General page: `Launch at login` (with Login Items status notice), `Updates` (`Developer build` notice in `Miri Developer`, Sparkle 2 controls and menu bar `Check for Updates…` in direct release installs, or `Managed by Homebrew` with `Copy Command` in Cask installs), `Focus window under pointer`, `Move the pointer to windows that Miri focuses`, and `Show in Dock` ([GeneralSettings.swift](../../../../Sources/Miri/GeneralSettings.swift), [AppUpdater.swift](../../../../Sources/Miri/AppUpdater.swift), [AppUpdates.swift](../../../../Sources/MiriCore/AppUpdates.swift), [LoginItem.swift](../../../../Sources/MiriCore/LoginItem.swift)). Never drive `Launch at login`, which changes Sam's login items.
  `Show in Dock` is drivable with `ax press "Show in Dock"`, and each press writes `show_in_dock` to `config.toml`.
- Floating System Settings guide panel: docked guide shown when opening Accessibility, Trackpad, Screen Recording, or Login Items from Settings or Set Up Miri ([SettingsGuideController.swift](../../../../Sources/Miri/SettingsGuideController.swift), [SettingsGuide.swift](../../../../Sources/MiriCore/SettingsGuide.swift)). Drivable when a non-passing check or notice button is visible.
- Menu bar icon animation: Strip Uncouple & Lock transition on Start and Stop ([MenuIconAnimator.swift](../../../../Sources/Miri/MenuIconAnimator.swift), [MenuIconAnimation.swift](../../../../Sources/MiriCore/MenuIconAnimation.swift)). Drivable with `V capture --menu-bar` and `V record start --menu-bar`.
- Gestures page and `Test Gesture…` ([GestureSettings.swift](../../../../Sources/Miri/GestureSettings.swift)). The test needs Sam's trackpad.
- Liquid Glass drag feedback (`vendor/paneru/`). Needs Sam's hands for real window drags.
- Initial setup, the Set Up Miri window on first launch ([InitialSetup.swift](../../../../Sources/Miri/InitialSetup.swift)). `V relaunch --initial-setup` shows it, and `V relaunch` closes it again.
- `Send Feedback…` on the Diagnostics page and in the menu bar menu ([DiagnosticsSettings.swift](../../../../Sources/Miri/DiagnosticsSettings.swift), [Views.swift](../../../../Sources/Miri/Views.swift), [Diagnostics.swift](../../../../Sources/MiriCore/Diagnostics.swift)). It opens Sam's email app addressed to `support@miriwm.app`, so press it only when that is the test.
- Translated interface text ([Localizable.xcstrings](../../../../Localization/Localizable.xcstrings)). `V relaunch --language <code>` and `V cutoff` check that the text of one language fits across all eight Settings pages.
- The menu bar menu ([Views.swift](../../../../Sources/Miri/Views.swift)). `axdo` cannot open it. [Start, stop, and restart](window-management-controls.md) has the System Events route.
