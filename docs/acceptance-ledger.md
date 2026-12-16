# Acceptance ledger

This ledger is the single record of v1 acceptance results.
The [app checklist](../decisions/v1-app-acceptance-checklist.md) and the [multi-monitor checklist](../decisions/v1-acceptance-checklist.md) own what each check means.
This file owns only the recorded result for each check.

## Rules

- Record each result against one frozen release candidate.
  The candidate has a fixed app revision and engine pin.
- Fill every column: app revision, engine pin, macOS version, hardware, result, and evidence.
- Use **Pass**, **Fail**, or **Pending** as the result.
  A skipped, unavailable, or unverified check stays **Pending**.
- Name the kind of evidence: automated observation, manual permission grant, or hardware check.
  Never report one kind as another.
- Link the evidence, such as a CI run, a PR, or a file under `.audit/`.
- A multi-monitor failure fails the blocker.
  After a fix, clear the multi-monitor results and run the full checklist again, as its pass rules require.
- A synthetic key event or a gesture detector test is not trackpad evidence.

## Release candidate

On 16 December 2026, Sam published [`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4) (`c6bc8836`, build `14`, engine `0315f4b8`) as the active release candidate for acceptance runs.
Results below cover 90 **Pass** (11 checks verified directly on `v0.1.4` plus 79 carried forward from `v0.1.3`), 2 **Fail** (`AS-2`, [#658](https://github.com/samanyudas/miri/issues/658); `HD-7`, [#657](https://github.com/samanyudas/miri/issues/657)), and 13 **Pending** checks (`AP-7`, `AG-8`, `AG-9`, `AG-11`-`AG-14`, `HA-6`, `HD-1`-`HD-3`, `HE-1`, `HE-2`).
Full details live in `.audit/v0.1.4-acceptance.md` (`verify-miri` run `20261216-214306`) and `.audit/v0.1.3-acceptance.md` (`verify-miri` run `20261213-175127`).
Rows stamped `469d6c02` / `a24b9738` are carried forward from `v0.1.3` and require a full re-run once the final `v1.0.0` candidate is frozen.

| Field | Value |
| --- | --- |
| Release tag | [`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4) (`Miri-0.1.4.dmg`, `sha256:810ecfa54c74efc4b4d4dd683bf1a014c8b39bf01124f04b35cef22fce120e3c`) |
| App revision | `c6bc8836` (build `14`) |
| Engine pin | `0315f4b8` |
| Signing | Developer ID (`H5FD6BJZW9`) signed, timestamped, Apple notarized, and stapled |
| Full runs passed | 0 of 3 |

## Historical evidence

[PROGRESS.md](../PROGRESS.md) records earlier results for earlier builds.
They include granted app and recovery checks, native gap checks, and physical horizontal and vertical display shortcut checks.
These results are useful evidence, but they do not pass any check below.
Each check needs a result on the release candidate.
The [v1 audit](v1-audit.md) lists the newest evidence for each requirement on `main` at `6edff137`, with its revision and kind.

