#!/usr/bin/env python3
"""Unified CLI for PickVia app localization inventory, generation, embedding, and validation."""
from __future__ import annotations

import argparse
from collections import Counter
import importlib.util
import json
from pathlib import Path
import plistlib
import re
import shutil
import sys

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS_DIR = Path(__file__).resolve().parent
STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')


def _load_sibling(name: str, filename: str):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS_DIR / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


website = _load_sibling("website_localization", "localize-website.py")
readme = _load_sibling("readme_localization", "localize-readmes.py")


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


def required_literal_keys(root: Path | None = None) -> set[str]:
    base = ROOT if root is None else Path(root)
    keys: set[str] = set()
    for path in (base / "Sources").rglob("*.swift"):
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
    return (
        '"'
        + value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\n", "\\n")
        .replace("\r", "\\r")
        .replace("\t", "\\t")
        + '"'
    )


def generate(*, check: bool = False, allow_incomplete: bool = False, release: bool = False, root: Path | None = None):
    base = ROOT if root is None else Path(root)
    registry = read_json(base / "Localization/locales.json")
    baseline = read_json(base / "Localization/app/en.json")
    resources = base / "Sources/PickViaCore/Resources"
    outputs = {resources / "locales.json": json.dumps(registry, ensure_ascii=False, indent=2) + "\n"}
    for locale in registry:
        code = locale["code"]
        source = base / f"Localization/app/{code}.json"
        if not source.exists() and allow_incomplete:
            continue
        catalog = read_json(source)
        extra = set(catalog) - set(baseline)
        missing = set(baseline) - set(catalog)
        if extra or (missing and (release or code == "en")):
            raise ValueError(f"{source}: missing or extra keys")
        for key, value in catalog.items():
            if not isinstance(value, str) or not value.strip():
                raise ValueError(f"{source}: empty/non-string translation for {key}")
            value.encode("utf-8", errors="strict")
            if sorted(re.findall(r"\{\d+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}", value)) != sorted(
                re.findall(r"\{\d+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}", key)
            ):
                raise ValueError(f"{source}: changed placeholders for {key}")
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


def embed(app_path: Path | str, *, root: Path | None = None):
    base = ROOT if root is None else Path(root)
    app = Path(app_path)
    resources = app / "Contents/Resources"
    locales_source = base / "Localization/locales.json"
    registry = json.loads(locales_source.read_text(encoding="utf-8"))
    english = json.loads((base / "Localization/app/en.json").read_text(encoding="utf-8"))
    info_path = app / "Contents/Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    info["CFBundleLocalizations"] = [row["code"] for row in registry]
    info_path.write_bytes(plistlib.dumps(info, sort_keys=True))
    stale_bundle = resources / "PickVia_PickViaCore.bundle"
    if stale_bundle.exists():
        shutil.rmtree(stale_bundle)
    shutil.copyfile(locales_source, resources / "locales.json")
    for locale in registry:
        code = locale["code"]
        target = resources / f"{code}.lproj/Localizable.strings"
        target.parent.mkdir(parents=True, exist_ok=True)
        source = base / f"Sources/PickViaCore/Resources/{code}.lproj/Localizable.strings"
        shutil.copyfile(source, target)
        catalog = json.loads((base / f"Localization/app/{code}.json").read_text(encoding="utf-8"))
        desc_key = info["NSAppleEventsUsageDescription"]
        permission = {"NSAppleEventsUsageDescription": catalog.get(desc_key, english[desc_key])}
        (target.parent / "InfoPlist.strings").write_bytes(plistlib.dumps(permission, fmt=plistlib.FMT_XML))
    print(f"Embedded {len(registry)} app locales for the app, App Intents and DuckDuckGo permission description")


def validate_app(code: str, catalog, english: dict[str, str], *, allow_missing: bool = False):
    if not isinstance(catalog, dict):
        raise ValueError(f"{code}: app catalog must be a JSON object")
    extra = set(catalog) - set(english)
    missing = set(english) - set(catalog)
    if extra or (missing and not allow_missing):
        raise ValueError(f"{code}: app missing/extra keys")
    for key, value in catalog.items():
        source = english[key]
        if not isinstance(value, str) or not value.strip():
            raise ValueError(f"{code}:{key}: empty translation")
        if any(0xD800 <= ord(c) <= 0xDFFF or (ord(c) < 32 and c not in "\n\t") or c in "\ufffd\ufffe\uffff" for c in value):
            raise ValueError(f"{code}:{key}: invalid Unicode")

        def syntax(text: str):
            placeholders = Counter(re.findall(r"\{[0-9]+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}", text))
            remainder = re.sub(r"\{[0-9]+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}", "", text)
            if "{" in remainder or "}" in remainder:
                raise ValueError(f"{code}:{key}: malformed interpolation")
            return placeholders

        if syntax(source) != syntax(value):
            raise ValueError(f"{code}:{key}: changed interpolation")
        for pattern, kind in [
            (r"https?://[^\s<>]+", "URL"),
            (r"PickVia|DuckDuckGo|Safari|HTTPS|HTTP|macOS|mailto", "technical identifier"),
        ]:
            expected, actual = Counter(re.findall(pattern, source)), Counter(re.findall(pattern, value))
            invalid = not set(expected).issubset(actual) if kind == "technical identifier" else expected != actual
            if invalid:
                raise ValueError(f"{code}:{key}: changed {kind}")


