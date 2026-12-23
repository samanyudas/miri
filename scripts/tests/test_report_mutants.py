import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).resolve().parents[1] / "report-mutants.py"
spec = importlib.util.spec_from_file_location("report_mutants", SCRIPT)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def mutant(name: str, summary: str) -> dict:
    return {"scenario": {"Mutant": {"name": name}}, "summary": summary}


class ReportMutantsTests(unittest.TestCase):
    def run_report(self, outcomes: list[dict] | None, **counts: int) -> tuple[int, str, str]:
        with tempfile.TemporaryDirectory() as raw:
            root = Path(raw)
            if outcomes is not None:
                (root / "mutants.out").mkdir()
                data = {"outcomes": outcomes, **counts}
                (root / "mutants.out/outcomes.json").write_text(json.dumps(data), encoding="utf-8")
            summary = root / "summary.md"
            printed = io.StringIO()
            argv = ["report-mutants.py", str(root), "--summary-md", str(summary)]
            with mock.patch("sys.argv", argv), contextlib.redirect_stdout(printed):
                code = module.main()
            return code, printed.getvalue(), summary.read_text(encoding="utf-8") if summary.is_file() else ""

    def test_a_run_that_tested_nothing_fails(self):
        baseline = {"scenario": "Baseline", "summary": "Timeout"}
        for outcomes in (None, [], [baseline], [mutant("unbuildable", "Unviable")]):
            with self.subTest(outcomes=outcomes):
                code, printed, _ = self.run_report(outcomes, caught=0, missed=0, timeout=0, unviable=0)
                self.assertEqual(code, 1)
                self.assertIn("::error::", printed)

    def test_caught_and_timed_out_mutants_pass(self):
        outcomes = [mutant("a", "CaughtMutant"), mutant("b", "Timeout")]
        code, printed, summary = self.run_report(outcomes, caught=1, missed=0, timeout=1, unviable=0)
        self.assertEqual(code, 0)
        self.assertNotIn("::error::", printed)
        self.assertIn("1 caught, 1 timeout, 0 missed", summary)

    def test_a_surviving_mutant_is_named_without_failing_the_night(self):
        outcomes = [mutant("a", "CaughtMutant"), mutant("focus.rs:12:5: replace == with !=", "MissedMutant")]
        code, printed, summary = self.run_report(outcomes, caught=1, missed=1, timeout=0, unviable=0)
        self.assertEqual(code, 0)
        self.assertIn("::warning::", printed)
        self.assertIn("- `focus.rs:12:5: replace == with !=`", summary)


if __name__ == "__main__":
    unittest.main()
