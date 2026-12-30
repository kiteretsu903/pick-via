import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


class CheckTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / "scripts").mkdir()
        shutil.copyfile(Path(__file__).with_name("check.py"), self.root / "scripts/check.py")

    def cli(self, *args, check=True):
        return subprocess.run([sys.executable, "scripts/check.py", *args], cwd=self.root,
                              stdout=subprocess.PIPE, stderr=None if check else subprocess.PIPE, text=True, check=check)

    def test_deleted_e2e_source_staged_edit_and_untracked_driver_select_suites(self):
        def git(*args):
            subprocess.run(["git", "-c", "user.email=test@example.invalid", "-c", "user.name=test", *args],
                           cwd=self.root, check=True)

        git("init", "-q", "-b", "main")
        source = self.root / "Sources/Receiver.swift"
        source.parent.mkdir()
        source.write_text("#if PICKVIA_E2E_AUTOMATION\n#endif\n")
        git("add", ".")
        git("commit", "-qm", "base")
        self.assertNotIn("[swift]", self.cli("--list").stdout)
        source.write_text("// staged\n")
        git("add", ".")
        git("restore", "--source=HEAD", "--worktree", "Sources/Receiver.swift")
        self.assertIn("[swift]", self.cli("--list").stdout)

        git("checkout", "-qb", "topic")
        source.unlink()
        git("commit", "-qam", "remove receiver")
        driver = self.root / "scripts/routing-e2e/run.py"
        driver.parent.mkdir()
        driver.touch()
        output = self.cli("--list").stdout
        for suite in ("docs", "swift", "swift-e2e", "localization", "python-routing"):
            self.assertIn(f"[{suite}]", output)
        self.assertNotEqual(self.cli("--list", "--base", "missing", check=False).returncode, 0)

    def test_release_enforces_strict_catalog_and_resource_checks_without_local_main(self):
        output = self.cli("--release", "--list").stdout
        self.assertIn("l10n.py validate --release", output)
        self.assertIn("l10n.py generate --check --release", output)

    def test_clean_only_removes_generated_outputs_and_requires_standalone_flag(self):
        build = self.root / "build"
        build.mkdir()
        identity = self.root / ".signing-identity"
        identity.write_text("ABC123")
        self.assertNotEqual(self.cli("--clean", "--list", check=False).returncode, 0)
        self.assertTrue(build.is_dir())
        self.cli("--clean")
        self.assertFalse(build.exists())
        self.assertEqual(identity.read_text(), "ABC123")


if __name__ == "__main__":
    unittest.main()
