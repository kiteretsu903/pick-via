#!/usr/bin/env python3
"""Verify what a read-only sandboxed receiver can actually open."""

import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess
import time
import uuid

from file_matrix import file_url, handler
from fixture import WORK, fixture_processes, send, verify_running_fixture
from fixture import APP, HERE, launch, validate_root


DOCUMENT = Path("Probe document.md")
OUTSIDE = Path("Outside control.txt")
PLATFORM_DOCUMENT = Path("Platform control.md")
FILES = {
    DOCUMENT: b"Disposable document for the read-only sandbox probe.\n",
    OUTSIDE: b"Disposable file outside the delivered scope.\n",
    PLATFORM_DOCUMENT: b"Separate direct platform document control.\n",
}
ENTITLEMENTS = {"com.apple.security.app-sandbox": True, "com.apple.security.files.user-selected.read-only": True}
SUBSYSTEM = "dev.bozhenpeng.PickVia.E2E.FileAccess"


def candidate(root, name="Work Receiver.app"):
    if Path(name).name != name or not name.endswith(".app"):
        raise ValueError("Expected a receiver bundle name inside the disposable root.")
    receiver = root / name
    executable = receiver / "Contents/MacOS/Receiver"
    info = receiver / "Contents/Info.plist"
    if any(path.resolve(strict=True) != path for path in (receiver, executable, info)):
        raise ValueError("The disposable receiver must use its physical bundle path.")
    if any(not path.is_file() or path.stat().st_nlink != 1 for path in (executable, info)):
        raise ValueError("Expected a physical fixture executable and metadata file.")
    metadata = plistlib.loads(info.read_bytes())
    if metadata["CFBundleIdentifier"] != WORK or metadata["CFBundleExecutable"] != "Receiver":
        raise ValueError("Use the fixture's Work receiver.")
    return receiver, executable, info, metadata


def prepare(root, identity):
    if fixture_processes() or any((root / "receipts").iterdir()):
        raise RuntimeError("Use a fresh fixture with no running PickVia E2E app.")
    outputs = ("files", "file-sandbox-entitlements.plist", "SandboxedFileReceiver", "routing-policies.json")
    if any((root / name).exists() or (root / name).is_symlink() for name in outputs):
        raise ValueError("Use a fresh fixture with no sandbox test outputs.")
    receiver, executable, info, metadata = candidate(root)
    if metadata.get("PickViaFileProbeRun"):
        raise ValueError("This receiver has already been configured.")
    run = str(uuid.uuid4()).upper()
    metadata["PickViaFileProbeRun"] = run
    info.write_bytes(plistlib.dumps(metadata))
    entitlements = root / "file-sandbox-entitlements.plist"
    with entitlements.open("xb") as stream:
        plistlib.dump(ENTITLEMENTS, stream)
    build = root / "SandboxedFileReceiver"
    subprocess.run(["/usr/bin/xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
                    HERE / "sandboxed_file_receiver.swift", "-o", build], check=True)
    build.replace(executable)
    subprocess.run(["/usr/bin/codesign", "--force", "--sign", identity, "--entitlements", entitlements, receiver],
                   check=True)
    (root / "files").mkdir(mode=0o700)
    for relative, contents in FILES.items():
        path = root / "files" / relative
        with path.open("xb") as stream:
            stream.write(contents)
        path.chmod(0o600)
    ask = {"usualAction": {"ask": {}}, "rules": []}
    with (root / "routing-policies.json").open("x") as output:
        json.dump({"web": ask, "mail": ask, "fileHandlers": [
            handler("Probe document", [("fileExtension", "md")], WORK),
        ]}, output)
    launch(root)


