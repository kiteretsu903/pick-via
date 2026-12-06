#!/usr/bin/env python3
"""Verify explicit HTTP(S) clipboard intake with disposable native receivers."""

import argparse
import json
from pathlib import Path
import subprocess

from fixture import WORK, fixture_processes, verify_running_fixture
from fixture import HERE, check_receipts, launch, validate_root

COPIED = "https://entry.fixture.invalid/copied?q=one%2Btwo+three&k=1&k=2#exact"
NEXT = "https://entry.fixture.invalid/next?x=%25"
INVALID = ("bad-clipboard", "bad-mailto", "bad-scheme", "bad-wrapper", "bad-rich")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("launch", "clipboard", *INVALID, "verify"))
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root
    validate_root(root)
    runner = root / "PasteboardSender"
    expected = [(COPIED, WORK), (NEXT, WORK)]
    records = [{"receiver": [receiver], "urls": [url]} for url, receiver in expected]
    if args.stage == "launch":
        if fixture_processes():
            raise RuntimeError("Close existing PickVia E2E instances before starting this fixture.")
        with (root / "routing-policies.json").open("x", encoding="utf-8") as file:
            json.dump({"mail": {"usualAction": {"ask": {}}, "rules": []},
                       "web": {"usualAction": {"open": {"_0": "com.google.Chrome||normal"}}, "rules": []}}, file)
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-parse-as-library", str(HERE / "pasteboard_sender.swift"),
                        "-o", str(runner)], check=True)
        launch(root)
        return
    verify_running_fixture(root)
    if args.stage == "verify":
        check_receipts(root, records)
        subprocess.run([str(runner), "clear", root.name], check=True)
        print("The two exact web links were received once; rejected inputs produced no partial deliveries.")
        return
    check_receipts(root, [] if args.stage == "clipboard" else records)
    subprocess.run([str(runner), args.stage, root.name], check=True)
    print("Choose Open Links from Clipboard from the PickVia E2E menu.")
    if args.stage in INVALID:
        print("The request must be rejected and the existing receipt set must remain unchanged.")


if __name__ == "__main__":
    main()
