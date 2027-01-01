"""Checks the verify-miri skill helper without a Mac desktop, so `make lint` catches drift on any machine."""
import argparse
import importlib.machinery
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / ".claude/skills/verify-miri/scripts/verify-miri"


def load():
    loader = importlib.machinery.SourceFileLoader("verify_miri", str(SCRIPT))
    spec = importlib.util.spec_from_loader("verify_miri", loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


class VerifyMiriTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.vm = load()

    def test_arrow_chords_carry_side_bits_and_arrow_flags(self):
        code, flags = self.vm.parse_chord("ctrl+alt-leftarrow")
        self.assertEqual(code, 123)
        # Control and Option group masks, left-side bits 0x1 and 0x20, numeric-pad and Fn flags.
        self.assertEqual(flags, 0x40000 | 0x1 | 0x80000 | 0x20 | 0x200000 | 0x800000)

    def test_upload_takes_only_unchanged_captures(self):
        with tempfile.TemporaryDirectory() as home:
            runs = Path(home, "runs").resolve()
            media = runs / "run-1" / "media"
            media.mkdir(parents=True)
            image = media / "after.png"
            image.write_bytes(b"fixture pixels")
            self.vm.add_to_manifest(media, image, ["42"])
            stray = media / "desktop.png"
            stray.write_bytes(b"whole screen")
            elsewhere = Path(home, "after.png")
            elsewhere.write_bytes(b"fixture pixels")
            saved, self.vm.RUNS = self.vm.RUNS, runs
            try:
                self.assertEqual(self.vm.check_uploadable(image), b"fixture pixels")
                for path, reason in ((stray, "not a capture"), (elsewhere, "not a capture")):
                    with self.subTest(path=path.name), self.assertRaisesRegex(self.vm.Failure, reason):
                        self.vm.check_uploadable(path)
                with mock.patch.object(self.vm, "GITHUB_VIDEO_LIMIT", 5):
                    with self.assertRaisesRegex(self.vm.Failure, "evidence limit"):
                        self.vm.check_uploadable(image)
                image.write_bytes(b"edited pixels")
                with self.assertRaisesRegex(self.vm.Failure, "changed after its capture"):
                    self.vm.check_uploadable(image)
            finally:
                self.vm.RUNS = saved

    def test_upload_publishes_only_verified_bytes_in_one_gh_call(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.object(self.vm, "RUNS", Path(home).resolve()):
            files = []
            for run, name in [("base", "before.png"), ("head", "after.png"), ("head", "motion.mp4")]:
                media = self.vm.RUNS / run / "media"
                media.mkdir(parents=True, exist_ok=True)
                path = media / name
                path.write_bytes(name.encode())
                self.vm.add_to_manifest(media, path, ["42"])
                files.append(path)
            body = Path(home) / "evidence.md"
            body.write_text("| ![Before](./before.png) | ![After](./after.png) |\n\n![](./motion.mp4)")

            def publish(command, *, cwd, input, text, timeout):
                self.assertEqual(command, ["gh", "pr", action, "42", "--repo", "owner/project", "--body-file", "-",
                                           "--attach", "./before.png", "--attach", "./after.png", "--attach", "./motion.mp4"])
                self.assertEqual(input, body.read_text())
                for file in files:
                    self.assertEqual((Path(cwd) / file.name).read_bytes(), file.read_bytes())
                return subprocess.CompletedProcess(command, 0)

            for flag, action in [("--body-file", "edit"), ("--comment-file", "comment")]:
                argv = [str(SCRIPT), "upload", "--pr", "42", "--repo", "owner/project", flag, str(body), *map(str, files)]
                with mock.patch.object(sys, "argv", argv), mock.patch.object(subprocess, "run", side_effect=publish) as run:
                    self.assertEqual(self.vm.main(), 0)
                    run.assert_called_once()
                    self.assertFalse(Path(run.call_args.kwargs["cwd"]).exists())

    def test_upload_checks_all_files_before_publishing_and_never_retries(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.object(self.vm, "RUNS", Path(home).resolve()):
            media = self.vm.RUNS / "run" / "media"
            media.mkdir(parents=True)
            image = media / "before.png"
            image.write_bytes(b"fixture")
            self.vm.add_to_manifest(media, image, ["42"])
            body = Path(home) / "body.md"
            args = argparse.Namespace(pr=42, repo="owner/project", body_file=body, comment_file=None, files=[image])
            with mock.patch.object(subprocess, "run") as run:
                body.write_text("  ")
                with self.assertRaisesRegex(self.vm.Failure, "nonempty"):
                    self.vm.cmd_upload(args)
                body.write_text("![Before](./before.png)")
                for bad, message in [(image, "distinct"), (media / "desktop.png", "not a capture")]:
                    args.files = [image, bad]
                    with self.assertRaisesRegex(self.vm.Failure, message):
                        self.vm.cmd_upload(args)
                run.assert_not_called()
                args.files = [image]
                run.return_value.returncode = 1
                with self.assertRaisesRegex(self.vm.Failure, "Check the PR before retrying"):
                    self.vm.cmd_upload(args)
                run.assert_called_once()

    def test_letter_chords_have_no_arrow_flags(self):
        self.assertEqual(self.vm.parse_chord("ctrl+alt+shift-h"), (4, 0x40000 | 0x1 | 0x80000 | 0x20 | 0x20000 | 0x2))

    def test_unknown_keys_and_modifiers_fail(self):
        with self.assertRaises(self.vm.Failure):
            self.vm.parse_chord("ctrl+alt-f13")
        with self.assertRaises(self.vm.Failure):
            self.vm.parse_chord("hyper-h")

    def test_every_default_shortcut_key_is_known(self):
        source = (ROOT / "Sources/MiriCore/Bindings.swift").read_text()
        found = set(re.findall(r'ctrlAlt\("([^"]+)"', source))
        # `ctrlAlt("\($0)")` binds the digits 1 to 9.
        keys = {key for key in found if not key.startswith("\\")} | (set("123456789") if r"\($0)" in found else set())
        self.assertTrue(keys, "found no default chords in Bindings.swift")
        self.assertEqual(keys - set(self.vm.KEYS), set())

    def test_process_patterns_match_executables_not_shell_lines(self):
        app = "/private/tmp/stack/apps/main/Miri Developer.app/Contents/MacOS/Miri"
        engine = "/tmp/stack/apps/main/Miri Developer.app/Contents/Helpers/miri-engine launch"
        self.assertEqual(self.vm.normal(self.vm.APP_PATTERN.match(app).group(1)), "/tmp/stack/apps/main/Miri Developer.app")
        self.assertEqual(self.vm.ENGINE_PATTERN.match(engine).group(1), "/tmp/stack/apps/main/Miri Developer.app")
        self.assertIsNone(self.vm.APP_PATTERN.match(f"/bin/zsh -c pgrep -f '{app}'"))
        self.assertIsNone(self.vm.ENGINE_PATTERN.match(engine.replace(" launch", " query state")))

    def test_runs_on_the_macos_system_python(self):
        # T3 Code agent shells start with only the system paths on PATH, and macOS ships Python 3.9 there.
        system = "/usr/bin/python3"
        version = subprocess.run([system, "-c", "import sys; print(sys.version_info < (3, 10))"],
                                 capture_output=True, text=True) if Path(system).exists() else None
        if not version or version.stdout.strip() != "True":
            self.skipTest(f"{system} is missing or is Python 3.10 or later")
        with tempfile.TemporaryDirectory() as home:
            env = {"PATH": "/usr/bin:/bin", "HOME": os.environ["HOME"], "MIRI_LIVE_LOCK": str(Path(home, "lock"))}
            usage = subprocess.run([system, str(SCRIPT), "--help"], capture_output=True, text=True, env=env)
            self.assertEqual(usage.returncode, 0, usage.stderr)
            self.assertIn("doctor", usage.stdout)
            lock = subprocess.run([system, str(ROOT / "scripts/live-lock.py"), "status"], capture_output=True,
                                  text=True, env=env)
            self.assertEqual(lock.returncode, 0, lock.stderr)
            self.assertIn("free", lock.stdout)

    @staticmethod
    def state(*strips, widths=None):
        """A `query state` reply. Each strip is (Space, row, [(window ID, display, floating), ...]) in column order.
        Each window is 800 points wide unless `widths` maps its ID to another width."""
        widths = widths or {}
        return {"virtual_workspaces": [
            {"native_workspace_id": space, "number": row, "windows": [
                {"window_id": wid, "app_name": f"App{wid}", "title": "private", "display_id": display, "floating": floating,
                 "frame": {"x": 0, "y": 0, "width": widths.get(wid, 800), "height": 600}}
                for wid, display, floating in windows]}
            for space, row, windows in strips]}

    def test_layout_records_strips_by_window_id_without_titles(self):
        layout = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, None, False), (12, 1, True)])))
        self.assertEqual(layout, [
            {"window_id": 10, "app": "App10", "space": 6, "row": 1, "display": 1, "position": 0, "width": 800},
            {"window_id": 11, "app": "App11", "space": 6, "row": 1, "display": 1, "position": 1, "width": 800},
            {"window_id": 12, "app": "App12", "space": 6, "row": 1, "display": 1, "position": None, "width": 800},
        ])
        self.assertNotIn("private", json.dumps(layout))

    def test_an_unchanged_layout_has_no_differences(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False)]), (3773, 1, [(20, 3, False)])))
        self.assertEqual(self.vm.layout_differences(before, before), [])

    def test_a_floating_window_keeps_each_native_space_membership(self):
        first = (6, 1, [(10, 1, True)])
        second = (7, 1, [(10, 1, True)])
        before = self.vm.layout(self.state(first, second))
        for strips in [(first, second), (second, first)]:
            with self.subTest(strips=strips):
                after = self.vm.layout(self.state(*strips))
                self.assertEqual(self.vm.layout_differences(before, after), [])

    def test_losing_one_native_space_membership_is_reported(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, True)]), (7, 1, [(10, 1, True)])))
        after = self.vm.layout(self.state((7, 1, [(10, 1, True)])))
        differences = self.vm.layout_differences(before, after)
        self.assertEqual(len(differences), 1, differences)
        self.assertIn("Space 6 row 1 on display 1", differences[0])
        self.assertIn("Space 7 row 1 on display 1", differences[0])

    def test_a_window_on_another_display_is_reported(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False)]), (3773, 1, [(20, 3, False)])))
        after = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False), (20, 1, False)]), (3773, 1, [])))
        differences = self.vm.layout_differences(before, after)
        self.assertEqual(len(differences), 1, differences)
        self.assertIn("App20 window 20", differences[0])
        self.assertIn("Space 3773 row 1 on display 3", differences[0])
        self.assertIn("Space 6 row 1 on display 1", differences[0])

    def test_tabs_of_one_group_count_as_one_column(self):
        session = {"workspaces": [{"strips": [{"columns": [
            {"Single": {"window_id": 10}},
            {"Tabs": [{"window_id": 12}, {"window_id": 11}]},
        ]}]}]}
        tabs = self.vm.tab_groups(session)
        self.assertEqual(tabs, {12: 12, 11: 12})
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (12, 1, False), (11, 1, False)])))
        swapped_tabs = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False), (12, 1, False)])))
        self.assertEqual(self.vm.layout_differences(before, swapped_tabs, tabs), [])
        moved_group = self.vm.layout(self.state((6, 1, [(11, 1, False), (12, 1, False), (10, 1, False)])))
        differences = self.vm.layout_differences(before, moved_group, tabs)
        self.assertEqual(len(differences), 3, differences)
        self.assertIn("App10 window 10 was at position 1 of 2", differences[0])

    def test_two_columns_that_trade_places_are_reported(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False)])))
        after = self.vm.layout(self.state((6, 1, [(11, 1, False), (10, 1, False)])))
        self.assertEqual(len(self.vm.layout_differences(before, after, {})), 2)

    def test_a_window_in_another_row_or_position_is_reported(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False), (12, 1, False)])))
        after = self.vm.layout(self.state((6, 1, [(11, 1, False), (10, 1, False)]), (6, 2, [(12, 1, False)])))
        differences = self.vm.layout_differences(before, after)
        self.assertEqual(len(differences), 3, differences)
        self.assertTrue(any("window 12" in line and "row 2" in line for line in differences), differences)
        self.assertTrue(any("window 10" in line and "position 1 of 2" in line for line in differences), differences)
        self.assertTrue(any("window 11" in line and "position 2 of 2" in line for line in differences), differences)

    def test_closed_and_new_windows_do_not_shift_the_others(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False), (12, 1, False)])))
        after = self.vm.layout(self.state((6, 1, [(99, 1, False), (11, 1, False), (12, 1, False)])))
        self.assertEqual(self.vm.layout_differences(before, after), [])

    def test_a_window_of_another_width_is_reported(self):
        # A harness drag once left a window 1070 points wide instead of 854, in its strip and position.
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False)]), widths={11: 854}))
        after = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False)]), widths={11: 1070}))
        differences = self.vm.layout_differences(before, after)
        self.assertEqual(len(differences), 1, differences)
        self.assertIn("App11 window 11 was 854 pt wide, now 1070 pt", differences[0])

    def test_end_waits_for_a_restored_width_that_is_still_settling(self):
        # Run 20261112-193442: Helium window 304 read 678 points wide 0.1 s after the restore, and 673 a minute later.
        before = self.vm.layout(self.state((6, 1, [(10, 1, False)]), widths={10: 673}))
        reads = iter([self.vm.layout(self.state((6, 1, [(10, 1, False)]), widths={10: 678})), before])
        _, differences = self.vm.settled_layout_differences(before, lambda: next(reads), step=0)
        self.assertEqual(differences, [])

    def test_end_reports_a_width_that_stays_different(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False)]), widths={10: 673}))
        moved = self.vm.layout(self.state((6, 1, [(10, 1, False)]), widths={10: 1070}))
        _, differences = self.vm.settled_layout_differences(before, lambda: moved, timeout=0, step=0)
        self.assertEqual(len(differences), 1, differences)

    def test_a_width_within_the_tolerance_or_unrecorded_is_not_reported(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False)]), widths={10: 854}))
        after = self.vm.layout(self.state((6, 1, [(10, 1, False)]), widths={10: 856}))
        self.assertEqual(self.vm.layout_differences(before, after), [])
        unrecorded = [{key: value for key, value in window.items() if key != "width"} for window in before]
        self.assertEqual(self.vm.layout_differences(unrecorded, self.vm.layout(self.state(
            (6, 1, [(10, 1, False)]), widths={10: 1070}))), [])

    def test_a_window_that_floats_now_is_reported(self):
        before = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, False)])))
        after = self.vm.layout(self.state((6, 1, [(10, 1, False), (11, 1, True)])))
        differences = self.vm.layout_differences(before, after)
        self.assertEqual(len(differences), 1, differences)
        self.assertIn("window 11 was tiled, now floating", differences[0])

    def test_display_windows_covers_every_space_and_off_screen_columns(self):
        state = self.state((6, 1, [(10, 1, False), (11, None, False), (12, 1, True)]),
                           (7, 1, [(13, 1, False)]), (3773, 1, [(20, 3, False), (21, None, False)]))
        self.assertEqual([w["window_id"] for w in self.vm.display_windows(state, 1)], [10, 11, 12, 13])
        self.assertEqual([w["window_id"] for w in self.vm.display_windows(state, 3)], [20, 21])
        self.assertNotIn("private", json.dumps(self.vm.display_windows(state, 1)))

    def test_end_shows_the_apps_that_empty_display_hid(self):
        vm = self.vm
        calls, logs = [], []
        saved = {n: getattr(vm, n) for n in ("alive", "tool", "log", "load_own_run", "keep_test_build", "SUPPORT", "CURRENT")}
        with tempfile.TemporaryDirectory() as tmp:
            vm.SUPPORT = Path(tmp) / "Miri Developer"
            vm.CURRENT = Path(tmp) / "current.json"
            vm.alive = lambda pid: pid != 8
            vm.tool = lambda *a, **k: calls.append(a) or ""
            vm.log = lambda run, line: logs.append(line)
            run = {"id": "r1", "owner": "t", "dir": "/nonexistent", "test_pid": None, "fixtures": [], "standins": [],
                   "hidden_apps": [{"pid": 7, "name": "Notes"}, {"pid": 8, "name": "Quit"},
                                   {"pid": 9, "name": "Sam hid it", "hidden_before": True}]}
            vm.load_own_run = lambda owner: run
            vm.keep_test_build = lambda run, pid: 0
            try:
                self.assertEqual(vm.cmd_end(type("Args", (), {"owner": "t", "keep_test_build": True})()), 0)
            finally:
                for n, v in saved.items():
                    setattr(vm, n, v)
        self.assertEqual(calls, [("axdo", "unhide", "7")])
        self.assertTrue(any("Notes" in line for line in logs), logs)

    def end_steps(self, keep=False, stuck=False):
        """The steps of `end` that change what Sam sees, in order, after a run that hid Notes."""
        vm = self.vm
        steps = []
        test_build = {"kind": "app", "pid": 42, "ppid": 1, "bundle": "/x/Miri Developer.app"}
        patched = {
            "alive": lambda pid: True,
            "command_of": lambda pid: "/x/Miri Developer.app/Contents/MacOS/Miri",
            "tool": lambda name, action, *pids, **k: steps.append(f"{action} {' '.join(pids)}") or "",
            "log": lambda run, line: None,
            "quit_app": lambda pid, run, label: steps.append(f"quit {label}") or not stuck,
            "launch_app": lambda bundle, run, label: steps.append(f"launch {label}") or 43,
            "processes": lambda: [test_build] if stuck else [],
            "keep_test_build": lambda run, pid: steps.append("keep test build") or 0,
            "save_run": lambda run: None,
            "lock": lambda *a: subprocess.CompletedProcess(a, 0, "released", ""),
            "load_own_run": lambda owner: {
                "id": "r1", "owner": "t", "dir": "/nonexistent", "test_pid": 42, "test_app": "/x/Miri Developer.app",
                "previous_app": "/y/Miri Developer.app", "hidden_apps": [{"pid": 7, "name": "Notes"}]},
        }
        with tempfile.TemporaryDirectory() as tmp:
            patched |= {"SUPPORT": Path(tmp) / "Miri Developer", "CURRENT": Path(tmp) / "current.json"}
            saved = {name: getattr(vm, name) for name in patched}
            try:
                for name, value in patched.items():
                    setattr(vm, name, value)
                code = vm.cmd_end(type("Args", (), {"owner": "t", "keep_test_build": keep, "accept_layout": False})())
            finally:
                for name, value in saved.items():
                    setattr(vm, name, value)
        return code, steps

    def test_end_shows_the_hidden_apps_between_the_test_build_and_the_previous_build(self):
        # A test engine that restarted during the run takes the windows as new ones and moves them.
        self.assertEqual(self.end_steps(), (0, ["quit test build", "unhide 7", "launch previous build"]))

    def test_end_shows_the_hidden_apps_when_the_test_build_does_not_quit(self):
        self.assertEqual(self.end_steps(stuck=True), (1, ["quit test build", "unhide 7"]))

    def test_end_shows_the_hidden_apps_when_the_test_build_stays(self):
        self.assertEqual(self.end_steps(keep=True), (0, ["unhide 7", "keep test build"]))

    def test_end_refuses_a_run_that_another_thread_owns(self):
        with tempfile.TemporaryDirectory() as home:
            current = Path(home, "current.json")
            current.write_text(json.dumps({"id": "r1", "dir": str(Path(home, "runs/r1")), "owner": "thread A"}))
            result = subprocess.run([sys.executable, str(SCRIPT), "end", "--owner", "thread B"], capture_output=True,
                                    text=True, env={**os.environ, "MIRI_VERIFY_HOME": home})
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertIn("thread A", result.stderr)
            self.assertTrue(current.exists(), "the other thread's run record must stay")

    def keep(self, apps, test_alive=True):
        vm = self.vm
        calls, logs = [], []
        saved = {n: getattr(vm, n) for n in ("alive", "command_of", "running_apps", "lock", "log", "CURRENT")}
        app = "/Applications/Miri Developer.app/Contents/MacOS/Miri"
        with tempfile.TemporaryDirectory() as home:
            current = Path(home, "current.json")
            current.write_text("{}")
            vm.alive = lambda pid: test_alive
            vm.command_of = lambda pid: app
            vm.running_apps = lambda: apps
            vm.lock = lambda *a: calls.append(a) or subprocess.CompletedProcess(a, 0, "released", "")
            vm.log = lambda run, line: logs.append(line)
            vm.CURRENT = current
            try:
                run = {"owner": "t", "dir": home, "test_app": "/x/Miri Developer.app", "previous_app": "/y"}
                code = vm.keep_test_build(run, 42)
                return code, calls, logs, current.exists()
            finally:
                for n, v in saved.items():
                    setattr(vm, n, v)

    def test_keep_test_build_leaves_it_running_and_releases_the_lock(self):
        code, calls, logs, current = self.keep([{"pid": 42, "bundle": "/x/Miri Developer.app"}])
        self.assertEqual(code, 0, logs)
        self.assertEqual(calls, [("release", "--owner", "t")])
        self.assertFalse(current)
        self.assertTrue(any("kept the test build" in line for line in logs), logs)

    def test_keep_test_build_refuses_when_the_test_build_stopped(self):
        code, calls, logs, current = self.keep([], test_alive=False)
        self.assertEqual(code, 1)
        self.assertEqual(calls, [])
        self.assertTrue(current, "the lock and run record must stay")

    def test_keep_test_build_refuses_when_another_build_runs(self):
        code, calls, _, current = self.keep([{"pid": 42, "bundle": "/x"}, {"pid": 7, "bundle": "/y"}])
        self.assertEqual(code, 1)
        self.assertEqual(calls, [])
        self.assertTrue(current)

    def _run_capture_targets(self, state, preexisting, disposable_ids, fixtures=None):
        vm = self.vm
        saved_query = vm.query
        with tempfile.TemporaryDirectory() as home:
            if preexisting is not None:
                backup = Path(home, "backup")
                backup.mkdir()
                (backup / "layout.json").write_text(json.dumps(preexisting))
            run = {"dir": home, "test_pid": 99, "fixtures": fixtures or []}
            args = type("Args", (), {"display": None, "settings": False, "disposable_window": disposable_ids})()
            vm.query = lambda kind, pid=None: state
            try:
                return vm.capture_targets(run, args)
            finally:
                vm.query = saved_query

    def test_capture_targets_accepts_disposable_window_opened_after_begin(self):
        state = {"virtual_workspaces": [{"windows": [
            {"window_id": 100, "visible": True, "display_id": 1},
            {"window_id": 200, "visible": True, "display_id": 3},
        ]}]}
        display, windows = self._run_capture_targets(state, [{"window_id": 100}], [200])
        self.assertEqual(display, "3")
        self.assertEqual(windows, ["200"])

    def test_capture_targets_rejects_preexisting_window_as_disposable(self):
        state = {"virtual_workspaces": [{"windows": [
            {"window_id": 100, "visible": True, "display_id": 1},
        ]}]}
        with self.assertRaisesRegex(self.vm.Failure, "existed before"):
            self._run_capture_targets(state, [{"window_id": 100}], [100])

    def test_capture_targets_rejects_disposable_window_without_layout_backup(self):
        state = {"virtual_workspaces": [{"windows": [
            {"window_id": 200, "visible": True, "display_id": 3},
        ]}]}
        with self.assertRaisesRegex(self.vm.Failure, "backup/layout.json"):
            self._run_capture_targets(state, None, [200])

    def test_capture_targets_rejects_missing_or_hidden_disposable_window(self):
        state = {"virtual_workspaces": [{"windows": [
            {"window_id": 200, "visible": False, "display_id": 3},
        ]}]}
        with self.assertRaisesRegex(self.vm.Failure, "not a visible managed window"):
            self._run_capture_targets(state, [], [200])
        with self.assertRaisesRegex(self.vm.Failure, "not a visible managed window"):
            self._run_capture_targets(state, [], [999])

    def test_capture_targets_includes_floating_miri_windows_with_settings(self):
        vm = self.vm
        saved_query, saved_tool = vm.query, vm.tool
        with tempfile.TemporaryDirectory() as home:
            run = {"dir": home, "test_pid": 99, "fixtures": []}
            args = type("Args", (), {"display": None, "settings": True, "disposable_window": []})()
            vm.query = lambda kind, pid=None: {"virtual_workspaces": []}
            vm.tool = lambda name, *a: (
                "501 layer=3 frame=[100, 100, 880, 640] title=Miri Settings\n"
                "502 layer=25 frame=[0, 0, 24, 24] title=\n"
                "503 layer=3 frame=[200, 200, 520, 376] title=Find a Window\n"
            )
            try:
                display, windows = vm.capture_targets(run, args)
            finally:
                vm.query, vm.tool = saved_query, saved_tool
        self.assertEqual(display, "1")
        self.assertEqual(windows, ["501", "503"])

    def test_notice_window_finds_only_the_open_banner_or_popover(self):
        others = (
            "501 layer=3 frame=[100, 100, 880, 640] title=Miri Settings\n"
            "502 layer=25 frame=[0, 0, 24, 24] title=\n"
            "503 layer=1001 frame=[0, 0, 452, 74] title=\n"
        )
        for notice in ("504 layer=3 frame=[0, 0, 440, 74] title=\n", "504 layer=101 frame=[0, 0, 298, 172] title=\n"):
            self.assertEqual(self.vm.notice_window(others + notice), 504)
        with self.assertRaisesRegex(self.vm.Failure, "found 0"):
            self.vm.notice_window(others)
        guide = "505 layer=3 frame=[0, 0, 496, 80] title=\n"
        with self.assertRaisesRegex(self.vm.Failure, "found 2"):
            self.vm.notice_window(others + guide + "504 layer=101 frame=[0, 0, 298, 172] title=\n")

    def test_capture_notice_refuses_other_capture_options(self):
        vm = self.vm
        plain = {"label": "x", "notice": True, "menu_bar": False, "settings": False, "dock": False,
                 "cheat_sheet": False, "disposable_window": [], "display": None}
        with mock.patch.object(vm, "load_run", return_value={"test_pid": 1}), \
                mock.patch.object(vm, "media_folder", return_value=Path("/nonexistent")), \
                mock.patch.object(vm, "tool") as tool:
            for option, value in (("menu_bar", True), ("settings", True), ("dock", True),
                                  ("cheat_sheet", True), ("disposable_window", [7]), ("display", 1)):
                with self.subTest(option), self.assertRaisesRegex(vm.Failure, "without the other capture options"):
                    vm.cmd_capture(argparse.Namespace(**{**plain, option: value}))
            tool.assert_not_called()

    def test_cheat_sheet_window_and_capture_only_select_cheatsheet_panel(self):
        vm = self.vm
        listing = (
            "501 layer=3 frame=[100, 100, 880, 640] title=Miri Settings\n"
            "502 layer=25 frame=[0, 0, 24, 24] title=\n"
            "503 layer=3 frame=[200, 200, 940, 480] title=Miri Shortcut Cheat Sheet\n"
            "504 layer=3 frame=[0, 0, 440, 74] title=\n"
        )
        self.assertEqual(vm.cheat_sheet_window(listing), 503)
        with self.assertRaisesRegex(vm.Failure, "found 0"):
            vm.cheat_sheet_window("501 layer=3 frame=[100, 100, 880, 640] title=Miri Settings\n")

        with tempfile.TemporaryDirectory() as home:
            media = Path(home) / "media"
            media.mkdir()
            calls = []

            def fake_tool(name, *args, **kwargs):
                calls.append((name, args))
                if name == "axdo":
                    return listing
                if name == "fixturecap":
                    Path(args[1]).write_bytes(b"png")
                    return args[1]
                return ""

            args = argparse.Namespace(
                label="hud", notice=False, menu_bar=False, settings=False, dock=False,
                cheat_sheet=True, disposable_window=[], display=None,
            )
            import contextlib, io
            with mock.patch.object(vm, "load_run", return_value={"dir": home, "test_pid": 99}), \
                    mock.patch.object(vm, "test_pid", return_value=99), \
                    mock.patch.object(vm, "media_folder", return_value=media), \
                    mock.patch.object(vm, "log"), \
                    mock.patch.object(vm, "tool", side_effect=fake_tool), \
                    contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(vm.cmd_capture(args), 0)
            self.assertEqual(calls[1][0], "fixturecap")
            self.assertEqual(calls[1][1][0], "notice-still")
            self.assertEqual(calls[1][1][2:], ("503", "--pid", "99", "--margin", "32"))

    def test_parse_modifiers_and_hold_key_flags(self):
        vm = self.vm
        self.assertEqual(vm.parse_modifiers("ctrl+alt"), 0x40000 | 0x1 | 0x80000 | 0x20)
        self.assertEqual(vm.parse_modifiers("ctrl+alt+shift"), 0x40000 | 0x1 | 0x80000 | 0x20 | 0x20000 | 0x2)
        with self.assertRaises(vm.Failure):
            vm.parse_modifiers("")
        with self.assertRaises(vm.Failure):
            vm.parse_modifiers("ctrl+hyper")

        calls = []

        def fake_tool(name, *args, **kwargs):
            calls.append((name, args, kwargs))
            return "held flags"

        args = argparse.Namespace(
            chord=None, hold_modifiers="ctrl+alt", hold_ms=700,
            then_modifiers="ctrl+alt+shift", then_ms=400,
        )
        with mock.patch.object(vm, "load_run", return_value={"dir": "/tmp", "test_pid": 99}), \
                mock.patch.object(vm, "test_pid", return_value=99), \
                mock.patch.object(vm, "log"), \
                mock.patch.object(vm, "tool", side_effect=fake_tool):
            self.assertEqual(vm.cmd_key(args), 0)
        self.assertEqual(
            calls[0][:2],
            ("key", ("--hold-flags", format(0xC0021, "x"), "700", "--then-flags", format(0xE0023, "x"), "400")),
        )

    def test_ax_logs_set_value_calls(self):
        vm = self.vm
        logs = []
        saved = {n: getattr(vm, n) for n in ("load_run", "test_pid", "build_tools", "log", "subprocess")}
        vm.load_run = lambda required=False: {"dir": "/tmp", "test_pid": 99}
        vm.test_pid = lambda run: 99
        vm.build_tools = lambda quiet=False: None
        vm.log = lambda run, msg: logs.append(msg)
        fake_sub = type("Sub", (), {
            "run": staticmethod(lambda cmd, **kw: subprocess.CompletedProcess(cmd, 0, "set-value Search -> AXError 0 value=max\n", ""))
        })
        vm.subprocess = fake_sub
        try:
            args = type("Args", (), {"pid": "test", "rest": ["set-value", "Search", "max"]})()
            import contextlib, io
            with contextlib.redirect_stdout(io.StringIO()):
                rc = vm.cmd_ax(args)
        finally:
            for n, v in saved.items():
                setattr(vm, n, v)
        self.assertEqual(rc, 0)
        self.assertEqual(logs, ["set-value Search -> AXError 0 value=max"])

    def test_soak_parsers_and_evaluator_pass_stable_run(self):
        vm = self.vm
        self.assertEqual(vm.parse_rss_kb("  45120 \n"), 45120)
        self.assertIsNone(vm.parse_rss_kb(""))
        self.assertEqual(vm.count_open_fds("p123\nfcwd\nf0\nf1\nf2\n"), 4)
        tccd = vm.parse_tccd_log(
            "2026-12-16 tccd[422]: request from io.github.samanyudas.miri.dev.engine\n"
            "2026-12-16 tccd[422]: unrelated process\n"
        )
        self.assertEqual(tccd, {"requests": 1, "emfile_errors": 0, "screen_capture_prompts": 0})
        samples = [
            {"engine_pid": 500, "rss_kb": 40_000, "open_fds": 20},
            {"engine_pid": 500, "rss_kb": 44_000, "open_fds": 24},
            {"engine_pid": 500, "rss_kb": 45_000, "open_fds": 25},
            {"engine_pid": 500, "rss_kb": 44_500, "open_fds": 24},
        ]
        failures = vm.evaluate_soak_samples(
            samples, max_rss_growth_mb=40.0, max_fd_growth=32, max_tccd_per_sec=12.0,
            duration_seconds=60.0, tccd=tccd,
        )
        self.assertEqual(failures, [])

    def test_soak_evaluator_flags_rss_fd_crash_emfile_and_prompts(self):
        vm = self.vm
        tccd = vm.parse_tccd_log(
            "tccd[422]: Too many open files for miri-engine\n"
            "tccd[422]: Notifying for access kTCCServiceScreenCapture for miri-engine\n"
        )
        samples = [
            {"engine_pid": 500, "rss_kb": 40_000, "open_fds": 20},
            {"engine_pid": 500, "rss_kb": 42_000, "open_fds": 22},
            {"engine_pid": 501, "rss_kb": 100_000, "open_fds": 80},
        ]
        failures = vm.evaluate_soak_samples(
            samples, max_rss_growth_mb=40.0, max_fd_growth=32, max_tccd_per_sec=0.01,
            duration_seconds=10.0, tccd=tccd,
        )
        joined = "\n".join(failures)
        self.assertIn("restarted", joined)
        self.assertIn("RSS grew", joined)
        self.assertIn("open FDs grew", joined)
        self.assertIn("EMFILE", joined)
        self.assertIn("kTCCServiceScreenCapture", joined)
        self.assertIn("tccd request rate", joined)

    def test_fuzz_planner_is_deterministic_and_evaluator_catches_violations(self):
        vm = self.vm
        plan_a = vm.plan_fuzz_steps(seed=7, steps=15, config_faults=True)
        plan_b = vm.plan_fuzz_steps(seed=7, steps=15, config_faults=True)
        self.assertEqual(plan_a, plan_b)
        self.assertEqual(len(plan_a), 15)
        self.assertTrue(all(item["kind"] in {"page", "shortcut_search", "key", "spawn_close", "config_fault"} for item in plan_a))
        plan_no_fault = vm.plan_fuzz_steps(seed=7, steps=30, config_faults=False)
        self.assertFalse(any(item["kind"] == "config_fault" for item in plan_no_fault))

        ok_records = [
            {"step": 0, "kind": "page", "app_alive": True, "expect_engine": True, "engine_alive": True,
             "query_ok": True, "cutoff_count": 0, "config_fault_active": False, "error_banner_seen": False},
        ]
        self.assertEqual(vm.evaluate_fuzz_invariants(ok_records), [])

        bad_records = [
            {"step": 0, "kind": "page", "app_alive": True, "expect_engine": True, "engine_alive": True,
             "query_ok": False, "cutoff_count": 2, "config_fault_active": False, "error_banner_seen": False},
            {"step": 1, "kind": "config_fault", "app_alive": False, "expect_engine": True, "engine_alive": False,
             "query_ok": False, "cutoff_count": 0, "config_fault_active": True, "error_banner_seen": False},
        ]
        failures = "\n".join(vm.evaluate_fuzz_invariants(bad_records))
        self.assertIn("cut-off text", failures)
        self.assertIn("did not answer query active", failures)
        self.assertIn("test app exited unexpectedly", failures)
        self.assertIn("configuration error banner", failures)

    def test_rc_sweep_markdown_formatter_renders_stage_table(self):
        vm = self.vm
        md = vm.format_rc_sweep_markdown({
            "run_id": "20261216-090000",
            "test_app": "/Applications/Miri.app",
            "engine_revision": "d64de5b1",
            "verdict": "pass",
            "stages": [
                {"name": "focus-tiling", "verdict": "Pass", "summary": "2 fixtures agreed"},
                {"name": "soak", "verdict": "Pass", "summary": "RSS 65.0->66.1 MB"},
            ],
        })
        self.assertIn("# Miri RC sweep (pass)", md)
        self.assertIn("| `focus-tiling` | **Pass** | 2 fixtures agreed |", md)
        self.assertIn("| `soak` | **Pass** | RSS 65.0->66.1 MB |", md)

    def test_rc_sweep_passes_unreadable_setup_to_relaunch(self):
        import argparse
        from unittest import mock

        vm = self.vm
        relaunch_args = []

        def fake_relaunch(ns):
            self.assertFalse(ns.unreadable_setup)
            relaunch_args.append((ns.language, ns.unreadable_setup))
            return 0

        with tempfile.TemporaryDirectory() as tmp:
            run = {"id": "20261230-000000", "dir": tmp, "test_app": "/tmp/Miri Developer.app", "test_pid": 123}
            args = argparse.Namespace(
                languages="default,de",
                fuzz_steps=0,
                fuzz_seed=1,
                config_faults=False,
                soak_seconds=0,
                soak_interval=5.0,
                max_rss_growth_mb=50.0,
                max_fd_growth=20,
            )
            with mock.patch.object(vm, "load_run", return_value=run), \
                    mock.patch.object(vm, "spawn_soak_fixture", side_effect=[{"name": "rc-1", "wids": [1]}, {"name": "rc-2", "wids": [2]}]), \
                    mock.patch.object(vm, "stop_soak_fixture"), \
                    mock.patch.object(vm, "wait", return_value=True), \
                    mock.patch.object(vm, "tool", return_value=""), \
                    mock.patch.object(vm.time, "sleep"), \
                    mock.patch.object(vm, "cmd_relaunch", side_effect=fake_relaunch), \
                    mock.patch.object(vm, "cmd_cutoff", return_value=0), \
                    mock.patch.object(vm, "log"):
                rc = vm.cmd_rc_sweep(args)
        self.assertEqual(rc, 0)
        self.assertEqual(relaunch_args, [("de", False), (None, False)])

    def test_has_ax_frame_accepts_negative_display_coordinates(self):
        vm = self.vm
        self.assertTrue(vm.has_ax_frame("-1008 -313 880 640\n"))
        self.assertTrue(vm.has_ax_frame("0 25 880 640"))
        self.assertFalse(vm.has_ax_frame(""))
        self.assertFalse(vm.has_ax_frame("no window"))
        self.assertFalse(vm.has_ax_frame("-1008 -313"))

    def test_relaunch_unreadable_setup_flag_passes_dev_launch_argument(self):
        from unittest import mock

        vm = self.vm
        commands = []
        run = {"dir": tempfile.gettempdir(), "test_app": "/tmp/Miri Developer.app", "test_pid": 123}

        def fake_run(cmd, **_kwargs):
            commands.append(cmd)
            return subprocess.CompletedProcess(cmd, 0, stdout="", stderr="")

        with mock.patch.object(
            vm,
            "bundle_info",
            return_value={"bundle_id": "io.github.samanyudas.miri.dev", "logs": Path(tempfile.gettempdir())},
        ), \
                mock.patch.object(vm.subprocess, "run", side_effect=fake_run), \
                mock.patch.object(vm, "wait", side_effect=[{"pid": 456, "bundle": "/tmp/Miri Developer.app"}, {"pid": 457}, True]), \
                mock.patch.object(vm, "engine_log_since_launch", return_value=""), \
                mock.patch.object(vm, "save_run"), \
                mock.patch.object(vm, "log"):
            pid = vm.launch_app("/tmp/Miri Developer.app", run, "test build", record=True, unreadable_setup=True)
        self.assertEqual(pid, 456)
        self.assertEqual(
            commands[0],
            ["open", "/tmp/Miri Developer.app", "--args", "-miriDevSimulateUnreadableSetup", "YES"],
        )

    def test_all_verify_miri_functions_reference_only_defined_globals(self):
        import builtins
        import dis
        import types

        vm = self.vm
        known = set(vars(vm)) | set(dir(builtins))
        for fn in vars(vm).values():
            if not isinstance(fn, types.FunctionType) or fn.__module__ != vm.__name__:
                continue
            queue = [fn.__code__]
            while queue:
                code = queue.pop()
                for instr in dis.get_instructions(code):
                    if instr.opname == "LOAD_GLOBAL":
                        self.assertIn(
                            instr.argval,
                            known,
                            f"{fn.__name__} references undefined global {instr.argval!r}",
                        )
                for const in code.co_consts:
                    if hasattr(const, "co_code"):
                        queue.append(const)

    def test_tools_spec_matches_every_helper_source_file(self):
        tools_dir = ROOT / ".claude/skills/verify-miri/scripts/tools"
        on_disk = {p.name for p in tools_dir.iterdir() if p.suffix in {".swift", ".c"}}
        declared = {source for _, source, _ in self.vm.TOOLS_SPEC}
        self.assertEqual(declared, on_disk)
        self.assertIn("pointer.swift", declared)
        self.assertIn("procrusage.c", declared)

    def test_capture_targets_includes_dock_layers_only_when_requested(self):
        vm = self.vm
        saved_query, saved_tool = vm.query, vm.tool
        listing = (
            "501 layer=3 frame=[100, 100, 880, 640] title=Miri Settings\n"
            "502 layer=25 frame=[0, 0, 24, 24] title=\n"
            "601 layer=1001 frame=[600, 840, 220, 56] title=Miri Dock\n"
            "602 layer=1002 frame=[580, 690, 284, 140] title=Miri Dock Stack Picker\n"
        )
        fixture_only_state = {
            "active": {"display_id": 3},
            "virtual_workspaces": [{"active": True, "shown": True, "windows": [
                {"window_id": 100, "visible": True, "display_id": 3, "bundle_id": "io.github.samanyudas.miri.verify.fixture-1",
                 "frame": {"x": 0, "y": 25, "width": 800, "height": 600}},
            ]}],
        }
        mixed_state = {
            "active": {"display_id": 3},
            "virtual_workspaces": [{"active": True, "shown": True, "windows": [
                {"window_id": 100, "visible": True, "display_id": 3, "bundle_id": "io.github.samanyudas.miri.verify.fixture-1",
                 "frame": {"x": 0, "y": 25, "width": 800, "height": 600}},
                {"window_id": 999, "visible": True, "display_id": 3, "bundle_id": "com.apple.Safari", "app_name": "Safari",
                 "frame": {"x": 810, "y": 25, "width": 800, "height": 600}},
            ]}],
        }
        empty_strip_state = {"active": {"display_id": 3}, "virtual_workspaces": [{"active": True, "shown": True, "windows": []}]}
        with tempfile.TemporaryDirectory() as home:
            run_with_fixture = {"dir": home, "test_pid": 99, "fixtures": [{"name": "fixture-1", "pid": 200, "window_id": 100}]}
            run_no_fixture = {"dir": home, "test_pid": 99, "fixtures": []}
            vm.tool = lambda name, *a: listing
            try:
                args_dock_only = type("Args", (), {"display": None, "settings": False, "dock": True, "disposable_window": []})()

                # --dock alone on an empty strip captures dock HUD + Stack Picker, excluding Settings & menu bar.
                vm.query = lambda kind, pid=None: empty_strip_state
                self.assertEqual(vm.capture_targets(run_no_fixture, args_dock_only), ("3", ["601", "602"]))

                # --dock with fixture-only strip includes fixture + layers 1001/1002, never Settings or layer=25.
                vm.query = lambda kind, pid=None: fixture_only_state
                self.assertEqual(vm.capture_targets(run_with_fixture, args_dock_only), ("3", ["100", "601", "602"]))

                # --dock refuses a strip containing any non-fixture window (prevents real app title leaks in tooltip/picker).
                vm.query = lambda kind, pid=None: mixed_state
                with self.assertRaisesRegex(vm.Failure, "non-fixture window"):
                    vm.capture_targets(run_with_fixture, args_dock_only)

                # --dock + --settings on fixture-only strip includes fixture + Settings + layers 1001/1002.
                vm.query = lambda kind, pid=None: fixture_only_state
                args_both = type("Args", (), {"display": None, "settings": True, "dock": True, "disposable_window": []})()
                self.assertEqual(vm.capture_targets(run_with_fixture, args_both), ("3", ["100", "501", "601", "602"]))

                # static_capture_targets keeps dock layers out of static IDs even when --dock is set (allows blank dynamic start).
                vm.query = lambda kind, pid=None: empty_strip_state
                display, static_wids, _ = vm.static_capture_targets(run_no_fixture, args_dock_only)
                self.assertEqual((display, static_wids), ("3", []))

                # record_fixturecap_args passes --pid-layers, --allowed-display-pids, and --allowed-display-windows without mixing dock IDs into static args.
                rec_args = type("Args", (), {"max_seconds": 30, "dock": True})()
                cmd = vm.record_fixturecap_args(
                    run_with_fixture, rec_args, Path(home, "clip.mov"), "3", ["100", "501"],
                    allowed_pids=[99, 200], allowed_windows=[100, 250],
                )
                self.assertIn("--pid-layers", cmd)
                self.assertEqual(cmd[cmd.index("--pid-layers") + 1], "99:1001,1002")
                self.assertIn("--allowed-display-pids", cmd)
                self.assertEqual(cmd[cmd.index("--allowed-display-pids") + 1], "99,200")
                self.assertIn("--allowed-display-windows", cmd)
                self.assertEqual(cmd[cmd.index("--allowed-display-windows") + 1], "100,250")
                self.assertIn("100", cmd)
                self.assertIn("501", cmd)
                self.assertNotIn("601", cmd)
                self.assertNotIn("602", cmd)

                # dock_guard_fixturecap_args includes validated --disposable-window IDs even without engine PID fields.
                guard = vm.dock_guard_fixturecap_args(
                    {**run_with_fixture, "test_app": "/tmp/Miri Developer.app"}, fixture_only_state, [250]
                )
                self.assertEqual(guard[guard.index("--allowed-display-windows") + 1], "100,250")
                self.assertIn("--engine-bin", guard)
                self.assertIn("--mach-service", guard)
            finally:
                vm.query, vm.tool = saved_query, saved_tool

    def test_overview_capture_needs_a_strip_with_only_this_runs_windows(self):
        vm = self.vm
        saved = vm.query, vm.engine_of, vm.test_pid
        window = {"window_id": 100, "display_id": 3, "bundle_id": "io.github.samanyudas.miri.verify.fixture-1"}
        state = {"active": {"display_id": 3},
                 "virtual_workspaces": [{"active": True, "shown": True, "windows": [window]}]}
        run = {"test_pid": 99, "fixtures": [{"name": "fixture-1", "pid": 200, "window_id": 100}]}
        vm.test_pid = lambda _run: 99
        vm.engine_of = lambda _pid: {"pid": 55}
        vm.query = lambda kind, pid=None: state
        try:
            args = vm.overview_fixturecap_args(run, "3")
            self.assertEqual(args[:2], ["--pid-layers", "55:1000"])
            self.assertEqual(args[args.index("--allowed-display-windows") + 1], "100")
            # This run's engine opens a tiny helper window when a display leaves a full-screen window.
            self.assertEqual(args[args.index("--allowed-display-pids") + 1], "55,99,200")
            dock = vm.dock_guard_fixturecap_args(run, state)
            self.assertEqual(dock[dock.index("--allowed-display-pids") + 1], "99,200")
            state["virtual_workspaces"][0]["windows"].append(
                {"window_id": 999, "display_id": 3, "bundle_id": "com.apple.Safari", "app_name": "Safari"})
            with self.assertRaisesRegex(vm.Failure, "non-fixture window"):
                vm.overview_fixturecap_args(run, "3")
            vm.engine_of = lambda _pid: None
            with self.assertRaisesRegex(vm.Failure, "without an engine"):
                vm.overview_fixturecap_args(run, "3")
        finally:
            vm.query, vm.engine_of, vm.test_pid = saved

    def test_pointer_owned_windows_and_target_resolution(self):
        vm = self.vm
        run = {
            "test_pid": 99,
            "fixtures": [
                {"name": "fixture-1", "pid": 201, "window_id": 100},
                {"name": "fixture-2", "pid": 202, "window_id": 101},
            ],
        }
        state = {
            "active": {"display_id": 1, "native_workspace_id": 6},
            "virtual_workspaces": [{"active": True, "native_workspace_id": 6, "shown": True, "windows": [
                {"window_id": 100, "visible": True, "floating": False, "column": 0, "bundle_id": "fx.1",
                 "frame": {"x": 20, "y": 40, "width": 600, "height": 500}},
                {"window_id": 101, "visible": False, "floating": False, "column": 1, "bundle_id": "fx.2",
                 "frame": {"x": 640, "y": 40, "width": 600, "height": 500}},
                {"window_id": 999, "visible": True, "floating": False, "column": 2, "bundle_id": "com.other.app",
                 "frame": {"x": 1260, "y": 40, "width": 600, "height": 500}},
            ]}],
        }
        miri_windows = vm.parse_axdo_windows(
            "501 layer=3 frame=[100, 100, 880, 640] title=Miri Settings\n"
            "502 layer=25 frame=[900, 0, 24, 24] title=\n"
            "601 layer=1001 frame=[600, 840, 240, 64] title=Miri Dock\n"
            "602 layer=1002 frame=[580, 690, 284, 140] title=Miri Dock Stack Picker\n"
            "603 layer=1002 frame=[600, 810, 180, 28] title=Miri Dock Tooltip\n"
            "604 layer=1001 frame=[0, 25, 1440, 875] title=Miri Dock Magnetic Overlay\n"
            "605 layer=1001 frame=[600, 840, 100, 40] title=\n"
            "606 layer=1002 frame=[600, 700, 100, 40] title=\n"
        )
        owned = vm.owned_pointer_windows(run, state, miri_windows)
        # Menu bar (layer=25), click-through/untitled dock layers, hidden fixture-2, and non-owned window 999 are excluded.
        self.assertEqual([w["window_id"] for w in owned], [100, 501, 601, 602])
        self.assertEqual({w["window_id"]: w["owner_pid"] for w in owned}, {100: 201, 501: 99, 601: 99, 602: 99})

        # Named fixture center.
        x, y, win = vm.resolve_pointer_target("fixture-1", owned)
        self.assertEqual((x, y, win["window_id"]), (320.0, 290.0, 100))

        # Dock slot and picker row use panel-scoped AX identifiers (no geometry guessing).
        self.assertEqual(vm.dock_element_identifier("dock-slot:1"), ("miri.dock.panel", "miri.dock.slot.1"))
        self.assertEqual(vm.dock_element_identifier("picker-row:2"), ("miri.dock.picker", "miri.dock.picker.row.2"))
        slot_rect = {"x": 690, "y": 850, "width": 40, "height": 38}
        x, y, win = vm.resolve_pointer_target("dock-slot:1", owned, element_rect=slot_rect)
        self.assertEqual((x, y, win["window_id"]), (710.0, 869.0, 601))
        row_rect = {"x": 592, "y": 730, "width": 240, "height": 30}
        px, py, pwin = vm.resolve_pointer_target("picker-row:0", owned, element_rect=row_rect)
        self.assertEqual((px, py, pwin["window_id"]), (712.0, 745.0, 602))

        # In-bounds explicit coordinate prefers highest layer when overlapping Settings and fixture.
        x, y, win = vm.resolve_pointer_target("xy:150,150", owned)
        self.assertEqual((x, y, win["window_id"]), (150.0, 150.0, 501))

        # Picker target resolves inside its owned window.
        px, py, pwin = vm.resolve_pointer_target("picker", owned)
        self.assertEqual(pwin["window_id"], 602)
        self.assertTrue(vm.rect_contains_point(pwin["frame"], px, py))

    def test_pointer_rejects_out_of_scope_coordinates_and_targets(self):
        vm = self.vm
        owned = [
            {"kind": "fixture", "name": "fixture-1", "window_id": 100, "owner_pid": 201, "layer": 0,
             "frame": {"x": 20, "y": 40, "width": 400, "height": 300}},
            {"kind": "dock", "name": "Miri Dock", "window_id": 601, "owner_pid": 99, "layer": 1001,
             "frame": {"x": 600, "y": 840, "width": 200, "height": 60}},
        ]
        # Coordinate outside every owned window (including where another app or menu bar sits).
        with self.assertRaisesRegex(vm.Failure, "outside every owned"):
            vm.resolve_pointer_target("xy:910,10", owned)
        # Relative coordinate escaping the target window.
        with self.assertRaisesRegex(vm.Failure, "outside owned window"):
            vm.resolve_pointer_target("fixture-1", owned, rel="1.2,0.5")
        # Offset escaping the target window.
        with self.assertRaisesRegex(vm.Failure, "outside owned window"):
            vm.resolve_pointer_target("dock", owned, offset_x=500.0)
        # Unresolved AX slot refuses instead of guessing geometry.
        with self.assertRaisesRegex(vm.Failure, "refusing to guess"):
            vm.resolve_pointer_target("dock-slot:0", owned, element_rect=None)
        # Invalid dock-slot index syntax (including retired dotted stack-group syntax).
        with self.assertRaisesRegex(vm.Failure, "Invalid dock-slot"):
            vm.resolve_pointer_target("dock-slot:-1", owned)
        with self.assertRaisesRegex(vm.Failure, "Invalid dock-slot"):
            vm.resolve_pointer_target("dock-slot:0.1", owned)
        # Missing Stack Picker panel.
        with self.assertRaisesRegex(vm.Failure, "No visible Miri Stack Picker"):
            vm.resolve_pointer_target("picker", owned)
        # Unknown fixture name.
        with self.assertRaisesRegex(vm.Failure, "Unknown pointer target"):
            vm.resolve_pointer_target("Safari", owned)

    def test_bench_scroll_strip_path_and_binding_reader(self):
        vm = self.vm
        with tempfile.TemporaryDirectory() as tmp:
            cfg = Path(tmp, "config.toml")
            cfg.write_text('[bindings]\nwindow_focus_west = ["alt-h", "ctrl+alt-leftarrow"]\nwindow_focus_east = "alt-l"\n')
            self.assertEqual(vm.read_binding_chord(cfg, "window_focus_west", "ctrl+alt-leftarrow"), "alt-h")
            self.assertEqual(vm.read_binding_chord(cfg, "window_focus_east", "ctrl+alt-rightarrow"), "alt-l")
            self.assertEqual(vm.read_binding_chord(cfg, "missing_key", "ctrl+alt-leftarrow"), "ctrl+alt-leftarrow")

        consecutive = {"virtual_workspaces": [{"windows": [
            {"window_id": 10, "floating": False, "column": 0},
            {"window_id": 20, "floating": False, "column": 1},
            {"window_id": 30, "floating": False, "column": 2},
        ]}]}
        self.assertEqual(vm.resolve_bench_strip_path(consecutive, {10, 20, 30}), [10, 20, 30])

        interleaved = {"virtual_workspaces": [{"windows": [
            {"window_id": 10, "floating": False, "column": 0},
            {"window_id": 999, "floating": False, "column": 1},
            {"window_id": 20, "floating": False, "column": 2},
        ]}]}
        with self.assertRaisesRegex(vm.Failure, "separated by non-fixture"):
            vm.resolve_bench_strip_path(interleaved, {10, 20})

    def test_bench_scroll_summarizer_and_formatter(self):
        vm = self.vm
        self.assertEqual(vm.parse_ps_cpu_map(" 101  12.4\n 102   3.5 \n"), {101: 12.4, 102: 3.5})
        samples = [
            {
                "wall_ns": 1_000_000_000,
                "miri": {"pid": 101, "alive": True, "user_ns": 100_000_000, "system_ns": 50_000_000,
                         "cpu_ns": 150_000_000, "instructions": 1_000_000_000, "cycles": 500_000_000,
                         "wakeups": 10, "phys_footprint_bytes": 60 * 1024 * 1024, "ps_cpu_pct": 1.0},
                "miri_engine": {"pid": 102, "alive": True, "user_ns": 80_000_000, "system_ns": 20_000_000,
                                "cpu_ns": 100_000_000, "instructions": 500_000_000, "cycles": 250_000_000,
                                "wakeups": 5, "phys_footprint_bytes": 40 * 1024 * 1024, "ps_cpu_pct": 0.5},
            },
            {
                "wall_ns": 2_000_000_000,
                "miri": {"pid": 101, "alive": True, "user_ns": 160_000_000, "system_ns": 90_000_000,
                         "cpu_ns": 250_000_000, "instructions": 1_400_000_000, "cycles": 700_000_000,
                         "wakeups": 30, "phys_footprint_bytes": 62 * 1024 * 1024, "ps_cpu_pct": 9.5},
                "miri_engine": {"pid": 102, "alive": True, "user_ns": 110_000_000, "system_ns": 40_000_000,
                                "cpu_ns": 150_000_000, "instructions": 700_000_000, "cycles": 350_000_000,
                                "wakeups": 15, "phys_footprint_bytes": 41 * 1024 * 1024, "ps_cpu_pct": 5.0},
            },
            {
                "wall_ns": 3_000_000_000,
                "miri": {"pid": 101, "alive": True, "user_ns": 200_000_000, "system_ns": 100_000_000,
                         "cpu_ns": 300_000_000, "instructions": 1_800_000_000, "cycles": 900_000_000,
                         "wakeups": 50, "phys_footprint_bytes": 64 * 1024 * 1024, "ps_cpu_pct": 5.5},
                "miri_engine": {"pid": 102, "alive": True, "user_ns": 140_000_000, "system_ns": 60_000_000,
                                "cpu_ns": 200_000_000, "instructions": 900_000_000, "cycles": 450_000_000,
                                "wakeups": 25, "phys_footprint_bytes": 42 * 1024 * 1024, "ps_cpu_pct": 4.0},
            },
        ]
        summary, failures = vm.summarize_bench_scroll(samples, cycles=2, key_events=8)
        self.assertEqual(failures, [])
        self.assertEqual(summary["elapsed_seconds"], 2.0)
        self.assertEqual(summary["miri"]["total_cpu_ms"], 150.0)
        self.assertEqual(summary["miri"]["avg_cpu_pct"], 7.5)
        self.assertEqual(summary["miri"]["peak_cycle_cpu_pct"], 10.0)
        self.assertEqual(summary["miri"]["instructions"], 800_000_000)
        self.assertEqual(summary["miri"]["instructions_per_cycle"], 400_000_000.0)
        self.assertEqual(summary["miri"]["ipc"], 2.0)
        self.assertEqual(summary["miri_engine"]["avg_cpu_pct"], 5.0)
        self.assertEqual(summary["combined"]["avg_cpu_pct"], 12.5)
        self.assertEqual(summary["combined"]["instructions"], 1_200_000_000)

        formatted = vm.format_bench_scroll_summary({"verdict": "pass", "cycles": 2, "key_events": 8, "summary": summary})
        self.assertIn("bench-scroll (pass): 2 cycles (8 keys) in 2.00s", formatted)
        self.assertIn("miri        (pid 101): avg 7.50% CPU", formatted)
        self.assertIn("miri-engine (pid 102): avg 5.00% CPU", formatted)

        # Detect engine exit / restart.
        crashed = [samples[0], {**samples[1], "miri_engine": {"pid": 102, "alive": False}}]
        _, crash_failures = vm.summarize_bench_scroll(crashed, cycles=1, key_events=4)
        self.assertTrue(any("miri_engine exited" in f for f in crash_failures), crash_failures)

    def test_fixture_launch_options_forwards_slow_and_partial_apply_flags(self):
        vm = self.vm
        args = type("Args", (), {
            "background": False,
            "hidden": False,
            "fixed": False,
            "min_height": 400,
            "max_width": 640,
            "width": 500,
            "display": 3,
            "resize_delay_ms": 250,
            "partial_apply": True,
            "windows": 2,
        })()
        opts = vm.fixture_launch_options(args, Path("/tmp/f1.pid"), "fixture-1")
        self.assertEqual(
            opts,
            [
                "--ready-file", "/tmp/f1.pid",
                "--label", "fixture-1",
                "--activate",
                "--resizable",
                "--min-height", "400",
                "--max-width", "640",
                "--width", "500",
                "--display", "3",
                "--resize-delay-ms", "250",
                "--partial-apply",
                "--windows", "2",
            ],
        )

    def test_dock_render_guard_install_and_cleanup(self):
        vm = self.vm
        with tempfile.TemporaryDirectory() as tmp:
            support = Path(tmp) / "Miri Developer"
            saved_support = vm.SUPPORT
            saved_tools = vm.TOOLS
            calls = []
            saved_tool = vm.tool
            vm.SUPPORT = support
            vm.TOOLS = Path(tmp)
            (Path(tmp) / "fixturecap").write_text("")
            vm.tool = lambda *a, **k: calls.append(a) or ""
            try:
                run = {"test_pid": 99, "fixtures": [{"name": "fixture-1", "pid": 101, "window_ids": [10, 20]}]}
                guard_dir, token = vm.install_dock_render_guard(run, [20, 10, 10])
                self.assertEqual(guard_dir, support)
                allowlist = (support / vm.DOCK_ALLOWLIST_FILE).read_text().splitlines()
                self.assertEqual(allowlist, [f"token={token}", "10", "20"])
                extra = vm.dock_guard_fixturecap_args(
                    run, {"virtual_workspaces": []}, dock_guard_dir=guard_dir, dock_guard_token=token
                )
                self.assertIn("--dock-guard-dir", extra)
                self.assertIn(str(guard_dir), extra)
                self.assertIn("--dock-guard-token", extra)
                self.assertIn(token, extra)
                (support / vm.DOCK_ACK_FILE).write_text(token + "\n")
                (support / vm.DOCK_TAINT_FILE).write_text("foreign\n")
                vm.remove_dock_render_guard(run)
                self.assertFalse((support / vm.DOCK_ALLOWLIST_FILE).exists())
                self.assertFalse((support / vm.DOCK_ACK_FILE).exists())
                self.assertFalse((support / vm.DOCK_TAINT_FILE).exists())
                self.assertEqual(calls, [("fixturecap", "sync-dock-guard")])
            finally:
                vm.SUPPORT = saved_support
                vm.TOOLS = saved_tools
                vm.tool = saved_tool

    def test_cmd_show_waits_for_all_expected_windows_of_multi_window_fixture(self):
        vm = self.vm
        saved = {n: getattr(vm, n) for n in (
            "load_run", "test_pid", "tool", "fixture_window_ids", "query", "save_run", "log"
        )}
        run = {
            "test_pid": 99,
            "fixtures": [{
                "name": "fixture-1",
                "pid": 101,
                "window_id": None,
                "window_ids": [],
                "window_count": 2,
            }],
        }
        # First poll returns only the first window; second poll returns both windows.
        wid_polls = iter([[501], [501, 502]])
        state_polls = iter([
            {"virtual_workspaces": [{"number": 1, "windows": [
                {"window_id": 501, "floating": False, "visible": True, "display_id": 1},
                {"window_id": 502, "floating": False, "visible": True, "display_id": 1},
            ]}]},
        ])
        vm.load_run = lambda: run
        vm.test_pid = lambda r: 99
        vm.tool = lambda *a, **k: ""
        vm.fixture_window_ids = lambda pid: next(wid_polls, [501, 502])
        vm.query = lambda kind, pid=None: next(state_polls)
        vm.save_run = lambda r: None
        vm.log = lambda r, msg: None
        try:
            rc = vm.cmd_show(type("Args", (), {"name": "fixture-1", "timeout": 1.0})())
            self.assertEqual(rc, 0)
            self.assertEqual(run["fixtures"][0]["window_ids"], [501, 502])
            self.assertEqual(run["fixtures"][0]["window_id"], 501)
        finally:
            for n, v in saved.items():
                setattr(vm, n, v)

    def test_cmd_show_repeated_show_requires_live_on_screen_windows(self):
        vm = self.vm
        saved = {n: getattr(vm, n) for n in (
            "load_run", "test_pid", "tool", "fixture_window_ids", "query", "save_run", "log"
        )}
        run = {
            "test_pid": 99,
            "fixtures": [{
                "name": "fixture-1",
                "pid": 101,
                "window_id": 501,
                "window_ids": [501, 502],
                "window_count": 2,
            }],
        }
        vm.load_run = lambda: run
        vm.test_pid = lambda r: 99
        vm.tool = lambda *a, **k: ""
        vm.fixture_window_ids = lambda pid: []
        vm.query = lambda kind, pid=None: {
            "virtual_workspaces": [{"number": 1, "windows": [
                {"window_id": 501, "floating": False, "visible": True, "display_id": 1},
                {"window_id": 502, "floating": False, "visible": True, "display_id": 1},
            ]}]
        }
        vm.save_run = lambda r: None
        vm.log = lambda r, msg: None
        try:
            rc = vm.cmd_show(type("Args", (), {"name": "fixture-1", "timeout": 0.1})())
            self.assertEqual(rc, 1)
        finally:
            for n, v in saved.items():
                setattr(vm, n, v)

    def test_capture_dock_refuses_while_dock_recording_is_active(self):
        vm = self.vm
        with tempfile.TemporaryDirectory() as tmp:
            support = Path(tmp) / "Miri Developer"
            support.mkdir()
            allowlist = support / vm.DOCK_ALLOWLIST_FILE
            allowlist.write_text("token=active-rec\n10\n")
            saved = {n: getattr(vm, n) for n in (
                "load_run", "capture_targets", "alive", "SUPPORT"
            )}
            vm.SUPPORT = support
            # Simulate a race: initial load_run sees no recording, but re-reading inside dock_guard_lock sees it.
            snapshots = iter([
                {"id": "r1", "dir": tmp, "test_pid": 99, "fixtures": [], "recording": None},
                {
                    "id": "r1",
                    "dir": tmp,
                    "test_pid": 99,
                    "fixtures": [],
                    "recording": {"pid": 777, "path": "/tmp/rec.mov", "dock": True},
                },
            ])
            vm.load_run = lambda required=True: next(snapshots)
            vm.capture_targets = lambda run, args: ("1", ["10"])
            vm.alive = lambda pid: pid == 777
            try:
                args = type("Args", (), {
                    "label": "shot",
                    "menu_bar": False,
                    "dock": True,
                    "settings": False,
                    "display": None,
                    "disposable_window": [],
                })()
                with self.assertRaisesRegex(vm.Failure, "already owns the Dock capture guard"):
                    vm.cmd_capture(args)
                self.assertEqual(allowlist.read_text(), "token=active-rec\n10\n")
            finally:
                for n, v in saved.items():
                    setattr(vm, n, v)

    def test_end_rereads_recording_under_lock_marks_ending_and_refuses_new_capture(self):
        vm = self.vm
        with tempfile.TemporaryDirectory() as tmp:
            run_dir = Path(tmp) / "run"
            run_dir.mkdir()
            support = Path(tmp) / "Miri Developer"
            support.mkdir()
            allowlist = support / vm.DOCK_ALLOWLIST_FILE
            allowlist.write_text("token=late-rec\n10\n")
            current = Path(tmp) / "current.json"
            stale_run = {
                "id": "r1",
                "owner": "t",
                "dir": str(run_dir),
                "test_pid": None,
                "fixtures": [],
                "standins": [],
                "hidden_apps": [],
                "recording": None,
            }
            live_run = {
                **stale_run,
                "recording": {"name": "recording", "pid": 888, "path": str(run_dir / "r.mov"), "dock": True},
            }
            current.write_text(json.dumps(live_run))
            killed = []
            saved = {n: getattr(vm, n) for n in (
                "CURRENT", "SUPPORT", "load_own_run", "load_run", "alive", "command_of", "keep_test_build", "log"
            )}
            saved_kill = os.kill
            vm.CURRENT = current
            vm.SUPPORT = support
            vm.load_own_run = lambda owner: stale_run
            vm.alive = lambda pid: pid == 888 and not killed
            vm.command_of = lambda pid: str(run_dir / "r.mov")
            vm.keep_test_build = lambda r, pid: 0
            vm.log = lambda r, msg: None
            os.kill = lambda pid, sig: killed.append((pid, sig))
            try:
                rc = vm.cmd_end(type("Args", (), {"owner": "t", "keep_test_build": True})())
                self.assertEqual(rc, 0)
                self.assertEqual(killed, [(888, vm.signal.SIGTERM)])
                self.assertFalse(allowlist.exists())
                saved_state = json.loads(current.read_text())
                self.assertTrue(saved_state.get("ending"))
                self.assertIsNone(saved_state.get("recording"))
                args = type("Args", (), {
                    "label": "shot",
                    "menu_bar": False,
                    "dock": True,
                    "settings": False,
                    "display": None,
                    "disposable_window": [],
                })()
                with self.assertRaisesRegex(vm.Failure, "Run is ending"):
                    vm.cmd_capture(args)
                # Removing current.json (as end --keep-test-build does) also refuses under the lock without recreating it.
                current.unlink()
                vm.load_run = lambda required=True: stale_run if required else None
                with self.assertRaisesRegex(vm.Failure, "Run already ended"):
                    vm.cmd_capture(args)
                self.assertFalse(current.exists())
                # Replacing current.json with a newer run ID also refuses a stale caller.
                vm.load_run = lambda required=True: stale_run if required else {**stale_run, "id": "r2"}
                with self.assertRaisesRegex(vm.Failure, "Active run changed"):
                    vm.cmd_capture(args)
                # A stale cmd_end seeing a replacement run or deleted current.json refuses without removing shared guard files.
                allowlist.write_text("token=r2-rec\n10\n")
                vm.load_run = lambda required=True: {**stale_run, "id": "r2", "owner": "other"}
                with self.assertRaisesRegex(vm.Failure, "Active run changed"):
                    vm.cmd_end(type("Args", (), {"owner": "t", "keep_test_build": True})())
                self.assertEqual(allowlist.read_text(), "token=r2-rec\n10\n")
                vm.load_run = lambda required=True: None
                with self.assertRaisesRegex(vm.Failure, "Run already ended"):
                    vm.cmd_end(type("Args", (), {"owner": "t", "keep_test_build": True})())
                self.assertEqual(allowlist.read_text(), "token=r2-rec\n10\n")
            finally:
                os.kill = saved_kill
                for n, v in saved.items():
                    setattr(vm, n, v)


if __name__ == "__main__":
    unittest.main()
