# Window Rules

Settings > Window Rules manages per-app and per-window placement (`Float` / `Keep tiled`), `Open in background` (`dont_focus`), target display (`display`), and initial width (`width`) rules in `config.toml` under unquoted `[windows.miri-rule-*]` tables, with a live `RulePreviewList` showing how open windows are affected.
Narrower matchers win over broader ones (`AXIdentifier` / subrole / title over app-wide), and rule order breaks ties.
Changes apply immediately to matching open windows while preserving any manual Float or Tile choice on an open window until it is cancelled or closed.

## Sub-features

- `pick-window`: `Pick Window…` inspects open windows via `EngineClient.queryState()` and Accessibility metadata, suggesting a reliable matcher (`AXIdentifier`, distinctive subrole, or static title) when available or unreliable fallbacks in the `Apply to` scope picker (`miri.rules.scope`: `All windows of this app`, `Title contains`, and `This window only (once)`, which switches the submit button to `Float Window` and sends `window float id <id>`).
- `add-rule`: `Add Rule…` creates a rule for an installed or running app with placement (`Float`, `Keep tiled`, or `Default`), `Open in background`, optional `Display` target (`Any display`, `Built-in display`, `External display`, `Main display`, or a connected display saved by name when unique or by UUID when multiple displays share a model name), and optional `Initial width` (`Default width`, any width preset, or `Fill remaining space` / `width = "complement_focused"`, hidden when placement is `Float`).
- `live-reload-and-overrides`: saving, editing, reordering (`Move rule up` / `Move rule down`), or removing (`Remove rule` -> `Remove Rule`) updates `config.toml` and reloads the engine immediately without clearing manual Float/Tile overrides on other windows.
- `auto-float-protection`: wildcard `floating = false` rules still leave non-resizable, above-ordinary, or mounted-disk-image helper windows floating unless a rule explicitly targets that window kind (`targets_window_kind`).

## How to get to it (user POV)

- Settings > `Window Rules` (`miri.page.windowRules`).
- Edit `[windows.*]` tables in `~/Library/Application Support/Miri Developer/config.toml`.

## Driving it with verify-miri

Preconditions:

- The baseline from the [index](README.md), with Settings open through `V settings`.
- `<run>/backup/config.toml` holds the starting file.

Below, `CFG` is `~/Library/Application Support/Miri Developer/config.toml`.

- **Open fixtures.** Run `V fixture --count 2` so `fixture-1` and `fixture-2` are tiled in `V query state`.
- **Open the page.** Run `V settings`, then `V ax test press miri.page.windowRules`.
- **Pick a window and float once.** Run `V ax test press "Pick Window…"` and wait 0.5 s.
  Confirm `V ax test dump` lists `Miri harmless Accessibility fixture - fixture-1` and `Miri harmless Accessibility fixture - fixture-2`.
  Press `"Miri harmless Accessibility fixture - fixture-1"`, open the `Apply to` scope picker (`miri.rules.scope`) and choose `"This window only (once)"` (which switches the submit button to `"Float Window"`), then press `"Float Window"`.
  Confirm `V query state` shows `fixture-1` has `floating: true`, `fixture-2` stays `floating: false`, and `diff <run>/backup/config.toml "$CFG"` is empty.
- **Create a Float rule and prove live reload.** Run `V ax test press "Pick Window…"`, wait 0.5 s, press `"Miri harmless Accessibility fixture - fixture-2"`, and press `"Save Rule"` (or create the rule via `Add Rule…` for `io.github.samanyudas.miri.verify.fixture-2`).
  Confirm `diff <run>/backup/config.toml "$CFG"` shows a new unquoted `[windows.miri-rule-N]` table and `V query state` shows `fixture-2` is now `floating: true`.
- **Remove the rule and prove override preservation.** If no pre-existing rules precede the fixture rule, press `Remove rule`, then `Remove Rule` in the confirmation alert; if Sam's `config.toml` already has earlier `[windows.miri-rule-*]` entries, remove only the fixture rule by restoring `<run>/backup/config.toml` in place (`cat <run>/backup/config.toml > "$CFG"`) rather than pressing the first `Remove rule` button (which would delete Sam's first rule and re-trigger its display rule on restore).
  Confirm `V query state` returns `fixture-2` to `floating: false` while `fixture-1`'s manual Float override remains `floating: true`.
- **Put it back.** Write `<run>/backup/config.toml` back over `$CFG` in place and verify `diff <run>/backup/config.toml "$CFG"` is empty.

## Gotchas

- `Pick Window…` queries live open windows asynchronously; wait 0.5 s after pressing `Pick Window…` before dumping the sheet.
- `verify-miri` launches fixtures with `--label fixture-N`, so their window titles are `Miri harmless Accessibility fixture - fixture-1` and `- fixture-2`.
  `Pick Window…` still classifies them as unreliable (because the title contains `" - "` and each fixture has its own bundle ID with one window) and offers `All windows of this app`, `Title contains`, and `This window only (once)` in the `Apply to` scope picker (`miri.rules.scope`).
- Every rule row uses the same `"Remove rule"` button title, so `V ax test press "Remove rule"` always targets the first rule on the page; when Sam's `config.toml` already contains rules (such as display rules), do not press `"Remove rule"` blindly, because deleting and later restoring a display rule can move Sam's open windows to another display.
- Pressing `Remove Rule` inside the delete confirmation alert can return `AXError -25205` as the alert dismisses; verify removal in `V ax test dump` and `diff`.
