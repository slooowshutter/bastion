#!/usr/bin/env python3
"""Plays one recorded scenario of tests/fixtures/claude-stream as if it were
`claude` in stream mode. For the tests of the engine: no real agent runs, and
no usage is spent.

    replay_agent.py --fixture <name> [--loop] [--die-after N] [--deaf] [claude flags...]

It walks the recording in the order of its times. At a line that the
recorder sent, it waits for one line on stdin. At a frame, it prints the
frame. Two things are changed in what it prints:

- The `request_id` of the answer to a request of the host (`initialize`,
  `interrupt`, `set_model`) is the one that the host really sent.
- With `--loop`, each `user` line after the end of the recording gets the
  frames of the last recorded turn again.

`--die-after N` exits with status 3 after N printed frames (a crash).
`--deaf` ignores the end of stdin and SIGTERM (a process that must be killed).
The flags of `claude` are accepted and ignored. When PITWALL_FAKE_ARGV names a
file, the arguments and CLAUDE_CONFIG_DIR are written there as JSON, one
line for each start. With `-p` it is the limit probe (see `probe`).
"""

import json
import os
import signal
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "..", "fixtures", "claude-stream")


def load(name):
    def lines(kind):
        with open(os.path.join(FIXTURES, f"{name}.{kind}.jsonl"), encoding="utf-8") as f:
            return [json.loads(line) for line in f if line.strip()]

    sent = [("sent", e["t"], json.loads(e["line"])) for e in lines("sent")]
    frames = [("frame", e["t"], e["json"]) for e in lines("frames") if "json" in e]
    # A sent line and a frame at the same time: the frame first. The recorder
    # sent a line right after the frame that it waited for (the answer to
    # `initialize`, a `result`, a `can_use_tool` request), often in the same
    # millisecond. A host that waits for that frame, as the engine does, must
    # get it before this stand-in waits for the line.
    return sorted(sent + frames, key=lambda e: (e[1], e[0] == "sent"))


def probe():
    """`-p` is the limit probe of the engine (CONTRACTS-3.md 17.1): one
    `/usage` line in, one `result` frame out. Its text is the file that
    PITWALL_FAKE_USAGE names, else empty. A probe is not a start of a chat:
    PITWALL_FAKE_ARGV does not get a line."""
    sys.stdin.readline()
    path = os.environ.get("PITWALL_FAKE_USAGE")
    text = open(path, encoding="utf-8").read() if path else ""
    print(json.dumps({"type": "result", "subtype": "success", "result": text}), flush=True)


def main():
    args = sys.argv[1:]
    if "-p" in args:
        probe()
        return
    fixture, loop, die_after, deaf = None, False, None, False
    rest = []
    i = 0
    while i < len(args):
        if args[i] == "--fixture":
            fixture = args[i + 1]
            i += 2
        elif args[i] == "--loop":
            loop = True
            i += 1
        elif args[i] == "--die-after":
            die_after = int(args[i + 1])
            i += 2
        elif args[i] == "--deaf":
            deaf = True
            i += 1
        else:
            rest.append(args[i])
            i += 1
    if fixture is None:
        sys.exit("replay_agent.py: --fixture is needed")
    record = os.environ.get("PITWALL_FAKE_ARGV")
    if record:
        with open(record, "a", encoding="utf-8") as f:
            f.write(json.dumps({"argv": rest, "config_dir": os.environ.get("CLAUDE_CONFIG_DIR"), "cwd": os.getcwd()}) + "\n")
    if deaf:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)

    printed = 0

    def emit(frame):
        nonlocal printed
        sys.stdout.write(json.dumps(frame, ensure_ascii=False, separators=(",", ":")) + "\n")
        sys.stdout.flush()
        printed += 1
        if die_after is not None and printed >= die_after:
            os._exit(3)

    def read():
        line = sys.stdin.readline()
        if line == "":
            if deaf:
                while True:
                    time.sleep(3600)
            sys.exit(0)
        try:
            return json.loads(line)
        except ValueError:
            return {}

    events = load(fixture)
    ids = {}  # recorded request_id of the host -> the one that it sent now
    last_user = 0
    for index, (kind, _, body) in enumerate(events):
        if kind == "sent":
            got = read()
            if body.get("type") == "control_request":
                ids[body.get("request_id")] = got.get("request_id")
            if body.get("type") == "user":
                last_user = index
            continue
        if body.get("type") == "control_response":
            response = body.get("response", {})
            if response.get("request_id") in ids:
                body = dict(body, response=dict(response, request_id=ids[response["request_id"]]))
        emit(body)

    turn = [body for kind, _, body in events[last_user + 1 :] if kind == "frame"]
    while True:
        got = read()
        if got.get("type") == "control_request":
            emit({"type": "control_response", "response": {"subtype": "success", "request_id": got.get("request_id")}})
        elif loop and got.get("type") == "user":
            for frame in turn:
                emit(frame)


if __name__ == "__main__":
    main()
