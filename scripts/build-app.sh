#!/bin/zsh
set -euo pipefail

case "${1:-}" in
  --e2e) e2e_mode=1 ;;
  -h|--help) print "Usage: zsh scripts/build-app.sh [--e2e]"; exit 0 ;;
  "") e2e_mode=0 ;;
  *) print -u2 "Usage: zsh scripts/build-app.sh [--e2e]"; exit 64 ;;
esac
(( $# <= 1 )) || { print -u2 "Usage: zsh scripts/build-app.sh [--e2e]"; exit 64; }

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
cd "$repo_root"
sdk_version="$(/usr/bin/xcrun --show-sdk-version)"
signing_identity="${PICKVIA_SIGNING_IDENTITY:-}"
if [[ -z "$signing_identity" && -f .signing-identity ]]; then
  signing_identity="$(<.signing-identity)"
fi
if (( e2e_mode )); then
  scratch="$repo_root/.build-e2e"
  app="$repo_root/build-e2e/PickVia E2E.app"
  # Only the isolated E2E host can run without a configured certificate.
  signing_identity="${signing_identity:--}"
  build=(/usr/bin/swift build --scratch-path "$scratch" -Xswiftc -DPICKVIA_E2E_AUTOMATION -Xswiftc -warnings-as-errors)
else
  scratch="$repo_root/.build"
  app="$repo_root/build/PickVia.app"
  if [[ -z "$signing_identity" ]]; then
    print -u2 "Set PICKVIA_SIGNING_IDENTITY or create .signing-identity with your codesigning certificate SHA-1."
    exit 1
  fi
  python3 scripts/l10n.py generate
  build=(swift build -Xlinker -dead_strip)
fi

"${build[@]}" -c release \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"

sparkle="$scratch/artifacts/sparkle/Sparkle"
contents="$app/Contents"
resources="$contents/Resources"
sparkle_dst="$contents/Frameworks/Sparkle.framework"
rm -rf "$app"
mkdir -p "$contents/MacOS" "$resources" "$contents/Frameworks"
cp "$scratch/release/PickVia" "$scratch/release/PickViaSettings" "$contents/MacOS/"
/usr/bin/ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$sparkle_dst"
cp Support/Icons/PickVia.icns Support/Icons/PickViaMenuBarTemplate.png "$resources/"
cp Support/Info.plist "$contents/Info.plist"

if (( e2e_mode )); then
  /usr/bin/plutil -replace CFBundleIdentifier -string dev.bozhenpeng.PickVia.E2E "$contents/Info.plist"
  /usr/bin/plutil -replace CFBundleName -string "PickVia E2E" "$contents/Info.plist"
  /usr/bin/plutil -insert PickViaE2EAutomation -bool YES "$contents/Info.plist"
  /usr/bin/plutil -insert PickViaE2EAutomationMarker -string PICKVIA_E2E_AUTOMATION_ENABLED "$contents/Info.plist"
  /usr/bin/plutil -replace SUEnableAutomaticChecks -bool NO "$contents/Info.plist"
else
  cp "$sparkle/LICENSE" "$resources/Sparkle-LICENSE.txt"
  python3 scripts/l10n.py embed "$app"
  /usr/bin/strip -x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
fi
/bin/zsh scripts/build-app-intents.sh "$resources"

sign=(/usr/bin/codesign --force --sign "$signing_identity")
if [[ "$signing_identity" != - ]]; then
  sign+=(--options runtime --timestamp)
fi
for item in "$sparkle_dst/Versions/B/XPCServices/Installer.xpc" \
            "$sparkle_dst/Versions/B/XPCServices/Downloader.xpc" \
            "$sparkle_dst/Versions/B/Autoupdate" "$sparkle_dst/Versions/B/Updater.app" "$sparkle_dst"; do
  "${sign[@]}" "$item"
done
"${sign[@]}" --entitlements Support/PickVia.entitlements "$contents/MacOS/PickViaSettings"
"${sign[@]}" --entitlements Support/PickVia.entitlements "$app"
/usr/bin/codesign --verify --deep --strict "$app"
print -r -- "$app"
