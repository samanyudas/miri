import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "ci-needs-native.py"


class CiNeedsNativeTest(unittest.TestCase):
    def decide(self, changes: dict[str, str | None], base: dict[str, str] | None = None) -> dict[str, str]:
        with tempfile.TemporaryDirectory() as directory:
            def git(*args: str) -> None:
                subprocess.run(["git", "-C", directory, "-c", "user.name=t", "-c", "user.email=t@t", *args],
                               check=True, capture_output=True)

            git("init", "-q", "-b", "main")
            for name, text in {"README.md": "base\n", **(base or {})}.items():
                path = Path(directory, name)
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            git("add", "-A")
            git("commit", "-q", "-m", "base")
            for name, text in changes.items():
                path = Path(directory, name)
                if text is None:
                    path.unlink()
                    continue
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_text(text)
            git("add", "-A")
            git("commit", "-q", "--allow-empty", "-m", "change")
            result = subprocess.run([sys.executable, str(SCRIPT), "HEAD^"], cwd=directory,
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            return dict(line.split("=", 1) for line in result.stdout.strip().splitlines())

    def expect_jobs(self, **enabled: bool) -> dict[str, str]:
        keys = (
            "swift",
            "strings",
            "engine",
            "app",
            "verify",
            "verify_engine_lifecycle",
            "verify_license_manager",
            "verify_paneru",
        )
        return {k: ("true" if enabled.get(k, False) else "false") for k in keys}

    def test_documentation_alone_skips_all_optional_jobs(self):
        changes = {"README.md": "new\n", "docs/adr/0001.md": "x\n", "decisions/release-scope.md": "x\n",
                   ".github/ISSUE_TEMPLATE/task.yml": "x\n", ".claude/hooks/guard-command.py": "x\n",
                   "verification/README.md": "x\n"}
        self.assertEqual(self.decide(changes), self.expect_jobs())

    def test_verification_models_route_by_domain(self):
        self.assertEqual(
            self.decide({
                "verification/engine-lifecycle/EngineLifecycle.tla": "x\n",
                "scripts/verify-engine-lifecycle.py": "x\n",
            }),
            self.expect_jobs(verify=True, verify_engine_lifecycle=True),
        )
        self.assertEqual(
            self.decide({
                "verification/license-manager/LicenseManager.tla": "x\n",
                "scripts/verify-license-manager.py": "x\n",
            }),
            self.expect_jobs(verify=True, verify_license_manager=True),
        )
        self.assertEqual(
            self.decide({
                "verification/cover-morph/CoverMorph.tla": "x\n",
                "scripts/verify-paneru-invariants.py": "x\n",
            }),
            self.expect_jobs(verify=True, verify_paneru=True),
        )
        for model in ("virtual-desktops", "overview", "gesture-arbitration"):
            self.assertEqual(
                self.decide({f"verification/{model}/Model.tla": "x\n"}),
                self.expect_jobs(verify=True, verify_paneru=True),
            )
        # tlc_runner.py provides shared TLC/Java download and execution helpers imported by all verify scripts.
        self.assertEqual(
            self.decide({"scripts/tlc_runner.py": "x\n"}),
            self.expect_jobs(
                verify=True,
                verify_engine_lifecycle=True,
                verify_license_manager=True,
                verify_paneru=True,
            ),
        )

    def test_linux_harness_and_non_ci_workflows_skip_optional_jobs(self):
        changes = {
            "scripts/tests/test_verify_miri.py": "x\n",
            "scripts/check-swift-invariants.py": "x\n",
            "scripts/changelog.py": "x\n",
            ".github/workflows/nightly.yml": "x\n",
            ".github/workflows/release.yml": "x\n",
            ".agents/skills/verify-miri/SKILL.md": "x\n",
        }
        self.assertEqual(self.decide(changes), self.expect_jobs())

    def test_swift_sources_run_swift_strings_and_app_without_engine(self):
        for code in ["Sources/MiriCore/Bindings.swift", "Sources/MiriCLI/MiriCLIMain.swift",
                     "Localization/Localizable.xcstrings",
                     "Package.swift", "scripts/fetch-sparkle.sh"]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({"docs/notes.md": "x\n", code: "x\n"}),
                    self.expect_jobs(swift=True, strings=True, app=True),
                )

    def test_swift_tests_and_format_run_swift_without_strings(self):
        for code in ["Tests/MiriCoreTests/BindingsTests.swift", ".swift-format"]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({code: "x\n"}),
                    self.expect_jobs(swift=True),
                )

    def test_string_scripts_run_swift_and_strings_without_app(self):
        for code in ["scripts/sync-strings.sh", "scripts/check-strings.py"]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({code: "x\n"}),
                    self.expect_jobs(swift=True, strings=True),
                )

    def test_modeled_swift_sources_run_matching_verify_domains(self):
        for code in [
            "Sources/MiriCore/Engine.swift",
            "Sources/Miri/AppModelConfiguration.swift",
            "Sources/Miri/AppPresentation.swift",
        ]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({"docs/notes.md": "x\n", code: "x\n"}),
                    self.expect_jobs(swift=True, strings=True, app=True, verify=True, verify_engine_lifecycle=True),
                )
        for code in [
            "Sources/MiriCore/LicenseManager.swift",
            "Sources/Miri/AppModel.swift",
        ]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({"docs/notes.md": "x\n", code: "x\n"}),
                    self.expect_jobs(
                        swift=True,
                        strings=True,
                        app=True,
                        verify=True,
                        verify_engine_lifecycle=True,
                        verify_license_manager=True,
                    ),
                )

    def test_engine_pin_runs_paneru_verify_only_while_toolchain_files_skip_verify(self):
        self.assertEqual(
            self.decide({"docs/notes.md": "x\n", "vendor/paneru": "x\n"}),
            self.expect_jobs(engine=True, app=True, verify=True, verify_paneru=True),
        )
        for code in ["rust-toolchain.toml", ".cargo/config.toml"]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({"docs/notes.md": "x\n", code: "x\n"}),
                    self.expect_jobs(engine=True, app=True),
                )

    def test_app_packaging_changes_run_app_only(self):
        for code in ["assets/icon.svg", "LICENSE", "scripts/build-app.sh", "scripts/package-dmg.sh"]:
            with self.subTest(code=code):
                self.assertEqual(self.decide({code: "x\n"}), self.expect_jobs(app=True))

    def test_shared_or_unknown_files_run_all_jobs(self):
        for code in ["Makefile", ".github/workflows/ci.yml", "scripts/doctor.sh", "unknown.txt"]:
            with self.subTest(code=code):
                self.assertEqual(
                    self.decide({"docs/notes.md": "x\n", code: "x\n"}),
                    self.expect_jobs(
                        swift=True,
                        strings=True,
                        engine=True,
                        app=True,
                        verify=True,
                        verify_engine_lifecycle=True,
                        verify_license_manager=True,
                        verify_paneru=True,
                    ),
                )

    def test_mixed_swift_and_engine_changes_run_all_macos_jobs_and_matching_verify(self):
        self.assertEqual(
            self.decide({"Sources/Miri/App.swift": "x\n", "vendor/paneru": "x\n"}),
            self.expect_jobs(
                swift=True,
                strings=True,
                engine=True,
                app=True,
                verify=True,
                verify_engine_lifecycle=True,
                verify_paneru=True,
            ),
        )

    def test_mixed_unmodeled_swift_and_toolchain_changes_skip_verify(self):
        self.assertEqual(
            self.decide({"Sources/MiriCore/Bindings.swift": "x\n", "rust-toolchain.toml": "x\n"}),
            self.expect_jobs(swift=True, strings=True, engine=True, app=True),
        )

    def test_mixed_swift_and_verification_changes_combine_jobs(self):
        self.assertEqual(
            self.decide({
                "Sources/Miri/App.swift": "x\n",
                "verification/engine-lifecycle/EngineLifecycle.tla": "x\n",
            }),
            self.expect_jobs(swift=True, strings=True, app=True, verify=True, verify_engine_lifecycle=True),
        )

    def test_moving_code_into_documentation_runs_its_macos_jobs(self):
        # Git reports a rename by its destination only, which would hide the removed source file.
        code = {"Sources/MiriCore/Bindings.swift": "struct Bindings {}\n"}
        moved = {"Sources/MiriCore/Bindings.swift": None, "docs/Bindings.md": "struct Bindings {}\n"}
        self.assertEqual(
            self.decide(moved, base=code),
            self.expect_jobs(swift=True, strings=True, app=True),
        )

    def test_an_empty_diff_runs_all_jobs(self):
        self.assertEqual(
            self.decide({}),
            self.expect_jobs(
                swift=True,
                strings=True,
                engine=True,
                app=True,
                verify=True,
                verify_engine_lifecycle=True,
                verify_license_manager=True,
                verify_paneru=True,
            ),
        )

    def test_a_bad_revision_fails_instead_of_skipping(self):
        result = subprocess.run([sys.executable, str(SCRIPT), "no-such-revision"], cwd=tempfile.gettempdir(),
                                capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")

    def test_unknown_verification_subdir_runs_all_verify_domains(self):
        self.assertEqual(
            self.decide({"verification/new-model/NewModel.tla": "x\n"}),
            self.expect_jobs(
                verify=True,
                verify_engine_lifecycle=True,
                verify_license_manager=True,
                verify_paneru=True,
            ),
        )

    def test_ci_workflow_filters_push_events_against_last_successful_run_and_fails_open(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        self.assertIn("actions: read", workflow)
        self.assertIn('if [ "$EVENT" = pull_request ]; then', workflow)
        self.assertIn('elif [ "$EVENT" = push ]; then', workflow)
        self.assertIn("status=success", workflow)
        self.assertIn('git merge-base --is-ancestor "$BASE_SHA" HEAD', workflow)
        self.assertIn('python3 scripts/ci-needs-native.py "$BASE_SHA" >> "$GITHUB_OUTPUT"', workflow)
        self.assertIn("all_jobs", workflow)


if __name__ == "__main__":
    unittest.main()
