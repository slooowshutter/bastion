# 01. Prior art teardown: multi-agent coding apps and remote-first editors

Date: 10 Nov 2026. Scope: architecture lessons only. No code was copied. No downloaded code was run.

How to read the tags. VERIFIED means I read the primary source today (repo file, official doc, or issue). UNVERIFIED means a secondary source or an inference. Source ids like [S3] point to section 6.

Read-only clones used: `getpaseo/paseo` at commit `f9779a14` (10 Nov 2026) and `stablyai/orca` at commit `31eff247` (9 Nov 2026). Other repos were read through `gh api`.

---

## 1. Recommendation in 10 lines

1. Keep "from scratch" for the app, the daemon, and the UI. Do not invent the hard designs. Four of them are already proven by 3 or more products each, and they agree.
2. Split the host into 3 process roles from day one: a daemon (state and WebSocket), a separate PTY host that survives a daemon restart, and one runner process for each live agent chat. Paseo, Orca, Paradev, and VS Code all moved to this split after bugs.
3. Do not design the sync protocol blind. Microsoft released the Agent Host Protocol (AHP) 1.0 under MIT on 2 Oct 2026, with an official Swift client for iOS 16 and macOS 13. It is the planned design: snapshot plus ordered actions with `serverSeq`, and `reconnect(lastSeenServerSeq)` that returns a replay or a fresh snapshot. Adopt it, or copy its semantics exactly.
4. Put Claude behind one interface with 2 drivers. Driver A: `claude -p` with `stream-json` in and out, one long-lived process for each chat. Driver B: the interactive `claude` TUI in a PTY, plus a tail of the transcript JSONL, plus hooks. The headless path had 3 billing or policy scares in 2026. Orca, Zed, and Happy ship both drivers.
5. Run Codex through `codex app-server` over stdio. The OpenAI Codex app uses the same server. Generate the types with `codex app-server generate-json-schema`.
6. Treat the provider transcript (`~/.claude/projects/...jsonl`, `~/.codex/sessions/...jsonl`) as the durable history. The daemon keeps a projection in memory with its own epoch and sequence. Do not build a second transcript database in v1.
7. Terminals: binary frames, a headless terminal emulator on the host for the reconnect snapshot, flow control with high and low water marks, and one owner for the PTY size. Do not write a VT parser. Use SwiftTerm headless or `libghostty-vt`.
8. Accounts: one `CLAUDE_CONFIG_DIR` for each Claude account. This is the documented method. Never read the Keychain. Orca reads it for usage numbers. Do not copy that.
9. Do not build in v1: a relay with end-to-end encryption (Tailscale is the network boundary), an SSH auto-installer, plugins, or more than 2 providers. In Orca the SSH and managed-server layers alone are about 48,000 lines.
10. The bar to match is the vendor apps: a worktree for each session with `.worktreeinclude`, diff comments sent back to the agent, PR and CI status, sessions that continue while the client is offline, and a phone that can answer a permission prompt.

---

## 2. Findings with evidence

### 2.1 Paseo (the most important reference)

Facts about the project (VERIFIED [S1][S10]): Apache-2.0 (the LICENSE file has a short preamble, so the GitHub API reports `NOASSERTION`). 23,659 stars, 2,904 forks, 1,900 open issues on 10 Nov 2026. Version 0.15.3 on 6 Nov 2026. 140 releases since 0.1.1 on 11 Feb 2026. TypeScript monorepo. The server package has about 205,000 lines without tests. The app package has about 305,000 lines.

**Topology** (VERIFIED [S1]). "The daemon runs on your machine, manages agent processes, and streams their output in real time over WebSocket." Clients are an Expo app (iOS, Android, web), an Electron 44 desktop wrapper, and a CLI. All clients use the same WebSocket protocol. The daemon listens on `127.0.0.1:6767` by default.

**How it spawns Claude** (VERIFIED [S9]). It uses `@anthropic-ai/claude-agent-sdk` 0.3.246. It calls `query()` with `pathToClaudeCodeExecutable` set to the `claude` binary that the user installed, `includePartialMessages: true`, `canUseTool` for permissions, `resume` or `sessionId`, `settingSources`, and `enableFileCheckpointing: true`. It overrides `spawnClaudeCodeProcess` to control the environment. The Claude adapter file is 7,198 lines.

**How it spawns Codex** (VERIFIED [S9]). It runs `codex app-server` and speaks JSON-RPC: `thread/start`, `thread/resume`, `thread/fork`, `turn/start`, `turn/steer`, `turn/interrupt`, `item/commandExecution/requestApproval`, `item/fileChange/requestApproval`. The Codex adapter file is 8,065 lines. Copilot, Cursor, and generic agents use ACP.

**Wire protocol** (VERIFIED [S1][S5]).
- One WebSocket mixes JSON text frames and binary frames. This is the same decision as the brief.
- Handshake: client sends `hello` with `clientId`, `clientType`, `protocolVersion`, `capabilities`. Server answers with `status.server_info` that carries `serverId`, `version`, and `features`.
- Terminal binary frame: 1 byte opcode (`Output 0x01`, `Input 0x02`, `Resize 0x03`, `Snapshot 0x04`), 1 byte terminal slot, then payload.
- Liveness uses a JSON `ping` and `pong`, not the WebSocket control ping. Clients ping every 10 seconds. Two missed windows close the socket. On foreground, the client runs two 5 second windows, "because a socket that died while the OS had JS suspended stays `OPEN` and accepts sends: only inbound frames prove it."
- Every send path has an outbound high-water mark. A socket that would pass it is closed. `architecture.md` says 8 MiB. `terminal-worker.md` and `timeline-sync.md` say 64 MiB. The Paseo docs disagree, so treat the number as a tuning value.
- Compatibility rules: schemas are append-only. New enum values are gated by a client capability. Each compatibility shim has a tag with a removal date: `// COMPAT(name): added in v0.2.0, remove after 2027-01-18`.

**Chat resync after reconnect** (VERIFIED [S2]).
- Two paths: a live stream "for immediacy" and `fetch_agent_timeline_request` "for correctness".
- Each timeline has an `epoch` (a new one for each run) and a sequence number. The client stores `{ epoch, seq }`.
- On attach, `agent.timeline.set_subscription.request` carries the cursor. The daemon "attaches before it compares" and answers `current` or `behind` for each chat. `current` needs no fetch.
- A gap triggers a paged fetch `direction: "after"` until `hasNewer: false`. "Bounded does not mean partial."
- A true gap, epoch change, or rewind replaces the local history with the latest tail. The client never keeps two ranges with a hole between them.
- Each item has a size budget before it enters either path: 64 KiB for a tool call, 256 KiB for other items.
- A sent prompt is one row with a client message id. The daemon echoes the same id. This stops duplicates after reconnect.
- Presence is not delivery: "A stale mobile focus heartbeat ... must not make timeline rows disappear from the live stream."

**Sidebar resync** (VERIFIED [S1]). Projects, workspaces, and agents each have a monotonic sequence. They share one daemon generation. "The daemon retains only the latest projection per entity and bounded tombstones, not an event log. A missing, expired, or previous-generation cursor receives a full snapshot."

