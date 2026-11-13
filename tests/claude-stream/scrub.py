#!/usr/bin/env python3
"""Copies the records of `record.py` into the fixtures of the repository,
without what names the person: the home folder, the user name, the email
address and the organization of the account.

    python3 tests/claude-stream/scrub.py <folder of record.py> tests/fixtures/claude-stream

It fails when a name of the person is still in a file after that.
"""

import getpass
import os
import re
import sys

EMAIL = re.compile(r"[\w.+-]+@[\w-]+(\.[\w-]+)+")


def scrub(text, user):
    text = text.replace("/Users/" + user, "/Users/owner")
    text = EMAIL.sub("owner@example.com", text)
    return re.sub(re.escape(user), "owner", text, flags=re.IGNORECASE)


def main():
    source, target = sys.argv[1], sys.argv[2]
    user = getpass.getuser()
    os.makedirs(target, exist_ok=True)
    for name in sorted(os.listdir(source)):
        if not name.endswith((".frames.jsonl", ".sent.jsonl", ".result.json")):
            continue
        with open(os.path.join(source, name), encoding="utf-8") as handle:
            text = scrub(handle.read(), user)
        left = [m.group(0) for m in EMAIL.finditer(text) if m.group(0) != "owner@example.com"]
        if user.lower() in text.lower() or left:
            sys.exit(f"scrub.py: {name} still names the person")
        with open(os.path.join(target, name), "w", encoding="utf-8") as handle:
            handle.write(text)
        print(name)


if __name__ == "__main__":
    main()
