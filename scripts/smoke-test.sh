#!/bin/zsh
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
exec /usr/bin/python3 - "$repo_root" "$@" <<'PY'
import argparse, json, os, plistlib, secrets, select, subprocess, sys, tempfile, time
from pathlib import Path

repo = Path(sys.argv[1])
parser = argparse.ArgumentParser(prog="zsh scripts/smoke-test.sh")
parser.add_argument("--e2e", action="store_true")
parser.add_argument("app", type=Path, nargs="?")
args = parser.parse_args(sys.argv[2:])
app = args.app or repo / ("build-e2e/PickVia E2E.app" if args.e2e else "build/PickVia.app")
app = app.resolve(strict=True)
contents = app / "Contents"
resources = contents / "Resources"
host = contents / "MacOS/PickVia"
helper = contents / "MacOS/PickViaSettings"
info = plistlib.loads((contents / "Info.plist").read_bytes())

def require(condition, message):
    if not condition:
        raise SystemExit(message)

subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
for binary in (host, helper):
    require(os.access(binary, os.X_OK), f"Missing executable: {binary}")
    literals = subprocess.check_output(["strings", binary])
    if args.e2e:
        require(b"PICKVIA_E2E_AUTOMATION_ENABLED" in literals, f"Missing E2E marker in {binary}")
    else:
        require(not any(key in literals for key in (b"PICKVIA_E2E_", b"E2ECoreChooser", b"E2EControl")),
                f"Unexpected E2E controls in {binary}")

require(info["LSMinimumSystemVersion"] == "14.0" and info["LSUIElement"] is True, "Unexpected app configuration")
schemes = sorted(sorted(entry["CFBundleURLSchemes"]) for entry in info["CFBundleURLTypes"])
require(schemes == [["http", "https"], ["mailto"], ["pickvia"]], f"Unexpected URL registrations: {schemes}")
types = set()
for entry in info["CFBundleDocumentTypes"]:
    utis = entry["LSItemContentTypes"]
    require(entry["CFBundleTypeRole"] == "Viewer" and entry["LSHandlerRank"] == "Alternate" and utis,
            f"Invalid document registration: {entry}")
    require("public.data" not in utis or utis == ["public.data"], "Wildcard must be registered separately")
    types.update(utis)
required = {"public.data", "com.adobe.pdf", "public.text", "public.image", "public.audio", "public.movie", "public.archive"}
require(required <= types, f"Missing document registrations: {required - types}")

require(info["CFBundleIconFile"] == "PickVia" and (resources / "PickVia.icns").stat().st_size, "Missing app icon")
size = subprocess.check_output(["sips", "-g", "pixelWidth", "-g", "pixelHeight", resources / "PickViaMenuBarTemplate.png"], text=True)
require([line.split()[-1] for line in size.splitlines()[1:]] == ["44", "44"], f"Unexpected menu icon size: {size}")
metadata = resources / "Metadata.appintents"
require((metadata / "version.json").stat().st_size, "Empty App Intents version")
actions = json.loads((metadata / "extract.actionsdata").read_bytes())["actions"]
for intent in ("PickViaOpenBrowserURL", "PickViaOpenMailURL"):
    require(actions[intent]["identifier"] == intent, f"Unexpected App Intent: {intent}")
entitlements = subprocess.check_output(["codesign", "--display", "--entitlements", "-", "--xml", app])
require(info["NSAppleEventsUsageDescription"] and
        plistlib.loads(entitlements)["com.apple.security.automation.apple-events"] is True, "Missing Apple Events access")

