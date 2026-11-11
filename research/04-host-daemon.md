# 04 - Host daemon

Research date: 10 Nov 2026. Scope: the one long-running program on the host that owns worktrees, agent processes, terminals, file access, git, and the event log.

Legend: **[V]** = VERIFIED, I read the primary source today. **[U]** = UNVERIFIED, from memory, a search summary, or a secondary source. `(S12)` points to the Sources list. `(L3)` points to a local check on the laptop (macOS 26.6.2, Xcode 27 beta SDK).

The daemon is named `ided` in this report. Its CLI is `idectl`. Both names are placeholders.

All version numbers and licenses come from the GitHub and crates.io APIs today (S49), unless a line says something else.

---

## 1. Recommendation in 10 lines

1. **Language: Rust** (Rust 1.99.1, tokio 1.54, axum 0.8, rusqlite 0.41 with bundled SQLite, notify 8.2). **Runner-up: TypeScript on Bun 1.4**, which is what Conductor and Claude Code use. Swift for the daemon is a trap today. Keep Swift for the clients and generate the Swift protocol types from Rust with typeshare 1.13.
2. **One binary, two roles.** `ided --role host` on the home Mac. `ided --role local` on the laptop for "Local" terminals. Yes, the laptop runs a copy. "Local" is a host like any other, over a Unix socket.
3. **Terminals, v1:** the daemon holds the PTYs, a headless terminal emulator per terminal, and an append-only byte log on disk. A planned restart or upgrade uses **exec in place** (same PID, same file descriptors), so no terminal and no agent stops. **Later:** an "FD bank" so sessions also survive a crash (systemd FD store on Linux, a 150-line holder process on macOS).
4. **Replay:** the byte log is the truth and the emulator is a cache. Reconnect = exact tail from the last byte offset, or a snapshot (both screens, modes, cursor) plus the tail. Size: one owner client sets the PTY size, other clients letterbox. Flow control: credit per client and terminal, and a slow client skips ahead to a fresh snapshot.
5. **Agents:** `claude -p --input-format stream-json --output-format stream-json` and `codex app-server` as children, each in its own session and process group. Identify by pid plus start time. After a crash, resume by session ID. All agents descend from the GUI-session LaunchAgent, never from an SSH shell.
6. **macOS service:** a per-user **LaunchAgent in the Aqua session**, `KeepAlive`, `ProcessType=Interactive`, raised file limit, signed with a Developer ID at a fixed path. Not a LaunchDaemon: it has no login Keychain, no Simulator, and no permission prompts.
7. **Linux later:** systemd user service plus `loginctl enable-linger`, one transient scope per workspace, `FileDescriptorStoreMax`, git 2.55 or later for the fsmonitor daemon. Credentials are plain files there.
8. **Git:** shell out to `git` with `GIT_OPTIONAL_LOCKS=0`. A daemon-owned bare repository store outside `~/Documents`. Warm worktree pool. APFS clones (`cp -cR`) for `node_modules`. `gh` plus one GraphQL batch per repo for PR state.
9. **Storage:** SQLite in WAL mode with a **bundled** SQLite 3.53 or later (the macOS system SQLite is 3.45.3 and has the WAL-reset corruption bug). Terminal bytes go to zstd segment files. Never delete: compact into monthly archive files.
10. **Lifecycle and limits:** the client ships the daemon binary and pushes it over SSH (the Zed model). `idectl` talks to a Unix socket. Resource view from `proc_pid_rusage` (`ri_phys_footprint`). Protect CI with a build semaphore and a utility QoS clamp on agent process trees.

---

## 2. Findings with evidence

### 2.0 Prior art at a glance

What comparable products use on the host side. All rows read today.

| Product (version) | Host language and runtime | PTY | Headless emulator | Store | Source |
|---|---|---|---|---|---|
| Conductor (installed on the laptop) | Bun v1.4.4 single executable, 104 MB file, 277 MB RSS | not checked | not checked | SQLite WAL (`conductor.db`, `-wal`, `-shm`) | [V] (L8) |
| Paseo server 0.15.3 | Node, TypeScript | node-pty 1.2.0-beta.15 | @xterm/headless 6.1 beta + @xterm/addon-serialize 0.14.0 | files | [V] (S2) |
| VS Code 1.145.2 | Node, TypeScript, separate pty host process | node-pty ^1.2.0-beta.18 | @xterm/headless + SerializeAddon | @vscode/sqlite3 | [V] (S6)(S8) |
| VS Code agent host | Node, TypeScript, WebSocket + token + `initialize` handshake | same | `agentHostHeadlessTerminal.ts` | `agentHostDatabase.ts` | [V] (S9) |
| Codex CLI rust-v0.167.0 | Rust: tokio, axum 0.8 | portable-pty 0.9.0 | vt100 0.16.2 | sqlx 0.9 SQLite, pinned for the WAL-reset fix | [V] (S10) |
| Zed 1.27.0 remote server | Rust | own terminal crate | alacritty_terminal (Zed fork) | bundled libsqlite3 | [V] (S12) |
| Claude Code 2.1.321 | Bun v1.4.4 (string in the binary), own "supervisor" daemon for background sessions | n/a | n/a | JSONL transcripts | [V] (L8)(S27)(S30) |
| shpool 0.11.6 | Rust | own | shpool_vt100 | none | [V] (S15) |
| zmx 1.0.1 | Zig | own | libghostty-vt | none | [V] (S16) |
| tmux 3.8 | C | own | own | none | [V] (S20) |

No comparable project uses Swift on the host side. Three of the closest products use TypeScript. The two best-engineered systems cores (Codex, Zed) use Rust.

### 2.1 Language and runtime

**Pick: Rust. Runner-up: TypeScript on Bun.**

Why Rust wins for this daemon:

- **The daemon is a systems program.** Its hard parts are PTYs, process groups, file descriptor inheritance, signals, file watch, and SQLite. Rust gives direct access to `openpty`, `posix_spawn`, `execve`, `SCM_RIGHTS`, and `kqueue` through `rustix` 1.1.6 and `nix` 0.31.3. The exec-in-place upgrade in section 2.2 needs exact control of `FD_CLOEXEC`. That is one line in Rust and uncertain in Bun or Swift. [U] for the Bun and Swift part.
- **Proven stack.** Codex CLI is the same kind of program and uses tokio, axum 0.8, portable-pty 0.9.0, vt100, notify 8.2.0, SQLite, gix, `ignore`, and schemars. [V] (S10)
- **Single static binary.** `x86_64-unknown-linux-musl` and `aarch64-unknown-linux-musl` are Tier 2 targets with the full standard library. `aarch64-apple-darwin` is Tier 1. [V] (S41) Cross-compile from the Mac:

  ```
  rustup target add aarch64-unknown-linux-musl x86_64-unknown-linux-musl
  cargo install cargo-zigbuild            # 0.24.1, needs zig
  cargo zigbuild --release --target aarch64-unknown-linux-musl
  cargo zigbuild --release --target x86_64-unknown-linux-musl
  ```

  [U] for the exact cargo-zigbuild behavior with bundled SQLite. I did not run it.
- **Crash safety.** No garbage collector and no null. A panic in one tokio task does not stop the process. Keep `panic = "unwind"` and catch at connection and task borders.
- **Memory.** The daemon itself is second order. I measured two `claude` 2.1.321 processes at 281 MB and 789 MB RSS, and Conductor's Bun runtime at 277 MB RSS. [V] (L7) So 30 agents use about 9 to 24 GB. A Rust daemon uses tens of MB [U]. The real daemon cost is emulator scrollback: 50 terminals with 10,000 lines of 120 columns is 1 to 2 GB if a cell costs 16 to 32 bytes [U, estimate]. Decision: cap the emulator scrollback at about 2,000 lines and serve older history from the disk log.
- **AI agents write it well.** [U, judgment] The compiler rejects many errors that become runtime bugs in TypeScript. Compile time is the cost.

Type sharing with the Swift client:

- **typeshare-cli 1.13.4** (1Password, Apache-2.0) generates Swift, Kotlin, and TypeScript from Rust types. [V] (S42)

  ```
  cargo install typeshare-cli
  typeshare ./crates/protocol --lang=swift --output-file=Protocol.swift
  ```

  Limit: enums with data must use adjacent tags, `#[serde(tag = "type", content = "content")]`. [V] (S42) Design the event envelope with that shape from the first day.
- Alternatives: `schemars` 1.2.3 to JSON Schema, then quicktype to Swift. Or protobuf (prost 0.14 plus swift-protobuf), which Zed uses for its RPC. [V] for Zed's prost (S12). UniFFI 0.32.2 (MPL-2.0) is for linking a Rust library into a Swift app. It is not a wire protocol tool.
- Add a folder of golden JSON fixtures. Both the Rust tests and the Swift tests decode them. This catches drift that codegen cannot.

**Is "Swift everywhere" a trap or a strength?** Both, in different places.

