#!/usr/bin/env python3
"""Exercise web activity continuation through the app delegate and native receiver."""

import argparse
import json
from pathlib import Path

from fixture import WORK, fixture_processes, send
from fixture import launch, validate_root
from fixture import receipts_wait


URL = "https://handoff.fixture.invalid/page?q=a%2Bb&tag=x&tag=y#exact"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=("launch", "ordinary", "verify"))
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    validate_root(args.root)
    if args.stage == "launch":
        if fixture_processes():
            raise RuntimeError("Close existing PickVia E2E instances before starting this fixture.")
        with (args.root / "routing-policies.json").open("x", encoding="utf-8") as file:
            json.dump({"mail": {"usualAction": {"ask": {}}, "rules": []},
                       "web": {"usualAction": {"open": {"_0": "com.google.Chrome||normal"}}, "rules": []}}, file)
        launch(args.root)
        print("Choose Continue Handoff Fixture from the PickVia E2E app menu.")
    elif args.stage == "ordinary":
        receipts_wait(args.root, [(URL, WORK)])
        send(args.root, URL, background=False)
        print("The same configured browser handles the ordinary system open.")
    else:
        receipts_wait(args.root, [(URL, WORK), (URL, WORK)])
        print("Handoff and ordinary opening each delivered the exact URL once to the configured browser.")


if __name__ == "__main__":
    main()
