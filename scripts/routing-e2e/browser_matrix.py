#!/usr/bin/env python3
"""Verify native Chromium and Firefox profile, window, and private routing receipts."""

import argparse
import configparser
from contextlib import ExitStack, closing, contextmanager
import fcntl
from http.server import BaseHTTPRequestHandler, HTTPServer, ThreadingHTTPServer
import json
import os
from pathlib import Path, PurePosixPath
import plistlib
import selectors
import signal
import sqlite3
import stat
import struct
import subprocess
from threading import Lock, Thread
import time
from urllib.parse import quote, urlsplit

from browser_fixture import (
    BUNDLE_ID as FIREFOX_BUNDLE_ID,
    DEFAULT_PROFILE_ROOT as FIREFOX_DEFAULT_PROFILE_ROOT,
    EXECUTABLE as FIREFOX_EXECUTABLE,
    FIREFOX,
    PROFILE_NAME as FIREFOX_PROFILE_NAME,
    RELATIVE_ROOT as FIREFOX_RELATIVE_ROOT,
    firefox_processes,
    validate as validate_firefox_root,
    verify_browser_home,
    verify_receiver_host,
)
from darwin_process import (
    _ProcessDisappeared,
    _darwin_process_identity,
    _terminate_exact_browser_process,
    _validate_running_browser_code,
    process_invocation,
)
from fixture import (
    APP,
    APP_ID,
    fixture_processes,
    launch_environment,
    localized_app,
    receipts_wait,
    stop_fixture_group,
    validate_root,
    verify_running_fixture,
)


CHROMIUM_BROWSERS = {
    "chrome": ("Google Chrome", "com.google.Chrome", "EQHXZ8M8AV"),
    "brave": ("Brave Browser", "com.brave.Browser", "KL8N8XSYF4"),
}
CHROMIUM_PROFILE_NAME = "PickVia E2E"
CHROMIUM_PROFILE_ID = "Profile 1"
CHROMIUM_STANDARD = "/standard/guide%2Fsample?value=one%2Btwo&tag=x&tag=y"
CHROMIUM_NEW_WINDOW = "/new-window/guide%2Fsample?value=three%20four&tag=x&tag=y"
CHROMIUM_PRIVATE = [
    f"/private-{stage}/guide%2Fsample?tag=one%2Btwo&tag=x&tag=y"
    for stage in ("first", "warm", "reopened")
]

CASES = {
    "private-cold": ("one", False),
    "private-warm": ("two", True),
    "normal": ("three", False),
    "private-reopen": ("four", False),
    "normal-cold": ("five", False),
    "normal-warm": ("six", True),
    "normal-reopen": ("seven", True),
}
PRIVATE_SEQUENCE = ("private-cold", "private-warm", "normal", "private-reopen")
NORMAL_SEQUENCE = ("normal-cold", "normal-warm", "normal-reopen")
PRIVATE_COOKIE = "pickvia_private_fixture=present"
NORMAL_COOKIE = "pickvia_normal_fixture=present"
# macOS struct flock: off_t start/length, pid_t owner, short type/whence.
DARWIN_FLOCK = struct.Struct("@qqihh")


def wait_until(read, error):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        if result := read():
            return result
        time.sleep(0.05)
    raise RuntimeError(error)


def open_fifo(stack, path):
    descriptor = os.open(path, os.O_RDWR | os.O_NONBLOCK | os.O_CLOEXEC | os.O_NOFOLLOW)
    stack.callback(os.close, descriptor)
    info = os.fstat(descriptor)
    if not stat.S_ISFIFO(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("Expected a private fixture FIFO.")
    return descriptor


def read_records(descriptor, buffer):
    while True:
        try:
            chunk = os.read(descriptor, 2048)
        except BlockingIOError:
            break
        if not chunk:
            break
        buffer.extend(chunk)
        if len(buffer) > 4096:
            raise RuntimeError("Fixture records exceeded the protocol limit.")
    lines = bytes(buffer).split(b"\n")
    return [json.loads(line) for line in lines[:-1]]


def read_complete(buffer):
    if not buffer.endswith(b"\n"):
        raise RuntimeError("An authenticated record was incomplete.")
    return [json.loads(line) for line in buffer.splitlines()]


def verified_chromium_browser(browser):
    name, bundle, team = CHROMIUM_BROWSERS[browser]
    app = Path("/Applications") / (name + ".app")
    requirement = f'anchor apple generic and identifier "{bundle}" and certificate leaf[subject.OU] = {team}'
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "-R=" + requirement, app], check=True)
    version = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    return app, app / "Contents/MacOS" / name, bundle, version


def require_unmanaged_chromium_root(bundle):
    subprocess.run(["/usr/bin/swift", "-e", """
import Foundation
import CoreFoundation
let domain = CommandLine.arguments[1] as CFString
if !CFPreferencesAppSynchronize(domain) || CFPreferencesAppValueIsForced("UserDataDir" as CFString, domain) {
  exit(1)
}
""", bundle], check=True, timeout=20)