**Terminals** (VERIFIED [S3][S4]).
- PTYs run in a detached terminal worker, not in the daemon. The launcher starts it detached, waits for `ready` on fd 3, and exits. So the worker leaves the process tree of the daemon.
- The worker and the daemon talk on a local Unix socket with mode `0600` in a `0700` directory. The first frame is `hello` with a random secret.
- The worker keeps 10,000 rows of history plus the screen in a headless xterm. Replay uses `@xterm/addon-serialize`. The doc lists what the addon loses: cursor position, cursor visibility, SGR mouse encoding.
- Output is coalesced in the worker: at most 1 frame for each 5 ms for each terminal, with a leading flush so key echo is not delayed.
- Catch-up is gated by backpressure: a 4 MiB soft threshold for each viewer, below the hard socket limit.
- PTY size has one owner. Focus sends a `claim`. Updates from other connections are ignored.
- The worker runs from its own copy of the code, because an update can replace the install while the worker is alive.
- Measured: echo p50 about 2.3 ms, p95 about 3.3 ms in the Node benchmark.

**Relay and pairing** (VERIFIED [S7]). The daemon makes an outbound connection to the relay. The pairing link or QR code carries the daemon public key in the URL fragment. The handshake is `Noise_NK_25519_ChaChaPoly_SHA256`. The relay sees only ciphertext. The production relay is a separate Elixir service. An optional password is stored as a bcrypt hash.

**Storage** (VERIFIED [S1][S8]). JSON files under `~/.paseo`. "Timeline rows are runtime memory; provider history is the durable transcript authority and resumed agents rebuild from it." The client keeps a replica in IndexedDB or expo-sqlite with a 32 MiB cap.

**Agent lifecycle** (VERIFIED [S6]). States: `initializing`, `idle`, `running`, `error`, `closed`. Idle runtimes are closed after 1 hour and resumed on the next prompt. Restart recovery is off by default and is "best-effort". The doc states a hard limit: background shells and watches live inside the `claude` process. If that process dies between turns, the work is gone and nothing reports it.

**Workspace model** (VERIFIED [S1]). `paseo.json` holds `worktree.setup` commands and named `scripts` of type `service`. `.worktreeinclude` copies ignored files into a new worktree.

### 2.2 Orca

Facts (VERIFIED [S13]): MIT. 120,431 stars. Created 17 Mar 2026. Electron 43.8, React, `node-pty`, `@xterm/headless` plus `addon-serialize`, `ssh2`, Monaco, `@anthropic-ai/claude-agent-sdk` 0.3.318. The mobile app is Expo and React Native. Size: `src/main/runtime` is about 284,000 lines. `native-chat` is about 88,000. The terminal `daemon` is about 40,000. `ssh` is about 26,000. `managed-server` is about 22,000.

**Three ways to run an agent** (VERIFIED [S15]).
1. Raw CLI in a terminal. This is the default on a fresh install.
2. "Structured chat, which communicates directly with the agent rather than displaying a terminal session."
3. "Terminal-backed chat": a transcript view over an agent that runs in a terminal.
A conversation can move between chat and terminal ("Resume in New Chat", "Resume in New Terminal").

**Four places to run** (VERIFIED [S14]). Local. SSH target. Remote Orca Server. Per-workspace cloud VM from a recipe in `orca.yaml`. The Remote Orca Server is the topology in the brief: "The server owns projects, worktrees, terminals, and agent processes; clients are the UI." The headless form is `orca serve --bind <ip> --pairing-address <ip>`. The docs recommend Tailscale. Each paired client gets its own token that can be revoked. Each worktree has a "Run on" target.

**Terminal daemon** (VERIFIED [S16][S18]). "A background daemon owns the PTYs, so closing the app window doesn't kill Claude Code." The daemon dies only with the host. The notes on the daemon socket record 23 defects from one race: a third party saw liveness at time T and changed the socket path at T+1. The rules that fixed it: `link` first, then `rename`. Never `unlink` then `link`. Never remove the endpoint on shutdown. Never treat a timeout as proof of death.

**Accounts** (VERIFIED [S17]). Each added account has an isolated home. "Two Codex terminal sessions can run under different accounts at the same time." Open chats "move to it before their next message". Running terminal sessions keep their account until restart. For Claude it sets `CLAUDE_CONFIG_DIR`. Warning: Orca reads the macOS Keychain item `Claude Code-credentials` to fetch usage. This breaks the compliance rule in the brief.

**Hibernation** (VERIFIED [S18]). Idle agent terminals are stopped after 30 minutes when the agent is done, not visible, and has a session that can resume. "Each one is a live PTY holding a model session in memory."

**Mobile** (VERIFIED [S15][S20]). The phone pairs with a code. It connects on the LAN or through Orca Relay. Phones and desktops each open an outbound WebSocket to a relay cell. A separate push gateway holds the APNs key.

### 2.3 Other multi-agent apps

**Paradev, formerly Superset** (VERIFIED [S21]). MIT. 16,153 stars. Agents are CLIs in terminals. The architecture has a `host-service` (tRPC) and a separate `pty-daemon`. The pty-daemon README is the cleanest short spec I found: a Unix socket with mode `0600` as the only auth, frames with a 4 byte big-endian length prefix, a 64 KB ring buffer for each session held in memory only, a `hello` and `hello-ack` handshake that picks the highest shared version, and fd handoff so sessions survive an upgrade of the daemon binary. Two notes for a Node design: `node-pty` 1.1.0 leaked one `/dev/ptmx` descriptor for each spawn on macOS, and `node-pty` does not work under Bun. Version drift is a stated pain: "desktop 1.24.0 got a 405 on every query to older hosts."

**T3 Code** (VERIFIED [S22]). MIT. 54,162 stars. Version 0.1.8 on 9 Nov 2026. A Node WebSocket server (`t3`) "wraps provider CLIs" and serves web, Electron, and React Native clients. It uses `@anthropic-ai/claude-agent-sdk` ^0.3.321 and the Codex app-server. Three ideas are worth copying:
- The desktop app follows the same boundary as a remote client. "Every client, including the desktop renderer, attaches through the environment connection."
- Commands produce events. Events, projections, the command receipt, and outbox effects commit in one database transaction. So a retry of a command is idempotent. The event log keeps about 1 day. A client with an older cursor gets a snapshot.
- Terminal history is capped at 5,000 lines and 8 MiB. "Restoring scrollback must not send terminal replies to the current shell." The server strips query and response sequences from stored history. Android and web render with the `libghostty-vt` C ABI.

**cmux** (VERIFIED [S26]). The closest stack to ours: Swift and AppKit, libghostty, a native Swift iOS app, and a Go daemon `cmuxd-remote`. GPL-3.0-or-later for the apps, BUSL-1.1 for some server directories. 28,738 stars. Do not copy code.
- `cmux ssh` uploads a release-pinned `cmuxd-remote` that it checks with a SHA-256 manifest, then runs `serve --stdio --persistent`.
- Browser traffic uses one SOCKS5 or CONNECT proxy over the daemon RPC. They removed port mirroring for each detected port.
- Mobile sync v2 is a delta protocol: an `epoch` UUID for each process launch, a monotonic `rev` for each collection, a ring of 1,024 tombstones, and a snapshot when the cursor is too old. The client subscribes first and then fetches, so no change is lost. Before this, one changed field cost about 100 KB for each phone at 100 workspaces.
- The iOS plan: the shell depends on a `CmxByteTransport`, "not on Tailscale, Iroh, WebSocket, or daemon details". Tailscale shipped first.
- The iOS test plan includes 8 minutes in the background, then resume, with a check for "no duplicate active sessions per peer".

**Happy** (VERIFIED [S27]). MIT. 24,559 stars. Its phone apps are native: Swift and UIKit on iOS, Kotlin on Android. The CLI has 2 modes: "Interactive mode: User input, PTY, Claude, File watcher, Server" and "Remote mode: Mobile app, Server, Claude SDK". A cloud server (Postgres, Redis, S3) stores encrypted data. The protocol separates durable `update` events with a monotonic `seq` for each user from `ephemeral` events that are never replayed.

