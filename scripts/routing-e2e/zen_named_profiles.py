#!/usr/bin/env python3
"""Verify named Normal delivery and saved visits in an isolated signed Zen app."""

import argparse
from contextlib import closing
import json
import os
from pathlib import Path
from secrets import token_hex
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "browser-e2e"))
from create_synthetic_profile import _prepare_root, _write_firefox_profiles
from fixture import APP
from pickvia_e2e_driver import (
    DriverConfig, DriverDependencies, _IdentityInspectionError, _ProcessDisappeared,
    _browser_static_identity, _darwin_process_identity, _derived_profile_target_id,
    _snapshot_exact_browser_processes, _validate_running_browser_code, process_invocation, run_driver,
)
from run_browser_matrix import DriverProofExpectation, SystemDependencies, validate_driver_sequence_report
from smoke_e2e_runtime import PinnedApplication


BUNDLE = "app.zen-browser.zen"
VERSION = "1.24.3b"
PROFILE_ROOT = Path("profiles/zen")
REQUIREMENT = f'anchor apple generic and identifier "{BUNDLE}" and certificate leaf[subject.OU] = "9V5K9TP787"'


def require_zen_registration(app, *, require_idle=False):
    result = subprocess.run([
        "/usr/bin/swift", "-e", r"""
import AppKit
let fixture = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
let id = CommandLine.arguments[2]
let assets = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
let selected = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.resolvingSymlinksInPath()
let live = NSRunningApplication.runningApplications(withBundleIdentifier: id).filter { !$0.isTerminated }
guard assets.map({ $0.resolvingSymlinksInPath() }) == [fixture], selected == fixture,
  live.allSatisfy({ $0.bundleURL?.resolvingSymlinksInPath() == fixture }),
  CommandLine.arguments[3] != "idle" || live.isEmpty else { exit(1) }
""", str(app), BUNDLE, "idle" if require_idle else "fixture-only",
    ], capture_output=True, timeout=20)
    if result.returncode != 0:
        raise OSError("Zen registration or the running installation changed.")


def verified_zen(app):
    if (app.resolve(strict=True) != app or app.name != "Zen.app"
            or app.parent.parent != APP.parent.resolve(strict=True)
            or not app.parent.name.startswith("verified-zen.")
            or app.parent.stat().st_uid != os.getuid() or app.parent.stat().st_mode & 0o077):
        raise ValueError("Use the physical Zen fixture inside a private verified-zen directory under build-e2e.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=" + REQUIREMENT, app],
                   check=True, timeout=30)
    subprocess.run(["/usr/sbin/spctl", "--assess", "--type", "execute", app], check=True, timeout=30)
    executable = app / "Contents/MacOS/zen"
    version, identity = _browser_static_identity(app, executable, BUNDLE)
    require_zen_registration(app, require_idle=True)
    if version != VERSION or _snapshot_exact_browser_processes(executable):
        raise ValueError(f"Use an idle Zen {VERSION} fixture registered as the only Zen installation.")
    return executable, identity


def write_disposable_profile(strategy, _app, _executable, bundle, directory):
    if strategy != "firefox" or bundle != BUNDLE or directory.name != PROFILE_ROOT.name:
        raise ValueError("Expected Zen’s dedicated fixture profile directory.")
    with closing(_prepare_root(directory)) as root:
        os.mkdir("PickVia E2E", mode=0o700, dir_fd=root.descriptor)
        _write_firefox_profiles(root)


def receiver_processes(current, fixture_home, profile, resident_commands, *, identity, invocation):
    """Keep nonreceivers visible unless their exact running parent proves their role."""
    by_pid = {process.pid: process for process in current}
    receivers = set(current)
    for child in current:
        parent = by_pid.get(child.parent_pid)
        if parent is None or parent.executable != child.executable:
            continue
        try:
            argv, env = invocation(child.pid)
            if (argv[:2] != [str(child.executable), "-contentproc"]
                    or env.get("CFFIXED_USER_HOME") != str(fixture_home)
                    or env.get("XRE_PROFILE_PATH") != str(profile)):
                continue
            parent_argv, parent_env = invocation(parent.pid)
            if (tuple(parent_argv) in resident_commands and parent_env.get("CFFIXED_USER_HOME") == str(fixture_home)
                    and identity(parent.pid).generation_key == parent.generation_key
                    and identity(child.pid) == child):
                receivers.remove(child)
        except (_ProcessDisappeared, _IdentityInspectionError, OSError, ValueError):
            continue
    return frozenset(receivers)


