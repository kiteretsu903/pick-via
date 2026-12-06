#!/usr/bin/env python3
"""Check tracked Markdown: local links resolve, wiki and archive pages are cataloged,
and technical docs are written in English."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
import unicodedata
from pathlib import Path
from urllib.parse import unquote

LINK = re.compile(r"(?<!!)\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)|!\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?\s*\)")
HTML_IMG_SRC = re.compile(r"""<img\b[^>]*?\bsrc\s*=\s*(?:"([^"\n]+)"|'([^'\n]+)')""", re.IGNORECASE)
REFERENCE = re.compile(r"^\s{0,3}\[[^\]]+\]:\s*<?(\S+?)>?(?:\s+.*)?$", re.MULTILINE)
FENCE = re.compile(r"^(```|~~~).*?^\1", re.MULTILINE | re.DOTALL)
CODE_SPAN = re.compile(r"`[^`\n]*`")
EXTERNAL = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")

# Technical documentation stays in English; product translations live elsewhere.
ENGLISH_ONLY = ("AGENTS.md", "ARCHITECTURE.md", "docs/wiki/", "docs/sources/", "archive/index.md")
# README sources are templates: localize-readmes.py writes them to README.md and
# docs/readme/, where their links are checked.
TEMPLATES = ("Localization/readme/",)


def tracked_markdown(root: Path) -> list[Path]:
    output = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "*.md"],
        cwd=root, check=True, capture_output=True,
    ).stdout.decode()
    names = (name for name in output.split("\0") if name and not name.startswith(TEMPLATES))
    return sorted({root / name for name in names if (root / name).is_file()})


def link_targets(text: str) -> list[str]:
    text = CODE_SPAN.sub("", FENCE.sub("", text))
    targets = [a or b for a, b in LINK.findall(text)]
    targets += [a or b for a, b in HTML_IMG_SRC.findall(text)]
    targets += REFERENCE.findall(text)
    return targets


def broken_links(root: Path, files: list[Path]) -> list[str]:
    problems = []
    for path in files:
        for target in link_targets(path.read_text(encoding="utf-8")):
            if EXTERNAL.match(target) or target.startswith("#"):
                continue
            relative = unquote(target.split("#", 1)[0])
            if not relative:
                continue
            resolved = (root / relative.lstrip("/")) if relative.startswith("/") else (path.parent / relative)
            if not resolved.exists():
                problems.append(f"{path.relative_to(root)}: broken link {target}")
    return problems


def linked_files(root: Path, page: Path) -> set[Path]:
    result = set()
    for target in link_targets(page.read_text(encoding="utf-8")):
        if EXTERNAL.match(target) or target.startswith("#"):
            continue
        result.add((page.parent / unquote(target.split("#", 1)[0])).resolve())
    return result


def uncataloged(root: Path, catalog: Path, directory: Path, pattern: str) -> list[str]:
    if not catalog.exists():
        return []
    listed = linked_files(root, catalog)
    problems = []
    for path in sorted(directory.rglob(pattern)):
        if path.is_file() and path != catalog and path.resolve() not in listed:
            problems.append(f"{path.relative_to(root)}: not linked from {catalog.relative_to(root)}")
    return problems


def non_english(root: Path, files: list[Path]) -> list[str]:
    problems = []
    for path in files:
        name = path.relative_to(root).as_posix()
        if not any(name == prefix or name.startswith(prefix) for prefix in ENGLISH_ONLY):
            continue
        for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            for character in line:
                if not unicodedata.category(character).startswith("L"):
                    continue
                if not unicodedata.name(character, "").startswith("LATIN"):
                    problems.append(f"{name}:{number}: non-English letter {character!r}")
                    break
    return problems


def check(root: Path) -> list[str]:
    files = tracked_markdown(root)
    problems = broken_links(root, files)
    problems += uncataloged(root, root / "docs/wiki/index.md", root / "docs/wiki", "*.md")
    problems += uncataloged(root, root / "archive/index.md", root / "archive", "*")
    problems += non_english(root, files)
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = parser.parse_args()
    problems = check(args.root.resolve())
    for problem in problems:
        print(problem, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
