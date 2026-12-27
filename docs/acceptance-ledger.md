# Acceptance ledger

This ledger is the single record of v1 acceptance results.
The [app checklist](../decisions/v1-app-acceptance-checklist.md) and the [multi-monitor checklist](../decisions/v1-acceptance-checklist.md) own what each check means.
This file owns only the recorded result for each check.

## Rules

- Record each result against one frozen release candidate.
  The candidate has a fixed app revision and engine pin.
- Fill every column: app revision, engine pin, macOS version, hardware, result, and evidence.
- Use **Pass**, **Fail**, **Pending**, or **Skipped** as the result.
  An unavailable or unverified check stays **Pending**; **Skipped** is used only when Sam explicitly waives a check.
- Name the kind of evidence: automated observation, manual permission grant, or hardware check.
  Never report one kind as another.
- Link the evidence, such as a CI run, a PR, or a file under `.audit/`.
- A multi-monitor failure fails the blocker.
  After a fix, clear the multi-monitor results and run the full checklist again, as its pass rules require.
- A synthetic key event or a gesture detector test is not trackpad evidence.

## Release candidate

On 16 December 2026, Sam published [`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4) (`c6bc8836`, build `14`, engine `0315f4b8`) as the active release candidate for acceptance runs.
Results below cover 98 **Pass** (59 checks verified directly on `v0.1.4` - 54 automated observations plus 5 manual permission grants and hardware checks - 14 post-`v0.1.4` checks on `4dc2b4c4`/`3c40fb85`/`af1e27cc`/`1dfd2085` and `6dfe93e`/`6f1af6ed`, and 25 hardware checks carried forward from `v0.1.3`), 0 **Fail**, 0 **Pending**, and 7 **Skipped** checks (`AG-14`, `HA-6`, `HD-1`-`HD-3`, `HE-1`, `HE-2`, waived by Sam on 17 Dec 2026).
Full details live in `.audit/v0.1.4-acceptance.md` (`verify-miri` runs `20261216-214306`, `20261216-221626`, `20261216-222200`) and `.audit/v0.1.3-acceptance.md` (`verify-miri` run `20261213-175127`).
Rows stamped `469d6c02` / `a24b9738` (carried forward from `v0.1.3`) or `4dc2b4c4`/`3c40fb85`/`af1e27cc`/`1dfd2085` / `6dfe93e`/`6f1af6ed` (post-`v0.1.4` fixes and engine upgrades) require a full re-run once the final `v1.0.0` candidate is frozen.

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
| S-2 | Focus reveals only the hidden part of a column. Check partly hidden, fully visible, resized, and destination-display columns. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): visible focus stationary (`-2556/-1280`), off-right fixture landed flush at right edge `-4` (display edge `0`). |
| S-3 | After a swipe or modifier scroll, the strip settles on a column, respects the ends, restores stack focus, and resists in a strip that fits. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): swipe and Option-scroll settling, ends, stack focus restore, and resistance in a fitting strip passed. |
| S-4 | Stack heights stay equal after membership changes, and windows with minimum heights never overlap. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): 2-stack `701/701`, 3-stack `468/467/467`; `1100 pt` min-height + normal had zero overlap (`384 <= 384`). |
| S-5 | An overflowing stack overlaps each window only below the top bar above it, and the focused window comes to the front and returns on focus change ([#42](https://github.com/samanyudas/miri/issues/42)). | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): 2x `1100 pt` fixtures overlapped below top bar (`701 pt` exposed) and focused window raised to front (`[95254, 95267] -> [95267, 95254] -> [95254, 95267]`). |
| S-6 | Dragging a tiled window inserts it into a column at the top, middle, or bottom, or opens a new column, on the same and another display, with insertion lines, refusal, edge auto-scroll, and auto-scroll over a column cut off at an edge shared with another display ([#43](https://github.com/samanyudas/miri/issues/43), [#205](https://github.com/samanyudas/miri/issues/205)). | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): real title-bar drags into stack/new column/other display, insertion lines, refusal, and outer + shared-edge auto-scroll passed. |
| S-7 | The stack limit defaults to 5, never exceeds what fits, a Stack command past it starts a new column, and lowering it leaves existing stacks unchanged ([#44](https://github.com/samanyudas/miri/issues/44)). | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): default `5`, lowering to `2` kept 3-stack intact, single join refused, and Stack past limit from 2-stack started a new column. |

## App acceptance

Source: [App acceptance](../decisions/v1-app-acceptance-checklist.md).

### Permission and setup behavior

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AP-1 | Launch Miri without Accessibility permission. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Manual permission grant and hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): revoking **Miri** in **Device Control and Data Access** stopped `miri-engine` cleanly, showed the Accessibility Setup blocker with System Settings link and `Device Control and Data Access` tooltip ([#654](https://github.com/samanyudas/miri/issues/654), [#655](https://github.com/samanyudas/miri/issues/655)), and kept management stopped until permission returned. |
| AP-2 | Grant permission to the identity established by the prototype. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Manual permission grant and hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): re-enabling **Miri** in **Device Control and Data Access** automatically detected trust, relaunched cleanly as needed, started `miri-engine`, and resumed window management. Automated observation (`test-permission-prototype.sh --release` on `v0.1.4`) also returned `observed-granted` with missing-helper and aliased-path checks passing. |
| AP-3 | Test the documented recovery procedure after replacing or moving the installed bundle. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Manual permission grant and hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): after replacing `/Applications/Miri.app` (`v0.1.3` -> `v0.1.4`, build `14`) and relaunching, the verified Accessibility entry restored window management cleanly. |
| AP-4 | Run a competing window manager, including standalone Paneru. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): stand-in `yabai` and `paneru` blocked start, named tool in Setup, auto-started once quit, and left `~/.config/paneru/init.lua` untouched. |
| AP-5 | Turn off **Displays have separate Spaces**. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): turned **Displays have separate Spaces** off; Miri refused to start and explained the logout requirement. |
| AP-6 | Exercise the setup checker for Stage Manager, macOS tiling, and supported macOS gesture conflicts. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): toggled Stage Manager, macOS tiling, and gesture conflicts; Setup flagged each with System Settings links without changing macOS settings. |
| AP-7 | Exercise a non-gesture setup check whose setting cannot be inspected. | `3c40fb85` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation via developer setup-inspection seam (`verify-miri` `20261217-070130`, `-miriDevSimulateUnreadableSetup YES`, per [miri-v1.md](specs/miri-v1.md)): Setup showed `Displays have separate Spaces: Not checked`, `Stage Manager: Not checked`, and `macOS window tiling: Not checked` with manual instructions and `Open System Settings` links, never presented them as passed, and kept management running. |

### App lifecycle and recovery

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AL-1 | Close and reopen Settings through the menu bar or Dock entry. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): closed Settings while engine kept answering `query active`, reopened Settings cleanly. |
| AL-2 | Select Stop and relaunch Miri. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): Stop persisted `managementStopped = 1` across relaunch with no engine started. |
| AL-3 | Start management and select Quit Miri. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): Quit stopped both app and helper cleanly (0 running). |
| AL-4 | Check the launch-at-login setting on a new installation. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): confirmed **Launch at login** defaults on and launches Miri after log out and log in. |
| AL-5 | Crash the engine once while Settings remains open. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): `kill -9` engine while Settings open kept app alive, auto-restarted engine, and restored layout. |
| AL-6 | Cause three engine crashes within five minutes. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): 3x `kill -9` stopped retries (`engine=None`), showing failure, Diagnostics, and `Restart Engine`. |
| AL-7 | Perform a successful manual restart. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): manual `Restart Engine` reconciled state and reset crash counter (next `kill -9` auto-restarted). |

### Window accessibility after management ends

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AW-1 | Prepare managed windows beyond both visible ends of a scrolling strip. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): 4 fixtures overflowed both ends (`x=-506` off-left and `x=2039` off-right on 2048 display). |
| AW-2 | Select Stop and verify access to every previously managed window while management remains stopped. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): after Stop, all 4 fixture AX frames lay on-display. |
| AW-3 | Prepare off-screen managed windows again and select Quit Miri. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): with fixtures off both ends, Quit left all 4 AX frames on-display. |
| AW-4 | Prepare off-screen managed windows again and cause an unrecoverable engine failure. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): after 3rd crash left engine dead (`engine=None`), per-PID `AXUIElement` read confirmed stranded fixture (`vis=0.0` at `x=-3827`) recovered on-display (`vis=1.0` at `x=-1914`). |
| AW-5 | Repeat the failure check when the engine cannot execute its clean-shutdown handler. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): 3rd crash used `SIGKILL` (no clean-shutdown handler) and `WindowRestorer` returned every stranded fixture on-display; granted `test-window-recovery.sh --release` also passed (`recovered`). |
| AW-6 | Repeat these checks across the native Spaces and display arrangements in the multi-monitor checklist. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): Stop, Quit, and force-quit recovery across 2+ native Spaces and horizontal/vertical display arrangements kept every previously off-screen window reachable and focusable. |

### Configuration behavior

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AC-1 | Change gaps and width presets through Settings. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): changed `Between windows` (`8->10`) and presets (`[0.3, 0.5, 0.7]`) live under same engine PID (`22446`). |
| AC-2 | Relaunch Miri. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): `inner_gap = 10` and `[0.3, 0.5, 0.7]` stayed in effect after relaunch. |
| AC-3 | Edit `~/Library/Application Support/Miri/config.toml` externally with valid settings. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): external edit `inner_gap = 16` detected and applied live (`16 pt`). |
| AC-4 | Introduce invalid TOML. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): kept engine running with last valid settings, showed Line error, and left invalid file untouched. |
| AC-5 | Make the configuration file unwritable and attempt a setting change. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): `chflags uchg` reported save/permission error, kept valid settings, and left file untouched. |
| AC-6 | Check standalone Paneru configuration before and after these operations. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): `~/.config/paneru/init.lua` SHA-256 unchanged (`29b81376...`). |
| AC-7 | Check a new installation's layout defaults. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-214306`, `.audit/v0.1.4-acceptance.md`): fresh install generated `[0.25, 0.33, 0.5, 0.66, 0.75]`, `8 pt` inner/outer gaps, and `stack_limit = 5`. |
| AC-8 | Upgrade an installation whose configuration needs migration. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): v4->v7 migration created backup in `config.toml.backups/` and preserved custom gaps (`12`/`10`), presets, and bindings. |
| AC-9 | Exercise a migration that cannot preserve user values. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): non-integer `default_bindings_version` left original file untouched and showed error in Settings. |

