#!/usr/bin/env python3
"""The stand-in `claude` of `p7_host` (CONTRACTS-7.md 16.1). It runs
`tests/claude-stream/replay_agent.py` with the fixture
`tests/fixtures/p7/bash-approval` and `--loop`, and copies each line of its
output, sleeping `BASTION_P7_APPROVAL_DELAY_MS` milliseconds before a line
whose JSON is a `control_request` with the subtype `can_use_tool`, so a person
can put the app in the background first.

The replay of one turn writes the whole turn at once, without waiting for the
answer to its `can_use_tool` request. This stand-in holds the rest of the turn
until the engine's `control_response` for that request comes in on its
standard input, so the stand-in asks for one `Bash` approval after each prompt
and the turn completes only after the answer. Every `can_use_tool` line gets a
fresh `request_id`, and the answer is rewritten back to the recorded one for
the replay. The standard input of the engine is read line by line and
forwarded to the replay; standard input is never inherited.

Python 3, the standard library only.

The path of the replay and of the fixture come from the place of this file:
`<repo>/engine/cli/examples/p7_claude.py`.
"""

import json
import os
import subprocess
import sys
import threading
import time
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
REPLAY = os.path.join(REPO, "tests", "claude-stream", "replay_agent.py")
FIXTURE = os.path.join(REPO, "tests", "fixtures", "p7", "bash-approval")


def is_ask(body):
    return body.get("type") == "control_request" and body.get("request", {}).get("subtype") == "can_use_tool"


class Bridge:
    """The state shared by the two threads: the request that is waiting for an
    answer, and the event that lets the reader go on."""

    def __init__(self):
        self.lock = threading.Lock()
        self.pending = None  # the fresh request_id we wait for
        self.recorded = None  # the request_id of the replay's line
        self.closed = False
        self.release = threading.Event()


def pump_engine(bridge, child):
    """Reads the engine's lines and forwards them to the replay. A
    `control_response` for the request that waits releases the reader. The end
    of standard input closes the replay's input."""
    for line in sys.stdin:
        try:
            body = json.loads(line)
        except ValueError:
            body = {}
        with bridge.lock:
            if (
                bridge.pending is not None
                and body.get("type") == "control_response"
                and body.get("response", {}).get("request_id") == bridge.pending
            ):
                if bridge.recorded is not None:
                    body["response"]["request_id"] = bridge.recorded
                out = json.dumps(body, ensure_ascii=False) + "\n"
                bridge.pending = None
                bridge.release.set()
            else:
                out = line
        if not write_all(child, out):
            break
    with bridge.lock:
        bridge.closed = True
        bridge.release.set()
    close_stdin(child)


def write_all(child, text):
    try:
        child.stdin.write(text)
        child.stdin.flush()
        return True
    except (BrokenPipeError, ValueError, OSError):
        return False


def close_stdin(child):
    try:
        child.stdin.close()
    except (BrokenPipeError, ValueError, OSError):
        pass


def main():
    delay = int(os.environ.get("BASTION_P7_APPROVAL_DELAY_MS", "0"))
    args = [sys.executable, REPLAY, "--fixture", FIXTURE, "--loop"] + sys.argv[1:]
    child = subprocess.Popen(
        args,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=None,
        text=True,
        encoding="utf-8",
        bufsize=1,
    )
    bridge = Bridge()
    pump = threading.Thread(target=pump_engine, args=(bridge, child), daemon=True)
    pump.start()
    while True:
        line = child.stdout.readline()
        if line == "":
            break
        try:
            body = json.loads(line)
        except ValueError:
            body = {}
        if is_ask(body):
            time.sleep(delay / 1000.0)
            with bridge.lock:
                bridge.recorded = body.get("request_id")
                fresh = str(uuid.uuid4())
                bridge.pending = fresh
                bridge.release.clear()
            body["request_id"] = fresh
            sys.stdout.write(json.dumps(body, ensure_ascii=False) + "\n")
            sys.stdout.flush()
            bridge.release.wait()
        else:
            sys.stdout.write(line)
            sys.stdout.flush()
    close_stdin(child)
    sys.exit(child.wait())


if __name__ == "__main__":
    main()
