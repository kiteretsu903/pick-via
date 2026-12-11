#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
normal_app="$repo_root/build/PickVia.app"
e2e_app="$repo_root/build-e2e/PickVia E2E.app"
normal_executable="$normal_app/Contents/MacOS/PickVia"
e2e_executable="$e2e_app/Contents/MacOS/PickVia"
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
  PickVia.E2EChooserPresenter
  PickVia.E2EControl
  PickVia.E2EProfileGrantError
  PickVia.E2EProfileGrantInstaller
  PickVia.E2EProfileGrantManifest
  PickVia.E2ELaunchProvenanceOutcome
  PickVia.E2ELaunchProvenanceRecord
  PickVia.E2EStatusWriter
  PickVia.E2ELaunchProvenanceWriter
  PickVia.E2EAutomationMarker
  PickVia.E2EEphemeralPreferences
  PickViaCore.BrowserLaunchProvenanceContext
  PickViaCore.BrowserLaunchProvenanceEvent
  PickViaCore.BrowserLaunchProvenanceSinking
  PickViaCore.BrowserLaunchUnprovenObservationError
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

zsh "$repo_root/scripts/build-app.sh" >/dev/null
zsh "$repo_root/scripts/build-e2e-app.sh" >/dev/null

test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$normal_app/Contents/Info.plist")" = \
  "dev.bozhenpeng.PickVia"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$e2e_app/Contents/Info.plist")" = \
  "dev.bozhenpeng.PickVia.E2E"

! binary_contains "$normal_executable" "$marker"
binary_contains "$e2e_executable" "$marker"

for key in "${environment_keys[@]}"; do
  ! binary_contains "$normal_executable" "$key"
  binary_contains "$e2e_executable" "$key"
done

normal_symbols="$tmp_root/normal-symbols.txt"
e2e_symbols="$tmp_root/e2e-symbols.txt"
nm -a "$normal_executable" 2>/dev/null | xcrun swift-demangle > "$normal_symbols"
nm -a "$e2e_executable" 2>/dev/null | xcrun swift-demangle > "$e2e_symbols"

for type_name in "${e2e_types[@]}"; do
  ! grep -Fq "$type_name" "$normal_symbols"
  grep -Fq "$type_name" "$e2e_symbols"
done

for literal in "${e2e_literals[@]}"; do
  ! binary_contains "$normal_executable" "$literal"
  binary_contains "$e2e_executable" "$literal"
done

print -r -- "E2E build isolation passed"
