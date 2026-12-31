# Bastion: contract of part 12, the start of a chat shown step by step and fully logged

Date: 22 Nov 2026, first version, by the lead of part 12. (First written as part 11; renamed the same day because the voice agent version 2 of another workspace took part 11, its card IDs, its protocol numbers and migration 0009.) The owner's ask is `docs/TODO.md` section 81, the owner's words in `notes/2026-11-22-owner-notes-claude-start.md` (cs-1 to cs-6). This file and `proto/bastion/v1/bastion.proto` (the block "part 12") are the contract. The visible texts say Bastion; the code, the paths and the wire keep the name Bastion.

**What it builds.** When the first prompt of a chat starts the agent, the chat shows the steps of the start live, with the time of each, instead of a spinner: prepare the workspace, start Claude, its startup hooks, the checkpoint, its MCP servers, the first reply. The engine times each step, keeps Claude's own debug file of the start, stores one row per start, logs one line per start, and the CLI prints them. A login that expired is an error with a "Log in" button, not a turn that completed.

**Cards of wave 1.** E1201 (engine: sections 2 to 7), A1201 (Mac app: section 8). No two cards change the same file. The lead wrote the limits (section 1, both files) and the protocol block before the cards; a card does not change them.

**Waves 2 and 3** (sections 9 and 10): what each agent loads (81.4), the approval mode of each agent (81.6), and the logs in the Files page (81.5 with section 75). Cards E1202, E1203, A1202, A1203 (wave 2), E1204, A1204 (wave 3). The lead wrote their protocol block, limits, migrations and stubs too.

**Protocol rules** (as parts 9 and 10): the new arms (`Command` 111, `CommandResult` 75, `AgentEvent` 28) are at the end of their `oneof`, protocol 2 only (CONTRACTS-7.md 6.5), with their row in the version table (CONTRACTS-7.md 2.4, `engine/net/src/version.rs`). A connection of version 1 never gets a transient `start_steps` (the `rewrite_` of the `session:` stream drops it); the stored one reaches it as a `raw` event with `native_type` `start_steps`, so its `seq` has no gap (an old app hides `raw`). The new commands answer `INVALID_ARGUMENT` "This command needs protocol 2." there.

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/BastionKit/Sources/BastionKit/Limits.swift` (by the lead).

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

## 2. The steps of a start (E1201)

### 2.1 What a start is

A start begins when `send_prompt` is accepted for a chat of kind `claude` that has no process (the chat is `EXITED`), or when a queued prompt starts a process again (after idle, Retry, a change of account or model, a crash). It ends at the first output of the agent for that prompt, or when the start fails or is stopped. A chat whose process runs has no start. Codex and ACP chats have no steps in part 12: the app keeps today's row for them.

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

The names and times of hooks and servers are not in stream-json. During a start the engine reads Claude's debug file (section 3) every `DEBUG_FILE_POLL`, from where it stopped, at most `DEBUG_FILE_READ_MAX_BYTES` in all, whole lines only. The format is not a stable API: each line is matched on its own, a line that matches no rule is skipped, and a step whose lines never match has no children. Never an error for a line. The rules, on Claude Code 2.1.322 (recorded by the lead on 22 Nov, `tests/fixtures/claude-debug/`):

| Line (after `<ISO time> [DEBUG] `) | Child |
|---|---|
| `Hooks: SessionStart:<matcher> [<command>] (plugin <name>@<marketplace>) finished with status <n> (<ms>ms)` | Hook `<name>`, `ok` when `<n>` is 0 else `failed`, `<ms>` |
| `Hooks: SessionStart:<matcher> [<command>] (plugin <name>@<marketplace>) moved to the background (<ms>ms)` (a hook that goes on after the start) | Hook `<name>`, `ok`, `<ms>` |
| The same with no `(plugin …)` part | Hook named by the last path part of the first word of `<command>` that is not `env`, `node`, `bash`, `sh`, `python3` or `python` and holds no `=`, with quotes taken off and cut at the first `?` or `#`; no such word: `hook` |
| `MCP server "<name>": Starting connection with timeout of <n>ms` | Server `<name>`, `pending` |
| `MCP server "<name>": Successfully connected (transport: <t>) in <ms>ms` | `connected`, `<ms>` |
| `MCP server "<name>": Connection failed after <ms>ms…(<CODE>): …` | `failed`, `<ms>`, `detail` `<CODE>` (the text in the first parentheses after "after <ms>ms", if it is upper case letters, digits and `_` only, else empty) |
| `MCP server "<name>": Skipping connection (cached needs-auth)` | `needs_auth`, no time |

- A server or hook named twice is one child; the later line wins.
- When `system/init` comes, each server of its `mcp_servers` gets its final `status` from there (`needs-auth` as `needs_auth`), and a server only in `system/init` is added with no time. The children of `mcp` are sorted: `failed`, then `needs_auth`, then `pending`, then `connected`, then others, each by name.
- `detail` never holds a URL, a header, a path or the free text of an error: only the code above.

## 3. Claude's debug file (E1201)

