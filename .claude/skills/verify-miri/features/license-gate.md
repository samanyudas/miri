# License gate and License page

Miri supports Kelviq lifetime license activation, 14-day offline lease verification, seat deactivation, and a development bypass when built without a `KelviqClientAPIKey` or with `MIRI_SKIP_LICENSE=1`.
When enforcement is active without a valid license, `Activate Miri` blocks engine start and redirects Settings and initial setup to the activation gate (`LicenseSettings.swift`, `LicenseManager.swift`, `KelviqLicense.swift`).

## Sub-features

- `settings-license-page`: Settings > `License` (`miri.page.license`) shows either the active license hero card (plan name, customer email, seat usage, masked key with `Copy`, `Verify`, `Deactivate…`, and `Sandbox` pill in sandbox builds) or the `Development mode (license check bypassed)` banner.
- `activation-gate`: when built with `.env.local` (`KelviqClientAPIKey`) and no valid local license, `Activate Miri` shows the key field (`MIR-XXXX-XXXX-XXXX`), `Paste`, `Activate` (disabled until the key starts with `MIR`), inline prefix validation (`License keys start with MIR.`), tier checkout cards (`1 Mac`, `3 Macs`, `5 Macs`, `20 Macs`), and `Quit Miri`.
- `lease-expiry`: when a stored license exceeds the 14-day offline lease window, the gate displays the masked key expiry notice and a `Verify` action instead of the activation form.
- `deactivation`: pressing `Deactivate…` asks `Deactivate Miri on this Mac?` with `Deactivate` and `Cancel`, stopping window management and clearing the local hardware-sealed record.

## How to get to it (user POV)

- Settings > `License` (`miri.page.license`).
- Launch a license-enforced build without a valid local license (opens `Activate Miri`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.

- **Developer bypass mode (default `make build` without `.env.local` or with `MIRI_SKIP_LICENSE=1`).** Run `V settings`, then `V ax test press miri.page.license`.
  Confirm `V ax test dump` shows `Development mode (license check bypassed)` and `No license key is stored.` without blocking window management.
- **License-enforced activation gate (only on a build compiled with `KelviqClientAPIKey` and no active local license).** Launch the build with `V begin --app <enforced-bundle>` or inspect the `Activate Miri` window directly via `V ax test dump`.
  Confirm `Activate` is disabled while the key field is empty.
  Run `V ax test set-value "MIR-XXXX-XXXX-XXXX" "BAD-1234"` and confirm `V ax test dump` displays `License keys start with MIR.` while `Activate` stays disabled.
  Run `V ax test set-value "MIR-XXXX-XXXX-XXXX" ""` to clear the field.
- **Active license page (when a valid sandbox license is stored).** Press `miri.page.license` and confirm `V ax test dump` shows `Copy`, `Verify`, and `Deactivate…`.
  Press `Copy` and confirm transient feedback; press `Verify` and confirm the status notice updates without stopping the engine.
  Do not press `Deactivate` on Sam's real license without explicit approval.

## Gotchas

- `V begin` fails if a license-enforced build has no valid license (because the engine intentionally does not start while gated). Use `V ax` against the gated process PID directly, and never commit `.env.local` or real license keys.
- Never press `Deactivate` on a real production or Sam-owned sandbox seat unless explicitly testing deactivation with a disposable sandbox key.
- Tier checkout buttons open external browser URLs (`kelviq.com`), so inspect their labels in `V ax test dump` rather than clicking them during automated runs.
