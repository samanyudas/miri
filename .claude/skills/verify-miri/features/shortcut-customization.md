# Customize shortcuts

Settings > Shortcuts lists all 55 editable actions (52 engine actions plus 3 app-owned actions) with their chords, the `Hold Control-Option to show shortcut cheat sheet` switch (`miri.shortcuts.cheat_sheet_hold`), a pinned shortcut preview panel, an `Updated default shortcuts` section when an upgrade leaves a default chord with another action, and any unlisted `[bindings]` entries under `Other engine bindings`.
The person using Miri adds a chord by recording a key press, removes one, excludes apps from a chord, filters the list, and resets to the defaults.
Miri writes engine actions to `[bindings]` in `config.toml`, and the engine reloads it.
The three app-owned rows write `[miri].find_window_shortcut` (`Find a window`), `[miri].cheat_sheet_shortcut` (`Shortcut cheat sheet`), and `[miri].stop_shortcut` (`Stop window manager`) instead.

## Sub-features

- `add`: the + button on a row shows a `Press shortcut…` chip (previewing held modifiers live, with a `Cancel Recording` × button) and adds the next key press that holds Control, Option, or Command.
  Its accessibility label is `Add Shortcut for <action title>`, and its help text is `Add a shortcut for <action title>`.
  Escape without a modifier, switching to another app, leaving the Shortcuts page, or pressing `Cancel Recording` cancels.
  A valid chord ends the recording before checking conflicts (so a conflicted chord needs a new + press), while an invalid press without Control/Option/Command (`Include Control, Option, or Command.` in AX, drawn as `Include ⌃, ⌥, or ⌘.`) or an unusable key (`Miri cannot use this key in a shortcut.`) shows the inline notice and keeps recording active.
- `remove`: the × button on a chip, labeled `Remove <chord in words> from <action title>`, such as `Remove Control Option H from Focus column left`, with help text `Remove <chord>` in menu symbols such as `Remove ⌃⌥H`, removes that chord and any per-shortcut app exclusions for it.
  It shows on hover or keyboard focus, and the chip's context menu also has `Remove`.
- `exceptions`: clicking a shortcut chip (accessible by its chord label such as `⌃⌥H`, with help text `App exceptions`) opens the `App exceptions` popover to pass that chord through in chosen apps (`[windows."miri-shortcut-exception-<bundle_id>"]` with `title = ".*"`, `bundle_id`, and `bindings_passthrough`).
  Excluded apps also appear inline under the row with `Remove <app> from <chord> exceptions` buttons.
- `conflict`: a chord already on the same action shows `<chord> is already a shortcut for this action.`, and a chord held by another action or unlisted binding shows `<chord> is already used by <action title>.`, changing nothing.
  A chord that macOS holds asks in an alert, with `Use Anyway` and `Cancel`.
- `filter`: the search field, with the placeholder `Search actions or shortcuts` and an inline `Clear Search` button, runs multilingual fuzzy search across all bundled localizations and chords, reordering matches by relevance. With no match, the page shows `Clear Search`.
- `reset`: `Reset to Defaults…` asks `Reset all shortcuts to defaults?` with `Reset Shortcuts` and `Cancel`.
  `Reset Shortcuts` first copies the file to `config.toml.backups/<UUID>.toml` beside `config.toml` when the reset changes the file, restores defaults (setting `default_bindings_version = 8`), removes all `[windows."miri-shortcut-exception-*"]` tables, and clears `[miri].stop_shortcut`, `[miri].find_window_shortcut`, and `[miri].cheat_sheet_shortcut`.

## How to get to it (user POV)

- Settings > Shortcuts.
- Edit `[bindings]` in `~/Library/Application Support/Miri Developer/config.toml` by hand.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Record the start.** Check that `diff <run>/backup/config.toml "$CFG"` is empty. Save `ls "$CFG.backups" 2>/dev/null` to a file in the run folder (the directory is created on the first backup), and count the `Reloading configuration file` lines in `engine.1.log` and `engine.log` together, because the log rotates.
- **Show the page.** Run `V ax test press Shortcuts`, then `V ax test dump | rg "Remove|Add Shortcut|App exceptions"`.
  It lists one `Remove <chord in words> from <action>` button and one chip button (`<chord> | help: App exceptions`) per chord, plus one `Add Shortcut for <action>` button per row (and `Remove <app> from <chord> exceptions` buttons when exclusions exist).
- **Remove a chord.** Run `V ax test press "Remove ⌃⌥H"`. `diff <run>/backup/config.toml "$CFG"` shows `ctrl+alt-h` gone from `window_focus_west`, and the count of `Reloading configuration file` lines rises.
- **Prove the engine reloaded it.** Open two new fixtures. With the right one focused, `V key ctrl+alt-h` leaves focus where it is. `V key ctrl+alt-leftarrow` and `V focused --wait-for` the left fixture exit 0.
- **Cancel by switching apps.** Run `V settings` and press `"Add a shortcut for Focus column left"`.
  The dump shows `Press shortcut…` and `Cancel Recording`.
  Run `open "<run>/fixtures/<fixture>.app"` and `V focused --wait-for` that fixture.
  The dump no longer shows `Press shortcut…`.