def validate(available: bool = False, release: bool = False, root: Path | None = None):
    base = ROOT if root is None else Path(root)
    registry = website.read_json(base / "Localization/locales.json")
    codes = [x["code"] for x in registry]
    if len(codes) != 12 or len(set(codes)) != 12 or sum(x["readme"] for x in registry) != 12:
        raise ValueError("Expected 12 unique app/website locales and 12 README locales")
    if {x["code"] for x in registry if x["dir"] == "rtl"} != {"ar"}:
        raise ValueError("Incorrect RTL registry")
    for entry in registry:
        if not entry["name"].strip() or entry["dir"] not in ("ltr", "rtl"):
            raise ValueError("Invalid locale registry")
    totals = {}
    for surface in ("app", "website"):
        folder = base / "Localization" / surface
        found = {p.stem for p in folder.glob("*.json")}
        if found - set(codes):
            raise ValueError(f"{surface}: unregistered locale catalogs {found - set(codes)}")
        english = website.read_json(folder / "en.json")
        if surface == "app":
            required = required_literal_keys(root=base)
            info = plistlib.loads((base / "Support/Info.plist").read_bytes())
            required.update(value for key, value in info.items() if key.endswith("UsageDescription"))
            missing = required - set(english)
            if missing:
                raise ValueError(f"app: production source keys missing from English catalog {sorted(missing)}")
        done = 0
        pending_keys = 0
        for code in codes:
            path = folder / (code + ".json")
            if available and not path.exists():
                continue
            catalog = website.read_json(path)
            if code != "en":
                copied = [key for key, source in english.items() if len(source) > 45 and catalog.get(key) == source]
                if copied:
                    raise ValueError(f"{code}:{surface}: untranslated English prose {copied}")
            if surface == "app":
                allow_missing = not release and code != "en"
                validate_app(code, catalog, english, allow_missing=allow_missing)
                if allow_missing and isinstance(catalog, dict):
                    pending_keys += len(set(english) - set(catalog))
            else:
                website.validate_catalog(code, catalog, english)
            done += 1
        totals[surface] = done
        note = f" ({pending_keys} pending non-English keys; run with --release for strict parity)" if pending_keys else ""
        print(f"{surface}: {done}/12 catalogs; {len(english)} keys; structural validation PASS{note}")
    baseline = (base / "Localization/readme/en.md").read_text(encoding="utf-8")
    count = 0
    for entry in registry:
        if not entry["readme"]:
            continue
        path = base / "Localization/readme" / (entry["code"] + ".md")
        if available and not path.exists():
            continue
        readme.validate(entry["code"], path.read_text(encoding="utf-8"), baseline)
        count += 1
    print(f"README: {count}/12 complete source documents; structure, links and commands PASS")
    return totals


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("inventory", help="Print sorted literal localization keys required by production Swift sources")

    p_gen = sub.add_parser("generate", help="Generate or check native .strings resources from app catalogs")
    p_gen.add_argument("--check", action="store_true", help="Fail if generated resources are stale")
    p_gen.add_argument("--allow-incomplete", action="store_true", help="Development bootstrap only; never release validation")
    p_gen.add_argument("--release", action="store_true", help="Require complete 12-locale parity for public release")

    p_embed = sub.add_parser("embed", help="Embed generated native localization resources into a built .app bundle")
    p_embed.add_argument("app_path", type=Path, help="Path to the built .app bundle")

    p_val = sub.add_parser("validate", help="Run strict validation across app, website, and README localizations")
    p_val.add_argument("--available", action="store_true", help="Interim only; report partial coverage truthfully")
    p_val.add_argument("--release", action="store_true", help="Require complete 12-locale app key parity for public release")

    args = parser.parse_args(argv)
    if args.command == "inventory":
        print(json.dumps(sorted(required_literal_keys()), ensure_ascii=False, indent=2))
    elif args.command == "generate":
        generate(check=args.check, allow_incomplete=args.allow_incomplete, release=args.release)
    elif args.command == "embed":
        embed(args.app_path)
    elif args.command == "validate":
        validate(available=args.available, release=args.release)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, TypeError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
