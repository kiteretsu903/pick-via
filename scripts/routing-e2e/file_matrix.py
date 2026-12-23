#!/usr/bin/env python3
"""Verify ordinary file-type routing with disposable native receivers."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import unicodedata
import uuid

from fixture import PERSONAL, WORK, captures, expect_receipt, fixture_processes, send, verify_running_fixture
from fixture import APP, launch, validate_root


def handler(name, matches, app):
    identifier = str(uuid.uuid4()).upper()
    return {
        "id": identifier,
        "name": name,
        "matches": [{kind: {"_0": value}} for kind, value in matches],
        "applications": [{"bundleIdentifier": app, "isIncluded": True}],
        "policy": {"usualAction": {"open": {"_0": f"file|{identifier}|{app}"}}, "rules": []},
    }


def file_url(path):
    return Path(unicodedata.normalize("NFD", str(path))).as_uri()


def prepare(root):
    if fixture_processes():
        raise RuntimeError("Close existing PickVia E2E instances before launching this fixture.")
    directory = root / "files"
    directory.mkdir()
    for name in ("Résumé 100%.md", "plain.txt", "upper.MD", "queued.md", "queued.txt"):
        (directory / name).write_text("Synthetic file routing fixture.\n")
    handlers = [
        handler("Text", [("fileExtension", "txt")], PERSONAL),
        handler("Markdown", [("fileExtension", "md")], WORK),
    ]
    handlers[1]["applications"] = [{"bundleIdentifier": WORK,
        "applicationPath": str(root / "Work Receiver.app"), "isIncluded": True}]
    ask = {"usualAction": {"ask": {}}, "rules": []}
    (root / "routing-policies.json").write_text(json.dumps({
        "web": ask, "mail": ask, "fileHandlers": handlers,
    }))
    launch(root)


def direct_matrix(root):
    if list(captures(root)):
        raise RuntimeError("Use a fresh fixture for the direct matrix.")
    directory = root / "files"
    expected = []
    for name, receiver in [("Résumé 100%.md", WORK), ("plain.txt", PERSONAL), ("upper.MD", WORK)]:
        path = directory / name
        send(root, str(path), background=True)
        expect_receipt(root, file_url(path), receiver)
        expected.append((file_url(path), receiver))
    batch = [directory / "queued.md", directory / "queued.txt"]
    subprocess.run(["/usr/bin/open", "-g", "-a", str(APP), *map(str, batch)], check=True)
    for path, receiver in zip(batch, (WORK, PERSONAL)):
        expect_receipt(root, file_url(path), receiver)
        expected.append((file_url(path), receiver))
    paths = sorted((root / "receipts").glob("*.json"), key=lambda path: path.stat().st_mtime_ns)
    actual = [(url, record["receiver"][0]) for path in paths for record in [json.loads(path.read_text())]
              for url in record["urls"]]
    if actual != expected:
        raise RuntimeError("The ordered file receipts differ from the original input URLs.")
    file_records = [json.loads(path.read_text()) for path in sorted((root / "file-receipts").glob("*.json"),
                                                                  key=lambda path: path.stat().st_mtime_ns)]
    expected_digest = hashlib.sha256(b"Synthetic file routing fixture.\n").hexdigest()
    wanted = [{"receiver": receiver, "url": url, "byteCount": len(b"Synthetic file routing fixture.\n"),
               "sha256": expected_digest} for url, receiver in expected]
    if file_records != wanted:
        raise RuntimeError("The receiving apps did not read the original document bytes in order.")
    verify_running_fixture(root)
    print("Three document cases and a two-file batch matched exact URLs, receiver-read bytes and order.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("launch", "direct"))
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    validate_root(args.root)
    {"launch": prepare, "direct": direct_matrix}[args.stage](args.root)
