import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = Path(__file__).resolve().parents[1] / "check-strings.py"
_spec = importlib.util.spec_from_file_location("check_strings", CHECKER)
check_strings = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_strings)


def unit(value: str, state: str = "needs_review") -> dict:
    return {"stringUnit": {"state": state, "value": value}}


def translated(value: str) -> dict:
    """A localization in every shipped language other than English, each a machine draft."""
    return {language: unit(value) for language in check_strings.LANGUAGES[1:]}

VIEW = '''import SwiftUI
// Text("A comment is not interface text")
/* Button("Nor is a block comment") */
struct V: View {
    var body: some View {
        Text("Start Window Management")
        Button("Use \\(label)") {}
        Text("Running · \\(count) \\(count == 1 ? "display" : "displays")")
        Text(#"^\\w+ raw$"#)
        logger.info("Engine started at \\(path)")
        let key = "window_focus_west"
        let url = "https://github.com/samanyudas/miri"
        let plist = "CFBundleShortVersionString"
        let newline = "\\n"
        Text("""
            Two lines
            of text
            """)
    }
}
'''


class CheckStringsTest(unittest.TestCase):
    def run_checker(self, files: dict[str, str], *options: str) -> tuple[int, list[str]]:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, text in files.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text, encoding="utf-8")
            result = subprocess.run([sys.executable, str(CHECKER), str(root), *options],
                                    capture_output=True, text=True)
            return result.returncode, result.stdout.splitlines()

    def test_lists_interface_text_and_skips_comments_logs_and_code_words(self):
        code, lines = self.run_checker({"Sources/Miri/V.swift": VIEW})
        self.assertEqual(code, 0)
        self.assertEqual(lines, [
            "Sources/Miri/V.swift:6: Start Window Management",
            "Sources/Miri/V.swift:7: Use %@",
            "Sources/Miri/V.swift:8: Running · %@ %@",
            "Sources/Miri/V.swift:15: Two lines of text",
        ])

    def test_scans_only_the_app_folders(self):
        code, lines = self.run_checker({
            "Sources/AXFixture/F.swift": 'let b = "Fixture window"\n',
            "Sources/MiriCLI/MiriCLIMain.swift": 'let cli = "Miri is not managing windows."\n',
            "Sources/MiriCore/MiriCLI.swift": 'let help = "Usage: miri [command]"\n',
            "Sources/MiriCore/MachEngineTransport.swift": 'let err = "Mach send failed"\n',
            "Sources/Miri/AppControlHandler.swift": 'let rpc = "Unknown action"\n',
            "Sources/MiriCore/Checks.swift": 'let c = "Stage Manager"\n',
        })
        self.assertEqual((code, lines), (0, ["Sources/MiriCore/Checks.swift:1: Stage Manager"]))

    def stringsdata(self, root: Path, source: str, entries: list[tuple[int, str]]) -> None:
        folder = root / "stringsdata"
        folder.mkdir(exist_ok=True)
        data = {"source": str(root / source), "tables": {"Localizable": [
            {"key": key, "comment": "", "location": {"startingLine": line, "startingColumn": 1}} for line, key in entries]}}
        (folder / (Path(source).stem + ".stringsdata")).write_text(json.dumps(data), encoding="utf-8")

    def run_check(self, files: dict[str, str], localized: dict[str, list[tuple[int, str]]]) -> tuple[int, list[str]]:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, text in files.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text, encoding="utf-8")
            for source, entries in localized.items():
                self.stringsdata(root, source, entries)
            result = subprocess.run([sys.executable, str(CHECKER), str(root), "--check", str(root / "stringsdata")],
                                    capture_output=True, text=True)
            return result.returncode, result.stdout.splitlines()

    def test_check_fails_on_text_that_the_compiler_did_not_localize(self):
        code, lines = self.run_check({"Sources/Miri/V.swift": VIEW}, {"Sources/Miri/V.swift": [
            (6, "Start Window Management"), (7, "Use %@"), (8, "Running · %lld %@")]})
        self.assertEqual((code, lines), (1, ["Sources/Miri/V.swift:15: Two lines of text"]))

    def test_check_fails_on_a_catalog_key_passed_where_nothing_localizes_it(self):
        # Line 1 localizes the text, but line 2 passes the same words to a String parameter.
        source = 'Text("Stop Window Management")\nsidebarButton("Stop Window Management")\n'
        code, lines = self.run_check({"Sources/Miri/S.swift": source},
                                     {"Sources/Miri/S.swift": [(1, "Stop Window Management")]})
        self.assertEqual((code, lines), (1, ["Sources/Miri/S.swift:2: Stop Window Management"]))

    def test_check_matches_escaped_quotes_with_their_characters(self):
        code, lines = self.run_check(
            {"Sources/MiriCore/Q.swift": 'let q = String(localized: "Name \\u{201C}\\(x)\\u{201D} is \\"off\\".")\n'},
            {"Sources/MiriCore/Q.swift": [(1, 'Name \u201c%@\u201d is "off".')]})
        self.assertEqual((code, lines), (0, []))

    def test_skips_regex_literals_markers_and_environment_names(self):
        code, lines = self.run_checker({"Sources/MiriCore/R.swift": """let a = text.replacing(/["']x/, with: "<path>")
let b = "PANERU_CONFIG"
let c = "Engine/state"
let g = "Contents/Helpers/miri-engine"
let h = "managementStopped"
let d = "Header for a file"  // Not interface text
// Not interface text
let e = "Another file line"
let f = "Shown to people"
// Not interface text: app names
let apps = [
    ("Rectangle", ["com.knollsoft.Rectangle"]),
    ("Magnet", []),
]
let g = "Also shown"
"""})
        self.assertEqual((code, lines), (0, ["Sources/MiriCore/R.swift:9: Shown to people",
                                             "Sources/MiriCore/R.swift:15: Also shown"]))

    def test_does_not_skip_prose_mentioning_log_or_nested_interpolation_text(self):
        source = (
            'let note = "Settings > Diagnostics has the log."\n'
            'Text("Status: \\(ready ? "See the log." : "Still waiting")")\n'
            'Text("""\n'
            '    Check the log. \\(ready ? "Ready" : "Waiting")\n'
            '    """)\n'
        )
        code, lines = self.run_checker({"Sources/Miri/N.swift": source})
        self.assertEqual(code, 0)
        self.assertEqual(lines, [
            "Sources/Miri/N.swift:1: Settings > Diagnostics has the log.",
            "Sources/Miri/N.swift:2: Status: %@",
            "Sources/Miri/N.swift:2: See the log.",
            "Sources/Miri/N.swift:2: Still waiting",
            "Sources/Miri/N.swift:3: Check the log. %@",
            "Sources/Miri/N.swift:4: Ready",
            "Sources/Miri/N.swift:4: Waiting",
        ])


