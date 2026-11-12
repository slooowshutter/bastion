#!/usr/bin/env python3
"""Record a JSON-RPC agent on stdio, driven by a scenario.

For `codex app-server` (test 11 of ARCHITECTURE.md section 16), and used by
tests/opencode-acp/record.py for `opencode acp`. Both speak JSON-RPC, one
message for each line. Python 3, no dependency.

    record.py --scenario <file.json> --out <folder> [--work <folder>] [--timeout 300]

The scenario starts one process or several (a resume needs two), sends the
lines that it asks for, and records every line of stdout with the time since
the start of the run. The files in --out:

    <name>.frames.jsonl   one line for each line of stdout: {t, n, p, json}
    <name>.sent.jsonl     one line for each send:           {t, step, p, line}
    <name>.stderr.txt     everything of stderr
    <name>.result.json    what was asked and what happened

`p` is the number of the process, from 1.

A scenario:

    {"name": "text",
     "asked": "one sentence for the result file",
     "argv": ["codex", "app-server"], "env": {}, "cwd": "${work}",
     "setup": ["git init -q ."],          shell lines, run in ${work} first
     "answer": [{"where": {"method": "x/requestApproval"},
                 "result": {"decision": "accept"}}],
     "steps": [...]}

`answer` is for a request of the agent that can come at any time, and more
than once: each frame that matches gets `result` back under its `id`, at
once. Such a line has the step 0 in the sent file.

Steps (one key each):

    {"start": {}}                          start the process (argv, cwd and
                                           env of the scenario, or its own)
    {"send": {...}}                        one JSON line
    {"wait_for": {"where": {"id": 1}, "timeout": 60,
                  "save": {"thread": "result.thread.id"}}}
    {"sleep": 1.5}
    {"shell": "git log --oneline"}         run in ${work}; kept in the result
    {"stop": {"timeout": 10}}              close stdin, wait, then SIGTERM
    {"note": "text"}                       kept in the result

`where` maps a key path to a value; "*" is any value, and a path that ends
in "?" must be absent. A `wait_for` looks at the frames after the one that
the last `wait_for` matched, so nothing is skipped between two steps; with
"anywhere": true it looks at every frame of the process.

Strings hold `${name}`: `work`, a name that a `save` set, or `last.<path>`
for the frame that the last `wait_for` matched. A string that is only one
`${...}` takes the value with its type (an ID that is a number stays one).
"""

import argparse
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

STEP_KEYS = ("start", "send", "wait_for", "sleep", "shell", "stop", "note")
VAR = re.compile(r"\$\{([^}]+)\}")


class StepFailed(Exception):
    pass


def dig(obj, path):
    """The value at a dotted path, and if it was there."""
    current = obj
    for part in path.split("."):
        if isinstance(current, dict) and part in current:
            current = current[part]
        elif isinstance(current, list) and part.isdigit() and int(part) < len(current):
            current = current[int(part)]
        else:
            return None, False
    return current, True


def matches(obj, where):
    if not isinstance(obj, dict):
        return False
    for path, want in where.items():
        if path.endswith("?"):
            if dig(obj, path[:-1])[1]:
                return False
            continue
        value, found = dig(obj, path)
        if not found or (want != "*" and value != want):
            return False
    return True