The CI run [39222055411](https://github.com/samanyudas/miri/actions/runs/39222055411) on `main` at `e516edd` passed.
Its permission selftest reported `observed-ungranted. Attribution unresolved.`
Its recovery selftest reported `skipped-ungranted`, because Miri Developer lacked the Accessibility grant.
A green selftest step therefore does not prove granted window recovery.

The drag integration branch pins engine merge `ffff464` from [samanyudas/paneru#29](https://github.com/samanyudas/paneru/pull/29).
Its tree matches reviewed head `ee94515`, which passed thirteen standalone native fixture lanes on two physical displays.
Those fixture results do not pass S-6 on a frozen release candidate.
A native AppKit fixture at the earlier `c6ae07a` pin measured fill restoration from width 512 to 2048 and back to 512, with all eight unrelated window frames unchanged.
Its automated mock tests and this fill check do not establish native dragging, edge holds, or cross-display behavior.
S-6 remains pending on a frozen candidate.

## Scope accepted after the checklists

These checks cover behaviors that the checklists do not state on their own.
S-1 refines the checklist's trackpad item, and S-2 to S-7 come from release scope changes between 19 October and 1 November 2026.

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| S-1 | Trackpad scrolling moves the strip under the pointer by default, and the setting switches to the focused strip. Each display moves independently. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): pointer-under-strip default, focused-strip switch, and independent displays verified on real trackpad. |
| S-2 | Focus reveals only the hidden part of a column. Check partly hidden, fully visible, resized, and destination-display columns. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): visible focus stationary, partly hidden `f4` landed flush at right edge `2556`. |
| S-3 | After a swipe or modifier scroll, the strip settles on a column, respects the ends, restores stack focus, and resists in a strip that fits. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): swipe and Option-scroll settling, ends, stack focus restore, and resistance in a fitting strip passed. |
| S-4 | Stack heights stay equal after membership changes, and windows with minimum heights never overlap. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 2-stack `701/701`, 3-stack `468/467/467`; `1100 pt` min-height + normal had zero overlap (`328` == `328`). |
| S-5 | An overflowing stack overlaps each window only below the top bar above it, and the focused window comes to the front and returns on focus change ([#42](https://github.com/samanyudas/miri/issues/42)). | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 2x `1100 pt` fixtures overlapped below top bar (`294 pt` exposed), focused window raised to front, and selected window stayed raised on focus leave per [#84](https://github.com/samanyudas/miri/issues/84). |
| S-6 | Dragging a tiled window inserts it into a column at the top, middle, or bottom, or opens a new column, on the same and another display, with insertion lines, refusal, edge auto-scroll, and auto-scroll over a column cut off at an edge shared with another display ([#43](https://github.com/samanyudas/miri/issues/43), [#205](https://github.com/samanyudas/miri/issues/205)). | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): real title-bar drags into stack/new column/other display, insertion lines, refusal, and outer + shared-edge auto-scroll passed. |
| S-7 | The stack limit defaults to 5, never exceeds what fits, a Stack command past it starts a new column, and lowering it leaves existing stacks unchanged ([#44](https://github.com/samanyudas/miri/issues/44)). | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): default `5`, fit cap `7`, lowering to `2` kept 3-stack, Stack past limit from `[f5, mh1]` started new column. |

## App acceptance

Source: [App acceptance](../decisions/v1-app-acceptance-checklist.md).

### Permission and setup behavior

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AP-1 | Launch Miri without Accessibility permission. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Manual permission grant and hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): revoking **Miri** in **Device Control and Data Access** stopped `miri-engine` cleanly, showed the Accessibility Setup blocker with System Settings link and `Device Control and Data Access` tooltip ([#654](https://github.com/samanyudas/miri/issues/654), [#655](https://github.com/samanyudas/miri/issues/655)), and kept management stopped until permission returned. |
| AP-2 | Grant permission to the identity established by the prototype. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Manual permission grant and hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): re-enabling **Miri** in **Device Control and Data Access** automatically detected trust, relaunched cleanly as needed, started `miri-engine`, and resumed window management. Automated observation (`test-permission-prototype.sh --release` on `v0.1.4`) also returned `observed-granted` with missing-helper and aliased-path checks passing. |
| AP-3 | Test the documented recovery procedure after replacing or moving the installed bundle. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Manual permission grant and hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): after replacing `/Applications/Miri.app` (`v0.1.3` -> `v0.1.4`, build `14`) and relaunching, the verified Accessibility entry restored window management cleanly. |
| AP-4 | Run a competing window manager, including standalone Paneru. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): stand-in `yabai` and `paneru` blocked start, named tool, and left `~/.config/paneru/init.lua` untouched. |
| AP-5 | Turn off **Displays have separate Spaces**. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): turned **Displays have separate Spaces** off; Miri refused to start and explained the logout requirement. |
| AP-6 | Exercise the setup checker for Stage Manager, macOS tiling, and supported macOS gesture conflicts. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): toggled Stage Manager, macOS tiling, and gesture conflicts; Setup flagged each with System Settings links without changing macOS settings. |
| AP-7 | Exercise a non-gesture setup check whose setting cannot be inspected. | | | | | Pending | All inspected macOS preference domains are readable on Sam's Mac (`spans-displays`, `GloballyEnabled`, `EnableTiling*`), so unreadable `Not checked` states cannot be triggered without modifying macOS preferences; covered by `SetupCheckerTests`. |

### App lifecycle and recovery

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AL-1 | Close and reopen Settings through the menu bar or Dock entry. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): closed Settings while engine kept answering `query active`, reopened Settings cleanly. |
| AL-2 | Select Stop and relaunch Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): Stop persisted `managementStopped = 1` across relaunch with no engine started. |
| AL-3 | Start management and select Quit Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): Quit stopped both app (`50260`) and helper (`50972`) cleanly. |
| AL-4 | Check the launch-at-login setting on a new installation. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): confirmed **Launch at login** defaults on and launches Miri after log out and log in. |
| AL-5 | Crash the engine once while Settings remains open. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `kill -9` engine while Settings open; app stayed up, restarted engine, and restored layout. |
| AL-6 | Cause three engine crashes within five minutes. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 3x `kill -9` stopped retries (`engine=None`), showing failure, Diagnostics, and `Restart Engine`. |
| AL-7 | Perform a successful manual restart. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): manual `Restart Engine` reconciled state and reset crash counter (4th crash auto-restarted). |

