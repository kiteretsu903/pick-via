#!/usr/bin/env python3
"""Generate complete translated READMEs with consistent navigation and working links."""
import argparse
from collections import Counter
import re
import sys

from l10n import ROOT, read_json, validate_copy

SOURCE = ROOT / 'Localization/readme'
EXEMPT_SECTIONS = {'privacy', 'privacy & updates', 'build locally'}


def contract(text):
    return {
        'headings': Counter(len(m[1]) for m in re.finditer(r'^(#+)[ \t]', text, re.M)),
        'tables': len(re.findall(r'^\|', text, re.M)),
        'fences': re.findall(r'```[^\n]*\n.*?```', text, re.S),
        'code': Counter(re.findall(r'(?<!`)`([^`\n]+)`(?!`)', text)),
        'links': Counter(re.findall(r'\]\(([^)]+)\)', text)),
        'hrefs': Counter(re.findall(r'\bhref="([^"]+)"', text)),
        'images': Counter(re.findall(r'\bsrc="([^"]+)"', text)),
        'srcsets': Counter(re.findall(r'\bsrcset="([^"]+)"', text)),
    }

def validate(code, text, english):
    if not text.strip() or '\ufffd' in text or any(0xD800 <= ord(c) <= 0xDFFF for c in text):
        raise ValueError(f'{code}: empty or invalid Unicode')
    baseline, actual = contract(english), contract(text)
    for field in baseline:
        if baseline[field] != actual[field]:
            raise ValueError(f'{code}: changed README {field}')
    sections = r'(?m)(?=^##[ \t])'
    for source, section in zip(re.split(sections, english), re.split(sections, text)):
        titles = {block.partition('\n')[0].removeprefix('##').strip().casefold() for block in (source, section)}
        validate_copy(code, section, allow_technical=bool(titles & EXEMPT_SECTIONS))


def navigation(registry, current):
    links = []
    for entry in registry:
        code = entry['code']
        if code == current:
            links.append('**' + entry['name'] + '**')
        else:
            target = '../../README.md' if code == 'en' else f'README.{code}.md'
            if current == 'en':
                target = 'docs/readme/' + target
            links.append(f'[{entry["name"]}]({target})')
    return '<!-- Generated language navigation -->\n' + ' | '.join(links) + '\n<!-- End language navigation -->'

def relocate(text):
    def adjust(value):
        if re.match(r'^[a-zA-Z][a-zA-Z\d+.-]*:', value) or value.startswith(('#', '/')):
            return value
        return '../../' + value

    def adjust_srcset(value):
        parts = []
        for candidate in value.split(','):
            stripped = candidate.strip()
            if not stripped:
                continue
            tokens = stripped.split(None, 1)
            url = adjust(tokens[0])
            parts.append(f'{url} {tokens[1]}' if len(tokens) == 2 else url)
        return ', '.join(parts)

    text = re.sub(r'(\]\()([^)]+)(\))', lambda m: m[1] + adjust(m[2]) + m[3], text)
    text = re.sub(r'(\b(?:src|href)=")([^"]+)(")', lambda m: m[1] + adjust(m[2]) + m[3], text)
    return re.sub(r'(\bsrcset=")([^"]+)(")', lambda m: m[1] + adjust_srcset(m[2]) + m[3], text)


def parse_locales(raw_locales, valid_codes):
    if raw_locales is None:
        return list(valid_codes)
    requested = []
    for item in raw_locales:
        for code in item.split(','):
            code = code.strip()
            if code and code not in requested:
                requested.append(code)
    if not requested:
        raise ValueError('No locales specified for --locales')
    unknown = [code for code in requested if code not in valid_codes]
    if unknown:
        raise ValueError(f'Unknown README locale(s): {", ".join(unknown)}')
    return [code for code in valid_codes if code in requested]


def generate(*, check=False, locales=None):
    registry = [x for x in read_json(ROOT / 'Localization/locales.json') if x['readme']]
    if len(registry) != 12 or len({entry['code'] for entry in registry}) != 12:
        raise ValueError('Expected exactly 12 README locales')
    valid_codes = [entry['code'] for entry in registry]
    selected = parse_locales(locales, valid_codes)
    for entry in registry:
        validate_copy(entry['code'], entry['name'], allow_technical=True)
    needed = {'en', *selected}
    texts = {code: (SOURCE / f'{code}.md').read_text() for code in needed}
    for code in selected:
        text = texts[code]
        validate(code, text, texts['en'])
        if code != 'en':
            text = re.sub(r'(\b(?:src|srcset)=")site/assets/screenshots/en/', rf'\1site/assets/screenshots/{code}/', text)
            text = relocate(text)
        first, rest = text.split('\n', 1)
        output = first + '\n\n' + navigation(registry, code) + '\n' + rest
        destination = ROOT/'README.md' if code == 'en' else ROOT/'docs/readme'/f'README.{code}.md'
        if check:
            if not destination.exists() or destination.read_text() != output:
                raise ValueError(f'Stale README: {destination}')
        else:
            destination.parent.mkdir(parents=True, exist_ok=True)
            destination.write_text(output)
    mode = 'checked' if check else 'generated'
    if len(selected) == len(registry):
        print(f'README: {len(registry)}/12 complete translations; structure, links and commands validated; output {mode}.')
    else:
        print(f'README: {len(selected)}/12 selected translations ({", ".join(selected)}); structure, links and commands validated; output {mode}.')

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--locales', nargs='+', help='Optional subset of README locale codes (e.g. --locales en)')
    args = parser.parse_args()
    try:
        generate(check=args.check, locales=args.locales)
    except (OSError, ValueError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
