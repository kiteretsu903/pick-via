#!/bin/zsh
set -euo pipefail

app="${1:-build/PickVia.app}"
plist="$app/Contents/Info.plist"
executable="$app/Contents/MacOS/PickVia"
helper_executable="$app/Contents/MacOS/PickViaSettings"

test -x "$executable"
test -x "$helper_executable"
if /usr/bin/otool -L "$executable" | /usr/bin/grep -q 'SwiftUI\.framework'; then
  print -u2 -- "Unexpected SwiftUI linkage in resident PickVia binary"
  exit 1
fi
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "dev.bozhenpeng.PickVia"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")" = "14.0"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$plist")" = "true"

test "$(plutil -extract CFBundleURLTypes raw -o - "$plist")" -eq 3
test "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes raw -o - "$plist")" -eq 2
scheme0="$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw -o - "$plist")"
scheme1="$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.1 raw -o - "$plist")"
test "$scheme0:$scheme1" = "http:https" || test "$scheme0:$scheme1" = "https:http"
test "$(plutil -extract CFBundleURLTypes.1.CFBundleURLSchemes raw -o - "$plist")" -eq 1
test "$(plutil -extract CFBundleURLTypes.1.CFBundleURLSchemes.0 raw -o - "$plist")" = "mailto"
test "$(plutil -extract CFBundleURLTypes.2.CFBundleURLSchemes raw -o - "$plist")" -eq 1
test "$(plutil -extract CFBundleURLTypes.2.CFBundleURLSchemes.0 raw -o - "$plist")" = "pickvia"
test "$(plutil -extract NSUserActivityTypes raw -o - "$plist")" -eq 1
test "$(plutil -extract NSUserActivityTypes.0 raw -o - "$plist")" = "NSUserActivityTypeBrowsingWeb"
/usr/bin/python3 -c '
import plistlib, sys
doc_types = plistlib.loads(open(sys.argv[1], "rb").read())["CFBundleDocumentTypes"]
assert doc_types
non_wildcard = set()
saw_data = False
for entry in doc_types:
    assert entry["CFBundleTypeRole"] == "Viewer"
    assert entry["LSHandlerRank"] == "Alternate"
    utis = entry["LSItemContentTypes"]
    assert utis
    if "public.data" in utis:
        assert utis == ["public.data"]
        saw_data = True
    else:
        non_wildcard.update(utis)
assert saw_data
assert {"com.adobe.pdf", "public.text", "public.image", "public.audio", "public.movie", "public.archive"} <= non_wildcard
' "$plist"

resources="$app/Contents/Resources"
test -s "$resources/Metadata.appintents/version.json"
for intent in PickViaOpenBrowserURL PickViaOpenMailURL; do
  test "$(plutil -extract "actions.$intent.identifier" raw -o - "$resources/Metadata.appintents/extract.actionsdata")" = "$intent"
done
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$plist")" = "PickVia"
test -s "$resources/PickVia.icns"
test -s "$resources/PickViaMenuBarTemplate.png"
test "$(sips -g pixelWidth "$resources/PickViaMenuBarTemplate.png" | awk '/pixelWidth/ {print $2}')" = "44"
test "$(sips -g pixelHeight "$resources/PickViaMenuBarTemplate.png" | awk '/pixelHeight/ {print $2}')" = "44"

test ! -e "$app/Contents/Helpers"
test ! -e "$app/Contents/PlugIns"
test -d "$app/Contents/Frameworks/Sparkle.framework"
test -s "$resources/Sparkle-LICENSE.txt"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/bin/python3 -c '
import plistlib, sys
info = plistlib.loads(open(sys.argv[1], "rb").read())
assert info["SUFeedURL"] == "https://kiteretsu903.github.io/pick-via/appcast.xml"
assert info.get("SUPublicEDKey")
assert info["SUEnableAutomaticChecks"] is True
assert info["SUEnableSystemProfiling"] is False
assert info["SUAutomaticallyUpdate"] is False
assert info["SUAllowsAutomaticUpdates"] is False
assert info["SUVerifyUpdateBeforeExtraction"] is True
assert info["SURequireSignedFeed"] is True
assert info["SURequireFeedBundleIdentifier"] is True
' "$plist"
test -n "$(plutil -extract NSAppleEventsUsageDescription raw -o - "$plist")"
/usr/bin/codesign --display --entitlements - --xml "$app" 2>/dev/null | /usr/bin/python3 -c \
  'import plistlib, sys; assert plistlib.loads(sys.stdin.buffer.read())["com.apple.security.automation.apple-events"] is True'

# Production bundles must not contain the manual E2E chooser controls.
if /usr/bin/strings "$executable" "$helper_executable" | /usr/bin/grep -E 'Open Local E2E Test Page|Continue Handoff Fixture' >/dev/null; then
  print -u2 -- "Unexpected E2E controls in production app"
  exit 1
fi
print -r -- "Production bundle smoke checks passed"
