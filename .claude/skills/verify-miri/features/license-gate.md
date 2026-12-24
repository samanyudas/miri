# License gate and License page

Miri supports Kelviq lifetime license activation, 14-day offline lease verification, seat deactivation, and a development bypass when built without a `KelviqClientAPIKey` or with `MIRI_SKIP_LICENSE=1`.
When enforcement is active without a valid license, `Activate Miri` blocks engine start and redirects Settings and initial setup to the activation gate (`LicenseSettings.swift`, `LicenseManager.swift`, `KelviqLicense.swift`).

## Sub-features

- `settings-license-page`: Settings > `License` (`miri.page.license`) renders the stored license whenever `storedLicense != nil`: a hero card with a strip picture (one column per Mac), the status (`License active`, or `License check required` when a bypassed build holds a lapsed license, followed by `SANDBOX` for a sandbox license), the plan name, seat usage, and customer email, then a `License` section (masked key with `Copy`, `Last verified` with `Verify`) and a `This Mac` section (`Deactivate…`).
  When `storedLicense == nil` in a bypassed build, it renders the `Development mode (license check bypassed)` banner.
- `activation-gate`: when built with `.env.local` (`KelviqClientAPIKey`) or `KELVIQ_CLIENT_API_KEY` and no valid local license, `Activate Miri` shows the key field (`MIR-XXXX-XXXX-XXXX`), `Paste`, `Activate` (disabled until the key starts with `MIR`), inline prefix validation (`License keys start with MIR.`), tier checkout cards (`1 Mac`, `3 Macs`, `5 Macs`, `20 Macs`), and `Quit Miri`.
- `lease-expiry`: when a stored license exceeds the 14-day offline lease window, the gate title changes to `Verify your Miri license` with the masked key notice, a `Verify Now` action, and `Use a different license key` instead of the activation form.
- `deactivation`: pressing `Deactivate…` asks `Deactivate Miri on this Mac?` with `Deactivate` and `Cancel`, stopping window management and clearing the local hardware-sealed record.

## How to get to it (user POV)

- Settings > `License` (`miri.page.license`).
- Launch a license-enforced build without a valid local license (opens `Activate Miri`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.

- **Developer bypass mode (default `make build` without `.env.local` or with `MIRI_SKIP_LICENSE=1`).** Run `V settings`, then `V ax test press miri.page.license`.
  Confirm `V ax test dump` shows either `Development mode (license check bypassed)` + `No license key is stored.` (when no `license.dat` is stored) or the license page (a status with `SANDBOX`, `Copy`, `Verify`, `Deactivate…`, when a sandbox `license.dat` already exists), while `V query active` confirms window management is unblocked.
- **License-enforced activation gate (only on a build compiled with `KelviqClientAPIKey` and no active local license).** End any active run first with `V end --owner "<thread>"`; this step replaces the baseline `V begin`.
  Run `V begin --owner "<thread>" --app <enforced-bundle>` and expect it to exit 1 with `started no engine within 15 s` (because the gate intentionally blocks engine startup).
  `V begin` still holds the live-test lock, backs up Sam's state, quits Sam's build, and records `test_pid` before waiting for the engine, so inspect the gated `Activate Miri` window with `V ax test dump`.
  Run `V ax test set-value "MIR-XXXX-XXXX-XXXX" "BAD-1234"` and confirm `V ax test dump` displays `License keys start with MIR.` (`axdo dump` does not print `AXEnabled`, so verify the validation message rather than disabled state in `dump`).
  Run `V ax test set-value "MIR-XXXX-XXXX-XXXX" ""` to clear the field, then finish with `V end --owner "<thread>"` to quit the enforced bundle and restore Sam's build.
- **Active license page (when a valid sandbox license is stored).** Press `miri.page.license` and confirm `V ax test dump` shows `Copy`, `Verify`, and `Deactivate…`.
  Press `Copy` and confirm transient feedback; press `Verify` and confirm the status notice updates without stopping the engine.
  Do not press `Deactivate` on Sam's real license without explicit approval.

## Gotchas

- `V begin --app <enforced-bundle>` exits 1 with `started no engine within 15 s` when a license-enforced build has no valid license (because the gate intentionally prevents engine startup), but `launch_app(record=True)` saves `test_pid` and keeps the live-test lock active before waiting; continue with `V ax test` and always run `V end --owner "<thread>"` afterward.
  Never launch an enforced build directly without `V begin`, and never commit `.env.local` or real license keys.
- Never press `Deactivate` on a real production or Sam-owned sandbox seat unless explicitly testing deactivation with a disposable sandbox key.
- Tier checkout buttons open external browser URLs (`kelviq.com`), so inspect their labels in `V ax test dump` rather than clicking them during automated runs.
