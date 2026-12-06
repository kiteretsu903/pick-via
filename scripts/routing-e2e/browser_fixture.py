#!/usr/bin/env python3
"""Prepare isolated Firefox profiles and verify receiving process identity."""

import argparse
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import time

from fixture import fixture_processes, verify_running_fixture
from fixture import APP
from fixture import signed_candidate

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "browser-e2e"))
from pickvia_e2e_driver import (
    _ProcessDisappeared,
    _darwin_process_identity,
    _derived_profile_target_id,
    _terminate_exact_browser_process,
    _validate_running_browser_code,
    process_invocation,
)


FIREFOX = Path("/Applications/Firefox.app")
BUNDLE_ID = "org.mozilla.firefox"
EXECUTABLE = FIREFOX / "Contents/MacOS/firefox"
PREFIX = "pickvia-e2e-browser-fixture-"
RELATIVE_ROOT = Path("profiles/firefox")
DEFAULT_PROFILE_ROOT = Path("Library/Application Support/Firefox")
PROFILE_NAME = "PickVia E2E"


def prepare(*, browser_level=False):
    root = Path(tempfile.mkdtemp(prefix=PREFIX, dir="/private/tmp"))
    os.umask(0o077)
    if browser_level:
        # Precreate the standard directories without macOS's inherited deny-delete ACL.
        (root / "Downloads").mkdir(mode=0o700)
        (root / "Library" / "Application Support").mkdir(mode=0o700, parents=True)
        (root / "Library" / "Caches").mkdir(mode=0o700)
    else:
        prepare_named_profile(root)
    os.mkfifo(root / "status.fifo", 0o600)
    os.mkfifo(root / "provenance.fifo", 0o600)
    print(root)


def prepare_named_profile(root, *, bundle=BUNDLE_ID):
    profile_root = root / RELATIVE_ROOT
    profile = profile_root / PROFILE_NAME
    profile.mkdir(parents=True)
    (profile_root / "profiles.ini").write_text(
        f"[Profile0]\nName={PROFILE_NAME}\nIsRelative=1\nPath={PROFILE_NAME}\n", encoding="utf-8")
    (profile / "user.js").write_text(
        'user_pref("browser.shell.checkDefaultBrowser", false);\n'
        'user_pref("browser.startup.page", 0);\n'
        'user_pref("datareporting.healthreport.uploadEnabled", false);\n', encoding="utf-8")
    (root / "profile-grant.json").write_text(json.dumps({
        "schemaVersion": 1, "bundleIdentifier": bundle,
        "strategy": "firefox", "relativeRoot": str(RELATIVE_ROOT),
    }), encoding="utf-8")


def validate(root):
    if root.parent != Path("/private/tmp") or not root.name.startswith(PREFIX) \
            or root.resolve(strict=True) != root or root.stat().st_uid != os.getuid() \
            or root.stat().st_mode & 0o077:
        raise ValueError("Use a private root from browser_fixture.py prepare.")


def verify_browser_home(root, *, fresh=False):
    validate(root)
    for directory in (root / "Downloads", root / "Library", (root / DEFAULT_PROFILE_ROOT).parent,
                      root / "Library" / "Caches"):
        if (not directory.is_dir() or directory.resolve(strict=True) != directory
                or directory.stat().st_uid != os.getuid() or directory.stat().st_mode & 0o077):
            raise RuntimeError("Expected physical, private macOS directories in the disposable home.")
    if os.path.lexists(root / "profile-grant.json") or os.path.lexists(root / RELATIVE_ROOT.parent):
        raise RuntimeError("Use the browser-level fixture without a named profile or grant.")
    if fresh and any(os.path.lexists(path) for path in (
        root / DEFAULT_PROFILE_ROOT, root / "Library" / "Caches" / "Firefox",
        root / "Library" / "Caches" / "Mozilla",
    )):
        raise RuntimeError("Use a fresh home before starting the browser-level Firefox sequence.")


