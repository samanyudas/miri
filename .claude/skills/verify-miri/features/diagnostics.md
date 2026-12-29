# Diagnostics

Settings > Diagnostics displays a live-polling `engine.log` tail, `Show Logs in Finder`, `Restart Engine`, `Send Feedback…`, and `Review Diagnostics…` opening the standalone redacted `Diagnostics Report` floating window (`DiagnosticsSettings.swift`, `Diagnostics.swift`, `Views.swift`, `WindowPresenter.swift`).

## Sub-features

- `log-tail`: streams the last 40 lines from the newest 6,000 bytes across `engine.1.log` and `engine.log` once per second (reformatted to local time, level, and message) without clearing text selection when unchanged.
- `review-diagnostics`: `Review Diagnostics…` opens a standalone resizable floating `Diagnostics Report` window (`640x540`, also reachable from the menu bar `More options` menu) showing a redacted Markdown preview (versions, engine status, configuration status, displays, setup checks, conditional `slow_ticks`, recent local crash summaries, and a redacted 16,384-byte log tail) with `Refresh`, `Copy and Draft Email…`, and `Copy to Clipboard` (zero telemetry).
- `show-logs`: `Show Logs in Finder` reveals `engine.log` in Finder and activates Finder to the front (also shown in the failed-state General banner and menu bar menu).

## How to get to it (user POV)

- Settings > `Diagnostics` (`miri.page.diagnostics`).
- Menu bar `More options` menu > `Review Diagnostics…` (and `Send Feedback…`).

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.

- **Open Diagnostics.** Run `V ax test press Diagnostics`.
  Confirm `V ax test dump` shows `Engine log`, `Show Logs in Finder`, `Review Diagnostics…`, and non-empty log lines.
- **Open the redacted preview.** Run `V ax test press "Review Diagnostics…"` and wait 1 s for async report generation.
  Confirm `V ax test windows` includes `Diagnostics Report` (`layer=3`, `640x540`), and confirm `V ax test dump` contains `## Miri diagnostics`, `Refresh`, `Copy and Draft Email…`, and `Copy to Clipboard` without exposing Sam's home path or private window titles.
- **Close the preview.** Press `V key cmd-w` while `Diagnostics Report` is frontmost (Escape does not dismiss it) and confirm `Diagnostics Report` is gone from `V ax test windows` while `Miri Settings` remains open.
- **Verify layout fit.** Run `V cutoff` and confirm 0 cut-off controls on `Diagnostics`.

## Gotchas

- `Diagnostics` does not expose `miri.status`; switch back to `General` before running `V ax test status`.
- `Diagnostics Report` is a standalone floating `NSWindow`, not a modal sheet, and does not bind Escape; close it with `V key cmd-w`.
- Do not press `Send Feedback…` or `Copy and Draft Email…` during routine checks, because both launch Sam's default mail client.
