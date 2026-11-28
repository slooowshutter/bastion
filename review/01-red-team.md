# 01. Red-team review of the technical design

Date: 10 Nov 2026. Scope: ARCHITECTURE.md and PLAN.md, against research reports 01, 02, 04, 05, 06 and 08, and section 2.2 of report 03.

Method: I read the documents, ran small test programs for the operating system claims, and read live primary sources for the outside facts. I did not change any plan file.

## Result in 8 lines

1. v0 should use the Keeper, for PTY masters only. I tested the mechanism on this Mac and it works (in a shell session, not yet under launchd). Exec in place is smaller, but one failed start after `execve` ends every session.
2. The Keeper text makes three false statements for macOS and has no rules for the Keeper's own life cycle (finding 1).
3. `CLAUDE_CODE_PROJECT_DIR_NAME=<workspaceID>` and one closed folder for each account remove the owner's memory, rules, skills and settings from every chat (finding 2).
4. The sync protocol can show a wrong state with no warning in three cases: a terminal after an engine crash, a reused sequence number, and repeated keys (finding 3).
5. A `vt100` snapshot is not sufficient for `claude` and `codex`. It has no scrollback, no alternate screen switch and no keyboard protocol state, and nothing answers terminal queries (finding 4).
6. Keep-everything storage grows by about 220 to 300 GB each year before terminal logs. Terminal logs have no limit (finding 5).
7. Keep Protocol Buffers. Do not send proto3 JSON on the wire. Both JSON decoders reject unknown fields by default (finding 9).
8. v1 leaves out four things that only a remote host makes necessary: a view of a dev server, image paste, a signal when the laptop is closed, and deep edits on host files (finding 8).

## Evidence base

### Measurements on this laptop (macOS 26.6.2, arm64, Python 3.13)

The test programs are in `/tmp/bastion-redteam.JirpYF/` with a `README.txt`. They ran in a normal shell session, not under launchd, and not from a Rust tokio process.

| ID | Test | Result |
|---|---|---|
| M1 | Control. One process holds the only PTY master. `kill -9` on that process. | The shell is gone in less than 1 second. |
| M2 | A second process keeps a duplicate of the master. `kill -9` on the first process. | The shell stays alive. Its parent is now PID 1. `waitpid` in a new process gives `ECHILD`. The new process took the descriptor over a Unix socket (`SCM_RIGHTS`), typed a command, and got the answer. |
| M3 | kqueue `EVFILT_PROC` with `NOTE_EXIT` and `NOTE_EXITSTATUS` on the adopted PID, then `exit 7`. | Event data `0x700`: exit status 7. It works for a process that is not a child. |
| M4 | The shell ends while no process reads the master. | Case "no unread output": the process is gone, kqueue gives `ESRCH`, the status is lost. Case "unread output": the process stays in exit state (`E` in `ps`), ignores `kill -9`, still answers `kill(pid, 0)`, and kqueue gives `ESRCH`. It completes at the first read of the master. |
| M5 | Kernel buffer when nobody reads. | PTY output: 1,024 bytes (cooked and raw). PTY input: 1,022 bytes. Pipe: 65,536 bytes. |
| M6 | Child on pipes. The holder keeps stdin and stdout, not stderr. `kill -9` on the engine. | The child is dead in less than 2 seconds (`SIGPIPE` on its next stderr write). With stderr held, it stays alive. |
| M7 | `/opt` on macOS. | `/usr/share/firmlinks` lists `/opt`, so it is on the Data volume. `ls -ldO /opt` shows the `hidden` flag. `tmutil isexcluded /opt` says Included. Spotlight: `mdfind -onlyin /opt -count -name README` gives 0. The same query in a workspace under `~/conductor` gives 11. |
| M8 | `~/Library/Developer/Xcode/DerivedData` on the laptop. | 7.4 GB in 6 folders. 5 of them carry what looks like a workspace name. Archive of a workspace does not remove such a folder. |
| M9 | `man 2 execve`, `man launchd.plist`. | `execve` keeps descriptors without close-on-exec and lists no error for a process with several threads. `AbandonProcessGroup`: "When a job dies, launchd kills any remaining processes with the same process group ID as the job." |

### Outside facts read today

