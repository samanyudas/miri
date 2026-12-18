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

    def test_check_all_rules_batches_baseline_and_keeps_extra_mutant_pair(self):
        combined_calls = []
        single_calls = []

        def fake_runner(java, jar, invariants, properties, mutant):
            combined_calls.append((list(invariants), list(properties), mutant))
            return "holds", "Model checking completed. No error has been found.\n400 distinct states found"

        def fake_single(java, jar, rule, mutant):
            single_calls.append((rule, mutant))
            return rule, "breaks", f"Invariant {rule} is violated."

        results = verify.check_all_rules("java", "jar", include_mutants=True, runner=fake_runner, single_runner=fake_single)
        self.assertEqual(len(combined_calls), 1)
        self.assertEqual(combined_calls[0], (verify.INVARIANTS, verify.PROPERTIES, "none"))
        self.assertEqual(len(single_calls), len(verify.MUTANTS) + 1)
        self.assertIn(("StaleValidationNeverRevokesNewer", "drop_stale_validate_guard"), single_calls)
        none_results = [r for r in results if r[0] == "none"]
        self.assertEqual([r[1] for r in none_results], verify.INVARIANTS + verify.PROPERTIES)
        self.assertTrue(all(r[2] == "holds" for r in none_results))

    def test_check_all_rules_falls_back_per_rule_on_violation(self):
        single_calls = []

        def fake_runner(java, jar, invariants, properties, mutant):
            return "breaks", "Invariant RevokedLicenseNeverAllowed is violated."

        def fake_single(java, jar, rule, mutant):
            single_calls.append((rule, mutant))
            verdict = "breaks" if rule == "RevokedLicenseNeverAllowed" else "holds"
            return rule, verdict, f"single output for {rule}"

        results = verify.check_all_rules("java", "jar", include_mutants=False, runner=fake_runner, single_runner=fake_single)
        self.assertEqual(len(single_calls), len(verify.INVARIANTS) + len(verify.PROPERTIES))
        self.assertEqual(set(single_calls), {(r, "none") for r in verify.INVARIANTS + verify.PROPERTIES})
        self.assertEqual([r[1] for r in results], verify.INVARIANTS + verify.PROPERTIES)
        by_rule = {rule: verdict for _, rule, verdict, _ in results}
        self.assertEqual(by_rule["RevokedLicenseNeverAllowed"], "breaks")
        self.assertEqual(by_rule["DueLeaseSchedulesRefreshRetry"], "holds")

    def test_check_all_rules_propagates_error_without_fallback(self):
        single_calls = []

        def fake_runner(java, jar, invariants, properties, mutant):
            return "error", "Java could not start"

        def fake_single(java, jar, rule, mutant):
            single_calls.append((rule, mutant))
            return rule, "holds", ""

        results = verify.check_all_rules("java", "jar", include_mutants=False, runner=fake_runner, single_runner=fake_single)
        self.assertEqual(single_calls, [])
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0][2], "error")


if __name__ == "__main__":
    unittest.main()
