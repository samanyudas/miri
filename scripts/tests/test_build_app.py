import os
from pathlib import Path
import re
import subprocess
import tempfile
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[2]
BUILD_APP = ROOT / "scripts/build-app.sh"
CI_WORKFLOW = ROOT / ".github/workflows/ci.yml"
PANERU_CARGO = ROOT / "vendor/paneru/Cargo.toml"


def split_release_else_blocks(script: str) -> list[tuple[str, str]]:
    """Return `(release_block, dev_block)` pairs for each top-level `if $release; then ... else ... fi`."""
    pattern = re.compile(r"^if \$release; then\n(.*?)\nelse\n(.*?)\nfi$", re.M | re.S)
    return pattern.findall(script)


def select_block_containing(blocks: list[tuple[str, str]], needle: str) -> tuple[str, str]:
    matches = [pair for pair in blocks if needle in pair[0] and needle in pair[1]]
    if len(matches) != 1:
        raise AssertionError(f"expected exactly 1 release/dev block containing {needle!r}, found {len(matches)}")
    return matches[0]


def job_block(workflow: str, job_name: str) -> str:
    match = re.search(rf"^  {re.escape(job_name)}:\n(.*?)(?=^  [a-z0-9_-]+:|\Z)", workflow, re.M | re.S)
    if match is None:
        raise AssertionError(f"job {job_name!r} not found in {CI_WORKFLOW}")
    return match.group(1)


