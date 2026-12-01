#!/usr/bin/env python3
"""Rename the old name of the project to Bastion in a checkout: file names and contents.

Run it from any branch, before a merge of develop (once develop holds the
rename), so that a merge only shows real conflicts:

    python3 -I scripts/rename-to-bastion.py          # rename
    (cd engine && cargo fmt --all)                    # the new crate names sort elsewhere
    git add -A
    python3 -I scripts/rename-to-bastion.py --check  # list what is left, change nothing

It reads every file that git tracks plus untracked files that are not ignored,
skips binaries, and can be run again: a second run changes nothing. It is the
one file of the repository that still holds the old name, on purpose. Delete it
once no branch needs it.
"""

import os
import re
import subprocess
import sys

OLD = "pit" + "wall"  # spelled in two parts so that this file survives its own run
SELF_ABS = os.path.abspath(__file__)

# Order matters: the reverse-DNS IDs first, then the word in its case forms.
FIXED = [
    (f"dev.{OLD}.phone", "com.marclamy.bastion"),  # the phone already is com.marclamy.bastion at Apple
    (f"dev.{OLD}", "com.marclamy.bastion"),
    (f"com.{OLD}.app", "com.marclamy.bastion.mac"),
]
WORD = re.compile(OLD, re.IGNORECASE)
# The Swift prefix of the protocol types (`option swift_prefix`), PW for the old name.
PREFIX = re.compile(r"\bPW(?=[A-Z][a-z0-9])")
PREFIX_FILES = (".swift", ".md", ".proto")
# A migration that ran is never changed, not even a comment (the gate checks it).
FROZEN = ("engine/migrations/",)


def word(match):
    text = match.group(0)
    if text.isupper():
        return "BASTION"
    if text[0].isupper():
        return "Bastion"
    return "bastion"


def rename_text(text, path):
    for old, new in FIXED:
        text = text.replace(old, new)
    text = WORD.sub(word, text)
    if path.endswith(PREFIX_FILES):
        text = PREFIX.sub("BN", text)
    text = text.replace('swift_prefix = "PW"', 'swift_prefix = "BN"')
    return text


def files(self_path):
    out = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        check=True, capture_output=True,
    ).stdout
    seen = set()
    for raw in out.split(b"\0"):
        path = raw.decode()
        if path and path not in seen and path != self_path and os.path.isfile(path) and not os.path.islink(path):
            seen.add(path)
            yield path


def main():
    check = "--check" in sys.argv[1:]
    top = subprocess.run(["git", "rev-parse", "--show-toplevel"], check=True, capture_output=True, text=True).stdout.strip()
    os.chdir(top)
    self_path = os.path.relpath(SELF_ABS, top)
    changed = moved = 0
    left = []
    for path in sorted(files(self_path)):
        with open(path, "rb") as f:
            data = f.read()
        if b"\0" not in data[:8192]:
            try:
                text = data.decode("utf-8")
            except UnicodeDecodeError:
                if OLD.encode() in data.lower():
                    print(f"skipped, not UTF-8: {path}", file=sys.stderr)
                text = None
            if text is not None and not path.startswith(FROZEN):
                new = rename_text(text, path)
                if new != text:
                    if check:
                        left.append(path)
                    else:
                        with open(path, "w", encoding="utf-8", newline="") as f:
                            f.write(new)
                        changed += 1
        target = WORD.sub(word, path)
        if target != path:
            if check:
                left.append(path)
            elif os.path.exists(target):
                print(f"not moved, {target} exists: {path}", file=sys.stderr)
            else:
                os.renames(path, target)
                moved += 1
    if check:
        for path in sorted(set(left)):
            print(path)
        print(f"{len(set(left))} files still hold the old name", file=sys.stderr)
        return 1 if left else 0
    print(f"{changed} files rewritten, {moved} files moved")
    return 0


if __name__ == "__main__":
    sys.exit(main())
