#!/usr/bin/env python3
"""Validate catalogs and deterministically render PickVia's static locale routes.

Source: Localization/website/templates/*.html and <locale>.json.
English renders canonically at site/*.html with static redirect stubs at site/en/*.html;
the 11 non-English locales render at site/<locale>/*.html.
The default requires all 12 catalogs; --locales limits rendering/checking to a subset;
--check additionally rejects stale output.
"""
from __future__ import annotations
import argparse
from collections import Counter
import hashlib
import html
from html.parser import HTMLParser
import re
import sys
from urllib.parse import unquote, urljoin, urlparse

from l10n import ROOT, read_json, validate_copy, validate_translation

CATALOGS = ROOT / 'Localization/website'
SITE = ROOT / 'site'
BASE = 'https://kiteretsu903.github.io/pick-via/'
PAGES = ('index.html', 'features.html', 'changelog.html', 'privacy.html', 'terms.html')
VOID = {'br', 'wbr', 'img', 'input', 'meta', 'link', 'hr', 'source'}


class Markup(HTMLParser):
    def __init__(self, value):
        super().__init__(convert_charrefs=False)
        self.signature = Counter()
        self.stack = []
        self.text = []
        self.feed(value)
        if self.stack:
            raise ValueError(f'unclosed markup: {self.stack}')

    def handle_starttag(self, tag, attrs):
        self.signature[('tag', tag, tuple(sorted(attrs)))] += 1
        if tag not in VOID:
            self.stack.append(tag)

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in VOID:
            self.handle_endtag(tag)

    def handle_endtag(self, tag):
        if not self.stack or self.stack.pop() != tag:
            raise ValueError(f'unbalanced markup: {tag}')

    def handle_data(self, value):
        if '<' in value or '>' in value:
            raise ValueError('malformed or unescaped HTML markup')
        self.text.append(value)

    def handle_comment(self, value):
        raise ValueError('unexpected HTML comment')

    def handle_decl(self, value):
        raise ValueError('unexpected HTML declaration')

    def handle_entityref(self, name):
        self.text.append(html.unescape('&' + name + ';'))

    def handle_charref(self, name):
        self.text.append(html.unescape('&#' + name + ';'))


def numeric_tokens(value):
    # Compare meaning across Unicode digits, leading zeros and digit shaping.
    return Counter('.'.join(str(int(part)) for part in number.split('.'))
                   for number in re.findall(r'\d+(?:\.\d+)*', value))


def validate_numbers(locale, key, source, translated):
    months = {
        'jan': '1', 'january': '1',
        'feb': '2', 'february': '2',
        'mar': '3', 'march': '3',
        'apr': '4', 'april': '4',
        'may': '5',
        'jun': '6', 'june': '6',
        'jul': '7', 'july': '7',
        'aug': '8', 'august': '8',
        'sep': '9', 'sept': '9', 'september': '9',
        'oct': '10', 'october': '10',
        'nov': '11', 'november': '11',
        'dec': '12', 'december': '12',
    }
    words = Counter(re.findall(r'\w+', source.lower()))
    optional = Counter(months[word] for word in words.keys() & months.keys())
    # A dotted three-part calendar date is a date here, not a software version.
    if optional:
        translated = re.sub(r'(?<!\d)(\d{1,4})\.(\d{1,2})\.(\d{1,4})(?!\d)', r'\1 \2 \3', translated)
    original, target = numeric_tokens(source), numeric_tokens(translated)
    # Translations may use digits for English month names and number words.
    optional['1'] += words['one'] + words['first']
    optional['2'] += words['two'] + words['second']
    optional['3'] += words['three'] + words['third']
    missing, added = original - target, target - original
    if missing or added - optional:
        raise ValueError(f'{locale}:{key}: altered number/version/date')


def validate_catalog(locale, catalog, english):
    if not isinstance(catalog, dict) or set(catalog) != set(english):
        missing = set(english) - set(catalog)
        extra = set(catalog) - set(english)
        raise ValueError(f'{locale}: missing keys {sorted(missing)}; extra keys {sorted(extra)}')
    for key, source in english.items():
        value = catalog[key]
        validate_translation(locale, key, value)
        validate_copy(f'{locale}:{key}', value, allow_technical=key.startswith('privacy.'))
        original, translated = Markup(source), Markup(value)
        if original.signature != translated.signature:
            raise ValueError(f'{locale}:{key}: altered HTML tags, attributes or URLs')
        for pattern, description in [(r'\{[^{}]+\}', 'placeholder'), (r'https?://[^\s<>"\']+', 'URL'), (r'mailto:', 'mail protocol')]:
            if Counter(re.findall(pattern, source)) != Counter(re.findall(pattern, value)):
                raise ValueError(f'{locale}:{key}: altered {description}')
        validate_numbers(locale, key, ''.join(original.text), ''.join(translated.text))


