# Security policy

## Supported versions

Miri has no supported v1.0.0 release yet (pre-launch validation builds `v0.1.0`-`v0.1.3` use Kelviq sandbox licensing).
Security fixes apply to the `main` branch until v1.0.0 ships.
After that, only the latest stable release receives fixes.

## Report a vulnerability

Report privately through [GitHub security advisories](https://github.com/samanyudas/miri/security/advisories/new).
Do not open a public issue for a vulnerability.
Include the affected version or commit, the steps to reproduce, and the impact you observed.

## Scope

Miri holds the macOS Accessibility permission, which lets it read and move other apps' windows.
If the user turns on either opt-in Screen Recording switch in Settings > Layout (**Show window contents on edges next to another display** or **Slide pictures of windows**), Miri also holds Screen Recording permission.
These areas are in scope:

- Any path that lets another process use Miri's Accessibility or Screen Recording permission.
- Any capture beyond the opt-in edge slices and picture slides that [ADR 0002](docs/adr/0002-limit-system-access.md) allows.
- The bundled engine helper, its signature, and how the app launches it.
- Configuration parsing and migration.
- Sparkle 2 update delivery and EdDSA signature verification.
- Kelviq license activation, validation, deactivation, and local encrypted license storage.
- Diagnostics that leak window titles, document paths, usernames, or raw configuration.

Miri sends no telemetry or window-management data.
Signed release builds connect only to Cloudflare R2 (`releases.miriwm.app`) for Sparkle 2 updates and to Kelviq (`api.kelviq.com`, or `sandboxapi.kelviq.com` for pre-launch `v0.1.x` builds) for license activation, validation, deactivation, and localized license prices when the license sheet opens.
Any other network request is a bug worth reporting.
