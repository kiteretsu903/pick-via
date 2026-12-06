#!/usr/bin/env python3
"""Read literal localization keys from the current production Swift sources."""
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')


def decode_literal(raw):
    if r'\(' in raw:
        return None
    return json.loads('"' + raw + '"')


def first_argument(source, start):
    depth = 0
    quoted = False
    escaped = False
    for offset in range(start, len(source)):
        character = source[offset]
        if quoted:
            if escaped:
                escaped = False
            elif character == '\\':
                escaped = True
            elif character == '"':
                quoted = False
        elif character == '"':
            quoted = True
        elif character == '(':
            depth += 1
        elif character == ')':
            if depth == 0:
                return source[start:offset]
            depth -= 1
        elif character == ',' and depth == 0:
            return source[start:offset]
    raise ValueError('Unterminated localization call')


def required_literal_keys():
    keys = set()
    for path in (ROOT / 'Sources').rglob('*.swift'):
        if 'E2E' in path.parts or 'Resources' in path.parts:
            continue
        source = path.read_text()
        for call in re.finditer(r'(?:L10n\.tr|NSLocalizedString)\(', source):
            for raw in STRING.findall(first_argument(source, call.end())):
                value = decode_literal(raw)
                if value is not None:
                    keys.add(value)
        if path.name == 'PickViaIntents.swift':
            patterns = [r'LocalizedStringResource\s*=\s*"((?:[^"\\]|\\.)*)"',
                        r'IntentDescription\("((?:[^"\\]|\\.)*)"',
                        r'@Parameter\(title:\s*"((?:[^"\\]|\\.)*)"',
                        r'TypeDisplayRepresentation\s*=\s*"((?:[^"\\]|\\.)*)"']
            for pattern in patterns:
                keys.update(decode_literal(raw) for raw in re.findall(pattern, source))
            for raw in re.findall(r'Summary\("((?:[^"\\]|\\.)*)"', source):
                keys.add(re.sub(r'\\\(\\\.\$([A-Za-z_][A-Za-z_0-9]*)\)', r'${\1}', raw))
    return keys


if __name__ == '__main__':
    print(json.dumps(sorted(required_literal_keys()), ensure_ascii=False, indent=2))
