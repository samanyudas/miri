from pathlib import Path
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts/run-engine-shard.sh"
TESTS_DIR = ROOT / "vendor/paneru/tests"
CI_WORKFLOW = ROOT / ".github/workflows/ci.yml"


class EngineShardsTest(unittest.TestCase):
    def test_shards_partition_all_paneru_integration_tests(self):
        expected = sorted(p.stem for p in TESTS_DIR.glob("*.rs"))
        self.assertTrue(expected, "expected integration test files under vendor/paneru/tests")

        shard1 = subprocess.check_output(
            [str(SCRIPT), "lint-and-lifecycle", "--list-tests"],
            cwd=ROOT,
            text=True,
        ).splitlines()
        shard2 = subprocess.check_output(
            [str(SCRIPT), "unit-and-integration", "--list-tests"],
            cwd=ROOT,
            text=True,
        ).splitlines()

        self.assertEqual(set(shard1) & set(shard2), set(), "shards must not overlap")
        self.assertEqual(sorted(shard1 + shard2), expected, "shards must cover every integration test")

    def test_ci_workflow_runs_both_shards_without_racing_rust_cache_save(self):
        workflow = CI_WORKFLOW.read_text(encoding="utf-8")
        self.assertIn("shard: [lint-and-lifecycle, unit-and-integration]", workflow)
        self.assertIn("matrix.shard == 'lint-and-lifecycle'", workflow)
        self.assertIn('scripts/run-engine-shard.sh "${{ matrix.shard }}"', workflow)

    def test_ci_engine_job_uses_shallow_submodule_checkout(self):
        workflow = CI_WORKFLOW.read_text(encoding="utf-8")
        start = workflow.index("\n  engine:\n")
        end = workflow.index("\n  app:\n", start)
        engine_job = workflow[start:end]
        self.assertIn("submodules: true", engine_job)
        self.assertNotIn("fetch-depth: 0", engine_job)


if __name__ == "__main__":
    unittest.main()
