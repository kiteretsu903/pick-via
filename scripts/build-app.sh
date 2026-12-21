#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
app="$repo_root/build/PickVia.app"
contents="$app/Contents"
resources="$contents/Resources"
app_icon="$repo_root/Support/Icons/PickVia.icns"
menu_icon="$repo_root/Support/Icons/PickViaMenuBarTemplate.png"

# Pin a local certificate fingerprint; never silently fall back to ad-hoc signing.
identity_file="$repo_root/.signing-identity"
signing_identity="${PICKVIA_SIGNING_IDENTITY:-}"
if [[ -z "$signing_identity" && -f "$identity_file" ]]; then
  signing_identity="$(<"$identity_file")"
fi
if [[ -z "$signing_identity" ]]; then
  print -u2 "Set PICKVIA_SIGNING_IDENTITY or create .signing-identity with your codesigning certificate SHA-1."
  exit 1
fi
cd "$repo_root"
sdk_version="$(/usr/bin/xcrun --show-sdk-version)"
[[ -n "$sdk_version" ]] || { print -u2 "Could not determine macOS SDK version."; exit 1; }
python3 scripts/generate-app-localizations.py
swift build -c release \
  -Xlinker -dead_strip \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"

test -s "$app_icon"
test -s "$menu_icon"

rm -rf "$app"
mkdir -p "$contents/MacOS" "$resources"
cp "$repo_root/.build/release/PickVia" "$contents/MacOS/PickVia"
cp "$repo_root/.build/release/PickViaSettings" "$contents/MacOS/PickViaSettings"
cp "$repo_root/Support/Info.plist" "$contents/Info.plist"
cp "$app_icon" "$resources/PickVia.icns"
cp "$menu_icon" "$resources/PickViaMenuBarTemplate.png"
python3 scripts/embed-app-localizations.py "$app"
/bin/zsh scripts/build-app-intents.sh "$resources"
chmod +x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
/usr/bin/strip -x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
if [[ "$signing_identity" == - ]]; then
  /usr/bin/codesign --force --entitlements "$repo_root/Support/PickVia.entitlements" --sign - "$contents/MacOS/PickViaSettings"
  /usr/bin/codesign --force --entitlements "$repo_root/Support/PickVia.entitlements" --sign - "$app"
else
  /usr/bin/codesign --force --options runtime --timestamp --entitlements "$repo_root/Support/PickVia.entitlements" --sign "$signing_identity" "$contents/MacOS/PickViaSettings"
  /usr/bin/codesign --force --options runtime --timestamp --entitlements "$repo_root/Support/PickVia.entitlements" --sign "$signing_identity" "$app"
fi
/usr/bin/codesign --verify --strict "$app"

print -r -- "$app"
