#!/usr/bin/env python3
"""Verify Developer Edition's named Normal and Private receiver generations."""

import argparse
from contextlib import closing
from hashlib import sha256
import json
import os
from pathlib import Path
from secrets import token_hex
import sqlite3
import subprocess
import sys
import time

from browser_fixture import PROFILE_NAME, RELATIVE_ROOT, prepare_named_profile
from firefox_private import PRIVATE_SEQUENCE, check_receipts, url, verified_profile_identity
from fixture import fixture_processes, verify_running_fixture
from fixture import APP
from fixture import stop_fixture
from source_app import wait_until

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "browser-e2e"))
from pickvia_e2e_driver import (
    DriverConfig, DriverDependencies, _TaskRootOwner, _browser_static_identity, _darwin_process_identity,
    _derived_profile_target_id, _make_task_root, _proved_receivers_are_absent,
    _snapshot_exact_browser_processes, _terminate_exact_browser_process,
    _validate_running_browser_code, process_invocation, run_driver,
)


BUNDLE = "org.mozilla.firefoxdeveloperedition"
APP_NAME = "Firefox Developer Edition.app"
REQUIREMENT = f'anchor apple generic and identifier "{BUNDLE}" and certificate leaf[subject.OU] = "43AQ936H96"'


def verified_copy(browser):
    if (browser.resolve(strict=True) != browser or browser.name != APP_NAME
            or browser.parent.parent != APP.parent.resolve(strict=True)
            or not browser.parent.name.startswith("verified-firefox-dev.")
            or browser.parent.stat().st_uid != os.getuid() or browser.parent.stat().st_mode & 0o077):
        raise ValueError("Use the physical Developer Edition fixture inside build-e2e.")
    executable = browser / "Contents/MacOS/firefox"
    _, identity = _browser_static_identity(browser, executable, BUNDLE)
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=" + REQUIREMENT, browser],
                   check=True, timeout=30)
    registered = subprocess.check_output([
        "/usr/bin/swift", "-e", "import AppKit; "
        'print(NSWorkspace.shared.urlForApplication(withBundleIdentifier: CommandLine.arguments[1])?.path ?? "")',
        BUNDLE,
    ], text=True, timeout=30).strip()
    if not registered or Path(registered).resolve(strict=True) != browser:
        raise RuntimeError("Launch Services must resolve the exact disposable Developer Edition copy.")
    if _browser_static_identity(browser, executable, BUNDLE)[1] != identity:
        raise RuntimeError("The verified Developer Edition copy changed during preflight.")
    return executable, identity


def run(browser, executable, browser_identity, mode):
    routes = []
    sessions = tuple(token_hex(16) for _ in range(3))
    requests = tuple(token_hex(16) for _ in range(3))
    app = APP.resolve(strict=True)
    app_identity = sha256((app / "Contents/MacOS/PickVia").read_bytes()).hexdigest()
    expected_counts = [0, 0, 0] if mode == "private" else [1, 1, 1]
    history_counts = None
    fixture_home = None

    def observe_process(kind, _process, _arguments, environment):
        nonlocal fixture_home
        if kind == "e2e-app":
            observed = Path(environment["PICKVIA_E2E_SUPPORT_DIR"])
            if fixture_home is not None and observed != fixture_home:
                raise RuntimeError("PickVia changed its disposable home between routes.")
            fixture_home = observed

    def check_receiver(pid, application, command, bundle):
        _validate_running_browser_code(pid, application, command, bundle)
        if not routes or fixture_home is None:
            raise RuntimeError("Developer Edition receiver was observed without a fixture home and route.")
        argv, environment = process_invocation(pid)
        first = routes[0] if len(routes) < 3 else routes[2]
        switch = "-private-window" if mode == "private" else "-new-tab"
        profile = fixture_home / RELATIVE_ROOT / PROFILE_NAME
        if (environment.get("CFFIXED_USER_HOME") != str(fixture_home)
                or argv != [str(executable), "-profile", str(profile), switch, first]):
            raise RuntimeError("The receiver did not use the exact named-profile command and mode.")

    def check_history(root):
        nonlocal history_counts
        database = root / "profiles/firefox/PickVia E2E/places.sqlite"
        if len(routes) != 3 or not database.is_file() or database.resolve(strict=True) != database:
            raise RuntimeError("All three routes and the physical fixture Places store are needed.")
        with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True)) as places:
            history_counts = [places.execute(
                "SELECT COUNT(*) FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id WHERE p.url = ?",
                (route,),
            ).fetchone()[0] for route in routes]
        if history_counts != expected_counts:
            raise RuntimeError(f"Unexpected Developer Edition {mode} visit counts {history_counts}.")

    result = run_driver(DriverConfig(
        e2e_app=app, browser_app=browser, expected_browser_executable=executable,
        target_id=f"{BUNDLE}||{mode}", bundle_identifier=BUNDLE, mode=mode,
        expected_mechanism="process", session_nonce=sessions[0], request_nonce=requests[0],
        capability="profile-private" if mode == "private" else "profile", state="sequence", timeout=30, route_count=3,
        profile_strategy="firefox", profile_relative_root="profiles/firefox", create_profile=True, derive_profile_target=True,
        e2e_app_identity=app_identity, browser_app_identity=browser_identity,
        sequence_sessions=sessions, sequence_requests=requests,
    ), DriverDependencies(route_observer=routes.append, before_cleanup=check_history, process_observer=observe_process,
                          browser_running_code_checker=check_receiver))
    print(result.stdout.decode(), end="", flush=True)
    if result.exit_code:
        raise SystemExit(result.exit_code)
    if history_counts != expected_counts:
        raise RuntimeError("Cleanup did not run the Developer Edition History check.")
    print(f"Developer Edition {mode} saved visits: {history_counts}", flush=True)


