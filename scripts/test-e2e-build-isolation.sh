#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")/.."
zsh scripts/build-app.sh >/dev/null
zsh scripts/build-app.sh --e2e >/dev/null

normal="build/PickVia.app/Contents"
e2e="build-e2e/PickVia E2E.app/Contents"
test "$(plutil -extract CFBundleIdentifier raw -o - "$normal/Info.plist")" = dev.bozhenpeng.PickVia
test "$(plutil -extract CFBundleIdentifier raw -o - "$e2e/Info.plist")" = dev.bozhenpeng.PickVia.E2E

for name in PickVia PickViaSettings; do
  # Match the automation namespace, including keys and types added by new drivers.
  literals="$(strings "$normal/MacOS/$name")"
  symbols="$(nm -a "$normal/MacOS/$name" | xcrun swift-demangle)"
  if grep -E 'PICKVIA_E2E_|profile-grant\.json' <<< "$literals" ||
     grep -E 'PickVia(Core|Runtime|SettingsUI)?\.(E2E|BrowserLaunch(Provenance|Unproven|Observation|Mechanism))' <<< "$symbols"; then
    print -u2 "Unexpected E2E controls in production $name"
    exit 1
  fi
  literals="$(strings "$e2e/MacOS/$name")"
  grep -Fq PICKVIA_E2E_AUTOMATION_ENABLED <<< "$literals"
  grep -Fq profile-grant.json <<< "$literals"
done

print -r -- "E2E build isolation passed"
