import importlib.util
import re
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "verify-paneru-invariants.py"
spec = importlib.util.spec_from_file_location("verify_paneru_invariants", SCRIPT)
verify = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verify)


class VerifyPaneruInvariantsTest(unittest.TestCase):
    """Checks that the script and each Paneru TLA+ spec agree. These tests need no Java."""

    def test_every_model_rule_and_mutant_is_in_its_spec(self):
        self.assertTrue(verify.MODELS)
        for name, cfg in verify.MODELS.items():
            spec_path = cfg["spec"]
            self.assertTrue(spec_path.is_file(), f"Missing spec for {name}: {spec_path}")
            cfg_path = spec_path.with_suffix(".cfg")
            self.assertTrue(cfg_path.is_file(), f"Missing .cfg for {name} (/statechart support): {cfg_path}")
            cfg_text = cfg_path.read_text(encoding="utf-8")
            for inv in cfg["invariants"]:
                self.assertRegex(cfg_text, rf"(?m)^INVARIANT {inv}$", f"{name}.cfg missing INVARIANT {inv}")
            for prop in cfg["properties"]:
                self.assertRegex(cfg_text, rf"(?m)^PROPERTY {prop}$", f"{name}.cfg missing PROPERTY {prop}")
            spec_text = spec_path.read_text(encoding="utf-8")
            all_rules = set(cfg["invariants"] + cfg["properties"])
            self.assertTrue(all_rules, f"No rules configured for {name}")
            for rule in all_rules:
                self.assertRegex(spec_text, rf"(?m)^{rule} ==", f"{name}: {rule}")
            self.assertLessEqual(cfg["findings_on_none"], all_rules, name)

            mutants_block = re.search(r"(?ms)^Mutants == \{([^}]*)\}", spec_text)
            self.assertIsNotNone(mutants_block, f"{name}: missing Mutants set")
            declared_mutants = set(re.findall(r'"([^"]+)"', mutants_block.group(1)))
            self.assertIn("none", declared_mutants, name)
            for mutant, mode in cfg["mutants"]:
                self.assertIn(mutant, declared_mutants, f"{name}: {mutant}")
                if mode.startswith("breaks:"):
                    target_rule = mode.split(":", 1)[1]
                    self.assertIn(target_rule, all_rules, f"{name}: {mutant} -> {target_rule}")
                else:
                    self.assertEqual(mode, "all_hold", f"{name}: {mutant} mode {mode}")

    def test_short_and_full_traces_format_tlc_output(self):
        output = """Error: Invariant NoLostWorkOnRetire is violated.
State 1: <Initial predicate>
s = [ writerAlive |-> FALSE,
  lostWork |-> FALSE ]

State 2: <WorkerRetire line 158, col 1 to line 168, col 45 of module WindowWriter>
s = [ writerAlive |-> FALSE,
  lostWork |-> TRUE ]
12 states generated, 8 distinct states found, 0 states left on queue.
"""
        self.assertEqual(verify.short_trace(output), ["1. Initial", "2. WorkerRetire"])
        self.assertEqual(
            verify.full_trace(output),
            [
                "1. Initial: s = [ writerAlive |-> FALSE, lostWork |-> FALSE ]",
                "2. WorkerRetire: s = [ writerAlive |-> FALSE, lostWork |-> TRUE ]",
            ],
        )


if __name__ == "__main__":
    unittest.main()
