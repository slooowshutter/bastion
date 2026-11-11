# Pitwall: technical design

Companion to [PLAN.md](PLAN.md). Date: 10 Nov 2026. Status: design only. Nothing is built.

Names: `pitwalld` is the engine (host daemon). `pitwall` is its command-line tool. The "Keeper" is a helper that holds terminals open. "Pitwall" is a working name.

Evidence: each choice comes from a report in [research/](research/). Five review reports in [review/](review/) corrected this design. Section 17 lists what is still unproven. Section 18 lists facts in the research reports that the reviews corrected.

## 1. System overview

```
Mac app (Swift) ──local socket──────────────►  pitwalld --role local   (laptop)
      │
      └─────────WebSocket on Tailscale──────►  pitwalld --role host    (home Mac)
                                                  ├─ shells and agent screens in PTYs
                                                  ├─ Keeper (separate job, holds the PTYs open)    part 2
                                                  └─ claude in stream mode, one for each chat      part 3
iPhone app (later) ── same protocol ────────►  any host
```

- A **host** is a machine that runs `pitwalld`. The laptop is the host named "Local".
- A **client** holds no work.
- A client can connect to several hosts. Each host is the only source of truth for its own workspaces.
- There is no central server, no cloud relay, no Redis and no Kafka.

## 2. What each step builds

The order changed on 11 Nov 2026, twice. First: the owner does not want agents in a terminal, so the chat screen comes right after workspaces, and section 7.1 is only the emergency fallback. Second: the owner does not want versions decided for him. This document uses the 8 parts of PLAN.md section 1. Parts 4 to 8 have no fixed order: the owner chooses it. No review agent checked these changes.

| Item | Part 1 | Parts 2 and 3 | Part 6 | Other parts |
|---|---|---|---|---|
| Engine: PTY, byte log, screen snapshot, WebSocket, token check | Build | | | |
| Local engine | Child process of the app | Own background service | | |
| LaunchAgent, fixed path, deploy script | Build | | | |
| Linux build, one terminal test in a VM | Build | Full test set on 3 hosts | | |
| Keeper | No. Two engines: stable and test | Build, first item | | |
| SQLite state on the host | No. A list of terminals in a file | Build | | |
| Repositories, worktrees, sidebar with agent status from chat events | | Build | | |
| File tree, diff, PR, checks, notifications, account switch, usage, dev server link | | | Build | |
| Numbered chat events, agent adapter, chat screen | Tests | Build, Claude first | | Codex and OpenCode chat in part 5 |
| Tool hub, tools panel, MCP for all agents, sub-agents, device tool | | The hub, in part 3 | | Part 4 |
| Agent status from hooks, image upload to a terminal | | | | Only if the terminal fallback needs it |
| iPhone app | | | | Part 7 |
| Pinned agent version | | One pinned path | | |
| `buf breaking`, recorded fixtures, protocol N-1 | | | | With the first client that cannot update together with the engine |
| Hardware device keys, pairing by approval | | | | With the iPhone app |
| Client cache (GRDB) | | | If launch is slow | With the iPhone app |
| Snapshot commit at each agent turn | | | | Not planned yet |
| SSH connector, workspace move, provisioners, relay, own VM provider | | | | Part 8 |

## 3. Repository and tools

One new private repository, outside Conductor and outside `~/Documents`.

```
proto/        .proto files, the single schema source
engine/       Rust workspace: protocol, core, term, agents, work, net, keeper, cli
apple/
  PitwallKit/ Swift package: protocol codec, models, stores, transport, shared SwiftUI views
  MacApp/     AppKit shell and the heavy views
tests/        conformance suite, terminal recordings, agent contract suite
scripts/      deploy-host.sh, release
```

| Tool | Choice |
|---|---|
| Engine | Rust, tokio, axum, rusqlite with bundled SQLite, `notify` for file events, `ignore` and `grep-searcher` for search |
| Linux builds | `cargo zigbuild` to a static arm64 binary for the test VM. x86_64 when a host needs it |
| Schema | Protocol Buffers: prost in Rust, swift-protobuf in Swift |
| Swift | Swift 6 language mode, Swift Testing, XcodeGen |
| Client libraries | SwiftTerm (pinned), swift-tree-sitter, swift-markdown |
| Signing | Developer ID with one stable identity. Notarization and Sparkle start when another person runs the app |

Licenses: every dependency is MIT, Apache 2.0, BSD or ISC, except `notify` (CC0) and SQLite (public domain), which are also free to use. The repository keeps a license list. GPL projects (Zed, cmux) are read as documentation only.

## 4. The engine

### 4.1 Roles and processes

One binary, two roles. `--role host` runs on the home Mac. `--role local` ships inside the app and runs on the laptop for "Local" terminals. Both speak the same protocol.

- Every shell and every agent runs in its own session and process group.
- The engine identifies a process by its ID plus its start time, never by name.
- "Stop" sends an interrupt, then a terminate signal to the group, then a kill after a grace period.
- Rescue path: `pitwall term attach <id>` from an SSH session shows a terminal with no app. The owner builds the app with the app, so he needs a way in when the app is broken.

### 4.2 The Keeper (part 2)

Problem: when the process that holds a terminal dies, the kernel closes the terminal and the shell gets a hang-up signal.

Part 1: an engine restart stops its terminals. Reason for no Keeper in part 1: the first goal does not need it, and it is not proven under launchd (section 17, item 1). The home Mac runs two engines on two ports, a stable one for daily work and a test one for new code. The app holds one host record for each. Because of the exact build match (section 5.2), an update of the daily app also restarts the stable engine and stops its terminals. Until the Keeper exists, update the daily app only when no agent runs.

