# Security policy

## Supported versions

Miri has no supported v1.0.0 release yet (pre-launch `v0.1.x` validation builds use Kelviq sandbox licensing).
Security fixes apply to the `main` branch until v1.0.0 ships.
After that, only the latest stable release receives fixes.

## Report a vulnerability

Report privately through [GitHub security advisories](https://github.com/samanyudas/miri/security/advisories/new).
Do not open a public issue for a vulnerability.
Include the affected version or commit, the steps to reproduce, and the impact you observed.

## Scope

Miri holds the macOS Accessibility permission, which lets it read and move other apps' windows.
If the user allows it, Miri also holds Screen Recording permission, for three switches in Settings > Layout: **Show peeking windows on shared display edges** and **Slide pictures of windows**, both off by default, and **Show pictures of windows** in the window overview, which is on by default but has an effect only where macOS already allows Screen Recording.
Miri asks for that permission only when the user turns one of those switches on.
When Screen Recording is already granted, **Find a Window** (`Sources/Miri/WindowPicker.swift`) also captures an in-memory thumbnail of the currently selected window via ScreenCaptureKit, even when all three switches are off.
[ADR 0002](docs/adr/0002-limit-system-access.md) records each of these uses.
When **Dim unfocused windows** is enabled, the engine and app adjust window brightness through SkyLight's `SLSSetWindowListBrightness` API and reset brightness to normal on stop, crash recovery, or startup when dimming is off.
`Miri.app` also exposes an owner-only (`0600`, same-UID `getpeereid`-checked) local Unix domain socket (`app.sock`) for the bundled `miri` CLI, alongside the engine's Mach IPC service.
These areas are in scope:

- Any path that lets another process or user abuse Miri's Accessibility or Screen Recording permission, the engine Mach IPC service, or the `app.sock` Unix domain socket.
- Any capture beyond the edge slices, picture slides, overview window previews, and **Find a Window** previews that [ADR 0002](docs/adr/0002-limit-system-access.md) allows.
- WindowServer brightness changes via `SLSSetWindowListBrightness` failing to reset cleanly on stop or crash recovery.
- The bundled engine helper, its signature, and how the app launches it.
- Configuration parsing and migration.
- Sparkle 2 update delivery and EdDSA signature verification.
- Kelviq license activation, validation, deactivation, and local encrypted license storage.
- Diagnostics that leak window titles, document paths, usernames, or raw configuration.

Miri sends no telemetry or window-management data.
Signed release builds connect only to Cloudflare R2 (`releases.miriwm.app`) for Sparkle 2 updates and to Kelviq (`api.kelviq.com`, or `sandboxapi.kelviq.com` for pre-launch `v0.1.x` builds) for license activation, validation, deactivation, and localized license prices when the license sheet opens.
Any other network request is a bug worth reporting.
