---
name: verify-miri
description: Drive Miri Developer on Sam's Mac desktop to reproduce bugs or verify user-facing behavior end to end.
---

# Verify Miri Developer

Miri Developer is a menu bar app that runs a window manager engine, `miri-engine`.
A user touches it through global shortcuts, trackpad swipes, window drags, and the Settings window.
This skill drives the shortcuts and Settings the way a user does, reads the result from both the engine and macOS, and keeps the proof outside the repository.

Every command below runs from the repository root of the checkout you test.
`V` stands for `.claude/skills/verify-miri/scripts/verify-miri`.

## Rules

- There is one desktop and one active window manager.
  Two builds cannot run side by side, because their engines fight over windows and input taps (and builds with the same bundle ID share their Mach service, window session file, and user defaults).
  `Miri.app` (`io.github.samanyudas.miri`) and `Miri Developer.app` (`io.github.samanyudas.miri.dev`) keep separate `Application Support/<CFBundleName>/` folders, Mach services, and defaults, so `V` reads each bundle's `Info.plist` to target the right paths.
  A run replaces Sam's running build, and must put it back.
- Every drive runs between `V begin` and `V end`.
  `end` and `renew` take the same `--owner` as `begin`, and refuse a run that another thread owns, because the run record is shared by every thread on this Mac.
  When `begin` fails because another thread's run is in progress, wait for the lock. Never run `end` for it.
  `begin` takes the [live-test lock](../../../docs/AI-CONTRIBUTIONS.md#take-the-live-test-lock), backs up the window session, and swaps in the test build.
  `end` puts back the session and Sam's build, and releases the lock.
  Before you ask Sam for a hand check, run `end --keep-test-build` instead, so the test build stays as Sam's build.
  Run `end` also after a failure.
- Reading `V doctor`, `V query`, logs, or the AX tree is not a drive and needs no lock.
- Run `V doctor` right before `begin`.
  If its idle line says Sam used the Mac in the last minute and Sam did not ask for this run, ask before you drive.
  Check running T3 threads for a recent "testing live" message too. The lock covers agents, not Sam.
- Evidence stays in `~/.cache/miri/verify-miri/runs/<run id>/`. Never commit it.
  Only `capture` and `record` files go to GitHub, through `upload`, as [Capture evidence](../../../docs/AI-CONTRIBUTIONS.md#capture-evidence) describes.
  `snapshot` PNGs come from `screencapture` and are not checked for other windows, so never upload them.
- Prove behavior through the user's path: a key press, an AX press on a visible control, or an app that opens a window.
  `V send-cmd` sends engine commands directly. Use it only to set up a starting state, never as the proof.

## Launch

1. Build the test bundle with the repository's own command.
   `make build` writes `.build/app/Miri Developer.app` and `.build/debug/AXFixture`.
   On this Mac's nearly full disk, run `CARGO_INCREMENTAL=0 CARGO_PROFILE_DEV_DEBUG=0 make build`.
   A fresh worktree needs `git submodule update --init vendor/paneru` and `scripts/fetch-sparkle.sh` (or `make setup`) first. Its first engine build takes several minutes.
2. Run `V doctor`. Every line must be `ok`.
3. Run `V begin --owner "<thread name and id>" --minutes 15 --task "<what the run does>"`.
   Pass `--app <bundle>` to test another build.

`begin` does these steps and logs each one:

- Takes the lock, or stops and prints the holder.
- Copies the test bundle's `config.toml` and user defaults to `<run>/backup/` (and the previous bundle's defaults to `previous-defaults.plist` when swapping across bundles, such as `/Applications/Miri.app` to `Miri Developer.app`).
- Records the running build's bundle path.
- Records every strip of the running build in `<run>/backup/layout.json`: each window by window ID and app name, with its Space, row, display, and position in the row.
- Quits the running build with SIGTERM, and waits for its app and engine to exit.
- Copies `state.json` (the window session) to `<run>/backup/` (and `previous-state.json` when the previous build uses another bundle's support folder). The engine saves the session when it exits, so this copy comes after the quit.
- Opens the test bundle (passing `-managementStopped NO` if the test bundle was stopped while a different bundle such as `/Applications/Miri.app` was running) and waits until it is usable: the engine runs, logs `Session restore applied`, and answers `query active`.
  A launch prints a line such as `ready after 2.3 s: Session restore applied: matched=12, strips=2, missing=0`.

When the test build starts no engine, `begin` fails with the Settings status.
The usual causes are a saved Stop (`managementStopped = 1`), a setup check that blocks start, or a Kelviq license gate (when built with `.env.local` present and without `MIRI_SKIP_LICENSE=1` or a valid license, which also redirects `V settings` to `Activate Miri`).
Run `V end --owner "<thread name and id>"` at once in that case.

## Doctor

`V doctor` is read-only and safe at any time. It exits 1 on any `FAIL` line and reports:

- the lock holder and the keyboard and trackpad idle time
- every running Miri Developer app and engine, an orphan engine, and an engine whose binary was rebuilt after launch
- the test bundle, its engine revision, and the checkout HEAD
- the AXFixture binary, the session file, free disk space, and the compiled helper tools
- during a run: whether the running app is this run's test build, and whether this run holds the lock
- whether the engine answers, the Settings status text, and `managementStopped`

Run it first whenever anything looks wrong.

## Drive

Each drive command logs to `<run>/log.txt` with a timestamp.

| Command | It does |
| --- | --- |
| `V fixture --count 2` | Opens AXFixture windows named `fixture-1`, `fixture-2`, and so on. Each one is wrapped in a minimal app in `<run>/fixtures/` and opened with `open`, so macOS brings it forward as when a person opens an app. Each window can resize, so the engine tiles it as a column. `--windows 2` opens two windows inside the same fixture app bundle ID so they form a same-app stack when stacked. `--fixed` makes a window that cannot resize, which the engine floats. `--min-height 1100` makes a window that refuses a frame shorter than 1100 points, as an app with a minimum height does. `--max-width 600` caps its width at 600 points. `--width 2560 --display 3` opens a window 2560 points wide at the top left of display 3, as an app that remembers its size does. `--resize-delay-ms 300` delays applying resize requests asynchronously by 300 ms without blocking the AppKit main loop. `--partial-apply` applies move changes while keeping the original window size (reproducing `paneru#252`). `--background` opens it without taking focus, as an app that an updater relaunches does. `--hidden` opens it hidden, as a login item set to hide does. |
| `V show fixture-1 [--timeout 2]` | Shows a hidden fixture app, as a click on its Dock icon does. Exits 1 unless the engine tiles its window within `--timeout` seconds, and logs how long it took. |
| `V key "ctrl+alt-leftarrow"` | Presses a chord, written as in `config.toml` (including named keys and punctuation aliases such as `;` and `'`), at the HID event tap. |
| `V pointer hover dock-slot:0 --dwell-ms 450` | Moves, hovers, or clicks inside this run's interactive owned windows only (`fixture-<N>`, `dock`, `dock-slot:<index>`, `picker`, `picker-row:<index>`, `settings`, or an in-bounds `xy:<x>,<y>`). Resolves dock slots and picker rows by Accessibility identifier, confirms the live input recipient and owner PID before posting (refusing occluded windows and click-through panels), and clears all modifier flags on every synthetic `CGEvent`. |
| `V focused [--wait-for fixture-1]` | Prints the engine's focused window and macOS's frontmost app, named as fixtures. With `--wait-for`, exits 1 unless both views show that fixture within `--timeout` seconds (3 by default). |
| `V snapshot <label>` | Writes `<label>.json` (the focus record and every fixture's frame, focus, visibility, and floating state) and one PNG per fixture window. |
| `V capture <label>` | Writes `media/<label>.png`: the fixtures' display with only the run's fixture windows drawn, over plain grey. `--settings` adds the test build's Settings window, `--dock` adds the test build's Miri dock HUD and Stack Picker panels (`layer=1001` and `layer=1002`, requiring a fixture-only strip on that display so tooltips and picker rows cannot render real app titles), `--menu-bar` captures only Miri's own menu bar status item via ScreenCaptureKit, `--notice` captures only Miri's open banner, System Settings guide, or menu bar popover, works while the engine is stopped, and takes no other option, `--disposable-window <id>` adds a disposable window opened after `begin` (such as a synthetic mounted DMG in Finder, refusing any window that existed at `begin`), `--overview` adds the engine's open window overview (`layer=1000`, on a display whose strip holds only fixtures), and `--display <id>` picks another display. |
| `V record start <label>` | Starts an MP4 recording of the same view (with `--dock`, dynamically tracks `test_pid`'s `layer=1001` and `layer=1002` panels as contextual peek or Stack Picker open and close, can start while contextual peek is hidden, and aborts if a non-fixture window appears on the display). `--overview` aborts in the same case, except for windows of this run's own engine, which opens a tiny helper window when a display leaves a full-screen window. The recording never shows that helper. Run the action, then `V record stop`, which writes `media/<label>.mp4`. It stops on its own after `--max-seconds` (60 by default), and `end` stops a recording that still runs. |
| `V upload --pr <number> --body-file <description.md> <files>` | Replaces the entire PR description with the supplied Markdown and verified attachments. Needs no active run. |
| `V upload --pr <number> --comment-file <comment.md> <files>` | Posts a new PR comment with verified attachments. Use only for an authorized comment. |
| `V settings` | Reopens the test app, which shows Settings, as a user does from Finder or Spotlight. It exits 1 only when no Settings window shows within 5 s, and logs the status text when the page has one. |
| `V relaunch [--language de]` | Quits the test build with SIGTERM and opens it again, to check what it keeps across launches, such as a saved Stop. A build that starts no engine is a result, not a failure. `--language` starts it in that language through `-AppleLanguages`, without changing the Mac's language. `--initial-setup` shows the Set Up Miri window, as on the first launch. `--double-length` shows every interface text twice. `--unreadable-setup` passes `-miriDevSimulateUnreadableSetup YES` so `Miri Developer` simulates unreadable setup and gesture preferences without modifying macOS settings. |
| `V cutoff` | Sets Settings to its default 880 by 640 size, shows each page, and logs every text that is cut off. It exits 1 when one is. It then puts the window size back. Run it after `relaunch --double-length` or `--language` to check that long text wraps. |
| `V ax test press "General"` | Presses Settings pages, switches, segmented options, popup buttons, and buttons by accessibility identifier (such as `miri.page.layout` or `miri.layout.dock.placement.left`), title, accessibility description, or help text, in order. It matches identifiers before localized titles and looks for each target again after the previous press, so a page and a control on it work in one call. `set-value <target> <text>` focuses a text or search field by placeholder, description, title, help text, identifier (or `*`), and sets its `AXValue`. `dump` lists every element with its placeholder, help text, and identifier, `status` prints the status text of the page that shows, `windows` lists window numbers, and `element-frame <panel-id> <element-id>` prints the screen rect of a named control inside a specific panel. |
| `V empty-display` | Hides each app with a managed window on the built-in display, so the display has none. `end` shows the apps again. [Empty a display](#empty-a-display) has the steps. |
| `V standin yabai` | Runs a harmless compiled process named `yabai`, so the Setup page reports a competing window manager. |
| `V bench-scroll [--cycles 20]` | Drives consecutive tiled fixtures on one strip through repeated focus-scroll cycles using the configured focus chords, requiring observed focus transitions on every cycle while sampling `Miri` and `miri-engine` CPU %, Darwin `rusage` CPU time, retired instructions, cycles, wakeups, and footprint into `<run>/bench-scroll.json` without `sudo`. |
| `V soak [--seconds 300]` | Runs an endurance churn loop on disposable fixtures (focus, resize, spawn/close, config reload), sampling engine RSS, open file descriptors (`lsof`), and `tccd` / `EMFILE` / ScreenCapture prompt counts into `<run>/soak.json`. Exits 1 on leaks, crashes, or prompt loops. |
| `V fuzz [--steps 20 --seed 42]` | Runs a seeded randomized Settings + disposable-fixture fuzz pass (sidebar switches, `cutoff`, Shortcuts search, fixture chords, spawn/close, optional `--config-faults`), checking app/engine liveness and layout invariants after every step into `<run>/fuzz.json`. |
| `V rc-sweep [--soak-seconds 60]` | Runs one repeatable pre-release acceptance sweep (dual-fixture focus/tiling, multi-language `cutoff`, `fuzz`, and `soak` with RSS/FD limits) and writes `<run>/rc-sweep.json` and `<run>/rc-sweep.md` for `docs/acceptance-ledger.md`. |
| `V watch 12` | Logs every Miri app and engine start and exit for 12 seconds, at 50 ms intervals. Start it in the background before a fast sequence. |
| `V query active` | Prints engine state. Window titles can be private. Never paste titles other than the fixtures'. |
| `V send-cmd window focus first` | Sends an engine command, for setup only. |
| `V renew --owner "<thread>" --minutes 15` | Extends the lock for a long run. |

Both upload commands publish immediately with `gh --attach`.
Both default to `samanyudas/miri`.
For a Paneru fork PR, add `--repo samanyudas/paneru` and use the fork's PR number.
Review every capture before upload.
Use distinct filenames and reference them as `![Before](./before.png)` in the Markdown.
For videos, put `![](./before.mp4)` in its own paragraph.
Follow [Capture evidence](../../../docs/AI-CONTRIBUTIONS.md#capture-evidence) to preserve existing text and check the result.
If the command fails, inspect the PR before retrying because GitHub can publish partial results.

Use stable handles:

- Fixtures by name and window ID, never by position or another app's title.
- Settings controls by identifier (`miri.page.layout`, `miri.layout.dock.show`, `miri.layout.dock.placement.left`, `miri.layout.focus_on_close.left`) or by title: the sidebar pages `Setup`, `General`, `Layout`, `Window Rules`, `Shortcuts`, `Gestures`, `Diagnostics`, `License`, and buttons such as `Start Window Management`, `Stop Window Management`, `Restart Engine` (on Diagnostics), `Check Again` (on Setup).
  When several buttons share a title, use the `id:` or help text that `dump` shows, such as `miri.layout.dock.placement.right` or `Add a shortcut for Focus column right`.
- Shortcuts by the chord in `config.toml`, which [Bindings.swift](../../../Sources/MiriCore/Bindings.swift) writes.

The feature map in [features/README.md](features/README.md) has one recipe per feature.

### Empty a display

Some tests need a display that has only the run's fixtures.
Since [#364](https://github.com/samanyudas/miri/issues/364), the engine keeps one strip per native Space and has no command that switches to an empty strip.
Hide the apps that have windows there instead:

1. Run `V empty-display` after `begin` and before `V fixture`.
   It hides, as Command-H does, each app that has a managed window on the built-in display, in any Space.
   Pass `--display <id>` for another display, with an ID from `V query state`.
   It then waits until `query state` shows no window on that display other than the run's fixtures, and exits 1 if one stays.
2. A new fixture opens on the display that has focus, which is now the other display.
   After each `V fixture`, move it with `V send-cmd window movedisplay <direction>`, such as `south` for the built-in display under Sam's external display.
   Check with `V query state` that each fixture names the emptied display.
3. Run the test.
4. Run `V end`. It quits the test build, shows the hidden apps again, and then puts back the session and Sam's build.
   The layout check then proves that every window is back in the strip, display, and position it had at `begin`, and within 2 points of its width then.

An app can show itself again after `empty-display` hid it.
On 2026-11-25, Preview came back once and Notion twice, with nobody at the Mac, and Notion took the first column.
Run `V query state` right before each step that needs the empty strip, and run `empty-display` again when a window is back.

A hidden app hides its windows on every display, so the other display can lose windows too.
The engine takes hidden windows out of their strips and returns each one to its old slot when the app shows again.
Engines before `4b640f7` tile the windows of an app that was hidden before the engine started, when the app still lists them over Accessibility, as Beeper does ([#374](https://github.com/samanyudas/miri/issues/374)).
A hidden fixture app is not affected, because Accessibility lists no window for it.
For an app that is already hidden, `empty-display` shows it for a moment and hides it again, and `end` leaves it hidden.
Do not move windows to another display to empty one: the session restore keeps each window on the display that macOS reports, so `end` then reports `MOVED:` lines.

## Evidence

A proof has these parts, all in the run folder:

- `log.txt`: every step with its time, including the build that ran, the lock, the key press, and the session restore result.
- One `snapshot` before the action and one after each action. The JSON shows both views of focus: the engine's `focused_window_id` and macOS's frontmost process.
- The fixture PNGs. The focused fixture shows colored window buttons, and the others show grey ones.
- For a side effect, a second view of it: `defaults read io.github.samanyudas.miri.dev <key>`, a `config.toml` diff against `<run>/backup/config.toml`, or engine log lines from `~/Library/Application Support/Miri Developer/Logs/engine.log`.

A proof fails when only one view changed.
For example, the engine reports a new focus while macOS keeps another app in front.
Report that as a failure. Do not wait longer or retry until it passes.

## Cleanup

`V end --owner "<thread name and id>"` does these steps, and continues past a failed step:

1. Stops the fixtures and stand-ins this run started, by recorded process ID.
2. Quits the test build with SIGTERM and waits for its engine to exit.
   Then it shows the apps that `empty-display` hid, also when the test build still runs.
   The order matters, because a test engine that restarted during the run moves the windows of an app that shows again.
   If a Miri app or engine from the run still runs, `end` stops here, keeps the lock and the run record, and exits 1, because that engine can overwrite the session when it exits. Stop that process by its ID, then run `end` again.
3. Copies the session backup back to `state.json`.
4. Opens the build that ran before, and waits for its session restore line.
5. Compares `managementStopped` with the backup, and reports a difference.
   The command guard blocks `defaults write`, so put it back with the Settings button that the report names.
6. Compares the restored build's strips with `layout.json`.
   It prints a `MOVED:` line for each window that is in another strip, on another display, in another position, or that floats or tiles differently.
   The tabs of one native tab group, as the session backup records them, count as one column, because the app decides their order.
   It lists windows that are no longer managed, such as a window Sam closed during the run, but does not fail for them.
   When a window moved, `end` stops here, keeps the lock and the run record, and exits 1.
7. Releases the lock and deletes `~/.cache/miri/verify-miri/current.json`.

It never deletes the run folder.

When `end` prints `MOVED:` lines, put each window back with `V send-cmd`, which reaches the restored build at this point.
For example, `window movedisplay east` moves the focused window to the display on the right, and `window swap west` moves it one column left.
Then run `end` again with the same `--owner`.
It does not relaunch anything, and checks the layout again.
Pass `--accept-layout` only when Sam says that the current layout is right.

The `matched` count in the session restore line does not prove that the windows are back.
The session restore keeps each window in the Space where macOS files it now, so `matched` also counts a window on the wrong display.
The layout check in step 6 is the proof.

## Lessons from earlier live runs

- Quit Miri with SIGTERM to the app's process ID when timing matters.
  `osascript quit` reached the app 3.8 s late in one run, and missed a 2-second race.
- Compile a stand-in process, as `V standin` does. macOS kills a copy of an Apple binary, such as `/bin/sleep` renamed `yabai`, at launch with exit status 137.
- Synthetic shortcuts match only when the event flags carry the left-side modifier bits. Arrow keys also need the numeric-pad and Fn flags that a real keyboard sets. `V key` sets both.
- A synthetic event built from the HID system state inherits any modifier that state still reports as held.
  `V key` therefore releases its modifiers after each press. Set the flags of your own synthetic clicks to none, because a click with a leftover Command and Option hides every other app.
- A process started from a background shell cannot become the frontmost app. Open a window through `open` on an app bundle, as `V fixture` does.
- The engine floats every window that cannot resize, and column shortcuts skip floating windows.
- Find processes by executable path, never by name or by a match anywhere in the command line. A shell whose command line contains a Miri path matches `pgrep -f`. In a 2026-11-05 run, such a match most likely killed the run's own shell. Compare the executable column of `ps -axo pid=,comm=` with the full path.
- Synthetic Control-Arrow switches Spaces only when Control goes down first and the arrow carries the flags `0xA40101`, posted at the HID tap. Synthetic title-bar drags and trackpad swipes do not act like Sam's hands. Ask Sam for those checks, after you launch the build under test as [Hand a check to Sam](../../../docs/AI-CONTRIBUTIONS.md#hand-a-check-to-sam) says.
- macOS can renumber Spaces, for example after the Dock restarts, so a restored session can name a Space that no longer exists. Compare the restore line's `missing` count with the count at `begin` before you trust a restore.
- When swapping from `/Applications/Miri.app` (`Miri/config.toml`) to `Miri Developer.app` (`Miri Developer/config.toml`), leftover `[windows]` display rules in `Miri Developer/config.toml` can move Sam's windows to another display or native Space. `end` catches those moves with `MOVED:` lines, and windows moved out of a non-active native Space need Sam to move them back or confirm `--accept-layout`.

## Helpers

| File | Role |
| --- | --- |
| [scripts/verify-miri](scripts/verify-miri) | The command above. `V --help` and `V <command> --help` list every option. |
| [scripts/tools/axdo.swift](scripts/tools/axdo.swift) | Reads and presses Accessibility elements (by identifier, title, description, or help text), lists window numbers and panel-scoped element frames (`element-frame`), reads and sets the Settings window frame, lists cut-off text, finds the built-in display, and hides and shows apps. |
| [scripts/tools/key.swift](scripts/tools/key.swift) | Posts one key press with given flags at the HID event tap. |
| [scripts/tools/fixturecap.swift](scripts/tools/fixturecap.swift) | Captures a still or a recording of one display with only the listed windows (and optional owned `--pid-layers` dock panels with `--allowed-display-pids` enforcement) drawn, through ScreenCaptureKit. |
| [scripts/tools/pointer.swift](scripts/tools/pointer.swift) | Posts scoped synthetic pointer moves, hover dwells, and clicks with cleared modifier flags, verifying the live hit-test recipient and owner PID before every event. |
| [scripts/tools/procrusage.c](scripts/tools/procrusage.c) | Samples Darwin `proc_pid_rusage` (`RUSAGE_INFO_V4`) CPU time, retired instructions, cycles, wakeups, and footprint for `bench-scroll` without `sudo`. |
| [scripts/tools/standin.c](scripts/tools/standin.c) | The sleeping stand-in process. |

`V tools` compiles the six tools into `~/.cache/miri/verify-miri/tools/`.
Other commands compile them when their source changes.
[scripts/tests/test_verify_miri.py](../../../scripts/tests/test_verify_miri.py) runs in `make lint`. It checks that every key in the default shortcuts has a key code here.
The shell that runs `V` needs the macOS Accessibility and Screen Recording permissions, which T3 Code already has on this Mac.
`upload` needs GitHub CLI 2.99.0 or later, signed in with push access to the repository.
`record` needs `ffmpeg`.
