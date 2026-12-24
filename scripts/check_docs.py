#!/usr/bin/env python3
"""Check tracked Markdown, technical-doc language, and media asset size budgets."""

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
ENGLISH_ONLY = ("AGENTS.md", "ARCHITECTURE.md")
# README sources are templates: localize-readmes.py writes them to README.md and
# docs/readme/, where their links are checked.
TEMPLATES = ("Localization/readme/",)

ICON_MAX_BYTES = 80 * 1024
SCREENSHOT_WEBP_MAX_BYTES = 250 * 1024
STRAY_PNG_MAX_BYTES = 300 * 1024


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


def media_asset_budgets(root: Path) -> list[str]:
    problems = []
    icon = root / "site/assets/icon.png"
    if icon.is_file():
        size = icon.stat().st_size
        if size > ICON_MAX_BYTES:
            problems.append(f"site/assets/icon.png: {size} bytes exceeds {ICON_MAX_BYTES} byte budget (80 KB)")

    screenshots_root = root / "site/assets/screenshots"
    if screenshots_root.is_dir():
        for path in sorted(screenshots_root.rglob("*.webp")):
            if not path.is_file():
                continue
            size = path.stat().st_size
            if size > SCREENSHOT_WEBP_MAX_BYTES:
                rel = path.relative_to(root).as_posix()
                problems.append(f"{rel}: {size} bytes exceeds {SCREENSHOT_WEBP_MAX_BYTES} byte budget (250 KB)")

    for directory in (root / "site/assets", root / "docs/screenshots"):
        if not directory.is_dir():
            continue
        for path in sorted(directory.rglob("*")):
            if not path.is_file() or path.suffix.lower() != ".png" or path == icon:
                continue
            size = path.stat().st_size
            if size > STRAY_PNG_MAX_BYTES:
                rel = path.relative_to(root).as_posix()
                problems.append(f"{rel}: {size} bytes exceeds {STRAY_PNG_MAX_BYTES} byte PNG budget (300 KB)")
    return problems


def check(root: Path) -> list[str]:
    files = tracked_markdown(root)
    problems = broken_links(root, files)
    problems += non_english(root, files)
    problems += media_asset_budgets(root)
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