def seed_chromium_fixture(root, bundle):
    home = root / "home"
    home.mkdir(mode=0o700)
    for directory in ("Downloads", "Documents", "Library"):
        (home / directory).mkdir(mode=0o700)
    data = root / "chromium"
    data.mkdir(mode=0o700)
    profile = data / CHROMIUM_PROFILE_ID
    profile.mkdir(mode=0o700)
    (data / "Default").mkdir(mode=0o700)
    with (data / "Local State").open("x") as output:
        json.dump(
            {"profile": {"info_cache": {CHROMIUM_PROFILE_ID: {"name": CHROMIUM_PROFILE_NAME}},
                         "last_used": CHROMIUM_PROFILE_ID}},
            output,
        )
    with (profile / "Preferences").open("x") as output:
        json.dump(
            {"profile": {"name": CHROMIUM_PROFILE_NAME}, "browser": {"check_default_browser": False}},
            output,
        )
    with os.fdopen(os.open(root / "profile-grant.json", os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as output:
        json.dump(
            {"schemaVersion": 1, "bundleIdentifier": bundle, "strategy": "chromium", "relativeRoot": data.name},
            output,
        )
    with (root / "routing-policies.json").open("x") as output:
        json.dump(
            {"web": {"usualAction": {"open": {"_0": f"{bundle}|{CHROMIUM_PROFILE_ID}|normal"}}, "rules": []},
             "mail": {"usualAction": {"ask": {}}, "rules": []}},
            output,
        )
    return home, data, profile


def write_chromium_config(root, bundle, name, profile, *, new_window, mode="normal"):
    options = {
        "mode": mode,
        "profileIdentifier": profile.name,
        "profileIdentity": profile.name,
        "profileDisplayName": CHROMIUM_PROFILE_NAME,
    }
    if new_window:
        options["opensInNewWindow"] = True
    config = {
        "schemaVersion": 3,
        "applications": [{"id": bundle, "bundleIdentifier": bundle, "displayName": name,
                          "capabilities": [{"kind": "browser", "family": "chromium", "isAvailable": True}]}],
        "targets": [{"id": f"{bundle}|{profile.name}|{mode}", "applicationID": bundle,
                     "label": CHROMIUM_PROFILE_NAME, "isEnabled": True, "sortOrder": 0,
                     "origin": "detected", "availability": "available",
                     "capability": {"kind": "browser", "browserOptions": options}}],
    }
    stage = root / "chromium-matrix-config.json"
    with stage.open("x") as output:
        json.dump(config, output)
    stage.replace(root / "PickViaConfig.json")


@contextmanager
def chromium_receiver(root):
    receipts = root / "chromium-requests.jsonl"

    class Handler(BaseHTTPRequestHandler):
        timeout = 5

        def do_CONNECT(self):
            self.send_error(403)

        def do_GET(self):
            if not self.path.startswith("/") or self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}":
                self.send_error(403)
                return
            if self.path == "/favicon.ico":
                self.send_response(204)
                self.end_headers()
                return
            with receipts.open("a", encoding="utf-8") as output:
                output.write(json.dumps(self.path) + "\n")
            page = b'<!doctype html><meta charset="utf-8"><title>PickVia browser fixture</title>'
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)

        def log_message(self, *_):
            pass

    with receipts.open("x"), HTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever)
        thread.start()
        try:
            yield f"http://127.0.0.1:{server.server_port}", receipts
        finally:
            server.shutdown()
            thread.join()


class DevTools:
    def __init__(self, browser, selector):
        self.browser = browser
        self.selector = selector
        self.selector.register(browser.stdout, selectors.EVENT_READ)
        self.buffer = bytearray()
        self.identifier = 0

    def call(self, method, *, session=None, **params):
        self.identifier += 1
        request = {"id": self.identifier, "method": method, "params": params}
        if session is not None:
            request["sessionId"] = session
        self.browser.stdin.write(json.dumps(request).encode() + b"\0")
        self.browser.stdin.flush()
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            frame, delimiter, remainder = self.buffer.partition(b"\0")
            if delimiter:
                self.buffer[:] = remainder
                reply = json.loads(frame)
                if reply.get("id") == self.identifier:
                    if "error" in reply:
                        raise RuntimeError(f"DevTools failed to run {method}: {reply['error']}")
                    return reply["result"]
                continue
            if self.selector.select(max(0, deadline - time.monotonic())):
                chunk = os.read(self.browser.stdout.fileno(), 65536)
                if not chunk:
                    break
                self.buffer.extend(chunk)
        raise RuntimeError(f"No DevTools response for {method}.")

    def pages(self):
        return {
            target["targetId"]: (target["url"], target.get("browserContextId"))
            for target in self.call("Target.getTargets")["targetInfos"]
            if target["type"] == "page"
        }

    def window(self, target):
        return self.call("Browser.getWindowForTarget", targetId=target)["windowId"]


def one_tab(devtools, url):
    tabs = [(target, context) for target, (address, context) in devtools.pages().items() if address == url]
    if not tabs:
        return None
    (target, context), = tabs
    return target, devtools.window(target), context


def tab_snapshot(devtools):
    return {tab: (url, devtools.window(tab), context) for tab, (url, context) in devtools.pages().items()}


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


