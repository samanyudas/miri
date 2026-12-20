import os
from pathlib import Path
import re
import subprocess
import tomllib
import unittest

ROOT = Path(__file__).resolve().parents[2]
BUILD_APP = ROOT / "scripts/build-app.sh"
PANERU_CARGO = ROOT / "vendor/paneru/Cargo.toml"


def split_release_else_blocks(script: str) -> list[tuple[str, str]]:
    """Return `(release_block, dev_block)` pairs for each top-level `if $release; then ... else ... fi`."""
    pattern = re.compile(r"^if \$release; then\n(.*?)\nelse\n(.*?)\nfi$", re.M | re.S)
    return pattern.findall(script)


class BuildAppProfileTests(unittest.TestCase):
    def test_build_script_has_valid_bash_syntax(self):
        result = subprocess.run(["bash", "-n", str(BUILD_APP)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_paneru_cargo_defines_fast_release_profile(self):
        manifest = tomllib.loads(PANERU_CARGO.read_text(encoding="utf-8"))
        fast_release = manifest["profile"]["fast-release"]
        self.assertEqual(fast_release["inherits"], "release")
        self.assertIs(fast_release["lto"], False)
        self.assertEqual(fast_release["codegen-units"], 256)

        release = manifest["profile"]["release"]
        self.assertIs(release["lto"], True)
        self.assertEqual(release["codegen-units"], 1)

    def test_dev_build_uses_fast_release_engine_and_debug_swift_while_release_stays_unchanged(self):
        script = BUILD_APP.read_text(encoding="utf-8")
        blocks = split_release_else_blocks(script)
        self.assertGreaterEqual(len(blocks), 3)

        compile_release, compile_dev = blocks[1]
        bundle_release, bundle_dev = blocks[2]

        # Developer build: fast-release Rust engine with miri-developer feature + debug Swift (keeps .build/debug/AXFixture).
        self.assertIn("cargo build --profile fast-release", compile_dev)
        self.assertIn("--features miri-developer", compile_dev)
        self.assertIn('CARGO_PROFILE_FAST_RELEASE_DEBUG="$dev_engine_debug"', compile_dev)
        self.assertIn("swift build -Xswiftc", compile_dev)
        self.assertNotIn("swift build -c release", compile_dev)
        self.assertIn('bin=$(swift build --show-bin-path)', bundle_dev)
        self.assertIn('engine_bin="vendor/paneru/target/fast-release/paneru"', bundle_dev)
        self.assertIn('bundle_id="io.github.samanyudas.miri.dev"', bundle_dev)
        self.assertIn('engine_id="io.github.samanyudas.miri.dev.engine"', bundle_dev)

        # Release build: completely unchanged full release Rust + Swift builds.
        self.assertIn("swift build -c release", compile_release)
        self.assertIn("cargo build --release", compile_release)
        self.assertNotIn("fast-release", compile_release)
        self.assertNotIn("miri-developer", compile_release)
        self.assertIn('bin=$(swift build -c release --show-bin-path)', bundle_release)
        self.assertIn('engine_bin="vendor/paneru/target/release/paneru"', bundle_release)
        self.assertIn('bundle_id="io.github.samanyudas.miri"', bundle_release)
        self.assertIn('engine_id="io.github.samanyudas.miri.engine"', bundle_release)

    def test_dev_engine_debug_env_precedence(self):
        script = BUILD_APP.read_text(encoding="utf-8")
        match = re.search(r"^\s*(dev_engine_debug=.*)$", script, re.M)
        self.assertIsNotNone(match, "dev_engine_debug assignment missing from scripts/build-app.sh")
        assignment = match.group(1)

        cases = [
            ({}, "line-tables-only"),
            ({"CARGO_PROFILE_DEV_DEBUG": "0"}, "0"),
            ({"CARGO_PROFILE_DEV_DEBUG": "line-tables-only"}, "line-tables-only"),
            ({"CARGO_PROFILE_FAST_RELEASE_DEBUG": "true"}, "true"),
            ({"CARGO_PROFILE_FAST_RELEASE_DEBUG": "0", "CARGO_PROFILE_DEV_DEBUG": "2"}, "0"),
            ({"CARGO_PROFILE_FAST_RELEASE_DEBUG": "", "CARGO_PROFILE_DEV_DEBUG": "0"}, "0"),
        ]
        for overrides, expected in cases:
            with self.subTest(overrides=overrides):
                env = {
                    k: v
                    for k, v in os.environ.items()
                    if k not in ("CARGO_PROFILE_FAST_RELEASE_DEBUG", "CARGO_PROFILE_DEV_DEBUG")
                }
                env.update(overrides)
                result = subprocess.run(
                    ["bash", "-euo", "pipefail", "-c", f'{assignment}\nprintf "%s" "$dev_engine_debug"'],
                    env=env,
                    capture_output=True,
                    text=True,
                    check=True,
                )
                self.assertEqual(result.stdout, expected)


if __name__ == "__main__":
    unittest.main()
