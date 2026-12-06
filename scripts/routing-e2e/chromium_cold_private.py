#!/usr/bin/env python3
"""Run one named-Private cold cell with an explicitly staged signed browser copy."""

import argparse
import json
from pathlib import Path
import plistlib
import secrets
import subprocess
import sys

from chromium_window import BROWSERS
from fixture import fixture_processes
from fixture import APP, APP_ID

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "browser-e2e"))
from pickvia_e2e_driver import (
    DriverConfig, _browser_static_identity, _is_disposable_chromium_copy, run_driver,
)
from run_browser_matrix import SystemDependencies
from smoke_e2e_runtime import PinnedApplication


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("browser", choices=BROWSERS)
    parser.add_argument("application", type=Path)
    args = parser.parse_args()

    application = args.application
    if not _is_disposable_chromium_copy(application) or application.resolve(strict=True) != application:
        raise RuntimeError("Use a physical copy beneath a private cold browser fixture root.")
    if fixture_processes():
        raise RuntimeError("An isolated PickVia instance is already running.")
    name, bundle, _ = BROWSERS[args.browser]
    if application.name != name + ".app":
        raise RuntimeError("The staged application does not match the selected browser.")
    executable = application / "Contents/MacOS" / name
    version, browser_identity = _browser_static_identity(application, executable, bundle)
    pinned = PinnedApplication.open(APP)
    try:
        info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
        if (info.get("CFBundleIdentifier") != APP_ID
                or info.get("PickViaE2EAutomation") is not True
                or info.get("PickViaE2EAutomationMarker") != "PICKVIA_E2E_AUTOMATION_ENABLED"):
            raise RuntimeError("Build the dedicated PickVia E2E app first.")
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", APP], check=True, timeout=15)
        result = run_driver(DriverConfig(
            e2e_app=APP,
            browser_app=application,
            expected_browser_executable=executable,
            target_id=f"{bundle}||private",
            bundle_identifier=bundle,
            mode="private",
            expected_mechanism="process",
            session_nonce=secrets.token_hex(16),
            profile_strategy="chromium",
            profile_relative_root="profiles/chromium",
            create_profile=True,
            derive_profile_target=True,
            capability="profile-private",
            state="cold",
            e2e_app_identity=SystemDependencies().e2e_identity(pinned),
            browser_app_identity=browser_identity,
        ))
    finally:
        pinned.close()
    print(name, version, json.dumps(result.report, sort_keys=True))
    return result.exit_code


if __name__ == "__main__":
    raise SystemExit(main())
