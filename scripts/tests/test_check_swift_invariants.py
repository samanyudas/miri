import importlib.util
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "check-swift-invariants.py"
spec = importlib.util.spec_from_file_location("check_swift_invariants", SCRIPT)
invariants = importlib.util.module_from_spec(spec)
spec.loader.exec_module(invariants)


class CheckSwiftInvariantsTest(unittest.TestCase):
    def test_current_repo_passes(self):
        self.assertEqual(invariants.check_swift_invariants(), [])

    def test_catches_grapheme_split_regression_in_rust_parity_parser(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/MiriCore/EngineCommand.swift"
            path.parent.mkdir(parents=True)
            # Replays bug 46126c4b: String.split(separator: "_") splits grapheme clusters instead of Rust scalars.
            path.write_text('let words = key.split(separator: "_").map(String.init)\n', encoding="utf-8")
            problems = invariants.check_swift_invariants(root)
            self.assertEqual(len(problems), 1)
            self.assertIn("rust-utf8-scalar-parity", problems[0])
            self.assertIn(".unicodeScalars.split(separator:)", problems[0])

    def test_allows_unicode_scalar_split_in_rust_parity_parser(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/MiriCore/EngineCommand.swift"
            path.parent.mkdir(parents=True)
            path.write_text(
                'let words = key.unicodeScalars.split(separator: "_", omittingEmptySubsequences: false)\n',
                encoding="utf-8",
            )
            self.assertEqual(invariants.check_swift_invariants(root), [])

    def test_catches_system_preference_write_and_tccutil(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/Miri/SetupProbe.swift"
            path.parent.mkdir(parents=True)
            path.write_text(
                'CFPreferencesSetAppValue("k" as CFString, nil, "com.apple.spaces" as CFString)\n'
                'let cmd = "tccutil reset Accessibility"\n',
                encoding="utf-8",
            )
            problems = invariants.check_swift_invariants(root)
            self.assertEqual(len(problems), 2)
            self.assertTrue(all("no-system-preference-writes" in p for p in problems))

    def test_catches_hardcoded_accessibility_pane_name_outside_owners(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/Miri/GeneralSettings.swift"
            path.parent.mkdir(parents=True)
            path.write_text('let tip = "Open Device Control and Data Access"\n', encoding="utf-8")
            problems = invariants.check_swift_invariants(root)
            self.assertEqual(len(problems), 1)
            self.assertIn("single-accessibility-pane-source", problems[0])
            self.assertIn("AccessibilityPane", problems[0])

    def test_catches_ui_framework_import_in_miricore(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/MiriCore/Leak.swift"
            path.parent.mkdir(parents=True)
            path.write_text("import AppKit\nimport SwiftUI\n", encoding="utf-8")
            problems = invariants.check_swift_invariants(root)
            self.assertEqual(len(problems), 2)
            self.assertTrue(all("miricore-no-ui-imports" in p for p in problems))

    def test_catches_unannotated_imperative_sleep_in_miri_and_allows_justified(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/Miri/Timing.swift"
            path.parent.mkdir(parents=True)
            path.write_text(
                "try? await Task.sleep(for: .milliseconds(50))\n"
                "// Timer: reset button confirmation label.\n"
                "try? await Task.sleep(for: .seconds(1))\n"
                "DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {}\n"
                "// Delay: wait for activation settling.\n"
                "DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {}\n",
                encoding="utf-8",
            )
            problems = invariants.check_swift_invariants(root)
            self.assertEqual(len(problems), 2)
            self.assertTrue(all("annotated-imperative-sleep" in p for p in problems))

    def test_ignores_comments_mentioning_forbidden_apis(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/Miri/SetupProbe.swift"
            path.parent.mkdir(parents=True)
            path.write_text("// Never calls CFPreferencesSetAppValue or tccutil\n", encoding="utf-8")
            self.assertEqual(invariants.check_swift_invariants(root), [])

    def test_catches_unallowlisted_unchecked_sendable_process_and_silent_try_optional(self):
        self.assertEqual(invariants.UNCHECKED_CONCURRENCY_ALLOWLIST, {})
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = root / "Sources/Miri/NewHelper.swift"
            path.parent.mkdir(parents=True)
            path.write_text(
                "final class Leaky: @unchecked Sendable {}\n"
                "let proc = Process()\n"
                "try? await client.focusWindow(id: 1)\n"
                "try? payload.write(to: url, options: .atomic)\n",
                encoding="utf-8",
            )
            license_path = root / "Sources/MiriCore/LicenseManager.swift"
            license_path.parent.mkdir(parents=True)
            license_path.write_text(
                "private nonisolated(unsafe) let defaults = UserDefaults.standard\n",
                encoding="utf-8",
            )
            problems = invariants.check_swift_invariants(root)
            joined = "\n".join(problems)
            self.assertEqual(len(problems), 5, problems)
            self.assertEqual(sum("allowlisted-unchecked-sendable" in p for p in problems), 2)
            self.assertIn("Sources/MiriCore/LicenseManager.swift:1", joined)
            self.assertIn("allowlisted-process-spawn", joined)
            self.assertIn("no-silent-try-optional-command", joined)


if __name__ == "__main__":
    unittest.main()