def check_cookies(devtools, tab, url, expected, *, add=None):
    with page_session(devtools, tab) as session:
        condition = f"location.href === {json.dumps(url)} && document.readyState === 'complete'"
        wait_until(lambda: evaluate(devtools, session, condition), "The browser did not finish the exact loopback page.")
        if evaluate(devtools, session, "document.cookie") != expected:
            raise RuntimeError("The controlled cookie was absent or crossed profile contexts.")
        if add:
            value = add + "; Max-Age=600; Path=/; SameSite=Lax"
            if evaluate(devtools, session, f"document.cookie = {json.dumps(value)}; document.cookie") != add:
                raise RuntimeError("The browser did not read back its synthetic cookie.")


def verify_version_profile(devtools, tab, profile):
    with page_session(devtools, tab) as session:
        devtools.call("Page.navigate", session=session, url="chrome://version/")
        expression = "document.getElementById('profile_path')?.textContent.trim()"
        path = wait_until(lambda: evaluate(devtools, session, expression), "The local version page did not show its profile.")
        if path != str(profile):
            raise RuntimeError("The browser used a profile other than the requested physical directory.")


@contextmanager
def running_chromium_browser(root, home, data, binary, origin):
    command = [
        "/bin/zsh", "-f", "-c", 'exec 3<&0 4>&1 0</dev/null 1>&2; exec "$@"', "pickvia-devtools",
        str(binary), f"--user-data-dir={data}", f"--profile-directory={CHROMIUM_PROFILE_ID}", "--remote-debugging-pipe",
        "--no-first-run", "--disable-sync", "--disable-background-networking", "--disable-component-update",
        "--no-default-browser-check", "--disable-extensions", "--use-mock-keychain",
        f"--proxy-server={origin}", "--proxy-bypass-list=127.0.0.1", "about:blank",
    ]
    environment = {
        "HOME": str(home),
        "CFFIXED_USER_HOME": str(home),
        "USER": os.environ["USER"],
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
    }
    with (root / "browser.log").open("xb") as log, subprocess.Popen(
        command, env=environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, start_new_session=True,
    ) as browser, selectors.DefaultSelector() as selector:
        try:
            yield browser, DevTools(browser, selector), command[5:]
        finally:
            stop_fixture_group(browser.pid)
            browser.wait(timeout=5)


@contextmanager
def retire_fixture_secondaries(app, home, data):
    # Forwarding subprocesses launched by PickVia run outside the warm browser's
    # process group, so retire only generations carrying this fixture's root.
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
                if not _terminate_exact_browser_process(identity, deadline):
                    raise RuntimeError("A signed process from this disposable profile did not stop.")
            stable_sweeps = 0 if found else stable_sweeps + 1
            time.sleep(0.10)


def pickvia_chromium_environment(root, home, bundle, *, mode="normal"):
    environment = launch_environment(root, policy_fixtures=False)
    environment.update(
        PICKVIA_E2E_BUNDLE_ID=bundle,
        PICKVIA_E2E_TARGET_ID=f"{bundle}|{CHROMIUM_PROFILE_ID}|{mode}",
        PICKVIA_E2E_MODE=mode,
        CFFIXED_USER_HOME=str(home),
        HOME=str(home),
    )
    return environment


def pickvia_session(config, executable):
    matches = []
    for pid in fixture_processes():
        try:
            identity = _darwin_process_identity(pid)
            if identity.executable != executable:
                continue
            _, observed = process_invocation(pid)
            if (all(observed.get(key) == value for key, value in config.items())
                    and _darwin_process_identity(pid).generation_key == identity.generation_key):
                matches.append(identity)
        except (_ProcessDisappeared, OSError):
            continue
    if matches:
        match, = matches
        return match
    return None


@contextmanager
def running_pickvia(root, app, config, language):
    executable = app / "Contents/MacOS/PickVia"
    command = ["/usr/bin/open", "-g", "-n", "-a", str(app), "--stderr", str(root / "pickvia.log")]
    for key, value in config.items():
        command.extend(["--env", f"{key}={value}"])
    if language is not None:
        command.extend(["--args", "-appLanguage", language])
    identity = None
    try:
        subprocess.run(command, check=True, timeout=8)
        identity = wait_until(lambda: pickvia_session(config, executable), "The isolated PickVia app did not start.")
        yield identity
    finally:
        if identity is None:
            identity = pickvia_session(config, executable)
        if identity is not None and not _terminate_exact_browser_process(identity, time.monotonic() + 8):
            raise RuntimeError("The isolated PickVia app did not quit.")


def verify_chromium_process(browser, binary, data, expected):
    identity = _darwin_process_identity(browser.pid)
    if identity.executable != binary:
        raise RuntimeError(f"The browser executable {identity.executable} differs from {binary}.")
    arguments, _ = process_invocation(browser.pid)
    if arguments != expected or not os.readlink(data / "SingletonLock").endswith(f"-{browser.pid}"):
        raise RuntimeError("The browser arguments or local singleton do not identify the disposable profile.")
    return identity.generation_key


def read_chromium_requests(log):
    return [json.loads(line) for line in log.read_text().splitlines()]


def verify_chromium_requests(log, expected):
    actual = read_chromium_requests(log)
    if actual != expected:
        raise RuntimeError(f"Expected exact ordered loopback requests {expected}, got {actual}.")


