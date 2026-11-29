#!/usr/bin/env python3
"""Fails when a Swift package is pinned that LICENSES.md does not list."""
import json
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
listed = set(re.findall(r"^\| ([a-z0-9-]+) \| [0-9]", (root / "LICENSES.md").read_text(), flags=re.M))
missing = []
for package in ("BastionKit", "MacApp", "PhoneApp"):
    if package == "PhoneApp" and not (root / "apple" / package).exists():
        continue  # part 7 adds it
    resolved = root / "apple" / package / "Package.resolved"
    if not resolved.exists():
        sys.exit(f"{resolved} is missing. It must be committed.")
    for pin in json.loads(resolved.read_text())["pins"]:
        if pin["identity"] not in listed:
            missing.append(f"{package}: {pin['identity']}")
if missing:
    sys.exit("Swift packages that LICENSES.md does not list: " + ", ".join(missing))
print(f"swift licenses: every pinned package is in LICENSES.md ({len(listed)} listed)")