def firefox_processes():
    listing = subprocess.check_output(["/bin/ps", "-Aww", "-o", "uid=,pid=,ucomm="], text=True)
    receivers = []
    for line in listing.splitlines():
        fields = line.split()
        if len(fields) != 3 or fields[0] != str(os.getuid()) or fields[2] != EXECUTABLE.name:
            continue
        try:
            identity = _darwin_process_identity(int(fields[1]))
        except _ProcessDisappeared:
            continue
        if identity.executable == EXECUTABLE:
            receivers.append(identity)
    return receivers


def target_id(root, mode):
    # Keep Foundation's persisted spelling even while a test moves the physical profile aside.
    identity_root = Path("/tmp") / root.relative_to("/private/tmp") / RELATIVE_ROOT
    return _derived_profile_target_id(BUNDLE_ID, "firefox", identity_root, mode)


def verify_receiver_host(root, app, mode, *, browser_level=False):
    pid = verify_running_fixture(root, app=app, policy_fixtures=False)
    _, environment = process_invocation(pid)
    expected = {
        "PICKVIA_E2E_SUPPORT_DIR": str(root),
        "PICKVIA_E2E_MANUAL_UI": "1",
        "PICKVIA_E2E_POLICY_FIXTURES": "0",
        "PICKVIA_E2E_BUNDLE_ID": BUNDLE_ID,
        "PICKVIA_E2E_MODE": mode,
        "PICKVIA_E2E_TARGET_ID": f"{BUNDLE_ID}||{mode}" if browser_level else target_id(root, mode),
    }
    if browser_level:
        expected["CFFIXED_USER_HOME"] = str(root)
    if any(environment.get(key) != value for key, value in expected.items()):
        raise RuntimeError("The live PickVia instance is outside this exact Firefox fixture.")
    return pid


def launch(root, app, *, mode, browser_level=False):
    if fixture_processes() or firefox_processes():
        raise RuntimeError("Close existing PickVia E2E and Firefox sessions before starting the fixture.")
    if browser_level:
        verify_browser_home(root, fresh=True)
    environment = {
        "PICKVIA_E2E_TARGET_ID": f"{BUNDLE_ID}||{mode}" if browser_level else target_id(root, mode),
        "PICKVIA_E2E_BUNDLE_ID": BUNDLE_ID,
        "PICKVIA_E2E_MODE": mode,
        "PICKVIA_E2E_SESSION_NONCE": secrets.token_hex(16),
        "PICKVIA_E2E_REQUEST_NONCE": secrets.token_hex(16),
        "PICKVIA_E2E_SUPPORT_DIR": str(root),
        "PICKVIA_E2E_STATUS_FIFO": str(root / "status.fifo"),
        "PICKVIA_E2E_PROVENANCE_FIFO": str(root / "provenance.fifo"),
        "PICKVIA_E2E_MANUAL_UI": "1",
        "PICKVIA_E2E_POLICY_FIXTURES": "0",
        "CFFIXED_USER_HOME": str(root),
    }
    command = ["/usr/bin/open", "-n", "-a", str(app), "--stderr", str(root / "app-stderr.log")]
    for key, value in environment.items():
        command.extend(["--env", f"{key}={value}"])
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)
    subprocess.run(command, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("prepare", "launch"))
    parser.add_argument("root", nargs="?", type=Path)
    parser.add_argument("--team-app", type=Path)
    parser.add_argument("--team-id")
    parser.add_argument("--mode", choices=("normal", "private"), default="normal")
    parser.add_argument("--browser-level", action="store_true")
    args = parser.parse_args()
    if args.browser_level and (args.stage not in ("prepare", "launch") or args.team_app):
        parser.error("Use --browser-level to prepare or launch the isolated chooser fixture.")
    if args.stage == "prepare":
        prepare(browser_level=args.browser_level)
        return
    if args.root is None or bool(args.team_app) != bool(args.team_id):
        parser.error("Pass the fixture ROOT, and both signing options when using a signed copy.")
    validate(args.root)
    app = APP
    if args.team_app:
        app = signed_candidate(args.team_app, args.team_id)[0]
    if args.stage == "launch":
        launch(args.root, app, mode=args.mode, browser_level=args.browser_level)
        return



if __name__ == "__main__":
    main()
