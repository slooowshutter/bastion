# A808 check (commit 85651f97, `card/A808`)

Checked: `MachineTool.swift` and `A808ExtraTests.swift` against `tasks/A808.md`, CONTRACTS-8.md 4.1, 4.5, 5.1, 5.2, 5.5, and AGENTS.md. Compared with the tool on the lead branch (`engine/cli/src/bin/bastion.rs`, `machine_ssh.rs`) and with the E801a build (`p8/E801a`, `machine_ssh.rs:370-408`).

Test run (once, no gate running): `swift test --package-path apple/MacApp --filter a808` passed 11 tests: the 6 acceptance tests and 5 extra tests. Last line: `✔ Test run with 11 tests in 0 suites passed after 2.144 seconds.`

Probes run outside the repo, in `/tmp/a808check-pg`, with no ssh:
- `Process` makes the tool a process-group leader: the child's pgid equals its pid, and a grandchild of the tool shares that group.
- `Process.terminate()` signals that whole group. A `sh -c 'sleep 30 & wait'` child: after `terminate()` its `sleep` is gone; after `kill(pid, SIGTERM)` it is still alive.
- When `onTermination` is set after `finish`, it is still called, with `.cancelled`, when the stream is freed.
- A `terminationHandler` that captures its owner does not leak: Foundation frees it after the call.
- A macOS pipe that nobody reads takes 1024 lines of 64 bytes (65,536 bytes) before the writer blocks.

Severity counts: blocker 0, major 1, minor 7.

## Findings

