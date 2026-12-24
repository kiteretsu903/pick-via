#!/bin/zsh
set -euo pipefail

e2e_mode=0
app=""
while (( $# > 0 )); do
  case "$1" in
    --e2e)
      e2e_mode=1
      shift
      ;;
    -h|--help)
      print -r -- "Usage: zsh scripts/smoke-test.sh [--e2e] [app-path]"
      exit 0
      ;;
    -*)
      print -u2 -- "Usage: zsh scripts/smoke-test.sh [--e2e] [app-path]"
      exit 64
      ;;
    *)
      if [[ -n "$app" ]]; then
        print -u2 -- "Usage: zsh scripts/smoke-test.sh [--e2e] [app-path]"
        exit 64
      fi
      app="$1"
      shift
      ;;
  esac
done

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
if (( e2e_mode )); then
  export PATH=/usr/bin:/bin:/usr/sbin:/sbin
  app="${app:-$repo_root/build-e2e/PickVia E2E.app}"
else
  app="${app:-build/PickVia.app}"
fi

plist="$app/Contents/Info.plist"
executable="$app/Contents/MacOS/PickVia"
helper_executable="$app/Contents/MacOS/PickViaSettings"
resources="$app/Contents/Resources"

fail() {
  print -u2 -r -- "$1"
  exit 1
}

binary_contains() {
  /usr/bin/grep -Fq "$2" < <(/usr/bin/strings "$1")
}

test -x "$executable"
test -x "$helper_executable"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")" = "14.0"
test "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$plist")" = "true"

test "$(/usr/bin/plutil -extract CFBundleURLTypes raw -o - "$plist")" -eq 3
test "$(/usr/bin/plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes raw -o - "$plist")" -eq 2
scheme0="$(/usr/bin/plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw -o - "$plist")"
scheme1="$(/usr/bin/plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.1 raw -o - "$plist")"
test "$scheme0:$scheme1" = "http:https" || test "$scheme0:$scheme1" = "https:http"
test "$(/usr/bin/plutil -extract CFBundleURLTypes.1.CFBundleURLSchemes raw -o - "$plist")" -eq 1
test "$(/usr/bin/plutil -extract CFBundleURLTypes.1.CFBundleURLSchemes.0 raw -o - "$plist")" = "mailto"
test "$(/usr/bin/plutil -extract CFBundleURLTypes.2.CFBundleURLSchemes raw -o - "$plist")" -eq 1
test "$(/usr/bin/plutil -extract CFBundleURLTypes.2.CFBundleURLSchemes.0 raw -o - "$plist")" = "pickvia"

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

test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$plist")" = "PickVia"
test -s "$resources/PickVia.icns"
test -s "$resources/PickViaMenuBarTemplate.png"
test "$(/usr/bin/sips -g pixelWidth "$resources/PickViaMenuBarTemplate.png" | /usr/bin/awk '/pixelWidth/ {print $2}')" = "44"
test "$(/usr/bin/sips -g pixelHeight "$resources/PickViaMenuBarTemplate.png" | /usr/bin/awk '/pixelHeight/ {print $2}')" = "44"
test -s "$resources/Metadata.appintents/version.json"
for intent in PickViaOpenBrowserURL PickViaOpenMailURL; do
  test "$(/usr/bin/plutil -extract "actions.$intent.identifier" raw -o - "$resources/Metadata.appintents/extract.actionsdata")" = "$intent"
done
test -n "$(/usr/bin/plutil -extract NSAppleEventsUsageDescription raw -o - "$plist")"
/usr/bin/codesign --display --entitlements - --xml "$app" 2>/dev/null | /usr/bin/python3 -c \
  'import plistlib, sys; assert plistlib.loads(sys.stdin.buffer.read())["com.apple.security.automation.apple-events"] is True'

if (( e2e_mode )); then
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

  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "dev.bozhenpeng.PickVia.E2E"
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$plist")" = "PickVia E2E"
  test "$(/usr/libexec/PlistBuddy -c 'Print :PickViaE2EAutomation' "$plist")" = "true"
  test "$(/usr/libexec/PlistBuddy -c 'Print :PickViaE2EAutomationMarker' "$plist")" = "$marker"

  expected_resources=$'PickVia.icns\nPickViaMenuBarTemplate.png'
  actual_resources="$(/usr/bin/find "$resources" -mindepth 1 -maxdepth 1 -type f -exec /usr/bin/basename {} \; | LC_ALL=C /usr/bin/sort)"
  test "$actual_resources" = "$expected_resources"
  test -z "$(/usr/bin/find "$resources" -mindepth 1 -maxdepth 1 ! -type f ! -name Metadata.appintents -print -quit)"

  binary_contains "$executable" "$marker"
  binary_contains "$helper_executable" "$marker"
  for key in "${environment_keys[@]}"; do
    binary_contains "$executable" "$key"
    binary_contains "$helper_executable" "$key"
  done

  /usr/bin/codesign --verify --strict "$app" || fail "E2E smoke app signature is invalid"

  /usr/bin/python3 - "$repo_root" "$app" <<'PY'
import os, pathlib, secrets, selectors, shutil, signal, subprocess, sys, tempfile, time

repo_root = pathlib.Path(sys.argv[1])
app = pathlib.Path(sys.argv[2]).resolve(strict=True)
executable = (app / "Contents/MacOS/PickVia").resolve(strict=True)
helper_executable = (app / "Contents/MacOS/PickViaSettings").resolve(strict=True)
sys.path.insert(0, os.fspath(repo_root / "scripts/routing-e2e"))
from darwin_process import _ProcessDisappeared, _darwin_process_identity, process_invocation


