#!/usr/bin/env python3
"""Compare standard and new-window routing in a signed, disposable Chromium session."""

import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import plistlib
import selectors
import signal
import sqlite3
import subprocess
from threading import Thread
import time

from fixture import fixture_processes, action
from fixture import receipts_wait, stop_fixture_group
from browser_fixture import (
    _ProcessDisappeared, _darwin_process_identity, _terminate_exact_browser_process,
    process_invocation,
)
from fixture import APP, APP_ID, launch_environment, validate_root
from fixture import localized_app
from source_app import wait_until


BROWSERS = {
    "chrome": ("Google Chrome", "com.google.Chrome", "EQHXZ8M8AV"),
    "brave": ("Brave Browser", "com.brave.Browser", "KL8N8XSYF4"),
}
PROFILE_NAME = "PickVia E2E"
PROFILE_ID = "Profile 1"
STANDARD = "/standard/guide%2Fsample?value=one%2Btwo&tag=x&tag=y"
NEW_WINDOW = "/new-window/guide%2Fsample?value=three%20four&tag=x&tag=y"


def verified_browser(browser):
    name, bundle, team = BROWSERS[browser]
    app = Path("/Applications") / (name + ".app")
    requirement = f'anchor apple generic and identifier "{bundle}" and certificate leaf[subject.OU] = {team}'
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "-R=" + requirement, app], check=True)
    version = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    return app, app / "Contents/MacOS" / name, bundle, version


def seed_fixture(root, bundle):
    home = root / "home"
    home.mkdir(mode=0o700)
    for directory in ("Downloads", "Documents", "Library"):
        (home / directory).mkdir(mode=0o700)
    data = root / "chromium"
    data.mkdir(mode=0o700)
    profile = data / PROFILE_ID
    profile.mkdir(mode=0o700)
    (data / "Default").mkdir(mode=0o700)
    with (data / "Local State").open("x") as output:
        json.dump({"profile": {"info_cache": {PROFILE_ID: {"name": PROFILE_NAME}}, "last_used": PROFILE_ID}}, output)
    with (profile / "Preferences").open("x") as output:
        json.dump({"profile": {"name": PROFILE_NAME}, "browser": {"check_default_browser": False}}, output)
    with os.fdopen(os.open(root / "profile-grant.json", os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600), "w") as output:
        json.dump({"schemaVersion": 1, "bundleIdentifier": bundle,
                   "strategy": "chromium", "relativeRoot": data.name}, output)
    with (root / "routing-policies.json").open("x") as output:
        json.dump({"web": {"usualAction": action(f"{bundle}|{PROFILE_ID}|normal"), "rules": []},
                   "mail": {"usualAction": {"ask": {}}, "rules": []}}, output)
    return home, data


def write_config(root, bundle, name, profile, *, new_window, mode="normal", profile_name=PROFILE_NAME, label=None):
    identity = profile.stat()
    device = identity.st_dev & ((1 << 64) - 1)
    digest = hashlib.sha256(f"{profile}\0{device}\0{identity.st_ino}".encode()).hexdigest()
    options = {"mode": mode, "profileIdentifier": profile.name, "profileIdentity": profile.name,
               "profileDisplayName": profile_name, "profileDirectoryBinding": f"chromium-profile-v1:{digest}"}
    if new_window:
        options["opensInNewWindow"] = True
    config = {
        "schemaVersion": 3,
        "applications": [{"id": bundle, "bundleIdentifier": bundle, "displayName": name,
                          "capabilities": [{"kind": "browser", "family": "chromium", "isAvailable": True}]}],
        "targets": [{"id": f"{bundle}|{profile.name}|{mode}", "applicationID": bundle, "label": label or profile_name,
                     "isEnabled": True, "sortOrder": 0, "origin": "detected", "availability": "available",
                     "capability": {"kind": "browser", "browserOptions": options}}],
    }
    stage = root / "chromium-window-config.json"
    with stage.open("x") as output:
        json.dump(config, output)
    stage.replace(root / "PickViaConfig.json")


@contextmanager
def receiver(root):
    receipts = root / "chromium-window-requests.jsonl"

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
            page = b'<!doctype html><meta charset="utf-8"><title>PickVia window fixture</title>'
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
        return {target["targetId"]: (target["url"], target.get("browserContextId"))
                for target in self.call("Target.getTargets")["targetInfos"]
                if target["type"] == "page"}

    def window(self, target):
        return self.call("Browser.getWindowForTarget", targetId=target)["windowId"]