Part 2: the Keeper. It is a separate launchd job, not a child of the engine and not in its process group. It keeps one duplicate of each PTY master. It moves no bytes. It has four commands: put, take, drop and list.

A review agent tested the mechanism on the laptop, in a shell session and not under launchd: the shell stayed alive after `kill -9` of the holder, a new process adopted the descriptor, and kqueue returned the exit status of a process that is not a child.

Rules:

- **Planned stop:** the engine stops reading, writes the log, and exits. Programs that print wait. On macOS a PTY holds only 1,024 bytes, so they wait soon.
- **Crash:** the shells stay alive. Bytes that the engine read but did not log are lost. The new engine starts a new epoch for each terminal, writes a gap mark in the log, and changes the PTY size by one row and back, so full-screen programs draw again.
- **Adoption order:** take the descriptor, read the master until it is empty, then check the process.
- **Exit status:** the engine registers a kqueue process event for each adopted process. A process that ended while the engine was down gets the status "unknown".
- **Release:** when a terminal ends, the engine sends drop. At each start the engine compares the Keeper's list with its database and drops what it does not know. Leaked descriptors would use up the PTY pool of the whole Mac.
- **If the Keeper dies:** the engine sees the closed socket and puts every descriptor again.
- **Agents on pipes (part 3):** the Keeper does not hold pipes. Before a planned restart, the engine waits for each chat to reach a turn boundary and stops its agent. After the restart it starts the agent again with `--resume`. Background commands of that agent end, and the app says so before the restart. After an engine crash the engine does not trust the pipes. It stops the agent and starts it again with `--resume`.

Why not "replace the engine in place" (`execve` with open descriptors), which research report 04 preferred: it covers planned restarts only, and a new build that fails right after the replace closes every terminal. That failure is the most frequent one while the engine is built with the engine.

### 4.3 Service on the home Mac

- A LaunchAgent in the logged-in desktop session. Not a LaunchDaemon and not a process started from SSH.
- Reason: the Claude login lives in the login Keychain. A process started from SSH finds the Keychain locked, and Claude Code then writes a plaintext login file. Xcode, the Simulator and permission prompts also need the desktop session.
- Rule: every agent descends from the LaunchAgent. The `pitwall` tool over SSH only sends requests to the engine.
- The binary sits at one fixed path and is replaced by rename, signed with the same identity each time. A changed path can lose macOS permission grants.
- Key plist values: `KeepAlive` on failure, `ProcessType` `Interactive` (the default throttles CPU and disk for all children), a raised file limit, session type `Aqua`. The full plist is in `research/04-host-daemon.md`.
- CI on the same Mac: measure the effect first. Then, if needed, run agent process trees at a lower priority.

### 4.4 Disk layout

One root for new work, the same on every host: `/opt/pitwall`, owned by the user. It needs one `sudo` command at install.

```
/opt/pitwall/
  bin/pitwalld                 fixed path
  repos/<repoID>/              one main clone for each new repository
  w/<workspaceID>/             one worktree for each new workspace
  state/                       database, terminal logs, chat journals, uploads
```

- `/opt` on macOS is on the data volume, needs no privacy permission, and Spotlight does not index it. Finder hides it, and Time Machine includes it.
- For people: the engine sets each terminal title to the workspace name and keeps links at `~/pitwall/<repo>/<name>`.
- New repositories cannot live inside `~/Documents`, `~/Desktop` or iCloud Drive. An adopted Conductor repository stays where it is and shows a warning until it moves.
- Worktrees use relative links (`git worktree add --relative-paths`).
- IDs for hosts, workspaces, chats and terminals are random. A repository ID is a hash of its normalized origin URL.
- With the fixed root, Claude Code's session folder name is the same on every host, and all worktrees of a repository share one memory folder, as today. No special variable is necessary.
- Fallback without `sudo`: `~/.pitwall`. A host on the fallback root cannot take a moved chat without stale paths.

### 4.5 Storage

| Data | Where | Kept |
|---|---|---|
| Terminals (part 1) | One plain byte file for each terminal | See the limit below |
| Hosts, repositories, workspaces, chats, terminals (part 2) | SQLite, WAL mode | Always |
| Chat history | The agent's own transcript files. They are the truth | Always. The engine sets the agent's cleanup period high |
| Engine chat journal (part 3) | Raw agent frames in segment files, without the partial stream frames. An index in SQLite, no second copy of the content | Always |
| Command dedupe table (part 3) | SQLite | 7 days |

- **Terminal log limit:** 256 MiB for each terminal each day (owner decision 9). Above that the log keeps the start and the end of the day and writes a mark.
- **Disk guard:** below 30 GB free, the engine stops terminal logs, refuses new workspaces and alerts. Below 10 GB, it pauses agents at the next turn boundary.
- **Growth:** a review estimate from the owner's numbers is 220 to 300 GB each year before terminal logs. Most of it is agent transcripts and the scratch folders of archived workspaces.
- **Purge:** `pitwall purge --terminal <id>` or `--chat <id>` removes logs after a typed confirmation. Logs keep every secret that reached a screen. This is the only delete in the product.
- **SQLite:** the engine bundles SQLite 3.51.3 or later. The macOS system SQLite on 26.6.2 is 3.51.0, inside the range of a WAL bug (3.7.0 through 3.51.2).
- **Build caches:** archive also removes the Xcode DerivedData folder that belongs to the archived worktree. It is a cache, not work.
- **Backup:** uncommitted work has one copy. The tool and the target disk are open until the home Mac is inspected. The default is Time Machine to an external disk, with `node_modules` and caches excluded.

## 5. The protocol

