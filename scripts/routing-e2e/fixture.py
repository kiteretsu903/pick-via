#!/usr/bin/env python3
"""Prepare, launch and read receipts from PickVia's isolated native policy fixture."""

import argparse
import hashlib
import re
import signal
import time
import json
import os
from pathlib import Path
import plistlib
import secrets
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit


HERE = Path(__file__).resolve().parent
APP = HERE.parents[1] / "build-e2e" / "PickVia E2E.app"
APP_ID = "dev.bozhenpeng.PickVia.E2E"
ROLES = ("Work", "Personal")


def executable_uuids(app):
    return (
        macho_uuids(app / "Contents/MacOS/PickVia")
        + macho_uuids(app / "Contents/MacOS/PickViaSettings")
    )

def macho_uuids(executable):
    output = subprocess.check_output(
        ["/usr/bin/dwarfdump", "--uuid", str(executable)], text=True
    )
    return sorted(tuple(line.split()[1:3]) for line in output.splitlines() if line.startswith("UUID: "))

def signed_candidate(path, expected_team):
    if not re.fullmatch(r"[A-Z0-9]{10}", expected_team):
        raise ValueError("Enter the expected Apple Development Team ID.")
    team_app = path.resolve(strict=True)
    if team_app.name != APP.name or team_app == APP.resolve(strict=True):
        raise ValueError("Use a separate signed copy of the repository-built PickVia E2E.app.")
    requirement = f'identifier "{APP_ID}" and anchor apple generic and certificate leaf[subject.OU] = "{expected_team}"'
    subprocess.run(
        ["/usr/bin/codesign", "--verify", "--strict", f"-R={requirement}", str(team_app)], check=True
    )
    uuids = executable_uuids(APP)
    if not uuids or executable_uuids(team_app) != uuids:
        raise ValueError("The signed copy was built from a different local candidate.")
    metadata = Path("Contents/Resources/Metadata.appintents")
    hashes = {}
    for name in ("extract.actionsdata", "version.json"):
        expected = (APP / metadata / name).read_bytes()
        if not expected or (team_app / metadata / name).read_bytes() != expected:
            raise ValueError("The signed copy has different App Intents metadata.")
        hashes[name] = hashlib.sha256(expected).hexdigest()
    return team_app, {"team": expected_team, "executableUUIDs": [list(item) for item in uuids], "metadata": hashes}

def check_receipts(root, expected):
    actual = [json.loads(path.read_text(encoding="utf-8")) for path in (root / "receipts").glob("*.json")]
    def canonicalize(receipts):
        return sorted(json.dumps(receipt, sort_keys=True) for receipt in receipts)
    if canonicalize(actual) != canonicalize(expected):
        raise RuntimeError("The complete native receipt set differs from the expected launches.")

def receipts_wait(root, expected, timeout=5):
    deadline = time.monotonic() + timeout
    while len(list((root / "receipts").glob("*.json"))) < len(expected) and time.monotonic() < deadline:
        time.sleep(0.08)
    files = sorted((path.stat().st_mtime_ns, path) for path in (root / "receipts").glob("*.json"))
    if len({timestamp for timestamp, _ in files}) != len(files):
        raise RuntimeError("Receiver timestamps are tied, so delivery order is inconclusive.")
    records = [json.loads(path.read_text()) for _, path in files]
    if records != [{"receiver": [receiver], "urls": [url]} for url, receiver in expected]:
        raise RuntimeError("The ordered URL receipts differ from the expected single deliveries.")


def stop_fixture_group(group):
    def alive():
        table = subprocess.check_output(["/bin/ps", "-Ao", "pgid=,stat="], text=True)
        return any(int(pgid) == group and not status.startswith("Z")
                   for pgid, status in (line.split() for line in table.splitlines() if line.strip()))

    for signum in (signal.SIGTERM, signal.SIGKILL):
        if not alive():
            return
        try:
            os.killpg(group, signum)
        except ProcessLookupError:
            return
        deadline = time.monotonic() + 3
        while alive() and time.monotonic() < deadline:
            time.sleep(0.08)
    if alive():
        raise RuntimeError("The disposable fixture process group did not stop.")