def prepare_developer_profile(root):
    prepare_named_profile(root, bundle=BUNDLE)
    for directory in ("Downloads", "Library/Application Support", "Library/Caches"):
        (root / directory).mkdir(parents=True, mode=0o700)
    for fifo in ("status.fifo", "provenance.fifo"):
        os.mkfifo(root / fifo, 0o600)
    profile = root / RELATIVE_ROOT / PROFILE_NAME
    presented_root = Path("/tmp") / root.name / RELATIVE_ROOT
    normal, private = (_derived_profile_target_id(BUNDLE, "firefox", presented_root, mode)
                       for mode in ("normal", "private"))
    metadata = profile.stat()
    binding = sha256(f"{profile}\0{metadata.st_dev & ((1 << 64) - 1)}\0{metadata.st_ino}".encode()).hexdigest()
    with (root / "PickViaConfig.json").open("x") as output:
        json.dump({
            "schemaVersion": 3,
            "applications": [{
                "id": BUNDLE, "bundleIdentifier": BUNDLE, "displayName": "Firefox Developer Edition",
                "capabilities": [{"kind": "browser", "family": "firefox", "isAvailable": True}],
            }],
            "targets": [{
                "id": private, "applicationID": BUNDLE, "label": "PickVia E2E Private",
                "availability": "available", "origin": "detected", "isEnabled": True, "sortOrder": 0,
                "capability": {"kind": "browser", "browserOptions": {
                    "mode": "private", "profileIdentifier": PROFILE_NAME, "profileDisplayName": PROFILE_NAME,
                    "profileIdentity": private.split("|")[1], "profileDirectoryBinding": "chromium-profile-v1:" + binding,
                }},
            }],
        }, output)
    return profile, normal, private


def prepare_cookie_policy(root):
    profile, normal, private = prepare_developer_profile(root)
    with (root / "routing-policies.json").open("x") as output:
        json.dump({"web": {"usualAction": {"open": {"_0": private}}, "rules": [{
            "id": "04F28189-8419-483A-BD58-F5B12FF69E76", "name": "Normal cookie control", "isEnabled": True,
            "scope": {"all": {}}, "conditions": [{"query": {"_0": "value", "value": "three*"}}],
            "action": {"open": {"_0": normal}}, "showAllWhenNoTargets": False,
        }]}, "mail": {"usualAction": {"ask": {}}, "rules": []}}, output)
    return profile, private


def run_cookie_cases(browser, executable, browser_identity):
    if fixture_processes() or _snapshot_exact_browser_processes(executable):
        raise RuntimeError("Use an idle disposable Developer Edition copy and isolated PickVia app.")
    pinned = _make_task_root(_TaskRootOwner())
    try:
        verify_cookie_cases(browser, executable, browser_identity, pinned)
    finally:
        pinned.close()


