#!/usr/bin/env python3
"""Exercise both Firefox installation-profile targets from the native picker."""

import argparse
import json
import os
from pathlib import Path
import signal
import string
import subprocess
import sys
import time
import uuid

from browser_fixture import (
    APP, BUNDLE_ID, EXECUTABLE, FIREFOX, _darwin_process_identity, _terminate_exact_browser_process,
    _validate_running_browser_code, firefox_processes, launch, process_invocation, validate, verify_browser_home,
    verify_receiver_host,
)
from fixture import fixture_processes
from firefox_private import (
    NORMAL_SEQUENCE, PRIVATE_SEQUENCE, check, check_browser, check_history, check_receipts, checked_receiver,
    submit, url,
)


HERE = Path(__file__).resolve().parent
PYTHON = [sys.executable, "-B"]
LABELS = {f"{BUNDLE_ID}||normal": "Firefox", f"{BUNDLE_ID}||private": "Firefox Private"}


def wait_for(description, read):
    deadline = time.monotonic() + 18
    while time.monotonic() < deadline:
        result = read()
        if result:
            return result
        time.sleep(0.05)
    raise RuntimeError(f"Timed out waiting for {description}.")


def report(root, mode, stage, generation, session):
    def read():
        for name in ((stage,) if stage == "settled" else ("failed", stage)):
            path = root / f"firefox-chooser-{name}.json"
            if path.is_file():
                value = json.loads(path.read_bytes())
                pid = verify_receiver_host(root, APP, mode, browser_level=True)
                if (value["pid"] != pid or value["session"] != session or _darwin_process_identity(pid) != generation):
                    raise RuntimeError("The chooser report came from a different fixture process.")
                if name == "failed":
                    raise RuntimeError(f"Native Firefox chooser stopped at {value['error']}.")
                return value
        return None

    return wait_for(stage, read)


def verify_pending(root, case, pending, request_ids):
    request_id = uuid.UUID(pending["requestID"])
    target = f"{BUNDLE_ID}||{'private' if case.startswith('private-') else 'normal'}"
    shortcut = pending["shortcut"]
    if (request_id in request_ids or pending["url"] != url(root, case, browser_level=True)
            or len(pending["targets"]) != 2 or len(pending["labels"]) != 2
            or dict(zip(pending["targets"], pending["labels"])) != LABELS
            or pending["selectedTarget"] != target or not isinstance(shortcut, str)
            or len(shortcut) != 1 or shortcut not in string.digits + string.ascii_uppercase
            or type(pending["keyWindow"]) is not bool):
        raise RuntimeError(f"The pending native picker did not expose the expected Firefox targets for {case}.")
    request_ids.add(request_id)


def stop_browser(root, launcher, *, expected=None):
    if launcher is None:
        return

    def children_when_forwarding_exits():
        matches = [browser for browser in firefox_processes() if browser.parent_pid == launcher.pid]
        return (matches,) if len(matches) <= 1 else None

    # A warm command can still be exiting after Process.run() has returned.
    matches, = wait_for("the transient Firefox forwarding process to finish", children_when_forwarding_exits)
    if not matches and expected is None:
        return
    if len(matches) != 1:
        raise RuntimeError("Expected one disposable Firefox process. All Firefox instances were left running.")
    browser, = matches
    generation = [browser.pid, browser.start_seconds, browser.start_microseconds, str(browser.executable)]
    if expected is not None and generation != expected[:4]:
        raise RuntimeError("The verified receiving Firefox generation changed before quit.")
    _, environment = process_invocation(browser.pid)
    if (_darwin_process_identity(launcher.pid) != launcher
            or environment.get("CFFIXED_USER_HOME") != str(root) or _darwin_process_identity(browser.pid) != browser):
        raise RuntimeError("The Firefox process is outside this disposable root and was left running.")
    _validate_running_browser_code(browser.pid, FIREFOX, EXECUTABLE, BUNDLE_ID)
    if not _terminate_exact_browser_process(browser, EXECUTABLE, time.monotonic() + 10):
        raise RuntimeError("The verified Firefox receiver did not stop.")


def check_pending_receiver(root, sequence, index):
    if index in (0, len(sequence) - 1):
        if firefox_processes():
            raise RuntimeError("Firefox started before the cold or reopened picker was approved.")
        if index == 0:
            verify_browser_home(root, fresh=True)
        return
    prior = checked_receiver(root, sequence[index - 1])
    if check_browser(root, sequence[0], browser_level=True) != prior:
        raise RuntimeError("The signed Firefox receiver or profile changed before selection.")