### 5.1 Carriers and messages

- One WebSocket for each host on the tailnet. A local socket for "Local", with the same messages.
- Every message is one binary WebSocket frame: binary protobuf. Terminal bytes use a 16-byte header and raw bytes.
- `pitwall frames --json` prints a frame as JSON for people and agents. Only this tool uses a JSON mapper.
- Vendor payloads (tool inputs, raw agent frames) travel in a `bytes` field that holds the original JSON.
- A terminal frame is 64 KiB at most. A message is 1 MiB at most.
- No compression. No extra sockets at first.

Why binary protobuf and not proto3 JSON or generated Codable types: both JSON decoders reject unknown fields and unknown enum values by default, and 64-bit numbers become strings. Generated Codable types (typeshare) have the same class of traps and no check for breaking changes. Binary protobuf has neither problem, and its tool cost on day one is the same.

### 5.2 Versions

- Until a client exists that cannot update together with the engine: **exact build match**. The app carries its engine and the deploy script uploads it. A mismatch shows "update the host".
- Changes are still additive only, so the later step is cheap.
- Before the iPhone app: `buf breaking` in CI, recorded frames of each release replayed in both directions, support for the protocol version before the current one, and `minClientBuild` for a clear "update the app" screen.

### 5.3 Handshake and liveness

```
C → H  hello    { protocol, build, deviceId, token, sessionId, resume[] }
H → C  welcome  { hostId, build, os, arch, features[], limits, resume[] }
   or  reject   { code: unknown_device | revoked | update_required }
```

- Liveness: a ping every 10 seconds. Two misses close the socket. The client probes at wake, because a socket that died in sleep looks open.
- A connected socket does not prove that a view is current. Each stream shows a "catching up" mark until its resume answer is applied.

### 5.4 Streams

| Family | Streams | Position | Resume answer |
|---|---|---|---|
| **Log**: every event matters | `host` (workspaces, terminals, agent status, usage), `term:<id>`, and `session:<id>` from part 3 | `{epoch, seq}` for events, `{epoch, offset}` for terminal bytes | `current`, `delta` or `reset` |
| **State**: only the newest value matters | `fs:<workspace>`, `git:<workspace>` | A revision for each object | The host says what is stale |

Rules:

1. A client subscribes with its position. The host attaches the live feed first and compares second.
2. The engine sends an event or a byte only after it wrote it to disk. So a number is never used twice.
3. Every log stream has an epoch, terminals included. When the engine starts and finds no clean-stop marker, it makes a new epoch for every stream. The client then drops its copy and takes a fresh one.
4. `seq` grows by 1. A lower number is a duplicate. A gap stops the stream until a fetch closes it.
5. Streaming text (part 3) arrives as `item.delta {itemId, offset, text}` with no `seq`. The client applies a delta only when `offset` equals the length that it holds. If not, it fetches the item.
6. Parts 1 and 2 send a full snapshot of the `host` stream at each reconnect. A journal comes only if a measurement shows a need.

### 5.5 Commands

- Each command has an ID that the client makes once. The host records the result and returns it again for a repeat.
- A prompt (part 3) has two states. The engine records `accepted` before it writes to the agent. The agent's echo of the message marks it `delivered`. After a restart, the engine sends again only a prompt that is `accepted` and has no echo.
- After a reconnect, the client does not send a queued prompt that is older than 5 minutes. It shows it as a draft. It never repeats a destructive command without asking.

### 5.6 Relation to existing protocols

- **Agent Host Protocol (Microsoft, MIT, 1.0 on 2 Oct 2026):** the same sync idea, with an official Swift client. It also covers terminals, file read, write and watch, and diffs. It sends everything as JSON text, terminal output included, and its 1.0 specification has no worktree or pull request commands. Decision: own protocol that copies its sync idea, because of the binary terminal lane and the workspace model.
- **Agent Client Protocol:** between an editor and an agent, with no replay in its remote draft. Not used as the client protocol.

## 6. Terminals

1. **Target.** Each terminal belongs to one host. A "Local" terminal goes through the Local engine with the same code. The tab always shows the target. A Local terminal pauses while the laptop sleeps, and the tab says so.
2. **Read at full speed.** The host never pauses a terminal for a slow viewer.
3. **Copies.** The byte file on disk is the truth. A headless emulator on the host holds the current screen. Memory use for all terminals has one global cap.
4. **Reconnect.** The client sends `{epoch, offset}`. If it is less than 32 MiB behind, the host sends the exact bytes from the file. If not, the host sends a snapshot: the last 5,000 lines, the normal screen, the alternate screen if it is active, and the modes. A snapshot starts only between escape sequences.
5. **Terminal queries.** Programs ask the terminal questions, for example the cursor position. The host emulator answers. Viewers never answer. The host removes the queries from what viewers get, and frame offsets always count raw bytes. Reason: `codex` stops at start when no answer comes, and two viewers would answer twice.
6. **Modes that the emulator does not track** (keyboard protocol flags, focus reports, synchronized output, scroll region): the engine tracks them and adds them to the snapshot. After a snapshot it changes the PTY size by one row and back.
7. **Input safety.** Keys that waited more than 2 seconds are dropped with a notice. After an engine restart the client never sends old keys again.
8. **Echo speed.** Output is grouped in 5 ms windows. The first chunk after idle goes out at once.
9. **After a host reboot.** A tab shows its history, a line "host restarted", and a new shell in the same folder.
10. **Second viewer (with the iPhone app):** a credit window for each viewer, and one viewer owns the size.

