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
| [Focus a window with a shortcut](focus-window-shortcut.md) | Yes, on 2026-12-05 at `main` 106f2149, run `20261205-230921`: column, letter, `query state` column number, stack, focus back/forward, `Bring floating windows to front`, and the Settings > Shortcuts focus rows. Direct display focus needs two displays, so it was last proved on 2026-11-05 at `main` c4ba432e, run `20261105-160539` (above and below), and in run `20261104-225455` (left and right). |
| [Start, stop, and restart window management](window-management-controls.md) | Yes, on 2026-12-05 at `main` 106f2149, run `20261205-230921`: every sub-feature, `Show Logs in Finder` from Settings, and `V capture --menu-bar`, but not the menu bar menu. |
| [Setup checks](setup-checks.md) | Yes, on 2026-12-05 at `main` 106f2149, run `20261205-230921`: active-gesture filtering, the `yabai` stand-in, `Check Again` while managing, Waiting (General and Setup banners), and auto-start. |
| [Customize shortcuts](shortcut-customization.md) | Yes, on 2026-12-05 at `main` 106f2149, runs `20261205-230921` and `20261205-231510`: remove, add, invalid-press recording persistence, action/duplicate/macOS conflicts, Escape/app-switch/`Cancel Recording` cancels, per-shortcut app exclusions, and reset. Not the search filter. |
| [New window width](new-window-width.md) | Yes, on 2026-12-05 at `main` 106f2149, run `20261205-230921`, on one display: half width, a wide opener, a background opener, and the tiling-area limit. The other-display steps need two displays and were last proved on 2026-11-10 at `main` 547f9777, run `20261110-180854`. |

## Surfaces without a map entry

These user-facing surfaces have no recipe yet.
`axdo press` reaches buttons, tabs, radio buttons, and switches only, so a control marked "config" needs a `config.toml` edit as setup and a `V ax test dump` or `V snapshot` as proof.

- Configuration error: the menu line and the Settings banner with `Show Configuration File in Finder` ([Views.swift](../../../../Sources/Miri/Views.swift), [Settings.swift](../../../../Sources/MiriCore/Settings.swift)). Drivable with a broken `config.toml`.
- Diagnostics page and `Copy Diagnostics…` window ([SettingsPages.swift](../../../../Sources/Miri/SettingsPages.swift), [Views.swift](../../../../Sources/Miri/Views.swift)). Drivable with `ax press`.
- Window recovery: windows that management stops leave on screen and dimmed window brightness reset ([WindowRestorer.swift](../../../../Sources/Miri/WindowRestorer.swift)). Drivable with fixtures and Stop.
- Window Rules page: `Pick Window…`, `Add App Rule…`, placement/width/background/display targets, and rule removal ([WindowRulesSettings.swift](../../../../Sources/Miri/WindowRulesSettings.swift), [WindowRules.swift](../../../../Sources/MiriCore/WindowRules.swift)). Drivable with `ax press` and fixtures.
- `Find a Window` picker: global shortcut (`[miri].find_window_shortcut`) and menu bar `Find a Window…` ([WindowPicker.swift](../../../../Sources/Miri/WindowPicker.swift), [WindowSearch.swift](../../../../Sources/MiriCore/WindowSearch.swift)). Drivable with `V key` when bound, though `axdo` cannot type into its search field.
- Layout page: gaps, width presets, `Animate window movement`, `Slide pictures of windows`, `When a window closes, focus` (`Left` / `Right`), `Dim unfocused windows` (amount and floating/PiP toggle), windows per stack, maximized window side, `Show Miri dock` (placement, visibility, hide delay, dim when inactive), `Display changes` (`When displays change` and `Reuse layout on a new display`), and the shared-edge switch ([SettingsPages.swift](../../../../Sources/Miri/SettingsPages.swift), [MiriDockController.swift](../../../../Sources/Miri/MiriDockController.swift)). Config and `ax press`. `Slide pictures of windows` and the shared-edge switch need Screen Recording permission; the shared-edge switch and display-change policies also need two displays.
- General page: `Launch at login` (with Login Items status notice), `Focus window under pointer`, `Move the pointer to windows that Miri focuses`, and `Show in Dock` ([SettingsPages.swift](../../../../Sources/Miri/SettingsPages.swift), [LoginItem.swift](../../../../Sources/MiriCore/LoginItem.swift)). Never drive `Launch at login`, which changes Sam's login items.
  `Show in Dock` is drivable with `ax press "Show in Dock"`, and each press writes `show_in_dock` to `config.toml`.
- Floating System Settings guide panel: docked guide shown when opening Accessibility, Trackpad, Screen Recording, or Login Items from Settings or Set Up Miri ([SettingsGuideController.swift](../../../../Sources/Miri/SettingsGuideController.swift), [SettingsGuide.swift](../../../../Sources/MiriCore/SettingsGuide.swift)). Drivable when a non-passing check or notice button is visible.
- Menu bar icon animation: Strip Uncouple & Lock transition on Start and Stop ([MenuIconAnimator.swift](../../../../Sources/Miri/MenuIconAnimator.swift), [MenuIconAnimation.swift](../../../../Sources/MiriCore/MenuIconAnimation.swift)). Drivable with `V capture --menu-bar` and `V record start --menu-bar`.
- Gestures page and `Test Gesture…` ([GestureSettings.swift](../../../../Sources/Miri/GestureSettings.swift)). The test needs Sam's trackpad.
- Liquid Glass drag feedback (`vendor/paneru/`). Needs Sam's hands for real window drags.
- Initial setup, the Set Up Miri window on first launch ([InitialSetup.swift](../../../../Sources/Miri/InitialSetup.swift)). `V relaunch --initial-setup` shows it, and `V relaunch` closes it again.
- `Send Feedback…` on the Diagnostics page and in the menu bar menu ([SettingsPages.swift](../../../../Sources/Miri/SettingsPages.swift), [Views.swift](../../../../Sources/Miri/Views.swift)). It opens GitHub in Sam's browser, so press it only when that is the test.
- Translated interface text ([Localizable.xcstrings](../../../../Localization/Localizable.xcstrings)). `V relaunch --language <code>` and `V cutoff` check that the text of one language fits across all seven Settings pages.
- The menu bar menu ([Views.swift](../../../../Sources/Miri/Views.swift)). `axdo` cannot open it. [Start, stop, and restart](window-management-controls.md) has the System Events route.
