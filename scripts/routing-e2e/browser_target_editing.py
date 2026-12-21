#!/usr/bin/env python3
"""Verify native inline Profile and Mode editing for manual browser targets and restart routing."""

import argparse
import json
from pathlib import Path
import time

from fixture import (
    WORK,
    fixture_processes,
    launch,
    receipts_wait,
    settings_helper_processes,
    stop_fixture,
    validate_root,
    verify_running_settings_helper,
)


URL = "https://manual-edit.invalid/check?k=v#frag"


def wait_report(root, stage, pid):
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        failed = root / "browser-target-editing-failed.json"
        if failed.is_file():
            raise RuntimeError(json.loads(failed.read_text()).get("error", "Browser target editing E2E failed."))
        path = root / f"browser-target-editing-{stage}.json"
        if path.is_file():
            data = json.loads(path.read_text())
            if data["pid"] != pid or verify_running_settings_helper(root) != pid:
                raise RuntimeError("A different fixture process reported the browser editing result.")
            if data.get("ok") is not True:
                raise RuntimeError(data.get("error") or f"Stage {stage} failed.")
            return data
        time.sleep(0.05)
    raise RuntimeError(f"No browser target editing report for {stage}.")


def run(root):
    if fixture_processes() or settings_helper_processes() or any((root / "receipts").iterdir()):
        raise RuntimeError("Use a fresh fixture and quit older PickVia E2E instances.")
    (root / "run-browser-target-editing").touch(exist_ok=False)
    for phase in ("first", "restart"):
        (root / "browser-target-editing-phase").write_text(phase)
        try:
            launch(root)
            deadline = time.monotonic() + 8
            while (not fixture_processes() or not settings_helper_processes()) and time.monotonic() < deadline:
                time.sleep(0.04)
            pid = verify_running_settings_helper(root)
            wait_report(root, phase, pid)
            if phase == "restart":
                receipts_wait(root, [(URL, WORK)])
        finally:
            stop_fixture(root)
    print("Native manual browser target inline Profile and Mode editing, restart persistence, and exact receipt passed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    validate_root(args.root)
    run(args.root)