def localized_app(root):
    app = root / APP.name
    ids = executable_uuids(APP)
    if app.resolve(strict=True) != app or not ids or executable_uuids(app) != ids:
        raise ValueError("Use a physical copy of the current E2E app in this fixture.")
    repo_root = HERE.parents[1]
    resources = app / "Contents/Resources"
    if (resources / "PickVia_PickViaCore.bundle").exists():
        raise ValueError("Unexpected PickVia_PickViaCore.bundle alongside flat localization resources.")
    expected_locales = (repo_root / "Localization/locales.json").read_bytes()
    registry_path = resources / "locales.json"
    if not registry_path.is_file() or registry_path.read_bytes() != expected_locales:
        raise ValueError("Use the shipping localization embedding step for the test app.")
    registry = json.loads(expected_locales)
    for row in registry:
        code = row["code"]
        target_strings = resources / f"{code}.lproj/Localizable.strings"
        source_strings = repo_root / f"Sources/PickViaCore/Resources/{code}.lproj/Localizable.strings"
        target_info_strings = resources / f"{code}.lproj/InfoPlist.strings"
        if (not target_strings.is_file() or target_strings.read_bytes() != source_strings.read_bytes()
                or not target_info_strings.is_file()):
            raise ValueError("Use the shipping localization embedding step for the test app.")
        info_strings = plistlib.loads(target_info_strings.read_bytes())
        if not isinstance(info_strings.get("NSAppleEventsUsageDescription"), str):
            raise ValueError("Missing localized AppleEvents permission string.")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    expected_info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    expected_info["CFBundleLocalizations"] = [row["code"] for row in registry]
    if info != expected_info:
        raise ValueError("Use the shipping localization embedding step for the test app.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", app], check=True)
    return app


def prepare():
    root = Path(tempfile.mkdtemp(prefix="pickvia-e2e-policy-", dir="/private/tmp"))
    receipts = root / "receipts"
    receipts.mkdir(mode=0o700)
    os.mkfifo(root / "status.fifo", 0o600)
    os.mkfifo(root / "provenance.fifo", 0o600)
    binary = root / "Receiver"
    subprocess.run(
        [
            "/usr/bin/xcrun", "swiftc", "-parse-as-library", str(HERE / "receiver.swift"),
            "-o", str(binary),
        ],
        check=True,
    )
    for role in ROLES:
        contents = root / f"{role} Receiver.app" / "Contents"
        macos = contents / "MacOS"
        macos.mkdir(parents=True)
        shutil.copyfile(binary, macos / "Receiver")
        (macos / "Receiver").chmod(0o755)
        with (contents / "Info.plist").open("wb") as plist:
            plistlib.dump(
                {
                    "CFBundleIdentifier": f"{APP_ID}.Receiver{role}",
                    "CFBundleName": f"{role} Receiver",
                    "CFBundleExecutable": "Receiver",
                    "CFBundlePackageType": "APPL",
                    "CFBundleVersion": "1",
                    "CFBundleShortVersionString": "1.0",
                    "LSUIElement": True,
                },
                plist,
            )
        subprocess.run(
            ["/usr/bin/codesign", "--sign", "-", str(contents.parent)], check=True
        )
    print(root)


def validate_root(root):
    if (
        root.resolve(strict=True) != root
        or root.parent != Path("/private/tmp")
        or not root.name.startswith("pickvia-e2e-policy-")
        or root.stat().st_uid != os.getuid()
        or root.stat().st_mode & 0o077
        or not (root / "receipts").is_dir()
    ):
        raise ValueError("Expected a private routing fixture from prepare.")


def launch_environment(root, *, policy_fixtures=True, release_port=None,
                       release_onboarding_step=None, setup_fixture=False, open_clipboard=False):
    values = {
        "TARGET_ID": "pickvia-policy-fixture",
        "BUNDLE_ID": "dev.bozhenpeng.PickVia.E2E.ReceiverWork",
        "MODE": "normal",
        "SESSION_NONCE": secrets.token_hex(16),
        "REQUEST_NONCE": secrets.token_hex(16),
        "SUPPORT_DIR": str(root),
        "STATUS_FIFO": str(root / "status.fifo"),
        "PROVENANCE_FIFO": str(root / "provenance.fifo"),
        "MANUAL_UI": "1",
        "POLICY_FIXTURES": "1" if policy_fixtures else "0",
    }
    if setup_fixture:
        if not policy_fixtures or release_port is not None:
            raise ValueError("Setup testing requires a separate isolated policy fixture.")
        values["SETUP_FIXTURE"] = "1"
    if open_clipboard:
        if not policy_fixtures:
            raise ValueError("Clipboard testing requires an isolated policy fixture.")
        values["OPEN_CLIPBOARD"] = "1"
    if release_port is not None:
        if not policy_fixtures or not 0 <= release_port <= 65535:
            raise ValueError("Release checks require an isolated policy fixture and a loopback port.")
        values["RELEASE_PORT"] = str(release_port)
        if release_onboarding_step is not None:
            if not 1 <= release_onboarding_step <= 6:
                raise ValueError("Expected an earlier PickVia onboarding step.")
            values["RELEASE_ONBOARDING_STEP"] = str(release_onboarding_step)
    return {f"PICKVIA_E2E_{key}": value for key, value in values.items()}


