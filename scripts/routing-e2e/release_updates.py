#!/usr/bin/env python3
"""Run native About checks against a disposable loopback release service."""

import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import plistlib
import socket
import time

from fixture import fixture_processes
from fixture import check_receipts
from fixture import APP, launch, validate_root


ENDPOINT = "/repos/kiteretsu903/pick-via/releases/latest"
SCENARIOS = ("current", "available", "busy", "invalid", "redirect", "offline")


def serve(root):
    installed_version = plistlib.loads((APP / "Contents/Info.plist").read_bytes())["CFBundleShortVersionString"]
    newer_major = max(9, int(installed_version.split(".")[0]) + 1)

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            return

        def do_GET(self):
            scenario = (root / "release-scenario.txt").read_text(encoding="ascii")
            public_request = self.headers.get("User-Agent") == "PickVia-Release-Check/1" and all(
                header not in self.headers for header in ("Authorization", "Cookie", "Referer"))
            with (root / "release-requests.jsonl").open("a", encoding="ascii") as output:
                output.write(json.dumps({"path": self.path, "scenario": scenario, "publicRequest": public_request}) + "\n")
            if self.path != ENDPOINT or scenario not in SCENARIOS:
                self.send_error(404)
                return
            if scenario == "offline":
                self.close_connection = True
                self.connection.shutdown(socket.SHUT_RDWR)
                return
            if scenario == "available":
                time.sleep(1)
            status = {"busy": 403, "redirect": 302}.get(scenario, 200)
            tag = {"current": f"v{installed_version}", "available": f"v{newer_major}.10.0"}.get(scenario, "v9.0.0-rc.1")
            body = json.dumps({"tag_name": tag, "draft": False, "prerelease": False,
                               "html_url": "https://fixture.invalid/"}).encode("ascii")
            self.send_response(status)
            if scenario == "redirect":
                self.send_header("Location", "/must-not-follow")
            if scenario == "busy":
                self.send_header("X-RateLimit-Remaining", "59")
                self.send_header("Retry-After", "60")
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with HTTPServer(("127.0.0.1", 0), Handler) as service:
        (root / "release-service-port").write_text(str(service.server_port), encoding="ascii")
        print(f"Listening on 127.0.0.1:{service.server_port}", flush=True)
        service.serve_forever()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("serve", "launch", "launch-live", "scenario", "verify"))
    parser.add_argument("root", type=Path)
    parser.add_argument("case", choices=SCENARIOS, nargs="?")
    parser.add_argument("--legacy-setup", action="store_true", help="seed only a completed v1 onboarding marker")
    args = parser.parse_args()
    root = args.root
    validate_root(root)
    if args.stage == "serve":
        serve(root)
    elif args.stage in ("launch", "launch-live"):
        if fixture_processes():
            raise RuntimeError("Quit existing isolated app instances first.")
        port = 0 if args.stage == "launch-live" else int((root / "release-service-port").read_text(encoding="ascii"))
        launch(root, release_port=port, release_onboarding_step=4 if args.legacy_setup else None)
    elif args.stage == "scenario":
        if args.case is None:
            parser.error("Specify the release response for the next check.")
        pending = root / "release-scenario.pending"
        pending.write_text(args.case, encoding="ascii")
        pending.replace(root / "release-scenario.txt")
    else:
        path = root / "release-requests.jsonl"
        requests = [json.loads(line) for line in path.read_text(encoding="ascii").splitlines()] if path.exists() else []
        if any(row["path"] != ENDPOINT or not row["publicRequest"] for row in requests):
            raise RuntimeError("A redirect or non-public request reached the fixture.")
        counts = {name: sum(row["scenario"] == name for row in requests) for name in SCENARIOS}
        check_receipts(root, [])
        print(json.dumps(counts, sort_keys=True))


if __name__ == "__main__":
    main()
