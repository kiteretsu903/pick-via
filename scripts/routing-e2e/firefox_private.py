#!/usr/bin/env python3
"""Verify native Firefox delivery, process generation and persisted visits."""

import argparse
import configparser
import fcntl
import http.server
import json
import os
from pathlib import Path, PurePosixPath
import sqlite3
import stat
import struct
import subprocess
from threading import Lock
from urllib.parse import quote

from browser_fixture import (
    APP, BUNDLE_ID, DEFAULT_PROFILE_ROOT, EXECUTABLE, FIREFOX, PROFILE_NAME, RELATIVE_ROOT,
    _darwin_process_identity, _validate_running_browser_code, firefox_processes, process_invocation, validate,
    verify_browser_home, verify_receiver_host,
)
from fixture import verify_running_fixture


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

    class Handler(http.server.BaseHTTPRequestHandler):
        timeout = 5

        def do_GET(self):
            path = self.path.partition("?")[0]
            case = page_cases.get(self.path)
            if path != "/fragment" and path.removeprefix("/").partition("/")[0] not in fixture_paths:
                self.send_error(404)
                return
            record = {"request": self.path}
            if case is not None:
                cookies = self.headers.get("Cookie", "").split("; ")
                cookie_key, cookie = cookie_for(case)
                record[cookie_key] = cookie in cookies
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
            page = (f'<!doctype html><meta charset="utf-8"><title>{title}</title><h1>{title}</h1>'
                    f"<script>fetch('/fragment?case={case}&hash='+encodeURIComponent(location.hash))</script>").encode()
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

    with http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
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
    firefox_root = root / DEFAULT_PROFILE_ROOT
    registry = firefox_root / "profiles.ini"
    if not registry.is_file() or registry.resolve(strict=True) != registry:
        raise RuntimeError("Expected a physical Firefox registry inside the disposable home.")
    profiles = configparser.ConfigParser(interpolation=None)
    with registry.open(encoding="utf-8") as stream:
        profiles.read_file(stream)
    if profiles.defaults() or not profiles.has_section("General") or profiles["General"].get("Version") != "2" \
            or profiles["General"].get("StartWithLastProfile") != "1":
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


def check_launcher(root, sequence, browser_level):
    if browser_level:
        mode = "normal" if sequence == NORMAL_SEQUENCE else "private"
        return verify_receiver_host(root, APP, mode, browser_level=True)
    return verify_running_fixture(root, policy_fixtures=False)


def check_browser(root, initial_case, *, browser_level=False):
    sequence = PRIVATE_SEQUENCE if initial_case.startswith("private-") else NORMAL_SEQUENCE
    launcher = check_launcher(root, sequence, browser_level)
    matches = firefox_processes()
    if len(matches) != 1:
        raise RuntimeError("Expected exactly one Firefox receiver.")
    browser, = matches
    window_argument = "-private-window" if initial_case.startswith("private-") else "-new-tab"
    initial = [str(EXECUTABLE)]
    if not browser_level:
        initial.extend(["-profile", str(root / RELATIVE_ROOT / PROFILE_NAME)])
    initial.extend([window_argument, url(root, initial_case, browser_level=browser_level)])
    arguments, environment = process_invocation(browser.pid)
    if (browser.parent_pid != launcher or arguments != initial
            or (browser_level and environment.get("CFFIXED_USER_HOME") != str(root))):
        raise RuntimeError("The receiving Firefox is outside the isolated profile run.")
    _validate_running_browser_code(browser.pid, FIREFOX, EXECUTABLE, BUNDLE_ID)
    receiver = [browser.pid, browser.start_seconds, browser.start_microseconds, str(browser.executable)]
    if browser_level:
        receiver.extend(verified_profile_identity(default_profile(root), browser))
    return receiver


def checked_receiver(root, case):
    return json.loads((root / f"private-verified-{case}").read_text())


def submit(root, sequence, case, *, browser_level=False):
    check_launcher(root, sequence, browser_level)
    prior = sequence[:sequence.index(case)]
    check_receipts(root, prior, browser_level=browser_level)
    if case == sequence[-1]:
        check_history(root, sequence, browser_level=browser_level)
    elif prior:
        if check_browser(root, sequence[0], browser_level=browser_level) != checked_receiver(root, prior[-1]):
            raise RuntimeError("The original Firefox receiver is no longer running.")
    elif firefox_processes():
        raise RuntimeError("Quit Firefox before the cold run.")
    elif browser_level:
        verify_browser_home(root, fresh=True)
    with (root / f"private-sent-{case}").open("x", encoding="utf-8"):
        pass
    subprocess.run(["/usr/bin/open", "-a", str(APP), url(root, case, browser_level=browser_level)], check=True)