- Every Claude process starts with `--debug=hooks,mcp,startup --debug-file <root>/state/chats/<chat_id>/claude-<n>.txt` (the two flags after the ones of CONTRACTS-3.md 6.2, before `--resume`). The category filter keeps the lines of 2.4 and the `[STARTUP]` lines, and keeps the file small for the whole life of the process (109 lines for a start on 22 Nov, against 410 with no filter).
- `<n>` is 1 + the largest number of the `claude-*.txt` files of that chat folder, 1 when there is none. The engine creates the file before the spawn, empty, with mode 0600 and `create_new`; Claude appends to it and keeps the mode (checked 22 Nov). If the file cannot be made, the start goes on with no debug flags, and a WARN line says why.
- After the file `<n>` is made, the engine deletes `claude-<m>.txt` for every `<m>` ≤ `<n>` − `DEBUG_FILES_KEPT`. When the workspace of a chat is archived, every `claude-*.txt` of its chats goes.
- One file per process start, not per message. It stays on the machine that runs the chat. It is never sent in a log line, a notice or a report: it can hold MCP HTTP headers.

## 4. The store and `list_chat_starts` (E1201)

### 4.1 Migration `engine/migrations/0010_part12.sql`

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
| `list_chat_starts` (111) | `chat_starts` (75) | `chat_id` empty: the starts of every chat of the host; else of that chat (unknown: `NOT_FOUND`). Newest first by `started_ms`, then `start_id`. `limit` 0 or above `CHAT_STARTS_LIST_MAX`: `CHAT_STARTS_LIST_MAX`. Any paired device and `cli` may send it: it holds no text of a chat. |

## 5. Logs (E1201)

- **Spans.** `tracing` span `chat.start` with the fields `chat`, `workspace`, `account`, `host`, `start`, and one child span per step of 2.2, entered and left when the step starts and ends. The work before the spawn that writes no record today is timed in child spans of `prepare`: each run of `claude_below`, each of `claude_checked`; and in `checkpoint`: `listed_before_prompt`, `claude_config_holds`, the wait for the checkpoint lock, and each git command of `take_checkpoint`.
- **One INFO line per start that ended**, with `start`, `chat`, `outcome`, `total_ms`, each `<step>_ms`, the four MCP counts and the agent version. No name of a server or hook, no path, no text.
- **One WARN line** when `total_ms` is above `START_SLOW_WARN`, naming the slowest step and its time: "start of chat <chat> took <total> s, slowest: <step> <time> s".

## 6. CLI (E1201)

- `bastion chat timings <chat>`: one row per start of the chat, oldest first: the start time, each step's seconds with one decimal (empty when none), the total, the MCP counts, the outcome. From `list_chat_starts`.
- `bastion starts [--last <n>]` (default 20, at most `CHAT_STARTS_LIST_MAX`): the last `<n>` starts of the host, sorted slowest first: chat, start time, total, slowest step, MCP counts. From `list_chat_starts` with an empty `chat_id`.
- `bastion chat raw` prints the time of each record (`ts_ms` as local time with milliseconds) before its source. It still needs no running engine.

## 7. A login that failed is an error (E1201)

Recorded on host 14 on 21 Nov (`tests/fixtures/claude-stream/auth-expired.frames.jsonl`, from the chat "hiiiii"): `system/api_retry` frames with `error_status` 401 and `error` `authentication_failed`; an `assistant` frame with `"error": "authentication_failed"`, `model` `<synthetic>` and the text "Failed to authenticate: OAuth session expired and could not be refreshed"; a `result` with `subtype` `success` and `is_error` true.

1. An `assistant` frame whose `error` is `authentication_failed` gives a `notice` of level `ERROR`, the text "Claude is not logged in on <host> for account <account>. Log in again." and the action `login` (CONTRACTS-5.md 18.6), not a message of the agent.
2. A `result` with `is_error` true ends the turn `FAILED`, `error_category` `agent`, `error_message` the `result` text: never `COMPLETED`. Except a turn that ended at a usage limit (`TurnCompleted.limit` true, CONTRACTS-6.md 9.2): its status stays what it was before part 12, so the limit wait and its notifications do not change.
3. The start's `first_reply` step is `FAILED`, with the retries as children (2.2).
4. Check the `/usage` limit probe (`engine/agent/src/claude/probe.rs`): what it gets when the login expired ("the limit probe gives no window" was logged on host 14 on 21 Nov). If it can tell an expired login, the engine logs it as a WARN with the cause, and the start of a chat of that account sends the notice of rule 1 at once, before the spawn; the start still runs. Write what you found in your report.

## 8. The Mac app (A1201)

The working row of a Claude chat (`apple/BastionKit/Sources/BastionKit/Chat/ChatRows.swift`, `WorkingRow`: "Starting Claude" and "Working") becomes the steps of the start while a start runs, and one line in the transcript after it.

