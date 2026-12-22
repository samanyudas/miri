# Initial setup (Set Up Miri)

On first launch (`initialSetupDone` unset or `-initialSetupDone NO`), Miri presents the floating `Set Up Miri` onboarding window showing window-management status, active start blockers (when any exist), strip swipe selection (plus an optional `Swipe test` when macOS gesture settings are unreadable and unverified), `Show in Dock`, and `Done` (`InitialSetup.swift`, `WindowPresenter.swift`).

## Sub-features

- `first-launch-window`: `V relaunch --initial-setup` launches Miri with `-initialSetupDone NO` so `Set Up Miri` opens without editing `UserDefaults`.
- `start-blockers`: renders `SetupCheckItem` rows only for active `model.startBlockers` (`.problem` checks among Accessibility, Separate Spaces, and competing window managers).
  Checks with a `settingsURL` (Accessibility and Separate Spaces, not competing window managers) show macOS-version-accurate `Open System Settings` buttons/tooltips and open the floating Settings Guide HUD.
  On a healthy baseline with no start blockers, no `SetupCheckItem` row or `Open System Settings` button renders.
- `gesture-recommendation`: `WindowPresenter.applyLicenseGate(.allowed)` calls `recommendStripGesture()`, which sets `strip_gesture = .four` whenever a built-in trackpad or Magic Trackpad is connected and `strip_gesture` is currently `.off`; when no trackpad is connected, it leaves `strip_gesture = .off` and `InitialSetupView` omits the `Strip swipe` section.
  When a trackpad is connected, `GestureState.evaluate` surfaces `StripSwipeConflictRow` if a macOS conflict exists, or `Swipe test` (`Test Gesture…`) when gesture settings are unreadable (`V relaunch --initial-setup --unreadable-setup`) and no saved gesture verification matches the current fingers, direction, and environment.
- `dock-and-finish`: includes `Show in Dock`, shows `Start Window Management` only when stopped with no blockers (or `Restart Engine` when failed), and marks `initialSetupDone = true` when the user clicks `Done` or closes the window.
  Also mounts `ConfigurationIssueNotice` if `config.toml` has an error.

## How to get to it (user POV)

- Launch Miri before completing initial setup, or pass `-initialSetupDone NO` (`V relaunch --initial-setup`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md).

- **Launch into Set Up Miri on a healthy baseline.** Run `V relaunch --initial-setup`.
  Confirm `V ax test windows` includes `Set Up Miri` (`layer=3`).
  Run `V ax test dump` and confirm `Welcome to Miri`, `Managing windows`, `Show in Dock`, and `Done` appear (and no `Open System Settings` row renders when `startBlockers` is empty).
- **Exercise unreadable-setup Swipe test row (optional).** Run `V relaunch --initial-setup --unreadable-setup` and confirm `V ax test dump` shows `Swipe test` and `Test Gesture…` (when no saved gesture verification matches the current fingers, direction, and environment).
- **Exercise a live start blocker row (optional).** Start `V standin yabai`, run `V relaunch --initial-setup`, and confirm `V ax test dump` shows `Waiting for setup` and `Other window managers` (`Blocks start`).
  Stop the stand-in afterward.
- **Capture visual proof (optional).** Run `V capture initial-setup --settings` to capture only Miri's own onboarding window over plain grey.
- **Restore normal mode.** Run `V relaunch` (without `--initial-setup`) and confirm `Set Up Miri` no longer opens and `V doctor` reports the engine running.

## Gotchas

- When license enforcement is active and unlicensed, `WindowPresenter` redirects `Set Up Miri` to `Activate Miri` (see [License gate](license-gate.md)).
- Never write `initialSetupDone` with `defaults write`; use `V relaunch --initial-setup` instead.
