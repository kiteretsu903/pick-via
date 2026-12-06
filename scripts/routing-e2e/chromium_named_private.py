#!/usr/bin/env python3
"""Prove native named Private routing in Chrome or Brave with two disposable profiles."""

import argparse
from contextlib import ExitStack, contextmanager
import json
import os
from pathlib import Path
import plistlib
import signal
import subprocess
import time
from urllib.parse import urlsplit

from browser_fixture import (
    _ProcessDisappeared, _darwin_process_identity, _terminate_exact_browser_process, process_invocation,
)
from chromium_private_policy import open_fifo, read_records
from chromium_window import (
    BROWSERS, PROFILE_ID, history_counts, one_tab, pickvia_environment, receiver, running_browser,
    running_pickvia, seed_fixture, tab_snapshot, verified_browser, verify_browser_process,
    verify_requests, wait_for_requests, write_config,
)
from fixture import fixture_processes, policy_rule
from fixture import APP, APP_ID, validate_root
from source_app import wait_until


NAMED_ID = "Profile 2"
NAMED_LABEL = "PickVia E2E Second"
ORDINARY_ONE = "/normal-one/guide%2Fsample?tag=one%2Btwo&tag=x"
ORDINARY_TWO = "/normal-two/guide%2Fsample?tag=one%2Btwo&tag=y"
PRIVATE = [f"/private-{stage}/guide%2Fsample?tag=one%2Btwo&tag=x&tag=y"
           for stage in ("first", "warm", "reopened")]


def require_unmanaged_root(bundle):
    subprocess.run(["/usr/bin/swift", "-e", """
import Foundation
import CoreFoundation
let domain = CommandLine.arguments[1] as CFString
if !CFPreferencesAppSynchronize(domain) || CFPreferencesAppValueIsForced("UserDataDir" as CFString, domain) {
  exit(1)
}
""", bundle], check=True, timeout=20)


def append_profile(data):
    profile = data / NAMED_ID
    profile.mkdir(mode=0o700)
    with (profile / "Preferences").open("x") as output:
        json.dump({"profile": {"name": NAMED_LABEL},
                   "browser": {"check_default_browser": False}}, output)
    path = data / "Local State"
    details = json.loads(path.read_bytes())
    details["profile"]["info_cache"][NAMED_ID] = {"name": NAMED_LABEL}
    path.write_text(json.dumps(details))
    return profile


@contextmanager
def retire_fixture_secondaries(app, home, data):
    # The warm process owns its own group. A forwarding subprocess launched by
    # PickVia is separate, so retire only generations carrying this fixture's root.
    prefix = str(app / "Contents") + "/"

    def current_product_processes():
        listing = subprocess.check_output(
            ["/bin/ps", "-ww", "-U", str(os.getuid()), "-o", "pid=,comm="],
            text=True, timeout=5,
        )
        for line in listing.splitlines():
            pid, executable = line.split(maxsplit=1)
            if not executable.startswith(prefix):
                continue
            try:
                identity = _darwin_process_identity(int(pid))
            except _ProcessDisappeared:
                continue
            if str(identity.executable).startswith(prefix):
                yield identity

    baseline = {identity.generation_key for identity in current_product_processes()}
    try:
        yield
    finally:
        deadline = time.monotonic() + 8
        stable_sweeps = 0
        while stable_sweeps < 2:
            if time.monotonic() >= deadline:
                raise RuntimeError("Disposable browser processes did not become quiescent.")
            found = False
            for identity in current_product_processes():
                if identity.generation_key in baseline:
                    continue
                try:
                    arguments, environment = process_invocation(identity.pid)
                    if _darwin_process_identity(identity.pid).generation_key != identity.generation_key:
                        continue
                except _ProcessDisappeared:
                    continue
                except OSError:
                    try:
                        if _darwin_process_identity(identity.pid).generation_key != identity.generation_key:
                            continue
                    except _ProcessDisappeared:
                        continue
                    raise
                if (environment.get("CFFIXED_USER_HOME") != str(home)
                        and f"--user-data-dir={data}" not in arguments):
                    continue
                found = True
                if not _terminate_exact_browser_process(identity, identity.executable, deadline):
                    raise RuntimeError("A signed process from this disposable profile did not stop.")
            stable_sweeps = 0 if found else stable_sweeps + 1
            time.sleep(0.10)


@contextmanager
def page_session(devtools, tab):
    session = devtools.call("Target.attachToTarget", targetId=tab, flatten=True)["sessionId"]
    try:
        yield session
    finally:
        devtools.call("Target.detachFromTarget", sessionId=session)


def evaluate(devtools, session, expression):
    response = devtools.call("Runtime.evaluate", session=session, expression=expression, returnByValue=True)
    if "exceptionDetails" in response:
        raise RuntimeError("Could not read the controlled browser page.")
    return response["result"].get("value")


