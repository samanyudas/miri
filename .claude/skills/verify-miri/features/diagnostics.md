# Diagnostics

Settings > Diagnostics displays live engine health facts (status, process ID, display count), a live-polling `engine.log` tail, `Restart Engine`, `Show Logs in Finder`, and the redacted `Copy Diagnostics…` preview sheet (`DiagnosticsSettings.swift`, `Diagnostics.swift`, `Views.swift`).

## Sub-features

- `engine-facts`: shows `Running` / `Stopped` / `Restarting` / `Failed`, engine PID (`pid <n>` or `None`), and connected display count.
- `log-tail`: streams the last 40 lines of `engine.log` once per second without clearing text selection when unchanged.
- `copy-diagnostics`: `Copy Diagnostics…` opens a redacted Markdown preview (versions, displays, setup checks, recent local crash summaries, and redacted log tail) with `Copy` and zero telemetry.
- `show-logs`: `Show Logs in Finder` reveals `engine.log` in Finder and activates Finder to the front.

## How to get to it (user POV)

- Settings > `Diagnostics` (`miri.page.diagnostics`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.

- **Open Diagnostics.** Run `V ax test press Diagnostics`.
  Confirm `V ax test dump` shows `Running`, the running `miri-engine` PID from `V doctor`, and non-empty log lines.
- **Open the redacted preview.** Run `V ax test press "Copy Diagnostics…"`.
  Confirm `V ax test windows` includes the Diagnostics preview window, and confirm `V ax test dump` contains `## Miri diagnostics` without exposing Sam's home path or private window titles.
- **Close the preview.** Press Escape or close the preview window and confirm Settings remains open.
- **Verify layout fit.** Run `V cutoff` and confirm 0 cut-off controls on `Diagnostics`.

## Gotchas

- `Diagnostics` does not expose `miri.status`; switch back to `General` before running `V ax test status`.
- Do not press `Send Feedback…` during routine checks, because it launches Sam's default mail client.
