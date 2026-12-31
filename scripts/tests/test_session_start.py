import os
from pathlib import Path
import subprocess
import tempfile
import unittest


HOOK = Path(__file__).resolve().parents[2] / ".claude/hooks/session-start.sh"


class SessionStartTest(unittest.TestCase):
    def test_keeps_active_sections_and_points_to_history(self):
        with tempfile.TemporaryDirectory() as directory:
            Path(directory, "PROGRESS.md").write_text(
                "Updated: today\n## Objective\nShip\n## Done\nold work\n"
                "## Next\nCheck\n### Cases\nAll\n## Blockers\nNone\n"
                "## Last verification\nold tests\n## Other\nKeep this\n",
                encoding="utf-8",
            )
            output = subprocess.check_output(
                [str(HOOK)], env={**os.environ, "CLAUDE_PROJECT_DIR": directory}, text=True
            )
        self.assertIn("Updated: today\n## Objective\nShip", output)
        self.assertIn("## Next\nCheck\n### Cases\nAll\n## Blockers\nNone", output)
        self.assertIn("## Other\nKeep this", output)
        self.assertNotIn("old work", output)
        self.assertNotIn("old tests", output)
        self.assertIn("PROGRESS.md", output)
