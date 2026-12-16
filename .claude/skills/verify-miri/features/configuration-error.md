# Configuration error

When `config.toml` holds invalid TOML or an out-of-range value, Miri keeps the last valid settings running, leaves the user's file untouched, and reports the line and message in the Settings banner and menu bar menu (`Views.swift`, `Settings.swift`, `ConfigurationStore.swift`).

## Sub-features

- `invalid-toml`: syntax errors report the failing line number (`Line N: ...`) while keeping management and prior settings active.
- `invalid-value`: out-of-range or wrong-type keys (such as `miri.inner_gap = 999`) show the key-specific validation message without overwriting `config.toml`.
- `reveal-file`: `Show Configuration File in Finder` opens Finder with `config.toml` selected.
- `recovery`: restoring valid TOML clears the banner automatically through `ConfigurationWatcher`.

## How to get to it (user POV)

- Introduce a syntax error or invalid value in `~/Library/Application Support/Miri Developer/config.toml`.
- Open Settings (`V settings`) or inspect the menu bar menu.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with `<run>/backup/config.toml` saved by `V begin`.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Inject a syntax error.** Append an invalid line such as `= broken` to `$CFG` and wait 0.5 s for the debounced watcher.
- **Verify the banner and preserved engine.** Run `V settings`, then `V ax test dump`.
  Confirm the Settings window displays the configuration error banner mentioning the line number and exposes `Show Configuration File in Finder`, while `V query active` still succeeds and `$CFG` still contains the injected line untouched.
- **Restore valid configuration.** Copy `<run>/backup/config.toml` over `$CFG` and wait 0.5 s.
  Confirm `V ax test dump` no longer shows the configuration error banner and `diff <run>/backup/config.toml "$CFG"` is empty.

## Gotchas

- Always restore `<run>/backup/config.toml` before calling `V end`, or the restored build may read the broken file.
- `ConfigurationWatcher` debounces writes by 200 ms, so wait at least 0.5 s after editing `$CFG` before asserting the UI state.
