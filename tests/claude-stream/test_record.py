#!/usr/bin/env python3
"""Tests for record.py, run with:

    python3 -m unittest discover -s tests/claude-stream -p 'test_*.py'
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RECORD = os.path.join(HERE, "record.py")
FAKE = os.path.join(HERE, "fake_agent.py")


def run_record(folder, scenario, timeout=None):
    scenario_path = os.path.join(folder, "scenario.json")
    with open(scenario_path, "w", encoding="utf-8") as handle:
        json.dump(scenario, handle)
    out = os.path.join(folder, "out")
    command = [sys.executable, RECORD, "--scenario", scenario_path, "--out", out]
    if timeout is not None:
        command += ["--timeout", str(timeout)]
    started = time.monotonic()
    proc = subprocess.run(command, capture_output=True, text=True, timeout=60)
    elapsed = time.monotonic() - started
    return proc, out, elapsed


def read_jsonl(path):
    with open(path, "r", encoding="utf-8") as handle:
        return [json.loads(line) for line in handle if line.strip()]


def frames_of(out, name):
    return read_jsonl(os.path.join(out, name + ".frames.jsonl"))


def sent_of(out, name):
    return read_jsonl(os.path.join(out, name + ".sent.jsonl"))


def result_of(out, name):
    with open(os.path.join(out, name + ".result.json"), "r", encoding="utf-8") as handle:
        return json.load(handle)


class RecorderTests(unittest.TestCase):
    def assert_gone(self, pid, timeout=5.0):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                return
            time.sleep(0.05)
        self.fail("process %d is still alive" % pid)

    def test_d01_send_and_result(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "one",
                "argv": [sys.executable, FAKE],
                "steps": [
                    {"send": {"type": "user", "text": "hi"}},
                    {"wait_for": {"where": {"type": "result"}, "timeout": 5}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            frames = frames_of(out, "one")
            self.assertEqual(len(frames), 4)
            self.assertEqual(
                [f["json"]["type"] for f in frames],
                ["system", "assistant", "assistant", "result"],
            )
            times = [f["t"] for f in frames]
            self.assertEqual(times, sorted(times))
            sent = sent_of(out, "one")
            self.assertEqual(len(sent), 1)
            self.assertEqual(sent[0]["line"], '{"type":"user","text":"hi"}')

    def test_d01_wait_for_counts_only_new_lines(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "two",
                "argv": [sys.executable, FAKE],
                "steps": [
                    {"send": {"type": "user", "text": "one"}},
                    {"wait_for": {"where": {"type": "result"}, "timeout": 5}},
                    {"send": {"type": "user", "text": "two"}},
                    {"wait_for": {"where": {"type": "result"}, "timeout": 5}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(len(frames_of(out, "two")), 7)

    def test_d01_dotted_path_and_star(self):
        child = (
            "import json, time\n"
            "print(json.dumps({'a': {'b': 'x'}}), flush=True)\n"
            "time.sleep(0.5)\n"
            "print(json.dumps({'a': {'b': 'y'}}), flush=True)\n"
            "time.sleep(5)\n"
        )
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "dotted",
                "argv": [sys.executable, "-c", child],
                "steps": [
                    {"wait_for": {"where": {"a.b": "x"}, "timeout": 5}},
                    {"wait_for": {"where": {"a.b": "*"}, "timeout": 5}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_d01_signal_int_then_interrupted(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "slow",
                "argv": [sys.executable, FAKE],
                "steps": [
                    {"wait_for": {"where": {"type": "system"}, "timeout": 5}},
                    {"send": {"type": "slow"}},
                    {"signal": "INT"},
                    {"wait_for": {"where": {"interrupted": True}, "timeout": 5}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            result = result_of(out, "slow")
            self.assertEqual(result["ended_by"], "exit")

    def test_d01_wait_for_never_true_fails(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "never",
                "argv": [sys.executable, FAKE, "--spawn-child"],
                "steps": [
                    {"wait_for": {"where": {"type": "never"}, "timeout": 0.5}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 1)
            result = result_of(out, "never")
            self.assertEqual(result["ended_by"], "error")
            self.assertEqual(result["failed_step"], 1)
            frames = frames_of(out, "never")
            child_pids = [f["json"]["pid"] for f in frames if f.get("json", {}).get("type") == "child"]
            self.assertEqual(len(child_pids), 1)
            self.assert_gone(child_pids[0])

    def test_d01_spawn_child_is_not_left_behind(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "child",
                "argv": [sys.executable, FAKE, "--spawn-child"],
                "steps": [
                    {"send": {"type": "user", "text": "hi"}},
                    {"wait_for": {"where": {"type": "result"}, "timeout": 5}},
                    {"close_stdin": True},
                    {"wait_exit": {"timeout": 5}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            frames = frames_of(out, "child")
            child_pids = [f["json"]["pid"] for f in frames if f.get("json", {}).get("type") == "child"]
            self.assertEqual(len(child_pids), 1)
            self.assert_gone(child_pids[0])

    def test_d01_send_takes_values_of_the_last_matched_frame(self):
        # Written by the lead with the `$last.` feature of `send`.
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "last",
                "argv": [sys.executable, FAKE],
                "steps": [
                    {"send": {"type": "user", "text": "hello"}},
                    {"wait_for": {"where": {"delta": "HELLO"}, "timeout": 10}},
                    {"send": {"type": "user", "text": "$last.delta", "list": ["$last.type", "plain"]}},
                    {"wait_for": {"where": {"type": "result"}, "timeout": 10}},
                    {"send": {"type": "user", "text": "$last.no.such.key"}},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 1, proc.stderr)
            sent = sent_of(out, "last")
            self.assertEqual(json.loads(sent[1]["line"]), {"type": "user", "text": "HELLO", "list": ["assistant", "plain"]})
            self.assertEqual(len(sent), 2, "the send with a missing key was not written")
            self.assertEqual(result_of(out, "last")["failed_step"], 5)

    def test_d01_non_json_line_is_text(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "text",
                "argv": [sys.executable, FAKE],
                "steps": [
                    {"send": "hello"},
                    {"sleep": 0.5},
                ],
            }
            proc, out, _ = run_record(folder, scenario)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            frames = frames_of(out, "text")
            texts = [f["text"] for f in frames if "text" in f]
            self.assertIn("not json", texts)
            for frame in frames:
                self.assertTrue("json" in frame or "text" in frame)

    def test_d01_run_timeout(self):
        with tempfile.TemporaryDirectory() as folder:
            scenario = {
                "name": "slowrun",
                "argv": [sys.executable, FAKE],
                "steps": [{"sleep": 30}],
            }
            proc, out, elapsed = run_record(folder, scenario, timeout=1)
            self.assertEqual(proc.returncode, 1)
            self.assertLess(elapsed, 5.0)
            self.assertEqual(result_of(out, "slowrun")["ended_by"], "timeout")


if __name__ == "__main__":
    unittest.main()
