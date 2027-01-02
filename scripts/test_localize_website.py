#!/usr/bin/env python3
"""Focused corruption and routing-contract checks for the website generator."""
from importlib import import_module
import html
import json
from pathlib import Path
import plistlib
import re
import tempfile
import tomllib
import unittest

website = import_module("localize-website")


class CatalogValidationTests(unittest.TestCase):
    def test_rejects_incomplete_extra_empty_unicode_and_markup(self):
        english = {'a': 'Wait 5 seconds. <a href="https://example.com">Retry</a> {count}'}
        mutations = [
            {}, {'a': english['a'], 'extra': 'x'}, {'a': ''}, {'a': '\ud800'},
            {'a': english['a'].replace('5', '6')},
            {'a': english['a'].replace('{count}', '{number}')},
            {'a': english['a'].replace('example.com', 'example.org')},
            {'a': english['a'].replace('</a>', '</em>')},
        ]
        for mutation in mutations:
            with self.subTest(mutation=ascii(mutation)), self.assertRaises(ValueError):
                website.validate_catalog('test', mutation, english)

    def test_allows_month_name_to_numeric_month_and_shaped_digits(self):
        website.validate_numbers('test', 'date', 'Effective August 14, 2026', '2026年8月14日')
        website.validate_numbers('test', 'date', '06 SEP 2026', '٢٠٢٦/٠٩/٠٦')
        website.validate_numbers('test', 'date', 'Effective August 14, 2026', '14.08.2026')
        website.validate_numbers('test', 'count', 'Use one click', '1 回クリック')
        with self.assertRaises(ValueError):
            website.validate_numbers('test', 'date', '06 SEP 2026', '2026/08/06')

    def test_technical_copy_is_exempt_only_in_privacy(self):
        copy = 'Signed &amp; notarized'
        website.validate_catalog('en', {'privacy.p': copy}, {'privacy.p': copy})
        with self.assertRaises(ValueError):
            website.validate_catalog('en', {'index.p': copy}, {'index.p': copy})
        with self.assertRaises(ValueError):
            website.validate_catalog('en', {'privacy.p': 'A &middot; B'}, {'privacy.p': 'A and B'})

    def test_parse_locales_filtering_and_validation(self):
        registry = [{'code': 'en'}, {'code': 'ja'}, {'code': 'ar'}]
        self.assertEqual([e['code'] for e in website.parse_locales(None, registry)], ['en', 'ja', 'ar'])
        self.assertEqual([e['code'] for e in website.parse_locales(['en'], registry)], ['en'])
        self.assertEqual([e['code'] for e in website.parse_locales(['en,ar'], registry)], ['en', 'ar'])
        with self.assertRaises(ValueError):
            website.parse_locales(['xx'], registry)


