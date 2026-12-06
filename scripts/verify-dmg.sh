#!/bin/zsh
set -euo pipefail

if (( $# != 2 )); then
  print -u2 -- "Usage: zsh scripts/verify-dmg.sh <source-app> <disk-image>"
  exit 64
fi

app="$1"
image="$2"
test -d "$app"
test -f "$image"
/usr/bin/hdiutil verify "$image"

work="$(mktemp -d /private/tmp/pickvia-dmg-verify.XXXXXX)"
mount_point="$work/mount"
mounted=0

cleanup() {
  if (( mounted )); then
    if ! /usr/bin/hdiutil detach "$mount_point"; then
      print -u2 -- "Could not detach $mount_point; kept $work."
      return
    fi
  fi
  /bin/rm -rf "$work"
}
trap cleanup EXIT

mkdir "$mount_point"
/usr/bin/hdiutil attach "$image" -readonly -nobrowse -mountpoint "$mount_point"
mounted=1
mounted_app="$mount_point/PickVia.app"
test -x "$mounted_app/Contents/MacOS/PickVia"
/usr/bin/diff -qr "$app" "$mounted_app"
/usr/bin/codesign --verify --strict "$mounted_app"
/usr/bin/hdiutil detach "$mount_point"
mounted=0

(
  cd "${image:h}"
  /usr/bin/shasum -a 256 -- "${image:t}" > "${image:t}.sha256"
  /usr/bin/shasum -a 256 -c -- "${image:t}.sha256"
)
print -r -- "Mounted app matches the source; checksum verified: ${image}.sha256"