1. **major**: lines are not bounded, and the machine fills the stderr buffer. `MachineTool.swift:199-213` (`state.out`, `state.err`).
   - Evidence: each pending line grows until a `\n` comes, with no cap. Each read scans the whole buffer again (`firstIndex(of: 0x0A)` from the start) and copies the rest (`Data(state.out[...])`): a long line costs quadratic time.
   - Standard error is not the tool's own text. E801a starts ssh with `.stderr(Stdio::inherit())` (`machine_ssh.rs:375`), so the stderr of the remote `/bin/sh -s` goes straight into the app's stderr pipe. That output is untrusted (4.1 rule 5), it is not cleaned, and `MACHINE_OUTPUT_MAX_BYTES` does not bound it (that limit is for the script's standard output only).
   - A machine that writes stderr with no line end for one step (up to `MACHINE_STEP_TIMEOUT`, 900 s) grows the app's memory without limit. Each line, however long, then goes to `log` and to the unified log as `.public`.
   - Smallest fix:
     - Cap each pending line. When the cap is reached, drop the bytes up to the next `\n` and log only how many were dropped (for stdout, as a line that does not read).
     - Scan only the new chunk for `\n`, and cut lines by index, not by copying the rest each time.
     - AGENTS.md rule 8 forbids inventing the cap, so the lead must name it. For example, make `MACHINE_OUTPUT_MAX_BYTES` a "client too" limit in `Limits.swift` (S8).
     - Add a test: a script that writes more than the cap with no `\n` on each pipe. The run ends, and the log holds a length, not the bytes.

2. **minor**: the test `a808_bothPipesFill` does not test the rule. `A808ExtraTests.swift:60-76`.
   - Evidence: the script writes 1024 stderr lines of 64 bytes, exactly 65,536 bytes. A macOS pipe holds all of that without blocking (probe above).
   - So a naive runner that reads stdout to its end with `readDataToEndOfFile` and only then reads stderr still passes. Stdout (1024 × 106 bytes) is drained the whole time, and stderr never blocks.
   - Only the opposite order (stderr first) would hang. The card's "64 KB each" sits exactly on the pipe size.
   - Smallest fix: write at least 4× the pipe size on each stream, for example `i -lt 4096` (256 KB of stderr), and adjust the two expected counts.

3. **minor**: the cancel test cannot see a child of the tool, and does not check that the stream ends. `A808ExtraTests.swift:78-101`.
   - Evidence: the script uses `exec sleep 30`, so the tool has no child. The real tool always has one (ssh or scp).
   - Cancel is in fact enough today. Foundation's `terminate()` signals the tool's process group, and the E801a ssh and scp children stay in that group: no `process_group` or `setsid` (`machine_ssh.rs:370-408`).
   - But that is undocumented Foundation behavior, and the tool itself does nothing on SIGTERM: `bastion.rs` installs no handler, and `kill_on_drop(true)` does not run when the process dies of a signal. No test pins this.
   - `task` is also never awaited, so "the stream ends" (the doc of `run`) is not checked.
   - Smallest fix:
     - Use the script `sleep 30 & echo $! > child; echo $$ > pid; wait`.
     - After `task.cancel()`, expect both pids gone.
     - Then `_ = await task.result` inside the same bounded wait.
     - To keep the group kill under the app's own control, `cancel` can send `kill(-pid, SIGTERM)` instead of relying on `terminate()`.

4. **minor**: a spurious "machine tool cancelled" log after a tool that did not start. `MachineTool.swift:84-90`.
   - Evidence: `run.start(...)` calls `continuation.finish(throwing: .cannotStart)` before `continuation.onTermination` is set.
   - When the stream is freed, the stdlib calls a handler that was set after `finish` with `.cancelled` (probe above). That calls `run.cancel()`, which logs "machine tool cancelled" after "machine tool did not start". A tool that ends before the handler is set does the same.
   - Smallest fix: set `continuation.onTermination` before `run.start(program:arguments:)`.

5. **minor**: the unchecked lock is not needed. `MachineTool.swift:114` (`OSAllocatedUnfairLock(uncheckedState:)`).
   - Evidence: `uncheckedState:` turns off the Sendable check of the state. That is the same kind of escape as the `@unchecked Sendable` that the card's traps forbid.
   - `State` is already Sendable: `NSTask` and `NSFileHandle` are `NS_SWIFT_SENDABLE` in MacOSX26.5.sdk (`NSTask.h:17`, `NSFileHandle.h:16`), and the other fields are value types.
   - Smallest fix: `OSAllocatedUnfairLock(initialState: State())`.

6. **minor**: the stream also waits for EOF on stderr, which a grandchild can hold open. `MachineTool.swift:236` (`state.openPipes == 0`), `:176`.
   - Evidence: ssh inherits the tool's stderr (finding 1). If the tool ends on its own while ssh lives (a panic, or a SIGKILL from outside), the stream stays open after the status and the end of stdout, until that ssh ends.
   - A cancel at that point ends the stream, but signals nothing, because `process.isRunning` is false. The card only asks for the end "after the last line of standard output and after the process ended".
   - Smallest fix:
     - Finish when stdout has hit EOF and the status is known.
     - Keep the stderr handler logging until its own EOF.
     - Optionally, in `cancel`, send `kill(-pid, SIGTERM)` while the group may still have members.

7. **minor**: the extra tests have no time limit, so a broken runner hangs them instead of failing them. `A808ExtraTests.swift:103-109` (and `:41-101`).
   - Evidence: if standard input were not `/dev/null`, the `cat` in `a808_standardInputEmpty` would wait for ever. A runner that never finishes the stream hangs every test.
   - Smallest fix: add `.timeLimit(.minutes(1))` to each `@Test`.

8. **minor**: errors of `close()` are dropped. `MachineTool.swift:150-153` and `:167-168` (`try? ... close()`).
   - Evidence: AGENTS.md rule 6 says an error is returned or logged with its cause, never dropped.
   - Smallest fix: `do { try handle.close() } catch { log("machine tool: close: \(error)") }`, or a short comment saying why the error does not matter.

## Checked, no finding

- **Arguments.** They go to `Process.arguments` one by one, with no shell, and match `a808_arguments`.
  - An SSH name that starts with `-` (for example `--root=/x` or `--programs=/x`) reaches clap as an option. But it then leaves the one required positional empty, so clap fails with status 2.
  - `--` as the name gives a positional that rule 1 refuses (`machine_ssh.rs` `check_ssh_name`).
  - ssh gets `--` before the name (4.1 rule 3).
  - A device name that starts with `-` makes clap fail, and is never taken as an option.
  - The app could check rule 1 itself (defense in depth, card A802), but that is not required here.
- **Pipes.** Both are read by `readabilityHandler`, and none uses `readDataToEndOfFile`. Standard input is `FileHandle.nullDevice`.
- **Secrets.**
  - No byte of standard output reaches `log`: only lengths, and the "started" line holds `machine <verb>` with no SSH name and no device name.
  - The credential lives only in `state.out` until it is parsed. `MachineRun` has no description and is never printed.
  - `systemLog` uses `Logger(subsystem: "bastion", category: "machine")`, like the other loggers of the app, and is `.public` as its doc says.
  - Standard error is logged as it is. The token never goes there: `token()` in the script of 4.3 writes it to standard output.
- **Order and end.**
  - Lines are yielded under the lock in the order of the stdout handler.
  - `finish` happens only after the stdout EOF, which flushes a last line with no line end, and after the status.
  - A status that is not 0 gives `.exited`. A failed `run()` gives `.cannotStart` with the cause.
- **Cancel and closed window.**
  - Cancelling the task, or dropping the iterator, calls `onTermination(.cancelled)`, which calls `terminate()`. That signals the tool's group, so ssh and scp go too (probe above).
  - No leak: the `terminationHandler` cycle is freed after it fires (probe above).
  - Outside this card: a quit of the app cancels nothing, so the tool and its ssh go on running. The wiring (A806) should cancel or terminate on `willTerminate`.
  - Outside this card: a remote step that is already running goes on until it next writes, because ssh does not forward the signal. 5.1 already covers this: each step can run again.
- **Scope and rules.**
  - The commit changes only the two allowed files, and no `notBuilt("A808")` is left.
  - No force unwrap, `try!`, `@unchecked Sendable` or `nonisolated(unsafe)`. `uncheckedState:` is finding 5.
