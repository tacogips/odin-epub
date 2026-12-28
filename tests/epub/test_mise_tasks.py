"""Regression test for the mise task wiring (pure, no build, no network).

Controls: every verify gate exists, depends on build:raven and runs through
`raven builds run`; `test` depends on all seven gates; no task chains several
task names as positional arguments.
"""
import tomllib
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GATES = ["verify:packages", "verify:epub-core", "verify:epub-zip", "verify:epub-demand", "verify:epub-cover",
         "verify:epub-policy", "verify:epub-lenient"]


class MiseTasks(unittest.TestCase):
    def setUp(self):
        self.tasks = tomllib.loads((ROOT / "mise.toml").read_text())["tasks"]

    def test_gates_registered_and_ephemeral(self):
        for g in GATES:
            self.assertIn(g, self.tasks)
            self.assertEqual(self.tasks[g]["depends"], ["build:raven"], g)
            run = self.tasks[g]["run"]
            cmds = run if isinstance(run, list) else [run]
            self.assertTrue(any(".raven/raven builds run --" in c for c in cmds), g)

    def test_test_task_depends_on_every_gate(self):
        self.assertEqual(set(self.tasks["test"]["depends"]), set(GATES))
        self.assertNotIn("run", self.tasks["test"])

    def test_no_positional_task_chaining(self):
        for name, t in self.tasks.items():
            run = t.get("run", [])
            for c in run if isinstance(run, list) else [run]:
                self.assertNotIn("mise run", c, name)


if __name__ == "__main__":
    unittest.main()
