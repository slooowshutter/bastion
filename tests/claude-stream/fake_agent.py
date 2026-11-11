#!/usr/bin/env python3
"""A stand-in for the real Claude stream agent.

Reads JSON lines from stdin and writes JSON lines to stdout, flushed after
each line. It has no knowledge of the real flags or frames: it only makes the
shapes that the recorder tests need.
"""

import argparse
import json
import signal
import subprocess
import sys
import time

_interrupted = False


def _on_int(signum, frame):
    global _interrupted
    _interrupted = True


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def handle_user(text):
    emit({"type": "assistant", "delta": text.upper()})
    time.sleep(0.05)
    emit({"type": "assistant", "delta": "!"})
    time.sleep(0.05)
    emit({"type": "result", "ok": True})


def handle_slow():
    global _interrupted
    tick = 0
    while not _interrupted:
        tick += 1
        emit({"type": "assistant", "delta": "tick %d" % tick})
        for _ in range(10):
            if _interrupted:
                break
            time.sleep(0.01)
    _interrupted = False
    emit({"type": "result", "interrupted": True})


def main(argv=None):
    parser = argparse.ArgumentParser(description="A stand-in for the Claude stream agent.")
    parser.add_argument("--spawn-child", action="store_true")
    args = parser.parse_args(argv)

    signal.signal(signal.SIGINT, _on_int)

    emit({"type": "system", "subtype": "init"})

    child = None
    if args.spawn_child:
        child = subprocess.Popen(["sleep", "600"])
        emit({"type": "child", "pid": child.pid})

    for line in sys.stdin:
        line = line.rstrip("\n").rstrip("\r")
        try:
            message = json.loads(line)
        except ValueError:
            sys.stdout.write("not json\n")
            sys.stdout.flush()
            continue

        if not isinstance(message, dict):
            sys.stdout.write("not json\n")
            sys.stdout.flush()
        elif message.get("type") == "user":
            handle_user(str(message.get("text", "")))
        elif message.get("type") == "slow":
            handle_slow()

    return 0


if __name__ == "__main__":
    sys.exit(main())