| ID | Fact | Source |
|---|---|---|
| D1 | With `CLAUDE_CODE_PROJECT_DIR_NAME`, "Claude Code then stores that session's transcripts and auto memory under your name." A resume restores scheduled tasks, but "Background Bash and monitor tasks aren't" restored. | https://code.claude.com/docs/en/sessions.md |
| D2 | Default: "all worktrees and subdirectories within the same repo share one auto memory directory." `autoMemoryDirectory` "is read from any settings scope: user, project, local, policy, or `--settings`." | https://code.claude.com/docs/en/memory.md |
| D3 | "`--bare` ... will become the default for `-p` in a future release." Bare mode reads no OAuth login and also skips hooks, CLAUDE.md, auto memory, MCP discovery and background tasks. "If your consumer reads the stream slowly, Claude Code waits for the queued output to drain before exiting ... capped at 30 seconds." | https://code.claude.com/docs/en/headless |
| D4 | `vt100` 0.18.1: `state_formatted()` calls only `write_contents_formatted` and `write_input_mode_formatted`. The contents are the visible rows. The input modes are application keypad, application cursor, bracketed paste, mouse mode, mouse encoding and cursor style. The file has no code for mode 2026, mode 1004, the kitty keyboard protocol, OSC 8, or any reply to a query. | https://docs.rs/vt100/latest/vt100/struct.Screen.html , https://github.com/doy/vt100-rust/blob/main/src/screen.rs , `src/grid.rs` |
| D5 | Fullscreen rendering in the `claude` terminal UI is "a research preview" that the user turns on (`CLAUDE_CODE_NO_FLICKER`). The default UI draws in the normal screen. `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS` "Requires either the Agent SDK or `--print`". | https://code.claude.com/docs/en/env-vars |
| D6 | The Codex terminal UI asks the terminal for the cursor position. With no answer it stops with crossterm's "The cursor position could not be read within a normal duration". | https://github.com/openai/codex/pull/9293 (merged 21 Jan 2026) |
| D7 | swift-protobuf: `public var ignoreUnknownFields: Bool = false`. When it is true, "unknown enum values ... [are] silently ignored". pbjson-build 0.9.0: `ignore_unknown_fields` ("Don't error out in the presence of unknown fields") and `ignore_unknown_enum_variants` ("instead return the enum default") are options that are off by default. | https://github.com/apple/swift-protobuf/blob/main/Sources/SwiftProtobuf/JSONDecodingOptions.swift , https://docs.rs/pbjson-build/latest/pbjson_build/struct.Builder.html |
| D8 | XNU: `PTMX_MAX_DEFAULT 511`, `PTMX_MAX_HARD 999`, and the sysctl `kern.tty.ptmx_max` is read-write. | https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/tty_ptmx.c |

---

## Findings, most severe first

### 1. BLOCKER. The Keeper text is wrong for macOS in three places, and its life cycle rules are missing

**Where:** ARCHITECTURE.md section 3.2, section 16 prototype 1, section 17 item 1. PLAN.md section 5.3 and section 7 test 1.

**What is wrong:**

1. "While the engine is down, the kernel buffers output." The kernel holds 1,024 bytes for a PTY and 65,536 bytes for a pipe (M5). Each program that prints stops after that. If the engine dies soon after a start, launchd waits until `ThrottleInterval` has passed (5 seconds in the plist of research 04, 10 by default). Every terminal stands still for that time, and for all the time that a broken build needs a fix.
2. "Nothing is lost." This is true only for a planned stop that drains first. After a crash, the bytes that the engine read but did not write to the log are gone. For an agent on pipes, one JSON line can be cut in the middle. Claude Code queues output in its own memory. At exit it waits at most 30 seconds for a slow reader (D3). What is still queued after that is lost.
3. "The Keeper is the smallest form of that lesson." The four products run a terminal host that reads all the time. The Keeper never reads. It is the "FD bank" that research 04 put after exec in place (04 sections 2.2 and 3.2). Research 02 risk R18 says for agents: "v1: accept it and resume." The text gives no reason for either change.
4. The Keeper holds "the stdin and stdout pipes of agents". stderr is missing. A child died at its next stderr write (M6).
5. Exit status (section 17 item 1) has a clear answer now. The new engine gets the status only for a process that still runs at adoption (M3). A process that ended, or started to end, while the engine was down has no status (M4).
6. No rule says who starts the Keeper, which process group it has, what the engine does when the Keeper dies, when a descriptor is released, and in which order adoption runs. A Keeper that keeps masters of closed terminals uses up the PTY pool of the whole Mac. The pool is 511 (D8), and SSH logins and CI use the same pool.
7. Prototype 1 uses "one piped child", not `claude`. It cannot show a cut JSON line or a lost approval request. Its pass condition "20 restarts lose no byte" passes with planned stops and does not test a crash.

**Evidence:** M1 to M6, M9, D3, D8. Research 04 sections 2.2 and 4 item 1. Research 02 section 2.7 and R18.

**Fix. Decision:** v0 uses the Keeper for PTY masters only. Reason to write down: exec in place covers planned restarts only, and a new build that fails after `execve` closes every descriptor. That failure is the most frequent one while the owner builds the engine with the engine.

Replace the "Design" paragraph and its three bullets in section 3.2 with:

> Design: a separate launchd job, the Keeper, keeps one duplicate of each PTY master. It moves no bytes. It has four commands: put, take, drop and list. It is not a child of the engine and it is not in the engine's process group.
>
> - Planned stop: the engine stops reading, writes the log, and exits. Programs that print wait. On macOS a PTY holds 1,024 bytes and a pipe holds 65,536 bytes.
> - Crash: the shells stay alive. Bytes that the engine read but did not log are lost. The new engine starts a new epoch for each terminal, writes a gap mark in the log, and changes the PTY size by one row and back so that full-screen programs draw again.
> - Adoption order: take the descriptor, read the master until it is empty, then check the process. A process in exit state still answers `kill(pid, 0)`.
> - Exit status: the engine registers a kqueue process event with `NOTE_EXITSTATUS` for each adopted process. A process that ended while the engine was down gets the status "unknown".
> - Release: when a terminal ends, the engine sends drop. At each start the engine compares list with its database and drops each descriptor that it does not know. `bastion doctor` shows the count against `kern.tty.ptmx_max`.
> - If the Keeper dies, the engine sees the closed socket and puts every descriptor again.
> - Agents on pipes (v1): a planned stop hands over stdin, stdout and stderr at a line end, and the new engine sends `initialize` again. After a crash the engine does not trust the pipes. It stops the agent and starts it with `--resume`.

