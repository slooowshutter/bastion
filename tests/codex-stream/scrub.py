#!/usr/bin/env python3
"""Copies the records of `record.py` into the fixtures of the repository,
without what names the person or the machine: the home folder, the user
name, email addresses, the host name and the installation ID of Codex.

    python3 tests/codex-stream/scrub.py <folder of record.py> tests/fixtures/codex-stream
    python3 tests/codex-stream/scrub.py <folder of record.py> tests/fixtures/opencode-acp [--as old=new]

Two lists of OpenCode are cut, because they hold the person's own setup and
are sent again with almost every answer: `availableCommands` (the person's
skills) keeps its first 3 entries, and the `options` of the config option
`model` keep the `opencode/` models and the first 3 others. Nothing else of
a frame changes. `--as old=new` gives a scenario another name in the target.

It fails when a name of the person is still in a file after that.
"""

import getpass
import json
import os
import re
import socket
import sys

EMAIL = re.compile(r"[\w.+-]+@[\w-]+(\.[\w-]+)+")
INSTALLATION = re.compile(r'("installationId":\s*")[0-9a-f-]{36}"')
KEEP = ("owner@example.com", "recorder@example.com")


def hosts():
    full = socket.gethostname()
    names = {full, full.split(".")[0]}
    return sorted((n for n in names if n), key=len, reverse=True)


def cut(value):
    """The two long lists of OpenCode, cut in place."""
    if isinstance(value, dict):
        commands = value.get("availableCommands")
        if isinstance(commands, list):
            value["availableCommands"] = commands[:3]
        if value.get("id") == "model" and isinstance(value.get("options"), list):
            others = [o for o in value["options"] if not str(o.get("value", "")).startswith("opencode/")][:3]
            value["options"] = [o for o in value["options"]
                                if str(o.get("value", "")).startswith("opencode/") or o in others]
        for item in value.values():
            cut(item)
    elif isinstance(value, list):
        for item in value:
            cut(item)


def scrub(text, user):
    text = text.replace("/Users/" + user, "/Users/owner")
    text = EMAIL.sub(lambda m: m.group(0) if m.group(0) in KEEP else "owner@example.com", text)
    for host in hosts():
        text = text.replace(host, "owner-mac.local" if "." in host else "owner-mac")
    text = INSTALLATION.sub(r'\g<1>00000000-0000-0000-0000-000000000000"', text)
    return re.sub(re.escape(user), "owner", text, flags=re.IGNORECASE)


def lines_cut(text, name):
    if name.endswith(".result.json"):
        return text
    out = []
    for line in text.splitlines():
        entry = json.loads(line)
        if "json" in entry:
            cut(entry["json"])
        elif "line" in entry:
            try:
                body = json.loads(entry["line"])
            except ValueError:
                body = None
            if body is not None:
                cut(body)
                entry["line"] = json.dumps(body, ensure_ascii=False, separators=(",", ":"))
        out.append(json.dumps(entry, ensure_ascii=False, separators=(",", ":")))
    return "\n".join(out) + "\n"


def main():
    args = sys.argv[1:]
    rename = {}
    while "--as" in args:
        i = args.index("--as")
        old, new = args[i + 1].split("=")
        rename[old] = new
        del args[i:i + 2]
    source, target = args
    user = getpass.getuser()
    first = re.compile(r"\b%s\b" % re.escape(user[:4]), re.IGNORECASE)
    os.makedirs(target, exist_ok=True)
    for name in sorted(os.listdir(source)):
        if not name.endswith((".frames.jsonl", ".sent.jsonl", ".result.json")):
            continue
        with open(os.path.join(source, name), encoding="utf-8") as handle:
            text = scrub(lines_cut(handle.read(), name), user)
        scenario, rest = name.split(".", 1)
        if scenario in rename:
            if name.endswith(".result.json"):
                result = json.loads(text)
                result["name"] = rename[scenario]
                text = json.dumps(result, ensure_ascii=False, indent=1) + "\n"
            name = rename[scenario] + "." + rest
        left = [m.group(0) for m in EMAIL.finditer(text) if m.group(0) not in KEEP]
        if user.lower() in text.lower() or left or any(h in text for h in hosts()) or first.search(text):
            sys.exit("scrub.py: %s still names the person" % name)
        with open(os.path.join(target, name), "w", encoding="utf-8") as handle:
            handle.write(text)
        print(name)


if __name__ == "__main__":
    main()
