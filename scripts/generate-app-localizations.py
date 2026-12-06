#!/usr/bin/env python3
"""Generate native resources deterministically from reviewed app catalogs."""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

def unique(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key: {key}")
        result[key] = value
    return result

def read(path):
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)

def quoted(value):
    return '"' + value.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\r', '\\r').replace('\t', '\\t') + '"'

def generate(*, check=False, allow_incomplete=False, release=False, root=ROOT):
    import re
    registry = read(root / 'Localization/locales.json')
    baseline = read(root / 'Localization/app/en.json')
    resources = root / 'Sources/PickViaCore/Resources'
    outputs = {resources / 'locales.json': json.dumps(registry, ensure_ascii=False, indent=2) + '\n'}
    for locale in registry:
        code = locale['code']
        source = root / f'Localization/app/{code}.json'
        if not source.exists() and allow_incomplete:
            continue
        catalog = read(source)
        extra = set(catalog) - set(baseline)
        missing = set(baseline) - set(catalog)
        if extra or (missing and (release or code == 'en')):
            raise ValueError(f'{source}: missing or extra keys')
        for key, value in catalog.items():
            if not isinstance(value, str) or not value.strip():
                raise ValueError(f'{source}: empty/non-string translation for {key}')
            value.encode('utf-8', errors='strict')
            if sorted(re.findall(r'\{\d+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}', value)) != sorted(re.findall(r'\{\d+\}|\$\{[A-Za-z_][A-Za-z_0-9]*\}', key)):
                raise ValueError(f'{source}: changed placeholders for {key}')
        outputs[resources / f'{code}.lproj/Localizable.strings'] = '// Generated; edit Localization/app catalogs.\n' + ''.join(f'{quoted(k)} = {quoted(catalog[k])};\n' for k in sorted(catalog))
    for path, content in outputs.items():
        if check:
            if not path.exists() or path.read_text() != content:
                raise ValueError(f'Stale generated resource: {path}')
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding='utf-8')
    print(f'App resources: {len(outputs)-1} locale catalogs verified' if check else f'Generated {len(outputs)-1} app locale catalogs')

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--allow-incomplete', action='store_true', help='Development bootstrap only; never release validation.')
    parser.add_argument('--release', action='store_true', help='Require complete 80-locale parity for public release.')
    args = parser.parse_args()
    generate(check=args.check, allow_incomplete=args.allow_incomplete, release=args.release)

if __name__ == '__main__':
    main()
