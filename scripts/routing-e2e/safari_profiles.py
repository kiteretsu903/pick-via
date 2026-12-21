#!/usr/bin/env python3
"""Verify native Safari profile opt-in discovery, inline editing, routing receipt, and unconfirmed error handling."""

import argparse
import json
from pathlib import Path
import time

from fixture import (
    fixture_processes,
    launch,
    receipts_wait,
    settings_helper_processes,
    stop_fixture,
    validate_root,
    verify_running_settings_helper,
)


URL = "https://safari-profile.invalid/path?a=one%20two&raw=%2F#frag%2B1"
EXPECTED_RECEIVER = "com.apple.Safari|NewMy%20PersonalWindow?isDefaultProfile=false"


def wait_report(root, pid):
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        failed = root / "safari-profiles-failed.json"
        if failed.is_file():
            raise RuntimeError(json.loads(failed.read_text()).get("error", "Safari profiles E2E failed."))
        complete = root / "safari-profiles-complete.json"
        if complete.is_file():
            data = json.loads(complete.read_text())
            if data["pid"] != pid or verify_running_settings_helper(root) != pid:
                raise RuntimeError("A different fixture process reported the Safari profiles result.")
            if data.get("ok") is not True:
                raise RuntimeError(data.get("error") or "Safari profiles E2E failed.")
            return data
        time.sleep(0.05)
    raise RuntimeError("No Safari profiles E2E completion report.")


def run(root):
    if fixture_processes() or settings_helper_processes() or any((root / "receipts").iterdir()):
        raise RuntimeError("Use a fresh fixture and quit older PickVia E2E instances.")
    (root / "run-safari-profiles").touch(exist_ok=False)
    try:
        launch(root)
        deadline = time.monotonic() + 8
        while (not fixture_processes() or not settings_helper_processes()) and time.monotonic() < deadline:
            time.sleep(0.04)
        pid = verify_running_settings_helper(root)
        report = wait_report(root, pid)
        if report.get("unconfirmedAttempts") != 1:
            raise RuntimeError("Expected exactly one delivery attempt on unconfirmed Safari failure.")
        receipts_wait(root, [(URL, EXPECTED_RECEIVER)])
        print("Native Safari profiles toggle, discovery, inline editing, exact URL receipt, and unconfirmed error handling passed.")
    finally:
        stop_fixture(root)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    validate_root(args.root)
    run(args.root)
