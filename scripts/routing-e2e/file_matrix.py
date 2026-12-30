#!/usr/bin/env python3
"""Verify ordinary file-type routing with disposable native receivers."""

import argparse
import hashlib
import json
from pathlib import Path
import unicodedata
import uuid

from fixture import PERSONAL, WORK, receipts_wait, fixture_processes, send, verify_running_fixture
from fixture import launch, validate_root


FILE_BYTES = b"Synthetic file routing fixture.\n"


def handler(name, extension, app):
    identifier = str(uuid.uuid4()).upper()
    return {
        "id": identifier,
        "name": name,
        "matches": [{"fileExtension": {"_0": extension}}],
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
        (directory / name).write_bytes(FILE_BYTES)
    handlers = [
        handler("Text", "txt", PERSONAL),
        handler("Markdown", "md", WORK),
    ]
    handlers[1]["applications"][0]["applicationPath"] = str(root / "Work Receiver.app")
    ask = {"usualAction": {"ask": {}}, "rules": []}
    (root / "routing-policies.json").write_text(json.dumps({
        "web": ask, "mail": ask, "fileHandlers": handlers,
    }))
    launch(root)


def direct_matrix(root):
    receipts_wait(root, [])
    directory = root / "files"
    expected = []
    for name, receiver in [("Résumé 100%.md", WORK), ("plain.txt", PERSONAL), ("upper.MD", WORK)]:
        path = directory / name
        send(root, str(path), background=True)
        expected.append((file_url(path), receiver))
        receipts_wait(root, expected)
    batch = [directory / "queued.md", directory / "queued.txt"]
    send(root, *map(str, batch), background=True)
    expected.extend((file_url(path), receiver) for path, receiver in zip(batch, (WORK, PERSONAL)))
    receipts_wait(root, expected)
    file_records = [json.loads(path.read_text()) for path in sorted((root / "file-receipts").glob("*.json"),
                                                                  key=lambda path: path.stat().st_mtime_ns)]
    expected_digest = hashlib.sha256(FILE_BYTES).hexdigest()
    wanted = [{"receiver": receiver, "url": url, "byteCount": len(FILE_BYTES),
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
