#!/usr/bin/env python3
"""Exercise source-app attribution through standard macOS URL delivery."""

import argparse
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import time

from fixture import APP, HERE, PERSONAL, WORK, fixture_processes, launch, receipts_wait, validate_root, verify_running_fixture


SOURCE_ID = "dev.bozhenpeng.PickVia.E2E.NativeSource"
SOURCE = Path("Synthetic Native Source.app")
EXECUTABLE = SOURCE / "Contents/MacOS/Source"
ALTERNATE = Path("Synthetic Alternate Source.app")
ALTERNATE_ID = "dev.bozhenpeng.PickVia.E2E.AlternateSource"
UNLISTED = Path("Synthetic Unlisted Source.app")
UNLISTED_ID = SOURCE_ID + ".Unlisted"
RULE_NAME = "Synthetic source app"
CASES = ("direct", "waiting", "exited")
SOURCE_LIST_CASES = ("direct", "alternate-direct", "unlisted-direct", "nonmatching-direct", "exited")


def url(case):
    host = "ordinary-source.fixture.invalid" if case == "nonmatching-direct" else "source-app.fixture.invalid"
    return f"https://{host}/{case}?q=a%2Bb&tag=x&tag=y#exact"


def action(target):
    return {"open": {"_0": target}}


def policy_rule(identifier, name, conditions, target):
    return {"id": identifier, "name": name, "isEnabled": True, "conditions": conditions, "action": action(target)}


def stage_source(root, source, identifier):
    binary = root / source / "Contents/MacOS/Source"
    binary.parent.mkdir(parents=True)
    (root / source / "Contents/Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": identifier, "CFBundleName": source.stem,
        "CFBundleExecutable": binary.name, "CFBundleVersion": "1", "CFBundlePackageType": "APPL",
        "LSUIElement": True,
    }))
    if source == SOURCE:
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-parse-as-library", str(HERE / "source_app.swift"),
                        "-o", binary], check=True)
    else:
        shutil.copy2(root / EXECUTABLE, binary)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", root / source], check=True)
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", root / source], check=True)


def prepare(root, source_list=False):
    stage_source(root, SOURCE, SOURCE_ID)
    conditions = [{"sourceApp": {"_0": SOURCE_ID}}]
    if source_list:
        stage_source(root, ALTERNATE, ALTERNATE_ID)
        stage_source(root, UNLISTED, UNLISTED_ID)
        conditions = [{"sourceApps": {"_0": [SOURCE_ID, ALTERNATE_ID]}},
                      {"host": {"_0": "source-app.fixture.invalid", "includeSubdomains": False}}]
    settings = {
        "web": {"usualAction": action("com.microsoft.edgemac||normal"), "rules": [
            policy_rule("3A55DEF7-71A0-471A-84FA-4FB3BD820ED4", RULE_NAME,
                        conditions, "com.google.Chrome||normal")
        ]},
        "mail": {"usualAction": {"ask": {}}, "rules": []},
    }
    with (root / "routing-policies.json").open("x", encoding="utf-8") as output:
        json.dump(settings, output)


def wait_until(read, error, timeout=8):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if result := read():
            return result
        time.sleep(0.05)
    raise RuntimeError(error)


def stop_source(root, source=SOURCE):
    exact = str(root / source / "Contents/MacOS/Source")

    def source_pids():
        listing = subprocess.check_output(["/bin/ps", "-Aww", "-o", "pid=,comm="], text=True)
        for line in listing.splitlines():
            pid, _, executable = line.strip().partition(" ")
            if executable.lstrip() == exact:
                yield int(pid)

    for pid in source_pids():
        os.kill(pid, signal.SIGTERM)
    wait_until(lambda: not any(source_pids()), "Disposable source app did not quit.")


def submit(root, case, pid, source=SOURCE):
    exited = case.endswith("exited")
    if exited:
        os.kill(pid, signal.SIGSTOP)
    try:
        subprocess.run(["/usr/bin/open", "-g", "-n", "-a", root / source, "--args", APP, case],
                       check=True, timeout=8)
        if exited:
            wait_until(lambda: (root / f"source-{case}-child-exited").is_file(),
                       "The CLI sender did not exit while the isolated receiver was paused.")
    finally:
        if exited:
            os.kill(pid, signal.SIGCONT)


def stop_picker(root, pid):
    if pid is not None and pid in fixture_processes() and verify_running_fixture(root) == pid:
        os.kill(pid, signal.SIGTERM)
        wait_until(lambda: pid not in fixture_processes(), "Disposable PickVia did not quit.")


def verify_source_list_policy(root):
    policy = json.loads((root / "routing-policies.json").read_bytes())["web"]
    expected = [
        {"sourceApps": {"_0": [SOURCE_ID, ALTERNATE_ID]}},
        {"host": {"_0": "source-app.fixture.invalid", "includeSubdomains": False}},
    ]
    rule, = policy["rules"]
    if (rule["name"] != RULE_NAME or not rule["isEnabled"] or rule["conditions"] != expected
            or policy["usualAction"] != action("com.microsoft.edgemac||normal")
            or rule["action"] != action("com.google.Chrome||normal")):
        raise RuntimeError("The configured source-app list or usual route changed across restart.")


def run(root, source_list=False):
    if fixture_processes():
        raise RuntimeError("Quit other isolated PickVia processes before the source-app check.")
    receipts_wait(root, [])
    prepare(root, source_list)
    if source_list:
        verify_source_list_policy(root)
    pid = None
    try:
        launch(root)
        wait_until(fixture_processes, "The isolated PickVia process did not start.")
        pid = verify_running_fixture(root)
        expected = []
        cases = SOURCE_LIST_CASES if source_list else CASES
        sources = {
            "alternate-direct": (ALTERNATE, ALTERNATE_ID),
            "unlisted-direct": (UNLISTED, UNLISTED_ID),
            "waiting": (SOURCE, None),
            "exited": (SOURCE, None),
        }
        for case in cases:
            if verify_running_fixture(root) != pid:
                raise RuntimeError("The isolated PickVia process changed between cases.")
            if case == "alternate-direct":
                stop_picker(root, pid)
                launch(root)
                wait_until(fixture_processes, "The isolated PickVia process did not restart.")
                pid = verify_running_fixture(root)
                verify_source_list_policy(root)
            bundle, source = sources.get(case, (SOURCE, SOURCE_ID))
            submit(root, case, pid, bundle)
            matched = source in (SOURCE_ID, ALTERNATE_ID) and case != "nonmatching-direct"
            destination = WORK if matched else PERSONAL
            expected.append((url(case), destination))
            receipts_wait(root, expected)
            print(f"{case}: {destination} received {url(case)} once. Expected source match: {source or 'none'}.", flush=True)
            stop_source(root, bundle)
    finally:
        try:
            stop_picker(root, pid)
        finally:
            stop_source(root)
            if source_list:
                stop_source(root, ALTERNATE)
                stop_source(root, UNLISTED)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--source-list", action="store_true", help="Verify any-of matching and restart with two source apps.")
    args = parser.parse_args()
    validate_root(args.root)
    run(args.root, args.source_list)


if __name__ == "__main__":
    main()
