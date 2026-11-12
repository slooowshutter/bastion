#!/usr/bin/env python3
"""Tests for replay_agent.py and record.py against the fixtures. No real
agent runs. Run with:

    python3 -m unittest discover -s tests/codex-stream -p 'test_*.py'
"""

import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import replay_agent  # noqa: E402

AGENT = os.path.join(HERE, "replay_agent.py")
RECORD = os.path.join(HERE, "record.py")
FIXTURES = os.path.join(HERE, "..", "fixtures", "codex-stream")
SCENARIOS = os.path.join(HERE, "scenarios")
TURN = "turn/start"


class Host:
    """A host of the stand-in, with a limit of time for the whole test."""

    def __init__(self, agent, *args):
        self.proc = subprocess.Popen([sys.executable, agent] + list(args), stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, text=True)
        self.timer = threading.Timer(30, self.proc.kill)
        self.timer.start()

    def send(self, body):
        self.proc.stdin.write(json.dumps(body) + "\n")
        self.proc.stdin.flush()

    def read(self):
        line = self.proc.stdout.readline()
        if line == "":
            raise AssertionError("the stand-in ended or the test ran out of time")
        return json.loads(line)

    def close(self):
        self.proc.stdin.close()
        status = self.proc.wait(timeout=10)
        self.timer.cancel()
        self.proc.stdout.close()
        return status


def fixtures(folder):
    return sorted(n[:-len(".result.json")] for n in os.listdir(folder) if n.endswith(".result.json"))


def processes(folder, name):
    with open(os.path.join(folder, name + ".frames.jsonl"), encoding="utf-8") as f:
        return sorted({json.loads(line).get("p", 1) for line in f if line.strip()})


class ReplayCase(unittest.TestCase):
    agent = AGENT
    folder = FIXTURES
    scenarios = SCENARIOS
    turn = TURN
    first = "text"

    def walk(self, host, events, shift=0):
        """Sends what the recorder sent (request IDs moved by `shift`) and
        checks every frame."""
        for what, body in events:
            if what == "sent":
                if replay_agent.kind(body) == "request":
                    body = dict(body, id=body["id"] + shift)
                host.send(body)
            else:
                got = host.read()
                if replay_agent.kind(body) == "response" and "error" not in body and got.get("id") != body.get("id"):
                    body = dict(body, id=body["id"] + shift)
                self.assertEqual(got, body)

    def test_every_recording_plays_back_frame_for_frame(self):
        for name in fixtures(self.folder):
            for process in processes(self.folder, name):
                with self.subTest(fixture=name, process=process):
                    events = replay_agent.load(self.folder, name, process)
                    host = Host(self.agent, "--fixture", name, "--process", str(process))
                    self.walk(host, events)
                    self.assertEqual(host.close(), 0)

    def test_the_answer_has_the_id_that_the_host_sent(self):
        events = replay_agent.load(self.folder, self.first, 1)
        host = Host(self.agent, "--fixture", self.first)
        self.walk(host, events, shift=1000)
        host.close()

    def test_a_request_that_is_not_in_the_recording_gets_an_error(self):
        host = Host(self.agent, "--fixture", self.first)
        host.send({"jsonrpc": "2.0", "id": 77, "method": "no/such/method"})
        got = host.read()
        self.assertEqual(got["id"], 77)
        self.assertEqual(got["error"]["code"], -32601)
        host.close()

    def test_loop_plays_the_last_turn_again(self):
        events = replay_agent.load(self.folder, self.first, 1)
        last = max(i for i, (what, body) in enumerate(events) if what == "sent" and body.get("method") == self.turn)
        host = Host(self.agent, "--fixture", self.first, "--loop")
        self.walk(host, events)
        for shift in (100, 200):
            self.walk(host, events[last:], shift=shift)
        host.close()

    def test_die_after_is_a_crash(self):
        host = Host(self.agent, "--fixture", self.first, "--die-after", "1")
        events = replay_agent.load(self.folder, self.first, 1)
        for what, body in events:
            if what == "frame":
                break
            host.send(body)
        host.read()
        self.assertEqual(host.proc.wait(timeout=10), 3)
        host.timer.cancel()
        host.proc.stdin.close()
        host.proc.stdout.close()

    def test_the_recorder_records_the_stand_in_as_the_real_agent(self):
        for name in fixtures(self.folder):
            path = os.path.join(self.scenarios, name + ".json")
            if not os.path.exists(path):
                continue    # a recording kept under another name
            with self.subTest(fixture=name):
                with open(path, encoding="utf-8") as f:
                    scenario = json.load(f)
                with open(os.path.join(self.folder, name + ".result.json"), encoding="utf-8") as f:
                    real = json.load(f)
                with tempfile.TemporaryDirectory() as folder:
                    # No setup and no shell: the stand-in needs no repository.
                    scenario.pop("setup", None)
                    steps, process = [], 0
                    for step in scenario["steps"]:
                        if "shell" in step or "sleep" in step:
                            continue
                        if "start" in step:
                            process += 1
                            step = {"start": {"argv": [sys.executable, self.agent, "--fixture", name,
                                                       "--process", str(process)], "cwd": folder}}
                        steps.append(step)
                    scenario["steps"] = steps
                    path = os.path.join(folder, "scenario.json")
                    with open(path, "w", encoding="utf-8") as f:
                        json.dump(scenario, f)
                    done = subprocess.run([sys.executable, RECORD, "--scenario", path, "--out", os.path.join(folder, "out"),
                                           "--work", os.path.join(folder, "work"), "--timeout", "60"],
                                          capture_output=True, text=True, timeout=120)
                    with open(os.path.join(folder, "out", name + ".result.json"), encoding="utf-8") as f:
                        result = json.load(f)
                    self.assertEqual((done.returncode, result["error"]), (0, None))
                    self.assertEqual(result["saved"], real["saved"])
                    for kind, count in result["kinds"].items():
                        self.assertLessEqual(count, real["kinds"][kind])


if __name__ == "__main__":
    unittest.main()