**Nimbalyst, formerly Crystal** (VERIFIED [S28]). MIT. Electron 43.7, Claude Agent SDK 0.3.321, `@openai/codex-sdk`, PGLite, `ghostty-web`. Raw provider payloads are the only stored truth. Canonical events are rebuilt in memory. Claude chunks are trimmed before storage because about 60% of the bytes were dead weight. Its worktree reliability doc lists real failure cases: git worktree created but the database insert failed, archive half done after a crash, no lock around merge and rebase.

**vibe-kanban** (VERIFIED [S29]). Apache-2.0. 28,632 stars. Rust backend. It runs `npx -y @anthropic-ai/claude-code@2.1.119 -p --verbose --output-format=stream-json --input-format=stream-json --permission-prompt-tool=stdio` and speaks the control protocol in Rust (`control_request` with subtypes `can_use_tool`, `hook_callback`, `initialize`, `interrupt`, `set_permission_mode`). This proves a daemon that is not TypeScript can drive `claude` directly. The company announced the sunset on 10 Apr 2026: "the vast majority are free users and we couldn't find a business model". Remote services ended about 30 days later.

**Claude Squad** (VERIFIED [S30]). Go TUI, AGPL-3.0. tmux sessions plus git worktrees. No remote or mobile. Last release 1.0.20 on 20 Aug 2026.

**emdash, Xum, Omnara** (VERIFIED [S31]). emdash: Electron, CLI agents in a PTY with lifecycle hooks, SSH and SFTP, SQLite, Apache-2.0. Xum (the new name of Coder Mux): own agent loop, not a CLI wrapper, AGPL-3.0. Omnara changed product: it is now a managed agent platform, not a phone client for Claude Code.

### 2.4 Zed

**Remote development** (VERIFIED [S32]). The client runs the UI. A headless server on the remote holds "the source code, language servers, tasks, and terminals". The client checks `~/.zed_server` for a binary whose version "must exactly match". The remote downloads it, or the client uploads it with `"upload_binary_over_ssh": true`. One SSH ControlMaster for each project carries everything. Each connection runs in proxy mode: it starts the daemon or reconnects to it. From the source: messages are protobuf with a `u32` little-endian length prefix. `HEARTBEAT_INTERVAL` is 5 seconds. `MAX_MISSED_HEARTBEATS` is 5. `MAX_RECONNECT_ATTEMPTS` is 3. Unsaved changes stay on the client.

**Parallel agents** (VERIFIED [S33], except the launch date of 22 Apr 2026, which is from a search summary and UNVERIFIED). A Threads Sidebar groups threads by project. Worktree isolation is optional for each thread. New worktrees start with a detached HEAD. A `create_worktree` task hook runs with `ZED_WORKTREE_ROOT`. When a thread is archived and no other thread uses the worktree, Zed saves the git state and removes the worktree from disk. Restoring the thread restores the worktree.

**Terminal Threads** (VERIFIED [S33]). Added 20 May 2026. A terminal can be a managed thread. Zed wrote: "Terminal Threads are now the only way to keep using Claude Code in Zed with your existing Claude subscription." See 2.8.

**ACP** (VERIFIED [S34]). Apache-2.0. JSON-RPC over stdio, one message for each line. A remote transport is still a draft. The Claude adapter `claude-agent-acp` wraps the Agent SDK, so ACP does not change the billing class. ACP v2 (draft) holds 3 design lessons: the prompt response only acknowledges, and the end of the turn arrives as a `state_update`. Updates are upserts by id (omitted means unchanged, `null` means cleared). The client file system and terminal APIs were removed because few used them.

**License** (VERIFIED [S32]). "Zed source code is licensed primarily under GPL-3.0-or-later, with Apache-2.0 components where marked." The `remote_server` crate is GPL-3.0-or-later. `gpui` is Apache-2.0. Read the docs, not the code.

### 2.5 VS Code

**Remote-SSH** (VERIFIED [S36]). "The extension will install VS Code Server on the remote OS." By default the remote downloads the server. `remote.SSH.localServerDownload` makes the client download and transfer it. All traffic uses the SSH tunnel. Ports: "Forward a Port", `remote.restoreForwardedPorts`.

**Persistent protocol** (VERIFIED from source [S35]). Each message has an id and an ack in a 13 byte header. Unacknowledged messages stay in a queue and are sent again after reconnect. Constants: `AcknowledgeTime` 2 s, `KeepAliveSendTime` 5 s, `TimeoutTime` 20 s, `ReconnectionGraceTime` 3 hours, `ReconnectionShortGraceTime` 5 minutes.

**Pty host** (VERIFIED from source [S35]). A separate process holds `PersistentTerminalProcess` objects. Each one feeds a headless xterm (`XtermSerializer`) to build the replay. Flow control is by acknowledged character count: `HighWatermarkChars = 100000` pauses the PTY. The host asks clients if a process is an orphan before it kills it.

**Agents window and Agent Host** (VERIFIED [S37]). The Agents window reached stable as a preview in May 2026 (UNVERIFIED date, from a search summary). VS Code 1.130 (22 Jul 2026) describes the agent host as "a dedicated process that runs agent harnesses such as Copilot, Claude, and Codex, based on the Agent Host Protocol (AHP)". "The same session can be connected to and rendered from multiple VS Code windows at once." Claude and Codex sessions can use the New Worktree option. `code agent host` starts a standalone server with a connection token. `--tunnel` exposes it.

**Agent Host Protocol** (VERIFIED [S38]). MIT. Spec 1.0.0 and Swift client 1.0.0 on 2 Oct 2026. Client libraries: Rust, TypeScript, Kotlin, Go, Swift, .NET.
- "A synchronized, multi-client state protocol for AI agent sessions ... through immutable state, pure reducers, and write-ahead reconciliation."
- JSON-RPC 2.0 over any ordered reliable transport. VS Code uses WebSocket text frames.
- Every message carries a `channel` URI: `ahp-root://`, `ahp-session:/<uuid>`, `ahp-chat:/<cid>`, a terminal channel, `ahp-tcp:` for a forwarded TCP connection, a changeset channel, a resource watch channel.
- `initialize` returns `serverSeq` and snapshots. Each action has a `serverSeq`.
- `reconnect` sends `clientId`, `lastSeenServerSeq`, and `subscriptions`. The result is `type: "replay"` with the missed actions, or `type: "snapshot"`. A `missing` array lists subscriptions that no longer exist.
- Clients apply their own actions at once, then reconcile with the echo from the server.
- "Windowed delivery" gives flow control for each subscription.
- Other servers exist: `ahpd`, an AHP to ACP gateway, `pi-ahp`.
- Limit for us: terminal content travels as JSON parts, not binary frames.

### 2.6 Vendor apps: what a home-built app must match

**Claude Code desktop** (VERIFIED [S40]).
- Sessions in parallel. Worktrees are "stored in `<project-root>/.claude/worktrees/` by default". `.worktreeinclude` copies ignored files.
- Diff view with a comment on each line, sent back in one batch.
- PR menu with Auto-fix and "Merge when ready". Auto-archive after merge.
- SSH sessions: "Desktop installs Claude Code on the remote machine automatically the first time you connect." Helper files go under `~/.claude/remote/`. A task can "keep going while Desktop is disconnected", but "with a Claude account it can stop when its sign-in expires."
- Cloud sessions, Dispatch from the phone with push, scheduled tasks, an integrated terminal, a browser pane with auto-verify.

