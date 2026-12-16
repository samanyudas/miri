# Window Rules

Settings > Window Rules manages per-app and per-window placement (`Float` / `Keep tiled`), `Open in background` (`dont_focus`), and target display (`display`) rules in `config.toml` under `[windows."miri-rule-*"]`.
Narrower matchers win over broader ones (`AXIdentifier` / subrole / title over app-wide), and rule order breaks ties.
Changes apply immediately to matching open windows while preserving any manual Float or Tile choice on an open window until it is cancelled or closed.

## Sub-features

- `pick-window`: `Pick Window…` inspects open windows via `EngineClient.queryState()` and Accessibility metadata, suggesting a reliable matcher (`AXIdentifier`, distinctive subrole, or static title) when available or unreliable fallbacks (`All windows of this app`, `Title contains`, and atomic `Float Once` via `window float id <id>`).
- `add-app-rule`: `Add App Rule…` creates a rule for an installed or running app with placement (`Float`, `Keep tiled`, or unchanged), `Open in background`, and optional `Display` target (`Any display`, `Built-in`, `External`, `Main`, or a specific display UUID).
- `live-reload-and-overrides`: saving, editing, reordering (`Move rule up` / `Move rule down`), or removing (`Remove rule` -> `Remove`) updates `config.toml` and reloads the engine immediately without clearing manual Float/Tile overrides on other windows.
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
- **Pick a window and Float Once.** Run `V ax test press "Pick Window…"`.
  Confirm `V ax test dump` lists both `AXFixture fixture-1` and `AXFixture fixture-2`.
  Select `fixture-1` and press `Float Once` (when offered for an unreliable matcher).
  Confirm `V query state` shows `fixture-1` has `floating: true`, `fixture-2` stays `floating: false`, and `diff <run>/backup/config.toml "$CFG"` is empty.
- **Create a Float rule and prove live reload.** Press `Add App Rule…` (or `Pick Window…` -> save a `Float` rule for `fixture-2`'s bundle ID `io.github.samanyudas.miri.verify.fixture-2`).
  Confirm `diff <run>/backup/config.toml "$CFG"` shows the new `[windows."miri-rule-*"]` table and `V query state` shows `fixture-2` is now `floating: true`.
- **Remove the rule and prove override preservation.** Press `Remove rule`, then `Remove` in the confirmation alert.
  Confirm `V query state` returns `fixture-2` to `floating: false` while `fixture-1`'s manual Float override remains `floating: true`.
- **Put it back.** Copy `<run>/backup/config.toml` over `$CFG` and verify `diff <run>/backup/config.toml "$CFG"` is empty.

## Gotchas

- `Pick Window…` queries live open windows asynchronously; wait 0.5 s after pressing `Pick Window…` before dumping the sheet.
- `AXFixture` windows share the same title `Miri harmless Accessibility fixture` and have no custom `AXIdentifier`, so `Pick Window…` treats them as unreliable and offers `All windows of this app`, `Title contains`, and `Float Once`.
- Pressing `Remove` inside the delete confirmation alert can return `AXError -25205` as the alert dismisses; verify removal in `V ax test dump` and `diff`.