### Shortcuts and layout behavior

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AS-1 | Record several shortcuts for one action. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): added `ctrl+alt-u` alongside `ctrl+alt-c` for `Centre column`; both centered fixture at `x=-1918`. |
| AS-2 | Test supported non-US keyboard layouts, including AZERTY, QWERTZ, and Dvorak. | `4dc2b4c4` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261217-002340` on `6dfe93e` and live check on `v0.1.4`, [#658](https://github.com/samanyudas/miri/issues/658) closed as working as designed): switching `Australian -> ABC-AZERTY -> ABC-QWERTZ -> Arabic -> Dvorak` bound all 8 Dvorak letter keys with 0 collisions and all 8 (`W/S/K/J/A/D/H/L`) moved focus cleanly; hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`) passed arrows, AZERTY, QWERTZ, and Arabic. |
| AS-3 | Upgrade an installation with custom bindings. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): v4->v7 preserved custom `ctrl+alt-h`/`l`, filled unused v7 default, and `Reset to Defaults… -> Replace` restored defaults. |
| AS-4 | Exercise the v1 bindings in [Keybinding reference](../decisions/keybinding%20reference.md). | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): horizontal/vertical focus, numbered jump (`ctrl+alt-7` restoring stack focus `95101`), resize, stack/unstack, maximize, and monitor navigation passed. |
| AS-5 | Open a new resizable window. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): new fixture opened at `1276 pt` (50% of 2560 tiling area) while existing fixture kept `1684 pt`. |
| AS-6 | Adjust column width and window height. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): width `+128 pt` (5% of 2560), height `+70 pt` (5% of 1440). |
| AS-7 | Open fixed-size windows and Miri's settings. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200` on `v0.1.4` confirmed fixed-size float) + hardware check (Sam, 13 Dec 2026 on `v0.1.3`, `.audit/v0.1.3-acceptance.md`): fixed-size windows, Settings, and Chrome PiP (frontmost and background) passed. |
| AS-8 | Focus different columns in a strip that fits, then in a strip that overflows. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): minimal focus scroll and real trackpad swipe settling passed. |
| AS-9 | Check the layout with a visible Dock. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): turned Dock auto-hide off; tiled layout reserved Dock space automatically. |
| AS-10 | Enable macOS Reduce Motion with Miri's disable-animation setting off. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): enabled macOS Reduce Motion with Miri animations on; strip movement became instant. |
| AS-11 | Turn off Reduce Motion and enable Miri's disable-animation setting. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): Reduce Motion off, unchecking `Animate window movement` wrote `animations = false`. |
| AS-12 | Check v1 controls and bindings for deferred work. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): no virtual-workspace or tabbed-column controls or bindings in Settings or `config.toml`. |
| AS-13 | Record a shortcut already assigned to a different Miri action. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): recording `ctrl+alt-f` on `Centre column` showed rejection notice and kept both bindings unchanged. |
| AS-14 | Record a shortcut with a known macOS conflict. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): recording `cmd-c` warned about macOS Copy conflict (`Cancel` / `Use Anyway`) without replacing bindings. |
| AS-15 | Maximize a tiled window with ⌃⌥F, then move focus to the left and right past it, and swipe the strip past it. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): `⌃⌥F` maximize/focus-past, trackpad swipe past, title-bar double-click restore, and floating double-click Zoom/Fill passed. |
| AS-16 | Set **Maximized stacked window opens** to **Left of its stack**, then to **Right of its stack**, and maximize a stacked window each time. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): maximized right (`2552 pt`) and left (`2552 pt`) of its stack and restored into stack each time. |
| AS-17 | Start Miri with a configuration that binds `window_fullwidth` to a shortcut. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): `window_fullwidth = "ctrl+alt-f"` toggled maximize (`1276->2552->1276`), listed under `Maximize or restore window`, no duplicate binding added. |