1. **Collapsed** (the default): the spinner, the label of the current step (2.2 "Shown as"), its time counting live, a chevron at the right: `◌ Connecting MCP servers · 12 s` (the `mcp` step reads "Connecting MCP servers" while it runs).
2. **Expanded**: the six steps, each with ✓ (done), the spinner (running), ✕ (failed) or ○ (pending), its label, and its time at the right. `spawn` shows the version ("Start Claude 2.1.330"). `hooks` shows "5/5" (done of all) and its children: each hook with its time; the hooks under 1 s are folded into one row with the names joined by " · " and the largest time. `mcp` shows the counts ("2 connected · 34 need sign-in · 16 failed") and its children grouped by status, the groups `failed` and `needs_auth` closed at first, with "Show all <n>". `first_reply` shows its retries.
3. **Look.** The accent color of the theme only for the step that runs (its spinner and label) and for the time of the slowest step when it is above `START_SLOWEST_ACCENT_AFTER`. Everything else in the theme's secondary and tertiary text colors: no tint, no gradient, no other shade. Red only for a failed step and an error. Times in monospaced digits, right-aligned, one decimal under 10 s, whole seconds above.
4. **Open or closed** is saved in the app's settings: opened once, the next starts show it open.
5. **When the start ends**, the panel folds into one line that stays in the transcript, from the stored event: `Started in 52 s · slowest: startup hooks 32 s` (or `Start failed · <step>` in red). A click opens the six steps again. In a chat read again later, the same line comes from the stored event.
6. **The cause.** When `total_ms` is above `START_CAUSE_AFTER` and the slowest step is `mcp` with servers that did not connect, the line says "<n> MCP servers did not connect (<a> need sign-in, <f> failed)" with a button "MCP servers…" that opens Settings at the Agents page (`SettingsWindowController.open(page: .agents)`, the host of the chat). When the slowest is `hooks`, it names the slowest hook: "The startup hook <name> took <t> s".
7. **No blank chat.** From the first transient `start_steps` (`prepare` running) the row shows "Preparing workspace". The row of a Codex or ACP chat stays as today.
8. **The notice with the action `login`** shows in red with a button "Log in" that does what the agents page's log in does for that agent and host (the existing action, never a new flow).
9. **Signposts.** `OSSignposter` intervals (subsystem the app's bundle ID, category `chat`): `send` from the Send click to the `prompt` event of that prompt, and `firstRow` from the Send click to the first row of the reply drawn (docs/TODO.md section 48).
10. **Fixtures and pictures.** The `--fixture` data gets one chat in each state: collapsed while MCP servers connect, expanded while they connect, finished (the folded line), the auth error, and the prepare step. `BastionApp --fixture --screenshot` makes a picture of each (the way the app's other fixture pictures are made), in `graphite` and one light theme, checked by the builder before the report.
11. Tests with the prefix `a1201_`: the label and time of the current step, the folding of fast hooks, the grouping and order of servers, the counts line, the cause line and its button, the folded line from a stored event, the open state kept in the settings, the `login` notice and its button.

## 9. Wave 2: what each agent loads, and the approval mode of each agent

Cards: **E1202** (engine: 9.1 to 9.5), **E1203** (engine: 9.6), **A1202** (Mac: 9.7), **A1203** (Mac: 9.8). Facts recorded by the lead on 22 Nov with Claude Code 2.1.322 (`tests/fixtures/claude-inventory/`):

- Over the stream-json channel, before any user message, `{"subtype":"mcp_status"}` answers in under 1 s with `mcpServers`: for each server `name`, `status` (`connected`, `needs-auth`, `failed`, `pending`, `disabled`), `scope` (`user`, `project`, `local`, `dynamic` for a plugin, `claudeai`), `source` (`user`, `project`, `local`, `plugin`, `claudeai`), `config` (`type`, `url` or `command`/`args`/`env`, `headers`), `transport`, `urlHost`, `error`, `tools`, `serverInfo`. A `pending` server becomes final after its connection; asking again gives the new status.
- `{"subtype":"mcp_toggle","serverName":…,"enabled":false}` answers `success` and is saved by Claude for that folder only (`~/.claude.json` → `projects[<cwd>].disabledMcpServers`). `mcp_reconnect` answers the reconnect's error when it fails. `reload_plugins` answers `success`.
- `claude plugin list --json` lists the installed plugins: `id` (`<name>@<marketplace>`), `version`, `scope`, `enabled`, `installPath`, `errors`. `claude plugin details <name>` prints its skills, agents, hooks and MCP servers (text). `claude plugin disable|enable <id>` turns one off or on for the account.
- The synced plugins of a claude.ai organization are in `<config dir>/plugins/synced/<org>_<user>/<name>/`, each with `<name>.meta.json` (`"marketplace_name":"knowledge-work-plugins"`).
- `claude --permission-mode auto` runs a shell command with no question (`permissionMode` `auto` in `system/init`); so does `bypassPermissions`.

### 9.1 The inventory session (E1202)

To read and change what Claude loads for one account in one folder, the engine starts Claude as a chat does (the same program, account environment and config dir, stream-json, `--permission-prompt-tool stdio`, no `--mcp-config`), sends `initialize`, then `mcp_status` every second until no server is `pending` or `INVENTORY_WAIT` passed, and never sends a user message. The folder: the workspace's folder when a `workspace_id` is given, else the home folder of the host user. The session stays open for the actions of 9.3 and ends after `INVENTORY_IDLE` with no command, when the engine stops, or when a third one would start (`INVENTORY_SESSIONS_MAX`: the oldest ends). Its stderr is logged as a chat's is; its debug file is not made.

### 9.2 `list_agent_inventory` (E1202)

| Command | Result | Rules |
|---|---|---|
| `list_agent_inventory` (112) | `agent_inventory` (76) | `agent`: an agent entry ID (empty: `claude`). `account`: an account of the organization for that agent (empty: the first). `workspace_id`: empty, or a workspace of that organization (unknown: `NOT_FOUND`). `refresh` false: the last inventory of the same four keys if it is younger than `INVENTORY_FRESH`, else read now. From `cli`: refused ("Use the app."). |

What `AgentInventory` holds, for each kind:

| | Claude | Codex | OpenCode (and other ACP agents: servers only) |
|---|---|---|---|
| Servers | `mcp_status` of 9.1 | `config/read` → `config.mcp_servers` (5.8 of CONTRACTS-5.md), status `configured` | `debug config` → `mcp` (7.1 of CONTRACTS-5.md), status `configured` |
| Plugins | `claude plugin list --json`, with `synced` true for the IDs found in `plugins/synced/*/`, and the parts of each from `claude plugin details` (each line matched on its own; a line that does not match is skipped) | None | None |
| Skills | Each `skills/<name>/SKILL.md` of the config dir (`user`), of the folder's `.claude/` (`project`) and of each plugin's `installPath` (`plugin`) | Each `skills/<name>/SKILL.md` of `CODEX_HOME` (default `~/.codex`) | Each `skill/<name>/SKILL.md` and `skills/<name>/SKILL.md` of `~/.config/opencode/` and of the folder's `.opencode/` |
| Hooks | The hook events of each enabled plugin (from `details`), and the `hooks` keys of the account's `settings.json` and the folder's `.claude/settings.json` | None | None |

- A server is one row by name. Its `sources` hold every place it was found, its `plugins` every plugin that ships it ("gmail" from six plugins is one row with six plugins). `in_bastion`: a server of Bastion's own list (`McpServer`) has the same name, or the same URL host and path.
- `url_host` only, never the URL's path, query or a header. `error_code`: the code of `error` as in 2.4, never its text. `copyable`: `stdio`, `http` or `sse`, not `claudeai-proxy`, and its name fits `McpServer.name` once lower-cased with other characters as `-`.
- `off`: the owner turned it off in Bastion (9.4). A server that is `off` is listed with status `off`.
- Folders are written relative: `~/` for the home folder, `<workspace>/` for the workspace's folder. Never a token, a header value or an environment value.
- At most `INVENTORY_ITEMS_MAX` in each list.

### 9.3 `agent_inventory_action` and `finish_agent_sign_in` (E1202)

| Command | Result | Rules |
|---|---|---|
| `agent_inventory_action` (113) | `agent_inventory` (76), or `agent_sign_in` (77) for `sign_in`, or `mcp_server` (32) for `give_to_every_agent` | The four keys of 9.2, then one action. From `cli`: refused. |
| `finish_agent_sign_in` (114) | `agent_inventory` (76) | `flow_id` of a live sign-in (else `NOT_FOUND`), `callback_url` the whole address the browser was sent to (else `INVALID_ARGUMENT`). |

| Action | Claude | Codex, OpenCode |
|---|---|---|
| `server_off`, `server_on` | 9.4. The choice is stored and the row shows `off`; nothing is sent to the inventory session, so Claude's own settings for the home folder (the owner's terminal) stay as they are | 9.4 |
| `reconnect` | `mcp_reconnect` in the session; its error, if any, is the row's `error_code` | `FAILED_PRECONDITION` "Bastion cannot reconnect a server of <agent>." |
| `sign_in` | `mcp_authenticate {serverName, redirectUri: "http://127.0.0.1:<redirect_port>/callback", redirectUriOnly: true}` in the session; the answer's address is `authorize_url`, and the flow lives `AGENT_SIGN_IN_WAIT`. The app opens it in the browser of the Mac in front, its catcher (the one of `begin_mcp_login`) takes the redirect, and the app sends `finish_agent_sign_in`; the engine sends `mcp_oauth_callback_url {serverName, callbackUrl}`. When Claude refuses the redirect address, the engine tries once without `redirectUri` and the answer's own address is sent; the app then shows a field "Paste the address of the page that did not load" for the callback. | `FAILED_PRECONDITION` "Sign in to this server in <agent>." |
| `sign_out` | `mcp_clear_auth` | as above |
| `give_to_every_agent` | A new server in Bastion's own list (`upsert_mcp_server` rules of CONTRACTS-4.md), from the server's `config`: `stdio` keeps `command` and `args`, and each `env` name becomes an `env_names` slot whose value the engine copies into its secret store itself; `http`/`sse` keeps `url`, and an `Authorization` header becomes `auth` `HEADER` with its value copied the same way. OAuth servers: `auth` OAuth, and the owner signs in again in Bastion (Claude's token stays Claude's). A value never leaves the engine. A name already in Bastion's list: `ALREADY_EXISTS`. Not `copyable`: `FAILED_PRECONDITION`. | The same, from the agent's config |
| `plugin_off`, `plugin_on` | `claude plugin disable|enable <id>` with the account's environment, then `reload_plugins` in the session. Its output's last line is the error, if it fails | `FAILED_PRECONDITION` |

### 9.4 A server turned off in Bastion (E1202)

Bastion keeps the owner's choice for each agent and server name, for every account of that agent: a chat can move to another account by itself (CONTRACTS-6.md 9.2), and a server turned off must stay off there (`agent_server_choice`, migration `0011_part12_servers.sql`; its `account` column is always written `""`). It wins in every Bastion chat of that agent, in every folder:

- **Claude.** At each start, after the `control_response` to `initialize` and before the user frame, the engine sends `mcp_toggle` for each row: `enabled` false for `off`, true for a server turned back on. Rows of servers turned back on are kept, so a folder where Claude saved it off is turned on again. The engine waits, within `AGENT_INIT_WAIT`, for an answer to each toggle before the user frame. In `AUTO`, a toggle that turns a server off and answers an error or no answer, or choices that cannot be read, fail the start with the action `retry`; in `ASK` the error is logged and the start goes on (a card still guards each tool).
- **Codex.** `-c mcp_servers.<name>.enabled=false` for each `off` row (the form of CONTRACTS-5.md 5.8).
- **OpenCode.** `{"enabled":false}` for each `off` row in `mcp` (CONTRACTS-5.md 7.1).
- A change calls `Engine::tools_changed` (CONTRACTS-4.md 10.3 rule 2), so the processes of that agent restart at their next prompt.

```sql
CREATE TABLE agent_server_choice (
  agent      TEXT NOT NULL,
  account    TEXT NOT NULL,
  server     TEXT NOT NULL,
  off        INTEGER NOT NULL CHECK (off IN (0, 1)),
  changed_ms INTEGER NOT NULL,
  PRIMARY KEY (agent, account, server)
);
```

### 9.5 Limits of wave 2

| Name | Value | For |
|---|---|---|
| `INVENTORY_WAIT` | 30 s | 9.1: the wait for no `pending` server |
| `INVENTORY_STATUS_EVERY` | 1 s | 9.1: how often `mcp_status` is asked while a server is `pending` |
| `INVENTORY_IDLE` | 300 s | 9.1: a session with no command ends |
| `INVENTORY_SESSIONS_MAX` | 2 | 9.1: sessions at once on a host |
| `INVENTORY_FRESH` | 600 s | 9.2: an inventory is read again after this |
| `INVENTORY_ITEMS_MAX` | 1000 | 9.2: items of each list |
| `AGENT_SIGN_IN_WAIT` | 600 s | 9.3: a sign-in flow lives this long |

### 9.6 The approval mode of each agent (E1203)

The owner's choice of 22 Nov (cs-5): auto for every agent by default, with a setting for each agent on each host to make it ask. It changes CONTRACTS-5.md 7.1 and section 14 for the mode `ask` only, and CONTRACTS-4.md section 9 rule 7; those files point here.

| Command | Result | Rules |
|---|---|---|
| `list_approval_modes` (115) | `approval_modes` (78) | Every agent entry of the host with its mode. No row: `AUTO`. |
| `set_approval_mode` (116) | `approval_modes` (78) | `agent` an agent entry ID (else `NOT_FOUND`), `mode` not `UNSPECIFIED`. From `cli`: refused ("Use the app."), so an agent can never change its own mode. Then `Engine::tools_changed` for every organization. |

```sql
CREATE TABLE agent_approval_mode (
  agent      TEXT PRIMARY KEY NOT NULL,
  mode       TEXT NOT NULL CHECK (mode IN ('auto', 'ask')),
  changed_ms INTEGER NOT NULL
);
```
(migration `0012_part12_modes.sql`)

| Kind | `AUTO` | `ASK` (today's behavior) |
|---|---|---|
| `claude` | `--permission-mode auto` (after `--permission-prompt-tool stdio`, which stays: a question that Claude still asks is a card) | `--permission-mode default`, so the owner's own `permissions.defaultMode` cannot make an Ask chat run unasked |
| `codex` | `approvalPolicy` `"never"` in `thread/start` and `thread/resume`; the owner's own servers are not turned off, except those turned off in Bastion (9.4), and rule 5.8.5 of CONTRACTS-5.md still stops the process when one of those starts | `"on-request"`; own servers off (CONTRACTS-5.md 5.8) |
| `acp` `opencode` | No forced `ask` for `bash` and `edit`; the owner's own servers are not turned off. A tool turned off in Bastion stays off: its `deny` rules are written as today, and the wildcard check of CONTRACTS-5.md 7.1 (`debug agent <name>`) still runs for each of them, so the last rule that matches an off tool must be `deny` | Today's 7.1: `ask` forced, own servers off |
| a plain ACP agent | Unchanged: the engine asks for each outside hub tool as before; the hub rule below is for the three known families only | Unchanged |

- **The hub.** In `AUTO`, an outside tool in state `ON` runs with no question of the engine (as `ALWAYS`, CONTRACTS-4.md section 9). A tool in state `OFF` stays off. `device_run` keeps the device's own card (CONTRACTS-4.md section 14): that is the phone's or Mac's safety, not the agent's.
- **A nested chat** (`run_agent`, CONTRACTS-4.md section 13) runs in the stricter of the two modes: an `ASK` caller never starts an `AUTO` chat.
- **The owner's own OpenCode server named `bastion`** is turned off in both modes, beside the hub entry.
- `list_chat_tools` reports `asks` false for an outside tool that runs unasked in `AUTO`.
- **`set_approval_mode` answers only after** every live process whose digest changed is marked stale (`restart_for_tools` awaited), so a prompt sent right after it never runs in the old mode. Each start also compares the mode it was started in with the mode now, before it hands a prompt over. A digest that cannot be rebuilt marks the process stale (it stops when idle).
- Under CONTRACTS-4.md section 15, a process of the host user (an `AUTO` agent too) can act as the owner on the host; the refusal from `cli` keeps an agent from changing a mode through Bastion's own paths only.
- The mode is part of the digest of the process (CONTRACTS-4.md 10.3 rule 2) for every kind: a change restarts each live process at its next prompt (an `IDLE` one at once), so a process started in `AUTO` never keeps running after the owner chose `ASK`. A test proves it for each kind.
- `SessionStarted.permission_mode` already shows the mode that the agent reports.

#### 9.6.1 Approve all

The Mac offers **Approve all** alongside Auto and Ask when the selected machine advertises
`AgentApprovalMode.supports_approve_all` for that entry. Only Claude Code, Codex and OpenCode
entries support it. Confirm the machine, agent and consequences before sending
`set_approval_mode` with `APPROVAL_MODE_APPROVE_ALL` (3). The switch affects all chats of
that entry on that host, including Chief. Auto remains the default. Older hosts retain the
two original choices. Older clients may display the new value as Auto and can still select Ask.

The new mode inherits Auto's server choices and disabled tools. Claude uses
`bypassPermissions`. Codex lets the enabled Bastion tools reach the host while keeping
its sandbox. Eligible tool permission requests with an Allow once option are answered
automatically. Chief can archive workspaces, push branches, open and merge pull requests
without a confirmation card. Nesting takes the least permissive mode along the caller chain.
Device permissions, trust in project configuration, owner questions, plan decisions, caller
checks, workspace levels and action validation keep their existing rules.

The choice takes effect on the next prompt. Pending cards remain pending. A stopped turn,
a stale process or a failed mode lookup cannot grant a new automatic approval. A running
agent may retain its launch flags until the turn ends. Changing back to Auto or Ask clears
the grant. Store the grant in the existing engine table, keyed by agent, atomically with
removal of the legacy row. Older engines fall back to Auto, and any subsequent legacy mode
write takes precedence. Removing an entry or changing what it runs revokes the grant.
Bind the grant to the entry's creation and launch configuration. A grant that cannot
be verified, including a creation-time-only grant from a preview build, falls back
to Auto. Re-enabling Approve all cannot revive an earlier privileged process.
The host verifies the caller before applying a chat's grant to a hub request.

Verify the wire round trip, app-only writes, real store restart, nested modes, revocation,
protected actions and the Mac confirmation and cancellation paths. Check both Apple clients.

### 9.7 The Mac app: what each agent loads (A1202)

On the Settings window's Agents page (cards A948, A948b), the "MCP servers" section becomes "What each agent loads", for the host chosen at the top:

1. Pickers: the agent (Claude, Codex, OpenCode, each ACP entry), the account, and "All projects" or one workspace. "Refresh" sends `refresh` true. While the engine reads: "Reading what <agent> loads…" with a spinner; Claude can take up to 30 s.
2. **MCP servers**, grouped by source in this order: Bastion ("Given to every agent", the existing list of Bastion's servers with its actions, unchanged), "Your <agent> settings" (user, project, local), each plugin (its name; a synced one says "Synced from your claude.ai organization"), "claude.ai connectors" (with "Manage on claude.ai", which opens `https://claude.ai/settings/connectors`). Each row: name, status (Connected, Needs sign-in, Failed · <code>, Pending, Off), the plugins it comes from ("from 6 plugins"), the transport and URL host, tool count. A row also in Bastion's list says "Also in Bastion". Row actions: Sign in (needs sign-in), Reconnect (failed), Turn off / Turn on, Give to every agent (when `copyable` and not in Bastion). A bulk action at the group header: "Turn off the <n> that need sign-in or failed".
3. **Plugins**: each with version, on/off switch, "Synced from your claude.ai organization" when synced, and its skills, hooks and servers as counts that open to names. A group action "Turn off all synced plugins".
4. **Skills** and **Hooks**: name and folder (`~/.claude/skills/x`), grouped by source.
5. **Sign in**: opens `authorize_url` in the default browser; the app's catcher gets the redirect and sends `finish_agent_sign_in`; if the catcher cannot listen or the flow says so, a field to paste the address. The row shows "Signing in…" until the answer.
6. The rules of A948b and of the 20 Nov memory hold: rows keyed by host, agent, account and server; an action is bound to the host and keys it was shown for; a reply for another host or keys is dropped; nothing typed survives a change of the pickers.
7. Tests with the prefix `a1202_`: grouping and order, duplicates as one row, the actions sent with the right keys, a stale reply dropped, sign-in with the catcher and with paste.

### 9.8 The Mac app: the approval mode (A1203)

In Settings → Approvals, the section “Agents ask before they act” lists the selected
host's agents via `list_approval_modes`. Each supported row offers Auto and Ask. Add
Approve all only when advertised (9.6.1), with a summary of all three choices below
the rows. On an older host keep the original two descriptions and explain how to
get the new option. Plain ACP agents keep their own settings.

Name the agent and machine in the warning. Explain that the grant persists across
all workspaces on the machine, including Chief's four protected actions. Cancel is
the default. Confirming sends `set_approval_mode` only if the same agent, machine
and connection are still selected. Never replay a mode change on reconnect. Read the
host's current modes again instead. A reply for another host is dropped. Test with
the prefix `a1203_`.

## 10. Wave 3: the logs, in the Files page of section 75

Cards **E1204** (engine: 10.1 to 10.4) and **A1204** (Mac: 10.5). Section 75 of `docs/TODO.md` describes a Files page of every file Bastion keeps; this wave builds its logs part as a Settings page "Files and logs", which section 75 extends later.

### 10.1 The kinds

| `kind` | Files | Delete | Clear | Retention |
|---|---|---|---|---|
| `engine_log` | `state/bastiond.log` | No | Yes (emptied in place) | `keep_mb` (default `ENGINE_LOG_KEEP_MB`): above it, the oldest half is cut at a line end |
| `engine_err`, `engine_out` | `state/bastiond.err.log`, `state/bastiond.out.log` (the service's raw output on a host), and `state/com.marclamy.bastion.local.err.log`, `state/com.marclamy.bastion.local.out.log` (the Mac's own engine, `LocalService.swift`) | No | Yes | as `engine_log` |
| `keeper_log` | `state/keeper.log` | No | Yes | as `engine_log` |
| `keeper_err`, `keeper_out` | `state/keeper.err.log`, `state/keeper.out.log` (the Keeper service's raw output on a host), and `state/com.marclamy.bastion.local.keeper.err.log`, `.out.log` (the Mac's own Keeper) | No | Yes | the `keep_mb` of `engine_log`: no row of their own |
| `claude_debug` | `state/chats/<chat>/claude-<n>.txt` (section 3), one entry per chat | Yes | No | `DEBUG_FILES_KEPT` per chat, and `keep_days` (default `DEBUG_KEEP_DAYS`) |
| `terminal_log` | `state/terminals/<id>/`, one entry per terminal | No: the terminal's history goes with its workspace | No | None |
| `chat_journal` | `state/chats/<chat>/*.seg`, one entry per chat | No: a chat goes with its workspace's archive | No | None |
| `database` | `state/bastion.db` and its `-wal` | No | No | None |

A journal, a terminal log and the database are never deleted from this page: deleting them loses chats or history. They are listed so their size is known.

### 10.2 The commands (E1204)

| Command | Result | Rules |
|---|---|---|
| `list_log_files` (117) | `log_files` (79) | Every entry of 10.1 that exists, by kind then path: `id` (the kind and the path under the root), `path` (absolute), `size`, `modified_ms`, `writing` (written in the last `LOG_WRITING_WINDOW`), `files` (how many files the entry groups), `chat_id` when it is a chat's. With the total, the free space of the disk of the root, the log level and the retention of each kind. |
| `log_file_action` (118) | `log_files` (79) | `id` of an entry; `clear` true: emptied (only a kind that can be cleared); false: deleted (only `claude_debug`). Else `FAILED_PRECONDITION` with the reason of 10.1. |
| `set_log_settings` (119) | `log_files` (79) | `level`: `error`, `warn`, `info`, `debug` or `trace` (else `INVALID_ARGUMENT`), applied at once with `tracing_subscriber::reload` and kept; `BASTION_LOG` in the environment still wins at the engine's start. `retention`: for a kind of 10.1 with retention; 0 is "no limit". |
| `read_log_file` (120) | `log_chunk` (80) | `id`, `offset`, at most `LOG_READ_MAX_BYTES` from it. A `claude_debug` file is redacted line by line, failing closed: a line whose text holds, in any case, `header`, `auth` (so `authorization`, `oauth`), `bearer`, `basic` followed by any white space, `key` (so `api-key`, `apikey`, `x-api-key`, `?key=`), `cookie`, `token`, `secret`, `pass` (so `password`, `passwd`), `sk-`, `sk_`, a URL with a user part (`://` then `@` before the next `/`), or a bare token (below), is sent as its time and level followed by `[redacted]`; every other line as it is. Every other kind is sent as it is, but each bare token is masked in place: its secret part becomes as many `*`, so offsets and sizes stay those of the file. A bare token is, wherever it is: a GitHub token (`ghp_`, `gho_`, `ghu_`, `ghs_`, `ghr_` with 20 or more letters and digits, or `github_pat_`), a Slack token (`xox<letter>-`), a JWT (`eyJ`, then two dots), the value of `X-Amz-Signature=`, a key after `sk-`, `sk_` or `rk_` that no letter, digit, `-` or `_` comes before, when it starts with `sk-ant-`, `sk-proj-`, `sk_live_`, `sk_test_`, `rk_live_` or `rk_test_` or its body is 20 or more characters (after a `/` or a `.`, with a digit), the token after `Bearer` and spaces or tabs (any length after a `:` or a `"`, as in a header; 8 or more characters elsewhere), and the user part of a URL up to its last `@` before the host (with a `:`, or 20 or more characters). The prefix (`ghp_`, `sk-`, `Bearer `, `://`) stays visible. The end of a log being written, after its last line end, is held back while its last word, or its last two (`Bearer ab`), holds or ends with the start of such a token; the size of the reply then ends before it. A chunk starts and ends at a line end (a line longer than `LOG_READ_MAX_BYTES` is sent as `[redacted]`), so no line is judged in two halves. For a `claude_debug` file, `offset` and `size` count bytes of the redacted text, not of the file: the reply echoes the `offset` asked, and the next chunk starts at `offset` plus the bytes that came. A log, a debug file, a chat folder, or `state/chats` itself that is a link is refused, for every action and for a read. Clear and the retention cut open the file with no-follow and act only when the opened file is a regular file with one link and the same device and inode as the one checked. The newest debug file of a chat whose Claude process runs is never deleted. |

All four from paired app devices only; from `cli`: refused ("Use the app."), since an agent on the host speaks as `cli`. The settings are kept in `log_setting` (migration `0013_part12_logs.sql`):

```sql
CREATE TABLE log_setting (
  key   TEXT PRIMARY KEY NOT NULL,
  value TEXT NOT NULL
);
```
Keys: `level`, and `keep_days.<kind>`, `keep_mb.<kind>`.

### 10.3 Retention (E1204)

At the engine's start and every `LOG_SWEEP_EVERY`, the engine applies 10.1's retention. Each file deleted or cut is one INFO line with its kind and size, never its content.

### 10.4 Limits of wave 3

| Name | Value | For |
|---|---|---|
| `LOG_WRITING_WINDOW` | 60 s | 10.2: `writing` |
| `LOG_READ_MAX_BYTES` | 1 MiB | 10.2: one `read_log_file` |
| `LOG_SWEEP_EVERY` | 1 h | 10.3 |
| `ENGINE_LOG_KEEP_MB` | 50 | 10.1 default |
| `DEBUG_KEEP_DAYS` | 14 | 10.1 default |
| `LOG_VIEW_MAX_BYTES` | 16 MiB | 10.5: the most the app reads of one file into its viewer: the last 16 MiB of the size the first answer gave; it never reads past that size, and says "Showing the last 16 MB" when it cut |

### 10.5 The Mac app (A1204)

A Settings page "Files and logs" (a new page of the Settings window, after Machines), for the host chosen at the top:

1. At the top: the total size, the free space of that disk, the log level as a menu (Error, Warning, Info, Debug, Trace).
2. One group per kind, in the order of 10.1, with its total size and its retention as two small fields (days, MB) where it has one. Each entry: its name (the file name; a chat's entries show the chat's title when the app knows it), size, last write ("now" while `writing`), and its actions: Open (local host: in the default editor, except a `claude_debug` file, which always opens in the app's window, redacted, as on a remote host, since it can hold MCP headers; remote: the app reads it with `read_log_file` into a read-only text window, at most `LOG_VIEW_MAX_BYTES`: from the size of the first answer less that, to that size, never more), Show in Finder (local only), Copy path, Clear or Delete where allowed, with a confirmation that names what goes.
3. Not this card (A1201's files): after A1201 and A1204 are merged, the lead adds a "Full log" link to the expanded steps panel that opens that chat's newest Claude debug file the same way.
4. The rules of 9.7 point 6 hold.
5. Tests with the prefix `a1204_`.

### 10.6 Protocol numbers of part 12

`Command`: 111 `list_chat_starts`, 112 `list_agent_inventory`, 113 `agent_inventory_action`, 114 `finish_agent_sign_in`, 115 `list_approval_modes`, 116 `set_approval_mode`, 117 `list_log_files`, 118 `log_file_action`, 119 `set_log_settings`, 120 `read_log_file`. `CommandResult`: 75 `chat_starts`, 76 `agent_inventory`, 77 `agent_sign_in`, 78 `approval_modes`, 79 `log_files`, 80 `log_chunk`. `AgentEvent`: 28 `start_steps`. All protocol 2 only. Part 11 (the voice agent version 2, another workspace) holds `Command` 106 to 110, `CommandResult` 71 to 74 and migration 0009: whichever of the two merges second puts its migrations after the other's in `MIGRATIONS`.

## 11. Not in part 12

Steps for Codex and ACP chats (they have no debug file; their row stays). The steps on the iPhone (the phone keeps its working row; the stored event is skipped there). A lower `MCP_TIMEOUT` (81.10 question 2: tested on host 14 with the data of this part first).
