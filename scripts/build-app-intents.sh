#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
source="$repo_root/Sources/PickVia/Services/PickViaIntents.swift"
output="$1"
work="$(mktemp -d "${TMPDIR:-/tmp}/pickvia-intents.XXXXXX")"
trap '/bin/rm -rf -- "$work"' EXIT

processor="$(xcrun --find appintentsmetadataprocessor)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
triple="$(uname -m)-apple-macosx14.0"
version="$(xcodebuild -version | awk '/Build version/{print $3}')"
print -r -- '["AppIntent","AppEntity","EntityQuery","DynamicOptionsProvider","AppEnum","AppShortcutsProvider"]' > "$work/protocols.json"

# Compile the same declarations in the same module as the linked executable.
xcrun --sdk macosx swiftc -swift-version 6 -parse-as-library -whole-module-optimization -target "$triple" \
  -module-name PickVia -c -emit-const-values -module-cache-path "$work" \
  -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" \
  "$source" -o "$work/Intent.o"
print -r -- "$source" > "$work/source-files"
print -r -- "$work/PickVia.swiftconstvalues" > "$work/const-values"

"$processor" --output "$output" --toolchain-dir "${processor:h:h:h}" --module-name PickVia \
  --sdk-root "$sdk" --xcode-version "$version" --platform-family macOS --deployment-target 14.0 \
  --target-triple "$triple" --source-file-list "$work/source-files" --swift-const-vals-list "$work/const-values"
test -s "$output/Metadata.appintents/extract.actionsdata"
test -s "$output/Metadata.appintents/version.json"