def launch(root, *, app=APP, documents=(), policy_fixtures=True, release_port=None,
           release_onboarding_step=None, initial_web_url=None, setup_fixture=False, open_clipboard=False):
    with (app / "Contents" / "Info.plist").open("rb") as f:
        info = plistlib.load(f)
    if info.get("CFBundleIdentifier") != APP_ID or not info.get("PickViaE2EAutomation"):
        raise ValueError("Build the dedicated E2E app first.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(app)], check=True)
    command = ["/usr/bin/open", "-n", "-a", str(app)]
    for key, value in launch_environment(root,
                                         policy_fixtures=policy_fixtures, release_port=release_port,
                                         release_onboarding_step=release_onboarding_step,
                                         setup_fixture=setup_fixture, open_clipboard=open_clipboard).items():
        command.extend(["--env", f"{key}={value}"])
    for document in documents:
        if not document.is_file() or document.resolve(strict=True) != document or not document.is_relative_to(root):
            raise ValueError("Expected an existing document inside the disposable fixture root.")
        command.append(str(document))
    if initial_web_url is not None:
        url = urlsplit(initial_web_url)
        if (not policy_fixtures or url.scheme != "https" or not url.hostname or not url.hostname.endswith(".fixture.invalid")
                or url.username is not None or url.password is not None):
            raise ValueError("The initial URL must be a synthetic HTTPS link in the policy fixture.")
        command.append(initial_web_url)
    subprocess.run(command, check=True)


def receipts(root):
    paths = sorted((root / "receipts").glob("*.json"), key=lambda path: path.stat().st_mtime_ns)
    print(json.dumps([json.loads(path.read_text()) for path in paths], indent=2))



WORK = f"{APP_ID}.ReceiverWork"
PERSONAL = f"{APP_ID}.ReceiverPersonal"
WORK_TARGET = "com.google.Chrome||normal"
PERSONAL_MAIL = f"mailto|{PERSONAL}"


class FixtureProcessError(RuntimeError):
    pass


def fixture_processes(app=None):
    target = str((app / "Contents/MacOS/PickVia").resolve()) if app is not None else None
    listing = subprocess.check_output(["/bin/ps", "-Ao", "pid=,comm="], text=True)
    pids = []
    for line in listing.splitlines():
        pid, _, executable = line.strip().partition(" ")
        executable = executable.lstrip()
        if (os.path.realpath(executable) == target if target is not None
                else executable.endswith("/PickVia E2E.app/Contents/MacOS/PickVia")):
            pids.append(int(pid))
    return pids


def settings_helper_processes(app=None):
    target = str((app / "Contents/MacOS/PickViaSettings").resolve()) if app is not None else None
    listing = subprocess.check_output(["/bin/ps", "-Ao", "pid=,comm="], text=True)
    pids = []
    for line in listing.splitlines():
        pid, _, executable = line.strip().partition(" ")
        executable = executable.lstrip()
        if (os.path.realpath(executable) == target if target is not None
                else executable.endswith("/PickVia E2E.app/Contents/MacOS/PickViaSettings")):
            pids.append(int(pid))
    return pids


def verify_running_fixture(root, *, app=APP, policy_fixtures=True, only_app=False):
    pids = fixture_processes(app if only_app else None)
    if len(pids) != 1:
        raise FixtureProcessError("Expected exactly one running PickVia E2E instance.")
    try:
        process = subprocess.check_output(["/bin/ps", "eww", "-p", str(pids[0]), "-o", "command="], text=True)
    except subprocess.CalledProcessError as error:
        raise FixtureProcessError("The fixture process exited before delivery.") from error
    expected = (
        str(app / "Contents/MacOS/PickVia"),
        f"PICKVIA_E2E_SUPPORT_DIR={root}",
        "PICKVIA_E2E_MANUAL_UI=1",
        f"PICKVIA_E2E_POLICY_FIXTURES={int(policy_fixtures)}",
    )
    if not process.startswith(expected[0] + " ") or any(token not in process.split() for token in expected[1:]):
        raise FixtureProcessError("The running E2E app is outside this disposable fixture.")
    return pids[0]


def owned_settings_helper_processes(root, *, app=APP, policy_fixtures=True, host_pid=None):
    expected_real = str((app / "Contents/MacOS/PickViaSettings").resolve())
    expected = (
        f"PICKVIA_E2E_SUPPORT_DIR={root}",
        "PICKVIA_E2E_MANUAL_UI=1",
        f"PICKVIA_E2E_POLICY_FIXTURES={int(policy_fixtures)}",
    )
    owned = []
    for pid in settings_helper_processes(app):
        try:
            if host_pid is not None:
                parent_output = subprocess.check_output(
                    ["/bin/ps", "-p", str(pid), "-o", "ppid="], text=True
                )
                if int(parent_output.strip()) != host_pid:
                    continue
            executable_cmd = subprocess.check_output(
                ["/bin/ps", "-p", str(pid), "-o", "comm="], text=True
            ).strip()
            process = subprocess.check_output(
                ["/bin/ps", "eww", "-p", str(pid), "-o", "command="], text=True
            )
        except subprocess.CalledProcessError:
            continue
        if (os.path.realpath(executable_cmd) == expected_real
                and process.startswith(executable_cmd + " ")
                and all(token in process.split() for token in expected)):
            owned.append(pid)
    return owned


def verify_running_settings_helper(root, *, app=APP, policy_fixtures=True, only_app=False):
    host_pid = verify_running_fixture(root, app=app, policy_fixtures=policy_fixtures, only_app=only_app)
    pids = settings_helper_processes(app if only_app else None)
    if len(pids) != 1:
        raise FixtureProcessError("Expected exactly one running PickViaSettings E2E helper.")
    if owned_settings_helper_processes(root, app=app, policy_fixtures=policy_fixtures, host_pid=host_pid) != pids:
        raise FixtureProcessError("The running settings helper is not owned by this disposable fixture.")
    return pids[0]


def send(root, url, *, background, app=APP):
    verify_running_fixture(root, app=app)
    command = ["/usr/bin/open"]
    if background:
        command.append("-g")
    subprocess.run([*command, "-a", str(app), url], check=True)


def stop_fixture(root, *, app=APP, policy_fixtures=True, only_app=False):
    scoped_app = app if only_app else None
    if fixture_processes(scoped_app):
        pid = verify_running_fixture(root, app=app, policy_fixtures=policy_fixtures, only_app=only_app)
        os.kill(pid, signal.SIGTERM)
        deadline = time.monotonic() + 6
        while pid in fixture_processes(scoped_app) and time.monotonic() < deadline:
            time.sleep(0.1)
        if pid in fixture_processes(scoped_app):
            raise RuntimeError("The isolated app did not stop.")
    helper_deadline = time.monotonic() + 1.0
    while (owned_settings_helper_processes(root, app=app, policy_fixtures=policy_fixtures)
           and time.monotonic() < helper_deadline):
        time.sleep(0.05)
    for helper_pid in owned_settings_helper_processes(
        root, app=app, policy_fixtures=policy_fixtures
    ):
        try:
            os.kill(helper_pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    end = time.monotonic() + 4
    while (owned_settings_helper_processes(root, app=app, policy_fixtures=policy_fixtures)
           and time.monotonic() < end):
        time.sleep(0.1)
    if owned_settings_helper_processes(root, app=app, policy_fixtures=policy_fixtures):
        raise RuntimeError("The isolated settings helper did not stop.")


def captures(root):
    for path in (root / "receipts").glob("*.json"):
        receipt = json.loads(path.read_text())
        for url in receipt["urls"]:
            yield url, receipt["receiver"][0]


def matching(root, url):
    return [receiver for value, receiver in captures(root) if value == url]


def expect_receipt(root, url, receiver):
    deadline = time.monotonic() + 5
    while not matching(root, url) and time.monotonic() < deadline:
        time.sleep(0.08)
    if matching(root, url) != [receiver]:
        raise RuntimeError(f"Unexpected receiver or missing exact payload for {url.split(':', 1)[0]}:")


def action(target):
    return {"open": {"_0": target}}


def policy_rule(identifier, name, conditions, target):
    return {"id": identifier, "name": name, "isEnabled": True, "conditions": conditions, "action": action(target)}


def assert_receipts(root, expected):
    files = sorted((path.stat().st_mtime_ns, path) for path in (root / "receipts").glob("*.json"))
    if len({timestamp for timestamp, _ in files}) != len(files):
        raise RuntimeError("Receiver timestamps are tied, so delivery order is inconclusive.")
    records = [json.loads(path.read_text()) for _, path in files]
    if records != [{"receiver": [receiver], "urls": [url]} for url, receiver in expected]:
        raise RuntimeError("The ordered URL receipts differ from the expected single deliveries.")

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("prepare")
    commands.add_parser("launch").add_argument("root", type=Path)
    commands.add_parser("receipts").add_argument("root", type=Path)
    action = parser.parse_args()
    if action.command == "prepare":
        prepare()
    else:
        validate_root(action.root)
        {"launch": launch, "receipts": receipts}[action.command](action.root)


if __name__ == "__main__":
    main()