def cookies(devtools, tab, url, expected, *, add=None):
    with page_session(devtools, tab) as session:
        condition = f"location.href === {json.dumps(url)} && document.readyState === 'complete'"
        wait_until(lambda: evaluate(devtools, session, condition), "The browser did not finish the exact loopback page.")
        if evaluate(devtools, session, "document.cookie") != expected:
            raise RuntimeError("The controlled cookie was absent or crossed profile contexts.")
        if add:
            value = add + "; Max-Age=600; Path=/; SameSite=Lax"
            if evaluate(devtools, session, f"document.cookie = {json.dumps(value)}; document.cookie") != add:
                raise RuntimeError("The browser did not read back its synthetic cookie.")


def version_profile(devtools, tab, profile):
    with page_session(devtools, tab) as session:
        devtools.call("Page.navigate", session=session, url="chrome://version/")
        expression = "document.getElementById('profile_path')?.textContent.trim()"
        path = wait_until(lambda: evaluate(devtools, session, expression), "The local version page did not show its profile.")
        if path != str(profile):
            raise RuntimeError("The browser used a profile other than the requested physical directory.")


def native_route(root, home, app, bundle, profile, mode, url, devtools, *, saved_rule=False):
    target = f"{bundle}|{profile.name}|{mode}"
    write_config(root, bundle, app.stem, profile, new_window=False, mode=mode, profile_name=NAMED_LABEL)
    env = pickvia_environment(root, home, bundle)
    env.update(PICKVIA_E2E_TARGET_ID=target, PICKVIA_E2E_MODE=mode,
               PICKVIA_E2E_MANUAL_UI="1" if saved_rule else "0")
    if saved_rule:
        ask = {"usualAction": {"ask": {}}, "rules": []}
        rule = policy_rule(
            "211BA723-AEFD-4FB3-82DF-40D05D982B7B", "Named private loopback",
            [{"host": {"_0": "127.0.0.1", "includeSubdomains": False}},
             {"path": {"_0": urlsplit(url).path}}], target,
        )
        policies = {"web": {**ask, "rules": [rule]}, "mail": ask}
        (root / "routing-policies.json").write_text(json.dumps(policies))
    status_buffer, provenance_buffer = bytearray(), bytearray()
    with ExitStack() as stack:
        status = open_fifo(stack, root / "status.fifo")
        provenance = open_fifo(stack, root / "provenance.fifo")
        picker = stack.enter_context(running_pickvia(root, APP, env))
        if fixture_processes() != [picker.pid] or _darwin_process_identity(picker.pid).generation_key != picker.generation_key:
            raise RuntimeError("PickVia's isolated process changed before native delivery.")
        subprocess.run(["/usr/bin/open", "-g", "-a", APP, url], check=True, timeout=8)
        wait_until(lambda: read_records(provenance, provenance_buffer), "The browser launch record was missing.")
        tab = wait_until(lambda: one_tab(devtools, url), "The exact named tab never opened.")
        read_records(status, status_buffer)
        read_records(provenance, provenance_buffer)
    session = env["PICKVIA_E2E_SESSION_NONCE"]
    if saved_rule:
        if status_buffer:
            raise RuntimeError("Direct rule routing unexpectedly produced an automated chooser status.")
    elif read_complete(status_buffer) != [{"session": session, "outcome": "selected"}]:
        raise RuntimeError("The authenticated status differed from one selection.")
    record, = read_complete(provenance_buffer)
    expected = {"session": session, "request": env["PICKVIA_E2E_REQUEST_NONCE"], "target": target,
                "bundleIdentifier": bundle, "mode": mode, "mechanism": "process", "outcome": "launch-observed"}
    pid = record.pop("processIdentifier", None)
    if record != expected or type(pid) is not int or pid <= 0:
        raise RuntimeError("The authenticated launch did not match the named destination.")
    return tab


def read_complete(buffer):
    if not buffer.endswith(b"\n"):
        raise RuntimeError("An authenticated record was incomplete.")
    return [json.loads(line) for line in buffer.splitlines()]


def verify_pickvia_fixture():
    if fixture_processes():
        raise RuntimeError("Quit other isolated PickVia E2E instances first.")
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != APP_ID or info.get("PickViaE2EAutomation") is not True:
        raise RuntimeError("Build the isolated PickVia E2E app first.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", APP], check=True, timeout=15)


def seed_named_pair(root, bundle):
    home, data = seed_fixture(root, bundle)
    profile = append_profile(data)
    grant = root / "profile-grant.json"
    manifest = json.loads(grant.read_bytes())
    manifest["schemaVersion"] = 2
    grant.write_text(json.dumps(manifest))
    return home, data, profile