def verify_receiver(root, team):
    receiver, executable, _, metadata = candidate(root)
    run = metadata["PickViaFileProbeRun"]
    if str(uuid.UUID(run)).upper() != run:
        raise ValueError("Missing canonical run identifier.")
    requirement = f'identifier "{WORK}" and anchor apple generic and certificate leaf[subject.OU] = "{team}"'
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", f"-R={requirement}", receiver], check=True)
    actual = subprocess.check_output(["/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", receiver],
                                     stderr=subprocess.DEVNULL)
    if plistlib.loads(actual) != ENTITLEMENTS:
        raise ValueError("The receiver requires App Sandbox and read-only user-selected file access only.")
    for relative, contents in FILES.items():
        path = root / "files" / relative
        if path.resolve(strict=True) != path or not path.is_file() or path.read_bytes() != contents:
            raise ValueError("The probe inputs differ from the synthetic fixture.")
    return receiver, executable, run


def reports(executable, run):
    prefix = f"PICKVIA_FILE_PROBE {run} "
    output = subprocess.check_output([
        "/usr/bin/log", "show", "--last", "10m", "--style", "json", "--predicate",
        f'subsystem == "{SUBSYSTEM}" AND category == "Sandbox" AND eventMessage BEGINSWITH "{prefix}"',
    ])
    events = json.loads(output)
    if any(event["processImagePath"] != str(executable) for event in events):
        raise RuntimeError("A receipt came from a process outside the signed fixture.")
    return [event["eventMessage"].removeprefix(prefix) for event in events]


def expect(executable, run, expected):
    deadline = time.monotonic() + 10
    while True:
        actual = reports(executable, run)
        if len(actual) >= len(expected) or time.monotonic() >= deadline:
            break
        time.sleep(0.2)
    if actual != expected:
        raise RuntimeError(f"Sandbox reports differ. Expected {expected}, observed {actual}.")


def wait_for_exit(executable):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        processes = subprocess.check_output(["/bin/ps", "-Ao", "comm="], text=True).splitlines()
        if str(executable) not in [process.strip() for process in processes]:
            return
        time.sleep(0.1)
    raise RuntimeError("The disposable receiver did not exit between cases.")


def verify(root, team):
    verify_running_fixture(root)
    receiver, executable, run = verify_receiver(root, team)
    expect(executable, run, [])
    subprocess.run(["/usr/bin/open", "-g", "-n", "-W", "-a", receiver, "--args", "--probe-without-document"],
                   check=True, timeout=15)
    expected = ["baseline denied denied"]
    expect(executable, run, expected)
    print("Without an open event, the sandbox denied the document and sibling reads.", flush=True)
    files = root / "files"
    send(root, str(files / DOCUMENT), background=True)
    expected.append(f"document {file_url(files / DOCUMENT)} {hashlib.sha256(FILES[DOCUMENT]).hexdigest()} denied")
    expect(executable, run, expected)
    wait_for_exit(executable)
    verify_running_fixture(root)
    print("PickVia's document delivery preserved the exact data and denied the sibling.", flush=True)
    subprocess.run(["/usr/bin/open", "-g", "-n", "-W", "-a", receiver, files / PLATFORM_DOCUMENT],
                   check=True, timeout=15)
    expected.append(f"platform-document {file_url(files / PLATFORM_DOCUMENT)} {hashlib.sha256(FILES[PLATFORM_DOCUMENT]).hexdigest()} denied")
    expect(executable, run, expected)
    wait_for_exit(executable)
    if any((root / "receipts").iterdir()):
        raise RuntimeError("An ordinary receiver unexpectedly handled a sandbox-specific case.")
    print("The independent direct platform control preserved the same limited access.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("launch", "verify"))
    parser.add_argument("root", type=Path)
    parser.add_argument("--signing-identity")
    parser.add_argument("--team-id")
    args = parser.parse_args()
    validate_root(args.root)
    if args.stage == "launch":
        if not re.fullmatch(r"[0-9A-F]{40}", args.signing_identity or ""):
            parser.error("Launch requires an Apple Development signing fingerprint.")
        prepare(args.root, args.signing_identity)
    else:
        if not re.fullmatch(r"[A-Z0-9]{10}", args.team_id or ""):
            parser.error("Verify requires the expected Apple signing team.")
        verify(args.root, args.team_id)


if __name__ == "__main__":
    main()
