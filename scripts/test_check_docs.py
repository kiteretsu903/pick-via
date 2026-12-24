import importlib.util
import subprocess
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("check_docs", Path(__file__).with_name("check_docs.py"))
check_docs = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(check_docs)


class CheckDocsTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        self.write("AGENTS.md", "See [Architecture](ARCHITECTURE.md).\n")
        self.write("ARCHITECTURE.md", "Routing. [Code](Sources/A.swift)\n")
        self.write("Sources/A.swift", "")

    def tearDown(self):
        self.directory.cleanup()

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def write_bytes(self, name, size):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"\0" * size)

    def test_consistent_docs_pass(self):
        self.assertEqual(check_docs.check(self.root), [])

    def test_broken_local_link_fails(self):
        self.write("ARCHITECTURE.md", "[Gone](missing.md#part)\n")
        self.assertEqual(check_docs.check(self.root), ["ARCHITECTURE.md: broken link missing.md#part"])

    def test_broken_html_image_src_fails_and_existing_passes(self):
        self.write("docs/screenshots/ok.png", "")
        self.write("README.md", '<img src="docs/screenshots/ok.png"><img src="missing.png">\n')
        self.assertEqual(check_docs.check(self.root), ["README.md: broken link missing.png"])

    def test_links_inside_code_and_external_links_are_ignored(self):
        self.write("ARCHITECTURE.md", "`[x](nope.md)`\n```\n[y](nope.md)\n```\n[w](https://example.com) [a](#top)\n")
        self.assertEqual(check_docs.check(self.root), [])

    def test_non_english_technical_doc_fails_but_product_translation_passes(self):
        self.write("ARCHITECTURE.md", "Routing 路由\n")
        self.write("docs/readme/README.ja.md", "ルーティング\n")
        self.write("Localization/readme/ja.md", "[License](LICENSE)\n")
        self.assertEqual(check_docs.check(self.root), ["ARCHITECTURE.md:1: non-English letter '路'"])

    def test_media_asset_size_budgets(self):
        self.write_bytes("site/assets/icon.png", 40 * 1024)
        self.write_bytes("site/assets/screenshots/en/browser-chooser.webp", 200 * 1024)
        self.write_bytes("docs/screenshots/small.png", 100 * 1024)
        self.assertEqual(check_docs.check(self.root), [])

        self.write_bytes("site/assets/icon.png", 80 * 1024 + 1)
        self.write_bytes("site/assets/screenshots/ja/settings.webp", 250 * 1024 + 1)
        self.write_bytes("site/assets/oversized.png", 300 * 1024 + 1)
        self.write_bytes("docs/screenshots/backdrop.png", 300 * 1024 + 1)
        problems = check_docs.check(self.root)
        self.assertEqual(len(problems), 4)
        self.assertTrue(any("site/assets/icon.png" in p for p in problems))
        self.assertTrue(any("site/assets/screenshots/ja/settings.webp" in p for p in problems))
        self.assertTrue(any("site/assets/oversized.png" in p for p in problems))
        self.assertTrue(any("docs/screenshots/backdrop.png" in p for p in problems))


if __name__ == "__main__":
    unittest.main()
