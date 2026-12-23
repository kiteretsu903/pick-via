#!/usr/bin/env python3
"""Verify native onboarding with simulated default-app consent and no OS default changes."""

import argparse
import json
from pathlib import Path
import time

from fixture import (
    APP,
    assert_receipts,
    fixture_processes,
    launch,
    localized_app,
    settings_helper_processes,
    validate_root,
    verify_running_settings_helper,
)


def native_report(root, app):
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        report = root / "core-onboarding-report.json"
        if report.is_file():
            value = json.loads(report.read_text(encoding="utf-8"))
            if value.get("pid") != verify_running_settings_helper(root, app=app):
                raise RuntimeError("The native onboarding report belongs to another process.")
            if value.get("ok") is not True:
                raise RuntimeError(value.get("error", "The native onboarding check failed."))
            return value
        time.sleep(0.05)
    raise RuntimeError("The native onboarding driver did not report completion.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=(
        "prepare", "prepare-owned", "launch", "step", "owners", "verify-empty", "verify", "verify-owned",
    ))
    parser.add_argument("root", type=Path)
    parser.add_argument("--localized-app", action="store_true",
                        help="Use the fixture's verified copy containing shipping localization resources.")
    args = parser.parse_args()
    root = args.root
    validate_root(root)
    owners = root / "default-ownership-fixture.json"
    preferences = root / "onboarding-preferences.json"
    marker = root / "run-core-onboarding"
    if args.stage in ("prepare", "prepare-owned"):
        if any(path.exists() for path in (owners, preferences, marker, root / "core-onboarding-report.json")):
            raise RuntimeError("Use a fresh fixture directory.")
        own = "pickvia" if args.stage == "prepare-owned" else "competing"
        with owners.open("x", encoding="utf-8") as file:
            json.dump({"owners": {"http": "pickvia", "https": own, "mailto": own}, "allowsChanges": False}, file)
        marker.touch(exist_ok=False)
        print("Prepared native onboarding with simulated owners; real macOS defaults are unchanged.")
        return
    app = localized_app(root) if args.localized_app else APP
    if args.stage == "launch":
        report = root / "core-onboarding-report.json"
        if report.exists() or report.is_symlink():
            raise RuntimeError("Use a fresh fixture without a previous onboarding report.")
        if fixture_processes() or settings_helper_processes() or not owners.is_file() or not marker.is_file():
            raise RuntimeError("Prepare this fixture and quit other PickVia E2E runs before launch.")
        launch(root, app=app, setup_fixture=True)
        return
    if args.stage == "step":
        print(json.loads(preferences.read_text(encoding="utf-8"))["onboardingStep"])
        return
    if args.stage == "owners":
        print(json.dumps(json.loads(owners.read_text(encoding="utf-8")), sort_keys=True))
        return
    if args.stage == "verify-empty":
        assert_receipts(root, [])
        print("No receiver launches.")
        return
    native_report(root, app)
    if json.loads(preferences.read_text(encoding="utf-8"))["onboardingStep"] != 4:
        raise RuntimeError("The native completion action did not persist the completed step.")
    expected = {"http": "pickvia", "https": "pickvia", "mailto": "pickvia" if args.stage == "verify-owned" else "competing"}
    if json.loads(owners.read_text(encoding="utf-8"))["owners"] != expected:
        raise RuntimeError("Native onboarding changed an unexpected simulated default owner.")
    assert_receipts(root, [])
    if args.stage == "verify-owned":
        print("Native Continue actions completed setup with existing ownership and no default claim or receiver launch.")
    else:
        print("Native default-browser consent (refused then accepted), browser selection, and ready step completed without receiver launches.")


if __name__ == "__main__":
    main()
