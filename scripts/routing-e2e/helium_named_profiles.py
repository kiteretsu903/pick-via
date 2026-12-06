#!/usr/bin/env python3
"""Verify three signed Helium deliveries and their saved visits."""

import argparse
from contextlib import closing
import json
import os
from pathlib import Path
from secrets import token_hex
import subprocess
import sys
import time

from fixture import APP

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "browser-e2e"))
from pickvia_e2e_driver import (
    DriverConfig, DriverDependencies, _browser_static_identity, _snapshot_exact_browser_processes,
    _terminate_exact_browser_process, run_driver,
)
from run_browser_matrix import DriverProofExpectation, SystemDependencies, validate_driver_sequence_report
from smoke_e2e_runtime import PinnedApplication


BUNDLE = "net.imput.helium"
PROFILE_ROOT = Path("profiles/helium")
REQUIREMENT = f'anchor apple generic and identifier "{BUNDLE}" and certificate leaf[subject.OU] = "S4Q33XPHB4"'


def verified_helium(app):
    if (app.resolve(strict=True) != app or app.name != "Helium.app"
            or app.parent.parent != Path.home().resolve(strict=True) / "Applications"
            or not app.parent.name.startswith("PickVia-Helium-E2E.")
            or not os.statvfs(app).f_flag & os.ST_RDONLY):
        raise ValueError("Use the physical Helium fixture on a read-only volume under Applications.")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", "-R=" + REQUIREMENT, app],
                   check=True, timeout=20)
    executable = app / "Contents/MacOS/Helium"
    version, identity = _browser_static_identity(app, executable, BUNDLE)
    if version != "0.21.3.1" or _snapshot_exact_browser_processes(executable):
        raise ValueError("Use an idle Helium 0.21.3.1 fixture.")
    return executable, identity


def retire_after_history_commit(identity, executable, deadline):
    # Chromium normally commits its History transaction every ten seconds.
    # The shared driver's separate termination grace starts after this dwell.
    remaining = deadline - time.monotonic()
    if remaining <= 0:
        return False
    time.sleep(12)
    return _terminate_exact_browser_process(identity, executable, time.monotonic() + remaining)


def run(browser):
    executable, browser_identity = verified_helium(browser)
    counts = []
    sessions = tuple(token_hex(16) for _ in range(3))
    requests = tuple(token_hex(16) for _ in range(3))
    with closing(PinnedApplication.open(APP)) as pinned:
        e2e_identity = SystemDependencies().e2e_identity(pinned)
        config = DriverConfig(
            e2e_app=APP, browser_app=browser, expected_browser_executable=executable,
            bundle_identifier=BUNDLE, target_id=f"{BUNDLE}||normal", mode="normal",
            expected_mechanism="process", session_nonce=sessions[0], request_nonce=requests[0],
            timeout=28, route_count=3, profile_strategy="chromium", profile_relative_root=PROFILE_ROOT.as_posix(),
            create_profile=True, derive_profile_target=True, capability="profile", state="sequence",
            e2e_app_identity=e2e_identity, browser_app_identity=browser_identity,
            sequence_sessions=sessions, sequence_requests=requests,
        )
        result = run_driver(config, dependencies=DriverDependencies(
            browser_process_terminator=retire_after_history_commit, chromium_history_observer=counts.extend,
        ))
        if not pinned.validate():
            raise RuntimeError("The PickVia E2E build changed during the fixture run.")
    print(json.dumps(result.report, sort_keys=True, indent=2))
    print(f"Closed receiver History counts for the HTML responses: {counts}")
    if result.exit_code:
        return result.exit_code
    expectations = tuple(DriverProofExpectation(
        session=session, request=request, bundle_identifier=BUNDLE, target_id=f"{BUNDLE}|PickVia E2E|normal",
        capability="profile", state=state, mode="normal", mechanism="process",
        e2e_app_identity=e2e_identity, browser_app_identity=browser_identity,
    ) for state, session, request in zip(("cold", "running", "reopen"), sessions, requests))
    if validate_driver_sequence_report(result.report, result.exit_code, expectations) != (("PASS", "proven-route"),) * 3:
        raise RuntimeError("Expected three authenticated visits with distinct receiver generations on reopen.")
    if counts != [1, 1, 1]:
        raise RuntimeError("Expected one saved visit per signed native delivery.")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("browser", type=Path)
    raise SystemExit(run(parser.parse_args().browser))
