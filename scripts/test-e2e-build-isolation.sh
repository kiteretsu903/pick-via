#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
normal_app="$repo_root/build/PickVia.app"
e2e_app="$repo_root/build-e2e/PickVia E2E.app"
normal_executable="$normal_app/Contents/MacOS/PickVia"
normal_helper="$normal_app/Contents/MacOS/PickViaSettings"
e2e_executable="$e2e_app/Contents/MacOS/PickVia"
e2e_helper="$e2e_app/Contents/MacOS/PickViaSettings"
marker="PICKVIA_E2E_AUTOMATION_ENABLED"
environment_keys=(
  PICKVIA_E2E_TARGET_ID
  PICKVIA_E2E_BUNDLE_ID
  PICKVIA_E2E_MODE
  PICKVIA_E2E_SESSION_NONCE
  PICKVIA_E2E_REQUEST_NONCE
  PICKVIA_E2E_SUPPORT_DIR
  PICKVIA_E2E_STATUS_FIFO
  PICKVIA_E2E_PROVENANCE_FIFO
)
e2e_types=(
  PickViaRuntime.E2EChooserPresenter
  PickViaRuntime.E2EControl
  PickViaRuntime.E2EProfileGrantError
  PickViaRuntime.E2EProfileGrantInstaller
  PickViaRuntime.E2EProfileGrantManifest
  PickViaRuntime.E2ELaunchProvenanceOutcome
  PickViaRuntime.E2ELaunchProvenanceRecord
  PickViaRuntime.E2EStatusWriter
  PickViaRuntime.E2ELaunchProvenanceWriter
  PickViaRuntime.E2EAutomationMarker
  PickViaRuntime.E2EEphemeralPreferences
  PickViaCore.BrowserLaunchProvenanceContext
  PickViaCore.BrowserLaunchProvenanceEvent
  PickViaCore.BrowserLaunchProvenanceSinking
  PickViaCore.BrowserLaunchUnprovenObservationError
)
helper_e2e_types=(
  PickViaRuntime.E2EControl
  PickViaRuntime.E2EStatusWriter
  PickViaRuntime.E2EAutomationMarker
  PickViaSettingsUI.E2ECoreSettings
  PickViaSettingsUI.E2ECoreOnboarding
  PickViaSettingsUI.E2EBrowserTargetEditing
  PickViaSettingsUI.E2ESafariProfiles
)
e2e_literals=(
  profile-grant.json
)

tmp_root="$(mktemp -d /private/tmp/pickvia-e2e-build-isolation.XXXXXX)"
cleanup() {
  rm -rf -- "$tmp_root"
}
trap cleanup EXIT HUP INT TERM

binary_contains() {
  grep -Fq "$2" < <(strings "$1")
}

assert_not_contains() {
  if binary_contains "$1" "$2"; then
    print -u2 "Unexpected E2E string '$2' found in $1"
    exit 1
  fi
}

assert_symbol_absent() {
  if grep -Fq "$2" "$1"; then
    print -u2 "Unexpected E2E symbol '$2' found in $1"
    exit 1
  fi
}

zsh "$repo_root/scripts/build-app.sh" >/dev/null
zsh "$repo_root/scripts/build-e2e-app.sh" >/dev/null

test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$normal_app/Contents/Info.plist")" = \
  "dev.bozhenpeng.PickVia"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$e2e_app/Contents/Info.plist")" = \
  "dev.bozhenpeng.PickVia.E2E"

assert_not_contains "$normal_executable" "$marker"
assert_not_contains "$normal_helper" "$marker"
binary_contains "$e2e_executable" "$marker"
binary_contains "$e2e_helper" "$marker"

for key in "${environment_keys[@]}"; do
  assert_not_contains "$normal_executable" "$key"
  assert_not_contains "$normal_helper" "$key"
  binary_contains "$e2e_executable" "$key"
  binary_contains "$e2e_helper" "$key"
done

normal_symbols="$tmp_root/normal-symbols.txt"
normal_helper_symbols="$tmp_root/normal-helper-symbols.txt"
e2e_symbols="$tmp_root/e2e-symbols.txt"
e2e_helper_symbols="$tmp_root/e2e-helper-symbols.txt"
nm -a "$normal_executable" 2>/dev/null | xcrun swift-demangle > "$normal_symbols"
nm -a "$normal_helper" 2>/dev/null | xcrun swift-demangle > "$normal_helper_symbols"
nm -a "$e2e_executable" 2>/dev/null | xcrun swift-demangle > "$e2e_symbols"
nm -a "$e2e_helper" 2>/dev/null | xcrun swift-demangle > "$e2e_helper_symbols"

for type_name in "${e2e_types[@]}"; do
  assert_symbol_absent "$normal_symbols" "$type_name"
  assert_symbol_absent "$normal_helper_symbols" "$type_name"
  grep -Fq "$type_name" "$e2e_symbols"
done

for type_name in "${helper_e2e_types[@]}"; do
  assert_symbol_absent "$normal_symbols" "$type_name"
  assert_symbol_absent "$normal_helper_symbols" "$type_name"
  grep -Fq "$type_name" "$e2e_helper_symbols"
done

for literal in "${e2e_literals[@]}"; do
  assert_not_contains "$normal_executable" "$literal"
  assert_not_contains "$normal_helper" "$literal"
  binary_contains "$e2e_executable" "$literal"
  binary_contains "$e2e_helper" "$literal"
done

print -r -- "E2E build isolation passed"
