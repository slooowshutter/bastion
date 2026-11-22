# Pitwall: contract of part 11, the start of a chat shown step by step and fully logged

Date: 22 Nov 2026, first version, by the lead of part 11. The owner's ask is `docs/TODO.md` section 76, the owner's words in `notes/2026-11-22-owner-notes-claude-start.md` (cs-1 to cs-6). This file and `proto/pitwall/v1/pitwall.proto` (the block "part 11") are the contract. The visible texts say Bastion; the code, the paths and the wire keep the name Pitwall.

**What it builds.** When the first prompt of a chat starts the agent, the chat shows the steps of the start live, with the time of each, instead of a spinner: prepare the workspace, start Claude, its startup hooks, the checkpoint, its MCP servers, the first reply. The engine times each step, keeps Claude's own debug file of the start, stores one row per start, logs one line per start, and the CLI prints them. A login that expired is an error with a "Log in" button, not a turn that completed.

**Cards of wave 1.** E1101 (engine: sections 2 to 7), A1101 (Mac app: section 8). No two cards change the same file. The lead wrote the limits (section 1, both files) and the protocol block before the cards; a card does not change them.

**Waves 2 and 3** (sections 9 and 10) are written after wave 1 starts: what each agent loads (76.4), the approval mode of each agent (76.6), and the logs in the Files page (76.5 with section 75). Their numbers are kept now: `Command` 107 to 118, `CommandResult` 72 to 80, `AgentEvent` 29 to 30, migration `0010`.