**Claude Code Remote Control** (VERIFIED [S39]). `claude remote-control` is a server mode. `--spawn worktree` gives each session its own worktree. `--capacity <N>` defaults to 32. `claude --remote-control` shares one interactive session. The phone uses the Claude app or claude.ai/code. The local process "makes outbound HTTPS requests only and never opens inbound ports". The transcript is stored on Anthropic servers while connected. Server mode exits after about 10 minutes without network. This is a free phone path for v1: start host sessions with Remote Control on, and use the official Claude iPhone app until our own iPhone client exists. It works for the interactive TUI driver. I did not test it with `-p`.

**Codex app** (VERIFIED [S45]). The app "starts the remote Codex app server through SSH, using the remote user's login shell", so `codex` must be on that PATH. The phone pairs with a QR code through a relay. "Hand off" moves "an existing chat and its Git state" between hosts and "creates or reuses a worktree on the destination host". Limits that matter for a MacBook host: "Remote access stops if the host sleeps." With the lid closed, an external display is also needed. The app-server transports: `--listen stdio://` (default, JSONL), `--listen ws://IP:PORT` ("experimental and unsupported"), `--listen unix://`. A full queue returns error `-32001` "Server overloaded; retry later."

**Cursor** (VERIFIED [S46], partly). Cloud agents run in "isolated VMs in the cloud". Setup uses a snapshot or a Dockerfile in `.cursor/environment.json`. Entry points: desktop, web, iOS, Slack, GitHub, Linear, API. The agent works on a separate branch and opens a PR. Self-hosted workers that keep an outbound HTTPS connection are reported by secondary sources only (UNVERIFIED).

### 2.7 Conductor (public information only)

- Acquired by Meta, announced 4 Nov 2026. Cloud shutdown 20 Nov 2026 (VERIFIED for the changelog title "0.93.0 Conductor is joining Meta" [S47]. Dates of the shutdown are from secondary coverage [S48]).
- How it runs Claude (VERIFIED [S47]): "Conductor uses native Claude Code, but we do so through the Claude Agent SDK, so that policy applied to us."
- Workspaces (VERIFIED [S47]): one workspace is one branch and one git worktree, usually under `~/conductor/workspaces/<repo name>/<workspace name>`. The agent renames the branch on the first chat. "A branch can only be checked out in one workspace at a time." A `.context` folder holds notes that are not committed. Ignored files are copied with "`.worktreeinclude`-style patterns".
- Scripts (VERIFIED [S47]): `.conductor/settings.toml` with a `[scripts]` table: `setup`, `run` (one string or named `[scripts.run.<id>]` tables with `command`, `args`, `options.cwd`, `default`, `icon`, `hide`, `available_in`), `archive`, and `run_mode` (`"concurrent"` or `"nonconcurrent"`). Local overrides go in `.conductor/settings.local.toml`.
- Variables (VERIFIED [S47]): `CONDUCTOR_WORKSPACE_PATH`, `CONDUCTOR_ROOT_PATH`, `CONDUCTOR_WORKSPACE_NAME`, `CONDUCTOR_PORT` ("the first of ten ports allocated per workspace").
- Stop behavior (VERIFIED [S47]): `SIGTERM` to the process group, then `SIGKILL` after 5 seconds. It "does not walk the descendant tree".
- Changelog titles that show the feature path (VERIFIED [S47]): Checkpoints (0.19.0), Multiple Run Scripts (0.70.0), Conductor Cloud (0.78.0, 30 Jul 2026), Stacks (0.80.0), Conductor MCP (0.82.0), Auto port forwarding (0.83.0), Edit files directly in diffs (0.84.0), Sections and routines (0.85.0), Search across files (0.87.0), Sign in with ChatGPT (0.89.0), Conductor for iOS (0.90.0, 2 Oct 2026), Remote control (0.92.0, 23 Oct 2026).
- Pain shown by its own changelog titles (VERIFIED [S47]): "SDK Memory Leaks" (0.36.3), "New Terminal, Perf Issues" (0.38.x), "We no longer burn your CPU (hopefully)" (0.7.0).

### 2.8 The Claude integration risk (the main surprise)

Every large app uses the headless path for its chat UI: Conductor, Paseo, Orca, T3 Code, Nimbalyst, Zed (through ACP), VS Code. That path had 3 problems in 2026.

1. **Separate credits, then a pause.** On 13 May 2026 Anthropic announced that Agent SDK use in third-party tools would draw from a separate credit from 15 Jun 2026. On 15 Jun it paused the change (VERIFIED [S12][S47]). The current text (7 Oct 2026): signed in with a plan, "the SDK and `claude -p` still draw from your subscription limits" (VERIFIED [S12]). Zed added Terminal Threads because of this (VERIFIED [S33]).
2. **Possible heavier metering.** Open issue `anthropics/claude-code#97074` (25 Sep 2026, 73 comments, labels `bug`, `has repro`, `area:cost`): headless `claude -p` "uses about 1.8x more of the 5-hour window" than the interactive TUI for the same tokens. The T3 Code maintainer reported 1.6x to 1.7x on 25 Oct 2026 and said weekly limits are not affected. The issue exists (VERIFIED [S23][S24]). The claim itself has no Anthropic answer that I found (UNVERIFIED).
3. **`--bare` will be the default for `-p`.** The docs say: "`--bare` is the recommended mode for scripted and SDK calls, and will become the default for `-p` in a future release." And: "In bare mode, Claude Code never reads OAuth credentials or the system keychain." (VERIFIED [S41]). After that change, a `-p` call that does not opt out will not use the subscription login.

A related cost bug: `anthropics/claude-code#78720` (open). A host that starts a new `claude -p --resume` for each turn loses the prompt cache each time `git status` changes, because the status text is in the system prompt (VERIFIED that the issue exists [S25]). Lesson: keep one long-lived process for each chat with `--input-format stream-json`. Do not spawn for each turn.

What the rules allow (VERIFIED [S42]): the binary "must not be modified". Developers "may not collect, store, or intermediate Claude.ai credentials or session tokens". The rules do not "prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription". This matches the compliance rule in the brief. The Agent SDK page adds: "Unless previously approved, Anthropic does not allow third party developers to offer claude.ai login or rate limits for their products" (VERIFIED [S44]). This matters on the day other people bring their own host.

Useful documented facts for the 2 drivers (VERIFIED [S41][S43]):
- "To drive the same agent loop from a language other than Python or TypeScript, run the CLI as a subprocess with the `-p` flag."
- `system/init` carries a `capabilities` array for feature detection. `system/api_retry` carries `error: rate_limit`, `billing_error`, `authentication_failed`. Use these to detect a usage limit.
- `--resume` accepts "the absolute path to a session's `.jsonl` transcript file". This supports the wish to continue a chat on another account.
- On SIGTERM a `-p` run exits with code 143 and leaves the turn unfinished. Send SIGINT first to end the turn.
- Multi-account: "give each account its own configuration directory" with `CLAUDE_CONFIG_DIR`. The Keychain entry is keyed to that directory.
- "When the Keychain rejects the write, such as when it's locked in an SSH session, Claude Code stores your login in `~/.claude/.credentials.json`."
- A session "that outlives the login stops making progress once the credential expires". Claude Code warns 3 days before: "Your login expires in 3 days".

### 2.9 The 10 strongest lessons to adopt