Replace the pass condition of prototype 1 with:

> 20 planned restarts lose no byte. 20 restarts with `kill -9` keep every shell alive, and each one gives a new epoch and a gap mark. A shell that exits while the engine is down shows "ended, status unknown". The Keeper holds 0 descriptors after all terminals close. All of this works under the LaunchAgent. `ls ~/Documents` in an adopted shell shows no new permission prompt. For v1, repeat the crash test with `claude` in the middle of a turn.

Replace the first Keeper sentence in PLAN.md section 5.3 with:

> A small helper process, the "Keeper", keeps the terminals alive when the engine restarts or crashes. A planned restart loses nothing. A crash can lose the last bytes of output, and the app marks that place.

---

### 2. BLOCKER. The account folder and the project folder name remove the owner's memory, rules and settings from every chat

**Where:** ARCHITECTURE.md section 6.2 "Session files", section 3.4 (`accounts/`), section 7, section 13. PLAN.md section 5.5.

**What is wrong:**

1. `CLAUDE_CODE_PROJECT_DIR_NAME=<workspaceID>` moves auto memory together with the transcripts (D1). The default is one memory folder for all worktrees of a repository (D2). With the design, each new workspace starts with an empty memory, and what an agent learns in one workspace never reaches the next. The owner makes about 10 workspaces each day and uses memory now: this review session loaded a memory index from the project folder of the main repository.
2. "One folder for each account" is a full Claude configuration folder: `settings.json`, the user `CLAUDE.md`, skills, plugins, agents, hooks and memory. The design shares none of them. A chat that moves to account B then runs with other rules. The owner's account b links these folders to account a today (research 08 section 2.2). Research 08 (section 3.4, step 3, item 4) copies this setup to the host. Section 13 does not.
3. Section 13 copies the old session folders "to the same absolute paths", which is `~/.claude/projects/`. The engine starts Claude with `CLAUDE_CONFIG_DIR=/opt/bastion/accounts/...`. A resume by ID searches the project folders of the active configuration folder, so the engine will not find the migrated chats. This last point is my reading of D1. Test it in the pilot.
4. A `claude` that the owner types in an engine terminal (all of v0 and v0.5) has neither variable. D1: without the name variable "it reads and writes the derived directory again". Those sessions land in another folder than the sessions of the chat driver.
5. Prototype 8 checks only that a resume works. It does not check memory.

**Evidence:** D1, D2. Research 08 section 2.2. Research 06 section 2.4 chose the variable for path independence and did not look at memory.

**Fix.** Replace the "Session files" bullet in section 6.2 with:

> - **Session files:** the engine starts Claude with `CLAUDE_CONFIG_DIR=<account folder>` and `CLAUDE_CODE_PROJECT_DIR_NAME=<workspaceID>`. It also passes `--settings '{"autoMemoryDirectory": "/opt/bastion/memory/<repoID>"}'`, so all workspaces and all accounts of one repository share one memory folder, as Claude Code does by default. The engine writes the same key to `.claude/settings.local.json` in each worktree and exports both variables in each engine terminal, so a `claude` that the owner types uses the same folders.
> - **Shared configuration:** each account folder links `settings.json`, `CLAUDE.md`, `skills`, `plugins`, `agents`, `commands` and `hooks` to one folder, `/opt/bastion/accounts/claude-shared/`. Only the login differs between accounts.

Add to section 13: "Copy the shared Claude setup and each repository's `memory/` folder to the host (research 08, section 3.4, step 3). The engine resumes a migrated chat by the absolute path of its transcript file." Add to the pass condition of prototype 8: "Memory that the Mac session wrote is loaded by the next workspace of the same repository."

---

### 3. MAJOR. Three cases where a client shows a wrong state and does not know it

**Where:** ARCHITECTURE.md section 4.4 (table, rules 2 and 3), section 5 items 5 and 7, section 3.5.

**What is wrong:**

1. **Terminals have no epoch.** The table gives terminals "a byte offset" only. After an engine crash the Keeper keeps the PTY alive, but the log can be shorter than what a viewer already received. The new engine gives new bytes the same offsets. The viewer asks for a later offset and never gets them. Research 05 risk 5 says "terminal epochs must follow [the holder's] life". Research 06 section 2.7 has a `bootID`. The design has neither.
2. **A sequence number can be used twice.** No rule says that an event goes to clients only after its row is committed. Research 04 section 2.9 groups inserts for 5 ms. If the engine sends `seq` N, crashes, and gives N to another event after the restart, the client drops the new event as a duplicate (rule 2). T3 Code commits events and receipts in one transaction for this reason (research 01 section 2.3).
3. **Keys can arrive twice.** The host's count of received input is in engine memory. After an engine restart the client sends the last 2 seconds of keys again, although the shell already got them. The second "y, Return" answers the next question.

**Fix.** Replace rule 3 in section 4.4 with:

> 3. Every log stream has an epoch, terminals included. A terminal position is `{epoch, offset}`. The engine sends an event or a byte only after it wrote it to the journal or to the byte log. When the engine starts and finds no clean-stop marker, it makes a new epoch for every stream. The client then drops its copy and takes a snapshot.