- **Invalid press keeps recording, then cancel with Escape and `Cancel Recording`.** Run `V settings`, press the + button again, then `V key h`.
  The dump shows both `Include Control, Option, or Command.` and `Press shortcut…`.
  Press `V key escape`; `Press shortcut…` is gone.
  Press the + button once more, then `V ax test press "Cancel Recording"`; `Press shortcut…` is gone.
- **Add a chord.** Run `V settings`, so Miri is the frontmost app, and press the row's + button by its help text, such as `V ax test press "Add a shortcut for Focus column left"`.
  The dump shows `Press shortcut…`.
  Run `V key ctrl+alt-h`.
  The diff shows the chord added at the end of the row's list.
  Copy `$CFG` to `<run>/added.toml`.
- **Conflicts (action, duplicate, and macOS).** Run `V settings`, press `"Add a shortcut for Focus column left"` again, then `V key ctrl+alt-l`.
  `V ax test dump | rg "is already used by Focus column right."` matches, `Press shortcut…` is gone, and `cmp <run>/added.toml "$CFG"` shows no change.
  Repeat with `V key ctrl+alt-h` to confirm `is already a shortcut for this action.` with no file change.
  Repeat with `V key ctrl+cmd-space`: the dump shows an alert, `⌃⌘Space is already used for Emoji and Symbols.`, with `Cancel` and `Use Anyway`; press `Cancel` and confirm the file does not change.
- **Per-shortcut app exclusion.** With `fixture-2` running, press the chip itself with `V ax test press "⌃⌥H"` to open the `App exceptions` popover, then run `V ax test press "Exclude AXFixture fixture-2 from Control Option H"`.
  `diff` shows `[windows."miri-shortcut-exception-io.github.samanyudas.miri.verify.fixture-2"]` with `title = ".*"`, `bundle_id = "io.github.samanyudas.miri.verify.fixture-2"`, and `bindings_passthrough = ["ctrl+alt-h"]`.
  Focus `fixture-2` (`open "<run>/fixtures/fixture-2.app"` and `V focused --wait-for fixture-2`): `V key ctrl+alt-h` leaves focus on `fixture-2`, while `V key ctrl+alt-leftarrow` moves focus to `fixture-1`.
  Reopen Settings and run `V ax test press "Remove AXFixture fixture-2 from ⌃⌥H exceptions"`; the exception table disappears and `V key ctrl+alt-h` from `fixture-2` focuses `fixture-1` again.
- **Filter shortcuts with `ax set-value`.** Run `V ax test set-value "Search actions or shortcuts" "maximize"`. `V ax test dump` shows `Maximize or restore window` and `Clear Search` while hiding unrelated rows. Run `V ax test set-value "Search actions or shortcuts" "zxqvbnm"` to confirm the empty state `No shortcuts match` and `Clear Search`, then press `Clear Search` (`V ax test press "Clear Search"`) to restore all rows.
- **Reset.** Press `Reset to Defaults…`, then `Reset Shortcuts` in a second call.
  The diff shows the default `[bindings]` with `default_bindings_version = 8` (plus clearing any `[windows."miri-shortcut-exception-*"]` tables and `[miri].stop_shortcut`/`find_window_shortcut`/`cheat_sheet_shortcut` that were present before Reset), and `$CFG.backups/` holds one new file, the same as `<run>/added.toml`.
- **Put it back.** Copy `<run>/backup/config.toml` over `$CFG`, check that `diff` is empty, and delete only the backup files this run added. The engine logs one more reload. Prove a restored chord with `V key` from a fixture.

## Gotchas

- `config.toml` is Sam's real configuration. Always diff it against the backup before `V end`.
- The recorder cancels when another app comes to the front. Run `V settings` right before you press a + button.
- Pressing a button in an alert can return `AXError -25205`, because the alert closes during the press. Read the dump to see whether the alert closed.
- Miri Settings is a floating window, so ⌃⌥← and ⌃⌥→ do nothing while it has focus. Prove a chord from a fixture. [Focus a window with a shortcut](focus-window-shortcut.md) explains this.
- Use ⌃⌘Space for the macOS conflict. If a press reaches macOS, it only opens the emoji picker, while a chord such as ⌃↑ opens Mission Control.
- The dump puts an invisible left-to-right mark (U+200E) on each side of the chord in the conflict notice, the macOS alert, and the `Remove` help text, so a match on `⌃⌥L is already used by` or `Remove ⌃⌥H` in `dump` fails.
  Match the text after the chord, or match the `Remove` accessibility label (which uses words and has no marks).
  `V ax test press` strips U+200E, U+2068, and U+2069 as a fallback, so `press "Remove ⌃⌥H"` and `press "⌃⌥H"` still work.
- On each shortcut chip, `.accessibilityHint("App exceptions")` overrides SwiftUI's `.help` text in the Accessibility tree, so `axdo` sees `AXButton <chord> | help: App exceptions`.
  Press the chip by its chord label (such as `"⌃⌥H"`), not `"App exceptions for ⌃⌥H"`.
- The search field exposes its placeholder (`Search actions or shortcuts`) and is drivable with `V ax test set-value "Search actions or shortcuts" "<query>"` (and the popover's `Search apps` field with `V ax test set-value "Search apps" "<query>"`).