def running_e2e_pids():
    listing = subprocess.check_output(["/bin/ps", "-Aww", "-o", "uid=,pid=,ucomm="], text=True)
    pids = []
    uid = str(os.getuid())
    for line in listing.splitlines():
        fields = line.split()
        if len(fields) == 3 and fields[0] == uid and fields[2] in ("PickVia", "PickViaSettings"):
            pid = int(fields[1])
            try:
                if _darwin_process_identity(pid).executable.resolve() in (executable, helper_executable):
                    pids.append(pid)
            except (_ProcessDisappeared, OSError):
                pass
    return pids


if running_e2e_pids():
    raise SystemExit("PickVia E2E is already running; close it before running smoke checks.")

root = pathlib.Path(tempfile.mkdtemp(prefix="pickvia-e2e-smoke.", dir="/private/tmp"))
os.chmod(root, 0o700)
status_fifo = root / "status.fifo"
provenance_fifo = root / "provenance.fifo"
os.mkfifo(status_fifo, 0o600)
os.mkfifo(provenance_fifo, 0o600)
status_fd = os.open(status_fifo, os.O_RDONLY | os.O_NONBLOCK)
provenance_fd = os.open(provenance_fifo, os.O_RDONLY | os.O_NONBLOCK)
session_nonce = "smoke_session_" + secrets.token_hex(8)
request_nonce = "smoke_request_" + secrets.token_hex(8)

try:
    env = {
        "PICKVIA_E2E_TARGET_ID": "dev.bozhenpeng.PickVia.E2E.Missing||normal",
        "PICKVIA_E2E_BUNDLE_ID": "dev.bozhenpeng.PickVia.E2E.Missing",
        "PICKVIA_E2E_MODE": "normal",
        "PICKVIA_E2E_SESSION_NONCE": session_nonce,
        "PICKVIA_E2E_REQUEST_NONCE": request_nonce,
        "PICKVIA_E2E_SUPPORT_DIR": os.fspath(root),
        "PICKVIA_E2E_STATUS_FIFO": os.fspath(status_fifo),
        "PICKVIA_E2E_PROVENANCE_FIFO": os.fspath(provenance_fifo),
        "CFFIXED_USER_HOME": os.fspath(root),
    }
    command = ["/usr/bin/open", "-n", "-g", "-a", os.fspath(app)]
    for k, v in env.items():
        command.extend(["--env", f"{k}={v}"])
    command.append("https://127.0.0.1/pickvia-e2e-smoke")
    subprocess.run(command, check=True, timeout=15)

    selector = selectors.DefaultSelector()
    selector.register(status_fd, selectors.EVENT_READ)
    buf = bytearray()
    deadline = time.monotonic() + 10.0
    while b"\n" not in buf and time.monotonic() < deadline:
        for _key, _mask in selector.select(timeout=max(0.05, deadline - time.monotonic())):
            try:
                chunk = os.read(status_fd, 4096)
            except BlockingIOError:
                chunk = b""
            if chunk:
                buf.extend(chunk)
    expected = f'{{"outcome":"target-missing","session":"{session_nonce}"}}\n'.encode("ascii")
    if bytes(buf) != expected:
        raise SystemExit(f"Unexpected E2E smoke status: {bytes(buf)!r}")
finally:
    for pid in running_e2e_pids():
        try:
            _, proc_env = process_invocation(pid)
            if proc_env.get("PICKVIA_E2E_SESSION_NONCE") != session_nonce:
                continue
        except (OSError, ValueError):
            continue
        for signum, wait_s in ((signal.SIGTERM, 4.0), (signal.SIGKILL, 1.0)):
            try:
                os.kill(pid, signum)
            except ProcessLookupError:
                break
            stop_deadline = time.monotonic() + wait_s
            while time.monotonic() < stop_deadline:
                try:
                    os.kill(pid, 0)
                except ProcessLookupError:
                    break
                time.sleep(0.05)
    os.close(status_fd)
    os.close(provenance_fd)
    shutil.rmtree(root, ignore_errors=True)
PY

  print -r -- "E2E smoke status: target-missing"

  if /usr/sbin/spctl --assess --type execute "$app" >/dev/null 2>&1; then
    print -r -- "Gatekeeper assessment: accepted"
  else
    print -r -- "Gatekeeper assessment: not accepted (expected for an ad-hoc signature)"
  fi
else
  if /usr/bin/otool -L "$executable" | /usr/bin/grep -q 'SwiftUI\.framework'; then
    fail "Unexpected SwiftUI linkage in resident PickVia binary"
  fi
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "dev.bozhenpeng.PickVia"
  test "$(/usr/bin/plutil -extract NSUserActivityTypes raw -o - "$plist")" -eq 1
  test "$(/usr/bin/plutil -extract NSUserActivityTypes.0 raw -o - "$plist")" = "NSUserActivityTypeBrowsingWeb"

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

  # Production bundles must not contain E2E automation hooks or markers.
  if /usr/bin/strings "$executable" "$helper_executable" | /usr/bin/grep -E 'PICKVIA_E2E_AUTOMATION_ENABLED|E2ECoreChooser|E2EControl' >/dev/null; then
    fail "Unexpected E2E controls in production app"
  fi
  print -r -- "Production bundle smoke checks passed"
fi
