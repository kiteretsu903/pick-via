#!/usr/bin/env python3
"""Verify native private selection with a simulated forced-disabled browser policy."""

import argparse
from contextlib import ExitStack
import json
import os
from pathlib import Path
import plistlib
import signal
import stat
import subprocess
import time

from browser_fixture import _darwin_process_identity, _terminate_exact_browser_process
from chromium_window import BROWSERS, pickvia_session, receiver, verified_browser, verify_requests
from fixture import fixture_processes
from fixture import APP, APP_ID, launch_environment, validate_root
from source_app import wait_until


def open_fifo(stack, path):
    descriptor = os.open(path, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC | os.O_NOFOLLOW)
    stack.callback(os.close, descriptor)
    info = os.fstat(descriptor)
    if not stat.S_ISFIFO(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("Expected a private fixture FIFO.")
    return descriptor


def read_records(descriptor, buffer):
    while True:
        try:
            chunk = os.read(descriptor, 2048)
        except BlockingIOError:
            break
        if not chunk:
            break
        buffer.extend(chunk)
        if len(buffer) > 4096:
            raise RuntimeError("Fixture records exceeded the protocol limit.")
    lines = bytes(buffer).split(b"\n")
    return [json.loads(line) for line in lines[:-1]]


def run(root, browser_name):
    if fixture_processes():
        raise RuntimeError("Quit other PickVia E2E instances before running the check.")
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != APP_ID or info.get("PickViaE2EAutomation") is not True:
        raise RuntimeError("Build the dedicated PickVia E2E app first.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", APP], check=True)
    browser, _, bundle, version = verified_browser(browser_name)
    home = root / "home"
    home.mkdir(mode=0o700)
    for directory in ("Documents", "Downloads", "Library"):
        (home / directory).mkdir(mode=0o700)
    target = f"{bundle}||private"
    with (root / "PickViaConfig.json").open("x") as output:
        json.dump({
            "schemaVersion": 3,
            "applications": [{"id": bundle, "bundleIdentifier": bundle, "displayName": browser.stem,
                              "capabilities": [{"kind": "browser", "family": "chromium", "isAvailable": True}]}],
            "targets": [{"id": target, "applicationID": bundle, "label": "Disposable Private",
                         "isEnabled": True, "sortOrder": 0, "origin": "detected", "availability": "available",
                         "capability": {"kind": "browser", "browserOptions": {"mode": "private"}}}],
        }, output)
    environment = launch_environment(root, policy_fixtures=False)
    environment.update(PICKVIA_E2E_TARGET_ID=target, PICKVIA_E2E_BUNDLE_ID=bundle, PICKVIA_E2E_MODE="private",
                       PICKVIA_E2E_MANUAL_UI="0", PICKVIA_E2E_BLOCK_CHROMIUM_PRIVATE="1",
                       CFFIXED_USER_HOME=str(home), HOME=str(home))
    executable = APP / "Contents/MacOS/PickVia"
    session = environment["PICKVIA_E2E_SESSION_NONCE"]
    expected_status = [
        {"session": session, "outcome": outcome} for outcome in ("selected", "managed-private-browsing-blocked")
    ]
    expected_provenance = [{
        "session": session, "request": environment["PICKVIA_E2E_REQUEST_NONCE"], "target": target,
        "bundleIdentifier": bundle, "mode": "private", "mechanism": "process", "outcome": "launch-error",
    }]
    with ExitStack() as stack:
        status = open_fifo(stack, root / "status.fifo")
        provenance = open_fifo(stack, root / "provenance.fifo")
        origin, ledger = stack.enter_context(receiver(root))
        request = origin + "/private/guide%2Fsample?q=one%2Btwo&tag=x&tag=y#exact"
        status_buffer, provenance_buffer = bytearray(), bytearray()
        command = ["/usr/bin/open", "-g", "-n", "-a", str(APP), "--stderr", str(root / "pickvia.log")]
        for key, value in environment.items():
            command.extend(["--env", f"{key}={value}"])
        picker = None
        try:
            subprocess.run(command, check=True, timeout=8)
            picker = wait_until(lambda: pickvia_session(environment, executable), "The isolated PickVia app did not start.")
            armed = root / "private-policy-ready"
            wait_until(lambda: armed.is_file() and armed.read_bytes() == session.encode(),
                       "The signed PickVia fixture did not arm its subprocess guard.")
            if fixture_processes() != [picker.pid] or _darwin_process_identity(picker.pid) != picker:
                raise RuntimeError("The verified PickVia process changed before native delivery.")
            subprocess.run(["/usr/bin/open", "-g", "-a", str(APP), request], check=True, timeout=8)
            wait_until(lambda: len(read_records(status, status_buffer)) >= 2,
                       "The authenticated chooser did not record selection and failure.")
        finally:
            if picker is None:
                picker = pickvia_session(environment, executable)
            if picker is not None and not _terminate_exact_browser_process(picker, executable, time.monotonic() + 8):
                raise RuntimeError("The isolated PickVia process did not stop.")
        if (read_records(status, status_buffer) != expected_status
                or read_records(provenance, provenance_buffer) != expected_provenance
                or not status_buffer.endswith(b"\n") or not provenance_buffer.endswith(b"\n")):
            raise RuntimeError("Native selection and process failure did not match the authenticated fixture.")
    verify_requests(ledger, [])
    if os.path.lexists(root / "private-policy-unexpected-process"):
        raise RuntimeError("The guarded request attempted to start a browser subprocess.")
    print(f"{browser.stem} {version}: selected {target}; the chooser received the managed-policy error.")
    print(f"No browser dispatch for {request}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("browser", choices=BROWSERS)
    args = parser.parse_args()
    validate_root(args.root)

    def terminate(signum, _frame):
        raise SystemExit(128 + signum)

    mask = os.umask(0o077)
    handlers = {sig: signal.signal(sig, terminate) for sig in (signal.SIGINT, signal.SIGTERM)}
    try:
        run(args.root, args.browser)
    finally:
        os.umask(mask)
        for sig, handler in handlers.items():
            signal.signal(sig, handler)


if __name__ == "__main__":
    main()