def verify_cookie_cases(browser, executable, browser_identity, pinned):
    root = pinned.require_current()
    print(f"Developer Edition URL and cookie fixture {root}", flush=True)
    prior_umask = os.umask(0o077)
    try:
        profile, private = prepare_cookie_policy(root)
    finally:
        os.umask(prior_umask)
    environment = {"PICKVIA_E2E_TARGET_ID": private, "PICKVIA_E2E_BUNDLE_ID": BUNDLE,
        "PICKVIA_E2E_MODE": "private", "PICKVIA_E2E_SUPPORT_DIR": str(root),
        "PICKVIA_E2E_SESSION_NONCE": token_hex(16), "PICKVIA_E2E_REQUEST_NONCE": token_hex(16),
        "PICKVIA_E2E_STATUS_FIFO": str(root / "status.fifo"), "PICKVIA_E2E_PROVENANCE_FIFO": str(root / "provenance.fifo"),
        "PICKVIA_E2E_MANUAL_UI": "1", "PICKVIA_E2E_POLICY_FIXTURES": "0", "HOME": str(root), "CFFIXED_USER_HOME": str(root)}
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", APP], check=True, timeout=20)
    command = ["/usr/bin/open", "-n", "-a", str(APP), "--stderr", str(root / "app-stderr.log")]
    for name, value in environment.items():
        command.extend(["--env", f"{name}={value}"])

    server = subprocess.Popen([sys.executable, "-B", "-c", """
from pathlib import Path
from firefox_private import PRIVATE_SEQUENCE, serve
import sys
serve(Path(sys.argv[1]), PRIVATE_SEQUENCE)
""", str(root)], cwd=Path(__file__).resolve().parent)
    receiver = None
    owned_receivers = set()

    def stop_receiver():
        if receiver and not _terminate_exact_browser_process(receiver, executable, time.monotonic() + 8):
            raise RuntimeError("The verified Developer Edition receiver is still running.")

    try:
        port = root / "private-port"
        wait_until(lambda: port.is_file() and port.stat().st_size, "Missing loopback port.")
        pinned.require_current()
        subprocess.run(command, check=True, timeout=15)
        wait_until(fixture_processes, "The isolated PickVia app did not launch.")
        launcher = verify_running_fixture(root, policy_fixtures=False)
        cold = None
        first = PRIVATE_SEQUENCE[0]
        verified_profile = None
        for index, case in enumerate(PRIVATE_SEQUENCE):
            pinned.require_current()
            if _browser_static_identity(browser, executable, BUNDLE)[1] != browser_identity:
                raise RuntimeError("The verified Developer Edition bundle changed.")
            if case == "private-reopen":
                stop_receiver()
                receiver = None
                first = case
            check_receipts(root, PRIVATE_SEQUENCE[:index])
            if verify_running_fixture(root, policy_fixtures=False) != launcher:
                raise RuntimeError("The exact PickVia process changed.")
            subprocess.run(["/usr/bin/open", "-g", "-a", str(APP), url(root, case)], check=True, timeout=12)

            def snapshot():
                found = _snapshot_exact_browser_processes(executable)
                return next(iter(found)) if len(found) == 1 else None

            observed = wait_until(snapshot, "Could not identify one exact Developer Edition process.")
            _validate_running_browser_code(observed.pid, browser, executable, BUNDLE)
            argv, env = process_invocation(observed.pid)
            if (observed.parent_pid != launcher or env.get("CFFIXED_USER_HOME") != str(root)
                    or argv != [str(executable), "-profile", str(profile), "-private-window", url(root, first)]):
                raise RuntimeError("The exact receiving profile or Private arguments differed.")
            receiver = observed
            owned_receivers.add(receiver)

            ledger = root / "private-receipts.jsonl"
            wait_until(lambda: len(ledger.read_text().splitlines()) >= 2 * (index + 1),
                       f"Missing page and fragment for {case}.", timeout=25)
            check_receipts(root, PRIVATE_SEQUENCE[:index + 1])
            pinned.require_current()
            physical_profile = verified_profile_identity(profile, observed)
            if verified_profile is not None and physical_profile != verified_profile:
                raise RuntimeError("The selected Developer Edition profile changed.")
            verified_profile = physical_profile
            if case == PRIVATE_SEQUENCE[0]:
                cold = receiver
            elif (receiver.generation_key == cold.generation_key) == (case == "private-reopen"):
                raise RuntimeError("Unexpected receiving generation across warm delivery or restart.")
            print(f"{case}: exact escaped URL, fragment and cookie state in PID {receiver.pid}", flush=True)
        stop_receiver()
        pinned.require_current()
        check_receipts(root, PRIVATE_SEQUENCE)
        database = profile / "places.sqlite"
        if not database.is_file() or database.resolve(strict=True) != database:
            raise RuntimeError("Expected physical fixture History.")
        with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True)) as places:
            counts = [places.execute(
                "SELECT count(*) FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id WHERE p.url IN (?, ?)",
                (address, address.split("#", 1)[0]),
            ).fetchone()[0] for address in (url(root, case) for case in PRIVATE_SEQUENCE)]
        if counts != [0, 0, 1, 0]:
            raise RuntimeError(f"Unexpected isolation control visit counts: {counts}.")
        print(f"Mixed Normal and Private visit counts: {counts}", flush=True)
    finally:
        try:
            stop_receiver()
            stop_fixture(root, policy_fixtures=False)
        finally:
            server.terminate()
            server.wait(timeout=8)
    finalize_fixture(pinned, owned_receivers)
    print("Finalized the guarded URL and cookie fixture.", flush=True)


def finalize_fixture(pinned, owned_receivers):
    root = pinned.require_current()
    if not _proved_receivers_are_absent(_darwin_process_identity, owned_receivers):
        raise RuntimeError(f"Retained active fixture {root}.")
    idle = subprocess.run(["/usr/sbin/lsof", "-nP", "-F", "p", "+D", str(pinned.require_current())],
                          capture_output=True, text=True, timeout=10)
    records = idle.stdout.splitlines()
    own_pin = [f"p{os.getpid()}", f"f{pinned.descriptor}"]
    if idle.returncode not in (0, 1) or idle.stderr or records not in ([], own_pin):
        raise RuntimeError(f"Could not confirm idle fixture {root}.")
    if not pinned.remove():
        raise RuntimeError(f"Could not finalize the pinned fixture {root}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("browser", type=Path)
    args = parser.parse_args()
    executable, identity = verified_copy(args.browser)
    for mode in ("normal", "private"):
        run(args.browser, executable, identity, mode)
    run_cookie_cases(args.browser, executable, identity)
