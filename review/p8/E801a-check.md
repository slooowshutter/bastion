# Check of card E801a (commit a882fc43), the SSH runner of `pitwall machine`

Checker: Opus, read-only. Read: `git show a882fc43`, `tasks/E801a.md`, `CONTRACTS-8.md` 4.1, 4.2, 4.3 (head), 4.5, 11, 12, 14.1 (D1, D2), `AGENTS.md`, `engine/cli/tests/e801a_machine_ssh.rs`, `engine/cli/tests/support/machine_fakes.rs`, `deploy/machine.sh`, `engine/cli/src/bin/pitwall.rs` (the `machine` entries), the builder's report. No real `ssh` or `scp` was run.

Test run (once, no gate running, load average 88): `cd engine && cargo test -p pitwall-cli e801a_` gave 11 of 11 unit tests and 12 of 12 acceptance tests passed (`e801a_probe_timeout` included, this run).

Counts: 0 blocker, 2 major, 5 minor.

## Checked, nothing found

- Only `engine/cli/src/machine_ssh.rs` changed; no public name, signature or doc comment changed; no `not_built("E801a")` left; no `Cargo.toml` or lock change, no new dependency.
- Rule 1: `check_ssh_name` is a byte loop over `[A-Za-z0-9._@-]`, 1 to `SSH_NAME_MAX`, no leading `-`. No `%`, `=`, space, `:` or shell character can pass, so no `-oProxyCommand=…`, no `%` token, no `host:path` split.
- Rule 3: `leading()` (lines 429-446) gives `-o BatchMode=yes -o ConnectTimeout=<limit> -o ServerAliveInterval=10` to both ssh and scp, then `-T` or `-q`, `-F` only with a config, then `--`. `StrictHostKeyChecking` is never named. The remote command is the fixed `REMOTE_COMMAND`; `-F <file>` takes its value as one argument, whatever it starts with.
- Rule 2: `tokio::process::Command` with an argument list; no `sh -c` outside the unit tests (`read_back`, which is the test the card asks for).
- 4.2: order, quoting (`'` as `'\''`), the check for `\n`, `\r`, NUL before anything is written, and the numbers computed from the limits (120, 5, 400, 150, 2).
- Cap: `take(MACHINE_OUTPUT_MAX_BYTES + 1)`, one byte past is never kept, `start_kill` at once, then `wait`; input written and output read together with `tokio::join!`, standard input dropped after the input; a `BrokenPipe` on the input is logged at debug and the status says why. Lines are bounded by the byte cap (at most 1,048,576), time by `wait`.
- Standard output of the tool stays JSON only: ssh's output is piped, scp's goes to standard error.
- No `unwrap` or `expect` outside `#[cfg(test)]`; every error is returned or logged with its cause; no blocking call in async code; no secret in a log (the logs carry only an `io::Error`).
- The 11 unit tests test behavior (a real `/bin/sh` reads the quoting back; real pipes for the cap, the full-pipe case and a program that prints forever).

## Findings

### 1. major: a test `--root` can still name the stable root on a Mac machine

`engine/cli/src/machine_ssh.rs:250` (`target`).

Evidence: the check is `Path::new(root) == Path::new(STABLE_ROOT)`, a byte compare of the parts. A machine can be a Mac (4.1, `mac_lines`), whose default APFS volume is case-insensitive and where `/opt` is a firmlink (`/usr/share/firmlinks`: `/opt  opt`). On this Mac, `stat -f %i /opt /OPT /System/Volumes/Data/opt` prints the same inode three times. So `--root /OPT/pitwall`, `--root /opt/Pitwall` or `--root /System/Volumes/Data/opt/pitwall` (each passes rule 8, has no `..`, and is not `/opt/pitwall` by its parts) is accepted with `test: true`, and the script then works in the stable root: `mv -f "$staged/pitwalld" "$PW_ROOT/bin/pitwalld"` replaces the stable engine's programs, the test engine starts on the stable engine's `state/`, and `remove` deletes its `state/service.json`. Rule 7 says a test install "never takes ... the root ... of the stable engine". The unit test `e801a_stable_root_spelled_otherwise` covers `/opt/pitwall/`, `//`, `/./`, `..`, but not case or the firmlink.

