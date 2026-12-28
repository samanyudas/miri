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
| [Focus a window with a shortcut](focus-window-shortcut.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: column arrows/HJKL, stack up/down/unstack, `Bring floating windows to front` + float directional isolation, and all 9 Settings > Shortcuts focus rows (including `Focus floating window`). Dual-display focus north/south was last proved on 2026-12-12 (`20261212-232000`) and side-by-side west/east in `20261104-225455`. |
| [Start, stop, and restart window management](window-management-controls.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: Stop shortcut + no-op repeat, Start, Stop button, saved Stop across `V relaunch`, `windowRecoveryPending` `1 -> 0 -> 1`, and 8-page `V cutoff` (`0 cut off`). Crash-limit and `V capture --menu-bar` were last proved in `20261212-232000`. |
| [Setup checks](setup-checks.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `yabai` stand-in detection, `Check Again` leaving running engine active, Diagnostics `Restart Engine` stopping into `Waiting for setup: Other window managers`, and automatic recovery when `yabai` exits. |
| [Customize shortcuts](shortcut-customization.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: remove (`Remove ⌃⌥H`), invalid-press recording persistence + Escape cancel, cross-action conflict, add, and search filter (`maximize` -> `Maximize or restore window` + `Clear Search`). Per-shortcut app exclusions and Reset were last proved in `20261212-232000`. |
| [New window width](new-window-width.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: half width (`1277 pt` on display 3), wide focused and background openers (`1277 pt`), and `[miri].new_window_width = "app"` tiling-area clamp (`2554 pt`) with zero configuration errors. Cross-display `ctrl+alt-n` scaling was last proved in `20261212-232000`. |
| [Window Rules](window-rules.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `Pick Window…` (`Float once` -> `Float Once` with empty config diff), Float rule save (`[windows.miri-rule-3]` unquoted + live reload), and manual override preservation when the rule is removed. |
| [Miri dock](miri-dock.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `Always visible` (`layer=1001` HUD panel), `Top left` placement + frame move, `Dim dock when inactive`, `Contextual peek` hide and strip-reorder reveal, and clean teardown via `Show Miri dock`. |
| [Layout settings](layout.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `Width presets` valid edit + inline validation error (`bad`), `Always center`, `focus_on_close` (`Right`), `Focused window border` (`[decorations.active.border]`), and `Dim unfocused windows` (`[decorations.inactive.dim].opacity`). |
| [Window recovery](window-recovery.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `scripts/test-window-recovery.sh` (`strandedNeededRecovery: true`, `recoveredIsReachable: true`, `summary: {"moved": 1, "checked": 1}`) and live `windowRecoveryPending` Stop/Start transitions. |
| [License gate and License page](license-gate.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: Settings > `License` (`SANDBOX` header pill, stored sandbox license card with `Verify` / `Deactivate…`, unblocked engine). Enforced `Activate Miri` gate requires a `.env.local` build without a stored license (`verified-unreachable` on default bypass build). |
| [Configuration error](configuration-error.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `invalid-toml` (`Line 130: Expected a key`), `invalid-value` (`miri.inner_gap` range message), preserved running engine, and automatic banner clear via `ConfigurationWatcher`. |
| [Find a Window](find-a-window.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: global shortcut launch, Escape cancel, `ax set-value` narrowing (`"fixture 1"`), Return focus jump to `fixture-1` (engine + macOS agree), and picker close. |
| [Window overview](window-overview.md) | Yes, on 2026-12-28 on branch `feat/window-overview-809`, run `20261228-135500`: open, choose, click, Escape, stacks, the shelf, pictures on and off, animations off, an engine kill while open, both Setup clash texts, and German. The trackpad swipe and VoiceOver speech need Sam. |
| [Diagnostics](diagnostics.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: engine facts (`Running`, PID, display count), standalone `Copy Diagnostics` window (`## Miri diagnostics`, `Refresh`, `Copy and Open Bug Report…`, `Copy to Clipboard`), `cmd-w` close, and 8-page `V cutoff` (`0 cut off`). |
| [Initial setup (Set Up Miri)](initial-setup.md) | Yes, on 2026-12-19 at `main` 745f0c72, run `20261219-102140`: `V relaunch --initial-setup` (`Welcome to Miri`, `Managing windows`, `Show in Dock`, `Done`, no blocker rows when healthy) and `V relaunch --initial-setup --unreadable-setup` (`Swipe test`, `Test Gesture…`). |

## Surfaces without a map entry

These user-facing surfaces have no recipe yet.
`axdo press` reaches buttons, tabs, radio buttons, and switches, and `axdo set-value` edits text/search fields; controls marked "config" still need a `config.toml` edit as setup and a `V ax test dump` or `V snapshot` as proof.

- General page: `Launch at login` (with Login Items status notice), `Updates` (`Developer build` notice in `Miri Developer`, Sparkle 2 controls and menu bar `Check for Updates…` in direct release installs, or `Managed by Homebrew` with `Copy Command` in Cask installs), `Focus window under pointer`, `Move the pointer to windows that Miri focuses`, and `Show in Dock` ([GeneralSettings.swift](../../../../Sources/Miri/GeneralSettings.swift), [AppUpdater.swift](../../../../Sources/Miri/AppUpdater.swift), [AppUpdates.swift](../../../../Sources/MiriCore/AppUpdates.swift), [LoginItem.swift](../../../../Sources/MiriCore/LoginItem.swift)). Never drive `Launch at login`, which changes Sam's login items.
  `Show in Dock` is drivable with `ax press "Show in Dock"`, and each press writes `show_in_dock` to `config.toml`.
- Floating System Settings guide panel: docked guide shown when opening Accessibility, Trackpad, Screen Recording, or Login Items from Settings or Set Up Miri ([SettingsGuideController.swift](../../../../Sources/Miri/SettingsGuideController.swift), [SettingsGuide.swift](../../../../Sources/MiriCore/SettingsGuide.swift)). Drivable when a non-passing check or notice button is visible.
- Menu bar icon animation: Strip Uncouple & Lock transition on Start and Stop ([MenuIconAnimator.swift](../../../../Sources/Miri/MenuIconAnimator.swift), [MenuIconAnimation.swift](../../../../Sources/MiriCore/MenuIconAnimation.swift)). Drivable with `V capture --menu-bar` and `V record start --menu-bar`.
- Gestures page and `Test Gesture…` ([GestureSettings.swift](../../../../Sources/Miri/GestureSettings.swift)). The test needs Sam's trackpad.
- Liquid Glass drag feedback (`vendor/paneru/`). Needs Sam's hands for real window drags.
- `Send Feedback…` on the Diagnostics page and in the menu bar menu ([DiagnosticsSettings.swift](../../../../Sources/Miri/DiagnosticsSettings.swift), [Views.swift](../../../../Sources/Miri/Views.swift), [Diagnostics.swift](../../../../Sources/MiriCore/Diagnostics.swift)). It opens Sam's email app addressed to `support@miriwm.app`, so press it only when that is the test.
- Translated interface text ([Localizable.xcstrings](../../../../Localization/Localizable.xcstrings)). `V relaunch --language <code>` and `V cutoff` check that the text of one language fits across all eight Settings pages.
- The menu bar menu ([Views.swift](../../../../Sources/Miri/Views.swift)). `axdo` cannot open it. [Start, stop, and restart](window-management-controls.md) has the System Events route.
