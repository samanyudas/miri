import importlib.util
import re
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "verify-engine-lifecycle.py"
spec = importlib.util.spec_from_file_location("verify_engine_lifecycle", SCRIPT)
verify = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verify)


class VerifyEngineLifecycleTest(unittest.TestCase):
    """Checks that the script, the skill, and the TLA+ spec agree. These tests need no Java."""

    def test_every_rule_and_mutant_the_script_checks_is_in_the_spec(self):
        spec_text = verify.SPEC.read_text(encoding="utf-8")
        for rule in verify.INVARIANTS + verify.PROPERTIES:
            self.assertRegex(spec_text, rf"(?m)^{rule} ==", rule)
        for mutant in verify.MUTANTS:
            self.assertIn(f'"{mutant}"', spec_text.split("Mutants ==", 1)[1].split("\n", 1)[0])
        self.assertLessEqual(verify.KNOWN_FINDINGS, set(verify.INVARIANTS + verify.PROPERTIES))

    def test_the_combined_config_lists_every_rule(self):
        config = (verify.MODEL / "EngineLifecycle.cfg").read_text(encoding="utf-8")
        listed = set(re.findall(r"(?m)^(?:INVARIANT|PROPERTY) (\w+)$", config))
        self.assertEqual(listed, set(verify.INVARIANTS + verify.PROPERTIES))

    def test_a_trace_prints_one_line_for_each_step(self):
        output = """Error: Invariant StopStands is violated.
State 1: <Initial predicate>
s = [ app |-> "launching",
  engine |-> "stopped",
  completions |-> <<>>,
  alive |-> {} ]

State 2: <YouPressStop line 1, col 1 to line 1, col 2 of module EngineLifecycle>
s = [ app |-> "open",
  engine |-> "running",
  completions |-> <<"none", "start">>,
  alive |-> {1, 2} ]
"""
        self.assertEqual(
            verify.trace(output),
            [
                '1. Initial: app="launching", engine="stopped", alive={}, completions=<<>>',
                '2. YouPressStop: app="open", engine="running", alive={1, 2}, completions=<<"none", "start">>',
            ],
        )

    def test_check_all_rules_batches_baseline_invariants_into_one_run(self):
        combined_calls = []
        single_calls = []

        def fake_runner(java, jar, invariants, properties, mutant):
            combined_calls.append((list(invariants), list(properties), mutant))
            return "holds", "Model checking completed. No error has been found.\n45508 states generated, 3636 distinct states found, 0 states left on queue."

        def fake_single(java, jar, rule, mutant):
            single_calls.append((rule, mutant))
            verdict = "holds" if mutant == "none" else "breaks"
            return rule, verdict, f"single output for {rule} ({mutant})"

        results = verify.check_all_rules("java", "jar", include_mutants=True, runner=fake_runner, single_runner=fake_single)
        self.assertEqual(len(combined_calls), 1)
        self.assertEqual(combined_calls[0], (verify.INVARIANTS, [], "none"))
        none_single = [(r, m) for r, m in single_calls if m == "none"]
        mutant_single = [(r, m) for r, m in single_calls if m != "none"]
        self.assertEqual(len(none_single), len(verify.PROPERTIES))
        self.assertEqual(set(none_single), {(p, "none") for p in verify.PROPERTIES})
        self.assertEqual(len(mutant_single), len(verify.MUTANTS))
        none_results = [r for r in results if r[0] == "none"]
        self.assertEqual([r[1] for r in none_results], verify.INVARIANTS + verify.PROPERTIES)
        self.assertTrue(all(r[2] == "holds" for r in none_results))

    def test_check_all_rules_falls_back_per_invariant_on_violation(self):
        single_calls = []

        def fake_runner(java, jar, invariants, properties, mutant):
            return "breaks", "Invariant StopStands is violated."

        def fake_single(java, jar, rule, mutant):
            single_calls.append((rule, mutant))
            verdict = "breaks" if rule == "StopStands" else "holds"
            return rule, verdict, f"single output for {rule}"

        results = verify.check_all_rules("java", "jar", include_mutants=False, runner=fake_runner, single_runner=fake_single)
        self.assertEqual(len(single_calls), len(verify.INVARIANTS) + len(verify.PROPERTIES))
        self.assertEqual(set(single_calls), {(r, "none") for r in verify.INVARIANTS + verify.PROPERTIES})
        by_rule = {rule: verdict for _, rule, verdict, _ in results}
        self.assertEqual(by_rule["StopStands"], "breaks")
        self.assertEqual(by_rule["OneEngine"], "holds")
        self.assertEqual(by_rule["QuitFinishes"], "holds")

    def test_check_all_rules_propagates_error_without_fallback(self):
        single_calls = []

        def fake_runner(java, jar, invariants, properties, mutant):
            return "error", "Java could not start"

        def fake_single(java, jar, rule, mutant):
            single_calls.append((rule, mutant))
            return rule, "holds", ""

        results = verify.check_all_rules("java", "jar", include_mutants=False, runner=fake_runner, single_runner=fake_single)
        self.assertEqual(len(single_calls), len(verify.PROPERTIES))
        self.assertEqual(set(single_calls), {(p, "none") for p in verify.PROPERTIES})
        self.assertEqual(results[0][2], "error")

    def test_distinct_states_regex_ignores_intermediate_progress_lines(self):
        output = (
            "Progress(8) at 2026-12-19 01:55:36: 7890 states generated, 643 distinct states found, 120 states left on queue.\n"
            "45508 states generated, 3636 distinct states found, 0 states left on queue.\n"
        )
        match = verify.DISTINCT_STATES_RE.search(output)
        self.assertIsNotNone(match)
        self.assertEqual(match.group(1), "3636")

    def test_shards_partition_every_rule_and_mutant_exactly_once(self):
        seen_none = []
        seen_mutants = []
        for idx in (1, 2, 3):
            results = verify.check_all_rules(
                "java",
                "jar",
                include_mutants=True,
                runner=lambda _j, _jar, _invs, _props, _m: ("holds", "Model checking completed. No error has been found."),
                single_runner=lambda _j, _jar, rule, mutant: (rule, "holds" if mutant == "none" else "breaks", ""),
                shard=(idx, 3),
            )
            seen_none.extend(rule for mutant, rule, _, _ in results if mutant == "none")
            seen_mutants.extend(mutant for mutant, _, _, _ in results if mutant != "none")
        self.assertEqual(len(seen_none), len(verify.INVARIANTS) + len(verify.PROPERTIES))
        self.assertEqual(set(seen_none), set(verify.INVARIANTS + verify.PROPERTIES))
        self.assertEqual(len(seen_mutants), len(verify.MUTANTS))
        self.assertEqual(set(seen_mutants), set(verify.MUTANTS))

    def test_baseline_properties_use_c2_parallel_gc_while_invariants_and_mutants_use_c1(self):
        flags_prop, workers_prop = verify._tlc_jvm_and_workers(["CompetingManagerStops"], "none")
        self.assertEqual(flags_prop, verify.PROPERTY_JVM_FLAGS)
        self.assertGreaterEqual(workers_prop, 1)
        self.assertLessEqual(workers_prop, 4)

        flags_inv, workers_inv = verify._tlc_jvm_and_workers([], "none")
        self.assertEqual((flags_inv, workers_inv), (verify.JVM_FLAGS, 1))

        flags_mut, workers_mut = verify._tlc_jvm_and_workers(["CompetingManagerStops"], "no_competing_monitor")
        self.assertEqual((flags_mut, workers_mut), (verify.JVM_FLAGS, 1))


if __name__ == "__main__":
    unittest.main()