class RenderingTests(unittest.TestCase):
    def setUp(self):
        self.catalog = website.read_json(website.CATALOGS / 'en.json')
        self.registry = [{'code': 'en', 'name': 'English', 'dir': 'ltr'}, {'code': 'ar', 'name': 'العربية', 'dir': 'rtl'}]

    def test_non_english_routes_omit_auto_detect_and_point_to_root_english(self):
        self.catalog['index.aria-label.003'] = 'Localized star label'
        template = (website.CATALOGS / 'templates' / 'index.html').read_text(encoding='utf-8')
        rendered = website.build_page(template, 'index.html', self.registry[1], self.registry, self.catalog)
        self.assertIn('<html lang="ar" dir="rtl">', rendered)
        self.assertIn('rel="canonical" href="https://kiteretsu903.github.io/pick-via/ar/"', rendered)
        self.assertIn('property="og:url" content="https://kiteretsu903.github.io/pick-via/ar/"', rendered)
        self.assertIn('hreflang="en" href="https://kiteretsu903.github.io/pick-via/"', rendered)
        self.assertIn('hreflang="x-default" href="https://kiteretsu903.github.io/pick-via/"', rendered)
        self.assertIn('id="website-language-nav"', rendered)
        self.assertIn('id="website-language"', rendered)
        self.assertIn('<option value="../" data-locale="en" lang="en" dir="ltr">', rendered)
        self.assertIn('<option value="../ar/" data-locale="ar" lang="ar" dir="rtl" selected>', rendered)
        self.assertIn('aria-label="Localized star label"', rendered)
        self.assertIn('src="../assets/screenshots/ar/browser-chooser.webp"', rendered)
        # Non-English routes are authoritative and must not emit browser language auto-detection or WebSite JSON-LD.
        self.assertNotIn('pickvia-locale', rendered)
        self.assertNotIn('"@type":"WebSite"', rendered)
        self.assertIn('<link rel="icon" href="../favicon.ico" sizes="any" />', rendered)
        self.assertIn('<link rel="icon" type="image/png" sizes="192x192" href="../favicon.png" />', rendered)
        self.assertIn('<link rel="apple-touch-icon" sizes="180x180" href="../apple-touch-icon.png" />', rendered)
        self.assertNotIn('{{', rendered)

        # When a locale has no -dark.webp files on disk, no broken .art-dark <img> is emitted.
        with tempfile.TemporaryDirectory() as tmp:
            site_dir = Path(tmp)
            assets_dir = site_dir / 'assets'
            assets_dir.mkdir()
            for name in ('site.css', 'localization.css', 'theme.js', 'localization.js', 'home.js'):
                (assets_dir / name).write_bytes(b'')
            rendered_no_dark = website.build_page(
                template, 'index.html', self.registry[1], self.registry, self.catalog, site_dir=site_dir,
            )
            self.assertNotIn('browser-chooser-dark.webp', rendered_no_dark)

    def test_root_english_emits_auto_detect_dark_art_seo_and_json_ld(self):
        template = (website.CATALOGS / 'templates' / 'index.html').read_text(encoding='utf-8')
        rendered = website.build_page(template, 'index.html', self.registry[0], self.registry, self.catalog)
        self.assertIn('rel="canonical" href="https://kiteretsu903.github.io/pick-via/"', rendered)
        self.assertIn('property="og:url" content="https://kiteretsu903.github.io/pick-via/"', rendered)
        self.assertIn('hreflang="en" href="https://kiteretsu903.github.io/pick-via/"', rendered)
        self.assertIn('hreflang="x-default" href="https://kiteretsu903.github.io/pick-via/"', rendered)
        self.assertIn('pickvia-locale', rendered)
        self.assertIn('<option value="./" data-locale="en" lang="en" dir="ltr" selected>', rendered)
        self.assertIn('<option value="ar/" data-locale="ar" lang="ar" dir="rtl">', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/hero-wide-dark.webp"', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/browser-chooser-dark.webp"', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/rules-settings-dark.webp"', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/mail-chooser-dark.webp"', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/file-chooser-dark.webp"', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/files-settings-dark.webp"', rendered)
        self.assertIn('class="art-dark" src="assets/screenshots/en/settings-dark.webp"', rendered)
        self.assertIn('property="og:image" content="https://kiteretsu903.github.io/pick-via/assets/og-card.jpg"', rendered)
        self.assertIn('name="google-site-verification" content="pEFco5X_I4OcT6L19vxsAsnzuTBSjLynLnZBP5qpKx4"', rendered)
        self.assertIn('name="twitter:card" content="summary_large_image"', rendered)
        self.assertIn('<link rel="icon" href="favicon.ico" sizes="any" />', rendered)
        self.assertIn('<link rel="icon" type="image/png" sizes="192x192" href="favicon.png" />', rendered)
        self.assertIn('<link rel="apple-touch-icon" sizes="180x180" href="apple-touch-icon.png" />', rendered)
        self.assertIn('theme.js?v=', rendered)
        self.assertIn('home.js?v=', rendered)
        self.assertNotIn('demo.js', rendered)

        schemas = [json.loads(m) for m in re.findall(r'<script type="application/ld\+json">(.*?)</script>', rendered, re.DOTALL)]
        by_type = {item['@type']: item for item in schemas}
        self.assertIn('SoftwareApplication', by_type)
        self.assertIn('WebSite', by_type)
        self.assertEqual(by_type['WebSite']['name'], 'PickVia')
        self.assertEqual(by_type['WebSite']['url'], 'https://kiteretsu903.github.io/pick-via/')
        data = by_type['SoftwareApplication']
        self.assertEqual(data['name'], 'PickVia')
        self.assertEqual(data['url'], 'https://kiteretsu903.github.io/pick-via/')
        info = plistlib.loads((website.ROOT / 'Support/Info.plist').read_bytes())
        self.assertEqual(data['softwareVersion'], info['CFBundleShortVersionString'])
        installer = tomllib.loads((website.ROOT / 'release.toml').read_text())['packaging']['latest_dmg_url']
        self.assertEqual(data['downloadUrl'], installer)
        self.assertEqual(data['installUrl'], installer)
        self.assertEqual([url for url in website.PageReferences(rendered).references if url.endswith('.dmg')],
                         [installer] * 3)
        self.assertEqual(data['offers']['price'], '0')

    def test_first_changelog_entry_links_to_current_release(self):
        template = (website.CATALOGS / 'templates' / 'changelog.html').read_text(encoding='utf-8')
        rendered = website.build_page(template, 'changelog.html', self.registry[0], self.registry, self.catalog)
        info = plistlib.loads((website.ROOT / 'Support/Info.plist').read_bytes())
        first = next(url for url in website.PageReferences(rendered).references if '/releases/tag/' in url)
        self.assertEqual(first, f"https://github.com/kiteretsu903/pick-via/releases/tag/v{info['CFBundleShortVersionString']}")

    def test_legacy_en_redirect_stub(self):
        stub_home = website.build_redirect('index.html')
        self.assertIn('name="robots" content="noindex"', stub_home)
        self.assertIn('rel="canonical" href="https://kiteretsu903.github.io/pick-via/"', stub_home)
        self.assertIn('content="0; url=../"', stub_home)
        self.assertIn("location.replace('../' + location.search + location.hash);", stub_home)

        stub_features = website.build_redirect('features.html')
        self.assertIn('rel="canonical" href="https://kiteretsu903.github.io/pick-via/features.html"', stub_features)
        self.assertIn('content="0; url=../features.html"', stub_features)
        self.assertIn("location.replace('../features.html' + location.search + location.hash);", stub_features)

    def test_features_page_renders_faq_json_ld_and_locale_fallback(self):
        template = (website.CATALOGS / 'templates' / 'features.html').read_text(encoding='utf-8')
        with tempfile.TemporaryDirectory() as tmp:
            site_dir = Path(tmp)
            assets_dir = site_dir / 'assets'
            assets_dir.mkdir()
            for name in ('site.css', 'localization.css', 'theme.js', 'localization.js'):
                (assets_dir / name).write_bytes(b'')
            rendered = website.build_page(
                template, 'features.html', self.registry[0], self.registry, self.catalog,
                site_dir=site_dir, available_codes={'en'},
            )
        self.assertIn('rel="canonical" href="https://kiteretsu903.github.io/pick-via/features.html"', rendered)
        self.assertIn('hreflang="x-default" href="https://kiteretsu903.github.io/pick-via/features.html"', rendered)
        self.assertIn('<option value="features.html" data-locale="en" lang="en" dir="ltr" selected>', rendered)
        self.assertIn('<option value="ar/" data-locale="ar" lang="ar" dir="rtl">', rendered)
        self.assertNotIn('hreflang="ar"', rendered)
        self.assertIn('pickvia-locale', rendered)
        self.assertNotIn('"@type":"WebSite"', rendered)
        self.assertIn('theme.js?v=', rendered)
        self.assertNotIn('home.js', rendered)

        match = re.search(r'<script type="application/ld\+json">(.*?)</script>', rendered, re.DOTALL)
        self.assertIsNotNone(match)
        data = json.loads(match.group(1))
        self.assertEqual(data['@type'], 'FAQPage')
        self.assertEqual(len(data['mainEntity']), 5)

    def test_selector_preserves_secondary_page_on_root_and_localized(self):
        template = (website.CATALOGS / 'templates' / 'terms.html').read_text(encoding='utf-8')
        rendered_en = website.build_page(template, 'terms.html', self.registry[0], self.registry, self.catalog)
        self.assertIn('<option value="terms.html" data-locale="en" lang="en" dir="ltr" selected>', rendered_en)
        self.assertIn('<option value="ar/terms.html" data-locale="ar" lang="ar" dir="rtl">', rendered_en)
        self.assertIn('src="assets/icon.png"', rendered_en)
        self.assertIn('hreflang="ar" href="https://kiteretsu903.github.io/pick-via/ar/terms.html"', rendered_en)
        self.assertIn('hreflang="x-default" href="https://kiteretsu903.github.io/pick-via/terms.html"', rendered_en)
        self.assertIn('pickvia-locale', rendered_en)

        rendered_ar = website.build_page(template, 'terms.html', self.registry[1], self.registry, self.catalog)
        self.assertIn('<option value="../terms.html" data-locale="en" lang="en" dir="ltr">', rendered_ar)
        self.assertIn('<option value="../ar/terms.html" data-locale="ar" lang="ar" dir="rtl" selected>', rendered_ar)
        self.assertNotIn('pickvia-locale', rendered_ar)

    def test_all_12_homepage_titles_are_concise_and_em_dash_free(self):
        cjk = {'ja', 'ko', 'zh-Hans', 'zh-Hant'}
        for path in sorted(website.CATALOGS.glob('*.json')):
            code = path.stem
            title = html.unescape(website.read_json(path)['index.title.001'])
            self.assertNotIn('\u2014', title, code)
            self.assertNotIn('\u00b7', title, code)
            limit = 34 if code in cjk else 58
            self.assertLessEqual(len(title), limit, f'{code}: {len(title)} > {limit}: {title}')


if __name__ == '__main__':
    unittest.main()