def check(root, sequence, case, *, browser_level=False):
    if not (root / f"private-sent-{case}").is_file():
        raise RuntimeError("Send the case through the isolated app before checking receipts.")
    check_receipts(root, sequence[:sequence.index(case) + 1], browser_level=browser_level)
    cold, reopened = sequence[0], sequence[-1]
    launch_case = reopened if case == reopened else cold
    receiver = check_browser(root, launch_case, browser_level=browser_level)
    if case == reopened:
        cold_receiver = checked_receiver(root, cold)
        if cold_receiver[:4] == receiver[:4]:
            raise RuntimeError("The reopen did not start a new Firefox process generation.")
        if cold_receiver[4:] != receiver[4:]:
            raise RuntimeError("The reopen did not use the same Firefox installation profile.")
    if case not in (cold, reopened) and checked_receiver(root, cold) != receiver:
        raise RuntimeError("The original Firefox receiver is no longer running.")
    with (root / f"private-verified-{case}").open("x", encoding="utf-8") as stream:
        json.dump(receiver, stream)
    print(f"Verified exact {case} delivery in Firefox PID {receiver[0]}.")


def check_history(root, sequence, *, reopened=False, browser_level=False):
    check_launcher(root, sequence, browser_level)
    if firefox_processes():
        raise RuntimeError("Quit the isolated Firefox receiver before checking saved history.")
    first_session = sequence[:-1]
    cases = sequence if reopened else first_session
    check_receipts(root, cases, browser_level=browser_level)
    receiver = checked_receiver(root, sequence[0])
    if any(checked_receiver(root, case) != receiver for case in first_session):
        raise RuntimeError("The live Firefox receiver checks did not agree.")
    if reopened:
        reopened_receiver = checked_receiver(root, sequence[-1])
        if reopened_receiver[:4] == receiver[:4] or reopened_receiver[4:] != receiver[4:]:
            raise RuntimeError("The reopen did not verify a new generation of the same Firefox profile.")
    profile = root / RELATIVE_ROOT / PROFILE_NAME
    if browser_level:
        profile = default_profile(root)
        identity = profile.stat()
        if receiver[4:] != [str(profile), identity.st_dev, identity.st_ino]:
            raise RuntimeError("The Firefox installation profile changed before History verification.")
    history = profile / "places.sqlite"
    if not history.is_file() or history.resolve(strict=True) != history:
        raise RuntimeError("Use the physical history database in the disposable profile.")
    with sqlite3.connect(f"{history.as_uri()}?mode=ro", uri=True) as store:
        for case in cases:
            page = url(root, case, browser_level=browser_level)
            count, = store.execute(
                "SELECT count(*) FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id "
                "WHERE p.url IN (?, ?)", (page, page.split("#", 1)[0])).fetchone()
            if count != (0 if case.startswith("private-") else 1):
                raise RuntimeError(f"Unexpected saved history count for {case}: {count}.")
    if sequence == NORMAL_SEQUENCE:
        print("Verified one saved visit for each normal URL.")
    else:
        print("Verified one normal history visit and zero private visits.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("serve", "send", "check", "history", "reopened-history"))
    parser.add_argument("root", type=Path)
    parser.add_argument("case", nargs="?", choices=tuple(CASES))
    parser.add_argument("--normal-only", action="store_true")
    parser.add_argument("--browser-level", action="store_true")
    args = parser.parse_args()
    validate(args.root)
    sequence = NORMAL_SEQUENCE if args.normal_only else PRIVATE_SEQUENCE
    if args.stage == "serve":
        serve(args.root, sequence, browser_level=args.browser_level)
    elif args.stage in ("history", "reopened-history"):
        check_history(args.root, sequence, reopened=args.stage == "reopened-history", browser_level=args.browser_level)
    else:
        if args.case not in sequence:
            parser.error("Specify a case for the selected sequence.")
        operation = submit if args.stage == "send" else check
        operation(args.root, sequence, args.case, browser_level=args.browser_level)


if __name__ == "__main__":
    main()