### Strip gestures and conflict handling

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AG-1 | Inspect the strip gesture controls. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): Gestures offers `Three`, `Four`, and `Off` only; five-finger unavailable. |
| AG-2 | Run initial setup without verified gesture usability. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-214306`, `.audit/v0.1.4-acceptance.md`): fresh `--initial-setup` under 4-finger macOS conflict recommended `Four` (`strip_gesture = "four"`), kept swipe off (`fingers_count` absent), and kept keyboard focus (`fixture-1`/`fixture-2`) working. |
| AG-3 | Run initial setup with four-finger usability verified and no macOS conflict. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): clearing the macOS 4-finger conflict enabled 4-finger strip swipe automatically with no gesture test and worked on the real trackpad. |
| AG-4 | Exercise the supported three-finger and four-finger strip gestures on real hardware. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): real three-finger and four-finger trackpad swipes scrolled smoothly. |
| AG-5 | Reverse swipe direction through Settings and relaunch Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261213-175127`) + hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): reversed direction persisted across relaunch and reversed real trackpad strip motion. |
| AG-6 | Select Off. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): `strip_gesture = "off"`, swipe off, keyboard focus (`94911->94902`) continued working. |
| AG-7 | Confirm a known macOS conflict with the selected strip gesture. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): selecting `Four` disabled swipe (`Off: macOS uses this swipe`), showed manual fix, and kept keyboard working. |
| AG-8 | Make gesture conflict detection unavailable. | `3c40fb85` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation via developer setup-inspection seam (`verify-miri` `20261217-070130`, `-miriDevSimulateUnreadableSetup YES`, per [miri-v1.md](specs/miri-v1.md)): Setup showed `Three-finger strip swipe: Unable to verify`, Gestures showed `Off until tested: not tested yet` with `Test Gesture…` enabled, and `fingers_count` stayed omitted from `config.toml`. |
| AG-9 | Complete a real gesture test with consistent strip movement and no unintended macOS actions. | `af1e27cc` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 17 Dec 2026 on `Miri Developer.app` `af1e27cc` / `6dfe93e` via developer setup-inspection seam `-miriDevSimulateUnreadableSetup YES`, `verify-miri` `20261217-110611`): real three-finger trackpad swipes scrolled both ways with no macOS action, waited for explicit **Yes** confirmation, then showed `On, verified by user test on 17 Dec 2026`, saved `gestureVerification`, and wrote `fingers_count = 3`. |
| AG-10 | Relaunch Miri after selecting and persisting a gesture preference. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`; plus `20261217-070504` on `3c40fb85` confirming a saved reversed `gestureVerification` survives relaunch under unreadable setup). |
| AG-11 | Fail or leave a gesture test inconclusive. | `3c40fb85` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation via developer setup-inspection seam (`verify-miri` `20261217-070130` 20s timeout inconclusive + `20261217-070504` explicit `No` denial): both showed `"The swipe stays off. Keyboard shortcuts keep working."`, kept `fingers_count` absent, and `ctrl+alt-leftarrow`/`ctrl+alt-rightarrow` kept moving focus (`97341 <-> 97332`). |
| AG-12 | Confirm a known macOS conflict despite a user test or user confirmation. | `3c40fb85` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261217-070504`): with an active saved 4-finger `gestureVerification` (`fingers_count = 4`), normal relaunch under Sam's real `TrackpadFourFingerHorizSwipeGesture=2` conflict switched Gestures to `Off: macOS uses this swipe` and removed `fingers_count` from `config.toml` while `gestureVerification` remained saved. |
| AG-13 | Change the finger count, then separately change the direction. | `3c40fb85` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation via developer setup-inspection seam (`verify-miri` `20261217-070130`): switching `Three -> Four` and `Follow fingers -> Reversed` each invalidated the saved `gestureVerification`, returned Gestures to `Off until tested: not tested yet`, and re-offered `Test Gesture…`. |
| AG-14 | Upgrade macOS, then separately upgrade the bundled engine. | | | | | Skipped | Waived by Sam (17 Dec 2026); relaunch persistence verified live (`20261217-070504`, `3c40fb85`) and macOS-upgrade invalidation covered by `GestureStateTests`. |
| AG-15 | Detect a change to relevant macOS gestures, then separately report such a change through Miri. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): toggling macOS full-screen swipe between 3 and 4 fingers auto-disabled and auto-re-enabled Miri's swipe with no test. |
| AG-16 | Check keyboard window management while a gesture is Off pending retesting. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): keyboard focus (`94902->94911`) worked while swipe was disabled. |

