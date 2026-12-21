#!/usr/bin/env python3
"""Exercise every language in the native Settings popup in an isolated localized app."""

import argparse
import json
from pathlib import Path
import time

from fixture import (
    fixture_processes,
    launch,
    localized_app,
    settings_helper_processes,
    stop_fixture,
    validate_root,
    verify_running_settings_helper,
)


def run(root):
    if fixture_processes() or settings_helper_processes() or any((root / "receipts").iterdir()):
        raise RuntimeError("Use a fresh fixture and quit older PickVia E2E instances.")
    app = localized_app(root)
    (root / "run-core-settings").touch(exist_ok=False)
    try:
        launch(root, app=app)
        deadline = time.monotonic() + 8
        while (not fixture_processes() or not settings_helper_processes()) and time.monotonic() < deadline:
            time.sleep(0.04)
        helper_pid = verify_running_settings_helper(root, app=app)
        deadline = time.monotonic() + 180
        while time.monotonic() < deadline:
            failed = root / "core-settings-failed.json"
            if failed.is_file():
                raise RuntimeError(json.loads(failed.read_text()).get("error", "Native Settings failed."))
            complete = root / "core-settings-complete.json"
            if complete.is_file():
                value = json.loads(complete.read_text())
                if value["pid"] != helper_pid or verify_running_settings_helper(root, app=app) != helper_pid:
                    raise RuntimeError("A different fixture process reported the Settings result.")
                if len(value["locales"]) != 80 or value.get("persistentDomainUnchanged") is not True:
                    raise RuntimeError("Not every language passed, or persistent preferences changed.")
                for code in value["locales"]:
                    row = json.loads((root / f"core-settings-locale-{code}.json").read_text())
                    if (row["pid"] != helper_pid or row["locales"] != [code] or len(row["sidebar"]) != 5
                            or len(row["controls"]) != 7 or not row["selectedName"]):
                        raise RuntimeError(f"Incomplete native Settings evidence for {code}.")
                for code in ("de", "ar", "zh-Hant"):
                    if not (root / f"core-settings-{code}.png").read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
                        raise RuntimeError(f"Missing native content capture for {code}.")
                if any((root / "receipts").iterdir()):
                    raise RuntimeError("Settings language testing unexpectedly routed a request.")
                print("All 80 native popup selections refreshed the five Settings sidebar labels and preserved unrelated controls.")
                print("German, Arabic and Traditional Chinese passed sidebar direction checks and native NSView captures.")
                print("The original language was restored; the persistent app preference domain is unchanged. Language persistence was not tested.")
                return
            time.sleep(0.05)
        raise RuntimeError("The native Settings language check did not complete.")
    finally:
        stop_fixture(root, app=app)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    validate_root(args.root)
    run(args.root)