def run(root, browser_name):
    verify_pickvia_fixture()
    app, binary, bundle, version = verified_browser(browser_name)
    require_unmanaged_root(bundle)
    home, data, profile = seed_named_pair(root, bundle)
    normal_paths = [ORDINARY_ONE, ORDINARY_TWO]
    expected = []
    with (
        retire_fixture_secondaries(app, home, data),
        receiver(root) as (origin, ledger),
        running_browser(root, home, data, binary, origin) as (browser, devtools, args),
    ):
        ordinary = [origin + request + "#ordinary%23exact" for request in normal_paths]
        private = [origin + request + "#private%23exact" for request in PRIVATE]
        regular = wait_until(lambda: one_tab(devtools, "about:blank"), "There was no regular browser window.")
        identity = verify_browser_process(browser, app, binary, bundle, data, args)
        with page_session(devtools, regular[0]) as session:
            devtools.call("Page.navigate", session=session, url=ordinary[0])
        cookies(devtools, regular[0], ordinary[0], "", add="routine=one")
        expected.append(ORDINARY_ONE)
        wait_for_requests(ledger, expected)
        regular_two = native_route(root, home, app, bundle, profile, "normal", ordinary[1], devtools)
        cookies(devtools, regular_two[0], ordinary[1], "", add="routine=two")
        expected.append(ORDINARY_TWO)
        wait_for_requests(ledger, expected)
        baseline = {
            regular[0]: (ordinary[0], regular[1], regular[2]),
            regular_two[0]: (ordinary[1], regular_two[1], regular_two[2]),
        }
        if regular[1] == regular_two[1] or tab_snapshot(devtools) != baseline:
            raise RuntimeError("Expected one normal test tab in each profile window.")

        live = dict(baseline)
        private_tabs = []
        for index, url in enumerate(private):
            tab, window, context = native_route(
                root, home, app, bundle, profile, "private", url, devtools, saved_rule=index == 1,
            )
            if (tab in live or context is None or context in (regular[2], regular_two[2])
                    or window in (regular[1], regular_two[1])):
                raise RuntimeError("The named Private input did not enter a private window.")
            live[tab] = (url, window, context)
            private_tabs.append((tab, window, context))
            if tab_snapshot(devtools) != live:
                raise RuntimeError("The browser added an extra tab or changed a previously verified tab.")
            cookies(devtools, tab, url, "private=fixture" if index == 1 else "",
                    add="private=fixture" if index == 0 else None)
            expected.append(PRIVATE[index])
            wait_for_requests(ledger, expected)
            if verify_browser_process(browser, app, binary, bundle, data, args) != identity:
                raise RuntimeError("The signed browser process changed during native delivery.")
            print(f"{browser_name} {version} {url}, window {window}", flush=True)
            if index == 1:
                if context != private_tabs[0][2]:
                    raise RuntimeError("The warm input entered a different Private session.")
                version_profile(devtools, tab, profile)
                for open_tab, _, _ in private_tabs:
                    devtools.call("Target.closeTarget", targetId=open_tab)
                closed_tabs = {tab_id for tab_id, _, _ in private_tabs}
                wait_until(lambda: closed_tabs.isdisjoint(devtools.pages()), "The two Private tabs did not close.")
                if tab_snapshot(devtools) != baseline:
                    raise RuntimeError("The ordinary windows changed when the Private window closed.")
                live = dict(baseline)
            elif index == 2:
                if context == private_tabs[0][2]:
                    raise RuntimeError("The reopened input kept the closed Private session.")
                version_profile(devtools, tab, profile)
        cookies(devtools, regular[0], ordinary[0], "routine=one")
        cookies(devtools, regular_two[0], ordinary[1], "routine=two")
        version_profile(devtools, regular_two[0], profile)
        devtools.call("Browser.close")
        if browser.wait(timeout=10) != 0:
            raise RuntimeError("The verified browser did not shut down normally.")

    verify_requests(ledger, expected)
    urls = ordinary + private
    for name, visits in {"Default": [0] * 5, PROFILE_ID: [1, 0, 0, 0, 0], NAMED_ID: [0, 1, 0, 0, 0]}.items():
        if history_counts(data / name, urls) != visits:
            raise RuntimeError(f"Unexpected saved visit counts in {name}.")
    print("Two ordinary visit controls, three exact Private requests, isolated cookies and zero saved Private visits.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("browser", choices=BROWSERS)
    args = parser.parse_args()
    validate_root(args.root)

    def terminate(signum, _frame):
        raise SystemExit(128 + signum)

    os.umask(0o077)
    for signum in (signal.SIGINT, signal.SIGTERM):
        signal.signal(signum, terminate)
    run(args.root, args.browser)


if __name__ == "__main__":
    main()
