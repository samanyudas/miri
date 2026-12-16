# Initial setup (Set Up Miri)

On first launch (`initialSetupDone` unset or `-initialSetupDone NO`), Miri presents the `Set Up Miri` onboarding window guiding Accessibility permission, competing window managers, recommended strip gesture, and starting window management (`InitialSetup.swift`).

## Sub-features

- `first-launch-window`: `V relaunch --initial-setup` launches Miri with `-initialSetupDone NO` so `Set Up Miri` opens without editing `UserDefaults`.
- `setup-checks`: displays live Accessibility, Separate Spaces, and competing-manager status with macOS-version-accurate `Open System Settings` tooltips and floating Settings Guide HUD.
- `gesture-recommendation`: recommends four-finger swipe only when free of macOS gesture conflicts.
- `start-and-finish`: offers `Start Window Management` (or `Restart Engine` when failed) and dismisses cleanly on completion.

## How to get to it (user POV)

- Launch Miri before completing initial setup, or pass `-initialSetupDone NO` (`V relaunch --initial-setup`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md).

- **Launch into Set Up Miri.** Run `V relaunch --initial-setup`.
  Confirm `V ax test windows` includes `Set Up Miri`.
- **Inspect checks and controls.** Run `V ax test dump`.
  Confirm Accessibility check status and the version-specific `Open System Settings` help text appear, and confirm no text is clipped.
- **Capture visual proof (optional).** Run `V capture initial-setup --settings` to capture only Miri's own onboarding window over plain grey.
- **Restore normal mode.** Run `V relaunch` (without `--initial-setup`) and confirm `Set Up Miri` no longer opens and `V doctor` reports the engine running.

## Gotchas

- When license enforcement is active and unlicensed, `WindowPresenter` redirects `Set Up Miri` to `Activate Miri` (see [License gate](license-gate.md)).
- Never write `initialSetupDone` with `defaults write`; use `V relaunch --initial-setup` instead.