Parts: SwiftTerm draws in the app, behind a `TerminalSurface` protocol. The host emulator is chosen by test: the Rust `vt100` crate with the engine's own mode tracking first. `vt100` writes no scrollback, no alternate screen switch and no keyboard protocol state by itself. If it fails the part 1 test, the host uses libghostty-vt 1.0 (6 Nov 2026, stable C interface).

Limit: macOS allows 511 terminals for the whole machine by default, shared with CI and SSH. A system setting raises it to 999.

## 7. Agents

### 7.1 Fallback: agents in terminals (not the main path since 11 Nov)

The agent is the official `claude` or `codex` screen in a PTY tab. This is ordinary use of both tools.

- **Status and notifications:** the engine installs Claude Code hooks in the shared settings: `UserPromptSubmit` (works), `PermissionRequest` and `Notification` (waits for you) and `Stop` (done). `Notification` alone is late: its permission type fires about 6 seconds after the prompt. A hook call becomes an engine event. The terminal bell is a second signal. The equivalent for Codex (its `notify` setting) is not verified.
- **Usage:** from the status line data of Claude Code (`rate_limits`), which a status line command writes to a file. It gives the 5-hour and the weekly number of an account only after a chat ran on it. It has no number for an idle account and no limit for one model.
- **Images:** a paste or a drop on a host terminal uploads the file to the workspace and types its path. A paste inside `claude` on the host would read the host's clipboard, not the laptop's.
- **Reopen on account B:** the app closes the tab and starts `claude --resume <id>` with the other account folder. One click, with a confirmation.
- **Phone:** a chat in a terminal tab can start with Claude's Remote Control, so the Claude phone app can read it, send a message and answer a prompt. Anthropic stores the transcript while connected. The docs describe Remote Control for interactive sessions and its server mode only, so a chat in stream mode has no phone path yet.
- **Links:** engine terminals set `BROWSER` to a `pitwall open-url` command, so a URL opens on the laptop. A `localhost` link is rewritten to the host's tailnet name.
- **Versions:** the owner's installed `claude` and `codex`, as today.

### 7.2 Part 3: the chat screen (the main path)

```
AgentAdapter:  probe, start, resume, fork
AgentSession:  events, send, interrupt, approve, setModel, setMode, compact, readUsage, stop
```

The engine has its own event model (session, turn, item, approval, tasks, usage, rate limit, exit). The table is in `research/02-agent-integration.md`, section 2.8.

- The engine assigns sequence numbers. It stores native frames, and derived events can be derived again after a decoder fix.
- An unknown native message becomes a `raw` event. The decoder never fails on something new.
- A pending permission request lives in engine state. When an agent process ends, the engine marks its pending requests `expired`, and the client removes the card.
- The UI shows a control only when the session reports the capability.

**Claude chat driver:**

- The unmodified `claude` binary, one long-lived process for each chat, in stream mode: `--input-format stream-json --output-format stream-json --verbose --include-partial-messages --permission-prompt-tool stdio --replay-user-messages`.
- The stream output is documented. The control messages and the value `stdio` are not in the CLI reference. They are the wire format of Anthropic's own SDK. Treat this driver as undocumented.
- A test runs the command with and without `-p` and records what each form loses. Claude's docs say that `--bare` "will become the default for `-p`". Bare mode skips the subscription login, hooks, `CLAUDE.md`, memory and background tasks.
- One process for each chat. A July 2026 issue reports that a process for each turn lost the prompt cache. Since 2.1.257 the docs say that a resumed chat reuses its recorded system prompt. A test measures both modes.
- Idle stop: the engine stops a Claude process after 1 hour only when the session is idle, no background task runs, no approval is pending and no scheduled task is pending. Background commands live inside the process and do not survive a resume.
- A live process uses 0.25 to 0.85 GB.
- Every chat has "Open in a terminal". Turns made there are in the transcript and the terminal log, not in the engine journal. The chat shows a marker.
- An API key is an option for a chat. Max and Ultra plans include a monthly API credit (100 and 200 USD) for `claude -p` with a key from the linked Console organization. How Anthropic bills a run from this app is not known.
- Version: one pinned path and the auto-updater off for the chat driver. `pitwall agents update` runs the contract suite on a new version and then switches. Why no nightly promotion: for one user a manual command is sufficient, and a nightly job is one more part to keep alive. Two rules cover the gaps. "Open in a terminal" starts the pinned binary, so a newer `claude` never writes a transcript that the pinned one must resume. The app shows a notice when the pin is 14 days behind the vendor's `stable` release. The suite checks start, streaming, allow, deny, interrupt, model change, image, resume, and the four things that bare mode removes.

**Codex:** stays in a terminal tab until part 5. The chat driver is then `codex app-server` over stdio, with types generated by `codex app-server generate-json-schema`. Known trap: the Codex sandbox makes the git folder of a linked worktree read-only, so `git commit` can need an approval.

**Other agents:** they run in a terminal tab. A generic adapter is later work.

