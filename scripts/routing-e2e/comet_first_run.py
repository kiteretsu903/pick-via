#!/usr/bin/env python3
"""Compare direct and PickVia links while a disposable Comet profile is in first-run setup."""

import argparse
from contextlib import ExitStack, contextmanager
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import time

from browser_fixture import _ProcessDisappeared, _darwin_process_identity, _terminate_exact_browser_process, process_invocation
from chromium_private_policy import open_fifo, read_records
from chromium_window import (
    PROFILE_ID, history_counts, pickvia_environment, receiver, running_browser, running_pickvia,
    seed_fixture, verify_browser_process, verify_requests, write_config,
)
from fixture import fixture_processes
from fixture import APP, APP_ID, validate_root
from source_app import wait_until


BUNDLE = "ai.perplexity.comet"
TEAM = "7S8W4W365S"
VERSION = "157.0.8103.366"
ONBOARDING = "chrome://perplexity-onboarding/"
DIRECT = "/direct-control/guide%2Fread?value=one%2Btwo&tag=x&tag=y#direct%23exact"
ROUTED = "/from-pickvia/guide%2Fread?q=three%20four&tag=x&tag=y#dispatch%23exact"


def verified_comet(app):
    if (app.resolve(strict=True) != app or app.name != "Comet.app"
            or app.parent.parent != Path.home() / "Applications"
            or not app.parent.name.startswith("PickVia-Comet-E2E.")):
        raise ValueError("Use a physical disposable Comet.app under ~/Applications/PickVia-Comet-E2E.*.")
    requirement = f'anchor apple generic and identifier "{BUNDLE}" and certificate leaf[subject.OU] = "{TEAM}"'
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=" + requirement, app],
                   check=True, timeout=15)
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleShortVersionString") != VERSION or info.get("CFBundleExecutable") != "Comet":
        raise RuntimeError(f"Expected the reviewed Comet {VERSION} build and executable.")
    assessment = subprocess.run(["/usr/sbin/spctl", "--assess", "--type", "execute", "--verbose=4", app],
                                check=True, timeout=15, capture_output=True, text=True,
                                env={**os.environ, "LC_ALL": "C"})
    if "source=Notarized Developer ID" not in assessment.stderr.splitlines():
        raise RuntimeError("Gatekeeper did not identify the Comet copy as notarized Developer ID code.")
    return app / "Contents/MacOS/Comet"


def first_run_tabs(devtools):
    tabs = devtools.pages()
    return tabs if [address for address, _ in tabs.values()] == [ONBOARDING] else None


def confirm_first_run(devtools, pages, ledger):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        verify_requests(ledger, [])
        if devtools.pages() != pages:
            raise RuntimeError("The browser changed tabs during the first-run control.")
        time.sleep(0.1)


def app_processes(app):
    listing = subprocess.check_output(["/bin/ps", "-Ao", "pid=,comm="], text=True, timeout=5)
    for line in listing.splitlines():
        pid, _, path = line.strip().partition(" ")
        if not path.lstrip().startswith(str(app) + "/Contents/"):
            continue
        try:
            identity = _darwin_process_identity(int(pid))
        except _ProcessDisappeared:
            continue
        if identity.executable.is_relative_to(app / "Contents"):
            yield identity


def stop_browser_child(browser):
    if browser.poll() is None:
        browser.terminate()
        try:
            browser.wait(timeout=5)
        except subprocess.TimeoutExpired:
            browser.kill()
            browser.wait(timeout=5)


@contextmanager
def own_app_processes(app, home):
    if list(app_processes(app)):
        raise RuntimeError("The disposable Comet copy is already running.")
    try:
        yield
    finally:
        deadline = time.monotonic() + 8
        for identity in app_processes(app):
            try:
                _, environment = process_invocation(identity.pid)
            except OSError:
                continue
            if environment.get("CFFIXED_USER_HOME") == str(home):
                _terminate_exact_browser_process(identity, identity.executable, deadline)
        if list(app_processes(app)):
            raise RuntimeError("A process from the disposable Comet copy did not stop.")