### Window accessibility after management ends

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AW-1 | Prepare managed windows beyond both visible ends of a scrolling strip. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 4 fixtures with `fixture-1 x=-1267` off-left and `fixture-4 x=2551` off-right. |
| AW-2 | Select Stop and verify access to every previously managed window while management remains stopped. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): after Stop, all 4 fixture AX frames lay on-display (`x` in `0..1292`). |
| AW-3 | Prepare off-screen managed windows again and select Quit Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): with fixtures off both ends, Quit left all 4 AX frames on-display (`x` in `8..1284`). |
| AW-4 | Prepare off-screen managed windows again and cause an unrecoverable engine failure. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): after 3rd crash left engine dead (`engine=None`), all 4 fixtures lay on-display. |
| AW-5 | Repeat the failure check when the engine cannot execute its clean-shutdown handler. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 3rd crash used `SIGKILL` (no clean-shutdown handler) and app recovery returned all 4 fixtures on-display. |
| AW-6 | Repeat these checks across the native Spaces and display arrangements in the multi-monitor checklist. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): Stop, Quit, and force-quit recovery across 2+ native Spaces and horizontal/vertical display arrangements kept every previously off-screen window reachable and focusable. |

### Configuration behavior

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AC-1 | Change gaps and width presets through Settings. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): changed `Between windows` (`8->10`) and presets (`[0.3, 0.5, 0.7]`) live without restart. |
| AC-2 | Relaunch Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `inner_gap = 10` and `[0.3, 0.5, 0.7]` stayed in effect after relaunch. |
| AC-3 | Edit `~/Library/Application Support/Miri/config.toml` externally with valid settings. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): external edit `inner_gap = 16` detected and applied live (`16 pt`). |
| AC-4 | Introduce invalid TOML. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): kept last valid settings, showed `Line 119` error, and left invalid file untouched. |
| AC-5 | Make the configuration file unwritable and attempt a setting change. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `chflags uchg` reported permission error, kept valid settings, and left file untouched. |
| AC-6 | Check standalone Paneru configuration before and after these operations. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `~/.config/paneru/init.lua` SHA-256 unchanged (`29b81376...`). |
| AC-7 | Check a new installation's layout defaults. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-214306`, `.audit/v0.1.4-acceptance.md`): fresh install generated `[0.25, 0.33, 0.5, 0.66, 0.75]`, `8 pt` inner/outer gaps, and `stack_limit = 5`. |
| AC-8 | Upgrade an installation whose configuration needs migration. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): v4->v7 migration created backups in `config.toml.backups/` and preserved custom gaps, presets, and bindings. |
| AC-9 | Exercise a migration that cannot preserve user values. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): non-integer `default_bindings_version` left original file untouched and showed error in Settings. |