Add to section 5 item 7: "After an engine restart the client never sends old keys again. It drops them and shows a notice."

---

### 4. MAJOR. A `vt100` snapshot is not sufficient for `claude` and `codex`, and nothing answers terminal queries

**Where:** ARCHITECTURE.md section 5 items 3, 5 and 9, and "Parts". Section 14 "Terminal recordings". PLAN.md section 4, the v0 "done when" cell.

**What is wrong:**

1. `state_formatted()` writes the visible rows and six input modes (D4). It does not write scrollback, the switch to the alternate screen, the scroll region, the kitty keyboard flags, focus reports (mode 1004) or synchronized output (mode 2026).
2. The default `claude` screen draws in the normal screen, so its history is scrollback (D5). After a long break the owner gets one screen and cannot scroll through the hour he missed. That is the main reason to open the laptop.
3. The lost keyboard flags can make Shift+Enter send the prompt. Research 04 section 2.3 warns of exactly this.
4. For vim, htop and the fullscreen `claude` mode, the snapshot paints the alternate screen content on the normal screen. When the program exits, the earlier screen is wrong. The test in section 14 ("a snapshot plus the tail must equal a straight replay") will fail.
5. Nobody answers terminal queries when no viewer is attached. `codex` asks for the cursor position at start and stops with an error when no answer comes (D6). With two viewers, both answer, and the program gets the answer twice as typed input. `vt100` makes no answers (D4).
6. Item 9 removes query sequences from the replay. That changes the byte count against the offsets. It does not solve point 5.
7. A snapshot at an offset inside an escape sequence or inside a UTF-8 character prints garbage when the tail follows.
8. "If the offset is close" has no number. The byte log on disk is the truth, so the host can send exact bytes for a much longer break than the 8 MiB in memory.
9. Research 03 and research 04 both say "use libghostty-vt on the host now". The design gives its age as the reason and does not list what `vt100` loses.

**Fix. Decisions:**

1. The host emulator answers every query. Viewers never answer. With `vt100` the engine must write these answers itself (about ten sequences).
2. Replace item 5 with: "The client sends `{epoch, offset}`. If it is less than 32 MiB behind, the host sends the exact bytes from the disk log. If not, the host sends a snapshot: the last 5,000 lines of scrollback, then the normal screen, then the alternate screen if it is active, then the modes. A snapshot starts only at an offset where the parser is between sequences."
3. The engine keeps the modes that the emulator does not track (kitty keyboard flags, 1004, 2026, scroll region) and adds them to the snapshot. After each snapshot it changes the PTY size by one row and back.
4. Add to the pass condition of prototype 3: "After a 1-hour break you can scroll through the whole hour. Shift+Enter adds a line in `claude`. After you quit vim, the earlier shell screen is back. `codex` starts with no viewer attached." If `vt100` fails one of these, v0 uses libghostty-vt on the host.
5. PLAN.md section 4, v0: "... You open it, the terminal shows the correct screen, and you can scroll back through that hour."

---

### 5. MAJOR. Storage has no limit, three copies of each chat, and no answer for a full disk

**Where:** ARCHITECTURE.md section 3.5, section 12 item 6. PLAN.md section 3 principle 6 and section 9.

**Estimate with the owner's numbers (research 08 section 2.2):**

| Data | Owner's number | One year |
|---|---|---|
| Claude transcripts, kept because the cleanup period is set high | 9.2 GB in 30 days | about 110 GB |
| Codex sessions | 3.4 GB from July to November, mostly compressed | about 10 GB |
| Engine raw journal: the same frames again, plus every partial delta | no number. My estimate: more than 110 GB raw, 15 to 25 GB after zstd | 15 to 25 GB |
| Chat items in SQLite | Conductor's database: 8.8 GB for 1.4 million messages in 8 months | about 13 GB in one file |
| Scratch folders of archived workspaces | 47 GB for 1,241 archives, 38 MB each | 70 to 140 GB |
| **Sum before terminal logs** | | **about 220 to 300 GB** |
| DerivedData, outside the root | about 1.2 GB for each workspace that builds (M8) | not bounded |
| Terminal logs | no number | not bounded |

The disk of the home Mac is not known (PLAN.md section 10). The laptop is 80 percent full (research 04).

**Failure modes:**

1. "The host reads each terminal at full speed and writes every byte to a log", "Always". One loop that prints output which does not compress can fill the disk in hours (my estimate, not measured). A full disk then breaks SQLite commits, git object writes and the agents' own transcripts at the same time. Research 04 risk 10 calls a daily cap "an owner decision". The design took "always" and PLAN.md section 9 does not ask the owner.
2. Each chat is stored three times: the vendor transcript, the raw journal and the SQLite items. Research 01 recommendation 6 says: "Do not build a second transcript database in v1." Nimbalyst found about 60 percent dead weight in raw Claude frames (research 01 section 2.3).
3. Archive removes the worktree. DerivedData is under `~/Library` with a name made from the project path, so it stays (M8). Research 04 made this prototype 6. The design does not mention DerivedData.
4. The snapshot commits write objects into the one store that all worktrees of a repository share. An untracked 2 GB file that is not ignored is hashed and stored. `git gc --auto` then starts behind an agent's own git command and packs a store that 50 worktrees use, at a time that the engine did not choose.
5. "A daily disk snapshot of `/opt/bastion`" names no tool. An APFS snapshot covers the whole volume and stays on the same disk. Time Machine includes `/opt` by default (M7), with every `node_modules` folder.
6. Terminal logs and raw frames keep every secret that reached a screen or a tool result. There is no command to remove one.

