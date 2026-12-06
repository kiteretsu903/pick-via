#!/usr/bin/env python3
"""Verify the core native chooser, queued requests, file choices and restart persistence."""

import argparse
import hashlib
import json
from pathlib import Path
import time

from fixture import PERSONAL, WORK, fixture_processes, launch, receipts_wait, send, stop_fixture, validate_root, verify_running_fixture


WEB = "https://core-chooser.fixture.invalid/original?q=one%2Btwo&tag=x&tag=y#exact%2F"
MAIL = "mailto:fixture@core-chooser.fixture.invalid?subject=Hidden%20Subject&body=DO_NOT_SHOW_CORE_BODY%2B%25"


def report(root, stage, pid):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        failed = root / "core-chooser-failed.json"
        if failed.is_file():
            raise RuntimeError(json.loads(failed.read_text()).get("error", "Native chooser failed."))
        path = root / f"core-chooser-{stage}.json"
        if path.is_file():
            value = json.loads(path.read_text())
            if value["pid"] != pid or verify_running_fixture(root) != pid:
                raise RuntimeError("A different fixture process reported the chooser result.")
            return value
        time.sleep(0.04)
    raise RuntimeError(f"No native chooser report for {stage}.")


def verify_file_access(root, chosen, count):
    records = [json.loads(path.read_text()) for path in (root / "file-receipts").glob("*.json")]
    expected = {"receiver": PERSONAL, "url": chosen.as_uri(), "byteCount": len(chosen.read_bytes()),
                "sha256": hashlib.sha256(chosen.read_bytes()).hexdigest()}
    if len(records) != count or any(record != expected for record in records):
        raise RuntimeError("The native receiver did not read exactly the chosen original file bytes.")


def run(root):
    if fixture_processes() or any((root / "receipts").iterdir()):
        raise RuntimeError("Use a fresh fixture and quit older PickVia E2E instances.")
    files = root / "files"
    files.mkdir()
    chosen = files / "Notes 100%.txt"
    cancelled = files / "Cancel 100%.txt"
    chosen.write_bytes(b"Core ordinary file.\n")
    cancelled.write_bytes(b"Cancellation must not deliver this file.\n")
    (root / "run-core-chooser").touch(exist_ok=False)
    inputs = [("web", WEB, WORK), ("mail", MAIL, PERSONAL),
              ("file", str(chosen), PERSONAL), ("cancel", str(cancelled), None)]
    expected = []
    file_deliveries = 0
    policy_bytes = None
    for phase in ("first", "restart"):
        (root / "core-chooser-phase").write_text(phase)
        try:
            launch(root)
            deadline = time.monotonic() + 8
            while not fixture_processes() and time.monotonic() < deadline:
                time.sleep(0.04)
            pid = verify_running_fixture(root)
            report(root, f"setup-{phase}", pid)
            settings = (root / "routing-policies.json").read_bytes()
            if phase == "restart" and settings != policy_bytes:
                raise RuntimeError("Restart changed the saved file apps, order or keys.")
            send(root, WEB, background=True)
            report(root, f"ready-{phase}-web", pid)
            # The current web chooser stays open while the following requests arrive.
            for _, url, _ in inputs[1:]:
                send(root, url, background=True)
            request_ids = []
            for name, url, receiver in inputs:
                value = report(root, f"ready-{phase}-{name}", pid)
                request_ids.append(value["requestID"])
                if name == "web" and value.get("copiedValue") != WEB:
                    raise RuntimeError("Copy did not preserve the original web URL.")
                if name != "web" and value.get("copiedValue") != "core fixture sentinel":
                    raise RuntimeError("Mail or file content reached the private clipboard.")
                if name in ("file", "cancel") and value.get("keys") != ["X", "W"]:
                    raise RuntimeError("The file chooser did not show saved order and custom keys.")
                time.sleep(0.15)
                receipts_wait(root, expected)
                verify_file_access(root, chosen, file_deliveries)
                (root / f"core-chooser-continue-{phase}-{name}").touch(exist_ok=False)
                if receiver:
                    expected.append((chosen.as_uri() if name == "file" else url, receiver))
                    receipts_wait(root, expected)
                    if name == "file":
                        file_deliveries += 1
                report(root, f"finished-{phase}-{name}", pid)
            if len(set(request_ids)) != len(inputs):
                raise RuntimeError("Queued items reused a request identity.")
            report(root, f"complete-{phase}", pid)
            time.sleep(0.15)
            receipts_wait(root, expected)
            verify_file_access(root, chosen, file_deliveries)
            policy_bytes = (root / "routing-policies.json").read_bytes()
            print(f"{phase}: native copy/privacy, neutral keys, queued selection and file cancellation passed.", flush=True)
        finally:
            stop_fixture(root)
    if chosen.read_bytes() != b"Core ordinary file.\n" or cancelled.read_bytes() != b"Cancellation must not deliver this file.\n":
        raise RuntimeError("The chooser changed an original file.")
    print("Six exact native deliveries with two verified file-byte reads; file apps, order and keys persisted after restart; two cancellations delivered nothing.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    validate_root(args.root)
    run(args.root)
