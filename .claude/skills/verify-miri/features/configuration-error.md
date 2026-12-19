# Configuration error

When `config.toml` holds invalid TOML or an out-of-range value, Miri keeps the last valid settings running, leaves the user's file untouched, and reports the problem in the Settings banner (`GeneralSettings.swift`, also mounted on `Layout`, `Window Rules`, `Shortcuts`, `Gestures`, and `InitialSetup.swift`), the menu bar menu (`Views.swift`), and the Diagnostics report (`Diagnostics.swift`).
Parsing, validation, and reload live in `TOML.swift`, `Settings.swift`, `ConfigurationStore.swift`, and `ConfigurationWatcher` (`AppModel.swift`).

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

- **Save a post-begin baseline.** Copy `$CFG` to `<run>/post-begin-config.toml` after `V begin`, because launch may upgrade derived keys compared with the pre-launch `<run>/backup/config.toml`.
- **Inject a syntax error (`invalid-toml`).** Append an invalid line such as `= broken` to `$CFG` and wait 0.6 s for the debounced watcher.
- **Verify the banner and preserved engine.** Run `V settings`, then `V ax test press miri.page.general`, then `V ax test dump`.
  Confirm the Settings window displays `The configuration file has a problem`, the failing `Line N:` message, and `Show Configuration File in Finder`, while `V query active` still succeeds and `$CFG` still contains the injected line untouched.
- **Inject an out-of-range value (`invalid-value`).** Restore `<run>/post-begin-config.toml` over `$CFG`, wait 0.5 s, and replace `inner_gap = ...` in place under `[miri]` with `inner_gap = 999` (do not append a duplicate key).
  Wait 0.6 s and confirm `V ax test dump` shows `miri.inner_gap must be a whole number of points from 0 to 32.` and `Show Configuration File in Finder` while `V query active` still succeeds.
- **Reveal in Finder (`reveal-file`, optional).** Press `Show Configuration File in Finder` to confirm Finder opens with `config.toml` selected, then close the Finder window.
- **Restore valid configuration (`recovery`).** Write `<run>/post-begin-config.toml` back over `$CFG` in place (`cat <run>/post-begin-config.toml > "$CFG"`) and wait 0.6 s.
  Confirm `V ax test dump` no longer shows `The configuration file has a problem` and `diff <run>/post-begin-config.toml "$CFG"` is empty.
  Restore `<run>/backup/config.toml` before calling `V end` if it differs.

## Gotchas

- Always restore `<run>/backup/config.toml` before calling `V end`, or the restored build may read the broken file.
- `ConfigurationWatcher` debounces writes by 200 ms, so wait at least 0.5 s after editing `$CFG` before asserting the UI state.
- `Setup`, `Diagnostics`, and `License` do not mount `ConfigurationIssueNotice`, and `V settings` reopens whichever page was last active; press `miri.page.general` before dumping the banner.