**Fix. Decisions:**

1. Add to PLAN.md section 9: "Terminal log limit. My default: 256 MiB for each terminal each day. Above that the log keeps the start and the end of the day and writes a mark with the number of dropped bytes."
2. Add to section 3.5: "Below 30 GB of free disk the engine stops terminal logs, refuses new workspaces and alerts. Below 10 GB it pauses agents at the next turn boundary. The engine keeps a 5 GB reserve file that it removes in that case."
3. Change the raw frames row to: "Exactly as the agent sent them, except `stream_event` partial frames. The final message frame repeats their content in full."
4. Add: "Each workspace builds with `-derivedDataPath /opt/bastion/cache/dd/<workspaceID>`. Archive removes that folder. It is a cache, not work."
5. Add: "The repository store has `gc.auto 0`. The engine runs `git maintenance` under the repository lock. A snapshot skips a file above 50 MB and lists it. Each workspace has one snapshot ref with a chain of commits."
6. Replace the last sentence of the storage rules with a named backup: tool, target disk, schedule, and the exclusions (`node_modules`, `cache/`).
7. Add: "`bastion purge --terminal <id>` and `--chat <id>` remove the logs after a typed confirmation. This is the only delete in the product."

---

### 6. MAJOR. The Claude driver: the idle stop kills background work, and five more life cycle gaps

**Where:** ARCHITECTURE.md section 6.2, section 6.6, section 16 prototypes 4 and 6.

**What is wrong:**

1. "The engine stops a Claude process after 1 hour of idle time." Background shell commands and monitors live inside that process and are not restored at a resume (D1). Scheduled tasks cannot run while the process is down. Research 01 section 2.1 names this as Paseo's "hard limit". The design copied the 1-hour rule without a condition. A dev server that an agent started will stop one hour after the last message.
2. An approval request never times out (research 02 R14). After a crash and a `--resume`, the old request ID is dead, but the card is still in engine state. A client can show a card that no agent waits for.
3. Section 6.2 passes `-p`. Research 02 section 2.1.1 says: "Pass `-p` explicitly in our adapter only if the prototype shows that it is necessary." `--bare` will become the default for `-p` (D3). D5 gives one reason to keep `-p`. The design states neither. Bare mode also removes hooks, CLAUDE.md, auto memory and background tasks, but the contract check in section 6.6 looks at the login only.
4. The pin does not cover the terminal. A `claude` that the owner types comes from `PATH` and updates itself (research 02 section 2.9). It can write a transcript that the older pinned binary must resume later.
5. Research 02 prototype 6 asked for 10 parallel sessions on one account folder (R17: "Safe limits UNVERIFIED"). Section 16 dropped the test. The owner runs about 20.
6. Section 6.6 does not say who starts a promotion. With 5 releases each week it must run without the owner, or the pinned version goes stale. Research 04 risk 13 says "Pin nothing." The design does not say why it chose the opposite.

**Fix. Replacement text:**

- Idle chats: "The engine stops a Claude process after 1 hour only when the session state is idle, the last `background_tasks_changed` set is empty, no approval is pending and no scheduled task is pending."
- Section 6.1: "When an agent process ends, the engine resolves its pending approvals as `expired`. An answer to an expired request returns `expired`, and the client removes the card."
- Prototype 4: "Run the command with and without `-p` and record what each form loses." Contract suite: "Check the four things that bare mode removes: the subscription login, the user `CLAUDE.md`, one hook and one background command."
- Section 6.6: "Engine terminals put `agents/claude/current` and `agents/codex/current` first in `PATH` and set `DISABLE_AUTOUPDATER=1`. Each night the engine puts the vendor's `stable` release in `candidate`, runs the suite, and promotes on pass. A failure sends a notice." Cite research 02 section 2.9 as the reason for the pin.
- Prototype 6: "20 parallel sessions on one account folder for 24 hours, across one token refresh."

---

### 7. MAJOR. "A prompt is never run twice" is not guaranteed, and deltas and size limits are not defined

**Where:** ARCHITECTURE.md section 4.1, section 4.4 rules 4 and 5, section 4.5.

**What is wrong:**

1. The dedupe table covers the step from client to engine. The engine then writes the prompt to a pipe. It cannot commit the table row and the write as one step. A crash between the two gives a lost prompt that is recorded as done, or a prompt that runs twice.
2. Rule 4: "A client that missed them gets the whole item." No rule tells the client that it missed a delta. An append is not safe to repeat. One dropped delta leaves a hole in the text until the item ends.
3. Section 4.1: "text frame = one JSON message" and "Frames are 64 KiB at most". Rule 5 allows items of 256 KiB. Research 05 has a separate `maxJson` of 1 MiB. The design lost it.
4. "After a reconnect the client sends queued prompts again." Only destructive commands have an age limit. "Yes, push it" from 6 hours ago goes to an agent that is now in another state.

**Fix. Replacement text:**

