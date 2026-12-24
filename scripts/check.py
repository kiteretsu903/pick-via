#!/usr/bin/env python3
"""Run the checks that cover the current change.

Without arguments, suites are chosen from the paths changed relative to HEAD (staged,
unstaged and untracked) plus commits since the merge base with main. Native GUI and
receiver drivers are never run here; their entry points describe themselves with
`python3 scripts/routing-e2e/NAME --help`.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
E2E_FLAG = "PICKVIA_E2E_AUTOMATION"


@dataclass(frozen=True)
class Suite:
    name: str
    commands: tuple[tuple[str, ...], ...]


def suites_for(*, release: bool = False) -> dict[str, Suite]:
    release_flag = ("--release",) if release else ()
    ordered = (
        Suite("docs", (
            ("python3", "scripts/check_docs.py"),
            ("python3", "scripts/test_check_docs.py"),
            ("python3", "scripts/test_check.py"),
            ("git", "diff", "--check", "HEAD"),
        )),
        Suite("swift", (("swift", "test", "--disable-sandbox"),)),
        # The E2E-compiled host has no embedded locale resources, so LocalizationTests
        # run only in the standard suite.
        Suite("swift-e2e", ((
            "swift", "test", "--disable-sandbox", "--scratch-path", ".build-e2e-unit",
            "-Xswiftc", f"-D{E2E_FLAG}", "--skip", "LocalizationTests",
        ),)),
        Suite("localization", (
            ("python3", "scripts/l10n.py", "validate", *release_flag),
            ("python3", "scripts/l10n.py", "generate", "--check", *release_flag),
            ("python3", "scripts/localize-website.py", "--check"),
            ("python3", "scripts/localize-readmes.py", "--check"),
            ("python3", "scripts/test_localization_validation.py"),
            ("python3", "scripts/test_localize_website.py"),
        )),
        Suite("python-routing", (
            ("python3", "-m", "unittest", "discover", "-s", "scripts/routing-e2e", "-p", "test_*.py"),
        )),
    )
    return {suite.name: suite for suite in ordered}


SUITES = suites_for()

LOCALIZED_SURFACES = ("Localization/", "README.md", "docs/readme/", "site/", "Support/Info.plist")
SWIFT_INPUT_PREFIXES = ("Sources/", "Tests/", "Support/", "Localization/app/")
SWIFT_INPUT_FILES = ("Package.swift", "scripts/generate-icons.swift")
BUILD_PATHS = (
    "scripts/build-app.sh", "scripts/build-app-intents.sh",
    "scripts/smoke-test.sh", "scripts/package-dmg.sh", "scripts/verify-dmg.sh",
    "scripts/test-e2e-build-isolation.sh",
)
# Generated build, package, and cache outputs safe to delete; keeps local ignored
# state such as .signing-identity, editor settings, and worktrees untouched.
CLEAN_PATHS = (".build", ".build-e2e", ".build-e2e-unit", "build", "build-e2e", "dist", ".ruff_cache")
REVIEW_PATHS = (
    "Sources/PickViaCore/Routing/", "Sources/PickViaCore/Config/", "Sources/PickViaCore/Models/",
    "Sources/PickViaCore/Launching/",
    "Sources/PickViaRuntime/App/AppDelegate.swift", "Sources/PickViaRuntime/App/AppModel.swift",
    "Sources/PickViaRuntime/App/RoutingPolicySettings.swift", "Sources/PickViaRuntime/App/SettingsIPC.swift",
    "Sources/PickViaRuntime/Chooser/ChooserModels.swift", "Sources/PickViaRuntime/Chooser/ChooserPanelController.swift",
    "Sources/PickViaRuntime/Services/",
    "Sources/PickVia/App/PickViaMain.swift", "Sources/PickVia/Services/",
    "Sources/PickViaSettingsUI/SettingsHelperRunner.swift",
)
NATIVE_PATHS = (
    "Sources/PickVia/", "Sources/PickViaRuntime/", "Sources/PickViaSettingsUI/", "Sources/PickViaSettings/",
    "Sources/PickViaCore/Launching/", "Sources/PickViaCore/Discovery/",
)


def git(*args: str, root: Path = ROOT, check: bool = True) -> list[str]:
    result = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True)
    if result.returncode != 0:
        if check:
            detail = result.stderr.strip() or f"git {' '.join(args)} failed"
            raise SystemExit(detail)
        return []
    return [line for line in result.stdout.splitlines() if line]


def resolve_merge_base(base: str | None, root: Path = ROOT) -> str:
    ref = base or "main"
    result = subprocess.run(["git", "merge-base", "HEAD", ref], cwd=root, capture_output=True, text=True)
    if result.returncode != 0 or not result.stdout.strip():
        detail = result.stderr.strip() or "git merge-base failed"
        raise SystemExit(f"Could not resolve comparison base {ref!r}: {detail}")
    return result.stdout.strip()


def uncommitted_paths(root: Path = ROOT) -> set[str]:
    return (
        set(git("diff", "--cached", "--no-renames", "--name-only", root=root))
        | set(git("diff", "--no-renames", "--name-only", root=root))
        | set(git("ls-files", "--others", "--exclude-standard", root=root))
    )


def changed_paths(base: str | None, root: Path = ROOT) -> tuple[set[str], tuple[str, ...]]:
    paths = uncommitted_paths(root=root)
    merge_base = resolve_merge_base(base, root=root)
    paths |= set(git("diff", "--no-renames", "--name-only", merge_base, "HEAD", root=root))
    refs = ("HEAD",) if merge_base == git("rev-parse", "HEAD", root=root)[0] else ("HEAD", merge_base)
    return paths, refs


def uses_e2e_flag(path: str, refs: tuple[str, ...] = ("HEAD",), root: Path = ROOT) -> bool:
    if Path(path).suffix != ".swift":
        return False
    file = root / path
    if file.is_file() and E2E_FLAG in file.read_text(errors="ignore"):
        return True
    for ref in refs:
        result = subprocess.run(["git", "show", f"{ref}:{path}"], cwd=root, capture_output=True, text=True)
        if result.returncode == 0 and E2E_FLAG in result.stdout:
            return True
    return False


def select(paths: set[str], refs: tuple[str, ...] = ("HEAD",), root: Path = ROOT) -> list[str]:
    selected = {"docs"}
    for path in paths:
        if path.startswith(SWIFT_INPUT_PREFIXES) or path in SWIFT_INPUT_FILES:
            selected.add("swift")
        if "/E2E/" in path or uses_e2e_flag(path, refs=refs, root=root):
            selected.add("swift-e2e")
        if path.startswith(LOCALIZED_SURFACES) or "locali" in path or path == "scripts/l10n.py" or path.endswith("readmes.py") or (
            path.startswith("Sources/") and path.endswith((".swift", ".strings", ".json"))
        ):
            selected.add("localization")
        if path.startswith("scripts/routing-e2e/"):
            selected.add("python-routing")
        if path in ("scripts/build-app.sh", "scripts/smoke-test.sh", "scripts/test-e2e-build-isolation.sh"):
            selected.add("swift-e2e")
        if path in ("scripts/build-app.sh", "scripts/build-app-intents.sh", "scripts/smoke-test.sh"):
            selected.add("swift")
    return [name for name in SUITES if name in selected]


def advisories(
    paths: set[str],
    *,
    uncommitted: set[str] | None = None,
    committed: set[str] | None = None,
    base: str | None = None,
    release: bool = False,
) -> list[str]:
    notes = []
    uncommitted_review = any(path.startswith(REVIEW_PATHS) for path in (paths if uncommitted is None else uncommitted))
    committed_review = any(path.startswith(REVIEW_PATHS) for path in (committed or ()))
    if committed_review and uncommitted_review:
        notes.append(
            f"Routing, persistence or process-ownership code changed: get an independent gpt-6.3-astra (xhigh) review "
            f"of committed changes since {base or 'main'} and uncommitted changes."
        )
    elif committed_review:
        notes.append(
            f"Routing, persistence or process-ownership code changed: get an independent gpt-6.3-astra (xhigh) review "
            f"of committed changes since {base or 'main'}."
        )
    elif uncommitted_review:
        notes.append(
            "Routing, persistence or process-ownership code changed: get an independent gpt-6.3-astra (xhigh) review "
            "of uncommitted changes."
        )
    if any(path.startswith(NATIVE_PATHS) for path in paths):
        notes.append(
            "UI or delivery code changed: unit suites do not observe native windows or receivers; "
            "the scripts/routing-e2e drivers do (each run in a fresh disposable fixture root)."
        )
    if any(path in BUILD_PATHS for path in paths):
        notes.append(
            "App build, packaging or E2E build-isolation script changed: run "
            "zsh scripts/test-e2e-build-isolation.sh (and the changed build/smoke script)."
        )
    if release:
        notes.append(
            "Public release mode: also complete .agents/skills/public-release/SKILL.md "
            "(native E2E drivers including core_settings.py, plus python3 scripts/release-local.py package "
            "and verify-published)."
        )
    return notes


def run(names: list[str], active_suites: dict[str, Suite] = SUITES) -> int:
    failures = []
    for name in names:
        for command in active_suites[name].commands:
            print(f"\n==> [{name}] {' '.join(command)}", flush=True)
            started = time.monotonic()
            code = subprocess.run(command, cwd=ROOT).returncode
            print(f"<== [{name}] exit {code} in {time.monotonic() - started:.1f}s", flush=True)
            if code:
                failures.append(f"[{name}] {' '.join(command)}")
    print("\nFAILED:\n  " + "\n  ".join(failures) if failures else "\nAll selected checks passed.")
    return 1 if failures else 0


def explicit_advisory_paths(base: str | None, root: Path = ROOT) -> tuple[set[str], set[str], set[str], str | None]:
    uncommitted = uncommitted_paths(root=root)
    if base is not None:
        paths, refs = changed_paths(base, root=root)
        committed = set(git("diff", "--no-renames", "--name-only", refs[1], "HEAD", root=root)) if len(refs) > 1 else set()
        return paths, uncommitted, committed, base
    for ref in ("main", "origin/main"):
        result = subprocess.run(["git", "merge-base", "HEAD", ref], cwd=root, capture_output=True, text=True)
        if result.returncode == 0 and result.stdout.strip():
            merge_base = result.stdout.strip()
            committed = set(git("diff", "--no-renames", "--name-only", merge_base, "HEAD", root=root))
            return uncommitted | committed, uncommitted, committed, ref
    return uncommitted, uncommitted, set(), None


def clean(root: Path = ROOT) -> list[Path]:
    removed: list[Path] = []
    for rel in CLEAN_PATHS:
        target = root / rel
        if target.is_dir() and not target.is_symlink():
            shutil.rmtree(target)
            removed.append(target)
        elif target.exists() or target.is_symlink():
            target.unlink()
            removed.append(target)
    scripts_dir = root / "scripts"
    if scripts_dir.is_dir():
        for pycache in sorted(scripts_dir.rglob("__pycache__")):
            if pycache.is_dir():
                shutil.rmtree(pycache)
                removed.append(pycache)
    return removed


def main(argv: list[str] | None = None, root: Path = ROOT) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--all", action="store_true", help="run every suite")
    parser.add_argument("--release", action="store_true", help="run all suites with strict public-release localization checks")
    parser.add_argument("--suite", action="append", choices=SUITES, help="run only this suite (repeatable)")
    parser.add_argument("--base", help="compare committed changes against this ref instead of main")
    parser.add_argument("--list", action="store_true", help="print the selected suites without running them")
    parser.add_argument("--clean", action="store_true", help="remove generated build, package, and cache outputs (keeps .signing-identity)")
    args = parser.parse_args(argv)

    if args.clean:
        if args.all or args.release or args.suite or args.base or args.list:
            parser.error("--clean cannot be combined with check selection flags (--all, --release, --suite, --base, --list)")
        removed = clean(root=root)
        if removed:
            print("Cleaned: " + ", ".join(path.relative_to(root).as_posix() for path in removed))
        else:
            print("Nothing to clean.")
        return 0

    active_suites = suites_for(release=args.release)
    if args.all or args.release or args.suite:
        paths, uncommitted, committed, advisory_base = explicit_advisory_paths(args.base, root=root)
        names = args.suite or list(active_suites)
    else:
        paths, refs = changed_paths(args.base, root=root)
        uncommitted = uncommitted_paths(root=root)
        committed = set(git("diff", "--no-renames", "--name-only", refs[1], "HEAD", root=root)) if len(refs) > 1 else set()
        advisory_base = args.base
        names = select(paths, refs=refs, root=root)
    for name in names:
        print(f"{name}: " + " && ".join(" ".join(command) for command in active_suites[name].commands))
    notes = advisories(paths, uncommitted=uncommitted, committed=committed, base=advisory_base, release=args.release)
    for note in notes:
        print(f"note: {note}")
    if args.list:
        return 0
    code = run(names, active_suites)
    for note in notes:
        print(f"note: {note}")
    return code


if __name__ == "__main__":
    sys.exit(main())