def url_for(code, page):
    suffix = '' if page == 'index.html' else page
    if code == 'en':
        return BASE + suffix
    return BASE + code + '/' + suffix


def page_available(code, page, available_codes, site_dir=SITE):
    if code in available_codes:
        return True
    target = site_dir / page if code == 'en' else site_dir / code / page
    return target.is_file()


def make_selector(select_id, options_html, catalog):
    return (
        f'<div class="language">'
        f'<label class="visually-hidden" for="{select_id}">{html.escape(catalog["shared.language"])}</label>'
        f'<select id="{select_id}" data-locale-select aria-label="{html.escape(catalog["shared.languageNavigation"], quote=True)}">'
        + options_html
        + '</select></div>'
    )


def auto_detect_script(page):
    target = '' if page == 'index.html' else page
    return (
        '<script>(()=>{if(new URLSearchParams(location.search).get(\'lang\')===\'en\')return;'
        'try{if(localStorage.getItem(\'pickvia-locale\')===\'en\'||sessionStorage.getItem(\'pickvia-locale\')===\'en\')return;}catch{}'
        'var l=(navigator.languages&&navigator.languages.length)?navigator.languages:[navigator.language||\'\'];'
        'var m={ja:\'ja\',ko:\'ko\',de:\'de\',fr:\'fr\',es:\'es\',ru:\'ru\',ar:\'ar\',hi:\'hi\'};'
        'for(var i=0;i<l.length;i++){'
        'var t=String(l[i]||\'\').toLowerCase().replace(/_/g,\'-\');'
        'if(!t)continue;'
        'if(t===\'en\'||t.indexOf(\'en-\')===0)return;'
        'var c=\'\';'
        'if(t===\'zh-hant\'||t.indexOf(\'zh-hant-\')===0||t===\'zh-tw\'||t===\'zh-hk\'||t===\'zh-mo\'||t.indexOf(\'zh-tw-\')===0||t.indexOf(\'zh-hk-\')===0||t.indexOf(\'zh-mo-\')===0){c=\'zh-Hant\';}'
        'else if(t===\'zh\'||t.indexOf(\'zh-\')===0){c=\'zh-Hans\';}'
        'else if(t===\'pt\'||t.indexOf(\'pt-\')===0){c=\'pt-BR\';}'
        'else{var b=t.split(\'-\')[0];if(m[b])c=m[b];}'
        f'if(c){{location.replace(c+\'/{target}\'+location.search+location.hash);return;}}'
        '}})();</script>'
    )


def build_redirect(page):
    target = '' if page == 'index.html' else page
    canonical = url_for('en', page)
    return (
        '<!doctype html>\n'
        '<html lang="en">\n'
        '  <head>\n'
        '    <meta charset="utf-8" />\n'
        '    <meta name="robots" content="noindex" />\n'
        f'    <link rel="canonical" href="{canonical}" />\n'
        f'    <meta http-equiv="refresh" content="0; url=../{target}" />\n'
        '    <title>Redirecting to PickVia</title>\n'
        f'    <script>location.replace(\'../{target}\' + location.search + location.hash);</script>\n'
        '  </head>\n'
        '  <body>\n'
        f'    <p><a href="../{target}">Continue to PickVia</a></p>\n'
        '  </body>\n'
        '</html>\n'
    )


