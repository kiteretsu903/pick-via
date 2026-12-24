#!/usr/bin/env python3
"""Corruption and copy-hygiene tests for the aggregate localization contract."""
import importlib.util
import json
import plistlib
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('l10n', Path(__file__).with_name('l10n.py'))
l10n = importlib.util.module_from_spec(spec)
spec.loader.exec_module(l10n)


class CatalogContractTests(unittest.TestCase):
    def test_missing_extra_empty_duplicate_unicode_rejected(self):
        for value in [{}, {'Hello': 'Bonjour', 'extra': 'x'}, {'Hello': ''}, {'Hello': '\ufffd'}, {'Hello': '\ud800'}]:
            with self.assertRaises(ValueError):
                l10n.validate_app('fr', value, {'Hello': 'Hello'})
        with self.assertRaises(ValueError):
            l10n.website.json.loads('{"a":"b","a":"c"}', object_pairs_hook=l10n.website.unique_object)

    def test_daily_mode_allows_missing_non_english_keys_while_rejecting_corruption(self):
        english = {'Hello': 'Hello', 'World': 'World'}
        l10n.validate_app('fr', {'Hello': 'Bonjour'}, english, allow_missing=True)
        with self.assertRaises(ValueError):
            l10n.validate_app('fr', {'Hello': 'Bonjour'}, english, allow_missing=False)
        for bad in [{'Hello': 'Bonjour', 'Extra': 'x'}, {'Hello': ''}, {'Hello': 'Bonjour {0}'}]:
            with self.assertRaises(ValueError):
                l10n.validate_app('fr', bad, english, allow_missing=True)

    def test_generate_app_localizations_release_flag(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'Localization/app').mkdir(parents=True)
            (root / 'Localization/locales.json').write_text(json.dumps([
                {'code': 'en', 'name': 'English', 'dir': 'ltr', 'readme': False},
                {'code': 'fr', 'name': 'Français', 'dir': 'ltr', 'readme': False},
            ]))
            (root / 'Localization/app/en.json').write_text(json.dumps({'Hello': 'Hello', 'New': 'New'}))
            (root / 'Localization/app/fr.json').write_text(json.dumps({'Hello': 'Bonjour'}))
            l10n.generate(root=root, release=False)
            l10n.generate(check=True, root=root, release=False)
            fr_strings = (root / 'Sources/PickViaCore/Resources/fr.lproj/Localizable.strings').read_text()
            self.assertIn('"Hello" = "Bonjour";', fr_strings)
            self.assertNotIn('"New"', fr_strings)
            with self.assertRaises(ValueError):
                l10n.generate(check=True, root=root, release=True)
            (root / 'Localization/app/fr.json').write_text(json.dumps({'Hello': 'Bonjour', 'Extra': 'x'}))
            with self.assertRaises(ValueError):
                l10n.generate(root=root, release=False)

    def test_embed_localizations_populates_bundle_and_cleans_stale_spm_bundle(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'Localization/app').mkdir(parents=True)
            (root / 'Localization/locales.json').write_text(json.dumps([
                {'code': 'en', 'name': 'English', 'dir': 'ltr', 'readme': False},
                {'code': 'fr', 'name': 'Français', 'dir': 'ltr', 'readme': False},
            ]))
            desc_key = 'Allow automation'
            (root / 'Localization/app/en.json').write_text(json.dumps({desc_key: desc_key}))
            (root / 'Localization/app/fr.json').write_text(json.dumps({desc_key: 'Autoriser'}))
            l10n.generate(root=root, release=True)

            app = root / 'PickVia.app'
            (app / 'Contents/Resources/PickVia_PickViaCore.bundle').mkdir(parents=True)
            (app / 'Contents/Info.plist').write_bytes(
                plistlib.dumps({'NSAppleEventsUsageDescription': desc_key})
            )
            l10n.embed(app, root=root)
            self.assertFalse((app / 'Contents/Resources/PickVia_PickViaCore.bundle').exists())
            info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
            self.assertEqual(info['CFBundleLocalizations'], ['en', 'fr'])
            fr_info = plistlib.loads((app / 'Contents/Resources/fr.lproj/InfoPlist.strings').read_bytes())
            self.assertEqual(fr_info['NSAppleEventsUsageDescription'], 'Autoriser')

    def test_interpolation_and_url_corruption_rejected(self):
        for translated in ['Bonjour {1}', 'Bonjour {0', 'Bonjour {name}', 'Bonjour {0} {1}']:
            with self.assertRaises(ValueError):
                l10n.validate_app('fr', {'Hello {0}': translated}, {'Hello {0}': 'Hello {0}'})
        with self.assertRaises(ValueError):
            l10n.validate_app('fr', {'Visit https://example.org': 'Voir https://example.com'}, {'Visit https://example.org': 'Visit https://example.org'})

    def test_app_intent_destination_interpolation_is_preserved(self):
        source = {'Open link in ${destination}': 'Open link in ${destination}'}
        l10n.validate_app('fr', {'Open link in ${destination}': 'Ouvrir le lien dans ${destination}'}, source)
        for value in ['Ouvrir le lien', 'Ouvrir le lien dans ${target}', 'Ouvrir le lien dans {destination}']:
            with self.assertRaises(ValueError):
                l10n.validate_app('fr', {'Open link in ${destination}': value}, source)

    def test_localization_inventory_ignores_argument_text(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            source = root / 'Sources' / 'App'
            source.mkdir(parents=True)
            (source / 'View.swift').write_text('L10n.tr(flag ? "On" : "Off", "Runtime argument")')
            self.assertEqual(l10n.required_literal_keys(root=root), {'On', 'Off'})

    def test_brand_suffixes_and_non_latin_boundaries_are_valid(self):
        l10n.validate_app('fi', {'About PickVia': 'Tietoja PickViasta'}, {'About PickVia': 'About PickVia'})
        l10n.validate_app('ja', {'About PickVia': 'PickViaについて'}, {'About PickVia': 'About PickVia'})
        with self.assertRaises(ValueError):
            l10n.validate_app('fr', {'About PickVia': 'À propos de Safari'}, {'About PickVia': 'About PickVia'})

    def test_readme_command_change_rejected(self):
        source = '# App\n\n```sh\ncommand --safe\n```\n'
        with self.assertRaises(ValueError):
            l10n.readme.validate('fr', source.replace('--safe', '--unsafe'), source)

    def test_readme_copy_hygiene_rejects_middle_dot_and_banned_tokens(self):
        english = (
            '# PickVia\n\n'
            '## Intro\n\nFast routing.\n\n'
            '## Privacy\n\nLocal only.\n\n'
            '## Build locally\n\nDeveloper ID signed build.\n'
        )
        l10n.readme.validate('en', english, english)

        # Middle dot is forbidden everywhere, including Privacy and Build locally.
        for bad in (
            english.replace('Fast routing.', 'Fast · routing.'),
            english.replace('Local only.', 'Local &middot; only.'),
            english.replace('Developer ID signed build.', 'Developer · build.'),
        ):
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, 'middle dot'):
                l10n.readme.validate('en', bad, english)

        # Banned marketing/mistranslation tokens are forbidden outside Privacy and Build locally,
        # including in localized section headings aligned by position with English.
        localized_ok = (
            '# PickVia\n\n'
            '## 概要\n\n選択画面で開きます。\n\n'
            '## プライバシー\n\nPickViaSettings や Signed & notarized の説明。\n\n'
            '## ローカルビルド\n\nDeveloper ID signed ビルド。\n'
        )
        l10n.readme.validate('ja', localized_ok, english)

        for token in (
            'выборщик',
            'チューザー',
            'Dateiauswähler',
            'PickViaSettings',
            'Developer ID signed',
            'Signed & notarized',
            'Signed &amp; notarized',
        ):
            bad_localized = localized_ok.replace('選択画面で開きます。', f'悪い {token} テキスト。')
            with self.subTest(token=token), self.assertRaisesRegex(ValueError, 'forbidden README token'):
                l10n.readme.validate('ja', bad_localized, english)

    def test_readme_link_relocation_preserves_external_destinations(self):
        text = '[Local](docs/a.md) [Web](https://example.org) [Section](#hello) <img src="Support/a.png">'
        output = l10n.readme.relocate(text)
        self.assertIn('(../../docs/a.md)', output)
        self.assertIn('(https://example.org)', output)
        self.assertIn('(#hello)', output)
        self.assertIn('src="../../Support/a.png"', output)


if __name__ == '__main__':
    unittest.main()
