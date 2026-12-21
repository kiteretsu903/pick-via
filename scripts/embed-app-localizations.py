#!/usr/bin/env python3
"""Embed generated native localization resources into a built macOS app before signing."""
import json
import plistlib
import shutil
import sys
from pathlib import Path
ROOT = Path(__file__).resolve().parent.parent
app = Path(sys.argv[1])
resources = app / 'Contents/Resources'
locales_source = ROOT / 'Localization/locales.json'
registry = json.loads(locales_source.read_text())
english = json.loads((ROOT / 'Localization/app/en.json').read_text())
info_path = app / 'Contents/Info.plist'
info = plistlib.loads(info_path.read_bytes())
info['CFBundleLocalizations'] = [row['code'] for row in registry]
info_path.write_bytes(plistlib.dumps(info, sort_keys=True))
stale_bundle = resources / 'PickVia_PickViaCore.bundle'
if stale_bundle.exists():
    shutil.rmtree(stale_bundle)
shutil.copyfile(locales_source, resources / 'locales.json')
for locale in registry:
    code = locale['code']
    target = resources / f'{code}.lproj/Localizable.strings'
    target.parent.mkdir(parents=True, exist_ok=True)
    source = ROOT / f'Sources/PickViaCore/Resources/{code}.lproj/Localizable.strings'
    shutil.copyfile(source, target)
    catalog = json.loads((ROOT / f'Localization/app/{code}.json').read_text())
    desc_key = info['NSAppleEventsUsageDescription']
    permission = {'NSAppleEventsUsageDescription': catalog.get(desc_key, english[desc_key])}
    (target.parent / 'InfoPlist.strings').write_bytes(plistlib.dumps(permission, fmt=plistlib.FMT_XML))
print(f'Embedded {len(registry)} app locales for the app, App Intents and DuckDuckGo permission description')
