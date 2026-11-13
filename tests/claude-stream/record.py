#!/usr/bin/env python3
"""Record a child process driven by a scenario.

Starts the command of the scenario with pipes, sends the lines that the
scenario asks for, and records every line of stdout and stderr with the time
since the start. The output files live in --out:

    <name>.frames.jsonl   one line for each line of stdout
    <name>.sent.jsonl     one line for each send
    <name>.stderr.txt     everything of stderr
    <name>.result.json    the summary of the run
"""

import argparse
import json
import os
import signal
import subprocess
import sys
import threading
import time

STEP_KEYS = ("send", "wait_for", "sleep", "signal", "close_stdin", "wait_exit")


class OverallTimeout(Exception):
    """The whole run reached its --timeout."""


class StepFailed(Exception):
    """A step did not finish, so the run stops."""

    def __init__(self, message):
        super().__init__(message)
        self.message = message


class Recorder:
    def __init__(self, scenario, out_dir, timeout):
        self.scenario = scenario
        self.out_dir = out_dir
        self.timeout = timeout
        self.name = scenario["name"]
        self.frames = []
        self.frames_cond = threading.Condition()
        self.stdout_done = False
        self.start = None
        self.proc = None
        self.frames_file = None
        self.sent_file = None
        self.stderr_file = None
        self.readers = []

    def run(self):
        os.makedirs(self.out_dir, exist_ok=True)
        self.frames_file = open(
            os.path.join(self.out_dir, self.name + ".frames.jsonl"), "w", encoding="utf-8"
        )
        self.sent_file = open(
            os.path.join(self.out_dir, self.name + ".sent.jsonl"), "w", encoding="utf-8"
        )
        self.stderr_file = open(
            os.path.join(self.out_dir, self.name + ".stderr.txt"), "wb"
        )

        env = os.environ.copy()
        env.update(self.scenario.get("env", {}))
        cwd = self.scenario.get("cwd")

        started = False
        failed_step = None
        error = None
        ended_by = "exit"
        natural = None

        i = 0
        self.start = time.monotonic()
        deadline = self.start + self.timeout
        try:
            self.proc = subprocess.Popen(
                self.scenario["argv"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env=env,
                cwd=cwd,
                start_new_session=True,
            )
            started = True
            self._start_readers()

            cursor = 0
            for i, step in enumerate(self.scenario.get("steps", []), start=1):
                if time.monotonic() >= deadline:
                    raise OverallTimeout()
                cursor = self._run_step(i, step, cursor, deadline)
        except OverallTimeout:
            ended_by = "timeout"
            error = "timeout"
        except StepFailed as exc:
            ended_by = "error"
            failed_step = i
            error = exc.message
        except KeyboardInterrupt:
            ended_by = "error"
            error = "interrupted"
        finally:
            if started:
                natural = self.proc.poll()
            self._cleanup(started)
            if started and natural is None and self.proc.returncode is not None:
                if self.proc.returncode >= 0:
                    natural = self.proc.returncode
            exit_status = natural
            seconds = round(time.monotonic() - self.start, 3)
            self._close_files()
            self._write_result(
                exit_status=exit_status,
                ended_by=ended_by,
                failed_step=failed_step,
                error=error,
                seconds=seconds,
            )

        return 0 if ended_by == "exit" and failed_step is None else 1

    def _start_readers(self):
        out = threading.Thread(target=self._read_stdout, daemon=True)
        err = threading.Thread(target=self._read_stderr, daemon=True)
        self.readers = [out, err]
        out.start()
        err.start()

    def _read_stdout(self):
        try:
            for raw in iter(self.proc.stdout.readline, b""):
                line = raw.decode("utf-8", "replace").rstrip("\n").rstrip("\r")
                t = round(time.monotonic() - self.start, 3)
                try:
                    value = json.loads(line)
                    kind = "json"
                except ValueError:
                    value = line
                    kind = "text"
                with self.frames_cond:
                    n = len(self.frames) + 1
                    self.frames.append({"t": t, "n": n, "kind": kind, "value": value})
                    if kind == "json":
                        self._write_jsonl(self.frames_file, {"t": t, "n": n, "json": value})
                    else:
                        self._write_jsonl(self.frames_file, {"t": t, "n": n, "text": value})
                    self.frames_cond.notify_all()
        finally:
            with self.frames_cond:
                self.stdout_done = True
                self.frames_cond.notify_all()

    def _read_stderr(self):
        data = self.proc.stderr.read()
        self.stderr_file.write(data)
        self.stderr_file.flush()

    def _run_step(self, i, step, cursor, deadline):
        keys = [k for k in STEP_KEYS if k in step]
        if len(keys) != 1:
            raise StepFailed("step %d has %d known keys" % (i, len(keys)))
        key = keys[0]

        if key == "send":
            self._do_send(i, step["send"])
        elif key == "wait_for":
            cfg = step["wait_for"]
            self._wait_for(cfg["where"], cfg["timeout"], cursor, deadline)
        elif key == "sleep":
            self._sleep(step["sleep"], deadline)
        elif key == "signal":
            self._signal(step["signal"])
        elif key == "close_stdin":
            if step["close_stdin"]:
                self._close_stdin()
        elif key == "wait_exit":
            self._wait_exit(step["wait_exit"]["timeout"], deadline)

        with self.frames_cond:
            return len(self.frames)

    def _do_send(self, i, payload):
        if self.proc.poll() is not None:
            raise StepFailed("send after the process ended")
        if isinstance(payload, str):
            line = payload
        else:
            line = json.dumps(self._fill(payload), ensure_ascii=False, separators=(",", ":"))
        t = round(time.monotonic() - self.start, 3)
        try:
            self.proc.stdin.write((line + "\n").encode("utf-8"))
            self.proc.stdin.flush()
        except (BrokenPipeError, ValueError, OSError):
            raise StepFailed("send after the process ended")
        self._write_jsonl(self.sent_file, {"t": t, "step": i, "line": line})

    def _fill(self, value):
        """A string value "$last.<key path>" in a `send` object becomes the
        value at that path in the frame that the last `wait_for` matched.
        (Added by the lead: an answer to a permission request must hold the
        ID of the request.)"""
        if isinstance(value, dict):
            return {key: self._fill(item) for key, item in value.items()}
        if isinstance(value, list):
            return [self._fill(item) for item in value]
        if isinstance(value, str) and value.startswith("$last."):
            current = getattr(self, "last_match", None)
            for part in value[len("$last."):].split("."):
                if not isinstance(current, dict) or part not in current:
                    raise StepFailed("the last matched frame has no " + value[len("$last."):])
                current = current[part]
            return current
        return value

    def _wait_for(self, where, timeout, cursor, deadline):
        end = time.monotonic() + timeout
        idx = cursor
        with self.frames_cond:
            while True:
                while idx < len(self.frames):
                    frame = self.frames[idx]
                    idx += 1
                    if frame["kind"] == "json" and self._match(frame["value"], where):
                        # Kept for a later `send` that answers this frame.
                        self.last_match = frame["value"]
                        return
                now = time.monotonic()
                if now >= deadline:
                    raise OverallTimeout()
                if now >= end:
                    raise StepFailed("wait_for ran out of time")
                if self.stdout_done and self.proc.poll() is not None:
                    raise StepFailed("process ended before wait_for matched")
                wait = min(end, deadline) - now
                self.frames_cond.wait(wait if wait > 0 else 0.01)

    def _match(self, obj, where):
        if not isinstance(obj, dict):
            return False
        for path, want in where.items():
            current = obj
            for part in path.split("."):
                if isinstance(current, dict) and part in current:
                    current = current[part]
                else:
                    current = None
                    break
            else:
                if want == "*" or current == want:
                    continue
            return False
        return True

    def _sleep(self, seconds, deadline):
        end = min(time.monotonic() + seconds, deadline)
        while True:
            now = time.monotonic()
            if now >= deadline:
                raise OverallTimeout()
            if now >= end:
                return
            time.sleep(min(end - now, 0.05))

    def _signal(self, name):
        try:
            sig = {"INT": signal.SIGINT, "TERM": signal.SIGTERM}[name]
        except KeyError:
            raise StepFailed("unknown signal %r" % (name,))
        try:
            os.kill(self.proc.pid, sig)
        except ProcessLookupError:
            raise StepFailed("signal after the process ended")

    def _close_stdin(self):
        try:
            self.proc.stdin.close()
        except OSError:
            pass

    def _wait_exit(self, timeout, deadline):
        end = min(time.monotonic() + timeout, deadline)
        while True:
            if self.proc.poll() is not None:
                return
            now = time.monotonic()
            if now >= deadline:
                raise OverallTimeout()
            if now >= end:
                raise StepFailed("wait_exit ran out of time")
            time.sleep(min(end - now, 0.05))

    def _cleanup(self, started):
        if started:
            try:
                os.killpg(self.proc.pid, signal.SIGTERM)
            except (ProcessLookupError, PermissionError, OSError):
                pass
            try:
                self.proc.wait(timeout=3)
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(self.proc.pid, signal.SIGKILL)
                except (ProcessLookupError, PermissionError, OSError):
                    pass
                try:
                    self.proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    pass
        for thread in self.readers:
            thread.join(timeout=2)
        if self.proc is not None:
            for stream in (self.proc.stdout, self.proc.stderr, self.proc.stdin):
                try:
                    if stream is not None:
                        stream.close()
                except OSError:
                    pass

    def _close_files(self):
        for handle in (self.frames_file, self.sent_file, self.stderr_file):
            try:
                handle.flush()
                handle.close()
            except (OSError, ValueError):
                pass

    def _write_result(self, exit_status, ended_by, failed_step, error, seconds):
        result = {
            "name": self.name,
            "argv": self.scenario["argv"],
            "exit_status": exit_status,
            "ended_by": ended_by,
            "failed_step": failed_step,
            "error": error,
            "frames": len(self.frames),
            "seconds": seconds,
        }
        path = os.path.join(self.out_dir, self.name + ".result.json")
        with open(path, "w", encoding="utf-8") as handle:
            json.dump(result, handle, ensure_ascii=False)
            handle.write("\n")

    @staticmethod
    def _write_jsonl(handle, obj):
        handle.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
        handle.flush()


def main(argv=None):
    parser = argparse.ArgumentParser(description="Record a child process of a scenario.")
    parser.add_argument("--scenario", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--timeout", type=float, default=300.0)
    args = parser.parse_args(argv)

    try:
        with open(args.scenario, "r", encoding="utf-8") as handle:
            scenario = json.load(handle)
    except (OSError, ValueError) as exc:
        print("cannot read scenario: %s" % (exc,), file=sys.stderr)
        return 2

    recorder = Recorder(scenario, args.out, args.timeout)
    return recorder.run()


if __name__ == "__main__":
    sys.exit(main())
