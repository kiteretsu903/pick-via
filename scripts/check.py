#!/usr/bin/env python3
"""Run checks for staged, unstaged and untracked paths plus commits since main.

Native GUI and receiver checks run separately via scripts/routing-e2e/.
"""

import argparse
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
E2E_FLAG = "PICKVIA_E2E_AUTOMATION"
BUILD_PATHS = {
    "scripts/build-app.sh", "scripts/build-app-intents.sh", "scripts/smoke-test.sh",
    "scripts/package-dmg.sh", "scripts/verify-dmg.sh", "scripts/test-e2e-build-isolation.sh",
}
CLEAN_PATHS = (".build", ".build-e2e", ".build-e2e-unit", "build", "build-e2e", "dist", ".ruff_cache")


def suites(release=False):
    strict = ("--release",) if release else ()
    return {
        "docs": (
            ("python3", "scripts/check_docs.py"),
            ("python3", "scripts/test_check_docs.py"),
            ("python3", "scripts/test_check.py"),
            ("git", "diff", "--check", "HEAD"),
        ),
        "swift": (("swift", "test", "--disable-sandbox"),),
        # The E2E host has no embedded locale resources.
        "swift-e2e": ((
            "swift", "test", "--disable-sandbox", "--scratch-path", ".build-e2e-unit",
            "-Xswiftc", f"-D{E2E_FLAG}", "--skip", "LocalizationTests",
        ),),
        "localization": (
            ("python3", "scripts/l10n.py", "validate", *strict),
            ("python3", "scripts/l10n.py", "generate", "--check", *strict),
            ("python3", "scripts/localize-website.py", "--check"),
            ("python3", "scripts/localize-readmes.py", "--check"),
            ("python3", "scripts/test_localization_validation.py"),
            ("python3", "scripts/test_localize_website.py"),
        ),
        "python-routing": (
            ("python3", "-m", "unittest", "discover", "-s", "scripts/routing-e2e", "-p", "test_*.py"),
        ),
    }


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=ROOT, text=True)


def select(paths, base):
    selected = {"docs"}
    for path in paths:
        if path.startswith(("Sources/", "Tests/", "Support/", "Localization/app/")) or path in (
            "Package.swift", "scripts/generate-icons.swift", "scripts/build-app.sh",
            "scripts/build-app-intents.sh", "scripts/smoke-test.sh",
        ):
            selected.add("swift")
        if "/E2E/" in path or path in (
            "scripts/build-app.sh", "scripts/smoke-test.sh", "scripts/test-e2e-build-isolation.sh",
        ):
            selected.add("swift-e2e")
        if path.startswith(("Localization/", "README.md", "docs/readme/", "site/", "Support/Info.plist",
                            "scripts/l10n.py", "scripts/localize", "scripts/test_localiz")) or (
            path.startswith("Sources/") and path.endswith((".swift", ".strings", ".json"))
        ):
            selected.add("localization")
        if path.startswith("scripts/routing-e2e/"):
            selected.add("python-routing")

    # Include removed flags and deleted files. Search changed files in batches.
    swift = [path for path in paths if path.endswith(".swift")]
    if swift and "swift-e2e" not in selected:
        for scope in (("--untracked",), ("--cached",), ("HEAD", base)):
            result = subprocess.run(
                ["git", "--literal-pathspecs", "grep", "-qF", "-e", E2E_FLAG, *scope, "--", *swift], cwd=ROOT,
            )
            if result.returncode == 0:
                selected.add("swift-e2e")
                break
            if result.returncode != 1:
                result.check_returncode()
    return selected


def clean():
    scripts = ROOT / "scripts"
    targets = [ROOT / name for name in CLEAN_PATHS]
    if not scripts.is_symlink():
        targets.extend(scripts.rglob("__pycache__"))
    for path in targets:
        if path.is_dir():
            shutil.rmtree(path)
            print("Cleaned", path.relative_to(ROOT))


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--all", action="store_true", help="run every suite")
    parser.add_argument("--release", action="store_true", help="run all suites with strict public-release localization checks")
    parser.add_argument("--suite", action="append", choices=suites(), help="run only this suite (repeatable)")
    parser.add_argument("--base", help="compare committed changes against this ref instead of main")
    parser.add_argument("--list", action="store_true", help="list checks without running them")
    parser.add_argument("--clean", action="store_true", help="remove generated build, package, and cache outputs")
    args = parser.parse_args()
    if args.clean:
        if args.all or args.release or args.suite or args.base is not None or args.list:
            parser.error("--clean must be used alone")
        clean()
        return 0

    commands = suites(args.release)
    selected = args.suite or (commands.keys() if args.all or args.release else None)
    if not selected or args.base is not None:
        base = git("merge-base", "HEAD", "--", args.base if args.base is not None else "main").strip()
        status = git("status", "--porcelain=v1", "--no-renames", "-z", "--untracked-files=all")
        paths = {entry[3:] for entry in status.split("\0") if entry}
        paths.update(git("diff", "--no-renames", "--name-only", "-z", base, "HEAD", "--").split("\0")[:-1])
        selected = selected or select(paths, base)
        if paths & BUILD_PATHS:
            print("Run zsh scripts/test-e2e-build-isolation.sh and the changed build or smoke scripts.")
        product = any(path.startswith("Sources/") for path in paths)
    else:
        product = "swift" in selected or "swift-e2e" in selected

    failures = []
    for name, suite in commands.items():
        if name not in selected:
            continue
        for command in suite:
            label = f"[{name}] {' '.join(command)}"
            print(label, flush=True)
            if not args.list and subprocess.run(command, cwd=ROOT).returncode:
                failures.append(label)
    if product:
        print("For substantive product changes, get an independent P0-P3 review per AGENTS.md.")
        print("For UI or delivery changes, verify native behavior with scripts/routing-e2e/.")
    if args.release:
        print("Complete .agents/skills/public-release/SKILL.md including native E2E and package verification.")
    if failures:
        print("FAILED:", *failures, sep="\n  ")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