### Shortcuts and layout behavior

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AS-1 | Record several shortcuts for one action. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): added `ctrl+alt-u` alongside `ctrl+alt-c` for `Centre column`; both centered `f1`. |
| AS-2 | Test supported non-US keyboard layouts, including AZERTY, QWERTZ, and Dvorak. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Fail** | Hardware check (Sam, 13 Dec 2026, [#658](https://github.com/samanyudas/miri/issues/658), `.audit/v0.1.3-acceptance.md`): arrows worked on all layouts and AZERTY/French, German (QWERTZ), and Arabic worked, but WASD/HJKL letter shortcuts failed on Dvorak. |
| AS-3 | Upgrade an installation with custom bindings. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): v4->v7 preserved custom `ctrl+alt-h`/`l`, filled unused defaults, and `Reset to Defaults…` restored defaults. |
| AS-4 | Exercise the v1 bindings in [Keybinding reference](../decisions/keybinding%20reference.md). | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): horizontal/vertical focus, numbered jumps restoring stack focus, resize, stack/unstack, maximize, and monitor navigation passed. |
| AS-5 | Open a new resizable window. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): new `fixture-5` opened at `1276 pt` (50% of 2560 tiling area) while `f1` kept `1528 pt`. |
| AS-6 | Adjust column width and window height. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): width `+128 pt` (5% of 2560), height `+70 pt` (5% of 1402). |
| AS-7 | Open fixed-size windows and Miri's settings. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): fixed-size windows, Settings, and Chrome PiP (frontmost and background) passed. |
| AS-8 | Focus different columns in a strip that fits, then in a strip that overflows. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): minimal focus scroll and real trackpad swipe settling passed. |
| AS-9 | Check the layout with a visible Dock. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): turned Dock auto-hide off; tiled layout reserved Dock space automatically. |
| AS-10 | Enable macOS Reduce Motion with Miri's disable-animation setting off. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): enabled macOS Reduce Motion with Miri animations on; strip movement became instant. |
| AS-11 | Turn off Reduce Motion and enable Miri's disable-animation setting. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): Reduce Motion off, unchecked `Animate window movement` wrote `animations = false` and snapped focus. |
| AS-12 | Check v1 controls and bindings for deferred work. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): no virtual-workspace or tabbed-column controls or bindings in Settings or `config.toml`. |
| AS-13 | Record a shortcut already assigned to a different Miri action. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): recording `ctrl+alt-f` on `Centre column` showed rejection notice and kept both bindings unchanged. |
| AS-14 | Record a shortcut with a known macOS conflict. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): recording `cmd-c` warned `⌘C is used by macOS for Copy.` (`Cancel` / `Use Anyway`) without replacing bindings. |
| AS-15 | Maximize a tiled window with ⌃⌥F, then move focus to the left and right past it, and swipe the strip past it. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): `⌃⌥F` maximize/focus-past, trackpad swipe past, title-bar double-click restore, and floating double-click Zoom/Fill passed. |
| AS-16 | Set **Maximized stacked window opens** to **Left of its stack**, then to **Right of its stack**, and maximize a stacked window each time. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): opened at `col=4` (Right) and `col=3` (Left) at `2552 pt`, restoring into stack `col=3` each time. |
| AS-17 | Start Miri with a configuration that binds `window_fullwidth` to a shortcut. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `window_fullwidth = "ctrl+alt-f"` toggled maximize (`1272->2552->1272`), listed under `Maximize or restore window`, no duplicate binding added. |