- Strength: shared model code with no codegen. SwiftTerm 1.99.3 has a `HeadlessTerminal` and Linux build conditions, so the same emulator can run on both ends. [V] (S45)
- Trap, with evidence:
  - swift-subprocess 1.0.2 lists the Static Linux SDK as "Build only", so the official process library is not tested on the exact target we need. [V] (S43)
  - swift-subprocess has `createSession` and `processGroupID`, but no PTY API. `openpty` appears only in its tests. [V] (S43)
  - A Swift forum thread reports a Static Linux SDK link regression on 6.4 (duplicate symbols, swiftlang/swift#90196). [U] (S44, search summary only)
  - There is no Swift equivalent of the `ignore` walker, of notify (FSEvents plus inotify behind one API), or of gitoxide. You write them.
  - Zero of the ten products in 2.0 use Swift for the host side. [V]
- Verdict: Swift is right for the Mac and iPhone clients. For the daemon it costs months of plumbing on Linux for a gain (shared types) that typeshare gives in one command.

Go (1.27.3) is a sound third choice. `creack/pty` 1.1.24 is stable but its last release is from Oct 2024. [V] Go has no headless emulator with a serializer and no recursive FSEvents watcher in fsnotify. [U]

TypeScript on Bun is the runner-up because Conductor, Paseo, and VS Code prove the design, and xterm-headless plus the serialize addon is the most-used replay stack. `Bun.Terminal` gives a native PTY since Bun 1.3.5. [U] (S46) Its costs: a 100 MB binary and about 280 MB RSS [V] (L8), one event loop for 50 PTY streams plus JSON work, an uncaught exception stops everything, and Swift types need a JSON Schema step.

### 2.2 Terminal persistence

How others do it:

| Tool | Who holds the PTY | Survives client disconnect | Survives its own restart | Screen restore | Status |
|---|---|---|---|---|---|
| tmux 3.8 | server process | yes | no | server emulator redraws. Control mode sends `%output pane value` with octal escapes, `%pause` and `%continue` with `pause-after` | [V] (S20) |
| zellij 0.45.1 | server per session | yes | layout only. Serializes every 1 s. Commands wait behind "Press ENTER to run" | optional viewport and scrollback | [V] (S21) |
| dtach 0.9, abduco 0.6 | tiny holder per session | yes | n/a | none, the app redraws on SIGWINCH | [U] |
| shpool 0.11.6 | daemon | yes | no | in-memory render with `shpool_vt100`. `session_restore_mode` = `"screen"` (default), `"simple"`, or `{ lines = n }` | [V] (S15) |
| mosh 1.4.0 | mosh-server | yes | no | client and server both hold screen state. "Mosh synchronizes only the visible state". No scrollback | [V] (S22) |
| Eternal Terminal 7.1.1 | etterminal | yes, TCP 2022, "automatically reconnects without interrupting the session" | no | v7 also speaks tmux control mode. Byte replay after reconnect [U] | [V] partly (S23) |
| WezTerm mux | `wezterm-mux-server` | yes, TLS clients reconnect | no | server holds panes | [V] partly (S24) |
| VS Code pty host | separate pty host process | yes, `GraceTime = 60000`, `ShortGraceTime = 6000` | "revive" (`persistentSessionReviveProcess`): buffer restored, new shell [U] | `XtermSerializer` = xterm-headless + SerializeAddon, replay event `{cols, rows, data}` | [V] (S5)(S6) |
| Zed remote | remote server daemon. Proxy "will start the daemon if it is not running, and reconnect to it if it is" | yes | no | local terminals stop when Zed restarts. An RFC from March 2026 is still open | [V] (S13)(S14) |
| Paseo 0.15.0 (3 Nov 2026) | detached terminal worker, owner-only Unix socket plus secret | yes | **yes**, also after a crash | xterm-headless, up to 10,000 lines | [V] (S1)(S4) |
| zmx 1.0.1 | one daemon per session | yes | n/a | libghostty-vt holds state and scrollback, snapshot on attach | [V] (S16) |
| Claude Code supervisor | supervisor process | yes | sessions stop "unless a new supervisor connects within about a minute" | TUI attach | [V] (S27) |

The three options:

- **(a) The daemon holds the PTYs and a headless emulator.** One process, the least code. If the daemon exits, the kernel closes the PTY masters and the shells get SIGHUP.
- **(b) Holder processes with file descriptor passing.** Sessions survive a daemon crash. The cost is real. Paseo's change for this was about 4,500 lines. It needed process identity by birth time, protocol versions between daemon and worker, a private file copy for the worker, and a reaper. [V] (S1)
- **(c) tmux control mode as the backend.** Persistence is free. The costs: a second emulator in the path, octal-escaped output, a tmux install and its version differences on every host, tmux's size model, and a byte log that is tmux's re-render and not what the program wrote. The Zed RFC lists the same problems (nested keys, scrollback, double emulation). [V] (S14)(S20)

**Recommendation for v1: (a) plus exec in place.** The owner will restart the daemon many times each day while he builds the IDE with the IDE. Planned restarts must not stop sessions. Exec in place gives that with no second process:

1. `idectl upgrade` makes the daemon stop accepting new work and flush the logs.
2. The daemon writes a state file: for each terminal the master fd number, child pid, start time, size, and log offset. For each agent the pid and the stdin, stdout, and stderr fd numbers. Also the listening socket fd.
3. A preflight runs `ided-new --check-state <file>` as a child. If it fails, the upgrade stops and nothing changed.
4. The daemon clears `FD_CLOEXEC` on those descriptors and calls `execve(new_binary, ["ided", "--adopt", <file>])`.
5. The PID does not change. launchd sees no restart. The children are still children, so `waitpid` works. The kernel keeps unread PTY bytes in its buffer during the gap.
6. The new process rebuilds each emulator from the tail of the byte log. Clients reconnect in about 1 second and resume by sequence number.

[U] This is standard POSIX behavior. It is not yet tested on macOS 26 from a multi-thread tokio process. It is prototype 1.

A crash in v1 stops the shells. The tab then shows its history from the disk log, a line "process ended, daemon restarted", and a new shell in the same directory. That is what VS Code calls revive.

**Recommendation for later: an FD bank, option (b) in its smallest form.**

- Linux: systemd already is an FD bank. `FileDescriptorStoreMax=` with `sd_pid_notify_with_fds()` and `FDSTORE=1` exists for "services that can restart after an explicit request or a crash without losing state". [V] (S39)
- macOS: launchd has no FD store. Write a small `ided fdbank` process. It only keeps duplicate descriptors and gives them back over a Unix socket with `SCM_RIGHTS`. It does not proxy bytes and it does not emulate. Its protocol never changes, so it never needs an upgrade.
- After a crash the shells have launchd as parent. The daemon can still learn the exit status: kqueue `EVFILT_PROC` with `NOTE_EXITSTATUS` is "valid for child process or when allowed to signal target pid". [V] (L6)

Reject (c) as the main path. A "tmux attach" terminal profile can exist later for people who like tmux.

Client disconnect: terminals never stop because a client went away. VS Code needs grace timers because its window is the owner. Here the host is the owner.

### 2.3 Scrollback and replay

**Raw ring buffer or headless emulator? Both, with clear roles.**

- A raw tail cannot restore a full-screen TUI. The tail can start in the middle of an escape sequence. It does not contain the mode changes made at start (alternate screen, bracketed paste, mouse, kitty keyboard flags). The `claude` TUI and vim draw only differences, so the screen stays wrong until a full redraw.
- A headless emulator can print a snapshot that rebuilds the state.

Emulator candidates:

| Candidate | Version, license | Snapshot output | Notes | Status |
|---|---|---|---|---|
| libghostty-vt | 1.0.0, tagged 6 Nov 2026, MIT. Rust crate `libghostty-vt` 0.2.2 (third party) | VT formatter with extras for palette, modes, scrolling region, tabstops, pwd, keyboard, cursor, style, hyperlink, protection, kitty keyboard, charsets (`GHOSTTY_FORMATTER_EXTRAS_ALL`). Also a binary snapshot encoder and decoder that handles a parser stopped in the middle of a sequence | Same core as Ghostty 1.4. zmx uses it for this exact job. Needs Zig to build [U] | [V] (S17)(S18) |
| vt100 (Rust) | 0.18.1, 19 Oct 2026, MIT | `Screen::state_formatted()`, `contents_formatted()`, `state_diff()`, `alternate_screen()` | Pure Rust. Codex uses 0.16.2. shpool uses a fork. Coverage of kitty keyboard and mode 2026 is unknown | [V] (S19), coverage [U] |
| alacritty_terminal | 0.26.0, Apache-2.0 | none found | Zed uses a fork. The Zed RFC author had to patch the fork | [V] version, [U] no serializer |
| @xterm/headless + addon-serialize | 6.1 beta, 0.15 beta, MIT | serializes both buffers and modes. Options `excludeAltBuffer`, `excludeModes` | JavaScript only. VS Code and Paseo use it | [V] (S6)(S2) |
| SwiftTerm headless | 1.99.3, MIT | render snapshots | Swift only | [V] (S45) |

**Pick: libghostty-vt 1.0.0 behind a small trait** (`feed(bytes)`, `resize(cols, rows)`, `snapshot_vt() -> bytes`). **Fallback: vt100 0.18.1.** Decide with prototype 2. The reason for the pick is fidelity. If the snapshot loses the kitty keyboard flags, Shift+Enter can stop working in the `claude` TUI after a reconnect. libghostty-vt has an explicit extra for that. The risk is age: the 1.0 tag is 4 days old and the Rust wrapper is third party. The C API is small, so a private binding is possible.

**Sequence number = byte offset.** Each terminal has one output stream. The sequence number of a frame is the offset of its first byte (u64). An ack is "I processed up to offset X". History fetch is a range read. Resize events go into the same log as out-of-band records, so replay is exact.

**Restore after reconnect:**

1. The client sends `term.attach {id, have_offset}`.
2. If the client kept its emulator and the server still has the bytes after `have_offset`, the server sends the tail. This is the exact catch-up the brief asks for.
3. If not, the server sends `term.snapshot {offset, cols, rows, vt_bytes}` and then the tail from `offset`. The client resets its emulator and applies the snapshot. The snapshot paints the primary screen with limited scrollback, then enters the alternate screen if it is active, then sets modes and cursor.
4. The snapshot and the live stream must not mix. Take the snapshot at a known offset inside the single task that owns the terminal. Paseo does the same: "Flush and capture share one synchronous turn." [V] (S3)
5. Optional repair: if the alternate screen is active, change the PTY size by one row and back. The TUI gets SIGWINCH and redraws from its own truth. shpool sends SIGWINCH on every reattach for the same reason. [V] (S15)

**Resize policy with several clients:**

- tmux offers `largest`, `smallest`, `manual`, and `latest` (the client with the most recent activity). [V] (S20)
- Paseo uses an owner model: a resize has `intent: "claim" | "update"`. Only the owner's `update` changes the size. [V] (S3)
- **Recommendation: owner model.** The client where the user last typed or focused the terminal owns the size. An attach alone never resizes. Other clients draw the grid at the PTY size: letterbox if their view is larger, scale or scroll if it is smaller (iPhone). This prevents redraw storms when the phone looks at a Mac-size terminal.

**Flow control when a command prints 1 GB:**

- VS Code numbers: pause the PTY at 100,000 unacknowledged characters, resume below 5,000, clients ack every 5,000. Its comment says the reason: the connection is "shared with other core functionality". [V] (S5)(S7)
- Paseo numbers: 5 ms output coalescer with a leading edge so echo is not delayed, 64 KB replay chunks, and it drops a socket that has more than 4 MB queued. [V] (S3)
- **Design:**
  1. One reader task per terminal reads up to 64 KB, appends to the log, feeds the emulator, and offers the bytes to each attached client.
  2. Credit per client and terminal. The server stops sending to a client that has more than 1 MB without ack. It does not pause the PTY for a slow client.
  3. Skip ahead: when a paused client is more than 4 MB behind, the server drops that client's queue. When the client acks again, it gets a fresh snapshot and the tail. A phone on a bad network sees the final screen, not 1 GB of history. This is the mosh idea.
  4. The PTY read pauses only when the disk writer or the emulator is behind (a bounded channel). The kernel buffer then fills and the program blocks in `write()`. Memory stays bounded.
  5. Terminal frames must never fill the one WebSocket. With per-terminal credit they cannot. If measurements show chat events wait behind terminal bytes, add a second WebSocket for terminal data. This is the only point where I would bend the "one WebSocket" decision.
- 1 GB of output is 1 GB of log. Segments rotate at 8 MB and compress with zstd. A daily cap per terminal is an owner decision (see Risks).

### 2.4 Process model for agents

**Spawn:**

- Each agent and each terminal shell gets its own session and process group. On macOS use `POSIX_SPAWN_SETSID` (0x0400). [V] (L6) A PTY child also gets the PTY as its controlling terminal.
- Agents are not terminals. Run `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages` over pipes. [V] (S26)(S28) Run `codex app-server` (JSON-RPC, `thread/start`, `thread/resume`, `thread/fork`). [V] (S11)
- Raise `RLIMIT_NOFILE` in the child. A launchd job starts with a soft limit of 256. [V] (L7)

**Stop:**

- Claude: send SIGINT first. "If you stop a `claude -p` run with SIGTERM ... Claude Code leaves the turn that was in progress unfinished ... To end the turn instead, send SIGINT". SIGTERM gives exit code 143. [V] (S26)
- Then `killpg(pgid, SIGTERM)`, wait 5 seconds, `killpg(pgid, SIGKILL)`.

**Orphans:**

- macOS has no cgroups, no subreaper, and no parent-death signal. A grandchild that starts its own session leaves the group.
- Before a kill, walk the tree with `proc_listallpids` and `proc_pidinfo(PROC_PIDTBSDINFO)` (parent pid, group, `pbi_start_tvsec`). [V] (L6)
- Also find processes whose working directory is inside the worktree with `PROC_PIDVNODEPATHINFO`. [V] (L6) Show them when a workspace is archived and offer to stop them.
- Never signal a pid whose start time is different from the stored one. Paseo: cleanup "matches the worker and each terminal program by birth time, never by command text". [V] (S1)
- Linux: put each workspace in its own cgroup (a transient systemd scope). Then `cgroup.kill` stops everything and the kernel lists the members. [U]

**Environment per workspace:**

- A LaunchAgent starts with almost no environment. Homebrew, mise, and nvm are not on `PATH`.
- Capture the login shell environment once and cache it:

  ```
  /bin/zsh -lic 'printf "\0__ENV_BEGIN__\0"; /usr/bin/env -0; printf "\0__ENV_END__\0"'
  ```

  Use a 10 second timeout and stdin from `/dev/null`. Paseo does this and says the approach is "adapted from VS Code's battle-tested shell environment resolution". [V] (S4)
- Per workspace: if `.envrc` exists and is allowed, merge `direnv export json` (direnv 2.38.2). If mise is in use, merge `mise env --json` (mise 2026.11.5). [U] for both command forms. Neither tool is on the laptop.
- Then add `IDE_WORKSPACE_ID`, `IDE_WORKSPACE_PATH`, a port base, `CLAUDE_CONFIG_DIR` from the account picker, `TERM`, `COLORTERM=truecolor`, and `LANG=en_US.UTF-8`.
- Terminals run `$SHELL -l` in the PTY. Agents start directly with the merged environment, no shell wrapper.
- Refresh when `~/.zshrc`, `~/.zprofile`, `.envrc`, or `mise.toml` changes, and with `idectl env refresh`.

**Agents across daemon upgrades and crashes:**

- Upgrade: exec in place keeps the pipes. The agent sees nothing.
- Crash: the pipes close. Resume by ID. `claude --resume <session-id>` works from any directory, and `--resume` also takes "the absolute path to a session's `.jsonl` transcript file". [V] (S26)(S28) Set `CLAUDE_CODE_RESUME_INTERRUPTED_TURN=1` so the model continues the interrupted turn. [V] (S29) Codex: `thread/resume`. [V] (S11)
- The transcript path form of `--resume` is the documented hook for the account switch wish. Transcripts are at `<CLAUDE_CONFIG_DIR>/projects/<cwd with non-alphanumerics as ->/<session-id>.jsonl`. [V] (S30) Start account B with `--resume /abs/path/from/account-A/<id>.jsonl`. [U] that it works across config directories. The owner's one test passed.
- Because the transcript folder name comes from the working directory, never rename or move a worktree folder after the first agent turn.
- Claude Code has its own supervisor (`claude agents`, `--bg`, `claude attach`, `claude daemon status`). [V] (S27)(S28) Do not build the chat on it. It is TUI-based. Know that a user who presses the left arrow in a `claude` TUI inside an IDE terminal moves that session to Claude's supervisor, outside our process tree.
- Claude Code deletes old transcripts after `cleanupPeriodDays`. [V] mention (S27) Set it high in each config directory so the provider copy of the history stays.

### 2.5 macOS service model

**Pick: a LaunchAgent in the Aqua session.**

| | LaunchAgent, Aqua session | LaunchDaemon with `UserName` | Login item app only |
|---|---|---|---|
| Starts | at GUI login | at boot | at GUI login |
| Login Keychain (the `claude` login) | yes, unlocked at login | no. A daemon is outside the user context. [U] (S50) | yes |
| Xcode, Simulator, `open`, pasteboard | yes | no GUI session | yes |
| Permission prompts (TCC, Keychain, Local Network) | can show | cannot show | can show |
| Restart on crash | `KeepAlive` | `KeepAlive` | none without a helper |
| Local Network privacy | needs a grant. "The exception for launchd daemons doesn't apply to launchd agents." [V] (S32) | automatic | needs a grant |

Evidence for the Keychain point:

- "On macOS, credentials are stored in the encrypted macOS Keychain. When the Keychain rejects the write, such as when it's locked in an SSH session, Claude Code stores your login in `~/.claude/.credentials.json` with file mode 0600 instead." With `CLAUDE_CONFIG_DIR`, the file moves under that directory and the Keychain entry is keyed to it. [V] (S25)
- The fix in an SSH session is `security unlock-keychain ~/Library/Keychains/login.keychain-db`. `claude doctor` reports "macOS Keychain is not writable". [V] (S31)
- **Rule: every agent process descends from the LaunchAgent.** `idectl` over SSH only sends requests to the daemon. First login of each Claude account happens in a daemon-hosted terminal, not in a raw SSH shell. Otherwise some accounts land in the Keychain and others in a plaintext file.

Evidence for the TCC point:

- "On macOS, the background session host runs as its own process and requests access to protected folders separately from your terminal." The entry can be named after the binary file, "a version number such as 2.1.316", and after an update you "look for a new entry". [V] (S27)
- Lesson: a binary at a versioned path loses its grants on every update. Install `ided` at **one fixed path**, replace it by atomic rename, and sign every build with the same Developer ID and identifier. An ad-hoc signature changes with every build. [U] for the exact TCC matching rule, it comes from user reports (S51).
- Children of the daemon count as the daemon for TCC. Grant Full Disk Access once to `ided` and it covers `git`, `claude`, and `xcodebuild`. [U], inferred from (S27) and (S32). Apple calls this "responsible code". The system sets it when it starts a process, and there is no general API to read it. [V] (S35)
- Keep worktrees out of `~/Desktop`, `~/Documents`, and `~/Downloads`. Then the daemon's own work needs no grant.
- Local Network: Wi-Fi and Ethernet count, "but not cellular (WWAN) or VPN". [V] (S32) Tailscale traffic is not gated. An agent that connects to a LAN device triggers one prompt for the daemon. A plain plist should set `AssociatedBundleIdentifiers`. [V] (S32)(L1)

**The plist.** Save as `~/Library/LaunchAgents/dev.ide.hostd.plist`. launchd needs absolute paths. Replace `USER`.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>                  <string>dev.ide.hostd</string>
    <key>ProgramArguments</key>
    <array>
        <string>/Users/USER/.ide/bin/ided</string>
        <string>serve</string>
        <string>--role</string>
        <string>host</string>
    </array>
    <key>RunAtLoad</key>              <true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>     <false/>
    </dict>
    <key>ThrottleInterval</key>       <integer>5</integer>
    <key>ProcessType</key>            <string>Interactive</string>
    <key>LimitLoadToSessionType</key> <string>Aqua</string>
    <key>ExitTimeOut</key>            <integer>30</integer>
    <key>AbandonProcessGroup</key>    <true/>
    <key>SoftResourceLimits</key>
    <dict>
        <key>NumberOfFiles</key>      <integer>65536</integer>
    </dict>
    <key>WorkingDirectory</key>       <string>/Users/USER</string>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>               <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
        <key>LANG</key>               <string>en_US.UTF-8</string>
    </dict>
    <key>StandardOutPath</key>        <string>/Users/USER/Library/Logs/IDE/hostd.out.log</string>
    <key>StandardErrorPath</key>      <string>/Users/USER/Library/Logs/IDE/hostd.err.log</string>
    <key>AssociatedBundleIdentifiers</key> <string>dev.ide.host</string>
</dict>
</plist>
```

Why each key, from `man launchd.plist` on macOS 26.6.2 [V] (L1):

- `KeepAlive` with `SuccessfulExit = false`: restart after a crash, stay down after `idectl stop` (exit 0).
- `ThrottleInterval`: "by default, jobs will not be spawned more than once every 10 seconds".
- `ProcessType = Interactive`: "Interactive jobs run with the same resource limitations as apps, that is to say, none." Without the key, "the system will apply light resource limits to the job, throttling its CPU usage and I/O bandwidth". Children get the same limits, so builds and agents would be slow.
- `LimitLoadToSessionType`: "only applies to sessions of the type(s) specified". [U] for the value `Aqua`, the man page does not list the values.
- `ExitTimeOut`: time between SIGTERM and SIGKILL.
- `AbandonProcessGroup`: "When a job dies, launchd kills any remaining processes with the same process group ID as the job. Setting this key to true disables that behavior." Our children have their own groups. The key protects helpers such as the FD bank.
- `SoftResourceLimits.NumberOfFiles`: the default soft limit is 256. `kern.maxfilesperproc` is 184,320 on the laptop. [V] (L7)
- Do not set `EnablePressuredExit`. launchd "does not respect EnablePressuredExit for jobs that have KeepAlive set to true".
- Do not use `ProcessType = Background`.

Commands [V] (L11):

```
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.ide.hostd.plist
launchctl print     gui/$(id -u)/dev.ide.hostd
launchctl kickstart -k gui/$(id -u)/dev.ide.hostd     # stop and start again
launchctl bootout   gui/$(id -u)/dev.ide.hostd
```

Later, ship a small signed app bundle and register the agent with `SMAppService`. An agent installed with `SMAppService` gets the app as its responsible code. [V] (S32) That gives one clean row in System Settings.

**Limits to know:**

- `kern.tty.ptmx_max` is 511 on macOS 26.6.2. [V] (L7) That is the number of PTYs for the whole machine, CI and SSH included. 50 terminals fit. Show the count in `idectl doctor`.

**Reboot, FileVault, auto-login:**

- Automatic login is not available when FileVault is on. [V] (S34)
- "On a Mac with Apple silicon with macOS 26 or later, FileVault can be unlocked over SSH after a restart if Remote Login is turned on and a network connection is available." [V] (S33) Reports say this needs wired Ethernet, because Wi-Fi is not up before the unlock. [U] (S52)
- After the unlock the Mac shows the login window. The LaunchAgent starts only after a GUI login. So a reboot needs two manual steps: SSH unlock, then log in through Screen Sharing. [U] for Screen Sharing and Tailscale at the login window.
- `sudo fdesetup authrestart` "restarts the system, bypassing the initial unlock". [V] (L10) Use it for planned restarts.
- The laptop battery acts as a UPS, so a power cut rarely causes a reboot.
- Owner decision: (A) FileVault on, two manual steps after a reboot, or (B) FileVault off plus automatic login, zero steps, less safe. I recommend (A).

**Power on a laptop used as a server:**

- `man pmset` on 26.6.2 lists `autorestart` ("automatic restart on power loss") and `autorestartatconnect` ("automatic restart on power connect"). [V] (L2)

  ```
  sudo pmset -c sleep 0 disksleep 0 displaysleep 10 womp 1 tcpkeepalive 1 powernap 0 autorestart 1
  ```

- Lid closed: a MacBook sleeps unless an external display and power are connected. An HDMI dummy plug makes that reliable. `sudo pmset -a disablesleep 1` also works but is not in the man page. [U]
- While agents run, the daemon holds a sleep assertion. The simple form is `caffeinate -i -s -w <ided pid>`. `-s` is "valid only when system is running on AC power". [V] (L3)
- Battery: macOS 26.4 added a charge limit slider (80 to 100 percent) under System Settings, Battery, Charging. [U] (S47, press reports). One user reports that 26.5 stopped respecting it. Set 80 percent and let `idectl doctor` read `pmset -g batt`.

**Logs and crashes:**

- launchd does not rotate `StandardOutPath` files. [U] The daemon writes its own JSON log with daily rotation and zstd compression. stdout and stderr only catch what happens before the logger starts.
- A Rust panic hook writes the backtrace and the last 200 log lines to `crashes/<time>.json` and exits non-zero. launchd starts the daemon again after 5 seconds. Native crashes produce `.ips` files in `~/Library/Logs/DiagnosticReports`. [U]

### 2.6 Linux service model (later)

- Unit: `~/.config/systemd/user/ided.service`, `Type=notify`, `Restart=always`, `RestartSec=2`. Run `loginctl enable-linger $USER` so it starts at boot with no login. [U]
- **Trap:** the default `KillMode=control-group` means "all remaining processes in the control group of this unit will be killed on unit stop". [V] (S39) A `systemctl --user restart ided` would stop every agent and terminal.
- **Fix:** start each workspace in its own transient scope (`systemd-run --user --scope --unit=ide-ws-<id> ...` or the D-Bus call). The processes are then outside the service's group. The same scope gives the resource view (`memory.current`, `cpu.stat`), limits (`MemoryHigh=`, `CPUWeight=`), and a clean kill. [U]
- **FD store:** `FileDescriptorStoreMax=1024` and `FileDescriptorStorePreserve=`. The daemon sends each PTY master and agent pipe with `FDSTORE=1`. After a crash systemd gives them back. [V] (S39) On Linux, crash survival needs no holder process.
- Containers: often no systemd. Use option (a) plus exec in place, run under an init such as tini, and mount devpts. [U]
- PTYs: no 511 limit. Linux also has pidfd, `PR_SET_PDEATHSIG`, and `PR_SET_CHILD_SUBREAPER`. [U]
- File watch: inotify watches one directory each, not a tree. The default `max_user_watches` is 1 percent of memory, held in the range 8,192 to 1,048,576. [V] (S40) 200 worktrees with 5,000 directories each is 1,000,000 watches. So: watch only active workspaces, skip ignored directories, and raise the sysctl.
- git: "The fsmonitor daemon has been implemented for Linux" in git 2.55.0. [V] (S37)
- Credentials: Claude Code uses `~/.claude/.credentials.json` (mode 0600), or the same file under `CLAUDE_CONFIG_DIR`. [V] (S25) No Keychain problem. The login prints a URL and takes a pasted code. [V] (S25)

### 2.7 Git and worktrees

**Shell out to `git`.**

- gitoxide 0.90 can create linked worktrees but has no checkout, switch, or reset orchestration, no push, and cannot move, remove, or repair worktrees. [V] (S38)
- libgit2 1.9.7 does not run the user's hooks, credential helpers, or LFS filters the way `git` does. [U]
- VS Code sets `GIT_OPTIONAL_LOCKS` in its git extension and in `agentHostGitService.ts`. [V] (S9) Conductor ships `gh` and a `git-busy-check.sh` script. [V] (L8)
- Versions: Apple Git 2.54.0 on the laptop [V] (L9). Upstream is 2.56.0. [V]
- Every background call uses: `GIT_OPTIONAL_LOCKS=0` (no `index.lock` fights with the agent's own git), `GIT_TERMINAL_PROMPT=0`, `--no-pager`, `-c core.quotepath=false`, and a timeout.
- `gix` is optional later for cheap reads (branch name, HEAD) across 200 workspaces without 200 processes.

**Repository store:**

- The daemon owns one bare clone per repository: `~/.ide/repos/<owner>/<repo>.git`. Set the fetch refspec, a bare clone has none: `git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'`. [U]
- Worktrees live at `~/ide/ws/<repo>/<slug>`. Short path, no spaces, not in a protected folder, not in iCloud.
- Observation today: this Conductor workspace has a `.git` file that points to a main repository under `~/Documents`. My shell could not see that folder, and `git status` failed with "fatal: not a git repository". [V] (local) I did not find the cause. A daemon-owned store removes this class of failure.

**Speed:**

- `git worktree add -b <branch> <path> origin/<base>` costs one checkout, which grows with the file count. [U] I could not measure it today.
- Keep a pool of 1 or 2 warm worktrees per repository at the newest `origin/main`. A new workspace takes one, renames the branch, and is ready at once. Refill in the background.
- `checkout.workers` and `checkout.thresholdForParallelism` exist for parallel checkout. [V] (L12)

**Shared caches:**

- `node_modules`: clone from a template with APFS copy-on-write. `cp -c` will "copy files using clonefile(2)" and falls back to a normal copy on another file system. [V] (L5) Use `cp -cR <template>/node_modules <new>/`. Do not call `clonefile(2)` on a directory: "Cloning directories with these functions is strongly discouraged. Use copyfile(3)". [V] (L5) A shared symlink is wrong because tools write into the folder.
- DerivedData: Xcode names it by project path, so each worktree builds cold. [U] Xcode 26 has compilation caching (`COMPILATION_CACHE_ENABLE_CACHING`). [U] (S48) Absolute paths may break cache hits between worktrees. [U] This is prototype 6.
- SwiftPM: the global cache in `~/Library/Caches/org.swift.swiftpm` is already shared. [U]

**Setup scripts:**

- One file in the repository, for example `.ide/workspace.toml`, with `setup`, `run`, and `archive` commands and a list of ignored files to copy. Read Conductor's settings file on first import.
- Honor `.worktreeinclude`. Paseo 0.15.0 copies "ignored files selected by `.worktreeinclude` into new worktrees before setup and agents start". [V] (S4)
- Run setup in a visible Setup terminal tab. Store the exit code.

**Branch names:** the folder slug never changes. The branch starts as `<prefix>/<slug>` and can be renamed with `git branch -m` when the agent names the task.

**Status and diff for 200 workspaces. Never poll all of them.**

| Tier | Which workspaces | When |
|---|---|---|
| Live | the one on screen | file event, 300 ms debounce, at most once each second |
| Warm | an agent is running | dirty flag from the watcher, at most once each 5 to 10 seconds |
| Cold | all others | at agent turn end, or when the row scrolls into view. The sidebar shows the last value from SQLite |

- Status: `git status --porcelain=v2 -z --branch --untracked-files=all`. [V] options (local help)
- Sidebar +/- counts: `git diff --numstat -z $(git merge-base origin/<base> HEAD)`, plus line counts of untracked text files.
- A global limit of 4 git processes. One lock per repository for `fetch`, `gc`, and `worktree add/remove/prune`, because the object store is shared.
- `core.untrackedCache=true` per worktree. [V] key exists (L12) Do not turn on `core.fsmonitor` for all 200. It starts one helper daemon per worktree.

**PRs and checks with `gh` 2.103.3:**

- `gh pr view <branch> --json number,state,isDraft,mergeable,mergeStateStatus,reviewDecision,statusCheckRollup,additions,deletions,url`. [V] fields (L12)
- `gh pr checks <branch> --json name,state,bucket,link`. The `bucket` field groups states. [V] (L12)
- For 200 workspaces: one `gh api graphql` query per repository that lists open PRs with head branch and check rollup. Every 60 seconds while a client is connected, every 5 minutes otherwise.
- `gh auth status` goes into `idectl doctor`.

### 2.8 File service

**API over the one WebSocket:**

| Call | Behavior |
|---|---|
| `fs.read {ws, path}` | returns `rev`, size, mtime, and the content (binary frame when large) |
| `fs.write {ws, path, base_rev, content}` | if the file's current `rev` is not `base_rev`, reply `conflict {current_rev}`. If equal, write a temp file in the same folder, fsync, rename |
| `fs.list {ws, dir}` | entries with type, size, ignored flag, and git flag from the cached status |
| `fs.watch {ws, paths}` | the client's interest set: open files and expanded folders |
| `fs.find {ws, query}` | fuzzy file name search on a server index |
| `fs.grep {ws, pattern, options}` | streamed matches, can be cancelled |

- `rev` = content hash (xxh3 or blake3) plus size and mtime.
- Path safety: make the path canonical and require it to be inside the workspace root. Refuse writes through a symlink that leaves the root.
- Search: use the `ignore` 0.4.34 and `grep-searcher` 0.1.17 crates in process. They are ripgrep's own engine, so the binary needs no external `rg`. [V] versions. This matters when the client pushes one binary to a new host.

**Watch:**

- macOS: FSEvents. One stream covers a whole tree at no cost per directory. Flags: `kFSEventStreamCreateFlagFileEvents`, `kFSEventStreamCreateFlagNoDefer`, `kFSEventStreamCreateFlagWatchRoot`. Handle `kFSEventStreamEventFlagMustScanSubDirs`, `UserDropped`, `KernelDropped`, and `RootChanged`. Event IDs let the daemon ask for history after a restart, and `kFSEventStreamEventFlagHistoryDone` marks its end. [V] (L6)
- One stream on `~/ide/ws` covers all worktrees. Route events by path prefix.
- Linux: inotify, see 2.6.
- Crate: `notify` 8.2.2 (9.0 is at rc.8). Codex uses 8.2.0. Zed uses its own fork. VS Code uses @parcel/watcher 2.5.6. [V] (S10)(S12)(S8) watchman (v2026.11.09, MIT) is a second daemon with its own life cycle. Skip it.
- Ignore rules: the `ignore` crate reads `.gitignore`, `.ignore`, and global excludes.

**Debounce design, for an agent that edits 500 files:**

1. **Collect.** The FSEvents callback pushes raw events to a queue per workspace.
2. **Merge.** A 50 ms window per workspace. It grows while events arrive, to a maximum of 250 ms. Inside the window, keep one entry per path with the last kind. Create plus delete is nothing.
3. **Sort into three kinds.**
   - Open files: for a path that a client has open, compute the new `rev` and send `fs.changed {path, rev}`.
   - Tree: send `fs.dir_changed {dir}` only for folders that a client has expanded. For others, mark the server cache dirty.
   - Git: set the workspace `git_dirty` flag. The status scheduler in 2.7 does the rest.
4. **Overflow.** If one batch has more than 200 paths, or the kernel dropped events, send one `fs.invalidate {ws}`. The client reloads only what it shows.
5. **Budget.** At most 10 file messages each second per workspace and client. More merges into the next tick.

Result: 500 edited files cost each client 1 to 4 small messages plus one status update.

### 2.9 Storage

**SQLite in WAL mode for state and events. Plain segment files for terminal bytes.**

- Conductor keeps `conductor.db` in WAL mode. [V] (L8) Codex uses SQLite plus JSONL rollouts. [V] (S10)(S11) VS Code's agent host has a 245 KB `agentHostDatabase.ts`. [V] (S9)
- JSONL alone gives no index for "events after N for chat X" and no transaction across tables.
- Terminal bytes in SQLite rows would grow the database by GBs and slow every backup. Files give cheap range reads by offset and zstd per segment.

**Use a bundled SQLite, not the system one.**

- The WAL-reset bug "could, in rare cases, lead to database corruption". It is "likely present in all version of SQLite from 3.7.0 (2010-07-21) through 3.51.2", fixed in 3.51.3, and needs "two or more database connections" that write or checkpoint at the same instant. [V] (S36)
- macOS 26.6.2 ships SQLite 3.45.3. [V] (L9) Current SQLite is 3.54.1 (16 Oct 2026). [V] (S36)
- Codex pins its SQLite for this reason and notes that 3.54 also fixes RUSTSEC-2026-0459. [V] (S10)
- Use rusqlite 0.41.1 with the `bundled` feature and assert `sqlite_version() >= 3.53.0` at start. [U] for which version the feature bundles today.

**Settings:** `journal_mode=WAL`, `synchronous=NORMAL`, `busy_timeout=5000`, `foreign_keys=ON`, `journal_size_limit=67108864`. One writer thread owns the only write connection. Readers use read-only connections. Group inserts for up to 5 ms or 500 rows per transaction.

**Schema sketch:**

```sql
CREATE TABLE host       (id TEXT PRIMARY KEY, name TEXT, created_at INTEGER, daemon_version TEXT);
CREATE TABLE repo       (id TEXT PRIMARY KEY, remote_url TEXT, store_path TEXT, default_base TEXT,
                         created_at INTEGER, updated_at INTEGER);
CREATE TABLE workspace  (id TEXT PRIMARY KEY, repo_id TEXT REFERENCES repo(id), slug TEXT, path TEXT,
                         branch TEXT, base_ref TEXT, status TEXT,     -- backlog|in_progress|in_review|done|canceled
                         additions INTEGER, deletions INTEGER, pr_number INTEGER,
                         created_at INTEGER, updated_at INTEGER, archived_at INTEGER);
CREATE TABLE chat       (id TEXT PRIMARY KEY, workspace_id TEXT REFERENCES workspace(id), title TEXT,
                         provider TEXT,                               -- claude|codex
                         provider_session_id TEXT, account TEXT, model TEXT,
                         state TEXT,                                  -- idle|running|needs_input|interrupted
                         created_at INTEGER, updated_at INTEGER);
CREATE TABLE event      (seq INTEGER PRIMARY KEY,                     -- one host-wide order, append only
                         stream_kind TEXT, stream_id TEXT,            -- chat|workspace|terminal|host
                         type TEXT, ts INTEGER, payload BLOB,         -- JSON, zstd when large
                         final INTEGER DEFAULT 1);                    -- 0 = stream delta, can move to archive
CREATE INDEX event_stream ON event(stream_kind, stream_id, seq);
CREATE TABLE terminal   (id TEXT PRIMARY KEY, workspace_id TEXT, target TEXT, title TEXT, shell TEXT,
                         cwd TEXT, cols INTEGER, rows INTEGER, pid INTEGER, pid_start INTEGER,
                         state TEXT, exit_code INTEGER, bytes_total INTEGER,
                         created_at INTEGER, ended_at INTEGER);
CREATE TABLE terminal_segment (terminal_id TEXT, first_offset INTEGER, last_offset INTEGER,
                         path TEXT, compressed INTEGER, PRIMARY KEY (terminal_id, first_offset));
CREATE TABLE process    (pid INTEGER, pid_start INTEGER, pgid INTEGER, owner_kind TEXT, owner_id TEXT,
                         started_at INTEGER, ended_at INTEGER, exit_code INTEGER,
                         PRIMARY KEY (pid, pid_start));
CREATE TABLE archive    (month TEXT PRIMARY KEY, path TEXT, first_seq INTEGER, last_seq INTEGER,
                         bytes INTEGER, sha256 TEXT);
CREATE TABLE blob       (hash TEXT PRIMARY KEY, path TEXT, bytes INTEGER, created_at INTEGER);
```

- One host-wide `seq` makes reconnect simple. The client sends its last `seq` and gets every later event for its subscriptions.
- IDs are UUIDv7 text, so a client can create one offline and two hosts never collide.
- Token deltas are stored as they arrive with `final = 0`, so a reconnect in the middle of a reply is exact. When the message completes, one `final = 1` event holds the whole message.

**Keep everything. Compact, do not delete.**

- Hot database: all metadata, all `final` events, and the deltas of recent days.
- Compaction job: copy old `final = 0` rows, and later whole old months, to `archive/events-YYYY-MM.jsonl.zst`. Fsync, check the hash, write the `archive` row, then remove the rows from the hot table in one transaction. The data moved. It was not deleted.
- Terminal logs: 8 MB segments, zstd at rotation.
- Snapshots: `VACUUM INTO 'backup/state-YYYYMMDD.db'` each night. [U]
- The provider transcripts under each `CLAUDE_CONFIG_DIR/projects/` are a second, independent copy.
- `idectl doctor` shows sizes and warns at 85 percent disk use. The laptop volume is at 80 percent today. [V] (L7)

### 2.10 Daemon lifecycle

- **Version and handshake.** `ided --version` prints semver, git hash, and a protocol number. The client sends `hello {protocol_min, protocol_max}`. The daemon answers `welcome {protocol, version, host_id, capabilities[]}`. Feature checks use the capability list, not version strings. Claude Code says the same about its `capabilities` array: "Check it to feature-detect instead of comparing version strings". [V] (S26) Paseo gates on `server_info.features.terminalsSurviveRestart`. [V] (S1)
- **Install and update: the Zed model.** Zed puts the server at `~/.zed_server/zed-remote-server-{RELEASE_CHANNEL}-{VERSION}`, the version "must exactly match", and `upload_binary_over_ssh` makes the client upload it. [V] (S13) Do the same: the Mac app carries three daemon builds (macOS arm64, Linux x86_64 musl, Linux arm64 musl). On connect, if the version differs, it uploads the build over SSH and asks for an upgrade. A new host then needs only SSH access. That serves the "any provider" goal.
- On macOS keep the final path fixed (`~/.ide/bin/ided`) for TCC. Upload to a temp name, verify the signature, rename over the old file, keep `ided.prev`. Never write into a running signed binary. [U]
- The iPhone cannot push over SSH. Add self-update from a signed release URL later.
- **Zero-downtime upgrade:** exec in place (2.2). The listening socket is inherited, so the port never closes. launchd `Sockets` activation with `launch_activate_socket(3)` [V] (L1) can come later for full restarts.
- **Health:** `GET /healthz` on the same listener. WebSocket ping every 15 seconds. An internal watchdog thread ends the process if the event loop stalls for 30 seconds, and launchd starts it again. On Linux use `WatchdogSec=`.
- **Metrics:** counters at `idectl metrics` and `GET /metrics` on the Unix socket only: connections, events per second, bytes per terminal, queue depth and lag per client, git process count, SQLite write time, file event rate. No OpenTelemetry in v1.
- **Logs:** JSON lines with `tracing` 0.1.44, daily rotation.
- **CLI.** `idectl` is the same binary. It talks to `~/.ide/run/ided.sock` (folder mode 0700). Commands:

  ```
  idectl status | doctor | metrics | logs -f
  idectl ws list | ws show <id> | ws procs <id>
  idectl term list | term attach <id> | term dump <id>
  idectl agents list | agents stop <id>
  idectl events tail --chat <id>
  idectl env show <ws> | env refresh
  idectl upgrade <path> | restart [--kill-sessions] | stop
  ```

  `idectl term attach` from an SSH session is the rescue tool when the client app is broken.
- `idectl doctor` checks: `claude auth status` for each config directory ("Exits with code 0 if logged in, 1 if not" [V] (S28)), `gh auth status`, git version, disk, PTY count against `kern.tty.ptmx_max`, file limit, power settings, battery limit, SQLite version.
- **Network:** listen on the Tailscale address and localhost only. Require a random token on the WebSocket upgrade. VS Code's agent host does this and answers 403 without it. [V] (S9)

### 2.11 Resource view

- **Memory per workspace** = the sum of `ri_phys_footprint` over the workspace's process tree, from `proc_pid_rusage(pid, RUSAGE_INFO_V6, ...)`. The struct also has `ri_user_time`, `ri_system_time`, `ri_lifetime_max_phys_footprint`, and disk I/O counters. [V] (L6) Footprint is the figure that Activity Monitor shows as Memory. [U]
- **CPU** = change of user plus system time over wall time. On Apple silicon these times are in Mach time units. Convert with `mach_timebase_info`. [U] This is a classic bug, so test it.
- **Tree:** every 2 seconds, list all pids, read parent pid and start time, and collect the descendants of each workspace's roots. Add processes whose working directory is in the worktree. Rust: `libproc` 0.15.0 on macOS. On Linux read the cgroup files.
- **Planning figure:** 0.3 to 0.8 GB per live `claude` process before its tools. [V] (L7) 30 agents use 9 to 24 GB of the host's 64 GB.
- Sample only while a client shows the figure. Store 1-minute values in SQLite.
- **Disk per worktree:** `du` is slow over 200 trees and counts APFS clones in full. v1: a cached nightly `taskpolicy -d throttle du -sk <path>` and a note that shared blocks count twice. Show free space of the volume in the status bar.

**Protect the CI runners on the same Mac:**

1. **Admission control in the daemon.** At most 2 heavy jobs at once (xcodebuild, test suites, package install). A limit on running agent turns. More turns wait with a visible "queued" state. Do not start a new turn when `kern.memorystatus_vm_pressure_level` is above 1 (it reads 1 on the idle laptop). [V] that the sysctl exists (L6), [U] for the levels.
2. **Priority.** Start agent process trees under a utility QoS clamp. `taskpolicy -c utility <cmd>`: "Run the program using the specified QoS clamp", and "All children of the specified program also inherit these policies". [V] (L4) The API form is `posix_spawnattr_set_qos_class_np` in `<pthread/spawn.h>`. [V] (L6) Do not use the background class. It can pin work to the 2 efficiency cores of the M1 Max. [U]
3. **Memory cap.** `taskpolicy -m <MiB>` will "run the program with specified memory limit". [V] (L4) What happens at the limit is unknown. Prototype 7. Until then use a watchdog that warns the client when a workspace tree stays above a set size. No automatic kill in v1.
4. Keep the daemon itself at `ProcessType = Interactive` so terminals stay fast. Put the clamp on agent children only.
5. Linux: `MemoryHigh=`, `MemoryMax=`, and `CPUWeight=` on the workspace scope. [U]
6. Refuse a new workspace when free disk is below 20 GB.

### 2.12 The "Local" copy on the laptop

**Yes, run it.** Reasons:

- One code path. The client only speaks the protocol. A terminal's target is a connection.
- Local terminals survive an app restart, an app update, and an app crash. VS Code has this through its pty host. Zed does not, and users asked for it in an RFC. [V] (S6)(S14)
- The same binary gets daily use in two roles.
- The later "run locally" mode with Mutagen needs a local daemon in any case.

How: the app starts `ided --role local` as a LaunchAgent (later through `SMAppService`). It listens on a Unix socket only, with no network port. The local role has terminals, the file service, and git. It has no agents in v1. Its version is always the app's version.

---

## 3. Options compared

### 3.1 Language

| Criterion | Rust | Swift | Go | TypeScript on Bun | TypeScript on Node |
|---|---|---|---|---|---|
| PTY on macOS and Linux | strong: portable-pty 0.9, pty-process 0.5.4, or 200 own lines on rustix | macOS fine. Linux: own code, swift-subprocess has no PTY | creack/pty 1.1.24, stable, old | `Bun.Terminal`, new | node-pty 1.1 stable, 1.2 beta in VS Code and Paseo |
| Single static binary | yes, musl, 10 to 20 MB [U] | Static Linux SDK, "Build only" for subprocess | yes | yes, about 100 MB | no |
| Cross-compile from the Mac | cargo-zigbuild | Swift SDKs, some friction | built in | `bun build --compile --target` | n/a |
| Daemon memory | tens of MB [U] | tens of MB [U] | tens of MB [U] | about 280 MB measured for Conductor | similar [U] |
| Crash safety | best | good | good | one uncaught error stops all | same, hence VS Code's separate pty host |
| Exec in place, fd passing | direct | possible, more work | awkward with the Go runtime [U] | uncertain | no |
| Types for the Swift client | typeshare, 1 command | native | JSON Schema step | JSON Schema step | JSON Schema step |
| Headless emulator with snapshot | vt100, libghostty-vt | SwiftTerm | none found | xterm-headless | xterm-headless |
| git, watch, SQLite, WebSocket | all mature | thin on Linux | fine, watcher weak on macOS [U] | fine | fine |
| AI agents write it | good, compiler helps | good for apps, less for systems code [U] | good | best | best |
| Prior art | Codex, Zed, shpool, zellij | none | Coder agent | Conductor, Claude Code | Paseo, VS Code |
| **Result** | **pick** | trap for the daemon | third | **runner-up** | no |

### 3.2 Terminal persistence

| | (a) daemon holds PTYs | (a) + exec in place | (b) FD bank or holder | (c) tmux -CC |
|---|---|---|---|---|
| Client disconnect | survives | survives | survives | survives |
| Planned daemon restart | sessions stop | **survive** | survive | survive |
| Daemon crash | sessions stop, history restored | sessions stop, history restored | **survive** | survive |
| Host reboot | stop | stop | stop | stop |
| Extra processes | 0 | 0 | 1 (macOS), 0 (systemd) | tmux server |
| New code | small | about 400 lines [U] | about 150 lines for the bank plus adoption logic [U]. Paseo's full worker: 4,500 lines | protocol parser |
| Byte-exact log | yes | yes | yes | no |
| Extra emulator in the path | no | no | no | yes |
| **Result** | base | **v1** | **later** | reject |

### 3.3 macOS service model

See the table in 2.5. Result: LaunchAgent in the Aqua session now, wrapped in an app bundle with `SMAppService` later.

### 3.4 Storage

| | SQLite WAL + segment files | JSONL only | SQLite only |
|---|---|---|---|
| Indexed catch-up by `seq` | yes | scan | yes |
| Terminal bytes | files, zstd, range read | files | BLOB growth, slow backup |
| Crash safety | SQLite | own recovery code | SQLite |
| Keep everything | monthly archives | easy | database grows without limit |
| **Result** | **pick** | no | no |

---

## 4. Risks and unknowns

1. **Exec in place on macOS is not tested.** `execve` from a multi-thread tokio process, kqueue state, and code signing checks at exec are the open points. If it fails, build the FD bank first.
2. **libghostty-vt 1.0 is 4 days old** and the Rust crate is third party. Fallback: vt100. If the client research does not pick libghostty for drawing, check that SwiftTerm accepts the snapshot bytes.
3. **Snapshot fidelity for the `claude` TUI** (kitty keyboard flags, mode 2026, focus events) is not measured for any candidate.
4. **TCC identity of a bare launchd binary.** Path-based or signature-based matching is from user reports only. A wrong guess means new prompts after every update, on a machine with no person at the screen.
5. **Reboot recovery needs a person** when FileVault is on: SSH unlock, then GUI login. The wired-network condition for SSH unlock is not confirmed. The owner must choose (A) or (B) in 2.5.
6. **Lid-closed operation and the battery limit** on the MacBook host are not confirmed. One report says macOS 26.5 ignored the 80 percent limit.
7. **Local Network prompts.** The first agent that connects to a LAN address triggers a prompt that only the GUI can answer.
8. **`--resume` across `CLAUDE_CONFIG_DIR` values** rests on one small test. The transcript format "changes between versions". [V] (S30) Never parse it. Pass the path.
9. **One WebSocket and head-of-line blocking.** Credit per terminal should prevent it. Measure chat latency during a 1 GB terminal burst.
10. **Disk growth.** Keep-everything plus terminal logs plus DerivedData per worktree. A daily log cap per terminal is an owner decision.
11. **PTY limit 511** on macOS is for the whole machine. CI and SSH use the same pool.
12. **Worktree git state.** This workspace's git metadata was not reachable from my shell today. I did not find the cause. It supports the daemon-owned store, but it also means I could not measure `git status` and `git worktree add` times.
13. **Claude Code changes fast.** 2.1.321 today. Its supervisor, `--bg`, and hook behavior can change the process tree under us. Pin nothing. Detect with `claude --version` and capabilities.
14. **Security of the listener.** A token plus Tailscale is enough for one owner. "Other people bring their own host" needs a real design. That is outside this topic.
15. **Rust build time** slows the edit and test loop for agents. Split the workspace into small crates and use the exec-in-place upgrade to test on the live host.

---

## 5. What to prototype first

In this order. Each has a pass condition.

1. **Exec in place (2 days).** A 300-line Rust program on macOS 26: tokio, one PTY running `zsh`, one child with pipes, one TCP listener. `SIGUSR2` makes it write state, clear `FD_CLOEXEC`, and `execve` itself. Pass: the shell keeps its pid, typed input still works, `waitpid` still reports the exit, the listener accepts, and 20 execs in a row lose no byte. Run it under launchd with the plist from 2.5 and check that `launchctl print` shows no restart.
2. **Snapshot fidelity (2 days).** Feed recorded PTY output of the `claude` TUI, vim, htop, and `less` into libghostty-vt and vt100. Take a snapshot at 50 random offsets. Apply snapshot plus tail to a fresh client emulator. Compare the final grid, cursor, and modes with a straight replay. Pass: equal grids, and Shift+Enter works in `claude` after a restore.
3. **Flow control (1 day).** `yes | head -c 1G` in a terminal with three clients: fast, 1 Mbit/s, and paused. Pass: daemon memory stays under 100 MB, the fast client stays live, the slow client reaches the final screen within 2 seconds after the burst, and a chat event in the same period arrives in under 100 ms.
4. **LaunchAgent and Keychain (half a day, on the real host).** Install the plist. From a daemon-hosted terminal run `claude auth status` for each config directory, and one `claude -p "hi"`. Then do the same from a plain SSH shell and write down the differences. Pass: all accounts work from the daemon with no `.credentials.json` fallback file.
5. **TCC across an update (half a day).** Sign two builds with the same Developer ID at the same path. Grant Full Disk Access to build 1. Replace with build 2. Pass: a child `ls ~/Documents` still works with no new prompt.
6. **Worktree speed and caches (1 day).** On the owner's largest repository: time `git worktree add`, the warm pool path, `cp -cR node_modules`, and a clean `xcodebuild` in worktree B after worktree A with compilation caching on. Pass: new workspace ready in under 2 seconds from the pool. Record the Xcode numbers to decide the DerivedData plan.
7. **Limits (half a day).** `taskpolicy -c utility` and `taskpolicy -m 2048` on a test tree. Note what happens at the memory limit and how a parallel CI build is affected.
8. **Reboot drill (1 hour, with the owner).** Restart the host. Time the path back to a working daemon. Decide FileVault (A) or (B).

Then build in this order: protocol crate with typeshare and fixtures, SQLite event log, terminals, file service, git, agents.

---

## 6. Sources

Primary sources read on 10 Nov 2026.

- S1 Paseo PR "Terminals survive daemon restarts, crashes and updates": https://github.com/getpaseo/paseo/pull/7644
- S2 Paseo server dependencies: https://github.com/getpaseo/paseo/blob/main/packages/server/package.json
- S3 Paseo terminal sources (`terminal-replay.ts`, `terminal-size-ownership.ts`, `terminal-output-coalescer.ts`, `terminal-worker-ownership.ts`, `terminal-worker-launch.ts`): https://github.com/getpaseo/paseo/tree/main/packages/server/src/terminal
- S4 Paseo changelog (0.15.0, 3 Nov 2026): https://github.com/getpaseo/paseo/blob/main/CHANGELOG.md
- S5 VS Code terminal constants (`FlowControlConstants`, `LocalReconnectConstants`): https://github.com/microsoft/vscode/blob/main/src/vs/platform/terminal/common/terminal.ts
- S6 VS Code pty service (`PersistentTerminalProcess`, `XtermSerializer`): https://github.com/microsoft/vscode/blob/main/src/vs/platform/terminal/node/ptyService.ts
- S7 VS Code terminal process (pause and resume on ack): https://github.com/microsoft/vscode/blob/main/src/vs/platform/terminal/node/terminalProcess.ts
- S8 VS Code dependencies: https://github.com/microsoft/vscode/blob/main/package.json
- S9 VS Code agent host: https://github.com/microsoft/vscode/tree/main/src/vs/platform/agentHost
- S10 Codex workspace dependencies: https://github.com/openai/codex/blob/main/codex-rs/Cargo.toml
- S11 Codex app-server: https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md
- S12 Zed dependencies: https://github.com/zed-industries/zed/blob/main/Cargo.toml
- S13 Zed remote development: https://zed.dev/docs/remote-development
- S14 Zed RFC, persistent terminal sessions: https://github.com/zed-industries/zed/discussions/50584
- S15 shpool: https://github.com/shell-pool/shpool/blob/master/README.md and https://github.com/shell-pool/shpool/blob/master/CONFIG.md
- S16 zmx: https://github.com/neurosnap/zmx and https://zmx.sh/architecture
- S17 libghostty-vt C headers (`formatter.h`, `snapshot.h`, `terminal.h`) and tag `vt-1.0.0`: https://github.com/ghostty-org/ghostty/tree/main/include/ghostty/vt and https://github.com/ghostty-org/ghostty/tree/vt-1.0.0
- S18 libghostty-vt Rust crate: https://crates.io/crates/libghostty-vt and https://github.com/uzaaft/libghostty-rs
- S19 vt100 crate: https://github.com/doy/vt100-rust
- S20 tmux manual: https://github.com/tmux/tmux/blob/master/tmux.1
- S21 zellij session resurrection: https://zellij.dev/documentation/session-resurrection.html
- S22 mosh: https://mosh.org/
- S23 Eternal Terminal: https://github.com/MisterTea/EternalTerminal
- S24 WezTerm multiplexing: https://wezterm.org/multiplexing.html
- S25 Claude Code authentication and credential storage: https://code.claude.com/docs/en/authentication
- S26 Claude Code programmatic use: https://code.claude.com/docs/en/headless
- S27 Claude Code agent view and supervisor: https://code.claude.com/docs/en/agent-view
- S28 Claude Code CLI reference: https://code.claude.com/docs/en/cli-reference
- S29 Claude Code environment variables: https://code.claude.com/docs/en/env-vars
- S30 Claude Code sessions and transcripts: https://code.claude.com/docs/en/sessions
- S31 Claude Code troubleshooting (Keychain): https://code.claude.com/docs/en/troubleshoot-install
- S32 Apple TN3179, local network privacy: https://developer.apple.com/documentation/technotes/tn3179-understanding-local-network-privacy
- S33 Apple Platform Security, FileVault: https://support.apple.com/guide/security/sec8447f5049/web
- S34 Apple, automatic login: https://support.apple.com/en-us/102316
- S35 Apple forum, responsible process: https://developer.apple.com/forums/thread/731504
- S36 SQLite WAL-reset bug and release history: https://www.sqlite.org/wal.html#the_wal_reset_bug and https://sqlite.org/changes.html
- S37 Git release notes 2.52 to 2.56: https://github.com/git/git/tree/master/Documentation/RelNotes
- S38 gitoxide status: https://github.com/GitoxideLabs/gitoxide/blob/main/crate-status.md
- S39 systemd: https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html and https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html
- S40 Linux inotify limits: https://github.com/torvalds/linux/blob/master/fs/notify/inotify/inotify_user.c
- S41 Rust platform support: https://doc.rust-lang.org/rustc/platform-support.html
- S42 typeshare: https://github.com/1Password/typeshare
- S43 swift-subprocess: https://github.com/swiftlang/swift-subprocess
- S45 SwiftTerm: https://github.com/migueldeicaza/SwiftTerm
- S49 Versions and licenses: GitHub releases API (`gh api repos/<owner>/<repo>/releases/latest`), https://crates.io, https://go.dev/VERSION?m=text, https://static.rust-lang.org/dist/channel-rust-stable.toml

Secondary sources and search summaries. Claims that rest on these are marked [U].

- S44 Swift Static Linux SDK guide and forum thread: https://www.swift.org/documentation/articles/static-linux-getting-started.html and https://forums.swift.org/t/static-linux-sdk-regression-on-6-4-duplicate-symbols/87685
- S46 Bun PTY: https://bun.com/blog/bun-v1.3.5 and https://bun.com/docs/runtime/child-process
- S47 macOS 26.4 charge limit: https://appleinsider.com/articles/26/02/17/macos-tahoe-264-adds-a-charge-limit-slider-to-preserve-your-macbook-battery and https://discussions.apple.com/thread/256286525
- S48 Xcode 26 compilation caching: https://developer.apple.com/documentation/xcode-release-notes/xcode-26-release-notes and https://forums.swift.org/t/about-swift-shared-cache-across-machines/81850
- S50 Apple forum, daemons and the keychain: https://developer.apple.com/forums/thread/656000 and https://developer.apple.com/forums/thread/759976
- S51 User reports, TCC entries per Claude Code version: https://claudeissues.com/issue/74234-macos-full-disk-access-tcc-prompts-reappear-on-every-auto-update-per-version-bin
- S52 FileVault SSH unlock, wired network reports: https://mjtsai.com/blog/2025/09/22/tahoe-filevault-icloud-keychain-and-ssh/

Local checks on the laptop (macOS 26.6.2, build 25G83). All read-only.

- L1 `man launchd.plist`
- L2 `man pmset`, `pmset -g custom`
- L3 `man caffeinate`
- L4 `man taskpolicy`
- L5 `man cp`, `man 2 clonefile`, `man 3 copyfile`
- L6 SDK headers: `sys/resource.h`, `libproc.h`, `sys/proc_info.h`, `sys/spawn.h`, `pthread/spawn.h`, `sys/event.h`, `FSEvents.h`. `sysctl kern.memorystatus_vm_pressure_level`
- L7 `ps -axo pid,ppid,rss,comm`, `sysctl kern.tty.ptmx_max kern.maxfilesperproc`, `launchctl limit maxfiles`, `df -h`
- L8 Conductor install: `file`, `strings`, `otool -L`, and `ls` on its runtime binary, its bundled `claude` 2.1.321 binary, and its data folder
- L9 `sqlite3 --version`, `git --version`
- L10 `man fdesetup`
- L11 `man launchctl`
- L12 `gh pr view --help`, `gh pr checks --help`, `git help -c`, `git status -h`
