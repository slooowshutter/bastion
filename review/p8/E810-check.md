# E810 check: commit 1205fe9c (`engine/cli/src/doctor.rs`)

Checked against `tasks/E810.md`, `CONTRACTS-8.md` 4.3, 4.4, 5.3, 6.1, 7.10, 10.2, 12, 13, and `AGENTS.md`. Read only: no build, no test. `rustfmt --check` (writes nothing) prints nothing.

Confirmed:
- Only `engine/cli/src/doctor.rs` changed. No `not_built("E810")` is left.
- Doctor only reads: `launchctl print`, `systemctl --user is-active --quiet` and `loginctl show-user` change nothing, the store is opened with `Store::open_read_only`, and nothing under `state/moves/` is removed.
- No test asks the real services of this Mac. The builder's unit tests never call `check_service`. The acceptance test that runs `bastion doctor` uses a root with no `service.json`, so no program runs.
- No `unwrap` on input (`unwrap_or_default` only). Programs run with argument lists through `tools::run`, with `TOOL_TIMEOUT`, and the environment is inherited (so `systemctl --user` finds its bus).
- A folder of `state/moves/` with no row fails and is named. The counts give `2 old-copy` and `1 kept-shared` as the test expects. An old git (`2.30.x`, `1.x`) is false.

## Findings

### 1. major: the label rule is weaker than the card (no `.service` for a Linux unit) and than 5.3
`engine/cli/src/doctor.rs:495-510` (`service_names`, the test at line 501).
Evidence: the card says, under Traps: "A label or unit from `service.json` reaches `launchctl` or `systemctl` only when it is made of `[A-Za-z0-9.-]` (and `.service` for a unit)". The builder's doc comment reads this as a list of allowed characters ("a unit ends in `.service`, a character the same set allows"), and nothing checks the suffix. So on Linux, `{"engine": "default.target", "keeper": "basic.target"}` reaches `systemctl --user is-active` and passes on any healthy session. Nothing ties a value to the names of 5.3 either:
- `{"engine": "com.marclamy.bastion.keeper", "keeper": "com.marclamy.bastion.keeper"}` passes on a Mac where the engine's job is gone.
- `com.apple.Finder` passes as the engine.
- A label of 1 MB of `a` passes the rule and goes into the argument list.

No acceptance test covers this, and the Linux one runs only in the VM.
Smallest fix: on Linux, require `name.strip_suffix(".service").is_some_and(|stem| !stem.is_empty())`. That alone meets the card. Better, and still only 5.3 plus 4.1 rule 7: require the form for each key, which also bounds the length:
- Mac: `com.marclamy.bastion.engine` or `com.marclamy.bastion.keeper`, then optionally `.` and 1 to 16 characters of `[a-z0-9]`.
- Linux: `bastion-engine` or `bastion-keeper`, then optionally `-` and the same suffix, then `.service`.

The builder's unit test of `a.b` and `c-d` then changes to use real labels.

### 2. minor: `moves` prints folder names raw, with no limit
`engine/cli/src/doctor.rs:558` and `:578`.
Evidence: the names come from `read_dir` (`to_string_lossy`) and are joined into `no move row for: …` with no escaping and no cap on how many are shown. `bin/bastion.rs:570` prints `detail` as is, one check per line. A folder name that holds a newline splits the line. The install script reads `tool doctor` line by line (`awk '$1 == "ok" && $2 == "engine"'`, 4.3), so such a name can forge an `ok engine …` line. Many orphans give one very long line. Only the user's own processes write in `state/moves/`, and the existing check `workspaces` prints orphan names raw too, so this is minor.
Smallest fix: show each name with `{:?}`, which escapes control characters, and show at most a few names followed by "and <n> more".

### 3. minor: `service.json` is read with a blocking call, with no check on what kind of file it is, and a refused value is echoed whole
`engine/cli/src/doctor.rs:465` and `:503`.
Evidence:
- `std::fs::read_to_string` runs inside `async fn check_service`. AGENTS.md rule 9 says "no blocking call in an async function". The same file uses `tokio::fs::read` in `read_settings`.
- A FIFO at `state/service.json` makes the read wait forever, so `doctor` hangs.
- A refused value is shown whole (`{name:?}`), with no cut.

Smallest fix:
- Use `tokio::fs::metadata` and require `is_file()` (else fail with "is not a file").
- Then read with `tokio::fs::read_to_string`.
- In the refusal, name the key only (`"engine" is not a label of 5.3`), or cut the value. With the 5.3 form of finding 1, a passing value is short anyway.

### 4. minor: `Path::is_dir()` drops errors, so an unsearchable `state/moves` passes with orphans
`engine/cli/src/doctor.rs:558` and `:580`.
Evidence: `entry.path().is_dir()` stats each entry and turns any error into `false`, which goes against AGENTS.md rule 6 (an error is never dropped). Take a `state/moves` of mode 0600, which can be listed but not searched. `read_dir` succeeds, every stat fails with EACCES, and every folder is skipped. The check then passes with `0 old-copy, 0 kept-shared` even though folders with no row are there, which is a pass where it must fail. The counts at line 580 also turn an error into 0.
Smallest fix: use `entry.file_type()`, which reads the type from `readdir` and needs no stat, and fail with the cause on its error. For the counts, use `std::fs::metadata` and fail on any error other than `NotFound`. Add a unit test that sets `state/moves` to mode 0600 with one orphan folder and expects a failure. The present test of "cannot be read" (line 817) makes `state/moves` a file (ENOTDIR), so it never reaches this case.

### 5. minor: a non-zero status loses its cause
`engine/cli/src/doctor.rs:524` and `:536`.
Evidence: `Ok(_) => (false, "is not there")` and `Ok(_) => (false, "could not be read")` drop the status and the standard error. On Linux, `systemctl --user` without a reachable user bus exits 1 with "Failed to connect to bus", and doctor then says `bastion-engine.service is not there`. `loginctl show-user` for a user who is neither logged in nor lingering also says only "could not be read". This goes against AGENTS.md rule 6.
Smallest fix: keep "is not there" for launchctl 113 and systemctl 3 and 4. For any other status, show `status <n>: <last line of stderr>`, escaped with `{:?}`.

### 6. minor: the number 2.31 is still written in `doctor.rs`
`engine/cli/src/doctor.rs:605`.
Evidence: the doc comment of `tools` says "git is 2.31 or later". The card says "the number `(2, 31)` is never written again in `doctor.rs`", and AGENTS.md rule 8 says the same in general. The code itself is right: the check uses `limits::GIT_MIN_VERSION`, and the failure text is built from it.
Smallest fix: write "git is `GIT_MIN_VERSION` or later".

## The builder's notes

- **`git_new_enough` requires the words `git version`.** Accepted. The acceptance test `e810_git_at_limit` requires `hub version 2.40.0 extra` to be false. git prints `git version %s` without translating it, and Apple's `git version 2.39.5 (Apple Git-154)` passes. So the check `tools` fails no real git. Its texts are unchanged, with the number now built from the limit.
- **A missing `state/moves` reads "0 old-copy, 0 kept-shared".** Accepted. The doc comment says it "passes with nothing to count", the text matches the format used when there are folders, and the Done-when line `ok moves …` holds.
- **With no folders, a store that cannot be opened does not fail `moves`.** Accepted: with no folder there is nothing to match, and the check `store` already reports the store. A nit: when `folders` is empty, skip opening the store altogether. That removes the `tracing::debug!` branch at lines 566-567 and a needless read.