- Section 4.5: "The engine records a prompt as `accepted` before it writes to the agent. It sends the prompt with a `uuid` and starts Claude with `--replay-user-messages`. The echo from the agent marks the prompt `delivered`. At start, the engine sends again only a prompt that is `accepted` and has no echo in the journal."
- Rule 4: "Streaming text arrives as `item.delta {itemId, offset, text}` with no `seq`. The client applies a delta only when `offset` is equal to the length that it holds. If not, it fetches the item."
- Section 4.1: "A binary frame is 64 KiB at most. A JSON message is 1 MiB at most. Prototype 10 measures the delay of key echo behind a 256 KiB item."
- Section 4.5: "The client does not send a queued prompt that is older than 5 minutes. It shows it as a draft."

---

### 8. MAJOR. v1 leaves out four needs that only a remote host creates

**Where:** PLAN.md section 2 ("Most other Conductor features can stay out") and section 4. ARCHITECTURE.md section 8 "Ports", section 11 rule 7.

**What is wrong:** The "zero use" counts come from a tool that runs on the laptop. They cannot show needs that start when the work moves to the home Mac.

1. **See a dev server.** "0 port forwards" is true because `localhost` worked. On the host, a `localhost:3000` link in agent text opens the laptop. Ports are "after v1". The owner's repository has a web app.
2. **Paste an image.** In v0 and v0.5 the agents run in host terminals. The `claude` terminal UI takes an image from the clipboard of its own machine. Research 02 section 2.6 calls this "fragile from a remote client".
3. **Know that an agent waits when the laptop is closed.** v0 and v0.5 have no signal for a terminal agent. v1 has a Mac notification, and the iPhone app is "Later". Wish 1 in PLAN.md says the phone is a mirror. Research 01 section 2.6 proposes Claude Remote Control as "a free phone path for v1". Neither document mentions it.
4. **Deep edits.** PLAN.md section 4 says "Open in Cursor" covers them. Section 11 rule 7 allows it for Local only. Research 06 section 2.7 had the answer: "an SSH remote target that hostd returns". The design dropped it.

**Fix. Decisions:**

1. v0.5: a paste or a drop of an image or a file on a host terminal uploads it and types its path.
2. v0.5: the engine installs `Notification` and `Stop` hooks in the shared settings and maps them, and the terminal bell, to a Mac notification and to the sidebar state.
3. v1: one of two, to decide before v1: the tunnel for one port for each workspace, or a rewrite of `localhost:<port>` links to the tailnet name of the host.
4. v1: "Open in Cursor" for a host workspace opens the Cursor SSH remote with the fixed path. The endpoint record gets an optional `sshAlias`. Write this as a named exception to rule 1.
5. PLAN.md section 4, v1: write one line on the phone. Either "terminal chats can start with Remote Control for the Claude phone app", or "no phone before the iPhone app". The owner must see this choice.

---

### 9. MAJOR. Protocol Buffers is the right call. proto3 JSON on the wire is not

**Where:** ARCHITECTURE.md section 4.2, section 4.7. PLAN.md section 5.1.

**The concrete traps:**

1. Both JSON decoders reject an unknown field by default (D7). The rule in section 4.7, "A receiver ignores unknown fields", fails until both options are set. The first new field then breaks each older build.
2. An unknown enum name is an error by default. With the options on, swift-protobuf drops the value and pbjson returns the enum default (D7). A new chat state shows as value 0, and the user sees a wrong state.
3. swift-protobuf keeps the unknown fields of a binary message. It cannot keep them for JSON. A client cache that stores decoded JSON messages loses the fields of a newer engine. This point is from my knowledge of the library, not from a source that I read today.
4. 64-bit numbers are strings in proto3 JSON. `seq` and the byte offset are in almost every message. The examples in research 05 section 2.12 show numbers, so fixtures written by hand will be wrong.
5. Default values are not sent. `false`, 0 and "not sent" look the same. An upsert must replace the whole item.
6. prost has no JSON. `pbjson` is a second generator from another team. Its options must match those of swift-protobuf, or the two sides differ.
7. Tool inputs and raw frames are free JSON. In protobuf they become `Struct`, where every number is a double, or a string with JSON inside.
8. "A switch to binary protobuf later is one capability flag." After the first release, recorded JSON fixtures exist and "nobody edits an old fixture". The engine must then carry both encodings.
9. Research 04 recommended typeshare. The design chose protobuf and gives no reason. Typeshare has the same class of traps and no check for breaking changes, so the choice is defensible. Write that down.

**Fix. Decision:** send binary protobuf from the first day. Replace the second bullet of section 4.2 with:

> - v1 sends binary protobuf in binary frames. `bastion frames --json` prints a frame or a fixture as JSON for people and agents. Only this tool uses a JSON mapper. Vendor payloads travel in a `bytes` field that holds the original JSON.

If JSON stays, add four rules: both ignore options on, enum value 0 is always `UNSPECIFIED` and the UI shows "unknown", the cache stores raw frames, and fixtures are compared by structure and not by bytes.

---

### 10. MAJOR. Security: too much for v0, one hole on the host, and no test for the unproven part

**Where:** ARCHITECTURE.md section 10, section 4.3, section 16, section 17 item 9. PLAN.md section 5.8.