**Composer and list (Musts from the owner's data):** a draft for each chat, a queue while the agent works, the model and effort picker, an automatic chat title, history that loads the newest part first, and text input from his dictation tool.

## 8. Accounts and usage

- The engine uses the owner's account folders as they are: `~/.claude` and `~/.claude-b`. Account b links its settings, instructions, skills, plugins, memory and session folder to account a. So every chat has his setup, and both accounts see the same sessions.
- The home Mac gets the same layout. Each account logs in once, in an engine terminal, through the vendor's own command.
- Status comes from `claude auth status` (logged in or not) and `codex login status`.
- A chat belongs to one account, and the UI shows which one. The owner chooses the account for each new chat. The app shows usage beside the choice and remembers the last one.

**At a limit**, the app shows the reset time and four choices: wait, usage credits, an API key (chat screen only), or "Continue on account B" with a confirmation.

**How the switch works:** at a turn boundary the engine stops the process and starts `claude --resume` under the other account. The documented forms are the absolute path of the transcript file, or a copy of the file into the other account's folder. The owner's shared session folder is his own setup and is not documented. One small test of it worked.

**Known costs of a switch:**

- The prompt cache is separate for each organization. The first request on the new account reads the whole chat with no cache.
- Thinking blocks from Sonnet 5.5, Haiku 5.5, Fable 5.2 and Mythos 5.2 are bound to the account. The API drops them silently for another account, unless the two accounts are linked.
- A model can be missing on the other plan. The engine passes the model at each resume.
- Mitigation: offer "compact, then switch", and show the costs in the confirmation.

**Automatic change (owner decision of 11 Nov 2026):** sequential failover. Each organization has an ordered list of accounts. A chat stays on one account until the agent reports a usage limit, then the engine resumes the chat on the next account that has usage, at a turn boundary. If none has usage, the chat waits for the first reset. The chat shows a line for each change. A setting makes the change manual. **Not built:** rotation, pooling, or a choice of the account with the most unused limit for each request. See section 15.

## 9. Workspaces, files, git and review (parts 2 and 6)

- **Workspace = one worktree on one branch**, made from the base branch of the repository after a fetch. The engine names the workspace and the branch.
- The engine copies ignored files that the repository lists, with `.env*` as the default.
- The engine writes its intent first, then acts, then checks consistency at start. This avoids orphan worktrees after a crash.
- Status groups: "in progress", "in review" and "done" come from the branch and PR state. "Backlog" and "canceled" are manual.
- Archive removes the worktree and keeps the record, the chats and the scratch folder.
- **Files:** read returns content and a revision (a hash). Write sends the base revision, and the host rejects it if the file changed. File events are "this changed" hints, never content.
- **Search** runs inside the engine. The fuzzy file finder runs in the client on a path list.
- **Git:** the engine shells out to `git` and `gh`. The host computes the diff against the merge base, and the client draws it. PR state and checks come from one batched GitHub query for each repository.
- A PR is created only on the owner's click.
- A comment on a diff line goes to the agent as a message.
- **"Open in Cursor":** for a host workspace, the app opens Cursor in its SSH remote mode with the host's SSH alias and the workspace path. This is a named exception to seam rule 1. It is not tested.
- **Dev servers (part 6):** everything runs on the host, so a web app is reached at the host's tailnet name and port. The app shows that link for each workspace. `tailscale serve` can give it HTTPS for the phone. Never a public address. A tunnel that keeps `localhost:3000` on the laptop is a later option.

## 10. The Mac app

- **Modules:** `PitwallKit` has no AppKit import, so the iPhone app can use it. `MacApp` holds the AppKit shell.
- **Heavy views are AppKit:** sidebar and file tree (`NSOutlineView`), code and diff (own `CodeView` on `NSTextView` with tree-sitter), terminal (SwiftTerm with Metal), and the chat list (`NSTableView` of blocks, one row for each paragraph, code block or tool card).
- **Chat list risk:** only the last block changes while text streams, with one update for each display frame. A web view is the fallback for that pane if the test fails.
- **State:** a connection actor owns the socket and the positions. Stores are small. Events apply through pure functions, so replay tests are simple. Terminal bytes go from the socket directly to the terminal.
- **Layout:** workspaces on the left, the chat or the main terminal in the center, files, diff and terminals on the right. The terminal "+" menu lists targets.
- **Look:** 2 to 4 real variants of the shell with sample data, built in the app at the start of part 2, in a fixed time. The owner picks one. No asset, text or name comes from Conductor.
- **Notifications:** a macOS notification when an agent stops or asks, an unread mark on the row, and "next unread".
- **Agents verify their own UI work** with a fixture launch mode, snapshot tests and screenshots.

## 11. Security

- **Listeners:** the tailnet addresses and one local socket. Never `0.0.0.0` and never a loopback TCP port.
- **Until the iPhone app:** the engine asks Tailscale who the peer is, accepts only the owner's devices, and checks one random token for each device. The token is made over SSH and kept in the laptop Keychain. The CI user cannot read it.
- **Browser attacks:** the engine rejects any request with an `Origin` header and checks the `Host` header.
- **Host socket:** approval answers, terminal input and device commands need the device token on the local socket too. Agent settings deny reads of `/opt/pitwall/state`. This is not a boundary. It removes the one-command path for an agent to answer its own approval request.
- **Lost laptop:** remove it from the tailnet in the Tailscale admin console. Then revoke its token.
- **The client treats host data as untrusted:** limits on clipboard escape sequences and links. Before the client gives a host string to a local program, it checks the host name against the endpoint record and the path against the fixed root.
- **With the iPhone app:** a P-256 key in the Secure Enclave for each device, a pinned host key, and pairing by approval.

| Attacker | Result |
|---|---|
| The internet | Nothing. There is no public listener |
| Another device in the tailnet, or the CI user | Fails the token check |
| A web page | Rejected by the `Origin` rule |
| A stolen, unlocked laptop | Full access until the laptop leaves the tailnet |
| A process of the same user on the host, for example an agent after a prompt injection | Full control. Later: the sandbox modes of Claude Code and Codex |

NordVPN: its tunnel interface has an address in 100.64.0.0/10 with a /10 mask, the range of every Tailscale address. The route table shows only a default route through it, so the cause is not proven. Two routes to test: dial through the Tailscale program (`tailscale nc`), or use the host's IPv6 tailnet address.

## 12. The host seam

The client holds one record for each host: URL, token name, optional SSH alias. Everything else comes from the handshake.

Rules, each with a test:

1. No typed protocol field carries an absolute host path. A path is a workspace ID plus a relative path. A path outside a workspace is an opaque token that only the engine makes and reads. Adapters convert the paths in tool calls. Free text (agent text, terminal bytes) can contain paths, and the client asks the engine to resolve them. The leak test searches typed fields only.
2. A process starts from an argument list, never from a shell string. The host captures its own login environment and sets `TERM` and the locale.
3. Signals are names. Process IDs are engine IDs.
4. Time comes from the host. The client orders by sequence number only.
5. File events are hints. "Read the folder again" is always a valid answer.
6. Path identity belongs to the host: the client never changes the case or the Unicode form of a name.
7. File content is bytes, with no newline change.
8. The code checks capabilities ("has Xcode"), never the OS name.
9. Local is not special, except for "Reveal in Finder" and "Open in Cursor".
10. launchd, systemd, the Keychain and credential files exist only in the deploy script and the vendor tools.

Proof, in steps: part 1 builds the engine for Linux and runs one terminal test in a Linux VM on the laptop. Part 2 runs the full test set against Local, the home Mac and the VM. This proves that the engine and the protocol do not depend on macOS. A rented VM, the install on a new machine and a workspace move are part 8.

| Stage | Added |
|---|---|
| Parts 1 to 7 | One Mac host plus Local. A deploy script over SSH |
| Part 8, first | Any SSH machine by address. Workspace move. Capability routing |
| Part 8, second | The app creates a Linux VM or a sandbox. Idle detach, so a sleeping sandbox can sleep. A relay route |
| Part 8, third | Our own VM provider with a monthly fee. Vendor agreements first |

Mac work stays on a Mac. Cheapest cloud Mac found: about 149 EUR or USD each month.

## 13. The home Mac and migration

**Home Mac setup (before part 1, and in part 1):**

1. iCloud "Desktop & Documents Folders" off.
2. Tailscale: key expiry off for this device. The Personal plan is "only suitable for non-commercial use". The owner decides if daily work on a commercial app needs the Standard plan.
3. Power: no sleep on AC, restart after power loss. A closed lid needs power plus an external display or a dummy plug.
4. FileVault on (owner decision 10). A reboot then needs an unlock and a desktop login. Planned restarts use `fdesetup authrestart`.
5. The same Claude setup as on the laptop: account folders, links, settings, skills, plugins, memory.
6. One login for each account, Codex and `gh`, in an engine terminal.
7. `pitwall doctor` reports Keychain state, logins, free disk, terminal count and power settings.

**Migration (part 6):**

- 52 workspace folders belong to open workspaces. The other 155 are leftovers.
- Copy the repository roots, the 52 folders and the agent session and memory folders to the same absolute paths on the home Mac. This needs the same user name on the home Mac. The owner's notes say it is the same, and the inspection before part 1 confirms it. Keep a `git bundle` of each repository as a backup.
- Do not push branches as the method. The main repository is public.
- One pilot workspace first. Checks: `git fsck`, the same branch list, the same `git status`, a real `claude --resume` and `codex resume`, and the memory loads.
- The app imports from git, the folders and the agents' own files. It ships no reader for Conductor's database.
- Claude Code names a repository's memory folder after the path of its main clone. When a repository later moves to `/opt/pitwall/repos/`, the engine links the old memory folder to the new name, so no memory is lost.
- One owner for each workspace during the change.
- Blocked until the code folder is back at its old path.

## 14. Tests

| Kind | From | What |
|---|---|---|
| Terminal recordings | Part 1 | Real byte streams of `claude`, `codex`, vim and htop into the app. A snapshot plus the rest must equal a straight replay |
| Drills | Part 1 | Lid closed for 1 hour. Host reboot |
| Linux run | Part 1 | One terminal test in the VM. Full set in part 2 |
| Keeper | Part 2 | Planned restarts and `kill -9` restarts under the LaunchAgent |
| Leak test | Part 2 | No host path or user name in typed fields |
| Socket chaos | Part 3 | 1,000 random socket kills. No lost, repeated or reordered item |
| Agent contract suite | Part 3 | Before each version switch |
| Recorded frames, both directions | Before the iPhone app | |

## 15. Compliance checklist

A reading of the terms on 10 Nov 2026, not legal advice. Quotes are in `research/07-terms-compliance.md`.

**Must:** run `claude` and `codex` as published. Let the user log in inside a real terminal. Bind each chat to one account that the user chose, and show it. Read usage only from documented surfaces.

**Must not:** read, copy, refresh or send a token, a Keychain item or a credential file. Call private endpoints. Rotate or pool accounts. (The conservative reading also forbids any automatic switch. The owner chose sequential failover anyway, see below.) Share an account between people. Use "Claude", "Codex", "ChatGPT" or "Conductor" in a product or feature name. Copy code from GPL projects, or any Conductor asset, text or schema. Use Conductor to build this product.

**The automatic switch is an owner-accepted risk.** The owner chose sequential failover on 11 Nov 2026, after two warnings. The reasons for the warning stand: the Anthropic Usage Policy that starts on 12 Nov 2026 adds "or create multiple accounts" and widens its "bypass ... restrictions" clause. Several paid accounts are documented and allowed. A program whose purpose is to get past a limit is the pattern that enforcement targeted in 2026. The penalty can be the loss of the accounts with no refund.

**The owner's current script:** `claude-lb` reads the login token from the Keychain, refreshes it and calls a private usage endpoint. Its `auto` mode picks the account with the most room. Both are in the "must not" list.

**Before any sale:** Anthropic's Commercial Terms and a written answer on the exact design, OpenAI's approval for ChatGPT logins in a paid or hosted app, Tailscale's plan terms, and a lawyer for the Conductor clause.

## 16. Tests that decide the design

| # | Test | Step | Pass when |
|---|---|---|---|
| 1 | SwiftTerm with real agents | Part 1 | `claude` and `codex` draw correctly. Shift+Enter adds a line. Paste and the dictation tool work |
| 2 | Connection | Part 1 | One client code path for Tailscale and for the local socket. The key-to-echo delay is measured. The result of the two NordVPN routes is recorded |
| 3 | Terminal after a break | Part 1 | After 1 hour you can scroll through the whole hour. After you quit vim, the earlier screen is back. `codex` starts with no viewer attached. `yes` stops on Ctrl-C in under 150 ms |
| 4 | Home Mac service | Part 1 | Both accounts work from the engine with no plaintext login file. The time back to a working engine after a reboot is known. The remote unlock is tried |
| 5 | Keeper | Part 2 | 20 planned restarts lose no byte. 20 `kill -9` restarts keep every shell alive, each with a new epoch and a gap mark. A shell that exits while the engine is down shows "ended, status unknown". The Keeper holds 0 descriptors after all terminals close |
| 6 | Hooks | Only for the terminal fallback | 20 parallel agent terminals show the correct status, with no false notification |
| 7 | Phone path and "Open in Cursor" | Parts 6 and 7 | From the Claude phone app: read a chat, send a message, answer a prompt. Cursor opens a host workspace |
| 8 | Chat moves to a Linux VM | Beside part 2 | A chat that started on the Mac resumes in the VM at the same path, and the memory loads |
| 9 | Claude stream | Beside part 1 | Text, image, allow, deny, interrupt and model change pass on two versions, with and without `-p`. Usage is compared with the terminal for the same work |
| 10 | Account switch, long chat | Beside part 1 | A 100,000-token chat continues on the other account. Recorded: errors, cache use, time to first token, usage before and after |
| 11 | Codex stream | Part 5 | Schema, thread, approval, interrupt, resume, `git commit` in a worktree |
| 12 | Chat list speed | Beside part 1 | A 5,000-message chat opens in under 100 ms and streams with no dropped frame, in at least one of three versions |
| 13 | 20 sessions on one account folder | Part 3 | 24 hours, across one login refresh, with no error |

## 17. What is not proven

1. The Keeper under launchd, and from a Rust process. The first test ran in a shell session.
2. A resume under another account on a long chat. Transcripts carry a `session-owner` record whose effect is unknown.
3. A session that moves to another host and resumes there.
4. The live stream frames at a real usage limit.
5. The date and the opt-out of the `--bare` change.
6. A reported 1.8 times higher usage for stream mode against the terminal. It is an open issue that Anthropic did not confirm.
7. A native chat list at the needed speed.
8. WebSocket on a local socket with Apple's Network framework. The fallback is length-prefixed frames.
9. Snapshot quality for the `claude` screen with the `vt100` crate.
10. macOS permission grants across an engine update.
11. Claude Code hooks as a reliable status signal for 20 terminals, and the Codex equivalent.
12. "Open in Cursor" with an SSH remote path. Remote Control from an engine terminal.
13. The home Mac: user name, disk, tools, logins, lid and power state. The remote unlock after a reboot.
14. All prices and provider facts for part 8.
15. Remote Control for a chat that runs in stream mode.

## 19. Swappable parts, organizations and device tools (added 11 Nov 2026)

The owner asked that every part can be exchanged. No review agent checked this section.

**Organization.** A named group, for example "Work" and "Personal".

```
Organization = id + name + repositories + default host
             + one account folder for each agent (its own login)
             + git identity + tool profile
Workspace    = ... + organizationID
```

- A workspace belongs to one organization. A chat uses that organization's account by default, and the UI shows it.
- This is the use that Anthropic's docs give for several accounts: work and personal. The choice of account stays manual.
- The data model has the organization from part 2, because it is cheap at the start and costly later.
- Employer rules can forbid work code or work logins on a personal host. Then the work organization uses the work Mac as its host ("Local" on that Mac).

**Hosts.** Any Mac of the owner can be a client, and each one runs the Local engine. One person with one computer uses "Local" as the only host: workspaces, chats and terminals all work there. They pause when that Mac sleeps.

**Agent registry.** An agent entry is data, not code: kind (`claude`, `codex`, `acp`), the command, the environment, and the model address.

| Agent | Driver | Model address |
|---|---|---|
| Claude Code | Stream mode (section 7.2) | Subscription login, API key, or a compatible gateway through its own settings |
| Codex | `codex app-server` | ChatGPT login, API key, a custom provider in its config, or a local model (`--oss`) |
| OpenCode and others | One ACP client (`opencode acp`) | Any provider that the agent supports, with an OpenAI-compatible address |

The app does not run its own model loop. An "OpenAI-compatible endpoint" is a setting of an agent that supports it.

**Tool profile.** Set for an organization, with an override for a workspace. The engine passes it to the agent at start.

- Built-in tools on or off. Claude Code has `--tools`, `--allowedTools` and `--disallowedTools`. Web search in Claude Code is a built-in tool.
- Own tools through MCP servers. Claude Code has `--mcp-config`, Codex has `codex mcp`, and OpenCode has `opencode mcp`. All three were checked in their help text on 11 Nov.
- Sub-agents. Claude Code has `--agents`, a list of custom agents, and each one can name its model. A sub-agent of Claude Code runs a Claude model. A sub-agent on another vendor needs an MCP tool that starts that other agent, which is later work.

**The tool hub.** The engine is one MCP server for every agent, and one MCP client for every outside MCP server.

- The owner adds an MCP server one time, in the app. The engine connects to it, keeps its login, and offers its tools to each agent through the hub. No agent needs its own connection or its own login for that server.
- The hub also carries the engine's own tools: the device tool, and "run another agent".
- Each agent gets the hub through its own MCP setting: `--mcp-config` for Claude Code, `codex mcp` or config for Codex, `opencode mcp` or config for OpenCode.
- Cost: the engine then stores the logins of MCP servers. These are not model vendor logins. They need a protected store.
- Formats differ, and the hub hides that. Claude Code, Codex and OpenCode each write an MCP server in their own settings format. With the hub, each agent needs one entry only: the hub. The adapter of each agent writes that one entry in the agent's own format. The owner's MCP servers are stored one time, in the engine's format.
- The hub also evens out other differences: which transport an agent supports, the allowed characters and length of a tool name, and a tool list that is too long for one agent.
- A test for each agent proves it: the agent lists the hub tools and calls one of them. The test runs again for each new agent version.
- Not checked: tool count limits for each agent, name clashes between servers, and MCP features beyond plain tools.

**Tools panel.** Each chat shows the tools of its current agent: the built-in tools that the agent reports at start, and the hub tools. A switch turns one off. The list changes with the agent, because each vendor has its own built-in tools.

**Sub-agents.** Checked in help text on 11 Nov: Claude Code has `--agents`, OpenCode has `opencode agent create --mode subagent --model <provider/model>`, and Codex has a stable `multi_agent` feature. How to set the model of a Codex sub-agent is not checked. The app edits these definitions for each organization.

**A sub-agent on another agent.** The hub tool "run another agent" takes an agent name, a model and a task. The engine starts that agent in the same worktree and returns its result. Example: Claude Code calls it with OpenCode and a DeepSeek model. The chat shows the nested run. Risk: two agents edit the same files, so the tool runs one nested agent at a time for a worktree.

**Our own host provider (part 8).** A provisioner that the product owns: a user pays a fixed monthly fee and gets a VM with the engine. Conditions from section 15: Anthropic's Commercial Terms, each user logs in with their own account, no resale of model usage, and OpenAI's approval for ChatGPT logins in a hosted product.

**Device tool.** A hub tool: run a command on a named device of the owner.

- Path: agent on the host, engine on the host, Local engine on the device, and back.
- It works only while the device is awake and connected. The tool returns a clear error if not.
- Every call needs an approval on that device, with the full command shown. An allow list for exact commands is opt-in for each device.
- The Local engine takes such commands only from a host that the device paired with, and only for a device that turned the feature on.
- This reverses an earlier rule ("never run a host-supplied command on the laptop"). The approval on the device is what makes it acceptable. A prompt injection on the host must not reach work credentials without a click.
- No file content or secret goes to the log of the host by default. The output goes to the agent, so the owner must treat it as shared with the model vendor.

## 20. How the window shows where code runs (added 11 Nov 2026)

Rule: a workspace lives on one machine. Its chat, its agent, its dev server and its tests run there. Only two things can point at another machine: a terminal tab, and the device tool.

Three rendered options are in `design/where-it-runs/` (`option-A.png`, `option-B.png`, `option-C.png`, source `mock.html`). They use the same sample data.

| Option | What shows the machine | Right when |
|---|---|---|
| A (recommended) | A chip in the workspace header, a colored dot and name on each terminal tab, and "Runs on Home Mac" under the text box. A workspace on another machine has a small tag in the sidebar | Most work runs on one host, and a local shell is sometimes needed |
| B | One switch at the top. The whole window shows one machine at a time | Each machine holds separate work that is never mixed |
| C | The sidebar is grouped by machine | Real work runs on two or more machines every day |

Each machine has one color and one short name everywhere in the app. A and C can be combined: the sidebar grouping is a view setting. The owner has not chosen yet. The look itself is not final: these pictures show the control, not the visual design.

## 18. Corrections to the research reports

The review agents checked the reports. These points are wrong or too strong in the reports and are corrected in this design:

- `research/04`: the macOS system SQLite is 3.51.0, not 3.45.3. The report measured another binary that is first on `PATH`.
- `research/01`: the Agent Host Protocol covers files, terminals and diffs. Only "no binary frames" is a limit.
- `research/06`: `CLAUDE_CODE_PROJECT_DIR_NAME` also moves the memory folder. With the fixed root it is not needed.
- `research/05`: the NordVPN cause is likely, not proven.
- `research/08`: the Conductor export has no 13 Nov deadline. Conductor asks for it before 20 Nov, for cloud data.
- `research/04` and `research/05`: the "Keeper" loses unlogged bytes at a crash, and a PTY buffers only 1,024 bytes.

| Report | Topic |
|---|---|
| `research/01-prior-art.md` | Paseo, Orca, T3 Code, cmux, Zed, VS Code, vendor apps |
| `research/02-agent-integration.md` | Claude and Codex interfaces, event model, account change |
| `research/03-client-stack.md` | AppKit and SwiftUI, terminal, code view, chat list |
| `research/04-host-daemon.md` | Language, terminal persistence, launchd, git, storage |
| `research/05-protocol-security.md` | Transport, sync, encoding, auth, threat model |
| `research/06-host-abstraction.md` | The seam, workspace move, provider survey |
| `research/07-terms-compliance.md` | Anthropic, OpenAI, Conductor, licenses, Apple |
| `research/08-feature-parity-migration.md` | Feature inventory from the owner's data, migration |
| `review/01-red-team.md` to `review/05-verify-rewrite.md` | The four reviews of the first version, and the check of the rewrite |