def wait_for_chromium_requests(log, expected):
    def complete():
        actual = read_chromium_requests(log)
        if actual != expected[:len(actual)]:
            raise RuntimeError(f"Expected exact ordered loopback requests {expected}, got {actual}.")
        return actual == expected

    wait_until(complete, f"The browser did not finish the expected loopback requests {expected}.")


def chromium_history_counts(profile, urls):
    path = profile / "History"
    if not path.exists():
        return [0] * len(urls)
    if not path.is_file() or path.resolve(strict=True) != path:
        raise RuntimeError("Expected a physical Chromium History file inside the fixture.")
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as connection:
        query = "SELECT count(*) FROM visits JOIN urls ON visits.url = urls.id WHERE urls.url = ?"
        return [connection.execute(query, (address,)).fetchone()[0] for address in urls]


def native_chromium_private_route(root, home, pickvia, app, bundle, profile, url, devtools, *,
                                  saved_rule, language):
    target_id = f"{bundle}|{profile.name}|private"
    write_chromium_config(root, bundle, app.stem, profile, new_window=False, mode="private")
    env = pickvia_chromium_environment(root, home, bundle, mode="private")
    env["PICKVIA_E2E_MANUAL_UI"] = "1" if saved_rule else "0"
    if saved_rule:
        ask = {"usualAction": {"ask": {}}, "rules": []}
        rule = {
            "id": "211BA723-AEFD-4FB3-82DF-40D05D982B7B",
            "name": "Named private loopback",
            "isEnabled": True,
            "conditions": [{"host": {"_0": "127.0.0.1", "includeSubdomains": False}},
                           {"path": {"_0": urlsplit(url).path}}],
            "action": {"open": {"_0": target_id}},
        }
        (root / "routing-policies.json").write_text(json.dumps({"web": {**ask, "rules": [rule]}, "mail": ask}))
    status_buffer, provenance_buffer = bytearray(), bytearray()
    with ExitStack() as stack:
        status = open_fifo(stack, root / "status.fifo")
        provenance = open_fifo(stack, root / "provenance.fifo")
        picker = stack.enter_context(running_pickvia(root, pickvia, env, language))
        if (fixture_processes() != [picker.pid]
                or _darwin_process_identity(picker.pid).generation_key != picker.generation_key):
            raise RuntimeError("PickVia's isolated process changed before native delivery.")
        subprocess.run(["/usr/bin/open", "-g", "-a", str(pickvia), url], check=True, timeout=8)
        wait_until(lambda: read_records(provenance, provenance_buffer), "The browser launch record was missing.")
        tab = wait_until(lambda: one_tab(devtools, url), "The exact named private tab never opened.")
        read_records(status, status_buffer)
        read_records(provenance, provenance_buffer)
    session = env["PICKVIA_E2E_SESSION_NONCE"]
    if saved_rule:
        if status_buffer:
            raise RuntimeError("Direct rule routing unexpectedly produced an automated chooser status.")
    elif read_complete(status_buffer) != [{"session": session, "outcome": "selected"}]:
        raise RuntimeError("The authenticated status differed from one selection.")
    record, = read_complete(provenance_buffer)
    expected = {
        "session": session,
        "request": env["PICKVIA_E2E_REQUEST_NONCE"],
        "target": target_id,
        "bundleIdentifier": bundle,
        "mode": "private",
        "mechanism": "process",
        "outcome": "launch-observed",
    }
    pid = record.pop("processIdentifier", None)
    if record != expected or type(pid) is not int or pid <= 0:
        raise RuntimeError("The authenticated launch did not match the named destination.")
    return tab


