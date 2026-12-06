#!/usr/bin/env python3
"""Send synthetic mail through the isolated PickVia app and check the exact native receipt."""

import argparse
import json
from pathlib import Path
import time
from urllib.parse import quote

from fixture import FixtureProcessError, PERSONAL, WORK, send, verify_running_fixture
from fixture import validate_root


MAIL_INPUTS = {
    "standard": "mailto:fixture%2Bsales@example.invalid?to=second%40example.invalid&subject=Caf%C3%A9%20%26%20%23&body=one%0D%0Atwo%2B%25",
    "copies": "mailto:?to=first%40example.invalid&cc=cc%40example.invalid&bcc=blind%40example.invalid&subject=Copies",
}
CANONICAL_MAIL = {
    "standard": "mailto:fixture%2Bsales@example.invalid,second@example.invalid?subject=Caf%C3%A9%20%26%20%23&body=one%0D%0Atwo%2B%25",
    "copies": "mailto:first@example.invalid?cc=cc%40example.invalid&bcc=blind%40example.invalid&subject=Copies",
}
OUTLOOK_PARAMS = "?to=fixture%2Bsales%40example.invalid%2Csecond%40example.invalid&subject=Caf%C3%A9%20%26%20%23&body=one%0D%0Atwo%2B%25"


def expected_url(case, destination):
    if destination == "native":
        return MAIL_INPUTS[case]
    if destination == "gmail":
        return "https://mail.google.com/mail/?extsrc=mailto&url=" + quote(CANONICAL_MAIL[case], safe="")
    if destination == "fastmail":
        return "https://app.fastmail.com/mail/compose?mailto=" + quote(CANONICAL_MAIL[case], safe="")
    if case == "copies":
        raise ValueError("Outlook should keep this email in the chooser for a different target.")
    host = "outlook.office.com" if destination == "outlook-work" else "outlook.live.com"
    return f"https://{host}/mail/deeplink/compose" + OUTLOOK_PARAMS


def receipt_files(root):
    return {path.name: path for path in (root / "receipts").glob("*.json")}


def verify_receipt(root, baseline, url, receiver):
    deadline = time.monotonic() + 5
    while True:
        new_receipts = [path for name, path in receipt_files(root).items() if name not in baseline]
        if new_receipts or time.monotonic() >= deadline:
            break
        time.sleep(0.08)
    events = [json.loads(path.read_text()) for path in new_receipts]
    if events != [{"receiver": [receiver], "urls": [url]}]:
        raise RuntimeError("Expected exactly one new receipt containing the full URL at the selected receiver.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    actions = parser.add_subparsers(dest="action", required=True)
    submit = actions.add_parser("send")
    submit.add_argument("case", choices=MAIL_INPUTS)
    submit.add_argument("--choose", action="store_true")
    receipt = actions.add_parser("receipt")
    receipt.add_argument("case", choices=MAIL_INPUTS)
    receipt.add_argument("destination", choices=("native", "gmail", "fastmail", "outlook-work", "outlook-personal"))
    receipt.add_argument("receiver", choices=("Work", "Personal"))
    args = parser.parse_args()
    validate_root(args.root)
    pending = args.root / "webmail-pending.json"
    if args.action == "send":
        verify_running_fixture(args.root)
        url = MAIL_INPUTS[args.case]
        if args.choose:
            url = "pickvia://choose?url=" + quote(url, safe="")
        with pending.open("x") as baseline:
            json.dump({"case": args.case, "receipts": sorted(receipt_files(args.root))}, baseline)
        try:
            send(args.root, url, background=False)
        except FixtureProcessError:
            pending.unlink()
            raise
    else:
        baseline = json.loads(pending.read_text())
        if baseline["case"] != args.case:
            raise RuntimeError("The pending request belongs to a different fixture case.")
        user = WORK if args.receiver == "Work" else PERSONAL
        verify_receipt(args.root, set(baseline["receipts"]), expected_url(args.case, args.destination), user)
        pending.unlink()
        print(f"{args.receiver} recorded one exact {args.destination} URL for {args.case}.")


if __name__ == "__main__":
    main()
