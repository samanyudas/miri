import importlib.util
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "check-compat.py"
spec = importlib.util.spec_from_file_location("check_compat", SCRIPT)
compat = importlib.util.module_from_spec(spec)
spec.loader.exec_module(compat)


class CheckCompatTest(unittest.TestCase):
    def test_current_repo_passes_query_state_and_window_rules_parity(self):
        self.assertEqual(compat.query_state_schema_problems(), [])
        self.assertEqual(compat.settings_options_parity_problems(), [])
        self.assertEqual(compat.window_rules_parity_problems(), [])

    def test_settings_options_parity_catches_renamed_option_and_swipe_keys(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            engine = root / "vendor/paneru"
            (engine / "crates/paneru-engine/src/config").mkdir(parents=True)
            (root / "Sources/MiriCore").mkdir(parents=True)
            for rel in (
                "crates/paneru-engine/src/config.rs",
                "crates/paneru-engine/src/config/padding.rs",
                "crates/paneru-engine/src/config/swipe.rs",
                "crates/paneru-engine/src/config/decorations.rs",
            ):
                text = (compat.ENGINE / rel).read_text(encoding="utf-8")
                if rel == "crates/paneru-engine/src/config.rs":
                    text = text.replace("pub portable_display_transfer:", "pub transfer_display_layout:")
                if rel == "crates/paneru-engine/src/config/swipe.rs":
                    text = text.replace("pub window_landing:", "pub land_on_window:")
                (engine / rel).write_text(text, encoding="utf-8")
            swift = (compat.ROOT / "Sources/MiriCore/Settings.swift").read_text(encoding="utf-8")
            (root / "Sources/MiriCore/Settings.swift").write_text(swift, encoding="utf-8")

            problems = compat.settings_options_parity_problems(engine_root=engine, repo_root=root)
            joined = "\n".join(problems)
            self.assertIn("[options].portable_display_transfer", joined)
            self.assertIn("[swipe.gesture].window_landing", joined)

    def test_query_state_schema_catches_renamed_rust_field_and_event_tag(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            engine = root / "vendor/paneru"
            (engine / "crates/paneru-types/src/types").mkdir(parents=True)
            (root / "Sources/MiriCore").mkdir(parents=True)

            state_rs = (compat.ENGINE / "crates/paneru-types/src/types/state.rs").read_text(encoding="utf-8")
            broken_state_rs = state_rs.replace("pub manual_override:", "pub manual_placement_override:").replace(
                "OnScreenChanged {", "VisibleWindowsChanged {"
            )
            (engine / "crates/paneru-types/src/types/state.rs").write_text(broken_state_rs, encoding="utf-8")
            swift = (compat.ROOT / "Sources/MiriCore/EngineQueryState.swift").read_text(encoding="utf-8")
            (root / "Sources/MiriCore/EngineQueryState.swift").write_text(swift, encoding="utf-8")

            problems = compat.query_state_schema_problems(engine_root=engine, repo_root=root)
            joined = "\n".join(problems)
            self.assertIn('decodes "manual_override"', joined)
            self.assertIn("Sources/MiriCore/EngineQueryState.swift", joined)
            self.assertIn('matches event "on_screen_changed"', joined)

    def test_window_rules_parity_catches_specificity_and_wildcard_drift(self):
        config_rs = (compat.ENGINE / "crates/paneru-engine/src/config.rs").read_text(encoding="utf-8")
        cases = [
            ("delete role term", config_rs.replace("+ u8::from(self.role.is_some())", ""), "WindowParams::specificity"),
            (
                "add display term",
                config_rs.replace(
                    "+ u8::from(self.has_title_filter())",
                    "+ u8::from(self.has_title_filter()) + u8::from(self.display.is_some())",
                ),
                "WindowParams::specificity",
            ),
            (
                "add wildcard to has_title_filter",
                config_rs.replace('".*" | "^.*$" | ""', '".*" | "^.*$" | "" | ".*"'),
                "WindowParams::has_title_filter",
            ),
        ]
        for label, broken, expected_fn in cases:
            with self.subTest(label=label), tempfile.TemporaryDirectory() as tmp:
                engine = Path(tmp)
                (engine / "crates/paneru-engine/src").mkdir(parents=True)
                (engine / "crates/paneru-engine/src/config.rs").write_text(broken, encoding="utf-8")
                problems = compat.window_rules_parity_problems(engine_root=engine)
                joined = "\n".join(problems)
                self.assertIn(expected_fn, joined)
                self.assertIn("Sources/MiriCore/WindowRules.swift", joined)


if __name__ == "__main__":
    unittest.main()