class BuildAppProfileTests(unittest.TestCase):
    def test_paneru_cargo_defines_fast_release_profile(self):
        manifest = tomllib.loads(PANERU_CARGO.read_text(encoding="utf-8"))
        fast_release = manifest["profile"]["fast-release"]
        self.assertEqual(fast_release["inherits"], "release")
        self.assertIs(fast_release["lto"], False)
        self.assertEqual(fast_release["codegen-units"], 256)

    def test_dev_build_uses_fast_release_engine_and_debug_swift_while_release_stays_unchanged(self):
        script = BUILD_APP.read_text(encoding="utf-8")
        blocks = split_release_else_blocks(script)

        compile_release, compile_dev = select_block_containing(blocks, "cargo build")
        bundle_release, bundle_dev = select_block_containing(blocks, "engine_bin=")

        # Developer build: fast-release Rust engine with incremental rebuilds + debug Swift (keeps .build/debug/AXFixture).
        self.assertIn("cargo build --profile fast-release", compile_dev)
        self.assertIn("--features miri-developer", compile_dev)
        self.assertIn('CARGO_PROFILE_FAST_RELEASE_DEBUG="$dev_engine_debug"', compile_dev)
        self.assertIn('CARGO_PROFILE_FAST_RELEASE_INCREMENTAL="$dev_engine_incremental"', compile_dev)
        self.assertIn("scripts/swift-debug.sh build", compile_dev)
        debug = (ROOT / "scripts/swift-debug.sh").read_text(encoding="utf-8")
        self.assertIn('exec swift "$@"', debug)
        self.assertIn('-Xswiftc -Xclang-linker -Xswiftc -isysroot -Xswiftc -Xclang-linker -Xswiftc "$sdk"', debug)
        self.assertNotIn("-c release", debug)
        self.assertNotIn("swift build -c release", compile_dev)
        self.assertIn('bin=$(swift build --show-bin-path)', bundle_dev)
        self.assertIn('engine_bin="vendor/paneru/target/fast-release/paneru"', bundle_dev)
        self.assertIn('bundle_id="io.github.samanyudas.miri.dev"', bundle_dev)
        self.assertIn('engine_id="io.github.samanyudas.miri.dev.engine"', bundle_dev)
        self.assertIn('cli_id="io.github.samanyudas.miri.dev.cli"', bundle_dev)

        # Release build: completely unchanged full release Rust + Swift builds.
        self.assertIn("swift build -c release", compile_release)
        self.assertIn("cargo build --release", compile_release)
        self.assertNotIn("fast-release", compile_release)
        self.assertNotIn("miri-developer", compile_release)
        self.assertIn('bin=$(swift build -c release --show-bin-path)', bundle_release)
        self.assertIn('engine_bin="vendor/paneru/target/release/paneru"', bundle_release)
        self.assertIn('bundle_id="io.github.samanyudas.miri"', bundle_release)
        self.assertIn('engine_id="io.github.samanyudas.miri.engine"', bundle_release)
        self.assertIn('cli_id="io.github.samanyudas.miri.cli"', bundle_release)

        # Both builds bundle, verify, and sign Contents/Resources/bin/miri before signing the outer bundle.
        self.assertIn('cp "$bin/MiriCLI" "$bundle/Contents/Resources/bin/miri"', script)
        self.assertIn('[[ "$(lipo -archs "$bundle/Contents/Resources/bin/miri")" == arm64 ]]', script)
        self.assertIn('codesign "${sign_flags[@]}" --identifier "$cli_id" "$bundle/Contents/Resources/bin/miri"', script)
        self.assertIn('codesign --verify --strict --verbose=2 "$bundle/Contents/Resources/bin/miri"', script)

    def test_debug_build_test_and_extraction_share_compiler_arguments(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            scripts = root / "scripts"
            scripts.mkdir()
            helper = scripts / "swift-debug.sh"
            helper.write_bytes((ROOT / "scripts/swift-debug.sh").read_bytes())
            for tool, cmd in (("xcrun", "echo '/test SDK'"), ("swift", 'printf "%s\\n" "$@"')):
                path = root / tool
                path.write_text(f"#!/bin/bash\n{cmd}\n", encoding="utf-8")
                path.chmod(0o755)
            env = {**os.environ, "PATH": f"{tmp}:{os.environ['PATH']}"}
            flags = []
            for args in (["build"], ["test"], ["build", "--product", "Miri"]):
                output = subprocess.check_output(["bash", str(helper), *args], env=env, text=True).splitlines()
                self.assertEqual(output[:len(args)], args)
                flags.append(output[len(args):])
            self.assertEqual(flags[0], flags[1])
            self.assertEqual(flags[0], flags[2])
            self.assertIn("/test SDK", flags[0])
            self.assertIn("-emit-localized-strings", flags[0])
            self.assertIn("-emit-localized-strings-path", flags[0])
            self.assertEqual(Path(flags[0][-1]).resolve(), (root / ".build/stringsdata").resolve())
            self.assertTrue((root / ".build/stringsdata").is_dir())

    def test_dev_engine_env_precedence(self):
        script = BUILD_APP.read_text(encoding="utf-8")
        debug_match = re.search(r"^\s*(dev_engine_debug=.*)$", script, re.M)
        incremental_match = re.search(r"^\s*(dev_engine_incremental=.*)$", script, re.M)
        self.assertIsNotNone(debug_match, "dev_engine_debug assignment missing from scripts/build-app.sh")
        self.assertIsNotNone(incremental_match, "dev_engine_incremental assignment missing from scripts/build-app.sh")
        assignments = f"{debug_match.group(1)}\n{incremental_match.group(1)}"

        cases = [
            ({}, ("line-tables-only", "true")),
            ({"CARGO_PROFILE_DEV_DEBUG": "0"}, ("0", "true")),
            ({"CARGO_PROFILE_DEV_DEBUG": "line-tables-only"}, ("line-tables-only", "true")),
            ({"CARGO_PROFILE_FAST_RELEASE_DEBUG": "true"}, ("true", "true")),
            ({"CARGO_PROFILE_FAST_RELEASE_DEBUG": "0", "CARGO_PROFILE_DEV_DEBUG": "2"}, ("0", "true")),
            ({"CARGO_PROFILE_FAST_RELEASE_DEBUG": "", "CARGO_PROFILE_DEV_DEBUG": "0"}, ("0", "true")),
            ({"CARGO_PROFILE_FAST_RELEASE_INCREMENTAL": "false"}, ("line-tables-only", "false")),
            ({"CARGO_PROFILE_FAST_RELEASE_INCREMENTAL": ""}, ("line-tables-only", "true")),
        ]
        managed_vars = (
            "CARGO_PROFILE_FAST_RELEASE_DEBUG",
            "CARGO_PROFILE_DEV_DEBUG",
            "CARGO_PROFILE_FAST_RELEASE_INCREMENTAL",
        )
        for overrides, expected in cases:
            with self.subTest(overrides=overrides):
                env = {k: v for k, v in os.environ.items() if k not in managed_vars}
                env.update(overrides)
                result = subprocess.run(
                    [
                        "bash",
                        "-euo",
                        "pipefail",
                        "-c",
                        f'{assignments}\nprintf "%s\\n%s" "$dev_engine_debug" "$dev_engine_incremental"',
                    ],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=True,
                )
                self.assertEqual(tuple(result.stdout.split("\n")), expected)

    def test_ci_app_caches_match_fast_release_while_engine_stays_debug(self):
        workflow = CI_WORKFLOW.read_text(encoding="utf-8")
        app_job = job_block(workflow, "app")
        engine_job = job_block(workflow, "engine")

        self.assertIn("vendor/paneru/target/fast-release/paneru", app_job)
        self.assertNotIn("vendor/paneru/target/debug/", app_job)
        self.assertIn("key: fast-release", app_job)
        self.assertIn("key: v3-paneru-crate-app-", app_job)
        self.assertIn("CARGO_PROFILE_FAST_RELEASE_DEBUG: line-tables-only", app_job)

        self.assertIn("vendor/paneru/target/debug/paneru", engine_job)
        self.assertNotIn("vendor/paneru/target/fast-release/", engine_job)
        self.assertIn("key: line-tables", engine_job)
        self.assertIn("key: v2-paneru-crate-engine-", engine_job)

    def test_release_build_rejects_prebuilt_engine(self):
        result = subprocess.run(
            ["bash", str(BUILD_APP), "--release", "--version", "1.0.0", "--prebuilt-engine", "/usr/bin/true"],
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("--prebuilt-engine", result.stderr)

    def test_ci_app_caches_prebuilt_developer_binary_and_overlaps_e2e_package(self):
        workflow = CI_WORKFLOW.read_text(encoding="utf-8")
        app_job = job_block(workflow, "app")
        self.assertIn("key: v1-paneru-bin-app-${{ runner.os }}-${{ runner.arch }}-${{ steps.paneru.outputs.xcode }}-", app_job)
        self.assertIn("key: v3-paneru-crate-app-${{ runner.os }}-${{ runner.arch }}-${{ steps.paneru.outputs.xcode }}-", app_job)
        self.assertRegex(app_job, r"key: v2-swift-app-.*hashFiles[(].*'scripts/swift-debug[.]sh'")
        self.assertIn("            v2-swift-app-${{ runner.os }}-${{ runner.arch }}-", app_job)
        self.assertIn("scripts/build-app.sh --prebuilt-engine vendor/paneru/target/fast-release/paneru", app_job)
        self.assertIn("scripts/doctor.sh native --no-rust", app_job)
        self.assertIn("MIRI_PREBUILT_ENGINE:", app_job)
        self.assertIn("name: app-e2e-package-logs", app_job)
        self.assertIn("compression-level: 0", app_job)

        script = BUILD_APP.read_text(encoding="utf-8")
        self.assertIn('vtool -show-build "$bundle/Contents/Helpers/miri-engine"', script)
        selftest = (ROOT / "scripts/test-permission-prototype.sh").read_text(encoding="utf-8")
        self.assertIn("MIRI_PREBUILT_ENGINE", selftest)


if __name__ == "__main__":
    unittest.main()
