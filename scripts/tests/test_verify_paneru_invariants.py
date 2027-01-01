import importlib.util
import re
import unittest
from pathlib import Path
from unittest import mock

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

    def test_check_all_models_batches_one_combined_run_per_model(self):
        combined_calls = []
        single_calls = []

        def fake_runner(java, jar, spec, invariants, properties, mutant):
            combined_calls.append((spec.name, list(invariants), list(properties), mutant))
            return "holds", "Model checking completed. No error has been found.\n100 distinct states found"

        def fake_single(java, jar, spec, rule, kind, mutant):
            single_calls.append((spec.name, rule, kind, mutant))
            return "breaks", f"Invariant {rule} is violated."

        results = verify.check_all_models("java", "jar", runner=fake_runner, single_runner=fake_single)
        expected_combined = len(verify.MODELS) + sum(
            1 for cfg in verify.MODELS.values() for _, mode in cfg["mutants"] if mode == "all_hold"
        )
        self.assertEqual(len(combined_calls), expected_combined)
        expected_single_none = sum(len(cfg["findings_on_none"]) for cfg in verify.MODELS.values())
        for cfg in verify.MODELS.values():
            rules = set(cfg["invariants"] + cfg["properties"])
            combined = {m: set(inv + prop) for spec, inv, prop, m in combined_calls if spec == cfg["spec"].name}
            self.assertEqual(combined["none"], rules - cfg["findings_on_none"])
            if cfg["findings_on_none"]:
                self.assertEqual(combined["fix_all"], rules)
        expected_single_mutants = sum(
            1 for cfg in verify.MODELS.values() for _, mode in cfg["mutants"] if mode != "all_hold"
        )
        self.assertEqual(len(single_calls), expected_single_none + expected_single_mutants)
        expected_none = sum(len(cfg["invariants"]) + len(cfg["properties"]) for cfg in verify.MODELS.values())
        none_results = [r for r in results if r[4] == "none"]
        self.assertEqual(len(none_results), expected_none)

    def test_check_all_models_falls_back_only_for_broken_model(self):
        single_calls = []

        def fake_runner(java, jar, spec, invariants, properties, mutant):
            if spec.name == "WindowWriter.tla":
                return "breaks", "Invariant NoLostWorkOnRetire is violated."
            return "holds", "Model checking completed. No error has been found."

        def fake_single(java, jar, spec, rule, kind, mutant):
            single_calls.append((spec.name, rule, mutant))
            if mutant == "none":
                return ("breaks" if rule == "NoLostWorkOnRetire" else "holds"), "single output"
            return "breaks", "mutant output"

        results = verify.check_all_models("java", "jar", runner=fake_runner, single_runner=fake_single)
        expected_unbatched_none = {
            (cfg["spec"].name, r)
            for cfg in verify.MODELS.values()
            for r in cfg["findings_on_none"]
        }
        fallback_calls = [(s, r) for s, r, m in single_calls if m == "none" and (s, r) not in expected_unbatched_none]
        ww_rules = verify.MODELS["window-writer"]["invariants"] + verify.MODELS["window-writer"]["properties"]
        self.assertEqual(len(fallback_calls), len(ww_rules))
        self.assertEqual(set(fallback_calls), {("WindowWriter.tla", r) for r in ww_rules})
        ww_none = {r[2]: r[5] for r in results if r[0] == "window-writer" and r[4] == "none"}
        self.assertEqual(ww_none["NoLostWorkOnRetire"], "breaks")
        self.assertEqual(ww_none["SkippedRequestIsInPlace"], "holds")

    def test_check_all_models_preserves_mutant_for_all_hold_mode(self):
        original_models = verify.MODELS
        combined_calls = []
        single_calls = []
        fake_spec = Path("Fake.tla")
        verify.MODELS = {
            "fake": {
                "spec": fake_spec,
                "invariants": ["InvA", "InvB"],
                "properties": [],
                "findings_on_none": set(),
                "mutants": [("fix_all", "all_hold")],
            }
        }
        try:
            def fake_runner(java, jar, spec, invariants, properties, mutant):
                combined_calls.append((spec.name, mutant))
                return ("breaks" if mutant == "fix_all" else "holds"), "out"

            def fake_single(java, jar, spec, rule, kind, mutant):
                single_calls.append((spec.name, rule, mutant))
                return ("breaks" if rule == "InvB" else "holds"), "single"

            results = verify.check_all_models("java", "jar", runner=fake_runner, single_runner=fake_single)
        finally:
            verify.MODELS = original_models

        self.assertEqual(len(combined_calls), 2)
        self.assertEqual(set(combined_calls), {("Fake.tla", "none"), ("Fake.tla", "fix_all")})
        self.assertEqual(len(single_calls), 2)
        self.assertEqual(set(single_calls), {("Fake.tla", "InvA", "fix_all"), ("Fake.tla", "InvB", "fix_all")})
        self.assertEqual([(r[2], r[4], r[5]) for r in results], [
            ("InvA", "none", "holds"),
            ("InvB", "none", "holds"),
            ("InvA", "fix_all", "holds"),
            ("InvB", "fix_all", "breaks"),
        ])

    def test_cover_morph_model_registers_safety_liveness_and_mutants(self):
        self.assertIn("cover-morph", verify.MODELS)
        cfg = verify.MODELS["cover-morph"]
        self.assertEqual(cfg["spec"].name, "CoverMorph.tla")
        self.assertIn("NeverUnveilWiderThanPresented", cfg["invariants"])
        self.assertIn("StaleAskNeverInstalls", cfg["invariants"])
        self.assertIn("NoPendingWithoutAccess", cfg["invariants"])
        self.assertIn("RefusedMaximizeNeverMovesTowardRejectedWidth", cfg["invariants"])
        self.assertIn("CoverEventuallyDrops", cfg["properties"])
        mutant_names = {name for name, _ in cfg["mutants"]}
        self.assertTrue(
            {
                "unveil_before_width_fits",
                "stale_turn_generation_installs",
                "keep_pending_on_refusal",
                "wedge_on_refused_wait",
                "drop_landing_timeout",
            }.issubset(mutant_names)
        )

    def test_swipe_settle_model_registers_safety_liveness_and_mutants(self):
        self.assertIn("swipe-settle", verify.MODELS)
        cfg = verify.MODELS["swipe-settle"]
        self.assertEqual(cfg["spec"].name, "SwipeSettle.tla")
        self.assertEqual(
            cfg["invariants"],
            [
                "NoOvershootOrDriftOnCancel",
                "CancelRestoresAnchorAndFocus",
                "ScrollHasOneOwnerAndBalancedEnd",
                "HeldFingersNeverFlick",
            ],
        )
        self.assertEqual(cfg["properties"], ["SettlingEventuallyIdle"])
        self.assertEqual(
            cfg["findings_on_none"],
            {"CancelRestoresAnchorAndFocus", "ScrollHasOneOwnerAndBalancedEnd", "HeldFingersNeverFlick"},
        )
        runs = dict(cfg["mutants"])
        self.assertEqual(runs["fix_all"], "all_hold")
        self.assertEqual(runs["earlier_cancel_refocuses_new_strip"], "breaks:CancelRestoresAnchorAndFocus")
        self.assertEqual(runs["cancel_in_landing_focus_frame"], "breaks:CancelRestoresAnchorAndFocus")
        self.assertEqual(runs["scroll_before_replacement_touches"], "breaks:ScrollHasOneOwnerAndBalancedEnd")
        self.assertEqual(runs["lost_lift_keeps_held_velocity"], "breaks:HeldFingersNeverFlick")
        mutant_names = {name for name, _ in cfg["mutants"]}
        self.assertEqual(
            mutant_names,
            {
                "fix_all",
                "earlier_cancel_refocuses_new_strip",
                "drop_held_fingers_timeout",
                "wedge_settle_ease",
                "keep_manual_offset_on_swipe",
                "orphan_cover_swipe_on_cancel",
                "keep_scrolling_on_keyboard_reposition",
                "stale_anchor_on_cancel",
                "unclamped_anchor_on_cancel",
                "unclamped_land_on_space_switch",
                "dropped_lift_merges_next_swipe",
                "instant_settle_drops_cancel",
                "cancel_after_animated_land_dropped",
                "retouch_after_settle_resets_anchor",
                "cancel_hits_earlier_strip_after_vertical",
                "cancel_hits_other_strip",
                "other_strip_landing_clobbers_note",
                "outside_focus_drops_note",
                "reuse_landing_focus",
                "remember_unrequested_focus",
                "unrelated_command_drops_note",
                "reload_resumes_old_count",
                "replace_note_after_held_landing",
                "delayed_retouch_starts_new_swipe",
                "cancel_in_landing_focus_frame",
                "scroll_before_replacement_touches",
                "lost_lift_keeps_held_velocity",
                "cancel_lands_like_lift",
                "cancel_ignores_earlier_focus",
                "same_batch_cancel_aborts_settle",
                "lift_and_cancel_in_batch_aborts_settle",
                "double_cancel_in_batch_aborts_settle",
                "lift_in_cancel_batch_drops_cancel",
                "cancel_never_settles",
                "all_lift_after_hold_flicks",
                "swallow_app_scroll_end",
                "stale_claim_steals_app_momentum",
                "persistent_palm_steals_two_finger_scroll",
            },
        )

    def test_a_broken_step_property_is_a_break_and_not_an_error(self):
        cfg = verify.MODELS["gesture-arbitration"]
        rule = "OnlyFourFingersMoveTheDesktops"
        for output, expected in (
            (f"Error: Action property {rule} is violated.", "breaks"),
            ("Error: Parsing or semantic analysis failed.", "error"),
        ):
            with mock.patch.object(verify.tlc_runner, "run_tlc_rules", return_value=("error", output)):
                self.assertEqual(
                    verify.run_tlc("java", "jar", cfg["spec"], rule, "PROPERTY", "none"), (expected, output)
                )

    def test_every_desktop_model_rule_has_a_mutant(self):
        for name in ("virtual-desktops", "overview", "gesture-arbitration"):
            cfg = verify.MODELS[name]
            broken = {mode.split(":", 1)[1] for _, mode in cfg["mutants"] if mode.startswith("breaks:")}
            self.assertEqual(broken, set(cfg["invariants"] + cfg["properties"]), name)
            if name != "gesture-arbitration":
                self.assertEqual(cfg["findings_on_none"], set(), name)

    def test_gesture_losses_and_return_regressions_run_separately(self):
        cfg = verify.MODELS["gesture-arbitration"]
        self.assertEqual(cfg["findings_on_none"], {"ThreeFingersMoveTheStrip", "FourFingersNeverMoveTheStrip"})
        runs = dict(cfg["mutants"])
        self.assertEqual(runs["fix_all"], "all_hold")
        self.assertEqual(runs["lose_all_as_fourth_lands"], "breaks:FourFingersNeverMoveTheStrip")
        for mutant in ("promote_thumb_on_return", "defer_first_return_delta"):
            self.assertEqual(runs[mutant], "breaks:ThreeFingersMoveTheStrip")

    def test_capture_access_model_tracks_overview_refusal_findings(self):
        cfg = verify.MODELS["capture-access"]
        self.assertIn("NoOverviewCaptureAfterRefusal", cfg["invariants"])
        self.assertIn("NoOverviewCaptureWithoutAccess", cfg["invariants"])
        self.assertIn("OverviewClearsAllPanelsWithoutPreviews", cfg["invariants"])
        self.assertIn("OverviewStaleRefusalNeverPoisonsFreshEpoch", cfg["invariants"])
        self.assertIn("OverviewRevocationEventuallyClears", cfg["properties"])
        self.assertEqual(
            cfg["findings_on_none"],
            {"NoOverviewCaptureAfterRefusal", "OverviewStaleRefusalNeverPoisonsFreshEpoch"},
        )
        self.assertIn(("fix_all", "all_hold"), cfg["mutants"])
        negative_mutants = [m for m, mode in cfg["mutants"] if mode != "all_hold"]
        self.assertEqual(len(negative_mutants), 15)

    def test_shards_partition_every_model_exactly_once(self):
        shard1 = verify.select_models((1, 2))
        shard2 = verify.select_models((2, 2))
        self.assertEqual(len(shard1) + len(shard2), len(verify.MODELS))
        self.assertEqual(set(shard1) | set(shard2), set(verify.MODELS))
        self.assertEqual(set(shard1) & set(shard2), set())
        # The two heaviest models (cover-morph and capture-access) must land on separate shards.
        self.assertNotEqual("cover-morph" in shard1, "capture-access" in shard1)
        # So must the two virtual desktop specifications that take longest.
        self.assertNotEqual("virtual-desktops" in shard1, "gesture-arbitration" in shard1)


if __name__ == "__main__":
    unittest.main()
