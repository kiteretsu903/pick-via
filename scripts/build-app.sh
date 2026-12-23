#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
app="$repo_root/build/PickVia.app"
contents="$app/Contents"
resources="$contents/Resources"
frameworks="$contents/Frameworks"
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
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"

sparkle_framework="$repo_root/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
sparkle_license="$repo_root/.build/artifacts/sparkle/Sparkle/LICENSE"
test -d "$sparkle_framework"
test -s "$sparkle_license"
test -s "$app_icon"
test -s "$menu_icon"

rm -rf "$app"
mkdir -p "$contents/MacOS" "$resources" "$frameworks"
cp "$repo_root/.build/release/PickVia" "$contents/MacOS/PickVia"
cp "$repo_root/.build/release/PickViaSettings" "$contents/MacOS/PickViaSettings"
/usr/bin/ditto "$sparkle_framework" "$frameworks/Sparkle.framework"
cp "$repo_root/Support/Info.plist" "$contents/Info.plist"
cp "$app_icon" "$resources/PickVia.icns"
cp "$menu_icon" "$resources/PickViaMenuBarTemplate.png"
cp "$sparkle_license" "$resources/Sparkle-LICENSE.txt"
python3 scripts/embed-app-localizations.py "$app"
/bin/zsh scripts/build-app-intents.sh "$resources"
chmod +x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
/usr/bin/strip -x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"

sparkle_dst="$frameworks/Sparkle.framework"
sparkle_nested=(
  "$sparkle_dst/Versions/B/XPCServices/Installer.xpc"
  "$sparkle_dst/Versions/B/XPCServices/Downloader.xpc"
  "$sparkle_dst/Versions/B/Autoupdate"
  "$sparkle_dst/Versions/B/Updater.app"
  "$sparkle_dst"
)

if [[ "$signing_identity" == - ]]; then
  for item in "${sparkle_nested[@]}"; do
    /usr/bin/codesign --force --sign - "$item"
  done
  /usr/bin/codesign --force --entitlements "$repo_root/Support/PickVia.entitlements" --sign - "$contents/MacOS/PickViaSettings"
  /usr/bin/codesign --force --entitlements "$repo_root/Support/PickVia.entitlements" --sign - "$app"
else
  for item in "${sparkle_nested[@]}"; do
    /usr/bin/codesign --force --options runtime --timestamp --sign "$signing_identity" "$item"
  done
  /usr/bin/codesign --force --options runtime --timestamp --entitlements "$repo_root/Support/PickVia.entitlements" --sign "$signing_identity" "$contents/MacOS/PickViaSettings"
  /usr/bin/codesign --force --options runtime --timestamp --entitlements "$repo_root/Support/PickVia.entitlements" --sign "$signing_identity" "$app"
fi
/usr/bin/codesign --verify --deep --strict "$app"

print -r -- "$app"
