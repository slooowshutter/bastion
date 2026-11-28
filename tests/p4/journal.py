#!/usr/bin/env python3
"""Reads the journal of one chat for the done-*.sh scripts of card E418
(CONTRACTS-3.md section 2.1: records of a 17-byte head and a JSON payload).

It prints only what a script checks, never a whole payload: a frame can
hold the owner's files or the result of a tool.

  journal.py init-tools <chat folder> <since ms>
      one line for each `system` `init` frame of the agent written at or
      after <since ms>: its `tools`, as a JSON list
  journal.py notes <chat folder> <kind> <since ms>
      one line for each note of the engine of that kind: its keys and
      values, without `input` and `description`
"""
import json
import os
import struct
import sys
import zlib

HEAD = 17


def records(folder):
    names = sorted(n for n in os.listdir(folder) if n.endswith(".seg"))
    for name in names:
        with open(os.path.join(folder, name), "rb") as seg:
            data = seg.read()
        at = 0
        while at + HEAD <= len(data):
            length, source, ts_ms, crc = struct.unpack_from("<IBQI", data, at)
            payload = data[at + HEAD:at + HEAD + length]
            if length == 0 or len(payload) < length:
                break
            if zlib.crc32(data[at + 4:at + 13] + payload) & 0xFFFFFFFF != crc:
                break
            yield source, ts_ms, payload
            at += HEAD + length


def parsed(payload):
    try:
        value = json.loads(payload)
    except ValueError:
        return None
    return value if isinstance(value, dict) else None


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    what, folder = sys.argv[1], sys.argv[2]
    if not os.path.isdir(folder):
        sys.exit("no journal at " + folder)
    if what == "init-tools" and len(sys.argv) == 4:
        since = int(sys.argv[3])
        for source, ts_ms, payload in records(folder):
            frame = parsed(payload) if source == 1 and ts_ms >= since else None
            if frame and frame.get("type") == "system" and frame.get("subtype") == "init":
                print(json.dumps(frame.get("tools", [])))
    elif what == "notes" and len(sys.argv) == 5:
        kind, since = sys.argv[3], int(sys.argv[4])
        for source, ts_ms, payload in records(folder):
            note = parsed(payload) if source == 3 and ts_ms >= since else None
            if note and note.get("bastion") == kind:
                shown = {k: v for k, v in note.items() if k not in ("input", "description")}
                print(json.dumps(shown, sort_keys=True))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