def run_chromium(root, browser_name, *, mode, language):
    if fixture_processes():
        raise RuntimeError("Quit other isolated PickVia instances before running this check.")
    pickvia = APP if language is None else localized_app(root)
    info = plistlib.loads((pickvia / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != APP_ID or info.get("PickViaE2EAutomation") is not True:
        raise RuntimeError("Build the dedicated PickVia E2E app first.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", pickvia], check=True)
    if language is not None and language not in info["CFBundleLocalizations"]:
        raise ValueError("Expected a locale present in the embedded PickVia bundle.")
    app, binary, bundle, version = verified_chromium_browser(browser_name)
    require_unmanaged_chromium_root(bundle)
    home, data, profile = seed_chromium_fixture(root, bundle)
    receipts_wait(root, [])
    expected_requests = []
    normal_urls = []
    private_urls = []
    with (
        retire_fixture_secondaries(app, home, data),
        chromium_receiver(root) as (origin, log),
        running_chromium_browser(root, home, data, binary, origin) as (browser, devtools, expected_args),
    ):
        first_tab, first_window, context = wait_until(
            lambda: one_tab(devtools, "about:blank"), "No initial browser window.",
        )
        tabs = {first_tab: ("about:blank", first_window, context)}
        if tab_snapshot(devtools) != tabs:
            raise RuntimeError("Expected a single initial browser tab and window.")
        identity = verify_chromium_process(browser, binary, data, expected_args)
        control_tab = first_tab
        control_url = None

        if mode in ("all", "normal"):
            for new_window, request, fragment_text in (
                (False, CHROMIUM_STANDARD, "#same-window%23exact"),
                (True, CHROMIUM_NEW_WINDOW, "#new-window%23exact"),
            ):
                write_chromium_config(root, bundle, app.stem, profile, new_window=new_window)
                address = origin + request + fragment_text
                with running_pickvia(root, pickvia, pickvia_chromium_environment(root, home, bundle), language) as picker:
                    if tab_snapshot(devtools) != tabs:
                        raise RuntimeError("The browser's established tabs or windows changed before dispatch.")
                    if (fixture_processes() != [picker.pid]
                            or _darwin_process_identity(picker.pid).generation_key != picker.generation_key):
                        raise RuntimeError("The isolated PickVia receiver changed before the native open.")
                    subprocess.run(["/usr/bin/open", "-g", "-a", str(pickvia), address], check=True, timeout=8)
                    tab, window, route_context = wait_until(
                        lambda: one_tab(devtools, address), f"Browser did not open {address}.",
                    )
                    window_matches = window != first_window if new_window else window == first_window
                    if not window_matches or tab in tabs or route_context != context:
                        raise RuntimeError(f"Unexpected tab, window or context for opensInNewWindow={new_window}.")
                    tabs[tab] = (address, window, context)
                    if tab_snapshot(devtools) != tabs:
                        raise RuntimeError("The native open did not add exactly one tab or changed an existing tab.")
                    expected_requests.append(request)
                    wait_for_chromium_requests(log, expected_requests)
                    normal_urls.append(address)
                    if not new_window and mode == "all":
                        control_tab = tab
                        control_url = address
                        check_cookies(devtools, control_tab, control_url, "", add="routine=one")
                    print(f"{app.stem} {version}: window {window}, tab {tab}, exact input {address}", flush=True)
        else:
            control_url = origin + CHROMIUM_STANDARD + "#ordinary%23exact"
            with page_session(devtools, control_tab) as session:
                devtools.call("Page.navigate", session=session, url=control_url)
            check_cookies(devtools, control_tab, control_url, "", add="routine=one")
            expected_requests.append(CHROMIUM_STANDARD)
            wait_for_chromium_requests(log, expected_requests)
            normal_urls.append(control_url)
            tabs[control_tab] = (control_url, first_window, context)

        if mode in ("all", "private"):
            baseline = dict(tabs)
            baseline_windows = {window for _, window, _ in baseline.values()}
            live = dict(baseline)
            private_tabs = []
            private_targets = [origin + request + "#private%23exact" for request in CHROMIUM_PRIVATE]
            for index, address in enumerate(private_targets):
                tab, window, private_context = native_chromium_private_route(
                    root, home, pickvia, app, bundle, profile, address, devtools,
                    saved_rule=index == 1, language=language,
                )
                if (tab in live or private_context is None or private_context == context
                        or window in baseline_windows):
                    raise RuntimeError("The named Private input did not enter an isolated private window.")
                live[tab] = (address, window, private_context)
                private_tabs.append((tab, window, private_context))
                if tab_snapshot(devtools) != live:
                    raise RuntimeError("The browser added an extra tab or changed a previously verified tab.")
                check_cookies(
                    devtools, tab, address,
                    "private=fixture" if index == 1 else "",
                    add="private=fixture" if index == 0 else None,
                )
                expected_requests.append(CHROMIUM_PRIVATE[index])
                wait_for_chromium_requests(log, expected_requests)
                private_urls.append(address)
                if verify_chromium_process(browser, binary, data, expected_args) != identity:
                    raise RuntimeError("The signed browser process changed during native delivery.")
                print(f"{app.stem} {version} private: window {window}, tab {tab}, exact input {address}", flush=True)
                if index == 1:
                    if private_context != private_tabs[0][2]:
                        raise RuntimeError("The warm input entered a different Private session.")
                    verify_version_profile(devtools, tab, profile)
                    for open_tab, _, _ in private_tabs:
                        devtools.call("Target.closeTarget", targetId=open_tab)
                    closed_tabs = {tab_id for tab_id, _, _ in private_tabs}
                    wait_until(lambda: closed_tabs.isdisjoint(devtools.pages()), "The Private tabs did not close.")
                    if tab_snapshot(devtools) != baseline:
                        raise RuntimeError("The ordinary windows changed when the Private window closed.")
                    live = dict(baseline)
                elif index == 2:
                    if private_context == private_tabs[0][2]:
                        raise RuntimeError("The reopened input kept the closed Private session.")
                    verify_version_profile(devtools, tab, profile)
            check_cookies(devtools, control_tab, control_url, "routine=one")

        if verify_chromium_process(browser, binary, data, expected_args) != identity:
            raise RuntimeError("The browser process generation changed during the routing checks.")
        devtools.call("Browser.close")
        if browser.wait(timeout=10) != 0:
            raise RuntimeError("The browser reported an unsuccessful graceful shutdown.")

    verify_chromium_requests(log, expected_requests)
    all_urls = normal_urls + private_urls
    expected_profile_visits = [1] * len(normal_urls) + [0] * len(private_urls)
    if (chromium_history_counts(profile, all_urls) != expected_profile_visits
            or chromium_history_counts(data / "Default", all_urls) != [0] * len(all_urls)):
        raise RuntimeError("Unexpected saved visit counts in the disposable Chromium profiles.")
    if language is not None:
        print(f"Embedded localization bundle and explicit app locale: {language}")
    receipts_wait(root, [])
    checks = "profile, window, and History receipts" if mode == "normal" else "profile, window, cookie, and History receipts"
    print(f"{app.stem} {version} ({mode}): verified exact {checks}.")


def page_case(case):
    return "private-cold" if case == "private-reopen" else case


def cookie_for(case):
    return ("normalCookie", NORMAL_COOKIE) if case in NORMAL_SEQUENCE else ("privateCookie", PRIVATE_COOKIE)


def target(case, *, browser_level=False):
    word, _ = CASES[case]
    escaped_path = "/guide%2Fsample" if browser_level else ""
    return f"/{page_case(case)}{escaped_path}?value={word}%2Btest&tag=x&tag=y"


def fragment(case):
    return f"#{case}%23exact"


def beacon(case):
    return f"/fragment?case={page_case(case)}&hash={quote(fragment(case), safe='')}"


def url(root, case, *, browser_level=False):
    port = int((root / "private-port").read_text())
    if not 1024 <= port <= 65535:
        raise ValueError("Expected a loopback fixture port.")
    return f"http://127.0.0.1:{port}{target(case, browser_level=browser_level)}{fragment(case)}"


def serve(root, sequence, *, browser_level=False):
    logs = root / "private-receipts.jsonl"
    with logs.open("x", encoding="utf-8"):
        pass
    receipt_lock = Lock()
    page_cases = {target(case, browser_level=browser_level): page_case(case) for case in sequence}
    fixture_paths = set(page_cases.values())
    first_page = page_case(sequence[0])

    class Handler(BaseHTTPRequestHandler):
        timeout = 5

        def do_GET(self):
            path = self.path.partition("?")[0]
            case = page_cases.get(self.path)
            if path != "/fragment" and path.removeprefix("/").partition("/")[0] not in fixture_paths:
                self.send_error(404)
                return
            record = {"request": self.path}
            if case is not None:
                request_cookies = self.headers.get("Cookie", "").split("; ")
                cookie_key, cookie = cookie_for(case)
                record[cookie_key] = cookie in request_cookies
            with receipt_lock, logs.open("a", encoding="utf-8") as stream:
                stream.write(json.dumps(record) + "\n")
            if path == "/fragment":
                self.send_response(204)
                self.end_headers()
                return
            if case is None:
                self.send_error(404)
                return
            title = f"PickVia Firefox {case}"
            page = (
                f'<!doctype html><meta charset="utf-8"><title>{title}</title><h1>{title}</h1>'
                f"<script>fetch('/fragment?case={case}&hash='+encodeURIComponent(location.hash))</script>"
            ).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            if case == first_page:
                _, cookie = cookie_for(case)
                self.send_header("Set-Cookie", f"{cookie}; Path=/; Max-Age=3600; SameSite=Lax")
            self.send_header("Content-Length", str(len(page)))
            self.end_headers()
            self.wfile.write(page)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        with (root / "private-port").open("x", encoding="utf-8") as stream:
            stream.write(str(server.server_port))
        print(f"Loopback server on port {server.server_port}.", flush=True)
        server.serve_forever()


def check_receipts(root, cases, *, browser_level=False):
    expected = []
    for case in cases:
        cookie_key, _ = cookie_for(case)
        expected.extend([
            {"request": target(case, browser_level=browser_level), cookie_key: CASES[case][1]},
            {"request": beacon(case)},
        ])
    receipts = [json.loads(row) for row in (root / "private-receipts.jsonl").read_text().splitlines()]
    if receipts != expected:
        raise RuntimeError(f"The ordered loopback receipts differ. Observed {receipts}.")


def default_profile(root):
    verify_browser_home(root)
    firefox_root = root / FIREFOX_DEFAULT_PROFILE_ROOT
    registry = firefox_root / "profiles.ini"
    if not registry.is_file() or registry.resolve(strict=True) != registry:
        raise RuntimeError("Expected a physical Firefox registry inside the disposable home.")
    profiles = configparser.ConfigParser(interpolation=None)
    with registry.open(encoding="utf-8") as stream:
        profiles.read_file(stream)
    if (profiles.defaults() or not profiles.has_section("General")
            or profiles["General"].get("Version") != "2"
            or profiles["General"].get("StartWithLastProfile") != "1"):
        raise RuntimeError("Expected a current Firefox registry that starts with its saved profile.")
    installs = [section for section in profiles.sections() if section.startswith("Install")]
    if len(installs) != 1 or profiles[installs[0]].get("Locked") != "1":
        raise RuntimeError("Expected one dedicated Firefox installation profile in the disposable home.")
    relative = PurePosixPath(profiles[installs[0]].get("Default", ""))
    if relative.parts[:1] != ("Profiles",) or len(relative.parts) != 2 or relative.name == "..":
        raise RuntimeError("Expected a relative entry inside the disposable Firefox Profiles directory.")
    matching = [
        entry for entry in profiles.values()
        if entry.name.startswith("Profile") and entry.get("IsRelative") == "1"
        and entry.get("Path") == relative.as_posix()
    ]
    profile = firefox_root / relative
    if len(matching) != 1 or not profile.is_dir() or profile.resolve(strict=True) != profile:
        raise RuntimeError("Expected one physical installation profile in the disposable home.")
    return profile


def verified_profile_identity(profile, browser):
    directory_flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    lock_flags = os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW
    directory = os.open(profile, directory_flags)
    try:
        identity = os.fstat(directory)
        lock = os.open(".parentlock", lock_flags, dir_fd=directory)
        try:
            metadata = os.fstat(lock)
            if (not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.getuid()
                    or metadata.st_nlink != 1 or metadata.st_mode & 0o022):
                raise RuntimeError("Expected a regular Firefox lock in the fixture profile.")
            query = DARWIN_FLOCK.pack(0, 0, 0, fcntl.F_WRLCK, os.SEEK_SET)
            owned = (0, 0, browser.pid, fcntl.F_WRLCK, os.SEEK_SET)

            def lock_owner():
                return DARWIN_FLOCK.unpack(fcntl.fcntl(lock, fcntl.F_GETLK, query))

            if (lock_owner() != owned or _darwin_process_identity(browser.pid) != browser
                    or lock_owner() != owned
                    or not os.path.samestat(identity, profile.lstat())
                    or not os.path.samestat(metadata, (profile / ".parentlock").lstat())):
                raise RuntimeError("The exact receiving Firefox generation must hold the installation profile lock.")
        finally:
            os.close(lock)
    finally:
        os.close(directory)
    if identity.st_uid != os.getuid():
        raise RuntimeError("The disposable Firefox profile has an unexpected owner.")
    return [str(profile), identity.st_dev, identity.st_ino]


def check_firefox_launcher(root, sequence, browser_level):
    if browser_level:
        mode = "normal" if sequence == NORMAL_SEQUENCE else "private"
        return verify_receiver_host(root, mode)
    return verify_running_fixture(root, policy_fixtures=False)


def check_firefox_browser(root, initial_case, *, browser_level=False):
    sequence = PRIVATE_SEQUENCE if initial_case.startswith("private-") else NORMAL_SEQUENCE
    check_firefox_launcher(root, sequence, browser_level)
    matches = firefox_processes()
    if len(matches) != 1:
        raise RuntimeError("Expected exactly one Firefox receiver.")
    browser, = matches
    window_argument = "-private-window" if initial_case.startswith("private-") else "-new-tab"
    initial = [str(FIREFOX_EXECUTABLE)]
    if not browser_level:
        initial.extend(["-profile", str(root / FIREFOX_RELATIVE_ROOT / FIREFOX_PROFILE_NAME)])
    initial.extend([window_argument, url(root, initial_case, browser_level=browser_level)])
    arguments, environment = process_invocation(browser.pid)
    # Launch Services starts the browser under launchd, outside PickVia's process tree.
    if browser.parent_pid != 1 or arguments != initial or environment.get("CFFIXED_USER_HOME") != str(root):
        raise RuntimeError("The receiving Firefox is outside the isolated profile run.")
    _validate_running_browser_code(browser.pid, FIREFOX, FIREFOX_EXECUTABLE, FIREFOX_BUNDLE_ID)
    receiver = [browser.pid, browser.start_seconds, browser.start_microseconds, str(browser.executable)]
    if browser_level:
        receiver.extend(verified_profile_identity(default_profile(root), browser))
    return receiver


def checked_firefox_receiver(root, case):
    return json.loads((root / f"private-verified-{case}").read_text())


def submit_firefox(root, sequence, case, *, browser_level=False):
    if case == sequence[-1]:
        check_firefox_history(root, sequence, browser_level=browser_level)
    else:
        prior = sequence[:sequence.index(case)]
        check_receipts(root, prior, browser_level=browser_level)
        if prior:
            if check_firefox_browser(root, sequence[0], browser_level=browser_level) != checked_firefox_receiver(root, prior[-1]):
                raise RuntimeError("The original Firefox receiver is no longer running.")
        else:
            check_firefox_launcher(root, sequence, browser_level)
            if firefox_processes():
                raise RuntimeError("Quit Firefox before the cold run.")
            if browser_level:
                verify_browser_home(root, fresh=True)
    with (root / f"private-sent-{case}").open("x", encoding="utf-8"):
        pass
    subprocess.run(["/usr/bin/open", "-a", str(APP), url(root, case, browser_level=browser_level)], check=True)


def check_firefox(root, sequence, case, *, browser_level=False):
    if not (root / f"private-sent-{case}").is_file():
        raise RuntimeError("Send the case through the isolated app before checking receipts.")
    check_receipts(root, sequence[:sequence.index(case) + 1], browser_level=browser_level)
    cold, reopened = sequence[0], sequence[-1]
    launch_case = reopened if case == reopened else cold
    receiver = check_firefox_browser(root, launch_case, browser_level=browser_level)
    if case == reopened:
        cold_receiver = checked_firefox_receiver(root, cold)
        if cold_receiver[:4] == receiver[:4]:
            raise RuntimeError("The reopen did not start a new Firefox process generation.")
        if cold_receiver[4:] != receiver[4:]:
            raise RuntimeError("The reopen did not use the same Firefox installation profile.")
    if case not in (cold, reopened) and checked_firefox_receiver(root, cold) != receiver:
        raise RuntimeError("The original Firefox receiver is no longer running.")
    with (root / f"private-verified-{case}").open("x", encoding="utf-8") as stream:
        json.dump(receiver, stream)
    print(f"Verified exact {case} delivery in Firefox PID {receiver[0]}.")


def check_firefox_history(root, sequence, *, reopened=False, browser_level=False):
    check_firefox_launcher(root, sequence, browser_level)
    if firefox_processes():
        raise RuntimeError("Quit the isolated Firefox receiver before checking saved history.")
    first_session = sequence[:-1]
    cases = sequence if reopened else first_session
    check_receipts(root, cases, browser_level=browser_level)
    receiver = checked_firefox_receiver(root, sequence[0])
    if any(checked_firefox_receiver(root, case) != receiver for case in first_session[1:]):
        raise RuntimeError("The live Firefox receiver checks did not agree.")
    if reopened:
        reopened_receiver = checked_firefox_receiver(root, sequence[-1])
        if reopened_receiver[:4] == receiver[:4] or reopened_receiver[4:] != receiver[4:]:
            raise RuntimeError("The reopen did not verify a new generation of the same Firefox profile.")
    profile = root / FIREFOX_RELATIVE_ROOT / FIREFOX_PROFILE_NAME
    if browser_level:
        profile = default_profile(root)
        identity = profile.stat()
        if receiver[4:] != [str(profile), identity.st_dev, identity.st_ino]:
            raise RuntimeError("The Firefox installation profile changed before History verification.")
    history = profile / "places.sqlite"
    if not history.is_file() or history.resolve(strict=True) != history:
        raise RuntimeError("Use the physical history database in the disposable profile.")
    with closing(sqlite3.connect(f"{history.as_uri()}?mode=ro", uri=True)) as store:
        for case in cases:
            page = url(root, case, browser_level=browser_level)
            count, = store.execute(
                "SELECT count(*) FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id "
                "WHERE p.url IN (?, ?)", (page, page.split("#", 1)[0]),
            ).fetchone()
            if count != (0 if case.startswith("private-") else 1):
                raise RuntimeError(f"Unexpected saved history count for {case}: {count}.")
    if sequence == NORMAL_SEQUENCE:
        print("Verified one saved visit for each normal URL.")
    else:
        print("Verified one normal history visit and zero private visits.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--family", choices=("chromium", "firefox"), required=True,
                        help="Browser family to verify.")
    parser.add_argument("root", type=Path,
                        help="Disposable fixture root (fixture.py prepare for chromium, browser_fixture.py prepare for firefox).")
    parser.add_argument("--browser", choices=tuple(CHROMIUM_BROWSERS),
                        help="Chromium browser to verify (default: chrome, --family chromium).")
    parser.add_argument("--mode", choices=("all", "normal", "private"),
                        help="Chromium verification mode (default: all, --family chromium).")
    parser.add_argument("--language",
                        help="Use a separately embedded E2E copy with this app locale (--family chromium).")
    parser.add_argument("--stage", choices=("serve", "send", "check", "history", "reopened-history"),
                        help="Firefox verification stage (--family firefox).")
    parser.add_argument("--case", choices=tuple(CASES),
                        help="Firefox case for send/check (--family firefox).")
    parser.add_argument("--normal-only", action="store_true",
                        help="Run the normal-only Firefox sequence (--family firefox).")
    parser.add_argument("--browser-level", action="store_true",
                        help="Verify browser-level Firefox installation profile without a grant (--family firefox).")
    args = parser.parse_args()

    if args.family == "chromium":
        if any((args.stage, args.case, args.normal_only, args.browser_level)):
            parser.error("--stage, --case, --normal-only, and --browser-level apply only to --family firefox.")
        validate_root(args.root)

        def on_termination(signum, _frame):
            raise SystemExit(128 + signum)

        mask = os.umask(0o077)
        previous = {sig: signal.signal(sig, on_termination) for sig in (signal.SIGINT, signal.SIGTERM)}
        try:
            run_chromium(
                args.root,
                args.browser or "chrome",
                mode=args.mode or "all",
                language=args.language,
            )
        finally:
            os.umask(mask)
            for sig, handler in previous.items():
                signal.signal(sig, handler)
        return

    if any((args.browser, args.mode, args.language)):
        parser.error("--browser, --mode, and --language apply only to --family chromium.")
    if args.stage is None:
        parser.error("--family firefox requires --stage.")
    validate_firefox_root(args.root)
    sequence = NORMAL_SEQUENCE if args.normal_only else PRIVATE_SEQUENCE
    if args.stage == "serve":
        serve(args.root, sequence, browser_level=args.browser_level)
    elif args.stage in ("history", "reopened-history"):
        check_firefox_history(
            args.root, sequence, reopened=args.stage == "reopened-history", browser_level=args.browser_level,
        )
    else:
        if args.case not in sequence:
            parser.error("Specify --case matching the selected Firefox sequence.")
        operation = submit_firefox if args.stage == "send" else check_firefox
        operation(args.root, sequence, args.case, browser_level=args.browser_level)


if __name__ == "__main__":
    main()
