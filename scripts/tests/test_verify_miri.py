"""Checks the verify-miri skill helper without a Mac desktop, so `make lint` catches drift on any machine."""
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
                self.assertEqual(self.vm.check_uploadable(image), image)
                for path, reason in ((stray, "not a capture"), (elsewhere, "not a capture")):
                    with self.subTest(path=path.name), self.assertRaisesRegex(self.vm.Failure, reason):
                        self.vm.check_uploadable(path)
                image.write_bytes(b"edited pixels")
                with self.assertRaisesRegex(self.vm.Failure, "changed after its capture"):
                    self.vm.check_uploadable(image)
            finally:
                self.vm.RUNS = saved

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
        saved = {n: getattr(vm, n) for n in ("alive", "tool", "log", "load_own_run", "keep_test_build")}
        vm.alive = lambda pid: pid != 8
        vm.tool = lambda *a, **k: calls.append(a) or ""
        vm.log = lambda run, line: logs.append(line)
        run = {"owner": "t", "dir": "/nonexistent", "test_pid": None, "fixtures": [], "standins": [],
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


if __name__ == "__main__":
    unittest.main()