def run(mode, *, require_key_window):
    if fixture_processes() or firefox_processes():
        raise RuntimeError("Close existing Firefox and PickVia E2E sessions before the test.")
    sequence = NORMAL_SEQUENCE if mode == "normal" else PRIVATE_SEQUENCE
    root = Path(subprocess.check_output([*PYTHON, HERE / "browser_fixture.py", "prepare", "--browser-level"],
                                        text=True).strip())
    validate(root)
    verify_browser_home(root, fresh=True)
    print(f"{mode} chooser fixture {root}", flush=True)
    command = [*PYTHON, HERE / "firefox_private.py", "serve", root, "--browser-level"]
    if mode == "normal":
        command.append("--normal-only")
    marker = root / "run-firefox-browser-level-picker"
    key_marker = root / "firefox-chooser-requires-key"
    with (root / "server.log").open("x") as stream:
        server = subprocess.Popen(command, stdout=stream, stderr=stream)
    launcher = None
    try:
        port = root / "private-port"
        wait_for("the loopback listener", lambda: port.is_file() and port.stat().st_size)
        if os.path.lexists(root / "routing-policies.json"):
            raise RuntimeError("The chooser fixture starts without a saved routing policy.")
        if require_key_window:
            key_marker.touch(exist_ok=False)
        marker.touch(exist_ok=False)
        launch(root, APP, mode=mode, browser_level=True)
        wait_for("the signed PickVia launcher", fixture_processes)
        pid = verify_receiver_host(root, APP, mode, browser_level=True)
        launcher = _darwin_process_identity(pid)
        _, environment = process_invocation(pid)
        session = environment["PICKVIA_E2E_SESSION_NONCE"]
        request_ids = set()
        for index, case in enumerate(sequence):
            submit(root, sequence, case, browser_level=True)
            pending = report(root, mode, f"ready-{case}", launcher, session)["pending"]
            verify_pending(root, case, pending, request_ids)
            if require_key_window and not pending["keyWindow"]:
                raise RuntimeError(f"The {case} picker did not hold keyboard focus.")
            check_receipts(root, sequence[:index], browser_level=True)
            check_pending_receiver(root, sequence, index)
            (root / f"firefox-chooser-continue-{case}").touch(exist_ok=False)
            selected = report(root, mode, f"selected-{case}", launcher, session)
            key_at_dispatch = selected["keyWindowAtDispatch"]
            if (selected["pending"] != pending or type(key_at_dispatch) is not bool
                    or require_key_window and not key_at_dispatch):
                raise RuntimeError("The selection report does not match the approved picker request.")
            log = root / "private-receipts.jsonl"
            wait_for(f"two browser records for {case}", lambda: len(log.read_bytes().splitlines()) >= 2 * (index + 1))
            check(root, sequence, case, browser_level=True)
            print(f"{case} chose {pending['selectedTarget']} via key {pending['shortcut']}. "
                  f"AppKit key window at approval and dispatch: {pending['keyWindow']}, {key_at_dispatch}. "
                  "No delivery before selection.", flush=True)
            if case in sequence[-2:]:
                stop_browser(root, launcher, expected=checked_receiver(root, case))
                check_history(root, sequence, reopened=case == sequence[-1], browser_level=True)
        print((root / "private-receipts.jsonl").read_text(), end="", flush=True)
    finally:
        marker.unlink(missing_ok=True)
        key_marker.unlink(missing_ok=True)
        try:
            # Do not remove the launcher while an approved key can still start a receiver.
            if launcher is not None and any(root.glob("firefox-chooser-continue-*")):
                report(root, mode, "settled", launcher, session)
            stop_browser(root, launcher)
            if launcher is not None and launcher.pid in fixture_processes():
                pid = verify_receiver_host(root, APP, mode, browser_level=True)
                if _darwin_process_identity(pid) != launcher:
                    raise RuntimeError("The active PickVia E2E generation changed and was left running.")
                os.kill(pid, signal.SIGTERM)
                wait_for("the verified PickVia app to stop", lambda: pid not in fixture_processes())
        finally:
            server.terminate()
            server.wait(timeout=5)
    validate(root)
    print(f"Retained verified disposable fixture and receipt evidence at {root}.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("normal", "private"))
    parser.add_argument("--require-key-window", action="store_true")
    args = parser.parse_args()
    run(args.mode, require_key_window=args.require_key_window)