def build_page(template, page, locale, registry, catalog, *, site_dir=SITE, available_codes=None):
    code = locale['code']
    is_root = code == 'en'
    prefix = '' if is_root else '../'
    if available_codes is None:
        available_codes = {entry['code'] for entry in registry}
    head = []
    if is_root:
        head.append(auto_detect_script(page))
    if is_root and page == 'index.html':
        head.append(
            '<script type="application/ld+json">'
            f'{{"@context":"https://schema.org","@type":"WebSite","name":"PickVia","url":"{BASE}"}}'
            '</script>'
        )
    head.append(f'<link rel="icon" href="{prefix}favicon.ico" sizes="any" />')
    head.append(f'<link rel="icon" type="image/png" sizes="192x192" href="{prefix}favicon.png" />')
    head.append(f'<link rel="apple-touch-icon" sizes="180x180" href="{prefix}apple-touch-icon.png" />')
    for entry in registry:
        if page_available(entry['code'], page, available_codes, site_dir=site_dir):
            head.append(f'<link rel="alternate" hreflang="{entry["code"]}" href="{url_for(entry["code"], page)}" />')
    head.append(f'<link rel="alternate" hreflang="x-default" href="{url_for("en", page)}" />')
    assets = [('site.css', 'css'), ('localization.css', 'css'), ('theme.js', 'js'), ('localization.js', 'js')]
    if page == 'index.html':
        assets.append(('home.js', 'js'))
    for asset, kind in assets:
        digest = hashlib.sha256((site_dir / 'assets' / asset).read_bytes()).hexdigest()[:12]
        address = f'{prefix}assets/{asset}?v={digest}'
        head.append(f'<link rel="stylesheet" href="{address}" />' if kind == 'css' else f'<script src="{address}" defer></script>')
    options = []
    for entry in registry:
        target_code = entry['code']
        target_page = '' if page == 'index.html' or not page_available(target_code, page, available_codes, site_dir=site_dir) else page
        if target_code == 'en':
            if is_root:
                destination = './' if not target_page else target_page
            else:
                destination = '../' + target_page
        else:
            destination = prefix + target_code + '/' + target_page
        selected = ' selected' if target_code == code else ''
        options.append(
            f'<option value="{destination}" data-locale="{target_code}" lang="{target_code}" dir="{entry["dir"]}"{selected}>'
            f'{html.escape(entry["name"])}</option>'
        )
    options_html = ''.join(options)
    selector_footer = make_selector('website-language', options_html, catalog)
    selector_drawer = make_selector('website-language-nav', options_html, catalog)
    result = (
        template
        .replace('{{locale.head}}', '\n    '.join(head))
        .replace('{{locale.selector.drawer}}', selector_drawer)
        .replace('{{locale.selector}}', selector_footer)
    )
    # Resolve all markers in two passes. Attribute values are escaped separately
    # from vetted inline HTML, without compiling one expression per catalog key.
    result = re.sub(r'([\w-]+)="\{\{([\w.-]+)\}\}"',
                    lambda match: match[1] + '="' + html.escape(html.unescape(catalog[match[2]]), quote=True) + '"', result)
    result = re.sub(r'\{\{([\w.-]+)\}\}', lambda match: catalog[match[1]], result)
    # This label is nested in a translated HTML block. Its separate key keeps
    # immutable markup validation independent of accessibility translation.
    result = result.replace('aria-label="Give PickVia a star on GitHub"',
                            'aria-label="' + html.escape(catalog['index.aria-label.003'], quote=True) + '"')
    result = result.replace('<html lang="en">', f'<html lang="{code}" dir="{locale["dir"]}">')
    canonical = url_for(code, page)
    result = re.sub(r'<link rel="canonical" href="[^"]+" />', f'<link rel="canonical" href="{canonical}" />', result)
    result = re.sub(r'<meta property="og:url" content="[^"]+" />', f'<meta property="og:url" content="{canonical}" />', result)
    if page == 'index.html':
        result = result.replace(f'"url": "{url_for("en", page)}"', f'"url": "{canonical}"')
        result = result.replace(
            f'"screenshot": "{BASE}assets/screenshots/en/browser-chooser.webp"',
            f'"screenshot": "{BASE}assets/screenshots/{code}/browser-chooser.webp"',
        )

    # Emit dark-mode <img class="art-dark"> only when this locale has the matching -dark.webp on disk.
    def rewrite_dark_img(match):
        name = match.group(1)
        dark_path = site_dir / 'assets' / 'screenshots' / code / f'{name}-dark.webp'
        if dark_path.is_file():
            return match.group(0).replace(
                f'assets/screenshots/en/{name}-dark.webp',
                f'{prefix}assets/screenshots/{code}/{name}-dark.webp',
            )
        return ''

    result = re.sub(
        r'[ \t]*<img\s+class="art-dark"\s+src="assets/screenshots/en/([\w-]+)-dark\.webp"[^>]*/?>\n?',
        rewrite_dark_img,
        result,
    )
    result = result.replace('src="assets/screenshots/en/', f'src="{prefix}assets/screenshots/{code}/')
    if not is_root:
        result = result.replace('src="assets/', 'src="../assets/')
    if '{{' in result:
        raise ValueError(f'{code}/{page}: unresolved source marker')
    return result