Smallest fix: compare without case and without the firmlink prefix, e.g.
`let folded = root.to_ascii_lowercase(); let folded = folded.strip_prefix("/system/volumes/data").unwrap_or(&folded); if Path::new(folded) == Path::new(STABLE_ROOT) { refuse }`
(the root is ASCII by rule 8), and add `/OPT/Pitwall` and `/System/Volumes/Data/opt/pitwall` to the unit test. The full fix is on the machine, for the lead (a contract change, card E802): the root step fails when `PW_TEST=1` and `[ "$PW_ROOT" -ef /opt/pitwall ]` (check that `dash` takes `-ef`), which also catches a symlink.

### 2. major: a timeout kills scp but not the ssh that scp runs (and not ssh's own children)

`engine/cli/src/machine_ssh.rs:518-520` (`stop`), used at 386 and 420; spawns at 371-377 and 402-409.

Evidence: `stop` is `child.kill().await`: SIGKILL to the direct child only, which is in the tool's process group. `scp` does not carry the bytes itself: it starts `/usr/bin/ssh` as its own child (`strings /usr/bin/scp` shows `/usr/bin/ssh`, `-oForwardAgent=no`, `-oClearAllForwardings=yes`), and kills that child only from its SIGTERM, SIGINT or SIGHUP handler, which SIGKILL never runs. So past `wait` in `copy`, scp is gone but its ssh, with the connection and the transfer, lives on until EOF or EPIPE reaches it, or `ServerAliveInterval` ends it (about 30 s on a dead link). Rule 6: "At the limit the tool kills its SSH process"; for a copy, that process is never killed. The same holds for `run_script` when the owner's config gives ssh a `ProxyCommand` or `LocalCommand` child. The fakes `exec sleep`, so no test sees a grandchild. (The card's trap names `Child::kill().await`; it does not reach scp's child.)

Smallest fix: `.process_group(0)` on both `Command`s, and in `stop`, before `child.kill().await`, `rustix::process::kill_process_group(pid, Signal::KILL)` with the pid of `child.id()` (rustix with `process` is already a dependency of the cli crate; same pattern as `engine/agent/src/claude/driver.rs:239` and `:266`). Add a unit test whose fake scp starts `sleep 30 &`, writes that pid, then `exec sleep 30`, and check that both are gone after the timeout. Trade-off for the lead: in a terminal (`deploy-host.sh`), Ctrl-C then no longer reaches ssh directly; the remote run ends at its next write.

### 3. minor: `e801a_probe_timeout` is flaky under load; the test is at fault, not the code

