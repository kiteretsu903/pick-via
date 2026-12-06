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
        self.write("AGENTS.md", "See [wiki](docs/wiki/index.md).\n")
        self.write("docs/wiki/index.md", "- [Routing](routing.md)\n")
        self.write("docs/wiki/routing.md", "Routing. [Code](../../Sources/A.swift)\n")
        self.write("Sources/A.swift", "")

    def tearDown(self):
        self.directory.cleanup()

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def test_consistent_docs_pass(self):
        self.assertEqual(check_docs.check(self.root), [])

    def test_repository_without_wiki_passes(self):
        for name in ("docs/wiki/index.md", "docs/wiki/routing.md"):
            (self.root / name).unlink()
        self.write("AGENTS.md", "Run checks.\n")
        self.assertEqual(check_docs.check(self.root), [])

    def test_broken_local_link_fails(self):
        self.write("docs/wiki/routing.md", "[Gone](missing.md#part)\n")
        self.assertEqual(check_docs.check(self.root), ["docs/wiki/routing.md: broken link missing.md#part"])

    def test_broken_html_image_src_fails_and_existing_passes(self):
        self.write("docs/screenshots/ok.png", "")
        self.write("README.md", '<img src="docs/screenshots/ok.png"><img src="missing.png">\n')
        self.assertEqual(check_docs.check(self.root), ["README.md: broken link missing.png"])

    def test_links_inside_code_and_external_links_are_ignored(self):
        self.write("docs/wiki/routing.md", "`[x](nope.md)`\n```\n[y](nope.md)\n```\n[w](https://example.com) [a](#top)\n")
        self.assertEqual(check_docs.check(self.root), [])

    def test_wiki_page_missing_from_index_fails(self):
        self.write("docs/wiki/orphan.md", "Orphan.\n")
        self.assertEqual(check_docs.check(self.root), ["docs/wiki/orphan.md: not linked from docs/wiki/index.md"])

    def test_archived_file_missing_from_catalog_fails(self):
        self.write("archive/index.md", "- [Plan](plans/a.md)\n")
        self.write("archive/plans/a.md", "Plan.\n")
        self.write("archive/tests/b.py.txt", "")
        self.assertEqual(check_docs.check(self.root), ["archive/tests/b.py.txt: not linked from archive/index.md"])

    def test_non_english_technical_doc_fails_but_product_translation_passes(self):
        self.write("docs/wiki/routing.md", "Routing 路由\n")
        self.write("docs/readme/README.ja.md", "ルーティング\n")
        self.write("Localization/readme/ja.md", "[License](LICENSE)\n")
        self.assertEqual(check_docs.check(self.root), ["docs/wiki/routing.md:1: non-English letter '路'"])


if __name__ == "__main__":
    unittest.main()