**Protocol rules** (as parts 9 and 10): the new arms (`Command` 106, `CommandResult` 71, `AgentEvent` 28) are at the end of their `oneof`, protocol 2 only (CONTRACTS-7.md 6.5), with their row in the version table (CONTRACTS-7.md 2.4, `engine/net/src/version.rs`). A connection of version 1 never gets a `start_steps` event (the `rewrite_` of the `session:` stream drops it) and `list_chat_starts` answers `INVALID_ARGUMENT` there.

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/PitwallKit/Sources/PitwallKit/Limits.swift` (by the lead).

| Name | Value | For |
|---|---|---|
| `START_SLOW_WARN` | 15 s | The engine logs one WARN line for a start longer than this (section 5) |
| `START_CAUSE_AFTER` | 10 s | The app names the cause of a start longer than this (section 8) |
| `START_SLOWEST_ACCENT_AFTER` | 2 s | The app gives the time of the slowest step the accent color past this (section 8) |
| `START_STEPS_EVERY` | 250 ms | At most one transient `start_steps` of a chat in this time (section 2.3) |
| `DEBUG_FILE_POLL` | 200 ms | How often the engine reads what Claude added to its debug file during a start |
| `DEBUG_FILES_KEPT` | 3 | Debug files kept for each chat (section 3) |
| `DEBUG_FILE_READ_MAX_BYTES` | 4 MiB | What the engine reads of one debug file during a start; the rest is not read |
| `START_CHILDREN_MAX` | 200 | Children of one step; more are not sent (the counts stay exact) |
| `START_CHILD_TEXT_MAX_BYTES` | 200 | `name` and `detail` of a child, each, cut at a UTF-8 boundary |
| `CHAT_STARTS_LIST_MAX` | 500 | Starts in one `chat_starts` |

## 2. The steps of a start (E1101)

### 2.1 What a start is

A start begins when `send_prompt` is accepted for a chat of kind `claude` that has no process (the chat is `EXITED`), or when a queued prompt starts a process again (after idle, Retry, a change of account or model, a crash). It ends at the first output of the agent for that prompt, or when the start fails or is stopped. A chat whose process runs has no start. Codex and ACP chats have no steps in part 11: the app keeps today's row for them.

### 2.2 The six steps

Always all six, in this order, each with the `id` below. A step's time runs from the end of the step before it (the first from the start) to the moment named.

| `id` | Shown as | Ends when | Children |
|---|---|---|---|
| `prepare` | Prepare workspace | The engine calls spawn (after `claude_below`, `claude_checked`, the project config, the account) | None |
| `spawn` | Start Claude | The first line of stdout | None. `detail`: the agent version once known (`claude --version` cached by the engine, or `claude_code_version` of `system/init`) |
| `hooks` | Startup hooks | The `control_response` to `initialize` | One per SessionStart hook line of the debug file (2.4) |
| `checkpoint` | Checkpoint | The user frame of the prompt is written (after `listed_before_prompt`, `claude_config_holds`, the checkpoint `BEFORE_PROMPT`) | None |
| `mcp` | MCP servers | `system/init` | One per server (2.4). The final status of each from `mcp_servers` of `system/init` |
| `first_reply` | First reply | The first `stream_event`, `assistant` or `result` frame after `system/init` | One per `system/api_retry` frame: `name` "Retry <attempt> of <max_retries>", `status` `retry`, `detail` "<error_status> <error>" ("401 authentication_failed") |

A step that the start never reached stays `PENDING`. When the start fails, the step that ran is `FAILED` and the start is `done`. When the owner stops the chat during a start, the step that ran is `FAILED` with no child, and the start is `done`.

### 2.3 On the wire

- **Live.** While a start runs, the engine sends `start_steps` as a transient event (`seq` 0, not journaled: the transient path of `engine/work/src/chats.rs`) on the chat's stream: one when the start begins (`prepare` `RUNNING`, so the app never shows a blank chat while the engine works), one at each change of a step's state, and one for new children, at most one per `START_STEPS_EVERY` for each chat; the latest state is always sent at the end of each period. Each one is the whole `StartSteps`, not a change.
- **Stored.** When the start ends, the engine journals one note `start_steps` (`engine/agent/src/notes.rs`): the final `StartSteps` with `done` true, written as proto3 JSON with the field names of the proto (`serde_json`, `json!`). The Claude decoder (`engine/agent/src/claude/decode.rs`) turns that note into a stored `start_steps` event. So the history, the CLI and the logs read the same data. The note is written before the first output frame is journaled, so the stored event comes right before the first reply.
- `start_id` is a UUID v4 in lower case, the same in every event of one start. `started_ms` is the wall clock when the start began; `offset_ms` of a step is from `started_ms`; `total_ms` is set when `done`.
- `mcp_connected`, `mcp_needs_auth`, `mcp_failed`, `mcp_other` count the `mcp_servers` of `system/init` by `status` (`connected`; `needs-auth`; `failed`; any other value). 0 until `system/init` came.

### 2.4 Children from the debug file

The names and times of hooks and servers are not in stream-json. During a start the engine reads Claude's debug file (section 3) every `DEBUG_FILE_POLL`, from where it stopped, at most `DEBUG_FILE_READ_MAX_BYTES` in all, whole lines only. The format is not a stable API: each line is matched on its own, a line that matches no rule is skipped, and a step whose lines never match has no children. Never an error for a line. The rules, on Claude Code 2.1.322 (recorded by the lead on 22 Nov, `engine/agent/tests/fixtures/claude-debug/`):

| Line (after `<ISO time> [DEBUG] `) | Child |
|---|---|
| `Hooks: SessionStart:<matcher> [<command>] (plugin <name>@<marketplace>) finished with status <n> (<ms>ms)` | Hook `<name>`, `ok` when `<n>` is 0 else `failed`, `<ms>` |
| The same with no `(plugin …)` part | Hook named by the last path part of the first word of `<command>` that is not `node`, `bash`, `sh`, `python3` or `python`, with quotes taken off |
| `MCP server "<name>": Starting connection with timeout of <n>ms` | Server `<name>`, `pending` |
| `MCP server "<name>": Successfully connected (transport: <t>) in <ms>ms` | `connected`, `<ms>` |
| `MCP server "<name>": Connection failed after <ms>ms…(<CODE>): …` | `failed`, `<ms>`, `detail` `<CODE>` (the text in the first parentheses after "after <ms>ms", if it is upper case letters, digits and `_` only, else empty) |
| `MCP server "<name>": Skipping connection (cached needs-auth)` | `needs_auth`, no time |

- A server or hook named twice is one child; the later line wins.
- When `system/init` comes, each server of its `mcp_servers` gets its final `status` from there (`needs-auth` as `needs_auth`), and a server only in `system/init` is added with no time. The children of `mcp` are sorted: `failed`, then `needs_auth`, then `pending`, then `connected`, then others, each by name.
- `detail` never holds a URL, a header, a path or the free text of an error: only the code above.

## 3. Claude's debug file (E1101)

- Every Claude process starts with `--debug=hooks,mcp,startup --debug-file <root>/state/chats/<chat_id>/claude-<n>.txt` (the two flags after the ones of CONTRACTS-3.md 6.2, before `--resume`). The category filter keeps the lines of 2.4 and the `[STARTUP]` lines, and keeps the file small for the whole life of the process (109 lines for a start on 22 Nov, against 410 with no filter).
- `<n>` is 1 + the largest number of the `claude-*.txt` files of that chat folder, 1 when there is none. The engine creates the file before the spawn, empty, with mode 0600 and `create_new`; Claude appends to it and keeps the mode (checked 22 Nov). If the file cannot be made, the start goes on with no debug flags, and a WARN line says why.
- After the file `<n>` is made, the engine deletes `claude-<m>.txt` for every `<m>` ≤ `<n>` − `DEBUG_FILES_KEPT`. When the workspace of a chat is archived, every `claude-*.txt` of its chats goes.
- One file per process start, not per message. It stays on the machine that runs the chat. It is never sent in a log line, a notice or a report: it can hold MCP HTTP headers.

## 4. The store and `list_chat_starts` (E1101)

### 4.1 Migration `engine/migrations/0009_part11.sql`

Appended last to `MIGRATIONS`. One row per start that ended, written with the stored note.

```sql
CREATE TABLE chat_start (
  start_id        TEXT PRIMARY KEY NOT NULL,
  chat_id         TEXT NOT NULL,
  workspace_id    TEXT NOT NULL,
  organization_id TEXT NOT NULL,
  agent           TEXT NOT NULL,
  agent_version   TEXT NOT NULL,
  account         TEXT NOT NULL,
  host            TEXT NOT NULL,
  started_ms      INTEGER NOT NULL,
  total_ms        INTEGER NOT NULL,
  prepare_ms      INTEGER,
  spawn_ms        INTEGER,
  hooks_ms        INTEGER,
  checkpoint_ms   INTEGER,
  mcp_ms          INTEGER,
  first_reply_ms  INTEGER,
  mcp_connected   INTEGER NOT NULL,
  mcp_needs_auth  INTEGER NOT NULL,
  mcp_failed      INTEGER NOT NULL,
  mcp_other       INTEGER NOT NULL,
  outcome         TEXT NOT NULL CHECK (outcome IN ('ok', 'failed', 'stopped')),
  steps           BLOB NOT NULL
);
CREATE INDEX chat_start_by_chat ON chat_start (chat_id, started_ms DESC);
CREATE INDEX chat_start_by_started ON chat_start (started_ms DESC);
```

`<step>_ms` is the step's `duration_ms`, NULL when it has none. `steps` is the encoded final `StartSteps` (protobuf). `host` is the name of this engine's host as `hello` gives it.

### 4.2 The command

| Command | Result | Rules |
|---|---|---|
| `list_chat_starts` (106) | `chat_starts` (71) | `chat_id` empty: the starts of every chat of the host; else of that chat (unknown: `NOT_FOUND`). Newest first by `started_ms`, then `start_id`. `limit` 0 or above `CHAT_STARTS_LIST_MAX`: `CHAT_STARTS_LIST_MAX`. Any paired device and `cli` may send it: it holds no text of a chat. |

## 5. Logs (E1101)

- **Spans.** `tracing` span `chat.start` with the fields `chat`, `workspace`, `account`, `host`, `start`, and one child span per step of 2.2, entered and left when the step starts and ends. The work before the spawn that writes no record today is timed in child spans of `prepare`: each run of `claude_below`, each of `claude_checked`; and in `checkpoint`: `listed_before_prompt`, `claude_config_holds`, the wait for the checkpoint lock, and each git command of `take_checkpoint`.
- **One INFO line per start that ended**, with `start`, `chat`, `outcome`, `total_ms`, each `<step>_ms`, the four MCP counts and the agent version. No name of a server or hook, no path, no text.
- **One WARN line** when `total_ms` is above `START_SLOW_WARN`, naming the slowest step and its time: "start of chat <chat> took <total> s, slowest: <step> <time> s".

## 6. CLI (E1101)

- `pitwall chat timings <chat>`: one row per start of the chat, oldest first: the start time, each step's seconds with one decimal (empty when none), the total, the MCP counts, the outcome. From `list_chat_starts`.
- `pitwall starts [--last <n>]` (default 20, at most `CHAT_STARTS_LIST_MAX`): the last `<n>` starts of the host, sorted slowest first: chat, start time, total, slowest step, MCP counts. From `list_chat_starts` with an empty `chat_id`.
- `pitwall chat raw` prints the time of each record (`ts_ms` as local time with milliseconds) before its source. It still needs no running engine.

## 7. A login that failed is an error (E1101)

Recorded on host 14 on 21 Nov (`engine/agent/tests/fixtures/claude-stream/auth-expired.*`, from the chats "hiiiii" and "hello"): `system/api_retry` frames with `error_status` 401 and `error` `authentication_failed`; an `assistant` frame with `"error": "authentication_failed"`, `model` `<synthetic>` and the text "Failed to authenticate: OAuth session expired and could not be refreshed"; a `result` with `subtype` `success` and `is_error` true.

1. An `assistant` frame whose `error` is `authentication_failed` gives a `notice` of level `ERROR`, the text "Claude is not logged in on <host> for account <account>. Log in again." and the action `login` (CONTRACTS-5.md 18.6), not a message of the agent.
2. A `result` with `is_error` true ends the turn `FAILED`, `error_category` `agent`, `error_message` the `result` text: never `COMPLETED`.
3. The start's `first_reply` step is `FAILED`, with the retries as children (2.2).
4. Check the `/usage` limit probe (`engine/agent/src/claude/probe.rs`): what it gets when the login expired ("the limit probe gives no window" was logged on host 14 on 21 Nov). If it can tell an expired login, the engine logs it as a WARN with the cause, and the start of a chat of that account sends the notice of rule 1 at once, before the spawn; the start still runs. Write what you found in your report.

## 8. The Mac app (A1101)

The working row of a Claude chat (`apple/PitwallKit/Sources/PitwallKit/Chat/ChatRows.swift`, `WorkingRow`: "Starting Claude" and "Working") becomes the steps of the start while a start runs, and one line in the transcript after it.

1. **Collapsed** (the default): the spinner, the label of the current step (2.2 "Shown as"), its time counting live, a chevron at the right: `◌ Connecting MCP servers · 12 s` (the `mcp` step reads "Connecting MCP servers" while it runs).
2. **Expanded**: the six steps, each with ✓ (done), the spinner (running), ✕ (failed) or ○ (pending), its label, and its time at the right. `spawn` shows the version ("Start Claude 2.1.330"). `hooks` shows "5/5" (done of all) and its children: each hook with its time; the hooks under 1 s are folded into one row with the names joined by " · " and the largest time. `mcp` shows the counts ("2 connected · 34 need sign-in · 16 failed") and its children grouped by status, the groups `failed` and `needs_auth` closed at first, with "Show all <n>". `first_reply` shows its retries.
3. **Look.** The accent color of the theme only for the step that runs (its spinner and label) and for the time of the slowest step when it is above `START_SLOWEST_ACCENT_AFTER`. Everything else in the theme's secondary and tertiary text colors: no tint, no gradient, no other shade. Red only for a failed step and an error. Times in monospaced digits, right-aligned, one decimal under 10 s, whole seconds above.
4. **Open or closed** is saved in the app's settings: opened once, the next starts show it open.
5. **When the start ends**, the panel folds into one line that stays in the transcript, from the stored event: `Started in 52 s · slowest: startup hooks 32 s` (or `Start failed · <step>` in red). A click opens the six steps again. In a chat read again later, the same line comes from the stored event.
6. **The cause.** When `total_ms` is above `START_CAUSE_AFTER` and the slowest step is `mcp` with servers that did not connect, the line says "<n> MCP servers did not connect (<a> need sign-in, <f> failed)" with a button "MCP servers…" that opens Settings at the Agents page (`SettingsWindowController.open(page: .agents)`, the host of the chat). When the slowest is `hooks`, it names the slowest hook: "The startup hook <name> took <t> s".
7. **No blank chat.** From the first transient `start_steps` (`prepare` running) the row shows "Preparing workspace". The row of a Codex or ACP chat stays as today.
8. **The notice with the action `login`** shows in red with a button "Log in" that does what the agents page's log in does for that agent and host (the existing action, never a new flow).
9. **Signposts.** `OSSignposter` intervals (subsystem the app's bundle ID, category `chat`): `send` from the Send click to the `prompt` event of that prompt, and `firstRow` from the Send click to the first row of the reply drawn (docs/TODO.md section 48).
10. **Fixtures and pictures.** The `--fixture` data gets one chat in each state: collapsed while MCP servers connect, expanded while they connect, finished (the folded line), the auth error, and the prepare step. `PitwallApp --fixture --screenshot` makes a picture of each (the way the app's other fixture pictures are made), in `graphite` and one light theme, checked by the builder before the report.
11. Tests with the prefix `a1101_`: the label and time of the current step, the folding of fast hooks, the grouping and order of servers, the counts line, the cause line and its button, the folded line from a stored event, the open state kept in the settings, the `login` notice and its button.

## 9. Wave 2: what each agent loads, and the approval mode of each agent

Written after wave 1 starts (cards E1102, E1103, A1102, A1103). Numbers kept: `Command` 107 to 114, `CommandResult` 72 to 77.

## 10. Wave 3: the logs in the Files page

Written after wave 2 (cards E1104, A1104, with section 75). Numbers kept: `Command` 115 to 118, `CommandResult` 78 to 80.

## 11. Not in part 11

Steps for Codex and ACP chats (they have no debug file; their row stays). The steps on the iPhone (the phone keeps its working row; the stored event is skipped there). A lower `MCP_TIMEOUT` (76.10 question 2: tested on host 14 with the data of this part first).
