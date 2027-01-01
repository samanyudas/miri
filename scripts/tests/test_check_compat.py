import importlib.util
import subprocess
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
        self.assertEqual(compat.wire_protocol_parity_problems(), [])
        self.assertEqual(compat.settings_options_parity_problems(), [])
        self.assertEqual(compat.window_rules_parity_problems(), [])
        self.assertEqual(compat.engine_text_problems(), [])
        self.assertEqual(compat.formal_verification_skills_problems(), [])

    def test_wire_protocol_parity_catches_wire_serde_and_mach_version_drift(self):
        with tempfile.TemporaryDirectory() as tmp:
            engine = Path(tmp) / "vendor/paneru"
            (engine / "crates/paneru-types/src/types").mkdir(parents=True)

            wire_rs = (compat.ENGINE / "crates/paneru-types/src/types/wire.rs").read_text(encoding="utf-8")
            state_rs = (compat.ENGINE / "crates/paneru-types/src/types/state.rs").read_text(encoding="utf-8")
            commands_rs = (compat.ENGINE / "crates/paneru-types/src/types/commands.rs").read_text(encoding="utf-8")
            cargo_lock = (compat.ENGINE / "Cargo.lock").read_text(encoding="utf-8")

            # Any wire change (raw-string rename, cfg-gated to_vec, split rename_all, or async-mach-ports bump)
            # must fail check-compat without relying on a partial Rust syntax parser.
            (engine / "crates/paneru-types/src/types/wire.rs").write_text(
                wire_rs.replace(
                    "    Subscribe,",
                    '    #[serde(bound(serialize = ""), rename = r"Listen")]\n    Subscribe,',
                ),
                encoding="utf-8",
            )
            (engine / "crates/paneru-types/src/types/state.rs").write_text(
                state_rs.replace('#[serde(rename_all = "snake_case")]\npub enum StateEvent',
                                 '#[serde(tag = "event", rename_all = "snake_case")]\npub enum StateEvent'),
                encoding="utf-8",
            )
            (engine / "crates/paneru-types/src/types/commands.rs").write_text(commands_rs, encoding="utf-8")
            (engine / "Cargo.lock").write_text(
                cargo_lock.replace(
                    'name = "async-mach-ports"\nversion = "0.3.0"',
                    'name = "async-mach-ports"\nversion = "0.4.0"',
                ),
                encoding="utf-8",
            )

            problems = compat.wire_protocol_parity_problems(engine_root=engine)
            joined = "\n".join(problems)
            self.assertIn("crates/paneru-types/src/types/wire.rs", joined)
            self.assertIn("crates/paneru-types/src/types/state.rs", joined)
            self.assertNotIn("crates/paneru-types/src/types/commands.rs", joined)
            self.assertIn("async-mach-ports", joined)

    def test_formal_verification_skills_check_paths_ci_routing_and_paneru_sync(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)

            def git(repo: Path, *args: str) -> str:
                res = subprocess.run(
                    ["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", *args],
                    check=True, capture_output=True, text=True,
                )
                return res.stdout.strip()

            git(root, "init", "-q", "-b", "main")
            (root / "Sources/MiriCore").mkdir(parents=True)
            (root / "Sources/MiriCore/Engine.swift").write_text("struct Engine {}\n", encoding="utf-8")
            (root / "Sources/MiriCore/LicenseManager.swift").write_text("struct LicenseManager {}\n", encoding="utf-8")
            (root / "Sources/MiriCore/Bindings.swift").write_text("struct Bindings {}\n", encoding="utf-8")

            paneru = root / "vendor/paneru"
            (paneru / "crates/paneru-engine/src/ecs").mkdir(parents=True)
            git(paneru, "init", "-q", "-b", "miri/v0.6.1")
            (paneru / "crates/paneru-engine/src/ecs/focus.rs").write_text("// v1\n", encoding="utf-8")
            (paneru / "crates/paneru-engine/src/ecs/other.rs").write_text("// v1\n", encoding="utf-8")
            git(paneru, "add", "-A")
            git(paneru, "commit", "-q", "-m", "paneru v1")
            paneru_v1 = git(paneru, "rev-parse", "HEAD")

            git(root, "add", "Sources")
            git(root, "commit", "-q", "-m", "base")
            root_head = git(root, "rev-parse", "HEAD")

            lifecycle_skill = root / ".claude/skills/verify-engine-lifecycle/SKILL.md"
            lifecycle_skill.parent.mkdir(parents=True, exist_ok=True)
            lifecycle_skill.write_text(
                "Source revision last reviewed (`sync-commit`): `deadbeef`.\n\n"
                "### Modeled code\n\n"
                "- `Sources/MiriCore/Engine.swift`\n"
                "- `Sources/MiriCore/Bindings.swift`\n"
                "- `Sources/MiriCore/Missing.swift`\n",
                encoding="utf-8",
            )
            license_skill = root / ".claude/skills/verify-license-manager/SKILL.md"
            license_skill.parent.mkdir(parents=True, exist_ok=True)
            license_skill.write_text(
                f"Source revision last reviewed (`sync-commit`): `{root_head}`.\n\n"
                "### Modeled code\n\n"
                "- `Sources/MiriCore/LicenseManager.swift`\n",
                encoding="utf-8",
            )
            paneru_skill = root / ".claude/skills/verify-paneru-invariants/SKILL.md"
            paneru_skill.parent.mkdir(parents=True, exist_ok=True)
            paneru_skill.write_text(
                f"Source revision last reviewed (`sync-commit`): `{paneru_v1}` (`vendor/paneru`).\n\n"
                "### Modeled code\n\n"
                "- `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`\n",
                encoding="utf-8",
            )

            # Touch an UNMODELED Paneru file -> paneru skill must stay clean.
            (paneru / "crates/paneru-engine/src/ecs/other.rs").write_text("// v2\n", encoding="utf-8")
            git(paneru, "add", "-A")
            git(paneru, "commit", "-q", "-m", "touch unmodeled")

            problems = compat.formal_verification_skills_problems(repo_root=root, engine_root=paneru)
            self.assertTrue(any("Missing.swift" in line for line in problems), problems)
            self.assertTrue(any("Bindings.swift" in line and "ci-needs-native.py" in line for line in problems), problems)
            self.assertTrue(any("deadbeef" in line for line in problems), problems)
            self.assertFalse(any("verify-paneru-invariants" in line for line in problems), problems)

            # Fix the Swift skill and touch a MODELED Paneru file without updating sync-commit.
            lifecycle_skill.write_text(
                f"Source revision last reviewed (`sync-commit`): `{root_head}`.\n\n"
                "### Modeled code\n\n"
                "- `Sources/MiriCore/Engine.swift`\n",
                encoding="utf-8",
            )
            (paneru / "crates/paneru-engine/src/ecs/focus.rs").write_text("// v2\n", encoding="utf-8")
            git(paneru, "add", "-A")
            git(paneru, "commit", "-q", "-m", "touch focus")
            paneru_v3 = git(paneru, "rev-parse", "HEAD")

            problems2 = compat.formal_verification_skills_problems(repo_root=root, engine_root=paneru)
            self.assertEqual(len(problems2), 1, problems2)
            self.assertIn("focus.rs", problems2[0])

            # Updating sync-commit clears the failure.
            paneru_skill.write_text(
                f"Source revision last reviewed (`sync-commit`): `{paneru_v3}` (`vendor/paneru`).\n\n"
                "### Modeled code\n\n"
                "- `vendor/paneru/crates/paneru-engine/src/ecs/focus.rs`\n",
                encoding="utf-8",
            )
            self.assertEqual(compat.formal_verification_skills_problems(repo_root=root, engine_root=paneru), [])

    def test_settings_options_parity_catches_renamed_option_and_swipe_keys(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            engine = root / "vendor/paneru"
            (engine / "crates/paneru-engine/src/config").mkdir(parents=True)
            (root / "Sources/MiriCore").mkdir(parents=True)
            for rel in (
                "crates/paneru-engine/src/config/schema.rs",
                "crates/paneru-engine/src/config/padding.rs",
                "crates/paneru-engine/src/config/swipe.rs",
                "crates/paneru-engine/src/config/decorations.rs",
            ):
                text = (compat.ENGINE / rel).read_text(encoding="utf-8")
                if rel == "crates/paneru-engine/src/config/schema.rs":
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

    def test_query_state_schema_catches_msgpack_key_and_event_tag_drift(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            engine = root / "vendor/paneru"
            (engine / "crates/paneru-types/src/types").mkdir(parents=True)
            (root / "Sources/MiriCore").mkdir(parents=True)

            state_rs = (compat.ENGINE / "crates/paneru-types/src/types/state.rs").read_text(encoding="utf-8")
            broken_state_rs = (
                state_rs.replace("pub manual_override:", "pub manual_placement_override:")
                .replace("pub focused: bool,", "pub is_focused: bool,")
                .replace("OnScreenChanged {", "VisibleWindowsChanged {")
            )
            (engine / "crates/paneru-types/src/types/state.rs").write_text(broken_state_rs, encoding="utf-8")
            query_swift = (compat.ROOT / "Sources/MiriCore/EngineQueryState.swift").read_text(encoding="utf-8")
            transport_swift = (compat.ROOT / "Sources/MiriCore/MachEngineTransport.swift").read_text(encoding="utf-8")
            (root / "Sources/MiriCore/EngineQueryState.swift").write_text(query_swift, encoding="utf-8")
            (root / "Sources/MiriCore/MachEngineTransport.swift").write_text(transport_swift, encoding="utf-8")

            problems = compat.query_state_schema_problems(engine_root=engine, repo_root=root)
            joined = "\n".join(problems)
            self.assertIn('decodes "manual_override"', joined)
            self.assertIn('decodes "focused"', joined)
            self.assertIn("Sources/MiriCore/EngineQueryState.swift", joined)
            self.assertIn('matches event "on_screen_changed"', joined)
            self.assertIn("Sources/MiriCore/MachEngineTransport.swift", joined)

            # Mixed-case, hyphenated, and event payload/nested-active typos in live MessagePack decoders must fail.
            (engine / "crates/paneru-types/src/types/state.rs").write_text(state_rs, encoding="utf-8")
            (root / "Sources/MiriCore/EngineQueryState.swift").write_text(
                query_swift.replace('equalsASCII(key, "manual_override")', 'equalsASCII(key, "manualOverride")'),
                encoding="utf-8",
            )
            (root / "Sources/MiriCore/MachEngineTransport.swift").write_text(
                transport_swift.replace('equalsASCII(tag, "window_focused")', 'equalsASCII(tag, "window-focused")', 1)
                .replace('equalsASCII(tag, "window_title_changed")', 'equalsASCII(tag, "window-title-changed")')
                .replace('equalsASCII(key, "window_id")', 'equalsASCII(key, "windowId")', 1)
                .replace('equalsASCII(key, "bundle_id")', 'equalsASCII(key, "bundleId")')
                .replace('equalsASCII(key, "focused_window_id")', 'equalsASCII(key, "focusedWindowId")'),
                encoding="utf-8",
            )
            typo_problems = "\n".join(compat.query_state_schema_problems(engine_root=engine, repo_root=root))
            self.assertIn('decodes "manualOverride"', typo_problems)
            self.assertIn('matches event "window-focused"', typo_problems)
            self.assertIn('matches event "window-title-changed"', typo_problems)
            self.assertIn('decodes "windowId"', typo_problems)
            self.assertIn('decodes "bundleId"', typo_problems)
            self.assertIn('decodes "focusedWindowId"', typo_problems)

    def test_window_rules_parity_catches_specificity_and_wildcard_drift(self):
        schema_rs = (compat.ENGINE / "crates/paneru-engine/src/config/schema.rs").read_text(encoding="utf-8")
        cases = [
            ("delete role term", schema_rs.replace("+ u8::from(self.role.is_some())", ""), "WindowParams::specificity"),
            (
                "add display term",
                schema_rs.replace(
                    "+ u8::from(self.has_title_filter())",
                    "+ u8::from(self.has_title_filter()) + u8::from(self.display.is_some())",
                ),
                "WindowParams::specificity",
            ),
            (
                "add wildcard to has_title_filter",
                schema_rs.replace('".*" | "^.*$" | ""', '".*" | "^.*$" | "" | ".*"'),
                "WindowParams::has_title_filter",
            ),
        ]
        for label, broken, expected_fn in cases:
            with self.subTest(label=label), tempfile.TemporaryDirectory() as tmp:
                engine = Path(tmp)
                (engine / "crates/paneru-engine/src/config").mkdir(parents=True)
                (engine / "crates/paneru-engine/src/config/schema.rs").write_text(broken, encoding="utf-8")
                problems = compat.window_rules_parity_problems(engine_root=engine)
                joined = "\n".join(problems)
                self.assertIn(expected_fn, joined)
                self.assertIn("Sources/MiriCore/WindowRules.swift", joined)

    def test_engine_texts_must_be_in_the_string_catalog(self):
        known = ("Desktop %lld", "Full-screen window", "Add desktop", "Empty desktop", "Click to use this desktop")
        for texts, missing in ((known, []), ((*known, "Full Screen"), ["Full Screen"]), ((), ["cannot find"])):
            arms = "".join(f'            Self::Text{n} => ns_string!("{text}"),\n' for n, text in enumerate(texts))
            source = (
                "impl Text {\n    fn english(self) -> &'static NSString {\n        match self {\n"
                f"{arms}        }}\n    }}\n}}\n"
                'fn get() { strings.localizedStringForKey_value_table(english, None, None); ns_string!("lproj") }\n'
            )
            with self.subTest(texts=texts), tempfile.TemporaryDirectory() as tmp:
                folder = Path(tmp, "crates/paneru-engine/src/overview_screen")
                folder.mkdir(parents=True)
                (folder / "texts.rs").write_text(source, encoding="utf-8")
                problems = compat.engine_text_problems(engine_root=Path(tmp))
                self.assertEqual(len(problems), len(missing), problems)
                for problem, text in zip(problems, missing):
                    self.assertIn(text, problem)


if __name__ == "__main__":
    unittest.main()
