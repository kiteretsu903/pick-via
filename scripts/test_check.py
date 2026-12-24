import importlib.util
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SPEC = importlib.util.spec_from_file_location("check", Path(__file__).with_name("check.py"))
check = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = check
SPEC.loader.exec_module(check)


class SelectionTests(unittest.TestCase):
    def test_docs_always_run(self):
        self.assertEqual(check.select(set()), ["docs"])
        self.assertEqual(check.select({"docs/releases/v1.4.md"}), ["docs"])

    def test_core_swift_change_runs_swift_and_localization(self):
        self.assertEqual(check.select({"Sources/PickViaCore/Routing/WebmailCompose.swift"}),
                         ["docs", "swift", "localization"])

    def test_non_source_swift_test_inputs_select_swift(self):
        self.assertEqual(check.select({"Support/Info.plist"}), ["docs", "swift", "localization"])
        self.assertEqual(check.select({"Support/Icons/PickViaMenuBarTemplate.png"}), ["docs", "swift"])
        self.assertEqual(check.select({"scripts/generate-icons.swift"}), ["docs", "swift"])
        self.assertEqual(check.select({"Localization/app/en.json"}), ["docs", "swift", "localization"])

    def test_e2e_sources_add_the_e2e_compiled_suite(self):
        self.assertIn("swift-e2e", check.select({"Sources/PickViaRuntime/E2E/E2EControl.swift"}))
        self.assertIn("swift-e2e", check.select({"Sources/PickViaSettingsUI/E2E/E2ECoreSettings.swift"}))

    def test_product_text_runs_localization_only(self):
        self.assertEqual(check.select({"README.md"}), ["docs", "localization"])
        self.assertEqual(check.select({"Localization/readme/de.md"}), ["docs", "localization"])

    def test_driver_changes_run_their_python_suites(self):
        self.assertEqual(check.select({"scripts/routing-e2e/fixture.py"}), ["docs", "python-routing"])

    def test_review_advisory_follows_routing_and_persistence_paths(self):
        self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories({"Sources/PickViaCore/Config/ConfigStore.swift"})))
        self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories({"Sources/PickViaRuntime/App/AppModel.swift"})))
        self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories({"Sources/PickViaRuntime/App/RoutingPolicySettings.swift"})))
        self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories({"Sources/PickViaRuntime/App/SettingsIPC.swift"})))
        self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories({"Sources/PickViaSettingsUI/SettingsHelperRunner.swift"})))
        self.assertFalse(any("gpt-6.3-astra" in note for note in check.advisories({"Sources/PickViaSettingsUI/Views/AboutView.swift"})))
        committed_only = check.advisories(
            {"Sources/PickViaCore/Routing/Example.swift"},
            uncommitted=set(),
            committed={"Sources/PickViaCore/Routing/Example.swift"},
            base="main",
        )
        self.assertEqual(
            committed_only,
            ["Routing, persistence or process-ownership code changed: get an independent gpt-6.3-astra (xhigh) review of committed changes since main."],
        )
        both = check.advisories(
            {"Sources/PickViaCore/Routing/A.swift", "Sources/PickViaCore/Config/B.swift"},
            uncommitted={"Sources/PickViaCore/Config/B.swift"},
            committed={"Sources/PickViaCore/Routing/A.swift"},
            base="develop",
        )
        self.assertEqual(
            both,
            ["Routing, persistence or process-ownership code changed: get an independent gpt-6.3-astra (xhigh) review of committed changes since develop and uncommitted changes."],
        )

    def test_unresolved_comparison_base_fails_and_deleted_e2e_file_selects_swift_e2e(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = lambda *args: subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)
            git("init", "-q", "-b", "topic")
            git("config", "user.name", "test")
            git("config", "user.email", "test@example.invalid")
            target = repo / "Sources/PickViaCore/Launching/E2EFirefoxProfileReceiver.swift"
            target.parent.mkdir(parents=True)
            target.write_text(f"#if {check.E2E_FLAG}\n#endif\n")
            git("add", "-A")
            git("commit", "-qm", "init")
            with self.assertRaises(SystemExit):
                check.changed_paths(None, root=repo)
            with self.assertRaises(SystemExit):
                check.changed_paths("missing-ref", root=repo)

            git("branch", "main")
            target.unlink()
            git("commit", "-am", "remove e2e receiver")
            # Commit a second change on topic while main stays at initial commit, and verify deleted E2E file.
            paths, refs = check.changed_paths("main", root=repo)
            self.assertEqual(paths, {"Sources/PickViaCore/Launching/E2EFirefoxProfileReceiver.swift"})
            self.assertIn("swift-e2e", check.select(paths, refs=refs, root=repo))

    def test_renamed_file_retains_source_path_and_build_scripts_select_and_advise(self):
        self.assertIn("swift", check.select({"scripts/build-app.sh"}))
        self.assertIn("swift-e2e", check.select({"scripts/build-app.sh"}))
        self.assertIn("swift", check.select({"scripts/smoke-test.sh"}))
        self.assertIn("swift-e2e", check.select({"scripts/smoke-test.sh"}))
        self.assertIn("swift-e2e", check.select({"scripts/test-e2e-build-isolation.sh"}))
        self.assertTrue(any("test-e2e-build-isolation.sh" in note for note in check.advisories({"scripts/build-app.sh"})))
        self.assertEqual(check.select({"scripts/l10n.py"}), ["docs", "localization"])
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = lambda *args: subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)
            git("init", "-q", "-b", "main")
            git("config", "user.name", "test")
            git("config", "user.email", "test@example.invalid")
            src = repo / "Sources/PickViaCore/Routing/Thing.swift"
            dst = repo / "docs/Thing.swift.txt"
            src.parent.mkdir(parents=True)
            dst.parent.mkdir(parents=True)
            src.write_text("// identical content so git detects rename\n" * 5)
            git("add", "-A")
            git("commit", "-qm", "init")
            git("mv", "Sources/PickViaCore/Routing/Thing.swift", "docs/Thing.swift.txt")
            paths, refs = check.changed_paths("main", root=repo)
            self.assertIn("Sources/PickViaCore/Routing/Thing.swift", paths)
            self.assertIn("swift", check.select(paths, refs=refs, root=repo))
            self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories(paths)))

    def test_generated_locale_registry_selects_localization(self):
        self.assertEqual(check.select({"Sources/PickViaCore/Resources/locales.json"}), ["docs", "swift", "localization"])

    def test_explicit_suites_run_without_local_main_branch(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = lambda *args: subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)
            git("init", "-q", "-b", "feature")
            git("config", "user.name", "test")
            git("config", "user.email", "test@example.invalid")
            (repo / "AGENTS.md").write_text("# Test\n")
            git("add", "-A")
            git("commit", "-qm", "init")
            self.assertEqual(check.main(["--suite", "docs", "--list"], root=repo), 0)
            self.assertEqual(check.main(["--all", "--list"], root=repo), 0)
            git("update-ref", "refs/remotes/origin/main", "HEAD")
            routed = repo / "Sources/PickViaCore/Routing/Example.swift"
            routed.parent.mkdir(parents=True)
            routed.write_text("// change\n")
            git("add", "-A")
            git("commit", "-qm", "routing")
            paths, uncommitted, committed, advisory_base = check.explicit_advisory_paths(None, root=repo)
            self.assertEqual(advisory_base, "origin/main")
            self.assertIn("Sources/PickViaCore/Routing/Example.swift", committed)
            self.assertEqual(
                check.advisories(paths, uncommitted=uncommitted, committed=committed, base=advisory_base),
                ["Routing, persistence or process-ownership code changed: get an independent gpt-6.3-astra (xhigh) review of committed changes since origin/main."],
            )
            with self.assertRaises(SystemExit):
                check.main(["--suite", "docs", "--base", "missing-ref", "--list"], root=repo)

    def test_staged_changes_reverted_in_working_tree_still_select_and_advise(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = lambda *args: subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)
            git("init", "-q", "-b", "main")
            git("config", "user.name", "test")
            git("config", "user.email", "test@example.invalid")
            routed = repo / "Sources/PickViaCore/Routing/RoutingCoordinator.swift"
            routed.parent.mkdir(parents=True)
            routed.write_text("// initial\n")
            git("add", "-A")
            git("commit", "-qm", "init")
            routed.write_text("// staged edit\n")
            git("add", "Sources/PickViaCore/Routing/RoutingCoordinator.swift")
            routed.write_text("// initial\n")
            paths, refs = check.changed_paths("main", root=repo)
            self.assertIn("Sources/PickViaCore/Routing/RoutingCoordinator.swift", paths)
            self.assertIn("swift", check.select(paths, refs=refs, root=repo))
            self.assertTrue(any("gpt-6.3-astra" in note for note in check.advisories(paths)))

    def test_release_mode_enables_all_suites_and_strict_localization_flags(self):
        dev_cmds = check.suites_for(release=False)["localization"].commands
        self.assertNotIn("--release", dev_cmds[0])
        self.assertNotIn("--release", dev_cmds[1])
        rel_cmds = check.suites_for(release=True)["localization"].commands
        self.assertEqual(rel_cmds[0], ("python3", "scripts/l10n.py", "validate", "--release"))
        self.assertEqual(rel_cmds[1], ("python3", "scripts/l10n.py", "generate", "--check", "--release"))

        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            git = lambda *args: subprocess.run(["git", *args], cwd=repo, check=True, capture_output=True)
            git("init", "-q", "-b", "main")
            git("config", "user.name", "test")
            git("config", "user.email", "test@example.invalid")
            (repo / "AGENTS.md").write_text("# Test\n")
            git("add", "-A")
            git("commit", "-qm", "init")
            self.assertEqual(check.main(["--release", "--list"], root=repo), 0)
            self.assertEqual(check.main(["--suite", "localization", "--release", "--list"], root=repo), 0)
            release_notes = check.advisories(set(), release=True)
            self.assertTrue(any("public-release" in note for note in release_notes))
            self.assertTrue(any("scripts/release-local.py" in note for note in release_notes))

    def test_clean_removes_generated_outputs_and_preserves_signing_identity(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            for rel in check.CLEAN_PATHS:
                (repo / rel).mkdir(parents=True)
                (repo / rel / "artifact").write_text("generated\n")
            pycache = repo / "scripts/routing-e2e/__pycache__"
            pycache.mkdir(parents=True)
            (pycache / "mod.pyc").write_bytes(b"\0")
            signing = repo / ".signing-identity"
            signing.write_text("ABC123\n")

            self.assertEqual(check.main(["--clean"], root=repo), 0)
            for rel in check.CLEAN_PATHS:
                self.assertFalse((repo / rel).exists(), f"Expected {rel} to be removed")
            self.assertFalse(pycache.exists())
            self.assertTrue(signing.is_file())
            self.assertEqual(signing.read_text(), "ABC123\n")

    def test_clean_rejects_conflicting_check_flags_without_deleting(self):
        with tempfile.TemporaryDirectory() as tmp:
            repo = Path(tmp)
            build_dir = repo / ".build"
            build_dir.mkdir()
            for argv in (["--clean", "--release"], ["--clean", "--list"], ["--clean", "--all"], ["--clean", "--suite", "docs"]):
                with self.subTest(argv=argv), self.assertRaises(SystemExit) as ctx:
                    check.main(argv, root=repo)
                self.assertEqual(ctx.exception.code, 2)
                self.assertTrue(build_dir.is_dir())


if __name__ == "__main__":
    unittest.main()