1. **Put PTYs in a process that outlives the daemon.** Proof: Paseo terminal worker [S3], Orca daemon [S18], Paradev pty-daemon [S21], VS Code pty host [S35]. Paseo added its worker in 0.15.0 (3 Nov 2026). An earlier release had to fix "terminal sessions being lost after host sleep or daemon worker stalls" [S10].
2. **Use an epoch plus a monotonic sequence, with a snapshot fallback and tombstones.** Proof: Paseo directory sync and timelines [S1][S2], cmux sync v2 [S26], AHP `serverSeq` and `reconnect` [S38], T3 Code cursors [S22]. Four teams reached the same design.
3. **Subscribe first, then fetch. Attach before you compare.** Proof: cmux "there is no window where a change can be silently lost" [S26]. Paseo "the daemon attaches before it compares" [S2].
4. **Keep live delivery and correct history as 2 paths.** The live stream can drop. The fetch is the truth. Proof: Paseo timeline sync [S2]. An early release note reads: "Messages no longer duplicate or arrive out of order after a reconnect or resume" [S10].
5. **The provider transcript is the durable history.** Proof: Paseo [S1], Nimbalyst [S28]. Both rebuild their view from provider data. Neither keeps a second canonical log.
6. **The local client uses the same socket path as a remote client.** Proof: T3 Code [S22]. Counter-proof: the Orca phone showed no terminal output because PTY data went to the desktop renderer but not to the shared runtime [S19].
7. **Give each client a stable message id for each prompt, and make create commands idempotent.** Proof: Paseo canonical submitted prompts and creation journal with an idempotency key [S1][S2]. T3 Code command receipts in the same transaction as events [S22]. AHP write-ahead reconciliation [S38].
8. **Bound everything on the wire.** Proof: Paseo item budgets of 64 KiB and 256 KiB, a hard socket limit, chunked frames [S1][S2][S5]. VS Code `HighWatermarkChars = 100000` [S35]. T3 Code 5,000 lines and 8 MiB of history [S22].
9. **Version and capability handshake from the first build, with append-only schemas.** Proof: Paseo protocol compatibility rules and dated `COMPAT(...)` tags [S5]. Paradev `MIN_HOST_SERVICE_VERSION` and the 405 incident [S21]. AHP `protocolVersions` [S38]. The app and the daemon always drift.
10. **Offer chat and terminal for the same agent, and close idle agent processes.** Proof: Orca chat or terminal with a move between them [S15]. Zed Terminal Threads [S33]. Paseo closes idle runtimes after 1 hour [S6]. Orca hibernates after 30 minutes [S18].

### 2.10 The 10 mistakes and pain points to avoid

1. **One integration path for Claude.** A policy change on 13 May 2026 nearly broke every SDK-based app in one month [S12][S33][S47]. Keep the TUI driver as a working fallback.
2. **A new `claude -p` process for each turn.** It breaks the prompt cache when `git status` changes [S25].
3. **Trusting an open socket after sleep.** A socket "stays `OPEN` and accepts sends" after the OS suspends the app [S1]. Probe on foreground. Paseo fixed "the Hub connection never reconnecting after a silent network failure" [S10].
4. **Global broadcast and refetch of full lists.** cmux paid about 100 KB for each phone for each change [S26]. Paseo moved to selective timeline subscriptions, because a subscribe from the saved layout "spawns a provider session per historical tab at every launch" [S2].
5. **Unbounded memory in the daemon.** Paseo fixed: daemon out of memory on long streams, memory that grew after clients closed, "about 1 GB of memory after running for 30 to 75 minutes", unbounded git caches [S10]. Conductor shipped "SDK Memory Leaks" [S47].
6. **Guessing liveness of another process from files and timing.** Orca counted 23 defects from this in the daemon socket code [S16]. Rule: "Never collapse can't tell into dead."
7. **Git state and app state that can disagree.** Nimbalyst lists orphan worktrees after a failed insert and half-done archives after a crash [S28]. Write the intent first, then act, then run a consistency check at start.
8. **Killing by name or walking a process tree that includes your own helpers.** Paseo: a worker that stayed a child "would die with a hung daemon" because `tree-kill` walks parent pids [S3]. T3 Code: "Never `pkill -f`" [S22]. Conductor does not walk descendants, so detached children survive Stop [S47]. Use process groups and a recorded pid.
9. **Status detection from terminal text.** Orca has bug reports for "Non turn-end notification spam" (issue 4375, open) and for false attention notifications with Codex (issue 13600, closed) [S13]. Use hooks and structured events, not screen scraping.
10. **Building a business layer on top.** vibe-kanban had 28,000 stars and shut down its cloud [S29]. Conductor Cloud lived from 30 Jul to 20 Nov 2026 [S47][S48]. For a personal tool this is good news: no cloud, no relay, no accounts.

Smaller traps worth a line each: replayed scrollback can make the shell answer old device queries [S22]. The xterm serialize addon loses cursor state and mouse encoding [S3]. A long Unix socket path fails (103 bytes on macOS) [S3]. Idle and unseen phones must not resize the PTY [S4]. An Agent SDK or `-p` session shows no workspace trust dialog, so hooks in a cloned repo run at once [S41].

### 2.11 "Daemon on host plus thin clients": what each product chose

| Product | Host process | Transport | Auth and pairing | What the client keeps |
|---|---|---|---|---|
| Paseo | Node daemon plus detached terminal worker | 1 WebSocket: JSON text plus binary frames. Direct, or relay with Noise NK | Optional password. QR code with daemon public key | Replica cache, 32 MiB |
| Orca | Electron runtime or `orca serve`, plus terminal daemon | WebSocket RPC. Relay cells for phones. `ssh2` for SSH targets | Pairing URL. One revocable token for each client | Layout and view state |
| Paradev | `host-service` (tRPC) plus `pty-daemon` | HTTP and tRPC. Unix socket to the pty-daemon | Cloud account and relay (U) | UI state |
| T3 Code | `t3` Node server ("environment") | WebSocket RPC with a shared contract package | Environment auth. Tailscale or T3 Connect tunnel | Shared `client-runtime` state |
| cmux | The Mac app is the host. `cmuxd-remote` (Go) on SSH hosts | Framed RPC on SSH stdio. Phones use a byte transport (Tailscale, then Iroh) | Attach tickets with routes | Mirror store with cursor |
| Happy | CLI daemon on the machine. Cloud server in the middle | Socket.IO to the cloud server | Account plus client-side encryption | Decrypted cache |
| Zed | `zed-remote-server`, same version as the client | Protobuf on SSH stdio through a proxy process | SSH | Unsaved buffers |
| VS Code Remote | `vscode-server`, same commit as the client | Persistent protocol in the SSH tunnel | SSH plus connection token | Editor state |
| VS Code Agent Host | `code agent host` | AHP JSON-RPC on WebSocket | Connection token, dev tunnel | Reducer state |
| Claude Code desktop SSH | `claude` installed on the remote by the app | SSH | SSH, Claude login on the remote | UI only |
| Codex app SSH | `codex app-server` started by SSH login shell | JSON-RPC on stdio through SSH | SSH. Phones: QR plus relay | UI only |

**What this implies for our protocol.**

1. Handshake first: protocol versions offered by the client, one chosen by the host, plus capability flags in both directions. Never gate on a version string.
2. Every durable stream has `(epoch, seq)`. The host epoch changes when the daemon loses memory state. A client with an old epoch gets a snapshot.
3. Reconnect is one request that carries the last sequence for each subscription. The answer is a replay, or a snapshot, or "gone". AHP `reconnect` is the model.
4. Two message classes: durable and sequenced, or ephemeral (presence, typing, partial tokens). Never replay the second class. Partial token deltas can be dropped if the final item is an upsert by id.
5. Subscriptions belong to a client connection. A new connection gets no data until it asks. The sidebar gets small rows. Only open chats get timelines.
6. Commands carry a client id for idempotency. A lost answer has outcome "unknown", and the client must look before it repeats.
7. Terminal lane: binary frames, a revision counter so replay and live output can be joined without a duplicate, replay in chunks of 64 KiB or less, flow control, and a size claim.
8. Liveness in the application layer: ping every 5 to 10 seconds, 2 misses close the socket, and a fresh probe on foreground.
9. Local IPC between daemon and PTY host: Unix socket, mode `0600`, length-prefixed frames, its own version number, and a frozen `hello` and `shutdown` so any daemon can stop any worker.
10. Auth for v1: bind to the Tailscale interface only, plus a token for each device that the host can revoke. OpenAI warns: "Don't expose app-server transports directly on a shared or public network." [S45]
11. Host replaceability: a client talks to a host id, not an address. cmux and Orca both hide the route behind a host record with several candidate routes.

