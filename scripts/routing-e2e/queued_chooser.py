#!/usr/bin/env python3
"""Verify a web chooser stays pending while native links arrive around Settings."""

import argparse
import json
from pathlib import Path
import subprocess
import time
from urllib.parse import quote

from fixture import PERSONAL, WORK, expect_receipt, fixture_processes, send, verify_running_fixture, assert_receipts
from fixture import APP, launch, validate_root


FIRST = "https://staging.fixture.invalid/old?q=pending%2Bfirst&gclid=fixture#first%23anchor"
FIRST_OUTPUT = FIRST
WEB = "https://staging.fixture.invalid/old?q=queued%20web&tag=x&tag=y&utm_source=fixture#second%23anchor"
WEB_OUTPUT = WEB
MAIL = "mailto:route-original@example.invalid?subject=Native&body=after%2Bsettings%0D%0Aopen"
MAIL_OUTPUT = MAIL
SUBMISSIONS = {
    "open-chooser": "pickvia://choose?url=" + quote(FIRST, safe=""),
    "queue-web": WEB,
    "queue-mail": MAIL,
}
STAGES = (*SUBMISSIONS, "in-settings", "chooser-restored")


def write_settings(root):
    with (root / "routing-policies.json").open("x") as settings:
        json.dump({"web": {"usualAction": {"open": {"_0": "com.google.Chrome||normal"}}, "rules": []},
                   "mail": {"usualAction": {"open": {"_0": "mailto|" + PERSONAL}}, "rules": []}}, settings)


def check_pending(root):
    deadline = time.monotonic() + 1
    while time.monotonic() < deadline:
        assert_receipts(root, [])
        time.sleep(0.05)
    assert_receipts(root, [])


def run_stage(root, stage):
    pid = verify_running_fixture(root)
    require_stages(root, pid, STAGES[:STAGES.index(stage)])
    # An empty checkpoint reserves the stage but never satisfies its successors.
    # Start with a fresh fixture if delivery fails or its status is uncertain.
    with (root / f"{stage}.pid").open("x", encoding="utf-8") as checkpoint:
        if stage == "open-chooser":
            send(root, SUBMISSIONS[stage], background=False)
        elif stage in SUBMISSIONS:
            subprocess.run([str(root / "QueueSender"), str(APP), str(pid), SUBMISSIONS[stage]], check=True)
        check_pending(root)
        if verify_running_fixture(root) != pid:
            raise RuntimeError("The isolated app changed during this stage.")
        checkpoint.write(str(pid))
    if stage in ("in-settings", "chooser-restored"):
        print(f"Verified zero deliveries at {stage}.")


def require_stages(root, pid, stages):
    for stage in stages:
        checkpoint = root / f"{stage}.pid"
        if not checkpoint.is_file() or checkpoint.read_text(encoding="utf-8") != str(pid):
            raise RuntimeError(f"Finish {stage} in the same isolated app before continuing.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("launch", *STAGES, "verify", "verify-canceled"))
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root
    validate_root(root)
    if args.stage == "launch":
        if fixture_processes():
            raise RuntimeError("Close existing PickVia E2E instances before launching the fixture.")
        assert_receipts(root, [])
        write_settings(root)
        source = Path(__file__).with_name("queued_chooser_sender.swift")
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-parse-as-library", str(source), "-o",
                        str(root / "QueueSender")], check=True)
        launch(root)
    elif args.stage in STAGES:
        run_stage(root, args.stage)
    else:
        require_stages(root, verify_running_fixture(root), STAGES)
        expected = [(WEB_OUTPUT, WORK), (MAIL_OUTPUT, PERSONAL)]
        if args.stage == "verify":
            expected.insert(0, (FIRST_OUTPUT, WORK))
        for url, receiver in expected:
            expect_receipt(root, url, receiver)
        assert_receipts(root, expected)
        time.sleep(1)
        assert_receipts(root, expected)
        print("Verified the exact ordered deliveries and absence of duplicate receipts.")


if __name__ == "__main__":
    main()
