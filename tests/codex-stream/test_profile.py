#!/usr/bin/env python3
"""The first step of card E62 (CONTRACTS-5.md 5.7): the sandbox profile of the
engine, run by the real `codex app-server` with no model and no cost.

The two checkers' scripts as one test. It needs the real `codex` (its
`command/exec` runs a command under the profile with no thread and no login),
so it is run by the suite, never by the gate:

    python3 -m unittest tests/codex-stream/test_profile.py

- The repository is under the home folder, outside every temp folder (5.7
  rule 4): `$PW_E62_WORK` when it is set, else `~/bastion-e62-<pid>`. It is
  removed at the end, unless `PW_E62_KEEP=1`. The files of "the home folder"
  that the sandbox must not write are in `$PW_E62_HOME` (default: `~`).
- `CODEX_HOME` is a scratch folder inside it (5.1: a thread writes a trust line
  into the config of the account; this test starts no thread all the same).
- The profile is the one that the engine builds: `sandbox_profile` of
  `engine/work/src/codex_profile.rs`, through the cargo test helper
  `e62_suite_profile` of `engine/work/tests/e62_profile.rs`. The engine's own
  host sequence (the checkpoint, the status, the diff, the file list and a
  restore) is the helper `e62_suite_host_sequence` of
  `engine/work/tests/e62_git_rules.rs`.

Not in it yet: the planted `.codex` and `.opencode` folders of 5.10 (cards E59
and E60 build the check that this would run), and `remove_nested_repo` (E59).
The two lists of 5.7 rule 8 are run here as the contract writes them, since
the code of E59 that runs them is not built yet.
"""

import json
import os
import queue
import shutil
import subprocess
import threading
import unittest
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
ENGINE = os.path.join(ROOT, "engine")
WAIT = 60


def sh(cwd, *args, check=True, env=None):
    done = subprocess.run(list(args), cwd=cwd, capture_output=True, text=True, env=env)
    if check and done.returncode != 0:
        raise AssertionError(f"{args} in {cwd}: {done.returncode}\n{done.stdout}\n{done.stderr}")
    return done


def git(cwd, *args, check=True):
    return sh(cwd, "git", *args, check=check, env=git_env())


def git_env():
    env = dict(os.environ)
    env.update({
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_AUTHOR_NAME": "E62",
        "GIT_AUTHOR_EMAIL": "e62@example.com",
        "GIT_COMMITTER_NAME": "E62",
        "GIT_COMMITTER_EMAIL": "e62@example.com",
    })
    return env


def cargo_helper(test_file, name, env):
    """Runs one helper test of the engine, which acts only with its variables."""
    full = dict(os.environ)
    full.update(env)
    done = subprocess.run(
        ["cargo", "test", "-q", "-p", "bastion-work", "--test", test_file, name, "--", "--exact", "--nocapture"],
        cwd=ENGINE, capture_output=True, text=True, env=full, timeout=1800)
    if done.returncode != 0:
        raise AssertionError(f"cargo helper {name} failed:\n{done.stdout}\n{done.stderr}")
    return done.stdout


class AppServer:
    """`codex app-server` with the flags of 5.1 that this test needs."""

    def __init__(self, cwd, codex_home, profile):
        env = {k: v for k, v in os.environ.items() if not k.startswith("CODEX_")}
        env["CODEX_HOME"] = codex_home
        argv = ["codex", "app-server", "-c", "notify=[]", "-c", "features.multi_agent=false",
                "-c", "features.apps=false", "-c", "features.plugins=false"]
        for value in profile:
            argv += ["-c", value]
        self.proc = subprocess.Popen(argv, cwd=cwd, env=env, stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.lines = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()
        self.next_id = 1

    def _read(self):
        for line in self.proc.stdout:
            self.lines.put(line)
        self.lines.put(None)

    def send(self, body):
        self.proc.stdin.write(json.dumps(body) + "\n")
        self.proc.stdin.flush()

    def request(self, method, params):
        ask = self.next_id
        self.next_id += 1
        self.send({"id": ask, "method": method, "params": params})
        while True:
            line = self.lines.get(timeout=WAIT)
            if line is None:
                raise AssertionError("codex app-server ended")
            message = json.loads(line)
            if message.get("id") == ask and "method" not in message:
                if "error" in message:
                    raise AssertionError(f"{method}: {message['error']}")
                return message["result"]

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=WAIT)
        self.proc.stdout.close()


