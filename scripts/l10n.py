#!/usr/bin/env python3
"""Unified CLI for PickVia app localization inventory, generation, embedding, and validation."""
from __future__ import annotations

import argparse
from collections import Counter
import html
from importlib import import_module
import json
from pathlib import Path
import plistlib
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')
PLACEHOLDER = re.compile(r"\{[0-9]+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}")
BANNED_TOKENS = (
    "выборщик", "チューザー", "Dateiauswähler", "PickViaSettings", "Developer ID signed", "Signed & notarized",
)


def validate_copy(label, text, *, allow_technical=False):
    decoded = html.unescape(text)
    if "·" in decoded:
        raise ValueError(f"{label}: forbidden middle dot character")
    if not allow_technical:
        lowered = decoded.casefold()
        for token in BANNED_TOKENS:
            if token.casefold() in lowered:
                raise ValueError(f"{label}: forbidden token {token!r}")


def validate_translation(code, key, value):
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"{code}:{key}: empty or non-string translation")
    if any(0xD800 <= ord(c) <= 0xDFFF or (ord(c) < 32 and c not in "\n\t") or c in "\ufffd\ufffe\uffff" for c in value):
        raise ValueError(f"{code}:{key}: invalid Unicode")


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key: {key}")
        result[key] = value
    return result


def read_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_object)


def decode_literal(raw: str) -> str | None:
    if r"\(" in raw:
        return None
    return json.loads('"' + raw + '"')


def first_argument(source: str, start: int) -> str:
    depth = 0
    quoted = False
    escaped = False
    for offset in range(start, len(source)):
        character = source[offset]
        if quoted:
            if escaped:
                escaped = False
            elif character == "\\":
                escaped = True
            elif character == '"':
                quoted = False
        elif character == '"':
            quoted = True
        elif character == "(":
            depth += 1
        elif character == ")":
            if depth == 0:
                return source[start:offset]
            depth -= 1
        elif character == "," and depth == 0:
            return source[start:offset]
    raise ValueError("Unterminated localization call")


def required_literal_keys(root: Path = ROOT) -> set[str]:
    keys: set[str] = set()
    for path in (root / "Sources").rglob("*.swift"):
        if "E2E" in path.parts or "Resources" in path.parts:
            continue
        source = path.read_text(encoding="utf-8")
        for call in re.finditer(r"(?:L10n\.tr|NSLocalizedString)\(", source):
            for raw in STRING.findall(first_argument(source, call.end())):
                value = decode_literal(raw)
                if value is not None:
                    keys.add(value)
        if path.name == "PickViaIntents.swift":
            patterns = [
                r'LocalizedStringResource\s*=\s*"((?:[^"\\]|\\.)*)"',
                r'IntentDescription\("((?:[^"\\]|\\.)*)"',
                r'@Parameter\(title:\s*"((?:[^"\\]|\\.)*)"',
                r'TypeDisplayRepresentation\s*=\s*"((?:[^"\\]|\\.)*)"',
            ]
            for pattern in patterns:
                keys.update(
                    value
                    for raw in re.findall(pattern, source)
                    if (value := decode_literal(raw)) is not None
                )
            for raw in re.findall(r'Summary\("((?:[^"\\]|\\.)*)"', source):
                keys.add(re.sub(r"\\\(\\\.\$([A-Za-z_][A-Za-z_0-9]*)\)", r"${\1}", raw))
    return keys


def quoted(value: str) -> str:
    return json.dumps(value, ensure_ascii=False)


def generate(*, check: bool = False, release: bool = False, root: Path = ROOT):
    registry = read_json(root / "Localization/locales.json")
    baseline = read_json(root / "Localization/app/en.json")
    resources = root / "Sources/PickViaCore/Resources"
    outputs = {resources / "locales.json": json.dumps(registry, ensure_ascii=False, indent=2) + "\n"}
    for locale in registry:
        code = locale["code"]
        catalog = baseline if code == "en" else read_json(root / f"Localization/app/{code}.json")
        validate_app(code, catalog, baseline, release=release)
        outputs[resources / f"{code}.lproj/Localizable.strings"] = (
            "// Generated; edit Localization/app catalogs.\n"
            + "".join(f"{quoted(k)} = {quoted(catalog[k])};\n" for k in sorted(catalog))
        )
    for path, content in outputs.items():
        if check:
            if not path.exists() or path.read_text(encoding="utf-8") != content:
                raise ValueError(f"Stale generated resource: {path}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")
    print(
        f"App resources: {len(outputs) - 1} locale catalogs verified"
        if check
        else f"Generated {len(outputs) - 1} app locale catalogs"
    )


def embed(app: Path, *, root: Path = ROOT):
    resources = app / "Contents/Resources"
    locales_source = root / "Localization/locales.json"
    registry = read_json(locales_source)
    english = read_json(root / "Localization/app/en.json")
    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info["CFBundleLocalizations"] = [row["code"] for row in registry]
    info_path.write_bytes(plistlib.dumps(info, sort_keys=True))
    shutil.copyfile(locales_source, resources / "locales.json")
    desc_key = info["NSAppleEventsUsageDescription"]
    for locale in registry:
        code = locale["code"]
        target = resources / f"{code}.lproj/Localizable.strings"
        target.parent.mkdir(parents=True, exist_ok=True)
        source = root / f"Sources/PickViaCore/Resources/{code}.lproj/Localizable.strings"
        shutil.copyfile(source, target)
        catalog = english if code == "en" else read_json(root / f"Localization/app/{code}.json")
        permission = {"NSAppleEventsUsageDescription": catalog.get(desc_key, english[desc_key])}
        (target.parent / "InfoPlist.strings").write_bytes(plistlib.dumps(permission, fmt=plistlib.FMT_XML))
    print(f"Embedded {len(registry)} app locales for the app, App Intents and DuckDuckGo permission description")


