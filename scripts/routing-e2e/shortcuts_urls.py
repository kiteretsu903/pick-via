#!/usr/bin/env python3
"""Prepare and check native Shortcuts using disposable PickVia receivers."""

import argparse
import json
from pathlib import Path

from fixture import PERSONAL, WORK, fixture_processes, verify_running_fixture, action
from fixture import launch, validate_root
from fixture import signed_candidate
from webmail_matrix import MAIL_INPUTS, expected_url


BROWSER = "https://shortcut.fixture.invalid/browser?q=a%2Bb&tag=x&tag=y#exact"
MAIL = "mailto:shortcut@example.invalid?subject=Native%20test&body=one%2Btwo"
WEBMAIL = MAIL_INPUTS["standard"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("launch", "verify", "verify-webmail"))
    parser.add_argument("root", type=Path)
    parser.add_argument("--team-app", type=Path, required=True)
    parser.add_argument("--team-id", required=True)
    args = parser.parse_args()
    validate_root(args.root)
    app, candidate = signed_candidate(args.team_app, args.team_id)
    identity = args.root / "shortcuts-candidate.json"
    policy_file = args.root / "routing-policies.json"
    receipt_directory = args.root / "receipts"
    identity_value = {"candidate": candidate, "origin": "shortcut"}
    if args.stage == "launch":
        if fixture_processes():
            raise RuntimeError("Close existing PickVia E2E instances before launching this fixture.")
        if any(receipt_directory.iterdir()) or identity.exists() or identity.is_symlink() \
                or policy_file.exists() or policy_file.is_symlink():
            raise RuntimeError("Prepare a fresh Shortcuts fixture before launch.")
        with policy_file.open("x", encoding="utf-8") as file:
            json.dump({
                "web": {"usualAction": action("com.microsoft.edgemac||normal"), "rules": []},
                "mail": {"usualAction": action(f"mailto|{WORK}"), "rules": []},
                "webmailDestinations": [{
                    "provider": "gmail", "browserTargetID": "com.google.Chrome||normal", "isEnabled": True,
                }],
            }, file)
        launch(args.root, app=app)
        verify_running_fixture(args.root, app=app)
        with identity.open("x", encoding="utf-8") as file:
            json.dump(identity_value, file)
        print("Add these actions to one temporary shortcut and select the named disposable destinations.")
        print(f"Open URL in Browser: Work Receiver, {BROWSER}")
        print(f"Open URL in Mail App: Personal Receiver, {MAIL}")
        print(f"Optional webmail check: add a second mail action for Gmail via Work Receiver, {WEBMAIL}")
        return

    if not identity.is_file() or identity.is_symlink() or json.loads(identity.read_text()) != identity_value:
        raise RuntimeError("The saved Shortcuts receipts belong to a different candidate.")
    receipts = sorted(receipt_directory.glob("*.json"), key=lambda path: path.stat().st_mtime_ns)
    expected = [
        {"receiver": [WORK], "urls": [BROWSER]},
        {"receiver": [PERSONAL], "urls": [MAIL]},
    ]
    if args.stage == "verify-webmail":
        expected.append({"receiver": [WORK], "urls": [expected_url("standard", "gmail")]})
    def receipt_content(record):
        return json.dumps(record, sort_keys=True)

    actual = [json.loads(path.read_text()) for path in receipts]
    if sorted(map(receipt_content, actual)) != sorted(map(receipt_content, expected)):
        raise RuntimeError("The Shortcuts receipts differ from the expected single deliveries.")
    print(f"The {len(expected)} exact URLs reached their named receivers once.")


if __name__ == "__main__":
    main()
