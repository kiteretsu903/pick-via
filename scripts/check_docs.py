#!/usr/bin/env python3
"""Check Markdown links, technical-doc language, and media size budgets."""

import argparse
import re
import subprocess
import sys
import unicodedata
from pathlib import Path
from urllib.parse import unquote

LINK = re.compile(r'\[[^\]\n]*\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)')
HTML_IMG_SRC = re.compile(r"""<img\b[^>]*?\bsrc\s*=\s*(?:"([^"\n]+)"|'([^'\n]+)')""", re.IGNORECASE)
REFERENCE = re.compile(r"^\s{0,3}\[[^\]]+\]:\s*<?(\S+?)>?(?:\s+.*)?$", re.MULTILINE)
FENCE = re.compile(r"^(```|~~~).*?^\1", re.MULTILINE | re.DOTALL)
CODE_SPAN = re.compile(r"`[^`\n]*`")
EXTERNAL = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")


def check(root):
    problems = []
    # Check README links in the generated files, where relative paths resolve.
    files = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--",
         "*.md", ":(exclude)Localization/readme/**"], cwd=root, text=True,
    )
    for name in files.split("\0"):
        path = root / name
        if not path.is_file():
            continue
        text = path.read_text(encoding="utf-8")
        if name in ("AGENTS.md", "ARCHITECTURE.md"):
            for number, line in enumerate(text.splitlines(), 1):
                for char in line:
                    if char.isalpha() and not unicodedata.name(char, "").startswith("LATIN"):
                        problems.append(f"{name}:{number}: non-English letter {char!r}")
                        break

        text = CODE_SPAN.sub("", FENCE.sub("", text))
        targets = LINK.findall(text) + REFERENCE.findall(text)
        targets.extend(a or b for a, b in HTML_IMG_SRC.findall(text))
        for target in targets:
            if EXTERNAL.match(target) or target.startswith("#"):
                continue
            relative = unquote(target.split("#", 1)[0])
            resolved = root / relative.lstrip("/") if relative.startswith("/") else path.parent / relative
            if not resolved.exists():
                problems.append(f"{name}: broken link {target}")

    for directory in ("site/assets", "docs/screenshots"):
        for path in sorted((root / directory).rglob("*")):
            if not path.is_file():
                continue
            name = path.relative_to(root).as_posix()
            if name == "site/assets/icon.png":
                limit = 80
            elif name.startswith("site/assets/screenshots/") and path.suffix.lower() == ".webp":
                limit = 250
            elif path.suffix.lower() == ".png":
                limit = 300
            else:
                continue
            size = path.stat().st_size
            if size > limit * 1024:
                problems.append(f"{name}: {size} bytes exceeds {limit} KB budget")
    return problems


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    problems = check(parser.parse_args().root.resolve())
    for problem in problems:
        print(problem, file=sys.stderr)
    raise SystemExit(bool(problems))