class PageReferences(HTMLParser):
    def __init__(self, content):
        super().__init__()
        self.references = []
        self.ids = set()
        self.feed(content)

    def handle_starttag(self, tag, attrs):
        attributes = dict(attrs)
        if attributes.get('id'):
            if attributes['id'] in self.ids:
                raise ValueError('duplicate page id: ' + attributes['id'])
            self.ids.add(attributes['id'])
        if tag in {'a', 'link'} and attributes.get('href'):
            self.references.append(attributes['href'])
        if tag in {'img', 'script'} and attributes.get('src'):
            self.references.append(attributes['src'])
        if tag == 'source' and attributes.get('srcset'):
            for candidate in attributes['srcset'].split(','):
                url = candidate.strip().split()[0]
                if url:
                    self.references.append(url)


def validate_references(expected):
    pages = {path: PageReferences(content) for path, content in expected.items() if path.suffix == '.html'}
    for path, page in pages.items():
        base_url = BASE + path.relative_to(SITE).as_posix()
        for reference in page.references:
            destination = urljoin(base_url, reference)
            if not destination.startswith(BASE):
                continue
            parsed = urlparse(destination)
            relative = unquote(parsed.path[len(urlparse(BASE).path):])
            target = SITE / relative
            if not target.suffix:
                target = target / 'index.html'
            if target not in expected and not target.is_file():
                raise ValueError(f'{path.relative_to(SITE)}: broken local link {reference}')
            if parsed.fragment and target in pages and unquote(parsed.fragment) not in pages[target].ids:
                raise ValueError(f'{path.relative_to(SITE)}: broken anchor {reference}')


def parse_locales(raw, registry):
    if not raw:
        return list(registry)
    known = {entry['code'] for entry in registry}
    requested = []
    for item in raw:
        for code in item.split(','):
            code = code.strip()
            if not code:
                continue
            if code not in known:
                raise ValueError(f'unknown locale code: {code}')
            if code not in requested:
                requested.append(code)
    if not requested:
        raise ValueError('--locales requires at least one locale code')
    requested_set = set(requested)
    return [entry for entry in registry if entry['code'] in requested_set]


def generate(*, check=False, locales=None):
    registry = read_json(ROOT / 'Localization/locales.json')
    if len(registry) != 12 or len({entry['code'] for entry in registry}) != 12:
        raise ValueError('registry must contain exactly 12 unique locale codes')
    selected = parse_locales(locales, registry)
    selected_codes = {entry['code'] for entry in selected}
    english = read_json(CATALOGS / 'en.json')
    templates = {}
    for page in PAGES:
        template = (CATALOGS / 'templates' / page).read_text(encoding='utf-8')
        validate_copy(f'template:{page}', template, allow_technical=page == 'privacy.html')
        templates[page] = template
    expected = {}
    for entry in selected:
        code = entry['code']
        catalog = english if code == 'en' else read_json(CATALOGS / (code + '.json'))
        validate_catalog(code, catalog, english)
        for page, template in templates.items():
            if code == 'en':
                expected[SITE / page] = build_page(
                    template, page, entry, registry, catalog, available_codes=selected_codes,
                )
                expected[SITE / 'en' / page] = build_redirect(page)
            else:
                expected[SITE / code / page] = build_page(
                    template, page, entry, registry, catalog, available_codes=selected_codes,
                )
    sitemap = ['<?xml version="1.0" encoding="UTF-8"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">']
    for entry in registry:
        for page in PAGES:
            if not page_available(entry['code'], page, selected_codes):
                continue
            sitemap.append('  <url><loc>' + url_for(entry['code'], page) + '</loc>')
            for alternate in registry:
                if page_available(alternate['code'], page, selected_codes):
                    sitemap.append(f'    <xhtml:link rel="alternate" hreflang="{alternate["code"]}" href="{url_for(alternate["code"], page)}" />')
            sitemap.append(f'    <xhtml:link rel="alternate" hreflang="x-default" href="{url_for("en", page)}" />')
            sitemap.append('  </url>')
    sitemap.append('</urlset>')
    expected[SITE / 'sitemap.xml'] = '\n'.join(sitemap) + '\n'
    validate_references(expected)
    for path, content in expected.items():
        if check:
            if not path.exists() or path.read_text(encoding='utf-8') != content:
                raise ValueError(f'generated output is stale: {path.relative_to(ROOT)}')
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding='utf-8')
    print(f'Website: {len(selected)}/{len(registry)} catalogs; {len(english)} keys each; {len(selected) * len(PAGES)} locale pages; deterministic output {"checked" if check else "generated"}.')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='validate catalogs and reject stale generated pages')
    parser.add_argument('--locales', action='append', help='comma-separated locale codes to render or check (default: all 12)')
    args = parser.parse_args()
    try:
        generate(check=args.check, locales=args.locales)
    except (OSError, ValueError, TypeError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