class TranslationCheckTest(unittest.TestCase):
    def check(self, strings: dict) -> tuple[int, list[str]]:
        with tempfile.TemporaryDirectory() as directory:
            catalog = Path(directory) / "Localizable.xcstrings"
            catalog.write_text(json.dumps({"sourceLanguage": "en", "strings": strings, "version": "1.0"}), encoding="utf-8")
            result = subprocess.run([sys.executable, str(CHECKER), "--translations", str(catalog)],
                                    capture_output=True, text=True)
            return result.returncode, result.stdout.splitlines()

    def test_passes_when_every_language_has_a_draft_or_a_review(self):
        localizations = translated("Weiter")
        localizations["de"] = unit("Weiter", "translated")
        self.assertEqual(self.check({"Next": {"localizations": localizations}, "": {"shouldTranslate": False}}), (0, []))

    def test_fails_on_a_new_key_and_a_missing_language(self):
        localizations = translated("Weiter")
        del localizations["sv"]
        localizations["fr"] = unit("", "new")
        code, lines = self.check({"Next": {"localizations": localizations}})
        self.assertEqual((code, sorted(lines)), (1, ["fr: missing: Next", "sv: missing: Next"]))
        code, lines = self.check({"Changed text": {}})
        self.assertEqual((code, len(lines)), (1, len(check_strings.LANGUAGES) - 1))

    def test_fails_on_placeholders_that_differ_from_the_english_text(self):
        english = {"en": unit("%1$@ is used by %2$@.", "new")}
        good = translated("%2$@ verwendet %1$@.")
        bad = {**good, "de": unit("%@ verwendet %lld.")}
        self.assertEqual(self.check({"%@ is used by %@.": {"localizations": {**english, **good}}}), (0, []))
        self.assertEqual(self.check({"%@ is used by %@.": {"localizations": {**english, **bad}}}),
                         (1, ["de: placeholders differ from the English text: %@ is used by %@."]))

    def test_accepts_plural_forms_that_drop_the_number_for_one(self):
        localizations = translated("%lld Bildschirme")
        localizations["ru"] = {"variations": {"plural": {
            "one": unit("Один экран"), "few": unit("%lld экрана"), "other": unit("%lld экранов")}}}
        self.assertEqual(self.check({"%lld displays": {"localizations": localizations}}), (0, []))
        localizations["ru"] = {"variations": {"plural": {"one": unit("%lld экран")}}}
        self.assertEqual(self.check({"%lld displays": {"localizations": localizations}}),
                         (1, ["ru: plural form other missing: %lld displays"]))


class SyncStringsPrebuiltTest(unittest.TestCase):
    def test_sync_strings_rejects_incomplete_stringsdata_dir(self):
        script = Path(__file__).resolve().parents[1] / "sync-strings.sh"
        with tempfile.TemporaryDirectory() as tmp:
            result = subprocess.run(
                ["bash", str(script), "--check", "--stringsdata", tmp],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Missing .stringsdata", result.stderr)

    def test_ci_swift_job_emits_stringsdata_in_swift_test(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        self.assertIn("-emit-localized-strings-path", workflow)
        self.assertIn("scripts/sync-strings.sh --check --stringsdata .build/stringsdata", workflow)

    def test_nightly_reuses_ci_stringsdata_path(self):
        workflows = Path(__file__).resolve().parents[2] / ".github/workflows"
        for name in ("ci.yml", "nightly.yml"):
            with self.subTest(name=name):
                text = (workflows / name).read_text(encoding="utf-8")
                self.assertIn('-Xswiftc "$PWD/.build/stringsdata"', text)


if __name__ == "__main__":
    unittest.main()