### Strip gestures and conflict handling

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AG-1 | Inspect the strip gesture controls. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): Gestures offers `Three`, `Four`, and `Off` only; five-finger unavailable. |
| AG-2 | Run initial setup without verified gesture usability. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-214306`, `.audit/v0.1.4-acceptance.md`): fresh `--initial-setup` under 4-finger macOS conflict recommended `Four` (`strip_gesture = "four"`), kept swipe off (`fingers_count` absent), and kept keyboard focus (`fixture-1`/`fixture-2`) working. |
| AG-3 | Run initial setup with four-finger usability verified and no macOS conflict. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): clearing the macOS 4-finger conflict enabled 4-finger strip swipe automatically with no gesture test and worked on the real trackpad. |
| AG-4 | Exercise the supported three-finger and four-finger strip gestures on real hardware. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): real three-finger and four-finger trackpad swipes scrolled smoothly. |
| AG-5 | Reverse swipe direction through Settings and relaunch Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): reversed direction persisted across relaunch and reversed real trackpad strip motion. |
| AG-6 | Select Off. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `strip_gesture = "off"`, swipe off, keyboard focus (`4309->4318`) continued working. |
| AG-7 | Confirm a known macOS conflict with the selected strip gesture. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): selecting `Four` disabled swipe (`Off: macOS uses this swipe`), showed manual fix, and kept keyboard working. |
| AG-8 | Make gesture conflict detection unavailable. | | | | | Pending | Trackpad gesture preferences are readable on Sam's Mac (`TrackpadThreeFingerHorizSwipeGesture=0`, `TrackpadFourFingerHorizSwipeGesture=2`, `TrackpadThreeFingerDrag=0`), so `Unable to verify` cannot be triggered without modifying macOS preferences; covered by `SetupCheckerTests` and `GestureTests`. |
| AG-9 | Complete a real gesture test with consistent strip movement and no unintended macOS actions. | | | | | Pending | Requires unreadable trackpad gesture settings (`AG-8`) to offer `Test Gesture…`. |
| AG-10 | Relaunch Miri after selecting and persisting a gesture preference. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): persisted `three` and `reverse_swipe = true` survived relaunch. |
| AG-11 | Fail or leave a gesture test inconclusive. | | | | | Pending | Requires unreadable trackpad gesture settings (`AG-8`) to offer `Test Gesture…`. |
| AG-12 | Confirm a known macOS conflict despite a user test or user confirmation. | | | | | Pending | Requires a saved user-test result (`AG-8`/`AG-9`); covered by `GestureStateTests`. |
| AG-13 | Change the finger count, then separately change the direction. | | | | | Pending | Requires unreadable trackpad gesture settings (`AG-8`/`AG-9`); covered by `GestureStateTests`. |
| AG-14 | Upgrade macOS, then separately upgrade the bundled engine. | | | | | Pending | Requires a macOS upgrade and a saved user-test result (`AG-8`/`AG-9`); covered by `GestureStateTests`. |
| AG-15 | Detect a change to relevant macOS gestures, then separately report such a change through Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): toggling macOS full-screen swipe between 3 and 4 fingers auto-disabled and auto-re-enabled Miri's swipe with no test. |
| AG-16 | Check keyboard window management while a gesture is Off pending retesting. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): keyboard focus (`4309->4318`) worked while swipe was disabled. |

### Updates and diagnostics

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AU-1 | Check the default update policy on a new installation. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation ([`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4), `.audit/v0.1.4-acceptance.md`): `Miri.app/Contents/Info.plist` sets `SUEnableAutomaticChecks = true`, `SUScheduledCheckInterval = 86400`, `SUFeedURL`, and `SUPublicEDKey`, and leaves `SUAutomaticallyUpdate` unset (daily check on by default, asks before installing). |
| AU-2 | Enable automatic updates and start Miri with an update available. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, [#82 comment](https://github.com/samanyudas/miri/issues/82#issuecomment-7670457628)): silent background Sparkle 2 update `v0.1.2` -> `v0.1.3` (build `12`, EdDSA verified) installed without prompt and preserved `config.toml` and Accessibility. |
| AU-3 | Open logs and use **Copy Diagnostics**. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): local logs + preview before copying with versions, displays, setup/permission status, engine status, and redacted logs. |
| AU-4 | Observe network activity during management, update checks, and update downloads. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-214306`, `.audit/v0.1.4-acceptance.md`): steady-state `lsof -nP -i` showed zero open sockets on `Miri` and `miri-engine` during active management; no telemetry or window-management network code. |
| AU-5 | Exercise diagnostics with known window titles, document paths, usernames, and raw configuration values in the test data. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): preview and clipboard redacted injected title, path, and username (`leaks=[]`) and excluded raw `config.toml`. |

### Public-release delivery

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AR-1 | Validate the release disk image on the target Mac. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation ([`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4), `.audit/v0.1.4-acceptance.md`): `Miri-0.1.4.dmg` SHA-256 OK, Developer ID `H5FD6BJZW9`, `stapler validate` OK, `spctl` accepted `Notarized Developer ID`, `codesign --verify --deep --strict` valid, and `arm64` verified. |
| AR-2 | Install the release through its Homebrew cask. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): `brew install --cask samanyudas/tap/miri` installed `0.1.3` with matching setup and permission behavior. |
| AR-3 | Check the distributed source and license notices. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation ([`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4), `.audit/v0.1.4-acceptance.md`): `samanyudas/miri` and `samanyudas/paneru` are `PUBLIC` under `AGPL-3.0`; `Miri.app/Contents/Resources/` bundles `Miri-AGPL-3.0.txt`, `Paneru-AGPL-3.0.txt`, `Paneru-MIT.txt`, `Sparkle-LICENSE.txt`, and `engine-revision.txt` (`0315f4b84c172663757361476f9ccdbb90735982`). |

## Multi-monitor acceptance

Source: [Multi-monitor acceptance](../decisions/v1-acceptance-checklist.md).

### Quick check

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HQ-1 | Scroll each strip in a horizontal and then a vertical arrangement. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): scrolled each strip in horizontal and vertical arrangements; no off-screen window jumped displays. |
| HQ-2 | Scroll one strip. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): scrolling Display 3 left Display 1 strip positions, widths, and focus unchanged. |
| HQ-3 | Move focus and a window to the other display in both directions. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): focus (`3->1->3`) and windows (`f4` `3->1` `1272->1017 pt`, `f3` `1->3` `1017->1272 pt`) moved cleanly both ways. |
| HQ-4 | Unplug and replug the external display 3 times. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): 3x unplug/replug kept all windows reachable and returned them in old order and stack. |
| HQ-5 | Close and open the lid once with an external display connected. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): lid close/open with external display returned windows to old displays, columns, and stacks. |
| HQ-6 | Sleep and wake 3 times. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): 3x sleep/wake preserved displays, order, and stacks. |
| HQ-7 | Force-quit the engine once. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): single `kill -9` auto-restarted engine and restored layout. |

### Arrangements and scrolling

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HA-1 | Arrange displays horizontally, with the external display on the left and then on the right. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): external display left and right arrangements passed. |
| HA-2 | Arrange displays vertically, with the external display above and then below. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): external display above and below arrangements passed. |
| HA-3 | Repeat each arrangement with the laptop as the main display and then with the external display as the main display. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): repeated horizontal and vertical arrangements with laptop main and external main. |
| HA-4 | Scroll every strip to both ends with the keyboard and the trackpad. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): scrolled both ends with keyboard and trackpad across all arrangements with no display jumps. |
| HA-5 | Scroll one strip. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): scrolling one strip left the other display's scroll position and focus unchanged. |
| HA-6 | Repeat scrolling on displays with different resolutions and scaling, including the 32-inch TV. | | | | | Pending | |

### Monitor navigation

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HM-1 | Move focus to the display in each direction where one exists. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): `ctrl+alt+cmd-downarrow`/`uparrow` focused Display `1` and Display `3` in current vertical setup. |
| HM-2 | Move a window to the display in each direction where one exists. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): moved `f4` `3->1` (`1272->1017 pt`, 50% relative width) and `f3` `1->3` (`1017->1272 pt`). |
| HM-3 | Issue a monitor command toward a side with no display. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): commands toward all empty directions on both displays moved nothing. |

### Display changes

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HD-1 | Unplug and replug the external display 50 times. | | | | | Pending | |
| HD-2 | Close and open the lid 20 times with two external displays connected. | | | | | Pending | |
| HD-3 | Sleep and wake 50 times, including at least one overnight sleep. | | | | | Pending | |
| HD-4 | Rearrange displays in **System Settings > Displays** while Miri runs. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): rearranging displays while Miri ran kept windows reachable and tiled. |
| HD-5 | Change the main display while Miri runs. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): changing main display kept both strips intact as they were. |
| HD-6 | Change the resolution and scaling of a connected display. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): side-by-side display resolution/scaling changes kept windows on the unchanged display stationary and reachable with the [#656](https://github.com/samanyudas/miri/issues/656) fix ([engine PR #238](https://github.com/samanyudas/paneru/pull/238)) bundled in `0315f4b8`. |
| HD-7 | Unplug a display that shows a native fullscreen window. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Fail** | Hardware check (Sam, 14 Dec 2026, [#657](https://github.com/samanyudas/miri/issues/657), `.audit/v0.1.3-acceptance.md`): migrated windows jittered and some became inaccessible on unplug; after replug (`display_homes.rs:323` no strip), exiting native fullscreen made the window invisible and detached until engine restart. |

### Engine recovery

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HR-1 | Force-quit the engine 10 times during a multi-monitor session. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 10/10 `kill -9` restarts restored exact 2-display `(display, column, row)` layout (manual restart after 3-in-5-min policy on 1, 4, 7, 10). |
| HR-2 | Force-quit the engine 3 times within 5 minutes. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): 3x `kill -9` stopped retries and showed failure, Diagnostics logs, and manual `Restart Engine`. |
| HR-3 | Maximize a tiled window on each display, including a window from a stack, then force-quit the engine. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`, `.audit/v0.1.3-acceptance.md`): stacked `f3` (`2552 pt`) on Display 3 and `f4` (`2040 pt`) on Display 1 restored maximized after `kill -9`, and `ctrl+alt-f` restored `f3` into its stack (`1272 pt`) and `f4` to `1017 pt`. |

### Endurance

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HE-1 | Run an 8-hour working session with two displays and no restarts. | | | | | Pending | |
| HE-2 | Complete the 2-week daily-use period from the release scope. | | | | | Pending | |