def validate_app(code: str, catalog, english: dict[str, str], *, release: bool = False):
    if not isinstance(catalog, dict):
        raise ValueError(f"{code}: app catalog must be a JSON object")
    if catalog.keys() - english.keys() or (release and english.keys() - catalog.keys()):
        raise ValueError(f"{code}: app missing/extra keys")
    for key, value in catalog.items():
        source = english[key]
        validate_translation(code, key, value)
        remainder = PLACEHOLDER.sub("", value)
        if "{" in remainder or "}" in remainder or Counter(PLACEHOLDER.findall(key)) != Counter(PLACEHOLDER.findall(value)):
            raise ValueError(f"{code}:{key}: invalid interpolation")
        for pattern, kind in [
            (r"https?://[^\s<>]+", "URL"),
            (r"PickVia|DuckDuckGo|Safari|HTTPS|HTTP|macOS|mailto", "technical identifier"),
        ]:
            expected, actual = Counter(re.findall(pattern, source)), Counter(re.findall(pattern, value))
            invalid = not set(expected).issubset(actual) if kind == "technical identifier" else expected != actual
            if invalid:
                raise ValueError(f"{code}:{key}: changed {kind}")


def validate(release: bool = False):
    website = import_module("localize-website")
    readme = import_module("localize-readmes")
    registry = read_json(ROOT / "Localization/locales.json")
    codes = [x["code"] for x in registry]
    if len(codes) != 12 or len(set(codes)) != 12 or sum(x["readme"] for x in registry) != 12:
        raise ValueError("Expected 12 unique app/website locales and 12 README locales")
    if {x["code"] for x in registry if x["dir"] == "rtl"} != {"ar"}:
        raise ValueError("Incorrect RTL registry")
    for entry in registry:
        if not entry["name"].strip() or entry["dir"] not in ("ltr", "rtl"):
            raise ValueError("Invalid locale registry")
    for surface in ("app", "website"):
        folder = ROOT / "Localization" / surface
        found = {p.stem for p in folder.glob("*.json")}
        if found - set(codes):
            raise ValueError(f"{surface}: unregistered locale catalogs {found - set(codes)}")
        english = read_json(folder / "en.json")
        if surface == "app":
            required = required_literal_keys()
            info = plistlib.loads((ROOT / "Support/Info.plist").read_bytes())
            required.update(value for key, value in info.items() if key.endswith("UsageDescription"))
            missing = required - set(english)
            if missing:
                raise ValueError(f"app: production source keys missing from English catalog {sorted(missing)}")
        pending_keys = 0
        for code in codes:
            catalog = english if code == "en" else read_json(folder / (code + ".json"))
            if surface == "app":
                validate_app(code, catalog, english, release=release)
                pending_keys += len(english) - len(catalog)
            else:
                website.validate_catalog(code, catalog, english)
            if code != "en":
                copied = [key for key, source in english.items() if len(source) > 45 and catalog.get(key) == source]
                if copied:
                    raise ValueError(f"{code}:{surface}: untranslated English prose {copied}")
        note = f" ({pending_keys} pending non-English keys; run with --release for strict parity)" if pending_keys else ""
        print(f"{surface}: {len(codes)} catalogs; {len(english)} keys; structural validation PASS{note}")
    baseline = (ROOT / "Localization/readme/en.md").read_text(encoding="utf-8")
    for code in codes:
        text = (ROOT / "Localization/readme" / (code + ".md")).read_text(encoding="utf-8")
        readme.validate(code, text, baseline)
    print(f"README: {len(codes)} complete source documents; structure, links and commands PASS")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("inventory", help="Print sorted literal localization keys required by production Swift sources")

    p_gen = sub.add_parser("generate", help="Generate or check native .strings resources from app catalogs")
    p_gen.add_argument("--check", action="store_true", help="Fail if generated resources are stale")
    p_gen.add_argument("--release", action="store_true", help="Require complete 12-locale parity for public release")

    p_embed = sub.add_parser("embed", help="Embed generated native localization resources into a built .app bundle")
    p_embed.add_argument("app_path", type=Path, help="Path to the built .app bundle")

    p_val = sub.add_parser("validate", help="Run strict validation across app, website, and README localizations")
    p_val.add_argument("--release", action="store_true", help="Require complete 12-locale app key parity for public release")

    args = parser.parse_args(argv)
    if args.command == "inventory":
        print(json.dumps(sorted(required_literal_keys()), ensure_ascii=False, indent=2))
    elif args.command == "generate":
        generate(check=args.check, release=args.release)
    elif args.command == "embed":
        embed(args.app_path)
    elif args.command == "validate":
        validate(release=args.release)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, TypeError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
