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
use_diskutil_image=0
if /usr/sbin/diskutil image --help >/dev/null 2>&1; then
  use_diskutil_image=1
fi

detach_image() {
  if (( use_diskutil_image )); then
    /usr/sbin/diskutil eject "$mount_point" >/dev/null
  else
    /usr/bin/hdiutil detach "$mount_point" >/dev/null
  fi
}

cleanup() {
  if (( mounted )); then
    if ! detach_image; then
      print -u2 -- "Could not detach $mount_point; kept $work."
      return
    fi
  fi
  /bin/rm -rf "$work"
}
trap cleanup EXIT

mkdir "$mount_point"
if (( use_diskutil_image )); then
  /usr/sbin/diskutil image attach "$image" --readOnly --nobrowse --mountPoint "$mount_point" >/dev/null
else
  /usr/bin/hdiutil attach "$image" -readonly -nobrowse -mountpoint "$mount_point" >/dev/null
fi
mounted=1
mounted_app="$mount_point/PickVia.app"
test -x "$mounted_app/Contents/MacOS/PickVia"
test ! -e "$mount_point/Applications"
test ! -L "$mount_point/Applications"
test -f "$mount_point/.background/dmg-background.tiff"
/usr/bin/python3 -c '
import hashlib, os, sys
from pathlib import Path

def snapshot(root: Path) -> dict[str, tuple[str, str]]:
    items = {}
    for current, dirs, files in os.walk(root, followlinks=False):
        cur = Path(current)
        for name in sorted(dirs + files):
            path = cur / name
            rel = path.relative_to(root).as_posix()
            if path.is_symlink():
                items[rel] = ("symlink", os.readlink(path))
            elif path.is_dir():
                items[rel] = ("dir", "")
            else:
                items[rel] = ("file", hashlib.sha256(path.read_bytes()).hexdigest())
    return items

left, right = Path(sys.argv[1]), Path(sys.argv[2])
assert snapshot(left) == snapshot(right), "Mounted app does not match source app"
' "$app" "$mounted_app"
/usr/bin/codesign --verify --deep --strict "$mounted_app"
detach_image
mounted=0

(
  cd "${image:h}"
  /usr/bin/shasum -a 256 -- "${image:t}" > "${image:t}.sha256"
  /usr/bin/shasum -a 256 -c -- "${image:t}.sha256"
)
print -r -- "Mounted app matches the source; checksum verified: ${image}.sha256"