### 2.12 Where "build from scratch" is clearly worse (stated plainly)

The owner chose from scratch. For these layers the evidence says a library, a standard, or a small sidecar is better.

1. **Terminal emulation and screen serialization on the host.** Every product uses an existing engine for the reconnect snapshot: headless xterm in Paseo, Orca, Paradev, VS Code. `libghostty-vt` in T3 Code. GhosttyKit in cmux. Paseo documents that even the standard serialize addon loses state [S3]. A hand-written VT parser will be wrong for months. Use SwiftTerm (already a candidate, and it has a headless terminal class) or `libghostty-vt` on both host and client. This is a dependency, not a fork.
2. **The sync protocol.** AHP 1.0 is MIT, has a Swift client with a `MultiHostClient`, and covers sessions, chats, terminals, TCP forwarding, file resources, and reconnect [S38]. A new protocol repeats about a year of design work by Microsoft and makes our host invisible to other clients. If AHP is too large, copy its semantics and names so a later bridge is cheap. Cost of AHP: no binary frames for terminals, a large surface, and no Swift host library (the reference host is TypeScript inside VS Code).
3. **The Claude and Codex adapters.** Paseo spends 7,198 lines on Claude and 8,065 on Codex [S9]. Orca spends about 26,000 lines in `src/main/claude` [S13]. Paseo shipped 140 releases in 9 months, and many fixes are provider drift [S10]. The Claude control protocol on stdin and stdout (`control_request`, `can_use_tool`) is the wire format of the SDK. It has no separate public spec that I found (UNVERIFIED that none exists). Three ways to cut the cost:
   - a small Node sidecar for each chat that uses the official `@anthropic-ai/claude-agent-sdk`, with our own thin protocol to the daemon,
   - or an ACP client in Swift plus the Apache-2.0 adapters `claude-agent-acp` and `codex-acp`,
   - or direct `stream-json` in the daemon language, as vibe-kanban does in Rust with about 40 KB of protocol code [S29]. This is the lightest, and the most exposed to drift.
   For Codex there is no problem: `codex app-server generate-json-schema --out ./schemas` gives exact types for the installed version [S45].
4. **Relay and end-to-end encryption.** Paseo needed Noise NK, a legacy NaCl mode, and a separate Elixir service [S7]. Orca runs relay cells, a director, and a push gateway [S20]. With Tailscale already in place, building this is waste. If a relay is ever needed, the Paseo relay package is Apache-2.0.
5. **Remote install and upgrade of the host over SSH.** Orca `managed-server` is about 22,000 lines [S13]. cmux needs signed manifests, slots, and leases [S26]. For 1 home Mac, install the daemon by hand as a LaunchAgent. Add the installer only when a second host type exists.

