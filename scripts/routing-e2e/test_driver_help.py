"""Each native driver documents itself through `--help`: its module docstring is the
argparse description, so the help output is the driver map."""

import ast
import unittest
from pathlib import Path

DIRECTORY = Path(__file__).resolve().parent


def entrypoints():
    for path in sorted(DIRECTORY.glob("*.py")):
        if path.name.startswith("test_"):
            continue
        tree = ast.parse(path.read_text(encoding="utf-8"))
        if any(isinstance(node, ast.If) and "__main__" in ast.unparse(node.test) for node in tree.body):
            yield path, tree


class DriverHelpTests(unittest.TestCase):
    def test_every_driver_describes_itself_in_help(self):
        drivers = list(entrypoints())
        self.assertGreater(len(drivers), 0)
        for path, tree in drivers:
            with self.subTest(driver=path.name):
                self.assertTrue(ast.get_docstring(tree), "module docstring states the driver's purpose")
                descriptions = [
                    keyword.value
                    for node in ast.walk(tree)
                    if isinstance(node, ast.Call) and getattr(node.func, "attr", "") == "ArgumentParser"
                    for keyword in node.keywords
                    if keyword.arg == "description"
                ]
                self.assertIn("__doc__", [ast.unparse(value) for value in descriptions])


if __name__ == "__main__":
    unittest.main()
