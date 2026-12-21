"""Bad evidence must not pass either half of the policy check."""
import unittest

from check_policy import THEOREMS, audit, cases, compare


class PolicyChecker(unittest.TestCase):
    def test_complete_unique_same_order(self):
        lines = [" ".join(str(f).lower() for f in row) for row in cases()]
        compare("original", "\n".join(lines))
        for bad in (lines[:-1], lines + lines[:1], [lines[1], *lines[1:]],
                    [lines[1], lines[0], *lines[2:]],
                    [lines[0].replace("false", "true"), *lines[1:]]):
            with self.assertRaises(ValueError):
                compare("damaged", "\n".join(bad))

    def test_theorem_inventory_and_assumptions(self):
        rows = [f"'EpubPolicy.{name}' depends on axioms: [propext]" for name in THEOREMS]
        audit("\n".join(rows))
        for bad in (rows[1:], rows + rows[:1], [rows[0].replace("propext", "sorryAx"), *rows[1:]],
                    [rows[0].replace("propext", "Classical.choice, custom"), *rows[1:]]):
            with self.assertRaises(ValueError):
                audit("\n".join(bad))


if __name__ == "__main__":
    unittest.main()
