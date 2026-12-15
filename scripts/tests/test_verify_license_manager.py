import importlib.util
import re
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "verify-license-manager.py"
spec = importlib.util.spec_from_file_location("verify_license_manager", SCRIPT)
verify = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verify)


class VerifyLicenseManagerTest(unittest.TestCase):
    """Checks that the script, config, and TLA+ spec agree. These tests need no Java."""

    def test_every_rule_and_mutant_the_script_checks_is_in_the_spec(self):
        spec_text = verify.SPEC.read_text(encoding="utf-8")
        for rule in verify.INVARIANTS + verify.PROPERTIES:
            self.assertRegex(spec_text, rf"(?m)^{rule} ==", rule)
        mutants_block = re.search(r"(?ms)^Mutants == \{([^}]*)\}", spec_text)
        self.assertIsNotNone(mutants_block)
        declared = set(re.findall(r'"([^"]+)"', mutants_block.group(1)))
        self.assertIn("none", declared)
        for mutant, rule in verify.MUTANTS.items():
            self.assertIn(mutant, declared, mutant)
            self.assertIn(rule, verify.INVARIANTS + verify.PROPERTIES, mutant)
        self.assertLessEqual(verify.KNOWN_FINDINGS, set(verify.INVARIANTS + verify.PROPERTIES))

    def test_the_combined_config_lists_every_rule(self):
        config = (verify.MODEL / "LicenseManager.cfg").read_text(encoding="utf-8")
        listed = set(re.findall(r"(?m)^(?:INVARIANT|PROPERTY) (\w+)$", config))
        self.assertEqual(listed, set(verify.INVARIANTS + verify.PROPERTIES))

    def test_trace_formats_state_lines(self):
        output = """Error: Invariant StaleValidationNeverResurrects is violated.
State 1: <Initial predicate>
s = [ stored |-> "inst1",
  gate |-> "allowed",
  opGen |-> 0 ]

State 2: <Deactivate line 1, col 1 to line 1, col 2 of module LicenseManager>
s = [ stored |-> "none",
  gate |-> "blocked",
  opGen |-> 1 ]
"""
        self.assertEqual(
            verify.trace(output),
            [
                '1. Initial: stored="inst1", gate="allowed", opGen=0',
                '2. Deactivate: stored="none", gate="blocked", opGen=1',
            ],
        )


if __name__ == "__main__":
    unittest.main()
