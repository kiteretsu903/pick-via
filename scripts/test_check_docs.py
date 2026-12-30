import subprocess
import tempfile
import unittest
from pathlib import Path

import check_docs


class CheckDocsTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)

    def write(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def test_local_links_in_rendered_markdown(self):
        self.write("README.md", b'[Doc](docs/ok.md#part) [Gone](missing.md) <img src="missing.png">\n'
                   b'`[x](nope.md)`\n```\n[y](nope.md)\n```\n[w](https://example.com) [a](#top)\n')
        self.write("docs/ok.md", b"")
        self.write("Localization/readme/ja.md", b"[License](LICENSE)")
        problems = check_docs.check(self.root)
        self.assertEqual(len(problems), 2)
        self.assertTrue(any("missing.md" in problem for problem in problems))
        self.assertTrue(any("missing.png" in problem for problem in problems))

    def test_language_rule_only_applies_to_technical_docs(self):
        self.write("ARCHITECTURE.md", "Routing 路由".encode())
        self.write("docs/readme/README.ja.md", "ルーティング".encode())
        problem, = check_docs.check(self.root)
        self.assertIn("ARCHITECTURE.md", problem)

    def test_media_budgets(self):
        for name, limit in (("site/assets/icon.png", 80), ("site/assets/screenshots/ja/settings.webp", 250),
                            ("docs/screenshots/backdrop.png", 300)):
            self.write(name, bytes(limit * 1024))
            self.assertEqual(check_docs.check(self.root), [])
            self.write(name, bytes(limit * 1024 + 1))
            problem, = check_docs.check(self.root)
            self.assertIn(name, problem)
            (self.root / name).unlink()


if __name__ == "__main__":
    unittest.main()
