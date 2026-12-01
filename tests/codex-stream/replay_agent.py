#!/usr/bin/env python3
"""Plays one recorded scenario of tests/fixtures/codex-stream as if it were
`codex app-server` on stdio. For the tests of the engine: no real agent runs,
and no usage is spent. tests/opencode-acp/replay_agent.py uses the same code
for `opencode acp`.

    replay_agent.py --fixture <name> [--process N] [--loop] [--die-after N] [--deaf] [--hub-ready] [--only-hub] [flags of the agent...]

It walks the recording in the order of its times. At a line that the
recorder sent, it reads stdin until the host sends the same kind of line (a
request or a notification with the same method, or the answer to the same
request of the agent). At a frame, it prints the frame. What differs from
the recording:

- The `id` of the answer to a request of the host is the one that the host
  really sent. The IDs of threads, turns and items are the recorded ones.
- A request of the host that the recording does not have at that place gets
  the recorded answer to the same method if any scenario step has one, else
  the JSON-RPC error -32601. A notification that is not expected is ignored
  (and `initialized` is never waited for).
- With `--loop`, each new turn after the end of the recording (`turn/start`
  for Codex, `session/prompt` for ACP) gets the last recorded turn again.

`--process N` plays process N of a recording with several (`resume` has 2);
the default is 1. `--die-after N` exits with status 3 after N printed frames
(a crash). `--deaf` ignores the end of stdin and SIGTERM (a process that must
be killed). `--hub-ready` is for a host that waits for the hub entry before its
first turn (CONTRACTS-5.md 5.2 step 4): when the recording holds no start
notification `ready` of the MCP server `bastion` before its first `turn/start`,
the player prints one right after the answer to `thread/start` or
`thread/resume`. It is the one frame that is not of the recording. `--only-hub` drops
the start notifications of every MCP server other than `bastion` (the older
recordings hold those of the owner's servers, which a host that turns them
off must never see: CONTRACTS-5.md 5.8 rule 5). Other flags are accepted and
ignored. When BASTION_FAKE_ARGV names
a file, the arguments and the folder are written there as JSON, one line for
each start.
"""

import json
import os
import signal
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "..", "fixtures", "codex-stream")
LOOP_METHOD = "turn/start"
NEVER_WAITED = ("initialized",)


def kind(body):
    """request, notification or response."""
    if "method" in body:
        return "request" if "id" in body else "notification"
    return "response"


def load(fixtures, name, process):
    def lines(what):
        with open(os.path.join(fixtures, "%s.%s.jsonl" % (name, what)), encoding="utf-8") as f:
            return [json.loads(line) for line in f if line.strip()]

    sent = [("sent", e["t"], json.loads(e["line"])) for e in lines("sent") if e.get("p", 1) == process]
    frames = [("frame", e["t"], e["json"]) for e in lines("frames") if "json" in e and e.get("p", 1) == process]
    # A sent line and a frame at the same time: the frame first, because the
    # recorder sent a line right after the frame that it waited for. Two
    # kinds of frame can not come before a sent line of the same time: the
    # answer to that line, and `serverRequest/resolved` for an answer of the
    # host. They are moved behind it.
    events = sorted(sent + frames, key=lambda e: (e[1], e[0] == "sent"))
    for i in range(len(events)):
        what, t, body = events[i]
        if what != "sent" or "id" not in body:
            continue
        j = i
        while j > 0 and events[j - 1][0] == "frame" and events[j - 1][1] == t and caused_by(events[j - 1][2], body):
            events[j - 1], events[j] = events[j], events[j - 1]
            j -= 1
    return [(what, body) for what, _, body in events]


def only_hub(events):
    """The events without the start notifications of other MCP servers (--only-hub)."""
    return [(what, body) for what, body in events
            if not (what == "frame" and body.get("method") == "mcpServer/startupStatus/updated"
                    and body.get("params", {}).get("name") != "bastion")]


def with_hub_ready(events):
    """The events, with a `ready` of the server `bastion` after the thread
    answer when none comes before the first turn (--hub-ready)."""
    threads, out, done = set(), [], False
    for what, body in events:
        if what == "sent" and body.get("method") == "turn/start":
            done = True
        if (what == "frame" and not done and body.get("method") == "mcpServer/startupStatus/updated"
                and body.get("params", {}).get("name") == "bastion" and body["params"].get("status") == "ready"):
            return events
        if what == "sent" and body.get("method") in ("thread/start", "thread/resume"):
            threads.add(json.dumps(body.get("id")))
    for what, body in events:
        out.append((what, body))
        if what == "frame" and kind(body) == "response" and json.dumps(body.get("id")) in threads and "result" in body:
            threads.discard(json.dumps(body.get("id")))
            out.append(("frame", {"method": "mcpServer/startupStatus/updated",
                                  "params": {"threadId": body["result"].get("thread", {}).get("id"), "name": "bastion",
                                             "status": "ready", "error": None, "failureReason": None}}))
    return out


