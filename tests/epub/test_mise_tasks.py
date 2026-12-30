"""Regression test for the mise task wiring (pure, no build, no network).

Check all eight gate dependencies, the formal manifest and output paths.
"""
import json
import subprocess
import tomllib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GATES = ["verify:packages", "verify:epub-core", "verify:epub-zip", "verify:epub-demand", "verify:epub-cover",
         "verify:epub-policy", "verify:epub-lenient"]


class MiseTasks(unittest.TestCase):
    def setUp(self):
        self.config = tomllib.loads((ROOT / "mise.toml").read_text())
        self.tasks = self.config["tasks"]

    def test_gates_registered_and_ephemeral(self):
        for g in GATES:
            self.assertIn(g, self.tasks)
            self.assertEqual(self.tasks[g]["depends"], ["build:raven"], g)
            run = self.tasks[g]["run"]
            cmds = run if isinstance(run, list) else [run]
            self.assertTrue(any(c.startswith("bin/raven builds run -- ") for c in cmds), g)

    def test_formal_gate(self):
        self.assertEqual(self.tasks["verify:formal"]["depends"], ["build:raven"])
        self.assertEqual(self.tasks["verify:formal"]["run"], "bin/raven verify --jobs 2")
        self.assertNotIn("java", self.config["tools"])

    def test_test_task_depends_on_every_gate(self):
        self.assertCountEqual(self.tasks["test"]["depends"], [*GATES, "verify:formal"])
        self.assertNotIn("run", self.tasks["test"])

    def test_formal_manifest(self):
        self.assertEqual(json.loads((ROOT / "raven.json").read_text()), {
            "version": 1,
            "models": {"cover.qnt": {"verify": ["safe"]}},
        })

    def test_tracked_files_use_direct_output(self):
        result = subprocess.run(["git", "grep", "-l", "-z", "-F", ".raven" + "/", "--", ":!vendor"],
                                cwd=ROOT, capture_output=True, text=True, timeout=1800)
        self.assertIn(result.returncode, (0, 1), result.stderr)
        allowed = {
            ".agents/skills/odin-package-design/scripts/deps.py",
            ".agents/skills/raven-builds/SKILL.md",
            ".codex/skills/raven-builds/SKILL.md",
            "AGENTS.md",
            "README.md",
        }
        unexpected = [path for path in result.stdout.split("\0")
                      if path and path not in allowed and not path.startswith("docs/migration/")]
        self.assertEqual(unexpected, [])

    def test_no_positional_task_chaining(self):
        for name, t in self.tasks.items():
            run = t.get("run", [])
            for c in run if isinstance(run, list) else [run]:
                self.assertNotIn("mise run", c, name)


if __name__ == "__main__":
    unittest.main()
