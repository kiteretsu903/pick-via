#!/bin/zsh
set -euo pipefail

e2e_mode=0
while (( $# > 0 )); do
  case "$1" in
    --e2e)
      e2e_mode=1
      shift
      ;;
    -h|--help)
      print -r -- "Usage: zsh scripts/build-app.sh [--e2e]"
      exit 0
      ;;
    *)
      print -u2 -- "Usage: zsh scripts/build-app.sh [--e2e]"
      exit 64
      ;;
  esac
done

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
app_icon="$repo_root/Support/Icons/PickVia.icns"
menu_icon="$repo_root/Support/Icons/PickViaMenuBarTemplate.png"

cd "$repo_root"
sdk_version="$(/usr/bin/xcrun --show-sdk-version)"
[[ -n "$sdk_version" ]] || { print -u2 "Could not determine macOS SDK version."; exit 1; }

if (( e2e_mode )); then
  scratch="$repo_root/.build-e2e"
  app="$repo_root/build-e2e/PickVia E2E.app"
  contents="$app/Contents"
  resources="$contents/Resources"
  frameworks="$contents/Frameworks"

  /usr/bin/swift build -c release \
    --scratch-path "$scratch" \
    -Xswiftc -DPICKVIA_E2E_AUTOMATION \
    -Xswiftc -warnings-as-errors \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 -Xlinker "$sdk_version"

  sparkle_framework="$scratch/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
  if [[ ! -d "$sparkle_framework" ]]; then
    sparkle_framework="$repo_root/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
  fi
  test -d "$sparkle_framework"
  test -s "$app_icon"
  test -s "$menu_icon"

  rm -rf "$app"
  mkdir -p "$contents/MacOS" "$resources" "$frameworks"
  cp "$scratch/release/PickVia" "$contents/MacOS/PickVia"
  cp "$scratch/release/PickViaSettings" "$contents/MacOS/PickViaSettings"
  /usr/bin/ditto "$sparkle_framework" "$frameworks/Sparkle.framework"
  chmod +x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
  cp "$app_icon" "$resources/PickVia.icns"
  cp "$menu_icon" "$resources/PickViaMenuBarTemplate.png"

  /usr/bin/python3 -c '
import plistlib, sys
values = plistlib.loads(open(sys.argv[1], "rb").read())
values["CFBundleIdentifier"] = "dev.bozhenpeng.PickVia.E2E"
values["CFBundleName"] = "PickVia E2E"
values["PickViaE2EAutomation"] = True
values["PickViaE2EAutomationMarker"] = "PICKVIA_E2E_AUTOMATION_ENABLED"
values["SUEnableAutomaticChecks"] = False
open(sys.argv[2], "wb").write(plistlib.dumps(values, fmt=plistlib.FMT_XML, sort_keys=True))
' "$repo_root/Support/Info.plist" "$contents/Info.plist"

  /bin/zsh "$repo_root/scripts/build-app-intents.sh" "$resources"
  signing_identity="-"
else
  app="$repo_root/build/PickVia.app"
  contents="$app/Contents"
  resources="$contents/Resources"
  frameworks="$contents/Frameworks"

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

  python3 scripts/l10n.py generate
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
  python3 scripts/l10n.py embed "$app"
  /bin/zsh scripts/build-app-intents.sh "$resources"
  chmod +x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
  /usr/bin/strip -x "$contents/MacOS/PickVia" "$contents/MacOS/PickViaSettings"
fi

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