def caused_by(frame, sent):
    if kind(sent) == "request":
        return kind(frame) == "response" and frame.get("id") == sent["id"]
    return frame.get("method") == "serverRequest/resolved" and frame.get("params", {}).get("requestId") == sent["id"]


class Player:
    def __init__(self, events, die_after, deaf):
        self.events = events
        self.die_after = die_after
        self.deaf = deaf
        self.printed = 0
        self.ids = {}       # recorded id of a request of the host -> the one that it sent now
        self.answers = {}   # method -> the first recorded answer
        pending = {}
        for what, body in events:
            if what == "sent" and kind(body) == "request":
                pending[json.dumps(body["id"])] = body["method"]
            elif what == "frame" and kind(body) == "response":
                method = pending.pop(json.dumps(body.get("id")), None)
                if method is not None:
                    self.answers.setdefault(method, body)

    def emit(self, frame):
        sys.stdout.write(json.dumps(frame, ensure_ascii=False, separators=(",", ":")) + "\n")
        sys.stdout.flush()
        self.printed += 1
        if self.die_after is not None and self.printed >= self.die_after:
            os._exit(3)

    def read(self):
        while True:
            line = sys.stdin.readline()
            if line == "":
                if self.deaf:
                    while True:
                        time.sleep(3600)
                sys.exit(0)
            try:
                got = json.loads(line)
            except ValueError:
                continue
            if isinstance(got, dict):
                return got

    def unexpected(self, got):
        if kind(got) != "request":
            return
        answer = self.answers.get(got["method"])
        if answer is not None:
            self.emit(dict(answer, id=got["id"]))
        else:
            self.emit({"jsonrpc": "2.0", "id": got["id"],
                       "error": {"code": -32601, "message": "replay_agent.py: no recording of " + got["method"]}})

    def expect(self, body):
        """Reads until the host sends the line that the recorder sent here."""
        want = kind(body)
        if want == "notification" and body["method"] in NEVER_WAITED:
            return None
        while True:
            got = self.read()
            if kind(got) == want:
                if want == "response" and got.get("id") == body.get("id"):
                    return got
                if want != "response" and got.get("method") == body["method"]:
                    if want == "request":
                        self.ids[json.dumps(body["id"])] = got["id"]
                    return got
            self.unexpected(got)

    def play(self, events):
        for what, body in events:
            if what == "sent":
                self.expect(body)
            elif kind(body) == "response" and json.dumps(body.get("id")) in self.ids:
                self.emit(dict(body, id=self.ids[json.dumps(body["id"])]))
            else:
                self.emit(body)

    def after(self, loop, loop_method):
        """After the recording: answers, and with --loop the last turn again."""
        last = max((i for i, (what, body) in enumerate(self.events)
                    if what == "sent" and body.get("method") == loop_method), default=None)
        while True:
            got = self.read()
            if loop and last is not None and kind(got) == "request" and got["method"] == loop_method:
                self.ids[json.dumps(self.events[last][1]["id"])] = got["id"]
                self.play(self.events[last + 1:])
            else:
                self.unexpected(got)


def main(fixtures=FIXTURES, loop_method=LOOP_METHOD):
    args = sys.argv[1:]
    fixture, process, loop, die_after, deaf, hub_ready, hub_only = None, 1, False, None, False, False, False
    rest = []
    i = 0
    while i < len(args):
        if args[i] == "--fixture":
            fixture = args[i + 1]
            i += 2
        elif args[i] == "--process":
            process = int(args[i + 1])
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
        elif args[i] == "--hub-ready":
            hub_ready = True
            i += 1
        elif args[i] == "--only-hub":
            hub_only = True
            i += 1
        else:
            rest.append(args[i])
            i += 1
    if fixture is None:
        sys.exit("replay_agent.py: --fixture is needed")
    record = os.environ.get("BASTION_FAKE_ARGV")
    if record:
        with open(record, "a", encoding="utf-8") as f:
            f.write(json.dumps({"argv": rest, "cwd": os.getcwd()}) + "\n")
    if deaf:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
    events = load(fixtures, fixture, process)
    if hub_only:
        events = only_hub(events)
    if hub_ready:
        events = with_hub_ready(events)
    if not events:
        sys.exit("replay_agent.py: %s has no process %d" % (fixture, process))
    player = Player(events, die_after, deaf)
    player.play(events)
    player.after(loop, loop_method)


if __name__ == "__main__":
    main()
