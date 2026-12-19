# Diagnostics

Settings > Diagnostics displays live engine health facts (status, process ID, display count), a live-polling `engine.log` tail, `Restart Engine`, `Show Logs in Finder`, and the standalone redacted `Copy Diagnostics` floating window (`DiagnosticsSettings.swift`, `Diagnostics.swift`, `Views.swift`, `WindowPresenter.swift`).

## Sub-features

- `engine-facts`: shows `Running` / `Stopped` / `Waiting for setup` / `Restarting` / `Failed`, engine PID (`pid <n>` or `None`), and connected display count.
- `log-tail`: streams the last 40 lines from the newest 6,000 bytes across `engine.1.log` and `engine.log` once per second (reformatted to local time, level, and message) without clearing text selection when unchanged.
- `copy-diagnostics`: `Copy Diagnostics…` opens a standalone resizable floating `Copy Diagnostics` window (`640x540`, also reachable from the menu bar menu) showing a redacted Markdown preview (versions, engine status, configuration status, displays, setup checks, conditional `slow_ticks`, recent local crash summaries, and a redacted 16,384-byte log tail) with `Refresh`, `Copy and Open Bug Report…`, and `Copy to Clipboard` (zero telemetry).
- `show-logs`: `Show Logs in Finder` reveals `engine.log` in Finder and activates Finder to the front (also shown in the failed-state General banner and menu bar menu).

## How to get to it (user POV)

- Settings > `Diagnostics` (`miri.page.diagnostics`).
- Menu bar menu > `Copy Diagnostics…` (and `Send Feedback…`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.

- **Open Diagnostics.** Run `V ax test press Diagnostics`.
  Confirm `V ax test dump` shows `Running`, the running `miri-engine` PID from `V doctor`, and non-empty log lines.
- **Open the redacted preview.** Run `V ax test press "Copy Diagnostics…"` and wait 1 s for async report generation.
  Confirm `V ax test windows` includes `Copy Diagnostics` (`layer=3`, `640x540`), and confirm `V ax test dump` contains `## Miri diagnostics`, `Refresh`, `Copy and Open Bug Report…`, and `Copy to Clipboard` without exposing Sam's home path or private window titles.
- **Close the preview.** Press `V key cmd-w` while `Copy Diagnostics` is frontmost (Escape does not dismiss it) and confirm `Copy Diagnostics` is gone from `V ax test windows` while `Miri Settings` remains open.
- **Verify layout fit.** Run `V cutoff` and confirm 0 cut-off controls on `Diagnostics`.

## Gotchas

- `Diagnostics` does not expose `miri.status`; switch back to `General` before running `V ax test status`.
- `Copy Diagnostics` is a standalone floating `NSWindow`, not a modal sheet, and does not bind Escape; close it with `V key cmd-w`.
- Do not press `Send Feedback…` or `Copy and Open Bug Report…` during routine checks, because both launch Sam's default mail client.