Where from scratch is fine or better: the PTY host (small, and Paradev shows the whole design in one README), the worktree and scripts model (Conductor's `settings.toml` shape is simple), the diff and review UI, and the native client. No open product has a native Mac client with chat, diff, and terminal together. cmux is native but is a terminal first.

---

## 3. Options compared

### 3.1 Product comparison

Stars and dates are from `gh api` on 10 Nov 2026. "(U)" marks a cell that is UNVERIFIED.

| Product | Stack | Agent integration | Terminal tech | Remote and mobile | Reconnect and resync | Storage | License | Activity |
|---|---|---|---|---|---|---|---|---|
| Paseo | Node daemon, Expo app, Electron 44, CLI | Claude Agent SDK 0.3.246 on the user's `claude`. `codex app-server`. ACP for others | `node-pty` in detached worker. Headless xterm plus serialize. Binary WS frames | Daemon anywhere. Direct WS or E2EE relay. QR pairing. iOS and Android | Epoch plus seq timelines. Cursor check `current` or `behind`. Paged catch-up. Terminal ANSI replay | JSON files in `~/.paseo`. Timeline in memory. Provider JSONL is truth | Apache-2.0 | 23.7k stars. v0.15.3 on 6 Nov 2026. 140 releases since Feb 2026 |
| Orca | Electron 43.8, `orca serve`, Expo mobile | 3 modes: CLI in PTY (default), structured chat (Agent SDK 0.3.318, ACP), transcript view over TUI | `node-pty` in a daemon. Headless xterm plus serialize | SSH targets, Remote Orca Server, per-workspace VM. Relay plus push for phones | Server owns workspace, tab, pane state. Warm reattach. Scrollback restore | SQLite and files (U) | MIT | 120k stars. Created Mar 2026. Daily commits |
| Paradev (ex Superset) | Electron, `host-service` tRPC, `pty-daemon`, Expo iOS | CLI agents in terminals, status by hooks | `node-pty` 1.2.0-beta.14 in own daemon. 64 KB ring | Remote hosts and cloud workspaces. iPhone app needs Pro plan | Ring buffer replay on reattach. fd handoff on upgrade | Local DB plus cloud (U) | MIT | 16.2k stars. desktop-v2.0.7 on 9 Nov 2026 |
| T3 Code | Node WS server, Electron, web, React Native | Claude Agent SDK ^0.3.321. Codex app-server. ACP | `node-pty` on server. `libghostty-vt` renderer | Any `t3` server over LAN, Tailscale, or T3 Connect | Event log about 1 day, projections, command receipts, snapshot fallback | Local database (engine U) | MIT | 54.2k stars. v0.1.8 on 9 Nov 2026 |
| cmux | Swift, AppKit, libghostty, Go remote daemon, Swift iOS | Agent TUIs in terminal panes. Hooks for notifications | libghostty | `cmux ssh` with uploaded daemon. iOS to Mac by Tailscale or Iroh | Persistent PTY slots. Delta sync with epoch, rev, tombstones | (U) | GPL-3.0-or-later, parts BUSL-1.1 | 28.7k stars. v0.65.2.2 on 27 Oct 2026 |
| Happy | Swift iOS, Kotlin Android, Node CLI and daemon, cloud server | PTY plus file watcher (local mode). Claude SDK (remote mode). ACP | `node-pty` in CLI | Cloud relay server with client-side encryption | Durable updates with per-user seq. Ephemeral not replayed | Postgres, Redis, S3 on server | MIT | 24.6k stars |
| Nimbalyst (ex Crystal) | Electron 43.7, iOS companion | Claude Agent SDK 0.3.321. `@openai/codex-sdk` | `ghostty-web`, `node-pty` | iOS companion through sync service | Raw payload log, events rebuilt in memory | PGLite, SQLite | MIT | 2.1k stars. v0.82.8 on 9 Nov 2026 |
| vibe-kanban | Rust server, React, Tauri | `claude -p` stream-json with own control protocol. Pinned CLI through `npx` | PTY in Rust (U) | Relay crates. Cloud ended about May 2026 | (U) | SQLite (U) | Apache-2.0 | 28.6k stars. Sunset announced 10 Apr 2026 |
| Claude Squad | Go TUI | TUIs in tmux | tmux | None | tmux attach | Local files | AGPL-3.0 | 8.8k stars. v1.0.20 on 20 Aug 2026 |
| emdash | Electron | CLI agents in PTY plus hooks | `node-pty` | SSH and SFTP | (U) | SQLite | Apache-2.0 | 6.2k stars. v1.2.11 on 6 Nov 2026 |
| Xum (ex Mux) | Electron plus server mode | Own agent loop, API models | Own | Local, worktree, SSH runtimes | (U) | (U) | AGPL-3.0 | 2.1k stars. v0.32.1 |
| Zed | Rust, GPUI | Zed Agent. External agents by ACP. Terminal Threads | Built in | Headless server over SSH, protobuf | Heartbeat 5 s, 5 misses, 3 attempts | Local | GPL-3.0-or-later, GPUI Apache-2.0 | 94.6k stars |
| VS Code | Electron, TypeScript | Agent Host with Copilot, Claude, Codex harnesses | Pty host, headless xterm serialize | Remote-SSH server. `code agent host`, tunnels | Message id and ack replay. 3 hour grace. AHP snapshot plus actions | Local | MIT | 195k stars |
| Claude Code desktop | Official app | First party | Integrated terminal | SSH sessions, cloud sessions, Remote Control, phone | Sessions continue while offline | Transcript JSONL. Cloud for Remote Control | Proprietary | Current |
| Codex app | Official app | `codex app-server` | Integrated | SSH hosts, QR plus relay for phones, handoff | App-server threads | Rollout JSONL | App proprietary, CLI Apache-2.0 | Current |
| Cursor | Official app | First party | Integrated | Cloud VMs, web, iOS, Slack | Cloud | Cloud | Proprietary | Current |
| Conductor | Mac app, iOS since Oct 2026 | Claude Agent SDK. Codex | Integrated | Cloud Jul to Nov 2026. Remote control Oct 2026 | (U) | Local | Proprietary | Joined Meta 4 Nov 2026 |

### 3.2 Claude driver options

| Option | Billing class today | Chat UI quality | Drift risk | Who uses it |
|---|---|---|---|---|
| A. Agent SDK in a Node sidecar | Subscription, same as `claude -p` | Best: typed events, `canUseTool`, checkpoints | Low. Anthropic keeps the SDK in step | Conductor, Paseo, Orca, T3 Code, Nimbalyst |
| B. `claude -p` stream-json direct from the daemon | Subscription. Watch the `--bare` default and issue 97074 | Same events, we write the control protocol | Medium to high | vibe-kanban |
| C. ACP with `claude-agent-acp` | Same as A | Good, less Claude detail | Medium | Zed, Paseo for other agents |
| D. Interactive TUI in a PTY, plus JSONL tail and hooks | Interactive class. Never at risk | Good for reading. Input is keystrokes. Permission prompts are TUI prompts | Medium: JSONL shape is not a contract | Orca (default), Zed Terminal Threads, Happy local mode, cmux, Paradev, Claude Squad |

Recommendation: build B or A first, and D second, behind one `AgentDriver` interface. Make the driver a per-chat setting.

### 3.3 Sync protocol options

| Option | Work | Gain | Loss |
|---|---|---|---|
| Own protocol, own design | High | Full control, binary frames | Repeats solved problems. No other client can attach |
| Own protocol with AHP semantics and names | Medium | Proven rules. Binary terminal lane kept. A bridge later is cheap | No free Swift client |
| AHP 1.0 as is, plus one private binary lane for terminals | Medium | Official Swift client. VS Code Agents window can attach as a second client | Large surface. We write the host. Tied to a young spec |

---

## 4. Risks and unknowns

1. **Claude billing and policy for the headless path.** Three warnings in 6 months (section 2.8). Unknown: the date when `--bare` becomes the default for `-p`, and the flag that opts out. Check `claude --help` on each update.
2. **Issue 97074 is not confirmed by Anthropic.** If it is true, driver D saves about 40% of the 5 hour window. Measure it (section 5).
3. **Keychain on an always-on Mac host.** `claude` falls back to `.credentials.json` when the Keychain is locked in an SSH session [S43]. A daemon started by SSH and a daemon started as a LaunchAgent in the GUI session can see different credentials. Unknown until tested with 2 config directories.
4. **Login expiry on the host.** A session that outlives the login stops and cannot recover alone [S43]. The app must show the "expires in 3 days" state for each account.
5. **Cross-account resume.** The docs support `--resume <path to .jsonl>` and one config directory for each account. Unknown: does a transcript from account A load cleanly under account B in every case (thinking signatures, checkpoints)? One small test worked for the owner. It needs a real test.
6. **The stream-json control protocol has no stable public spec** (UNVERIFIED). Option B can break on a Claude Code update. `system/init.capabilities` helps.
7. **AHP is 5 weeks past 1.0.** The Swift client is new. The spec can change fast. No Swift host exists.
8. **Host sleep.** Everything dies with the host. Codex documents that a closed lid without an external display stops remote access [S45]. The host needs a power assertion and a wake plan.
9. **Linux host later.** The daemon must not depend on macOS-only APIs. `claude` and `codex` both run on Linux, and both store credentials in files there.
10. **Remote Control and the phone.** I did not verify that Remote Control works for a `-p` session. A `claude setup-token` token "can't establish Remote Control sessions" [S43].
11. **Orca and T3 storage engines, Conductor internals, Cursor self-hosted workers** are UNVERIFIED and do not change the recommendation.
12. **License hygiene.** Zed, cmux, Claude Squad, and Xum are GPL or AGPL. Read their docs only. Paseo, Orca, T3 Code, Paradev, Happy, vibe-kanban, AHP, and ACP are permissive, but the decision is still "no copied code".

---

## 5. What to prototype first

1. **Terminal survival (2 days).** A PTY host process, a daemon, and a Swift client with SwiftTerm. Test: kill the daemon, restart it, reconnect. Test: close the laptop for 8 minutes during `yes | head -c 50M`, then reconnect. Pass: no lost or doubled byte after the snapshot, echo p95 under 10 ms on Tailscale.
2. **Claude driver A/B (2 days).** The same 5 prompts in the same worktree through `claude -p --input-format stream-json --output-format stream-json --verbose --include-partial-messages --permission-prompt-tool stdio` and through the TUI in a PTY. Record the 5 hour meter before and after each run from `/status` or `/usage` in the TUI. This settles issue 97074 for this account.
3. **Account switch (half a day).** Two `CLAUDE_CONFIG_DIR` values. Start a chat on A. Resume on B with `--resume <absolute path of the .jsonl>`. Check thinking blocks, tool history, and `/rewind`. Run it from a LaunchAgent and from SSH to see the Keychain difference.
4. **Sync spike (3 days).** Host: `initialize`, `subscribe`, `action` with `serverSeq`, `reconnect` with replay or snapshot, for 1 chat channel and the sidebar. Client: try the official AHP Swift client against it. Decide between rows 2 and 3 of table 3.3 with real code.
5. **Codex adapter (1 day).** `codex app-server generate-json-schema --out ./schemas`, generate Swift `Codable` types, then `thread/start`, `turn/start`, one approval, `turn/interrupt`, `thread/resume`.
6. **Process hygiene (1 day).** Start, stop, and crash tests for process groups: a run script that forks, an agent with a background shell, daemon restart with live agents. Decide what "Stop" kills.
7. **Phone fallback (1 hour).** Start a host session with `claude --remote-control` and drive it from the Claude iPhone app. If it is good enough, the iPhone client moves out of v1.

---

## 6. Sources

All read on 10 Nov 2026 unless noted.

- [S1] Paseo architecture: https://github.com/getpaseo/paseo/blob/main/docs/architecture.md (repo https://github.com/getpaseo/paseo, commit f9779a14)
- [S2] Paseo timeline sync: https://github.com/getpaseo/paseo/blob/main/docs/timeline-sync.md
- [S3] Paseo terminal worker: https://github.com/getpaseo/paseo/blob/main/docs/terminal-worker.md
- [S4] Paseo terminal performance: https://github.com/getpaseo/paseo/blob/main/docs/terminal-performance.md
- [S5] Paseo protocol compatibility: https://github.com/getpaseo/paseo/blob/main/docs/protocol-compatibility.md
- [S6] Paseo agent lifecycle: https://github.com/getpaseo/paseo/blob/main/docs/agent-lifecycle.md
- [S7] Paseo security: https://github.com/getpaseo/paseo/blob/main/SECURITY.md
- [S8] Paseo data model: https://github.com/getpaseo/paseo/blob/main/docs/data-model.md
- [S9] Paseo provider code: https://github.com/getpaseo/paseo/blob/main/packages/server/src/server/agent/providers/claude/query.ts , `claude/agent.ts`, `codex-app-server-agent.ts`, and https://github.com/getpaseo/paseo/blob/main/packages/server/package.json
- [S10] Paseo changelog: https://github.com/getpaseo/paseo/blob/main/CHANGELOG.md
- [S11] Paseo issue 1029: https://github.com/getpaseo/paseo/issues/1029
- [S12] Anthropic help, Agent SDK with a Claude plan: https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan
- [S13] Orca repo, README, `package.json`, issues: https://github.com/stablyai/orca (commit 31eff247)
- [S14] Orca ways to run and remote servers: https://www.onorca.dev/docs/ways-to-run , https://www.onorca.dev/docs/remote-servers (read from `docs/site/content/docs/` in the repo)
- [S15] Orca native chat and mobile: https://www.onorca.dev/docs/agents/native-chat , https://www.onorca.dev/docs/mobile
- [S16] Orca terminal daemon notes: https://github.com/stablyai/orca/blob/main/src/main/daemon/AGENTS.md
- [S17] Orca accounts: `docs/site/content/docs/agents/codex-hot-swap.mdx`, `agents/claude-code.mdx`, `src/main/claude-accounts/keychain.ts`, `src/main/claude-accounts/environment.ts` in https://github.com/stablyai/orca
- [S18] Orca session restore and hibernation: `docs/site/content/docs/model/session-restore.mdx`, `agents/hibernation.mdx`
- [S19] Orca mobile findings: https://github.com/stablyai/orca/blob/main/mobile/terminal-output-streaming-findings.md
- [S20] Orca relay: https://github.com/stablyai/orca/blob/main/cloud/README.md
- [S21] Paradev: https://github.com/ParadevAI/Paradev , `packages/pty-daemon/README.md`, `packages/host-service/AGENTS.md`, `packages/host-service/DAEMON_SUPERVISION.md`
- [S22] T3 Code: https://github.com/pingdotgg/t3code , `AGENTS.md`, `docs/internals/overview.md`, `docs/internals/terminal-runtime.md`, `docs/internals/providers.md`, `apps/server/package.json`
- [S23] T3 Code issue 7338: https://github.com/pingdotgg/t3code/issues/7338
- [S24] Claude Code issue 97074: https://github.com/anthropics/claude-code/issues/97074
- [S25] Claude Code issue 78720: https://github.com/anthropics/claude-code/issues/78720
- [S26] cmux: https://github.com/manaflow-ai/cmux , `LICENSE`, `docs/remote-daemon-spec.md`, `docs/mobile-state-sync-v2.md`, `docs/ios-swift-mobile-plan.md`, `docs/ios-network-reliability.md`
- [S27] Happy: https://github.com/slopus/happy , `docs/cli-architecture.md`, `docs/protocol.md`, `docs/realtime-sync-and-rpc.md`, `docs/backend-architecture.md`, `packages/happy-cli/CLAUDE.md`
- [S28] Nimbalyst: https://github.com/nimbalyst/nimbalyst , `docs/TRANSCRIPT_ARCHITECTURE.md`, `docs/WORKTREE_RELIABILITY_IMPROVEMENTS.md`, `packages/electron/package.json`. Crystal: https://github.com/stravu/crystal
- [S29] vibe-kanban: https://github.com/BloopAI/vibe-kanban , `crates/executors/src/executors/claude.rs`, `claude/types.rs`. Shutdown post: https://www.vibekanban.com/blog/shutdown
- [S30] Claude Squad: https://github.com/smtg-ai/claude-squad
- [S31] emdash: https://github.com/generalaction/emdash . Xum: https://github.com/coder/xum . Omnara: https://github.com/omnara-ai/omnara
- [S32] Zed remote development: https://zed.dev/docs/remote-development . Source: https://github.com/zed-industries/zed/blob/main/crates/remote/src/remote_client.rs , `crates/remote/src/protocol.rs`, `crates/remote_server/Cargo.toml`, `crates/gpui/Cargo.toml`, README licensing section
- [S33] Zed parallel agents: https://zed.dev/docs/ai/parallel-agents . Terminal Threads: https://zed.dev/blog/terminal-threads . External agents: https://zed.dev/docs/ai/external-agents
- [S34] ACP: https://github.com/agentclientprotocol/agent-client-protocol , `docs/protocol/v2/migration.mdx`, `docs/protocol/v2/transports.mdx`, https://agentclientprotocol.com/protocol/overview . Adapter: https://github.com/agentclientprotocol/claude-agent-acp
- [S35] VS Code source: https://github.com/microsoft/vscode/blob/main/src/vs/base/parts/ipc/common/ipc.net.ts , `src/vs/platform/terminal/node/ptyService.ts`, `src/vs/platform/terminal/common/terminal.ts`
- [S36] VS Code Remote-SSH: https://code.visualstudio.com/docs/remote/ssh
- [S37] VS Code 1.130: https://code.visualstudio.com/updates/v1_130 . Agent Host: https://code.visualstudio.com/docs/agents/concepts/agent-host
- [S38] Agent Host Protocol: https://github.com/microsoft/agent-host-protocol , https://microsoft.github.io/agent-host-protocol/ , `docs/specification/overview.md`, `lifecycle.md`, `transport.md`, `terminal-channel.md`, `docs/guide/reconciliation.md`, `docs/guide/ahp-and-acp.md`, `Package.swift`, `clients/swift/CHANGELOG.md`
- [S39] Claude Code Remote Control: https://code.claude.com/docs/en/remote-control
- [S40] Claude Code desktop: https://code.claude.com/docs/en/desktop
- [S41] Claude Code programmatic use: https://code.claude.com/docs/en/headless.md
- [S42] Claude Code legal and compliance: https://code.claude.com/docs/en/legal-and-compliance.md
- [S43] Claude Code authentication: https://code.claude.com/docs/en/authentication.md
- [S44] Agent SDK overview: https://code.claude.com/docs/en/agent-sdk/overview.md
- [S45] Codex app-server: https://learn.chatgpt.com/docs/app-server (redirect from https://developers.openai.com/codex/app-server). Remote connections: https://learn.chatgpt.com/docs/remote-connections.md
- [S46] Cursor cloud agents: https://cursor.com/docs/cloud-agent
- [S47] Conductor: https://www.conductor.build/docs/reference/scripts , https://www.conductor.build/docs/concepts/git-worktrees , https://www.conductor.build/docs/concepts/workspaces-and-branches , https://www.conductor.build/changelog , https://www.conductor.build/blog/claude-subscription-update
- [S48] Conductor acquisition, secondary coverage: https://runtimewire.com/article/meta-acquires-conductor-november-cloud-shutdown , https://tech-insider.org/meta-acquires-conductor-ai-coding-startup-nov-20-shutdown-2026/
