#!/usr/bin/env python3
"""Corruption and copy-hygiene tests for the aggregate localization contract."""
from importlib import import_module
import json
import plistlib
import tempfile
import tomllib
import unittest
from pathlib import Path

import l10n

readme = import_module("localize-readmes")


class CatalogContractTests(unittest.TestCase):
    def test_generate_app_localizations_release_flag(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'Localization/app').mkdir(parents=True)
            (root / 'Localization/locales.json').write_text('[{"code":"en"},{"code":"fr"}]')
            (root / 'Localization/app/en.json').write_text('{"Hello":"Hello","New":"New"}')
            french = root / 'Localization/app/fr.json'
            french.write_text('{"Hello":"Bonjour"}')
            l10n.generate(root=root)
            fr_strings = (root / 'Sources/PickViaCore/Resources/fr.lproj/Localizable.strings').read_text()
            self.assertIn('"Hello" = "Bonjour";', fr_strings)
            self.assertNotIn('"New"', fr_strings)
            with self.assertRaises(ValueError):
                l10n.generate(check=True, root=root, release=True)
            for bad in ['{"Extra":"x"}', '{"Hello":"a","Hello":"b"}', '{"Hello":""}', '{"Hello":"\ufffd"}']:
                french.write_text(bad)
                with self.assertRaises(ValueError):
                    l10n.generate(root=root)

    def test_embed_localized_permission_description(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / 'Localization/app').mkdir(parents=True)
            (root / 'Localization/locales.json').write_text('[{"code":"en"},{"code":"fr"}]')
            desc_key = 'Allow automation'
            (root / 'Localization/app/en.json').write_text(json.dumps({desc_key: desc_key}))
            (root / 'Localization/app/fr.json').write_text(json.dumps({desc_key: 'Autoriser'}))
            l10n.generate(root=root, release=True)

            app = root / 'PickVia.app'
            (app / 'Contents/Resources').mkdir(parents=True)
            (app / 'Contents/Info.plist').write_bytes(
                plistlib.dumps({'NSAppleEventsUsageDescription': desc_key})
            )
            l10n.embed(app, root=root)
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

    def test_readme_downloads_use_latest_installer(self):
        installer = tomllib.loads((l10n.ROOT / 'release.toml').read_text())['packaging']['latest_dmg_url']
        links = readme.contract((l10n.ROOT / 'README.md').read_text())
        self.assertEqual(links['hrefs'][installer], 1)
        self.assertEqual(links['links'][installer], 1)

    def test_readme_command_change_rejected(self):
        source = '# App\n\n```sh\ncommand --safe\n```\n'
        with self.assertRaises(ValueError):
            readme.validate('fr', source.replace('--safe', '--unsafe'), source)

    def test_readme_allows_technical_copy_only_in_translated_technical_sections(self):
        english = '# PickVia\n## Intro\nFast.\n## Privacy\nLocal only.'
        translated = '# PickVia\n## 概要\n選択画面\n## プライバシー\nPickViaSettings'
        readme.validate('ja', translated, english)
        with self.assertRaises(ValueError):
            readme.validate('ja', translated.replace('選択画面', 'チューザー'), english)

    def test_readme_link_relocation_preserves_external_destinations(self):
        text = '[Local](docs/a.md) [Web](https://example.org) [Section](#hello) <img src="Support/a.png">'
        output = readme.relocate(text)
        self.assertIn('(../../docs/a.md)', output)
        self.assertIn('(https://example.org)', output)
        self.assertIn('(#hello)', output)
        self.assertIn('src="../../Support/a.png"', output)


if __name__ == '__main__':
    unittest.main()