def run(root, app):
    if fixture_processes():
        raise RuntimeError("Quit other isolated PickVia E2E instances first.")
    binary = verified_comet(app)
    picker_info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    if picker_info.get("CFBundleIdentifier") != APP_ID or picker_info.get("PickViaE2EAutomation") is not True:
        raise RuntimeError("Build the dedicated PickVia E2E app first.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", APP], check=True, timeout=15)
    home, data = seed_fixture(root, BUNDLE)
    write_config(root, BUNDLE, "Comet", data / PROFILE_ID, new_window=False)
    environment = pickvia_environment(root, home, BUNDLE)
    environment["PICKVIA_E2E_MANUAL_UI"] = "0"
    session = environment["PICKVIA_E2E_SESSION_NONCE"]
    with (
        own_app_processes(app, home),
        receiver(root) as (origin, ledger),
        running_browser(root, home, data, binary, origin, stop_browser=stop_browser_child) as (
            browser, devtools, arguments,
        ),
    ):
        pages = wait_until(lambda: first_run_tabs(devtools), "Comet did not settle on its first-run tab.", timeout=20)
        identity = verify_browser_process(browser, app, binary, BUNDLE, data, arguments)
        direct_url = origin + DIRECT
        routed_url = origin + ROUTED
        subprocess.run([binary, f"--user-data-dir={data}", f"--profile-directory={PROFILE_ID}", direct_url],
                       env={"HOME": str(home), "CFFIXED_USER_HOME": str(home), "PATH": "/usr/bin:/bin"},
                       check=True, timeout=12, capture_output=True)
        confirm_first_run(devtools, pages, ledger)
        with ExitStack() as stack:
            status = open_fifo(stack, root / "status.fifo")
            provenance = open_fifo(stack, root / "provenance.fifo")
            picker = stack.enter_context(running_pickvia(root, APP, environment))
            if fixture_processes() != [picker.pid] or _darwin_process_identity(picker.pid) != picker:
                raise RuntimeError("PickVia's isolated process changed before native delivery.")
            subprocess.run(["/usr/bin/open", "-g", "-a", APP, routed_url], check=True, timeout=8)
            status_buffer, provenance_buffer = bytearray(), bytearray()
            wait_until(lambda: read_records(provenance, provenance_buffer), "PickVia emitted no launch record.")
            confirm_first_run(devtools, pages, ledger)
            if read_records(status, status_buffer) != [{"session": session, "outcome": "selected"}]:
                raise RuntimeError("PickVia did not record one authenticated target selection.")
            records = read_records(provenance, provenance_buffer)
            if len(records) != 1:
                raise RuntimeError("Expected one launch record.")
            record = records[0]
            pid = record.pop("processIdentifier", None)
            expected = {"session": session, "request": environment["PICKVIA_E2E_REQUEST_NONCE"],
                        "target": environment["PICKVIA_E2E_TARGET_ID"], "bundleIdentifier": BUNDLE,
                        "mode": "normal", "mechanism": "process", "outcome": "launch-observed"}
            if record != expected or type(pid) is not int or pid <= 0:
                raise RuntimeError("PickVia did not record the expected Comet process launch.")
            if pid == browser.pid or any(process.pid == pid for process in app_processes(app)):
                raise RuntimeError("The recorded command did not exit independently of the original browser.")
        if verify_browser_process(browser, app, binary, BUNDLE, data, arguments) != identity:
            raise RuntimeError("The waiting Comet process changed during the check.")
        devtools.call("Browser.close")
        if browser.wait(timeout=10) != 0:
            raise RuntimeError("Comet did not shut down normally.")
    verify_requests(ledger, [])
    for profile in (PROFILE_ID, "Default"):
        if history_counts(data / profile, [direct_url, routed_url]) != [0, 0]:
            raise RuntimeError(f"A test URL unexpectedly reached History in {profile}.")
    print(f"Comet {VERSION} stayed on {ONBOARDING}.")
    print(f"Direct input: {direct_url}")
    print(f"PickVia input: {routed_url}")
    print("PickVia reported named-profile selection and process launch.")
    print("Zero tab changes, test-page requests or saved visits.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    validate_root(args.root)

    def terminate(signum, _frame):
        raise SystemExit(128 + signum)

    os.umask(0o077)
    for signum in (signal.SIGINT, signal.SIGTERM):
        signal.signal(signum, terminate)
    run(args.root, args.app)


if __name__ == "__main__":
    main()