if not args.e2e:
    require(b"SwiftUI.framework" not in subprocess.check_output(["otool", "-L", host]), "Resident app links SwiftUI")
    require(info["CFBundleIdentifier"] == "dev.bozhenpeng.PickVia", "Wrong production bundle ID")
    require(info["NSUserActivityTypes"] == ["NSUserActivityTypeBrowsingWeb"], "Unexpected user activities")
    require(not (contents / "Helpers").exists() and not (contents / "PlugIns").exists(), "Unexpected bundled helpers")
    require((contents / "Frameworks/Sparkle.framework").is_dir() and (resources / "Sparkle-LICENSE.txt").stat().st_size,
            "Missing Sparkle framework or license")
    require(info["SUFeedURL"] == "https://kiteretsu903.github.io/pick-via/appcast.xml" and info["SUPublicEDKey"],
            "Missing Sparkle key or unexpected feed")
    for key in ("SUEnableAutomaticChecks", "SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"):
        require(info[key] is True, f"{key} must be enabled")
    for key in ("SUEnableSystemProfiling", "SUAutomaticallyUpdate", "SUAllowsAutomaticUpdates"):
        require(info[key] is False, f"{key} must be disabled")
    print("Production bundle smoke checks passed")
    sys.exit(0)

require(info["CFBundleIdentifier"] == "dev.bozhenpeng.PickVia.E2E" and info["CFBundleName"] == "PickVia E2E"
        and info["PickViaE2EAutomation"] is True and info["PickViaE2EAutomationMarker"] == "PICKVIA_E2E_AUTOMATION_ENABLED",
        "Expected the dedicated E2E app")
require({p.name for p in resources.iterdir()} == {"PickVia.icns", "PickViaMenuBarTemplate.png", "Metadata.appintents"},
        "Unexpected E2E resources")

sys.path.insert(0, str(repo / "scripts/routing-e2e"))
from darwin_process import _ProcessDisappeared, _darwin_process_identity, _terminate_exact_browser_process, process_invocation

def running_e2e():
    listing = subprocess.check_output(["ps", "-U", str(os.getuid()), "-o", "pid=,ucomm="], text=True)
    for line in listing.splitlines():
        pid, name = line.rstrip().split(maxsplit=1)
        if name not in ("PickVia", "PickViaSettings"):
            continue
        try:
            identity = _darwin_process_identity(int(pid))
            if identity.executable.resolve() in (host, helper):
                yield identity
        except _ProcessDisappeared:
            continue

require(not any(running_e2e()), "Close the running PickVia E2E before smoke testing.")
with tempfile.TemporaryDirectory(prefix="pickvia-e2e-smoke.", dir="/private/tmp") as directory:
    status = Path(directory) / "status.fifo"
    provenance = Path(directory) / "provenance.fifo"
    os.mkfifo(status, 0o600)
    os.mkfifo(provenance, 0o600)
    session = secrets.token_hex(16)
    env = {
        "PICKVIA_E2E_TARGET_ID": "dev.bozhenpeng.PickVia.E2E.Missing||normal",
        "PICKVIA_E2E_BUNDLE_ID": "dev.bozhenpeng.PickVia.E2E.Missing",
        "PICKVIA_E2E_MODE": "normal",
        "PICKVIA_E2E_SESSION_NONCE": session,
        "PICKVIA_E2E_REQUEST_NONCE": secrets.token_hex(16),
        "PICKVIA_E2E_SUPPORT_DIR": directory,
        "PICKVIA_E2E_STATUS_FIFO": status,
        "PICKVIA_E2E_PROVENANCE_FIFO": provenance,
        "CFFIXED_USER_HOME": directory,
    }
    command = ["open", "-n", "-g", "-a", app]
    for key, value in env.items():
        command.extend(["--env", f"{key}={value}"])
    try:
        with status.open("r+b", buffering=0) as reader, provenance.open("r+b", buffering=0):
            subprocess.run([*command, "https://127.0.0.1/pickvia-e2e-smoke"], check=True, timeout=15)
            require(select.select([reader], [], [], 10)[0], "Timed out waiting for E2E smoke status")
            record = reader.read(4096)
            require(record == f'{{"outcome":"target-missing","session":"{session}"}}\n'.encode(),
                    f"Unexpected E2E smoke status: {record!r}")
    finally:
        for identity in running_e2e():
            try:
                _, process_env = process_invocation(identity.pid)
            except (OSError, ValueError):
                continue
            if process_env.get("PICKVIA_E2E_SESSION_NONCE") == session:
                require(_terminate_exact_browser_process(identity, time.monotonic() + 4),
                        "The E2E smoke process did not stop.")
print("E2E smoke status: target-missing")
PY