class Recorder:
    def __init__(self, scenario, out_dir, work, timeout):
        self.scenario = scenario
        self.out_dir = out_dir
        self.timeout = timeout
        self.name = scenario["name"]
        self.vars = {"work": work}
        self.last = None
        self.frames = []          # (p, json or None)
        self.cond = threading.Condition()
        self.cursor = 0
        self.proc = None
        self.p = 0
        self.done = {}            # p -> stdout ended
        self.exits = []
        self.shells = []
        self.notes = []
        self.t0 = None
        self.threads = []
        self.write_lock = threading.Lock()

    # ---- values ---------------------------------------------------------

    def lookup(self, name):
        if name.startswith("last."):
            value, found = dig(self.last or {}, name[5:])
            if not found:
                raise StepFailed("the last matched frame has no " + name[5:])
            return value
        if name not in self.vars:
            raise StepFailed("no value named " + name)
        return self.vars[name]

    def fill(self, value):
        if isinstance(value, dict):
            return {key: self.fill(item) for key, item in value.items()}
        if isinstance(value, list):
            return [self.fill(item) for item in value]
        if isinstance(value, str):
            whole = VAR.fullmatch(value)
            if whole:
                return self.lookup(whole.group(1))
            return VAR.sub(lambda m: str(self.lookup(m.group(1))), value)
        return value

    def now(self):
        return round(time.monotonic() - self.t0, 3)

    # ---- the run --------------------------------------------------------

    def run(self):
        os.makedirs(self.out_dir, exist_ok=True)
        base = os.path.join(self.out_dir, self.name)
        self.frames_file = open(base + ".frames.jsonl", "w", encoding="utf-8")
        self.sent_file = open(base + ".sent.jsonl", "w", encoding="utf-8")
        self.stderr_file = open(base + ".stderr.txt", "wb")
        self.t0 = time.monotonic()
        self.deadline = self.t0 + self.timeout
        failed_step, error = None, None
        i = 0
        try:
            self.setup()
            for i, step in enumerate(self.scenario.get("steps", []), start=1):
                if time.monotonic() >= self.deadline:
                    raise StepFailed("the run reached its --timeout")
                self.step(i, step)
        except StepFailed as exc:
            failed_step, error = i, str(exc)
        except KeyboardInterrupt:
            failed_step, error = i, "interrupted"
        finally:
            self.stop_process(3)
            for thread in self.threads:
                thread.join(timeout=2)
            for handle in (self.frames_file, self.sent_file, self.stderr_file):
                handle.close()
            self.write_result(failed_step, error)
        return 0 if error is None else 1

    def setup(self):
        work = self.vars["work"]
        lines = self.scenario.get("setup")
        if lines is None:
            os.makedirs(work, exist_ok=True)
            return
        marker = os.path.join(work, ".pw-recorder")
        if os.path.exists(work) and os.listdir(work):
            # Only a folder that an earlier run of this recorder made is emptied.
            if not os.path.exists(marker):
                raise StepFailed("the work folder is not empty and not of this recorder: " + work)
            shutil.rmtree(work)
        os.makedirs(work, exist_ok=True)
        open(marker, "w").close()
        for line in lines:
            done = subprocess.run(self.fill(line), shell=True, cwd=work, capture_output=True, text=True)
            if done.returncode != 0:
                raise StepFailed("setup failed: %s: %s" % (line, done.stderr.strip()))

    def step(self, i, step):
        keys = [k for k in STEP_KEYS if k in step]
        if len(keys) != 1:
            raise StepFailed("step %d has %d known keys" % (i, len(keys)))
        key = keys[0]
        body = step[key]
        if key == "start":
            self.start_process(body or {})
        elif key == "send":
            self.send(i, body)
        elif key == "wait_for":
            self.wait_for(body)
        elif key == "sleep":
            time.sleep(max(0, min(body, self.deadline - time.monotonic())))
        elif key == "shell":
            line = self.fill(body)
            done = subprocess.run(line, shell=True, cwd=self.vars["work"], capture_output=True, text=True)
            self.shells.append({"t": self.now(), "step": i, "shell": line, "status": done.returncode,
                                "stdout": done.stdout[-4000:], "stderr": done.stderr[-2000:]})
        elif key == "stop":
            self.stop_process((body or {}).get("timeout", 10))
        elif key == "note":
            self.notes.append(body)

    def start_process(self, body):
        if self.proc is not None and self.proc.poll() is None:
            raise StepFailed("start while a process runs")
        argv = self.fill(body.get("argv", self.scenario["argv"]))
        cwd = self.fill(body.get("cwd", self.scenario.get("cwd", "${work}")))
        env = os.environ.copy()
        env.update(self.fill(self.scenario.get("env", {})))
        env.update(self.fill(body.get("env", {})))
        self.p += 1
        with self.cond:
            self.done[self.p] = False
            self.cursor = len(self.frames)
        try:
            self.proc = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                         stderr=subprocess.PIPE, env=env, cwd=cwd, start_new_session=True)
        except OSError as exc:
            raise StepFailed("cannot start %s: %s" % (argv[0], exc))
        self.argv = argv
        for target in (self.read_stdout, self.read_stderr):
            thread = threading.Thread(target=target, args=(self.proc, self.p), daemon=True)
            thread.start()
            self.threads.append(thread)

    def read_stdout(self, proc, p):
        try:
            for raw in iter(proc.stdout.readline, b""):
                line = raw.decode("utf-8", "replace").rstrip("\r\n")
                t = self.now()
                try:
                    value = json.loads(line)
                    entry = {"json": value}
                except ValueError:
                    value = None
                    entry = {"text": line}
                with self.cond:
                    self.frames.append((p, value))
                    self.write(self.frames_file, dict({"t": t, "n": len(self.frames), "p": p}, **entry))
                    self.cond.notify_all()
                for rule in self.scenario.get("answer", []):
                    if value is not None and "id" in value and matches(value, rule["where"]):
                        answer = {"id": value["id"], "result": rule["result"]}
                        if "jsonrpc" in value:
                            answer = dict({"jsonrpc": value["jsonrpc"]}, **answer)
                        try:
                            self.write_line(proc, 0, p, json.dumps(answer, ensure_ascii=False, separators=(",", ":")))
                        except (BrokenPipeError, ValueError, OSError):
                            pass
                        break
        finally:
            with self.cond:
                self.done[p] = True
                self.cond.notify_all()

    def read_stderr(self, proc, p):
        data = proc.stderr.read()
        with self.cond:
            self.stderr_file.write(data)
            self.stderr_file.flush()

    def send(self, i, payload):
        if self.proc is None or self.proc.poll() is not None:
            raise StepFailed("send with no running process")
        line = payload if isinstance(payload, str) else json.dumps(
            self.fill(payload), ensure_ascii=False, separators=(",", ":"))
        try:
            self.write_line(self.proc, i, self.p, line)
        except (BrokenPipeError, ValueError, OSError):
            raise StepFailed("send after the process ended")

    def write_line(self, proc, step, p, line):
        with self.write_lock:
            t = self.now()
            proc.stdin.write((line + "\n").encode("utf-8"))
            proc.stdin.flush()
            self.write(self.sent_file, {"t": t, "step": step, "p": p, "line": line})

    def wait_for(self, body):
        where = self.fill(body["where"])
        end = min(time.monotonic() + body.get("timeout", 60), self.deadline)
        with self.cond:
            idx = self.cursor
            if body.get("anywhere"):
                idx = next((n for n, (p, _) in enumerate(self.frames) if p == self.p), len(self.frames))
            while True:
                while idx < len(self.frames):
                    p, value = self.frames[idx]
                    idx += 1
                    if p == self.p and matches(value, where):
                        self.last = value
                        if not body.get("anywhere"):
                            self.cursor = idx
                        for name, path in body.get("save", {}).items():
                            found_value, found = dig(value, path)
                            if not found:
                                raise StepFailed("the matched frame has no " + path)
                            self.vars[name] = found_value
                        return
                if self.done.get(self.p) and self.proc.poll() is not None:
                    raise StepFailed("the process ended before wait_for matched %s" % json.dumps(where))
                left = end - time.monotonic()
                if left <= 0:
                    raise StepFailed("wait_for ran out of time: %s" % json.dumps(where))
                self.cond.wait(min(left, 0.5))

    def stop_process(self, timeout):
        proc = self.proc
        if proc is None:
            return
        how = "exit"
        if proc.poll() is None:
            how = "stdin closed"
            try:
                proc.stdin.close()
            except OSError:
                pass
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                how = "SIGTERM"
                for sig in (signal.SIGTERM, signal.SIGKILL):
                    try:
                        os.killpg(proc.pid, sig)
                    except OSError:
                        pass
                    try:
                        proc.wait(timeout=3)
                        break
                    except subprocess.TimeoutExpired:
                        how = "SIGKILL"
        else:
            how = "ended by itself"
        try:
            os.killpg(proc.pid, signal.SIGTERM)   # children that outlived it
        except OSError:
            pass
        self.exits.append({"p": self.p, "t": self.now(), "status": proc.returncode, "ended_by": how})
        self.proc = None

    # ---- the result -----------------------------------------------------

    def write_result(self, failed_step, error):
        kinds = {}
        for _, value in self.frames:
            kinds[kind_of(value)] = kinds.get(kind_of(value), 0) + 1
        result = {
            "name": self.name,
            "asked": self.scenario.get("asked"),
            "argv": getattr(self, "argv", self.scenario.get("argv")),
            "work": self.vars["work"],
            "ok": error is None,
            "failed_step": failed_step,
            "error": error,
            "processes": self.exits,
            "frames": len(self.frames),
            "kinds": dict(sorted(kinds.items())),
            "saved": {k: v for k, v in self.vars.items() if k != "work"},
            "shell": self.shells,
            "notes": self.notes,
            "seconds": self.now(),
        }
        with open(os.path.join(self.out_dir, self.name + ".result.json"), "w", encoding="utf-8") as handle:
            json.dump(result, handle, ensure_ascii=False, indent=1)
            handle.write("\n")

    @staticmethod
    def write(handle, obj):
        handle.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
        handle.flush()


def kind_of(value):
    """The kind of one JSON-RPC line of the agent, for the count in the result."""
    if not isinstance(value, dict):
        return "(not JSON)"
    if "method" in value:
        name = value["method"]
        update, found = dig(value, "params.update.sessionUpdate")   # ACP
        if found:
            name += " " + str(update)
        return ("request " if "id" in value else "notification ") + name
    if "error" in value:
        return "error response"
    return "response"


def main(argv=None):
    parser = argparse.ArgumentParser(description="Record a JSON-RPC agent on stdio.")
    parser.add_argument("--scenario", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--work", help="the folder of the run, ${work} (default /tmp/pw-p5rec/<name>)")
    parser.add_argument("--timeout", type=float, default=300.0)
    args = parser.parse_args(argv)
    try:
        with open(args.scenario, encoding="utf-8") as handle:
            scenario = json.load(handle)
    except (OSError, ValueError) as exc:
        print("cannot read scenario: %s" % (exc,), file=sys.stderr)
        return 2
    work = args.work or os.path.join("/tmp/pw-p5rec", scenario["name"])
    return Recorder(scenario, args.out, os.path.realpath(work), args.timeout).run()


if __name__ == "__main__":
    sys.exit(main())