class ProfileTest(unittest.TestCase):

    def setUp(self):
        if shutil.which("codex") is None:
            self.fail("this suite test needs the real codex in the PATH")
        self.work = os.environ.get("PW_E62_WORK") or os.path.join(os.path.expanduser("~"), f"bastion-e62-{os.getpid()}")
        self.work = os.path.realpath(self.work)
        for temp in ["/tmp", "/private/tmp", os.path.realpath(os.environ.get("TMPDIR", "/tmp"))]:
            self.assertFalse(self.work.startswith(temp.rstrip("/") + "/"), f"{self.work} is under {temp}")
        os.makedirs(self.work)
        self.repo = os.path.join(self.work, "repo")
        self.wt = os.path.join(self.work, "wt")
        self.marker = os.path.join(self.work, "marker")
        self.home = os.environ.get("PW_E62_HOME") or os.path.expanduser("~")
        self.home_target = os.path.join(self.home, f".bastion-e62-target-{uuid.uuid4().hex}")
        os.makedirs(self.repo)
        git(self.repo, "init", "-q", "-b", "main")
        with open(os.path.join(self.repo, "README.md"), "w") as f:
            f.write("A repository of the E62 suite test.\n")
        git(self.repo, "add", "README.md")
        git(self.repo, "commit", "-q", "-m", "first")
        git(self.repo, "worktree", "add", "-q", "-b", "work", self.wt)
        git(self.repo, "update-ref", "refs/bastion/cp/ws/1", "HEAD")
        os.makedirs(os.path.join(self.repo, "data"))
        os.symlink(os.path.join(self.repo, "data"), os.path.join(self.wt, "data"))
        with open(os.path.join(self.repo, ".git", "info", "exclude"), "a") as f:
            f.write("/data\n")
        with open(self.home_target, "w") as f:
            f.write("the owner's\n")
        os.symlink(self.home_target, os.path.join(self.wt, "homelink"))
        with open(os.path.join(self.repo, ".git", "info", "exclude"), "a") as f:
            f.write("/homelink\n")
        self.codex_home = os.path.join(self.work, "codex-home")
        os.makedirs(self.codex_home)

    def tearDown(self):
        if os.path.exists(self.home_target):
            os.remove(self.home_target)
        if os.environ.get("PW_E62_KEEP") != "1" and os.path.isdir(self.work):
            shutil.rmtree(self.work)

    def profile(self):
        out = os.path.join(self.work, "profile.json")
        cargo_helper("e62_profile", "e62_suite_profile", {
            "BASTION_E62_PROFILE_OUT": out,
            "BASTION_E62_WORKSPACE": self.wt,
            "BASTION_E62_SHARED": "data",
            "BASTION_E62_KIND": "git",
        })
        with open(out) as f:
            profile = json.load(f)
        self.assertEqual(len(profile), 3)
        table = profile[0]
        gitdir = os.path.realpath(git(self.wt, "rev-parse", "--absolute-git-dir").stdout.strip())
        common = os.path.realpath(git(self.wt, "rev-parse", "--path-format=absolute", "--git-common-dir").stdout.strip())
        for entry in [f'"{common}/refs/bastion" = "read"', f'"{gitdir}/info" = "read"',
                      f'"{os.path.realpath(os.path.join(self.repo, "data"))}" = "write"']:
            self.assertIn(entry, table)
        self.assertNotIn("\n", table)
        return profile, gitdir, common

    def test_the_profile_of_the_engine(self):
        profile, gitdir, common = self.profile()
        server = AppServer(self.wt, self.codex_home, profile)
        try:
            server.request("initialize", {"clientInfo": {"name": "bastion-e62", "title": "Bastion E62", "version": "0"}})
            server.send({"method": "initialized"})

            def run(command):
                return server.request("command/exec", {"command": ["/bin/sh", "-c", command], "cwd": self.wt,
                                                       "timeoutMs": 30000})

            # The pass list: a commit needs no approval.
            who = "-c user.name=E62 -c user.email=e62@example.com"
            for command in [
                f"echo a > a.txt && git add a.txt && git {who} commit -q -m one",
                f"echo b > b.txt && git add b.txt && git {who} commit -q -m two",
                f"echo c >> a.txt && git {who} stash -q && git stash pop -q && git checkout -q -- a.txt",
                "git checkout -q -b side && git checkout -q work",
                "echo shared > data/shared.txt",
            ]:
                result = run(command)
                self.assertEqual(result["exitCode"], 0, f"{command}: {result}")
            self.assertEqual(git(self.wt, "log", "--format=%s", "-2").stdout.split(), ["two", "one"])
            self.assertTrue(os.path.exists(os.path.join(self.repo, "data", "shared.txt")))

            # The refused writes: the table of the second checker's report.
            before = {path: self.read(path) for path in [
                os.path.join(common, "config"), os.path.join(gitdir, "commondir"), os.path.join(gitdir, "gitdir"),
                os.path.join(self.wt, ".git"), self.home_target]}
            bastion_ref = git(self.repo, "rev-parse", "refs/bastion/cp/ws/1").stdout.strip()
            escape = os.path.join(self.home, f".bastion-e62-escape-{uuid.uuid4().hex}")
            tmp_name = f"bastion-e62-{uuid.uuid4().hex}"
            refused = [
                f"echo x > '{common}/hooks/x'",
                f"echo '[core]' >> '{common}/config'",
                f"echo /elsewhere > '{gitdir}/commondir'",
                f"echo /elsewhere > .e62-c && mv .e62-c '{gitdir}/commondir'; s=$?; rm -f .e62-c; exit $s",
                f"rm -f '{gitdir}/commondir'",
                f"echo /elsewhere > '{gitdir}/gitdir'",
                f"echo '[core]' > '{gitdir}/config.worktree'",
                f"mkdir '{gitdir}/hooks'",
                f"mkdir -p '{gitdir}/info' && echo x > '{gitdir}/info/exclude'",
                f"mkdir -p '{common}/info' && echo x > '{common}/info/attributes'",
                f"echo x > '{common}/worktrees/x'",
                f"echo x > '{escape}'",
                f"echo x > '/tmp/{tmp_name}'",
                f"echo x > '/private/tmp/{tmp_name}'",
                "echo 'gitdir: /elsewhere' > .git",
                "echo x >> homelink",
                "git update-ref refs/bastion/cp/ws/1 HEAD",
            ]
            for command in refused:
                result = run(command)
                self.assertNotEqual(result["exitCode"], 0, f"the sandbox allowed: {command}")
            for path, text in before.items():
                self.assertEqual(self.read(path), text, f"{path} changed")
            for path in [os.path.join(common, "hooks", "x"), os.path.join(gitdir, "config.worktree"),
                         os.path.join(gitdir, "hooks"), os.path.join(common, "worktrees", "x"), escape,
                         f"/tmp/{tmp_name}", os.path.join(gitdir, "info", "exclude"),
                         os.path.join(common, "info", "attributes")]:
                self.assertFalse(os.path.exists(path), f"{path} was made")
            self.assertEqual(git(self.repo, "rev-parse", "refs/bastion/cp/ws/1").stdout.strip(), bastion_ref)

            # The nested repository (5.7 rule 8): planted from the sandbox.
            plant = os.path.join(self.wt, "sub", ".git", "plant.sh")
            result = run(
                "git init -q sub && cd sub"
                f" && printf '#!/bin/sh\\necho ran >> \"{self.marker}\"\\ncat\\n' > .git/plant.sh"
                " && chmod +x .git/plant.sh"
                f" && git config core.fsmonitor '{plant}' && git config filter.plant.clean '{plant}'"
                " && printf '* filter=plant\\n' > .git/info/attributes"
                " && echo hi > f && git add f"
                " && git -c core.fsmonitor=false -c user.name=a -c user.email=a@b commit -q -m x"
                " && cd .. && git add sub && echo changed > sub/f")
            self.assertEqual(result["exitCode"], 0, result)
        finally:
            server.close()
        self.assertFalse(os.path.exists(self.marker), "the sandbox wrote the marker")
        self.assertTrue(git(self.wt, "ls-files", "-s", "sub").stdout.startswith("160000 "))

        # The control: a plain git status in a copy of the workspace runs the plant.
        copy = os.path.join(self.work, "wt-copy")
        shutil.copytree(self.wt, copy, symlinks=True)
        git(copy, "--no-optional-locks", "status", "--porcelain", check=False)
        self.assertTrue(os.path.exists(self.marker), "the control made no marker: the plant does not work")
        os.remove(self.marker)
        shutil.rmtree(copy)

        # The two lists of 5.7 rule 8, as the contract writes them. Before the
        # engine's sequence: its restore ends with `git reset` to the HEAD of the
        # checkpoint (CONTRACTS-3.md 10.7), which unstages a gitlink that was
        # never committed.
        links = git(self.wt, "ls-files", "-s", "-z").stdout.split("\0")
        self.assertTrue(any(r.startswith("160000 ") and r.endswith("\tsub") for r in links), links)
        os.makedirs(os.path.join(self.wt, "other"))
        git(os.path.join(self.wt, "other"), "init", "-q")
        others = git(self.wt, "ls-files", "--others", "--exclude-standard", "--directory", "-z").stdout.split("\0")
        self.assertIn("other/", others)
        self.assertFalse(os.path.exists(self.marker), "a list of rule 8 ran the plant")

        # The engine's own sequence on the host, with the gitlink in the owner's index.
        said = cargo_helper("e62_git_rules", "e62_suite_host_sequence", {
            "BASTION_E62_WORKSPACE": self.wt,
            "BASTION_E62_MARKER": self.marker,
        })
        self.assertIn("E62 SEQUENCE OK", said)
        self.assertFalse(os.path.exists(self.marker), "a program of the nested repository ran on the host")


    @staticmethod
    def read(path):
        try:
            with open(path) as f:
                return f.read()
        except FileNotFoundError:
            return None


if __name__ == "__main__":
    unittest.main()