### Updates and diagnostics

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| AU-1 | Check the default update policy on a new installation. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation ([`v0.1.4`](https://github.com/samanyudas/miri/releases/tag/v0.1.4), `.audit/v0.1.4-acceptance.md`): `Miri.app/Contents/Info.plist` sets `SUEnableAutomaticChecks = true`, `SUScheduledCheckInterval = 86400`, `SUFeedURL`, and `SUPublicEDKey`, and leaves `SUAutomaticallyUpdate` unset (daily check on by default, asks before installing). |
| AU-2 | Enable automatic updates and start Miri with an update available. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, [#82 comment](https://github.com/samanyudas/miri/issues/82#issuecomment-7670457628)): silent background Sparkle 2 update `v0.1.2` -> `v0.1.3` (build `12`, EdDSA verified) installed without prompt and preserved `config.toml` and Accessibility. |
| AU-3 | Open logs and use **Copy Diagnostics**. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): local logs + preview before copying with `0.1.4 (14)`, engine `0315f4b8`, displays, setup/permission status, engine status, and redacted logs. |
| AU-4 | Observe network activity during management, update checks, and update downloads. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-214306`, `.audit/v0.1.4-acceptance.md`): steady-state `lsof -nP -i` showed zero open sockets on `Miri` and `miri-engine` during active management; no telemetry or window-management network code. |
| AU-5 | Exercise diagnostics with known window titles, document paths, usernames, and raw configuration values in the test data. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-221626`, `.audit/v0.1.4-acceptance.md`): preview and clipboard redacted injected title, path, and username (`leaks=[]`) and excluded raw `config.toml`. |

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
| HQ-1 | Scroll each strip in a horizontal and then a vertical arrangement. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): scrolled each strip in horizontal and vertical arrangements; no off-screen window jumped displays. Horizontal 5+5 scrolling was also re-verified on `1dfd2085` / `6f1af6ed` ([#807](https://github.com/samanyudas/miri/issues/807), automated `verify-miri` `20261227-095819` 5/5 + Sam 3-finger swipe hardware check, 27 Dec 2026); vertical arrangement carried from `v0.1.3`. |
| HQ-2 | Scroll one strip. | `1dfd2085` | `6f1af6ed` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261227-095819`, 5+5 windows per strip, 5/5 pass) + hardware check (Sam, 27 Dec 2026, 3-finger trackpad swipes, [#807](https://github.com/samanyudas/miri/issues/807)): scrolling one display left the other display's strip positions, widths, and focus unchanged. |
| HQ-3 | Move focus and a window to the other display in both directions. | `1dfd2085` | `6f1af6ed` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261227-095819` and `20261227-100242`, [#807](https://github.com/samanyudas/miri/issues/807)): 5/5 cross-display focus, `window_nextdisplay` (`1021 -> 1277 -> 1021 pt`), and cross-display title-bar drag both ways across `x=0` passed. |
| HQ-4 | Unplug and replug the external display 3 times. | `1dfd2085` | `6f1af6ed` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 27 Dec 2026 on `Miri Developer.app` `1dfd2085` / `6f1af6ed`, [#807](https://github.com/samanyudas/miri/issues/807)): 3x external display unplug/replug kept all windows reachable and returned them intact to their strips. |
| HQ-5 | Close and open the lid once with an external display connected. | `1dfd2085` | `6f1af6ed` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 27 Dec 2026 on `Miri Developer.app` `1dfd2085` / `6f1af6ed`, [#807](https://github.com/samanyudas/miri/issues/807)): lid close/open with external display connected returned windows intact to their displays and strips. |
| HQ-6 | Sleep and wake 3 times. | `1dfd2085` | `6f1af6ed` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 27 Dec 2026 on `Miri Developer.app` `1dfd2085` / `6f1af6ed`, [#807](https://github.com/samanyudas/miri/issues/807)): 3x sleep/wake preserved displays and window layout intact. |
| HQ-7 | Force-quit the engine once. | `1dfd2085` | `6f1af6ed` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261227-100242`, [#807](https://github.com/samanyudas/miri/issues/807)): 3/3 `SIGKILL` recoveries on 5+5 dual-display strips (including dual-display maximize + 3-crash CrashPolicy manual `Restart Engine`) restored all 10 windows and widths. |

### Arrangements and scrolling

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HA-1 | Arrange displays horizontally, with the external display on the left and then on the right. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): external display left and right arrangements passed. |
| HA-2 | Arrange displays vertically, with the external display above and then below. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): external display above and below arrangements passed. |
| HA-3 | Repeat each arrangement with the laptop as the main display and then with the external display as the main display. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): repeated horizontal and vertical arrangements with laptop main and external main. |
| HA-4 | Scroll every strip to both ends with the keyboard and the trackpad. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): scrolled both ends with keyboard and trackpad across all arrangements with no display jumps. |
| HA-5 | Scroll one strip. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 13 Dec 2026, `.audit/v0.1.3-acceptance.md`): scrolling one strip left the other display's scroll position and focus unchanged. |
| HA-6 | Repeat scrolling on displays with different resolutions and scaling, including the 32-inch TV. | | | | | Skipped | Waived by Sam (17 Dec 2026). |

### Monitor navigation

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HM-1 | Move focus to the display in each direction where one exists. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): `ctrl+alt+cmd-rightarrow`/`leftarrow` focused Display `1` and Display `3` in side-by-side setup. |
| HM-2 | Move a window to the display in each direction where one exists. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): moved fixture `3->1` (`1276->1020 pt`, 50% relative width) and `1->3` (`1020->1276 pt`). |
| HM-3 | Issue a monitor command toward a side with no display. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): commands toward all empty directions on both displays moved nothing. |

### Display changes

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HD-1 | Unplug and replug the external display 50 times. | | | | | Skipped | Waived by Sam (17 Dec 2026). |
| HD-2 | Close and open the lid 20 times with two external displays connected. | | | | | Skipped | Waived by Sam (17 Dec 2026). |
| HD-3 | Sleep and wake 50 times, including at least one overnight sleep. | | | | | Skipped | Waived by Sam (17 Dec 2026). |
| HD-4 | Rearrange displays in **System Settings > Displays** while Miri runs. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): rearranging displays while Miri ran kept windows reachable and tiled. |
| HD-5 | Change the main display while Miri runs. | `469d6c02` | `a24b9738` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 14 Dec 2026, `.audit/v0.1.3-acceptance.md`): changing main display kept both strips intact as they were. |
| HD-6 | Change the resolution and scaling of a connected display. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 16 Dec 2026, `.audit/v0.1.4-acceptance.md`): side-by-side display resolution/scaling changes kept windows on the unchanged display stationary and reachable with the [#656](https://github.com/samanyudas/miri/issues/656) fix ([engine PR #238](https://github.com/samanyudas/paneru/pull/238)) bundled in `0315f4b8`. |
| HD-7 | Unplug a display that shows a native fullscreen window. | `4dc2b4c4` | `6dfe93e` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Hardware check (Sam, 17 Dec 2026 on `Miri Developer.app` `4dc2b4c4` / `6dfe93e`, [#657](https://github.com/samanyudas/miri/issues/657), [engine PR #249](https://github.com/samanyudas/paneru/pull/249), [#700](https://github.com/samanyudas/miri/pull/700)): unplugging and replugging the external display with a native fullscreen window kept windows stable and reachable, and exiting fullscreen returned the window cleanly to its strip with zero `Unable to get active workspace id!` or `display_homes` no-strip warnings in `engine.log`. |

### Engine recovery

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HR-1 | Force-quit the engine 10 times during a multi-monitor session. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): 10/10 `kill -9` restarts restored exact 2-display `(display, column, stack)` layout (manual `Restart Engine` after 3-in-5-min policy on iterations 2, 5, 8). |
| HR-2 | Force-quit the engine 3 times within 5 minutes. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): 3x `kill -9` stopped retries and showed failure, Diagnostics logs, and manual `Restart Engine`. |
| HR-3 | Maximize a tiled window on each display, including a window from a stack, then force-quit the engine. | `c6bc8836` | `0315f4b8` | `27.0.1 (26A434)` | M3 MBA, 2560x1440 + Built-in | **Pass** | Automated observation (`verify-miri` `20261216-222200`, `.audit/v0.1.4-acceptance.md`): stacked `f3` (`2552 pt`) on Display 3 and tiled `f4` (`2040 pt`) on Display 1 restored maximized after `kill -9`, and `ctrl+alt-f` restored `f3` into its stack and `f4` to `1020 pt`. |

### Endurance

| ID | Check | App revision | Engine pin | macOS | Hardware | Result | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| HE-1 | Run an 8-hour working session with two displays and no restarts. | | | | | Skipped | Waived by Sam (17 Dec 2026). |
| HE-2 | Complete the 2-week daily-use period from the release scope. | | | | | Skipped | Waived by Sam (17 Dec 2026). |