**Too much for v0 with one user:** Secure Enclave keys, a host signature with a pinned key, approval by a paired device and an audit log. Research 01 (section 2.11 item 10) and research 04 (section 2.10 and risk 14: "A token plus Tailscale is enough for one owner") recommend a token. The design took research 05 and does not say why. Item 17.9 is not proven, and section 16 has no test for it: prototype P4 of research 05 was dropped. A Secure Enclave does not exist on Linux, so a client or a test tool there needs a second key type in any case.

**Missing:**

1. On the host, "the socket permissions and the peer user ID are the authentication" (section 4.3). Every agent that the engine starts is a process of that user. One allowed shell command lets an agent answer its own approval request, type in another terminal, or pair a device. The threat table says "No protocol can stop this." That is true for a determined process. But the engine gives the full API to it by default.
2. The audit log keeps "no keystrokes and no file content". The terminal logs and raw frames next to it keep both, with no end date (finding 5, item 6).
3. A stolen laptop: revoke needs "a paired device" or SSH. The laptop held both.
4. "Open in Cursor" and links: a string from the host becomes an argument of a local command. Research 05 says: "Never run a host-supplied command on the laptop."

**Fix. Replacement text for section 10:**

> - **v0 and v1:** the engine binds to the tailnet address, asks Tailscale who the peer is, and checks one random token for each device. The token is made over SSH and kept in the laptop Keychain. Secure Enclave keys start with the iPhone app.
> - **Host socket:** approval answers, terminal input, pairing and device commands need the device token on the Unix socket too. The agent settings deny reads of `/opt/bastion/state` and the `bastion` command. This is not a boundary. It removes the one-command path.
> - **Lost laptop:** remove the laptop from the tailnet in the Tailscale admin console. Then revoke its token.
> - The client checks each host string that it gives to a local program: the host name against the endpoint record, the path against the fixed root.

---

### 11. MAJOR. The 8 seam rules are not enough: paths in tool calls, links in chat, and four dropped rules

**Where:** ARCHITECTURE.md section 11 rules 1 to 8, section 14 "Leak test".

**What is wrong:**

1. The test of rule 1 searches "the frames" for `/Users/`, `/home/` and `/opt/`. Every real session fails it. Claude tool calls carry absolute paths, and the shell prompt prints one. Research 06 rule 2 said: "The count must be 0 outside content fields (terminal bytes, agent text)". The design removed the exception.
2. The normalized events have typed path fields: `locations[]` and `file_change.changes[].path` (research 02 section 2.8). The agents fill them with absolute paths. No rule says who makes them relative. Agents also write outside the workspace, for example to `/tmp` and to plan files in the account folder. Research 06 had an opaque `HostPath` token (rule 1) and `fs.resolve {ws, text}` for paths in text (rule 4). The design dropped both, so a file link in the chat cannot open.
3. `blob.put.end` "returns the host path" (research 05 section 2.6). That is an absolute path in a typed field.
4. The design kept 8 of the 20 rules in research 06. Four of the dropped rules fail on the first Linux host: path case (5), Unicode form of names (6), file content as bytes with no newline change (7), and `TERM` and locale set by the host (19).
5. Two more leaks in daily use: `pbcopy` in an agent fills the clipboard of the host, and `open <url>` opens a browser on the home Mac that nobody sees.

**Fix.** Replace rule 1 with:

> 1. No typed protocol field carries an absolute host path. A path is a workspace ID plus a relative path. A path outside a workspace is an opaque `HostPath` token that only the engine makes and reads. The adapters convert each path in tool calls and file changes. Free text (agent text, terminal bytes, raw frames) can contain paths. The client resolves them with `fs.resolve {workspace, text}` and never parses them. The leak test searches typed fields only.

Add rules 5, 6, 7 and 19 of research 06 as rules 9 to 12. Add: "Engine terminals set `BROWSER` to a `bastion open-url` command that sends the URL to the client in focus."

---

### 12. MAJOR. Choices against a report with no stated reason, and contradictions between the documents

**Where:** as listed.

| # | The design says | A report or the other document says | Fix |
|---|---|---|---|
| 1 | Section 3.2: Keeper first, exec in place as fallback | Research 04 section 2.2: exec in place for v1, FD bank later | State the reason (finding 1) |
| 2 | Section 3.2: the Keeper also holds agent pipes | Research 02 R18: "v1: accept it and resume" | Finding 1, last bullet |
| 3 | Section 3.5: the raw journal is "the engine's own durable history" | Research 01 recommendation 6 and research 05 section 2.3: the vendor transcript is the truth | Turns made in "Open in a terminal" never reach the journal. Add: "A chat that continued in a terminal shows a marker. Those turns are in the terminal log and in the vendor transcript only." |
| 4 | Section 4.7: support protocol N and N-1, replay fixtures of every released build | Research 04 section 2.10: exact version match, and the app uploads the engine (the Zed model) | v1: exact build match and upload. Keep the additive rules. Start the fixture matrix with the first second client |
| 5 | Section 3.4: "The engine refuses a repository inside `~/Documents`" | Section 13: old worktrees "are adopted in place". 41 of 45 repositories have their root under `~/Documents` (research 08) | "The rule applies to new repositories. An adopted repository has a warning mark until it moves." |
| 6 | Section 3.4: fallback root `~/.bastion` | Section 6.2 and PLAN.md 5.6: "the same path on every host". Research 06 hard part 9: old paths go stale | Add: "A host on the fallback root cannot take a moved chat without stale paths." |
| 7 | Section 8: "Search runs on the host with ripgrep" | Research 04 section 2.8: the `ignore` and `grep-searcher` crates in process, so "the binary needs no external `rg`" | Use research 04. It fits "one binary on every host" |
| 8 | PLAN.md section 1: "the app catches up exactly" | Section 5 item 5: a snapshot of the current screen | Finding 4 |
| 9 | PLAN.md section 7: 8 tests in "weeks 1 and 2" | Section 16: prototypes 1 to 8 add up to 13 days, 16 days with 9 and 10 | Finding 14 |
| 10 | Section 5: "macOS allows 511 terminals" | 511 is the default. The limit can go to 999 (D8) | "The default is 511. `sudo sysctl kern.tty.ptmx_max=999` raises it until the next boot." |
| 11 | Section 5 item 3: 8 MiB in memory for each terminal | Research 05 section 2.3: plus a global cap, for example 512 MiB | Add the cap |