def launch_arguments(executable, profile, url):
    return [str(executable), "-profile", str(profile), "-new-tab", url]


def verify_receiver(pid, application, executable, bundle, fixture_home, url):
    _validate_running_browser_code(pid, application, executable, bundle)
    argv, environment = process_invocation(pid)
    profile = fixture_home / PROFILE_ROOT / "PickVia E2E"
    if environment.get("CFFIXED_USER_HOME") != str(fixture_home) or argv != launch_arguments(executable, profile, url):
        raise ValueError("The signed receiver did not use the exact named Zen profile and Normal launch.")


def run(browser):
    executable, browser_identity = verified_zen(browser)
    counts = []
    routes = []
    sessions = tuple(token_hex(16) for _ in range(3))
    requests = tuple(token_hex(16) for _ in range(3))
    fixture_home = None
    target = None

    def observe_process(kind, _process, _arguments, environment):
        nonlocal fixture_home, target
        if kind != "e2e-app":
            return
        observed_home = Path(environment["PICKVIA_E2E_SUPPORT_DIR"])
        if fixture_home is not None and fixture_home != observed_home:
            raise ValueError("Zen changed disposable homes between routes.")
        fixture_home = observed_home
        target = _derived_profile_target_id(BUNDLE, "firefox", fixture_home / PROFILE_ROOT, "normal")

    def check_receiver(pid, application, executable_path, bundle):
        if fixture_home is None or not routes:
            raise ValueError("The Zen receiver has no observed fixture route.")
        launch_url = routes[2] if len(routes) == 3 else routes[0]
        verify_receiver(pid, application, executable_path, bundle, fixture_home, launch_url)

    def check_installation(app, command, bundle, identity):
        require_zen_registration(app)
        if _browser_static_identity(app, command, bundle)[1] != identity:
            raise ValueError("The signed Zen installation changed.")

    def snapshot(command_executable, _phase):
        current = _snapshot_exact_browser_processes(command_executable)
        if fixture_home is None or not routes or len(current) < 2:
            return current
        profile = fixture_home / PROFILE_ROOT / "PickVia E2E"
        resident_urls = routes[::2]
        return receiver_processes(
            current, fixture_home, profile, {tuple(launch_arguments(executable, profile, url)) for url in resident_urls},
            identity=_darwin_process_identity, invocation=process_invocation,
        )

    with closing(PinnedApplication.open(APP)) as pinned:
        e2e_identity = SystemDependencies().e2e_identity(pinned)
        config = DriverConfig(
            e2e_app=APP, browser_app=browser, expected_browser_executable=executable,
            bundle_identifier=BUNDLE, target_id=f"{BUNDLE}||normal", mode="normal",
            expected_mechanism="process", session_nonce=sessions[0], request_nonce=requests[0],
            timeout=30, route_count=3, profile_strategy="firefox", profile_relative_root=PROFILE_ROOT.as_posix(),
            create_profile=True, derive_profile_target=True, capability="profile", state="sequence",
            e2e_app_identity=e2e_identity, browser_app_identity=browser_identity,
            sequence_sessions=sessions, sequence_requests=requests,
        )
        result = run_driver(config, dependencies=DriverDependencies(
            process_observer=observe_process, route_observer=routes.append,
            browser_running_code_checker=check_receiver, gecko_history_observer=counts.extend,
            browser_static_identity_checker=check_installation, profile_creator=write_disposable_profile,
            browser_process_snapshot=snapshot,
        ))
        if not pinned.validate():
            raise RuntimeError("The PickVia E2E bundle changed during the run.")
    print(json.dumps(result.report, indent=2, sort_keys=True), flush=True)
    if result.exit_code:
        return result.exit_code
    expectations = tuple(DriverProofExpectation(
        session=session, request=request, bundle_identifier=BUNDLE, target_id=target,
        capability="profile", state=state, mode="normal", mechanism="process",
        e2e_app_identity=e2e_identity, browser_app_identity=browser_identity,
    ) for state, session, request in zip(("cold", "running", "reopen"), sessions, requests))
    if validate_driver_sequence_report(result.report, result.exit_code, expectations) != (("PASS", "proven-route"),) * 3:
        raise RuntimeError("The signed Zen route sequence did not pass its authenticated receiver checks.")
    if counts != [1, 1, 1]:
        raise RuntimeError(f"Expected one saved visit for each Zen delivery. Observed counts {counts}.")
    print(f"Closed Zen Places visit counts in request order: {counts}")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("browser", type=Path)
    raise SystemExit(run(parser.parse_args().browser))