def one_tab(devtools, url):
    tabs = [(target, context) for target, (address, context) in devtools.pages().items() if address == url]
    if not tabs:
        return None
    (target, context), = tabs
    return target, devtools.window(target), context


@contextmanager
def running_browser(root, home, data, binary, origin, *, stop_browser=None):
    command = [
        "/bin/zsh", "-f", "-c", 'exec 3<&0 4>&1 0</dev/null 1>&2; exec "$@"', "pickvia-devtools",
        str(binary), f"--user-data-dir={data}", f"--profile-directory={PROFILE_ID}", "--remote-debugging-pipe",
        "--no-first-run", "--disable-sync", "--disable-background-networking", "--disable-component-update",
        "--no-default-browser-check", "--disable-extensions", "--use-mock-keychain",
        f"--proxy-server={origin}", "--proxy-bypass-list=127.0.0.1", "about:blank",
    ]
    environment = {"HOME": str(home), "CFFIXED_USER_HOME": str(home), "USER": os.environ["USER"],
                   "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}
    with (root / "browser.log").open("xb") as log, subprocess.Popen(
        command, env=environment, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, start_new_session=True,
    ) as browser, selectors.DefaultSelector() as selector:
        try:
            yield browser, DevTools(browser, selector), command[5:]
        finally:
            if stop_browser is None:
                stop_fixture_group(browser.pid)
            else:
                stop_browser(browser)
            browser.wait(timeout=5)


def pickvia_environment(root, home, bundle):
    environment = launch_environment(root, policy_fixtures=False)
    environment.update(PICKVIA_E2E_BUNDLE_ID=bundle, PICKVIA_E2E_TARGET_ID=f"{bundle}|{PROFILE_ID}|normal",
                       CFFIXED_USER_HOME=str(home), HOME=str(home))
    return environment


@contextmanager
def running_pickvia(root, app, config, language=None):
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
        if identity is not None and not _terminate_exact_browser_process(
            identity, executable, time.monotonic() + 8,
        ):
            raise RuntimeError("The isolated PickVia app did not quit.")


def pickvia_session(config, executable):
    matches = []
    for pid in fixture_processes():
        try:
            identity = _darwin_process_identity(pid)
            if identity.executable != executable:
                continue
            _, observed = process_invocation(pid)
            if all(observed.get(key) == value for key, value in config.items()) and _darwin_process_identity(pid).generation_key == identity.generation_key:
                matches.append(identity)
        except (_ProcessDisappeared, OSError):
            continue
    if matches:
        match, = matches
        return match


def verify_browser_process(browser, app, binary, bundle, data, expected):
    identity = _darwin_process_identity(browser.pid)
    if identity.executable != binary:
        raise RuntimeError(f"The browser executable {identity.executable} differs from {binary}.")
    arguments, _ = process_invocation(browser.pid)
    if arguments != expected or not os.readlink(data / "SingletonLock").endswith(f"-{browser.pid}"):
        raise RuntimeError("The browser arguments or local singleton do not identify the disposable profile.")
    return identity.generation_key


def read_requests(log):
    return [json.loads(line) for line in log.read_text().splitlines()]


def verify_requests(log, expected):
    actual = read_requests(log)
    if actual != expected:
        raise RuntimeError(f"Expected exact ordered loopback requests {expected}, got {actual}.")


def wait_for_requests(log, expected):
    def complete():
        actual = read_requests(log)
        if actual != expected[:len(actual)]:
            raise RuntimeError(f"Expected exact ordered loopback requests {expected}, got {actual}.")
        return actual == expected

    wait_until(complete, f"The browser did not finish the expected loopback requests {expected}.")


def tab_snapshot(devtools):
    return {tab: (url, devtools.window(tab), context) for tab, (url, context) in devtools.pages().items()}


def history_counts(profile, urls):
    path = profile / "History"
    if not path.exists():
        return [0] * len(urls)
    if not path.is_file() or path.resolve(strict=True) != path:
        raise RuntimeError("Expected a physical Chromium History file inside the fixture.")
    connection = sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)
    try:
        query = "SELECT count(*) FROM visits JOIN urls ON visits.url = urls.id WHERE urls.url = ?"
        return [connection.execute(query, (url,)).fetchone()[0] for url in urls]
    finally:
        connection.close()