---

### 13. MINOR. `/opt` is a sound root on macOS, with four things to settle before the path is frozen

**Where:** ARCHITECTURE.md section 3.4. PLAN.md section 5.6.

**Verdict:** `/opt` is on the Data volume, needs no privacy permission, and Spotlight does not index it (M7). That last point saves CPU with 50 worktrees and is a reason for the choice that the design does not give.

**To settle:**

1. `/opt` has the `hidden` flag (M7). "Reveal in Finder" and open panels need a test.
2. Time Machine includes `/opt` (M7). Decide what it must skip.
3. Each prompt, window title and error shows a random ID. With 20 parallel tasks the owner cannot tell terminals apart. Fix: the engine sets the terminal title to the workspace name and keeps `~/bastion/<repo>/<name>` symlinks for people.
4. Xcode makes one DerivedData folder for each project path, so each new workspace builds cold. See finding 5, fix 4. Add the build cache measurement of research 04 (its prototype 6) to the home Mac test.

---

### 14. MINOR. Parts that v1 does not need, parts that are missing, and a schedule that does not add up

**Where:** PLAN.md section 7. ARCHITECTURE.md sections 4.1, 4.7, 6.6, 9, 10, 11, 16.

**v1 does not need:**

1. Secure Enclave keys, pairing approval and the audit log (finding 10).
2. Protocol N-1 support and the fixture matrix of all released builds, while one person ships both ends together (finding 12, row 4).
3. The Keeper path for agent pipes after a crash (finding 1).
4. The stored partial frames and the third copy of each chat (finding 5).
5. Bulk sockets, blob resume frames and tunnel frames. Ports are after v1, and images are small.
6. The Provisioner and Connector layers as named types. Keep the Linux run of the conformance suite. That run is the proof.
7. The manual candidate slot with a 12-step suite (finding 6).
8. The trial of the AHP Swift client, and static Linux builds for two CPU types "from the first week". One arm64 build for the Lima VM is sufficient.

**Missing, and it will hurt in the first month:**

1. A way in when the app is broken. The owner builds the app with the app. Research 04 has `term attach` from SSH as "the rescue tool". Section 3.3 does not list it.
2. A liveness rule. Research 05 has a ping each 10 seconds, dead after 2 misses, and a probe at wake. Section 4 has none. A socket that died in sleep looks open.
3. What a tab shows after a host reboot. Research 04 section 2.2 has "revive": the history, a line "host restarted", and a new shell in the same folder.
4. The four remote needs of finding 8.
5. Memory and shared settings (finding 2), a disk guard and a purge command (finding 5).

**Schedule:** prototypes 1 to 8 add up to 13 days of work. PLAN.md gives them 2 weeks. v0 needs only prototypes 1, 2, 3 and 6, which is 6.5 days. The chat list test (3 days) serves v1.

**Fix.** Replace the first sentence of "Phase 1" in PLAN.md section 7 with: "Phase 1, weeks 1 and 2: test the 4 risky parts of v0 (Keeper, connection, terminal stream, home Mac service). The 4 tests for the chat screen run after v0 works." Split the table in two.

---

## Index: the 10 attack points

| Point | Short answer | Findings |
|---|---|---|
| 1. Keeper | It works on macOS for PTY masters (M1 to M4). v0 should use it, with the rules in finding 1. Output buffers are 1 KB and 64 KB. Exit status only for a process that still runs at adoption | 1 |
| 2. Sync and terminal resume | Three silent wrong states. Deltas and the engine-to-agent step are not defined. A `vt100` snapshot is not sufficient | 3, 4, 7 |
| 3. Protocol Buffers | Yes to protobuf, no to proto3 JSON on the wire | 9 |
| 4. Storage | About 220 to 300 GB each year before terminal logs. No limit, no disk guard, no purge | 5 |
| 5. Agent drivers | The idle stop kills background work. `-p`, the pin and parallel sessions need text and tests | 6, 1 |
| 6. Fixed root | `/opt` is sound. The project folder name breaks memory | 2, 13 |
| 7. Security | A token is sufficient for v0. The host socket gives agents the full API | 10 |
| 8. Host seam | 8 rules are not enough. Paths in tool calls and links have no rule | 11, 8 |
| 9. Contradictions | 11 rows | 12 |
| 10. Over-engineering | 8 parts to cut, 5 missing parts, 13 days in 2 weeks | 14 |