`engine/cli/tests/e801a_machine_ssh.rs:509` and `:512`, with `engine/cli/tests/support/machine_fakes.rs:41-44` (lead's files).

Evidence: the builder's failing runs panic at line 512, `fake.ssh_pid(1).expect("the run")`: the run did return `Timeout` (line 510 passed), but the pid file was not there. The fake writes `ssh-<n>.pid` only after two fork-execs of `cat`, the argument loop, and reading all of its standard input. At load about 70 on a 14-core Mac, a fresh `/bin/sh` does not always get that far in 500 ms; the tool kills it on time, as it should, and the pid file is never written. The code under test cannot change this: the wait starts after `spawn`, which is what rule 6 asks.

Smallest fix (the lead's, since the builder may not change tests): raise the wait at line 509 from `Duration::from_millis(500)` to `Duration::from_secs(3)` (the bound at line 511 is 10 s, and the fake hangs 30 s). Better still, also move `echo $$ > "$dir/ssh-$n.pid"` in the fake to just after the count line (line 41), so the pid no longer depends on reading standard input.

### 4. minor: what the machine writes on standard error reaches the tool's standard error raw

`engine/cli/src/machine_ssh.rs:375` and `:407`.

Evidence: `Stdio::inherit()` for ssh (and scp) stderr. With `ssh … /bin/sh -s`, the remote stderr (the script, the login shell's rc files, `sshd` banners) is carried to ssh's stderr, so the machine's bytes go, with no size limit and no cleaning of control characters or terminal escapes, to the app's log, and to the owner's terminal when `deploy-host.sh` runs the tool. Section 11 says the machine cannot "steer the owner with its text". The card prescribes the inherit ("Standard error is inherited"), so the builder followed it; this is for the lead.

Smallest fix (contract, for the lead): pipe stderr, read it with a cap, and log each line through `tracing` after the cleaning of 4.1 rule 5; or state in 4.5 that the app's log treats the tool's stderr as untrusted.

### 5. minor: agent and X11 forwarding from the owner's ssh config stay on

`engine/cli/src/machine_ssh.rs:429-446` (`leading`), for ssh only.

Evidence: rule 3 fixes the line, and the code follows it. But if the owner's `~/.ssh/config` says `ForwardAgent yes` (common with `Host *`), the machine, which section 11 treats as untrusted during the install, can use the owner's agent for the length of the run. scp already turns this off for its own ssh (`-oForwardAgent=no`, `-oClearAllForwardings=yes`, `-oPermitLocalCommand=no`); the ssh line does not. The acceptance test `e801a_ssh_line` pins `-T` right after the `-o` options, so the builder could not add `-a`.

Smallest fix (contract and test, for the lead): add `-o ForwardAgent=no -o ForwardX11=no -o ClearAllForwardings=yes -o PermitLocalCommand=no` to rule 3 and to `options()` of the test.

### 6. minor: `scp_args` trusts its file names and its remote folder

`engine/cli/src/machine_ssh.rs:359-360`.

Evidence: a local file is passed as given. scp reads any argument with a `:` before its first `/` as `host:path`, even after `--`; a relative program folder of the owner (`--programs`, card E803a) such as `out:1/…` would turn the upload into a copy from another host. `remote_folder` is not checked either; in scp's legacy mode (`-O`) the remote side parses it with the login shell. Today's callers build it from a root that passed rule 8, and OpenSSH 10.3 here uses SFTP, so nothing breaks now.

Smallest fix: in `scp_args`, pass a relative file as `./<file>`; in `copy`, return `MachineError::Options` when `check_root(remote_folder)` fails.

### 7. minor: the label suffix maximum 16 is a private constant (the builder's note 4)

`engine/cli/src/machine_ssh.rs:43`.

Evidence: the number is in the contract text (4.1 rule 7) but not in section 12 or `limits.rs`, which the builder may not change; nothing else in `engine/` or `apple/` checks it, and the only other place it is written is the help text of `--label-suffix` in `engine/cli/src/bin/pitwall.rs:161`. A private constant is the right call within the card. AGENTS.md rule 8 wants it in `limits.rs` (and so does `ServerAliveInterval=10`, written in the code and in the test).

Smallest fix (for the lead): add `LABEL_SUFFIX_MAX` to section 12 and `limits.rs` in the next shared change, and use it here and in the help text.

## The builder's notes

1. **Gate-wait pattern: right, and better than the brief's.** `pgrep -f scripts/gate.sh` matches the waiting shell itself (its own command line holds that text), so a wait on it never ends. `^[^ ]*(bash|perl) [^ ]*scripts/gat[e]` needs the first word to be bash or perl and the second to be the gate path, so it matches `/bin/bash …/scripts/gate.sh …` and the lock holder `perl …/scripts/gate-lock.pl …` (it is waiting for or holding a full gate), and not a waiting shell or the short `perl -e … -- /bin/bash …` re-exec. Limits: it misses a gate started as `bash -x scripts/gate.sh` or `sh scripts/gate.sh`, and any check-then-start wait is a race (two waiters can both see none and start together); only a lock (as `gate-lock.pl` already does for full gates) closes that for card gates.
2. **`e801a_probe_timeout`: the test is at fault** (finding 3). Smallest fix: wait 3 s instead of 500 ms at line 509; also write the pid first in the fake.
3. **Safe defaults.** Refusing `..` in a test root: agreed. It is stricter than rule 8, but `..` could name `/opt/pitwall` and would also make `in_root` lie (`/tmp/../opt/pitwall`). The lead should write it into 4.1 rule 7. `/opt/pitwall/` (and `//`, `/./`) as the stable root: agreed, but not enough on a Mac (finding 1). scp's stdout to the tool's stderr: agreed. 4.5 keeps stdout for JSON lines only, and with `-q` and no terminal scp prints nothing there.
4. **Label suffix maximum as a private constant:** acceptable for the card; the lead adds it to `limits.rs` (finding 7).