def run(root, browser_name, language=None):
    if fixture_processes():
        raise RuntimeError("Quit other isolated PickVia instances before running this check.")
    pickvia = APP if language is None else localized_app(root)
    info = plistlib.loads((pickvia / "Contents/Info.plist").read_bytes())
    if info.get("CFBundleIdentifier") != APP_ID or info.get("PickViaE2EAutomation") is not True:
        raise RuntimeError("Build the dedicated PickVia E2E app first.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", pickvia], check=True)
    if language is not None:
        if language not in info["CFBundleLocalizations"]:
            raise ValueError("Expected a locale present in the embedded PickVia bundle.")
    app, binary, bundle, version = verified_browser(browser_name)
    home, data = seed_fixture(root, bundle)
    receipts_wait(root, [])
    with receiver(root) as (origin, log), running_browser(
        root, home, data, binary, origin,
    ) as (browser, devtools, expected_args):
        first_tab, first_window, context = wait_until(
            lambda: one_tab(devtools, "about:blank"), "No initial browser window.",
        )
        tabs = {first_tab: ("about:blank", first_window, context)}
        if tab_snapshot(devtools) != tabs:
            raise RuntimeError("Expected a single initial browser tab and window.")
        identity = verify_browser_process(browser, app, binary, bundle, data, expected_args)
        expected = []
        results = []
        for new_window, request, fragment in (
            (False, STANDARD, "#same-window%23exact"),
            (True, NEW_WINDOW, "#new-window%23exact"),
        ):
            write_config(root, bundle, app.stem, data / PROFILE_ID, new_window=new_window)
            url = origin + request + fragment
            with running_pickvia(root, pickvia, pickvia_environment(root, home, bundle), language) as picker:
                if tab_snapshot(devtools) != tabs:
                    raise RuntimeError("The browser's established tabs or windows changed before dispatch.")
                if fixture_processes() != [picker.pid] or _darwin_process_identity(picker.pid).generation_key != picker.generation_key:
                    raise RuntimeError("The isolated PickVia receiver changed before the native open.")
                subprocess.run(["/usr/bin/open", "-g", "-a", str(pickvia), url], check=True, timeout=8)
                tab, window, route_context = wait_until(lambda: one_tab(devtools, url), f"Browser did not open {url}.")
                window_matches = window != first_window if new_window else window == first_window
                if not window_matches or tab in tabs or route_context != context:
                    raise RuntimeError(f"Unexpected tab, window or context for opensInNewWindow={new_window}.")
                tabs[tab] = (url, window, context)
                if tab_snapshot(devtools) != tabs:
                    raise RuntimeError("The native open did not add exactly one tab or changed an existing tab.")
                expected.append(request)
                wait_for_requests(log, expected)
                results.append((tab, window, url))
        if verify_browser_process(browser, app, binary, bundle, data, expected_args) != identity:
            raise RuntimeError("The browser process generation changed during the routing checks.")
        if tab_snapshot(devtools) != tabs:
            raise RuntimeError("An unexpected tab or window appeared before browser shutdown.")
        devtools.call("Browser.close")
        if browser.wait(timeout=10) != 0:
            raise RuntimeError("The browser reported an unsuccessful graceful shutdown.")
    verify_requests(log, expected)
    urls = [url for _, _, url in results]
    if history_counts(data / PROFILE_ID, urls) != [1, 1] or history_counts(data / "Default", urls) != [0, 0]:
        raise RuntimeError("Expected one saved visit per URL in the selected Chromium profile only.")
    if language is not None:
        print(f"Embedded localization bundle and explicit app locale: {language}")
    receipts_wait(root, [])
    print(f"{app.stem} {version}: original window {first_window}")
    for tab, window, url in results:
        print(f"Window {window}, tab {tab}, exact input {url}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("browser", choices=BROWSERS)
    parser.add_argument("--language", help="Use a separately embedded E2E copy with this app locale.")
    args = parser.parse_args()
    validate_root(args.root)

    def on_termination(signum, _frame):
        raise SystemExit(128 + signum)

    mask = os.umask(0o077)
    previous = {sig: signal.signal(sig, on_termination) for sig in (signal.SIGINT, signal.SIGTERM)}
    try:
        run(args.root, args.browser, args.language)
    finally:
        os.umask(mask)
        for sig, handler in previous.items():
            signal.signal(sig, handler)


if __name__ == "__main__":
    main()
