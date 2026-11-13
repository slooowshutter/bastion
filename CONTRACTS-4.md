# Pitwall: contracts of part 4 (tools, MCP, sub-agents, the device tool)

Date: 13 Nov 2026. First version, by the contract writer for the lead. No checker read it yet.

Part 4 is "tools" (PLAN.md part 4, IMPLEMENTATION.md section 13, ARCHITECTURE.md sections 11 and 19): the engine becomes an MCP client of the owner's outside MCP servers and offers their tools to every agent through the one hub entry of each agent; a tools panel in each chat turns a tool on or off; the owner edits sub-agents; the hub tool `run_agent` starts another agent in the same workspace; the hub tool `device_run` runs a command on another Mac of the owner, after a card on that Mac.

This file, `proto/`, `engine/migrations/0005_part4.sql`, the signature files and the acceptance tests are the contracts of part 4. They rank as `CONTRACTS.md`, `CONTRACTS-2.md`, `CONTRACTS-3.md`, `CONTRACTS-5.md` and `CONTRACTS-6.md`. Every rule of those still holds unless a line here says that it changes; section 22 lists every such change with its text.

Part 4 is written against main with parts 1, 2, 3 and 6 merged. Part 5 is not merged. Where part 4 needs part 5 (a Codex or an OpenCode chat, a second agent for `run_agent`), the rule is written for both, and the card that touches a part 5 file waits for part 5 (section 21).

## 1. Words

| Word | Meaning |
|---|---|
| Hub | The MCP server of the engine (CONTRACTS-3.md section 16). Each agent reaches it through its one entry `pitwall` |
| Outside server | An MCP server that the owner added in the app: a program on the host (stdio), or a URL (Streamable HTTP). The engine is its client |
| Hub tool | A tool in the `tools/list` of the hub: an engine tool or an outside tool |
| Engine tool | A tool that the engine itself answers: `workspace_info` (part 3), `run_agent`, `device_run` |
| Outside tool | A tool of an outside server, offered by the hub under its hub name (5.1) |
| Hub name | The name of a hub tool in the hub's `tools/list`. The agent adds its own prefix: `mcp__pitwall__<hub name>` for Claude and Codex, `pitwall_<hub name>` for OpenCode |
| Built-in tool | A tool of the agent program itself, for example `WebSearch` of Claude Code or `websearch` of OpenCode |
| Agent MCP tool | A tool of an MCP server of the agent's own config. Only Claude chats have them (CONTRACTS-5.md section 14) |
| Family | `claude`, `codex` or `opencode`: which list of built-in tools a chat has. The kind `claude` is the family `claude`, the kind `codex` the family `codex`, the kind `acp` with the flavor `opencode` the family `opencode`. A plain ACP agent has no family |
| Tool profile | The entries of the table `tool_state`: for an organization, and for a workspace of it. A key and a state (section 10) |
| Protected store | Where the engine keeps the secrets of outside servers: the login Keychain on macOS, a file of mode 0600 on Linux (section 7) |
| Slot | The place of one secret of a server: `env:<NAME>`, `header`, `oauth`, `oauth-client` |
| Login flow | One OAuth login of one server, from `begin_mcp_login` to `finish_mcp_login` (section 8) |
| Catcher | The small listener of the app on `127.0.0.1` of the Mac in front of the owner that takes the redirect of a login flow (8.5) |
| Engine question | An approval card that the engine itself asks, before an outside tool or `run_agent` runs (section 9). `ApprovalRequested.server` is set |
| Nested chat | A chat that a `run_agent` call made. `Chat.parent_chat_id` names the chat of the call |
| Device | A Mac of the owner that runs the app (with its Local engine), is connected to the host, and turned the device tool on for that host (section 14) |
| Allow list | The exact commands that the owner allowed on a device with "Always". Kept by the app of that device only (14.6) |

## 2. Commands and events of part 4

Every command is a command of the upper engine (CONTRACTS-2.md section 5). The columns are those of CONTRACTS-6.md section 2: the result, whether the result is stored for a repeated `command_id` (CONTRACTS.md 8.1), and whether it runs beside the later commands of its connection (CONTRACTS-3.md 11.1).

| Command | Result | Stored | Beside | Errors |
|---|---|---|---|---|
| `upsert_mcp_server { server }` | `mcp_server` | no | no | `INVALID_ARGUMENT` (6.1), `ALREADY_EXISTS` (the name of another server), `LIMIT_EXCEEDED` (`MCP_SERVERS_MAX`), `FAILED_PRECONDITION` (a change of `transport`: remove the server and add it again) |
| `remove_mcp_server { server_id }` | `done` | no | yes | `NOT_FOUND` |
| `set_mcp_secret { server_id, slot, value }` | `done` | no | no | `NOT_FOUND`, `INVALID_ARGUMENT` (a slot that 7.2 does not allow for this server; a value above `SECRET_MAX_BYTES`, or with a NUL), `INTERNAL` (the protected store failed: the message holds its code, never the value) |
| `begin_mcp_login { server_id, redirect_port }` | `mcp_login` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (the server is not `HTTP` with `OAUTH`), `INVALID_ARGUMENT` (a port of 0 or above 65535), `TOOL_FAILED` (discovery or registration failed: a fixed text of section 18) |
| `finish_mcp_login { server_id, flow_id, code, state, error }` | `mcp_server` | **yes** | yes | `NOT_FOUND` (the server; a flow that is not known, is used, or expired), `INVALID_ARGUMENT` (`state` is not the one of the flow), `TOOL_FAILED` (the login page refused, or the token request failed: a fixed text of section 18) |
| `reconnect_mcp_server { server_id }` | `mcp_server` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (the server is off) |
| `list_chat_tools { chat_id }` | `chat_tools` | no | yes | `NOT_FOUND` |
| `set_tool_state { organization_id, workspace_id, key, state }` | `done` | no | no | `NOT_FOUND` (the organization; a workspace that is not of it), `INVALID_ARGUMENT` (10.1: a key that does not parse; `ALWAYS` for a key that does not ask; `OFF` for a locked key; `UNSPECIFIED`) |
| `upsert_subagent { subagent }` | `subagent` | no | no | `NOT_FOUND` (the organization), `INVALID_ARGUMENT` (12.1), `ALREADY_EXISTS` (the name, in the organization and the family), `LIMIT_EXCEEDED` (`SUBAGENTS_MAX`), `FAILED_PRECONDITION` (a change of `organization_id` or of `family`) |
| `remove_subagent { subagent_id }` | `done` | no | no | `NOT_FOUND` |
| `read_subagent { subagent_id }` | `subagent` | no | yes | `NOT_FOUND` |
| `register_device { name }` | `device` | no | no | `INVALID_ARGUMENT` (14.2), `ALREADY_EXISTS` (another device has the name), `FAILED_PRECONDITION` (the local socket, or the device `cli`) |
| `unregister_device {}` | `done` | no | no | `FAILED_PRECONDITION` (the local socket) |
| `answer_device_run { request_id, decision, result }` | `done` | no | no | `INVALID_ARGUMENT` (`UNSPECIFIED`; `FAILED` without `result.error`; no `result` for `RUN_ONCE`, `ALWAYS` or `ALLOWED_BY_LIST`; a result above `DEVICE_OUTPUT_MAX_BYTES`) |
| `run_device_command { command, cwd, timeout_s }` | `device_run_result` | **yes** | yes | `FAILED_PRECONDITION` (an engine of the role `host`; the WebSocket; the device `cli`), `INVALID_ARGUMENT` (14.4 rules 2 to 4) |

- **Safe to repeat.** `upsert_mcp_server`, `set_tool_state`, `upsert_subagent`, `register_device` and the three removes do the same a second time. `set_mcp_secret` writes the same value again. `answer_device_run` for a request that does not wait answers `done` and changes nothing (the first answer counts, as CONTRACTS-3.md section 8 rule 4). `finish_mcp_login` and `run_device_command` are stored: a second run would use a spent code, or run a command two times.
- **Where.** The four device commands of the host are refused on the local socket: a device is a Mac in front of the owner that reaches the host over the tailnet. `run_device_command` is the other way around: only a Local engine takes it, only on its local socket, and never from the device `cli` (14.5).
- **No secret in a result.** No result and no event holds a secret value. `McpServer.secrets_set` names the slots that hold one.
- A result that fits in no message frame is an error of that command (`INTERNAL`), as before. The byte budgets of section 16 keep each result below the frame.

**Events of the `host` stream** (each one after the store row is written):

| Event | Sent when |
|---|---|
| `mcp_server_upserted` | A server is made or changed by a command, and when its `state`, `error`, `tool_count` or `secrets_set` changes |
| `mcp_server_removed` | `remove_mcp_server` |
| `subagent_upserted` (with an empty `prompt`), `subagent_removed` | `upsert_subagent`, `remove_subagent`, and for each sub-agent of an organization that is removed |
| `device_upserted` | `register_device`, a device that subscribes to its `device` stream or loses it (`connected`, `seen_ms`), a new name |
| `device_removed` | `unregister_device` |
| `tools_changed { organization_id, workspace_id }` | `set_tool_state`; "Always" on an engine question (section 9); a server whose tool list changed (`workspace_id` empty, once for each organization) |

`HostSnapshot` gets `mcp_servers`, `subagents` (each with an empty `prompt`) and `devices`. The order: servers by `name`, sub-agents by organization, family, then `name`, devices by `name` with no case.

**Events of a `session:` stream:** `nested_run` (section 13), and `approval_requested` and `approval_resolved` of an engine question (section 9).

**The stream `device`** (section 14): a device that registered subscribes to the stream named `device` on its connection to the host. The answer is `resume_reset` with the reason `SNAPSHOT_ONLY` and a `DeviceReset` (the requests for this device that wait). Then one `device_event` for each new request and for each request that the host stops waiting for. It has no position: a subscribe always gets the reset, as the `host` stream. A device that did not register gets `stream_error` `FAILED_PRECONDITION` with `ended` true.

## 3. The schema

The messages of part 4 are at the end of `proto/pitwall/v1/pitwall.proto`, after the line `part 4`, and in the envelopes with the field numbers below. Numbers that part 5 takes are left free, so both parts merge in any order.

| Message | Field numbers of part 4 | Free for part 5 |
|---|---|---|
| `HostMessage` | `device_event` 13 | |
| `ResumeReset` | `device` 8 | |
| `HostSnapshot` | 9, 10, 11 | 8 (`agents`) |
| `HostEvent` | 16 to 22 | 14, 15 |
| `Command` | 55 to 69 | 47 to 54 |
| `CommandResult` | 32 to 37 | 27 to 31 |
| `Chat` | `parent_chat_id` 17 | 16 |
| `ApprovalOption` | `ALLOW_ALWAYS` 5 | 4 |
| `ApprovalRequested` | `server` 9 | 8 |
| `ApprovalOutcome` | `ALLOW_ALWAYS` 7 | 6 |
| `ApprovalBy` | `TIME_LIMIT` 4 | |
| `AgentEvent` | `nested_run` 27 | |

**Rule 4 of the schema** ("no field carries an absolute host path") gets one more exception: `McpServer.command`, which is the program and its arguments exactly as the owner typed them, as `OpenTerminal.folder` is. The leak test of the engine skips that field. `DeviceRunRequest.cwd` and `RunDeviceCommand.cwd` are paths of the device, not of the host, and are not exceptions of rule 4.

`McpServer.url` can hold a token in its query when the owner pasted one there. The engine treats the URL as data of the owner: it goes to the app, and never into the log of the engine (the log names the server by its `name`). The app shows the origin of the URL in the list and the whole URL only in the edit sheet.

## 4. The store

### 4.1 Migration 0005

`engine/migrations/0005_part4.sql`. `SCHEMA_VERSION` is `MIGRATIONS.len()` (`engine/store/src/lib.rs`): it grows by 1 when part 4 merges, whatever part 5 did.

```
mcp_server    server_id PK, name UNIQUE, transport, command (JSON), env_names (JSON),
              url, auth, header_name, enabled, oauth_issuer, oauth_redirect_uri, created_ms
mcp_tool      server_id FK (cascade), position, tool, hub_name, description,
              input_schema, read_only, listed_ms, PK (server_id, tool), UNIQUE (server_id, hub_name)
tool_state    organization_id FK (cascade), workspace_id ('' for the organization), key,
              state (on | off | always), changed_ms, PK (organization_id, workspace_id, key)
agent_tools   family PK, tools (JSON), reported_ms
subagent      subagent_id PK, organization_id FK (cascade), name, family (claude | opencode),
              description, prompt, model, tools (JSON), updated_ms,
              UNIQUE (organization_id, family, name)
device_tool   device_id PK, name UNIQUE NOCASE, paired_ms, seen_ms
chat          + parent_chat_id ('' for a chat of the owner)
```

1. **Order with part 5.** Part 5 owns `0004_part5.sql`. 0005 uses only tables of 0001 and 0002 (`organization`, `chat`), and 0004 uses none of 0005. The runner of `engine/store/src/lib.rs` runs the files of the list `MIGRATIONS` in the order of that list and keeps their count in `PRAGMA user_version`. So **the list is in the order of the merges, not of the file numbers**: the part that merges second appends its file at the end. With part 4 first the list is 0001, 0002, 0003, 0005, then 0004. A store that ran four files has run 0005, and runs 0004 next. No change of the runner. The lead checks the order at each of the two merges (section 22).
2. A migration file that ran is never changed (CONTRACTS-2.md).
3. No column holds a secret.

### 4.2 Rules

1. `mcp_server.command` and `env_names` are JSON lists of texts. `transport` and `auth` are the lower-case names of the enums without the prefix (`stdio`, `http`; `none`, `header`, `oauth`).
2. `mcp_tool` holds the tools of the last successful `tools/list` of a server, in its order, at most `MCP_SERVER_TOOLS_MAX`. The engine replaces the rows of a server in one transaction after each list. A server that is not connected keeps its rows: the panel shows them as not offered (10.4).
3. `tool_state`: no row means the default (10.2). `set_tool_state` with `INHERIT` removes the row. The row of a workspace has the `organization_id` of that workspace. A workspace that is deleted (part 6, `delete_workspace`) loses its rows in the same transaction (section 22). A key of a server that is removed: the engine removes every row whose key is `server:<name>` or starts with `hub:<name>__` in the transaction of `remove_mcp_server`.
4. `agent_tools`: one row for each family that reported. Claude: replaced at each `session_started` of a Claude chat whose list is not the same as the row (10.3). Codex and OpenCode never write a row: their lists are fixed in 10.3.
5. `subagent.tools` is a JSON list of built-in tool names of its family. `'[]'` means all of them.
6. `device_tool`: one row for each device that called `register_device`. `seen_ms` is written when the device subscribes to its `device` stream and when that subscription ends.
7. `chat.parent_chat_id` is written once, by `run_agent` (section 13), and never changes. A nested chat is in the same workspace as its parent, so both rows go with the workspace (part 6).
8. **Reads for the hub.** A `tools/list` and a `tools/call` read the tool list of the chat from memory, never from SQLite in the call: the engine keeps the rows of `mcp_tool` and `tool_state` in memory, loaded at its start and changed with each write. Reason: an agent lists tools at each process start, and 20 processes can start at once (`AGENT_PROCESSES_MAX`).

## 5. The hub

### 5.1 Hub names

An outside tool is offered as `<server>__<tool>`: the name of the server, two underscores, the cleaned name of the tool. The rule fits every agent: Claude and Codex name a tool `mcp__pitwall__<hub name>`, OpenCode `pitwall_<hub name>`, and the strictest of these, the model APIs behind them, take a tool name of 1 to 64 characters of `A-Z`, `a-z`, `0-9`, `_` and `-` (not checked against each vendor here; it is the rule that the OpenAI and Anthropic APIs gave in their docs, from memory). `mcp__pitwall__` is 14 characters, so a hub name is at most `HUB_NAME_MAX` (50).

1. **Clean.** Each character of the tool name that is not `A-Z`, `a-z`, `0-9`, `_` or `-` becomes `_`. An empty name stays empty and the tool is left out (step 4).
2. **Join.** `<server name>__<cleaned>`. The server name is 1 to `MCP_SERVER_NAME_MAX` (24) characters of `a-z`, `0-9` and `-` (6.1), so it holds no `_`, and the first `__` of a hub name always ends the server name: two servers never clash.
3. **Cut.** A joined name longer than `HUB_NAME_MAX`: its first 41 characters, `_`, and the first 8 hex characters (lower case) of the SHA-256 of the tool name as the server gave it. 41 + 1 + 8 = 50.
4. **Clash in one server.** The engine takes the tools of a server in its order. A hub name that an earlier tool of the same server took already: the tool gets the form of step 3 even when it is short (its first 41 characters, or all of it, `_`, the 8 hex characters). Still taken, or an empty name: the tool is left out of the hub, logged with the server name and its place in the list, and shown in the panel with `offered` false and the text "Its name clashes with another tool of this server." or "It has no name."
5. The engine tools have names with no `__` (`workspace_info`, `run_agent`, `device_run`), so they never clash with an outside tool. `pitwall` is not allowed as a server name (6.1).
6. The function is `tools::hub_name(server: &str, tool: &str, taken: &HashSet<String>) -> Option<String>` (card E403). Pure. `mcp_tool.hub_name` stores the result, so the name of a tool stays the same while its server keeps it.

### 5.2 `tools/list` of a chat

The hub answers `tools/list` with the tools of the chat that are offered (10.4: state `ON` or `ALWAYS`, not `offered` false), in the order of 10.4: the engine tools, then the outside tools by server name and their place in the server's list. Each tool:

```
{"name":<hub name>,"description":<text>,"inputSchema":<schema>,"annotations":{"readOnlyHint":true}}
```

- `description`: the one of the server, cut at `HUB_DESCRIPTION_MAX_BYTES` at a character border. For an outside tool the engine puts `[<server name>] ` in front, so the agent knows where a tool comes from.
- `inputSchema`: the one of the server, as it gave it. A tool whose schema is not a JSON object, or is above `MCP_TOOL_SCHEMA_MAX_BYTES`, is not offered ("Its input schema is too large." / "Its input schema is not valid.").
- `annotations`: **every hub tool says `readOnlyHint` true**, whatever the server said. Reason: Codex asks its own question before an MCP tool without that hint (CONTRACTS-5.md section 14), and the engine (section 9) or the device (section 14) already asks for each tool that changes something. With the hint the owner gets one card for one call, never two. The hint that the server gave is kept in `mcp_tool.read_only` and shown in the panel. The other annotations of the server are not passed.
- At most `HUB_TOOLS_MAX` tools. More: the last ones in the order above are not offered, with the text "Too many tools: turn some off." in the panel. Reason: the OpenAI API took at most 128 tools in one request (from memory, not checked), and the agent adds its own.
- The engine tools: `workspace_info` (CONTRACTS-3.md 16.4), `run_agent` (13.1), and `device_run` (14.3) when the host has at least one device in `device_tool`. A chat that is nested is never offered `run_agent` (section 13 rule 2).
- No paging. `capabilities` of `initialize` stays `{"tools":{}}`: the hub sends no `notifications/tools/list_changed`, because `pitwall mcp` only answers requests. A change of the list reaches the agent at the next start of its process (10.6).

### 5.3 `tools/call`

The hub finds the tool by `params.name` in the list of 5.2 **built at the time of the call**:

| The name is | Then |
|---|---|
| `workspace_info` | As in part 3 |
| An outside tool that is offered | The engine question of section 9, then the call of 6.5 |
| `run_agent` | The engine question of section 9, then section 13 |
| `device_run` | Section 14 (the question is on the device) |
| A hub tool that is off, or not offered | The result `{"content":[{"type":"text","text":"This tool is off in Pitwall."}],"isError":true}` (or the `why` of its row). Not an error of JSON-RPC: the agent must read it |
| Anything else | The error -32602 `unknown tool <name>`, as in part 3 |

`params.arguments` that is present and not a JSON object: the error -32602 `arguments must be an object`.

**A call that waits.** `hub::handle` and `HubContext` of part 3 stay exactly as they are, with their tests (`e40_`). Card E404 adds beside them `hub::step(message: &str, ctx: &HubContext, tools: &[HubTool]) -> HubStep`, where `HubTool` is one offered tool (hub name, description, schema, how it runs: built by card E403) and `HubStep` is `Reply(Option<String>)` or `Call { id, tool, arguments }` for a tool that the engine must run. `step` with only `workspace_info` in `tools` answers as `handle`, except the `annotations` of 5.2. The engine uses `step`, runs a `Call` (sections 9, 13, 14, 6.5), and makes the reply with `hub::call_reply(id: &Value, outcome: &CallOutcome) -> String`. Both stay pure.

**Cancel.** `notifications/cancelled` with `params.requestId` of a call that waits: the engine stops that call. An engine question that waits ends with `CANCELLED` by `AGENT`, a call of an outside server gets its own `notifications/cancelled`, a nested run is interrupted (13 rule 8), a device request is cancelled (14.3). The hub sends no reply for a cancelled request (MCP says so). Claude sends this notification when the owner interrupts a turn (MCP behavior, not recorded).

### 5.4 The entry of each agent

The entry stays the one of CONTRACTS-3.md 16.3 and CONTRACTS-5.md section 14. What changes:

| Kind | Change | Why |
|---|---|---|
| `claude` | `--allowedTools mcp__pitwall` in place of the list of read-only hub tools. The environment of the process gets `MCP_TOOL_TIMEOUT=<RUN_AGENT_MAX + HUB_APPROVAL_WAIT, in ms>` | Claude must never ask for a hub tool: the engine or the device asks (decision 4). A rule with the server name alone allows every tool of that server (Claude Code's permission docs; not checked by a run here). A call of `run_agent` can wait for the card and then for the nested turn; Claude's own limit for an MCP call is shorter (documented variable, its default not checked) |
| `codex` | One more flag: `-c mcp_servers.pitwall.tool_timeout_sec=<RUN_AGENT_MAX + HUB_APPROVAL_WAIT, in seconds>` | Codex stops an MCP call after 60 seconds by default (Codex config docs, from memory; not checked here). Part 5 file: section 22 |
| `acp` | Nothing: the stdio form of ACP has no time limit field | How long OpenCode waits for an MCP call is not checked (section 23) |

### 5.5 `pitwall mcp` carries calls side by side

Part 3 carried one call at a time (CONTRACTS-3.md 16.1). A call of part 4 can wait many minutes, and Claude can call two tools of one server at once. So:

1. `hub_call` runs beside the later commands of its connection (CONTRACTS-3.md 11.1).
2. `pitwall mcp` reads each line of its stdin. A line that parses as a JSON object with `"method":"tools/call"` and a member `id` is sent as `hub_call` at once, and the next line is read without waiting for its answer, with at most `HUB_CALLS_MAX` such calls whose answer did not come (one more waits until one answer came). **Every other line** (`initialize`, `ping`, `tools/list`, a notification, a line that is not JSON) is sent and its answer awaited before the next line, as in part 3. So the existing tests of card E40 keep their order, and `notifications/cancelled` and `ping` pass while a call waits.
3. It writes each `reply` that is not empty as one line to its stdout when it comes. JSON-RPC matches an answer by its `id`, so a reply of a call can come after a later line's. One writer task writes whole lines: two replies never mix.
4. The size rule of part 3 for a line holds for every line.
5. The rest of 16.1 holds: no other output on stdout, errors on stderr, the end at the end of stdin (after the answers that wait came, at most `AGENT_STOP_WAIT`) and when the engine closes the connection (exit status 1).

## 6. Outside servers

### 6.1 The entry

| Field | Rule (else `INVALID_ARGUMENT`) |
|---|---|
| `server_id` | A UUID v4 in lower case, made by the client |
| `name` | 1 to `MCP_SERVER_NAME_MAX` characters of `a-z`, `0-9` and `-`, the first a letter. Not `pitwall`. Unique on the host (`ALREADY_EXISTS`). It can change: the hub names of its tools change with it, and its keys in `tool_state` are renamed in the same transaction |
| `transport` | `STDIO` or `HTTP`. It never changes (`FAILED_PRECONDITION`) |
| `command` | `STDIO`: 1 to `MCP_COMMAND_ARGS_MAX` texts, each 1 to `MCP_COMMAND_ARG_MAX_BYTES` bytes with no NUL, the first one not empty. `HTTP`: empty |
| `env_names` | `STDIO`: at most `MCP_ENV_MAX` names, each 1 to 64 characters of `A-Z`, `0-9` and `_`, the first not a digit, no name two times. `HTTP`: empty |
| `url` | `HTTP`: at most `MCP_URL_MAX_BYTES`; the scheme `https`, or `http` with the host `127.0.0.1`, `[::1]` or `localhost`; no user and password part; no fragment. `STDIO`: empty |
| `auth` | `STDIO`: `NONE`. `HTTP`: `NONE`, `HEADER` or `OAUTH` |
| `header_name` | `HEADER`: 1 to 64 characters of the token set of HTTP, not one of `Host`, `Content-Type`, `Content-Length`, `Accept`, `Mcp-Session-Id`, `MCP-Protocol-Version` (no case). Else empty |
| `enabled` | Off: the engine stops the server and keeps its tools and secrets |

- A new `url` or a new `auth` removes the secrets `oauth` and `oauth-client`: a token is for one server. A name that leaves `env_names` removes its secret `env:<NAME>`. The other secrets stay.
- `upsert_mcp_server` answers at once with the state `CONNECTING` (or `OFF`), and the connection runs after the answer. A change of only `name` or `enabled` true to true does not connect again.

### 6.2 A stdio server

1. **The program.** `command[0]`, with the arguments after it, as process arguments, never a shell line. A first text with no `/` is looked up in the `PATH` of the environment below.
2. **The environment.** Only these variables of the engine: `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `LANG`, `TMPDIR`; then each name of `env_names` with its secret (7.2). Reason: the engine's own environment can hold anything of the host, and a server gets only what the owner gave it. A name with no secret: the server does not start, the state is `FAILED` with "A secret is missing: env:<NAME>.", and no retry until `set_mcp_secret`.
3. **The folder** is `<root>/state/mcp/<server_id>/`, made with mode 0700. The process is the leader of its own process group. stdin and stdout are pipes.
4. **stderr** goes to `<root>/state/mcp/<server_id>/stderr.log` (mode 0600), never to the log of the engine and never to the app. Before a line is written, each secret value of that server in it is replaced by `<secret>`. The file moves to `stderr.log.1` above `MCP_STDERR_LOG_BYTES`. Reason: a server can print its token.
5. **Lines.** One JSON-RPC message for each line, both ways. A line above `MCP_MESSAGE_MAX_BYTES` is dropped; the call it answers fails (6.5).
6. **One process for each server**, shared by every chat. The engine numbers its own requests; calls of several chats run side by side.
7. **Stop** (off, removed, a connection field changed, engine stop): the stop sequence of an agent (CONTRACTS-3.md 6.2: stdin closes, `AGENT_STOP_WAIT`, `SIGTERM` to the group, `AGENT_KILL_WAIT`, `SIGKILL`).

### 6.3 A Streamable HTTP server

1. **Each message** is one `POST` to `url` with `Content-Type: application/json`, `Accept: application/json, text/event-stream`, `MCP-Protocol-Version: <the version of initialize>` (not on `initialize` itself), `Mcp-Session-Id` when the server gave one, and the login header: `HEADER`: `<header_name>: <secret>`; `OAUTH`: `Authorization: Bearer <access token>`.
2. **The answer.** `200` with `application/json`: one JSON-RPC message. `200` with `text/event-stream`: events, read until the answer with the `id` of the request; an event is its `data:` lines joined with a line end; an event with an `event:` other than `message` is skipped; `id:` and `retry:` are not used (no resume in part 4). A request of the server inside the stream is answered with a `POST` (`ping`: `{}`; any other: -32601). `202` for a notification. A body above `MCP_MESSAGE_MAX_BYTES` fails the call.
3. **Session.** `Mcp-Session-Id` of the answer to `initialize` is kept in memory. `404` with a session: the engine runs `initialize` again one time and sends the call again. At a stop: `DELETE` with the session, at most `MCP_CONNECT_WAIT`, an error only logged.
4. **401.** `OAUTH`: one refresh (8.4) and the call again one time; a second `401`, or a refresh that fails, gives `NEEDS_LOGIN`. `HEADER` and `NONE`: `FAILED` with "The server refused the login.".
5. **Redirects are not followed**: a `3xx` is `FAILED` with "The server answered with a redirect.". Reason: a redirect would send the login header to another place.
6. **TLS.** `rustls` with the roots of the system (`rustls-native-certs`): the Keychain roots on macOS, the files of the system on Linux. No client certificate. HTTP/1.1 only.
7. **No `GET` stream** in part 4: the engine needs no message of the server outside an answer. `notifications/tools/list_changed` inside an answer is read (6.4 rule 5).
8. **Time.** A connect and TLS within `MCP_CONNECT_WAIT`; an answer within `MCP_CALL_MAX`.

### 6.4 The connection and its states

1. **Handshake**, both transports: `initialize` with `{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"pitwall","version":<build>}}`, its answer within `MCP_CONNECT_WAIT`, then `notifications/initialized`, then `tools/list` page by page (`cursor`) until no `nextCursor`, each page within `MCP_CONNECT_WAIT`, at most `MCP_SERVER_TOOLS_MAX` tools (the rest is dropped and logged). Then the rows of `mcp_tool` (4.2 rule 2), the state `READY`, and `tools_changed` when the list differs.
2. The engine offers no client capability: no roots, no sampling, no elicitation. A request of the server: `ping` gets `{}`, any other gets -32601.
3. **States.** `OFF` while `enabled` is false. `CONNECTING` during the handshake. `READY`. `NEEDS_LOGIN`: `OAUTH` with no token, or a refresh that failed. `FAILED`, with `error` (section 18).
4. **Retry.** From `FAILED` the engine connects again after `MCP_RETRY_FIRST`, then doubles the wait up to `MCP_RETRY_MAX`. `READY` sets the wait back. A stdio process that ends while `READY` is `FAILED` with "The server stopped.". No retry from `NEEDS_LOGIN`, or from a missing secret: `finish_mcp_login`, `set_mcp_secret` and `reconnect_mcp_server` connect at once.
5. `notifications/tools/list_changed`: the engine lists the tools again (rule 1, without `initialize`).
6. **Start of the engine.** It connects each enabled server after it listens, beside the rest: a slow server never holds the start.

### 6.5 A call of an outside tool

1. After the engine question (section 9): `tools/call` with `name` = the tool name **as the server gave it** and `arguments` as the agent gave them (an empty object when missing).
2. A server that is not `READY`: no call; the result is an error for the agent: "The server <name> is not connected now.".
3. No answer within `MCP_CALL_MAX`: the engine sends `notifications/cancelled` to the server, and the agent gets "The server <name> did not answer in <n> seconds.".
4. **The result** of the server is passed as it came (`content`, `isError`, `structuredContent`) when the reply fits in `HUB_RESULT_MAX_BYTES`. Else the engine keeps the text blocks of `content` in order until the budget, cuts the last one at a character border, drops the other blocks and `structuredContent`, and adds one text block `[Pitwall cut this result: <n> bytes left out]`. `isError` stays.
5. A JSON-RPC error of the server: `isError` true with the text "<server name> answered with error <code>: <message>", the message cut at `EVENT_TEXT_MAX_BYTES`.
6. The log of the engine holds the chat, the hub name, the time and the outcome of each call, never its arguments or its result (ARCHITECTURE.md section 19, device tool: "no file content or secret goes to the log of the host").

## 7. The protected store (card E409, lead)

### 7.1 Where

| Host | Where | Item |
|---|---|---|
| macOS | The login Keychain of the user who runs the engine: a generic password (`security-framework`, `passwords` API) | service `dev.pitwall.mcp`, account `<host_id>/<server_id>/<slot>`, label `Pitwall <server name> <slot>` |
| Linux | `<root>/state/secrets.json`, mode 0600 | `{"version":1,"secrets":{"<server_id>/<slot>":"<value>",…}}`, written to a new file beside it with mode 0600, synced, then renamed over the old one |

- `host_id` (CONTRACTS.md 8.3) keeps the stable and the test engine of one user apart: both use the same login Keychain.
- **The file on macOS too** when `state/settings.json` holds `"secrets": "file"`. Tests use it, so no test touches the owner's Keychain; the owner can use it on a host whose Keychain stays locked (section 23).
- A Keychain item made by `pitwalld` has the default access rule: the program that made it reads it with no question. Another program (an agent that runs `security find-generic-password`) gets a question of macOS, which no one answers on a host with no screen. On Linux the file is readable by every process of the user, agents included: there it is not a boundary (ARCHITECTURE.md section 11, last row of the table).
- Every call to the Keychain blocks: the engine makes it in `tokio::task::spawn_blocking` (AGENTS.md rule 9).

### 7.2 Slots

| Slot | For | Written by |
|---|---|---|
| `env:<NAME>` | `STDIO`, a name of `env_names` | `set_mcp_secret` |
| `header` | `HTTP` with `HEADER` | `set_mcp_secret` |
| `oauth` | `HTTP` with `OAUTH`: `{"access_token":…,"refresh_token":…,"expires_at_ms":…,"scope":…}` | The engine (8.3, 8.4). `set_mcp_secret` takes it only with an empty value: the owner logs out |
| `oauth-client` | `HTTP` with `OAUTH`: `{"client_id":…,"client_secret":…}` from the registration (8.1) | The engine only. `set_mcp_secret` refuses it |

A value is at most `SECRET_MAX_BYTES`, UTF-8, with no NUL. An empty value removes the slot. `set_mcp_secret` of a slot of a running server connects it again (the new value counts at once).

### 7.3 The API

`engine/work/src/secrets.rs`:

```rust
/// A secret value. Its Debug prints `Secret(<n> bytes)`. No Display, no Serialize.
pub struct Secret(String);
impl Secret {
    pub fn new(value: String) -> Secret;
    /// The only way to the value. Called only where the value is used:
    /// the environment of a stdio server, the header of a request, the
    /// body of a token request.
    pub fn expose(&self) -> &str;
}

pub enum SecretBackend { Keychain, File }

pub struct SecretStore { _private: () }
impl SecretStore {
    /// Keychain: reads the accounts (never the values) of every item of
    /// `dev.pitwall.mcp` that start with `<host_id>/`, to know which slots
    /// hold a value. File: reads the file; a file that does not parse is
    /// `SecretError::Corrupt` (the engine logs it and starts with no secret).
    pub async fn open(paths: &Paths, host_id: &str, backend: SecretBackend) -> Result<SecretStore, SecretError>;
    pub async fn put(&self, server_id: &str, slot: &str, value: &Secret) -> Result<(), SecretError>;
    pub async fn get(&self, server_id: &str, slot: &str) -> Result<Option<Secret>, SecretError>;
    pub async fn remove(&self, server_id: &str, slot: &str) -> Result<(), SecretError>;
    /// Every slot of the server.
    pub async fn remove_server(&self, server_id: &str) -> Result<(), SecretError>;
    /// The slots of the server that hold a value, from memory: `McpServer.secrets_set`.
    pub fn slots(&self, server_id: &str) -> Vec<String>;
}

#[derive(Debug, thiserror::Error)]
pub enum SecretError {
    #[error("the keychain answered {code}")] Keychain { code: i32 },
    #[error("the secrets file: {0}")] Io(#[from] std::io::Error),
    #[error("the secrets file does not parse")] Corrupt,
}
```

No error, no log line and no `Debug` holds a value.

### 7.4 Never back

1. No command reads a secret. No field of the schema that the host sends holds one (`McpServer.secrets_set` names slots).
2. A secret is never in the store, a journal, a note, an event, the log of the engine, `stderr.log` (6.2 rule 4), a command line (the environment of a stdio server, never its arguments), a card or a test fixture.
3. A value goes to exactly three places: the environment of its stdio server, the header of a request to its URL, the body of a token request to the token endpoint of its login.
4. **The test that proves it** (`e409_secret_never_leaves`, card E409): an engine with `"secrets": "file"`, a stdio test server (`engine/work/tests/support/mcp_echo.py`, a fixture of the card with no secret in it) and an HTTP test server on a port of 47000 to 47999. The test sets a random marker as `env:TOKEN` and as `header`, connects both servers, calls one tool of each through the hub (the servers answer `ok` when they got the marker, and the stdio one also prints the marker to its stderr), runs `list_chat_tools`, subscribes to `host` and to the `session:` stream, and stops the engine. Then it reads every byte that the client got, every file under the root but `state/secrets.json` (the store with its WAL, the journals, the logs, `stderr.log`), and the arguments of the server process: the marker is in none of them, and both tools said `ok`.
5. `e409_secret_debug_hides`: `format!("{:?}", Secret::new(..))` and the `Debug` of each `SecretError` do not hold the value.

## 8. The OAuth login (card E408, lead)

The browser step runs on the Mac in front of the owner. The engine on the host makes the URL and keeps the PKCE verifier. Rules from the MCP authorization spec of 2025-06-18, RFC 9728, RFC 8414, RFC 7591, RFC 7636 and RFC 8707 (read from memory, not checked against the texts here).

### 8.1 Discovery and registration (in `begin_mcp_login`)

Each HTTP request of this section: within `MCP_CONNECT_WAIT`, a body of at most `OAUTH_BODY_MAX_BYTES`, no redirect followed, an `https` URL (or `http` on loopback, 6.1). A failure is `TOOL_FAILED` with the fixed text of section 18 for that step; the cause goes to the log of the engine.

1. **The resource.** A `POST` of `initialize` to `url` with no token. A `401` whose `WWW-Authenticate` has `resource_metadata="<url>"` names the metadata. Else the engine tries `<origin>/.well-known/oauth-protected-resource<path of url>`, then `<origin>/.well-known/oauth-protected-resource`.
2. **The resource metadata.** Its `resource` must be the server URL (scheme and host in lower case, no fragment, no trailing `/` compared): else "The login data of the server does not match its URL.". `authorization_servers[0]` is the issuer. `scopes_supported`, when present, is the scope of the login.
3. **No resource metadata** (an older server): the issuer is the origin of `url`.
4. **The issuer's metadata.** For an issuer with a path `/p`: `<origin>/.well-known/oauth-authorization-server/p`, then `<origin>/.well-known/openid-configuration/p`, then `<issuer>/.well-known/openid-configuration`. With no path: `<origin>/.well-known/oauth-authorization-server`, then `<origin>/.well-known/openid-configuration`. The first answer `200` counts. It must have `authorization_endpoint` and `token_endpoint` (https), and `code_challenge_methods_supported` must hold `S256`.
5. **Registration**, when the secret `oauth-client` is missing, or `mcp_server.oauth_issuer` or `oauth_redirect_uri` is not this issuer and `http://127.0.0.1:<redirect_port>/callback`: a `POST` of `{"client_name":"Pitwall","redirect_uris":["http://127.0.0.1:<redirect_port>/callback"],"grant_types":["authorization_code","refresh_token"],"response_types":["code"],"token_endpoint_auth_method":"none"}` to `registration_endpoint`. The answer (`201` or `200`) gives `client_id` and maybe `client_secret`: both go into `oauth-client`, the issuer and the redirect URI into the two columns. No `registration_endpoint`: "This server needs a client ID that Pitwall cannot register.".

### 8.2 The flow

1. The verifier: 32 random bytes in base64url with no padding (43 characters). The challenge: base64url of its SHA-256. `state`: 32 random bytes as 64 hex characters. `flow_id`: a UUID v4.
2. The flow is kept in memory only, until `expires_ms` = now + `OAUTH_LOGIN_WAIT`. A new flow of a server replaces its older one. At most `OAUTH_FLOWS_MAX` flows: one more replaces the oldest. A restart of the engine forgets every flow.
3. `authorize_url` = `authorization_endpoint` with these query members, each percent-encoded: `response_type=code`, `client_id`, `redirect_uri`, `code_challenge`, `code_challenge_method=S256`, `state`, `resource` (the server URL), and `scope` (the scopes of 8.1 rule 2 joined with a space) when there are some.

### 8.3 The finish

1. The flow must exist, be of this server and not be expired: else `NOT_FOUND`. `state` must be the one of the flow (compared in constant time): else `INVALID_ARGUMENT`, and the flow stays.
2. `error` not empty: the flow ends; `TOOL_FAILED` with "The login page refused the login." The text of `error` goes to the log only.
3. The token request: a `POST` of a form to `token_endpoint`: `grant_type=authorization_code`, `code`, `redirect_uri`, `client_id`, `code_verifier`, `resource`, and `client_secret` when the registration gave one. The answer must have `access_token` and `token_type` `Bearer` (no case). `expires_at_ms` = now + `expires_in` seconds (no `expires_in`: 0, never refreshed early). The flow ends, whatever the answer.
4. The token goes into `oauth`; the server connects (state `CONNECTING`); the result is the server.

### 8.4 Refresh

1. Before a message to the server, when `expires_at_ms` is not 0 and is less than `OAUTH_REFRESH_EARLY` away, and after a `401` (6.3 rule 4).
2. A `POST` of `grant_type=refresh_token`, `refresh_token`, `client_id`, `resource` (and `client_secret`). A new `refresh_token` in the answer replaces the old one.
3. One refresh at a time for a server: the other calls wait for it.
4. An answer `400` or `401`, or no refresh token: `oauth` is removed, the state is `NEEDS_LOGIN`. A network fault: `FAILED` (6.4 retry), and the token stays.

### 8.5 The catcher (card A404)

1. The app binds a TCP listener on `127.0.0.1` with a port that the system chooses, then sends `begin_mcp_login` with that port.
2. It reads `state` from the query of `authorize_url`, checks that the URL is `https` (or `http` on loopback), and opens it in the default browser. Any other scheme: no open, and the sheet shows "The server gave a login page that Pitwall does not open.".
3. It answers each request: `GET /callback` with the `state` of the flow: a short page "You can close this tab and go back to Pitwall.", then it closes the listener and sends `finish_mcp_login` with `code`, `state` and `error` of the query. Another `state`: `400` and it keeps waiting. Another path or method: `404`. A request above `OAUTH_CATCHER_REQUEST_MAX_BYTES`: the connection is closed.
4. It closes by itself after `OAUTH_LOGIN_WAIT`. One catcher at a time.
5. This is a loopback TCP port of the **app**, open only during one login. The rule "no loopback TCP port" (CONTRACTS.md 11.3) is a rule of the engine, and stays.

## 9. The engine asks before an outside tool and `run_agent` (card E411, lead)

1. **When.** A call of an outside tool or of `run_agent` whose state for the chat is `ON` (10.2). Not for `ALWAYS`, not for `workspace_info`, not for `device_run` (the device asks, section 14).
2. **The question.** The engine writes the note `hub_approval` into the journal of the chat: `request_id` (`hub-<UUID v4>`), `tool_name` (`mcp__pitwall__<hub name>`), `title` (`<server name>: <tool name as the server gave it>`, or `Run another agent`), `description` (the tool's description), `input` (the arguments), `server` (the server name, or `pitwall` for `run_agent`). The decoder makes `approval_requested` from it with `options` `ALLOW_ONCE`, `ALLOW_ALWAYS`, `DENY`, the field `server` set, `item_id` empty, the sizes of CONTRACTS-3.md 5.6, and the state `REQUIRES_ACTION` while it waits.
3. **The answer**, `answer_approval` with that `request_id`: the engine writes the note `approval` (the outcome, by `USER`), then goes on. No line goes to the agent: the answer is the result of the hub call.
   - `ALLOW_ONCE`: the call runs.
   - `ALLOW_ALWAYS`: the engine writes the row `tool_state` (the organization of the chat, workspace `''`, `hub:<hub name>`, `always`), sends `tools_changed`, and the call runs. The panel shows it and can set it back.
   - `DENY`: the result `isError` true, text "The owner denied this tool call." and, when `message` is not empty, a line end and the message.
   - `DENY_AND_STOP` (part 5): as `DENY`, and the turn is interrupted.
   - `ALLOW_SESSION`: `INVALID_ARGUMENT`, as before.
4. **No answer** in `HUB_APPROVAL_WAIT`: the note `approval` with `EXPIRED` by `TIME_LIMIT`; the result `isError` true, "Nobody answered in <n> minutes. The tool did not run.".
5. **Cancel** (5.3): the note `approval` with `CANCELLED` by `AGENT`. The end of the process: `EXPIRED` by `PROCESS_END`, as for every pending approval (CONTRACTS-3.md section 8 rules 5 and 6).
6. Several calls at once each get their card.
7. **No second question.** Claude: `--allowedTools mcp__pitwall` (5.4). Codex: `readOnlyHint` true on every hub tool (5.2). OpenCode asks for no MCP tool (CONTRACTS-5.md section 14).
8. CONTRACTS-3.md section 8 rule 7 holds: the engine never answers by itself. `ALWAYS` is an answer of the owner that the engine keeps.
9. The two new note kinds, `hub_approval` and `nested_run` (section 13), make events, so the Claude `DECODER_VERSION` grows by 1 (section 22).

## 10. The tool profile

### 10.1 Keys

| Key | For | Example |
|---|---|---|
| `builtin:<family>:<name>` | A built-in tool, and for Claude an agent MCP tool, by the name that the agent gives | `builtin:claude:WebSearch`, `builtin:claude:mcp__github__create_issue`, `builtin:opencode:websearch` |
| `hub:<hub name>` | A hub tool | `hub:run_agent`, `hub:notion__search` |
| `server:<server name>` | Every tool of an outside server at once | `server:notion` |

A key is at most `TOOL_KEY_MAX_BYTES`. A key of a tool that does not exist (yet) is allowed: the owner can turn off a tool before an agent reported it.

### 10.2 What holds for a chat

For the chat of workspace W of organization O:

1. `state(key)` is the row `(O, W, key)`, else the row `(O, '', key)`, else `ON`. `scope` is `WORKSPACE`, `ORGANIZATION` or `DEFAULT`.
2. An outside tool: when `state(server:<name>)` is `OFF`, the tool is `OFF` with the scope of that row. Else `state(hub:<hub name>)`.
3. `ALWAYS` is allowed only for the key of an outside tool and for `hub:run_agent` (the tools that ask). `server:` keys take `ON` and `OFF` only. `OFF` is refused for a locked key.
4. **Locked:** `hub:workspace_info` (the agent must know where it works; it changes nothing) and `builtin:codex:apply_patch` (no flag of Codex turns it off).

### 10.3 The built-in tools of each family

| Family | The list | Source |
|---|---|---|
| `claude` | `SessionStarted.tools` of the last `session_started` of this chat (the `tools` of the `system` `init` frame), without the names that start with `mcp__pitwall__`. A chat that never started: the row `agent_tools` of `claude`. Then the names of `OFF` rows of `builtin:claude:` keys that are not in the list are added at the end, because a tool that `--disallowedTools` removed may no longer be reported, and the owner must be able to turn it on again | The D1 fixtures (`tests/fixtures/claude-stream/text.frames.jsonl`, `claude` 2.1.322) report 29 tools, among them `Bash`, `Edit`, `Read`, `Write`, `WebSearch`, `Task`; `mcp_servers` is empty there, so no agent MCP tool is in a fixture |
| `codex` | `shell`, `apply_patch`, `web_search`, `view_image`, `image_generation` | `codex features list` of `codex-cli` 0.153.4 in this sandbox (the features `shell_tool`, `view_image`, `image_generation` are stable and on); `web_search` is the config key of Codex (not checked here). The adapter of part 5 reports no tools (CONTRACTS-5.md 6.2), so the list is fixed here |
| `opencode` | `bash`, `read`, `edit`, `glob`, `grep`, `webfetch`, `task`, `todowrite`, `websearch`, `lsp`, `skill` | `opencode agent create --help` of `opencode` 1.18.28 in this sandbox. The ACP adapter reports no tools (CONTRACTS-5.md 8.3) |
| none (plain ACP) | No list. `builtin_known` false | |

`agent_tools` of `claude` is written when a `session_started` of a Claude chat brings a list that differs from the row (4.2 rule 4). The name of a Claude tool `mcp__<server>__<tool>` that is not `pitwall` is an agent MCP tool of `<server>`.

### 10.4 The list of a chat (`list_chat_tools`, card E403)

The pure function `tools::chat_tools(input: &ChatToolsInput) -> ChatTools` makes `ChatTools`. The engine fills the input from memory (4.2 rule 8): the family, the built-in list of 10.3, the rows of `tool_state` of O and W, the servers with their state and `mcp_tool` rows, the devices, and whether the chat is nested.

1. **Order:** built-in tools in the order of the list; agent MCP tools by server, then name; the engine tools `workspace_info`, `run_agent`, `device_run`; outside tools by server name, then their place in the server's list.
2. **A row** (`ToolEntry`): `key`; `name` as the agent calls it (`WebSearch`; `mcp__pitwall__notion__search` for Claude and Codex, `pitwall_notion__search` for OpenCode); `origin`; `server`; `description` cut at `TOOL_DESCRIPTION_SHOW_BYTES`; `state` and `scope` of 10.2; `locked`; `asks` (an outside tool or `run_agent` in state `ON`); `offered` and `why`; `next_prompt` (true for built-in and agent MCP rows).
3. **Not offered** (`offered` false, `why` of section 18): a server that is not `READY`; the name, schema and count rules of 5.1 and 5.2; `run_agent` in a nested chat. `device_run` with no device is not in the list at all.
4. Rows from the end are left out when the encoded `ChatTools` would pass `CHAT_TOOLS_MAX_BYTES`; then `cut` is true.

### 10.5 How each family gets it

| Family | Built-in tools that are `OFF` | Hub tools that are `OFF` |
|---|---|---|
| `claude` | `--disallowedTools <names joined with ",">`, after `--allowedTools` (left out with none). Checked: the flag is in `claude --help` | Left out of `tools/list`; a call is refused (5.3) |
| `codex` | `shell`: `-c features.shell_tool=false`; `web_search`: `-c web_search="disabled"`; `view_image`: `-c features.view_image=false`; `image_generation`: `-c features.image_generation=false`. Not checked by a turn (section 23) | The same |
| `opencode` | In `OPENCODE_CONFIG_CONTENT` (CONTRACTS-5.md 7.1): `"<tool>":"deny"` in the top-level `permission` and in the `permission` of each agent entry, after `bash` and `edit` (so an `OFF` `bash` is `deny`, not `ask`). Not checked by a turn | The same |

### 10.6 When a change counts

1. **A call of a hub tool:** at once. The hub reads the state at each call (5.3).
2. **Everything else** (built-in tools, agent MCP tools, the hub list that the agent holds, sub-agents): from the next start of the agent process. The session manager keeps, for each live process, a digest of what 10.5 and 12.3 to 12.4 put on its command line and in its environment. After `tools_changed`, `subagent_upserted` or `subagent_removed`, each live process of that organization (or workspace) whose digest changed is stopped: an `IDLE` one at once, one in a turn at the end of that turn and before the next prompt of the queue (reason `stopped`, as `update_chat` with an empty model in CONTRACTS-3.md 11.1). The next prompt starts it again with `--resume` (or the native session of part 5). The engine writes one note `notice` with the level `info`: "The tools changed. They count from the next prompt.".

## 11. The app (cards A401 to A408)

1. **The tools panel** is a drawer of design 15, `DrawerKind.tools` with the title "Tools", beside Files, Changes, Checks and Terminal. Its head: "Tools" and the name of the agent of the chat. Groups: "Built-in" (with a sub-head for each agent MCP server), "Pitwall", then one group for each outside server with its state dot (`ok` for `READY`, `warn` for `CONNECTING` and `NEEDS_LOGIN`, `del` for `FAILED`, `faint` for `OFF`) and a switch for the whole server. A row: the name in `body`, the description on one line in `soft`, a switch; a lock mark for `locked`; for a row that asks, a small menu "Ask each time" / "Always"; a row with `offered` false in `mute` with its `why`. After a change of a row with `next_prompt`, the row says "Counts from the next prompt.". The colors and sizes come from `Theme` (design 15, `design/reference/SHEET.md`).
2. **Scope.** A switch in the panel writes the workspace of the chat. A row whose `scope` is `WORKSPACE` has the menu item "Use the setting of the organization" (`INHERIT`). The organization settings sheet (`OrganizationSettingsSheet`) gets a "Tools" tab with the same rows for the organization scope; it lists the keys of the last chat that the app read for that organization, plus the hub tools.
3. **When the app reads the list:** when the drawer opens; on `tools_changed` for the organization or workspace of the chat; on `mcp_server_upserted` and `mcp_server_removed`; on a `session_started` of the chat.
4. **The MCP servers sheet**, from the host menu: the list with state dots; "Add", "Edit", "Remove" (with a confirmation), "Reconnect", "Log in" (OAuth, 8.5), and the `error` text. The edit sheet: name; transport; for stdio the command line (split into arguments by `CommandLine.split`: spaces, double and single quotes, backslash; never run by a shell) and the environment names, each with a secure field; for HTTP the URL, the login kind, the header name and a secure field. **A secure field is write-only:** after a save it shows "Set" (from `secrets_set`) and a "Replace" button, never a value. The app sends a value only in `set_mcp_secret`, never keeps it after the command, and never logs it.
5. **The approval card** of an engine question shows the server name before the title, and the three buttons "Allow once", "Always", "Deny" (`ALLOW_ALWAYS` is in `options`).
6. **A nested run** (`nested_run`) is a row in the calling chat: "<agent name> · <model> — <title>"; a click opens the nested chat. A nested chat shows "Started by <title of the parent>" in its head, with a link back. The chat list shows a nested chat under its parent, indented.
7. **The sub-agents editor**, a tab of the organization settings: a list by family; fields name, family (Claude, OpenCode; Codex shown off with "Codex: not supported yet"), description, prompt, model (free text; for Claude the hints `haiku`, `sonnet`, `opus`), tools (names, one per line; empty: all).
8. **The device tool**, on the device: section 14.

## 12. Sub-agents

### 12.1 The definition

| Field | Rule (else `INVALID_ARGUMENT`) |
|---|---|
| `subagent_id` | A UUID v4 in lower case, made by the client |
| `name` | 1 to `SUBAGENT_NAME_MAX` characters of `a-z`, `0-9` and `-`, the first a letter. Not a built-in agent of Claude: `claude`, `explore`, `general-purpose`, `plan`, `statusline-setup`, `web-fetch` (the `agents` of the D1 init frame, in lower case) |
| `family` | `claude` or `opencode`. `codex` is refused (12.5) |
| `description` | 1 to `SUBAGENT_DESCRIPTION_MAX_BYTES`, no control character but the line end |
| `prompt` | 1 to `SUBAGENT_PROMPT_MAX_BYTES` |
| `model` | Empty, or 1 to `SUBAGENT_MODEL_MAX_BYTES` with no space and no control character. `opencode`: `<provider>/<model>` (one `/` or more) |
| `tools` | At most `SUBAGENT_TOOLS_MAX` names. `opencode`: each a name of 10.3. `claude`: each of `A-Z`, `a-z`, `0-9`, `_` (the list of Claude is not fixed) |

At most `SUBAGENTS_MAX` for one organization and one family.

### 12.2 In the `host` stream

`HostSnapshot.subagents` and `subagent_upserted` carry each one with an empty `prompt`: a prompt can be long, and the snapshot must stay small. `read_subagent` gives the prompt; the editor reads it when the owner opens one.

### 12.3 Claude

The command line of a Claude chat gets `--agents <json>`, one line, with the sub-agents of family `claude` of the chat's organization:

```
{"<name>":{"description":<description>,"prompt":<prompt>,"model":<model>,"tools":[<tools>]},…}
```

`model` is left out when empty (the agent's default), `tools` when empty (all). Built with `serde_json`. Left out with no sub-agent. Checked: `claude --help` (version 2.1.6 in this sandbox) shows `--agents <json>` with the example `{"reviewer": {"description": "Reviews code", "prompt": "You are a code reviewer"}}`. The keys `model` and `tools` are those of Claude Code's sub-agent files (its docs, from memory; not checked by a run). When the JSON is above `SUBAGENTS_ARG_MAX_BYTES`, the flag is left out, and the note `notice` with the level `warning` says "The sub-agents are too large for one command line. They are off in this chat."

**The proof that a sub-agent runs on its model:** its turn has a row of `usage_turn` (CONTRACTS-3.md section 9) whose `model` is the sub-agent's model (for an alias: a model whose name holds the alias), beside the row of the chat's model. Claude's `result` frame lists each model that the turn used (`modelUsage`).

### 12.4 OpenCode (needs part 5)

The variable `OPENCODE_CONFIG_CONTENT` of CONTRACTS-5.md 7.1 gets one entry in `agent` for each sub-agent of family `opencode`:

```
"<name>":{"mode":"subagent","description":…,"prompt":…,"model":…,"permission":{"bash":"ask","edit":"ask",…}}
```

`model` is left out when empty. `permission` holds the two `ask` rules of part 5, then `"<tool>":"deny"` for each built-in tool of 10.3 that is not in `tools` (when `tools` is not empty) and for each `OFF` tool of 10.5. A name that is also an agent of the owner's config: ours wins in a Pitwall chat (the variable is the last layer, CONTRACTS-5.md 7.1). The wildcard check of 7.1 runs for these entries too. Checked: `opencode agent create --help` has `--mode subagent`, `--model <provider/model>` and the permission names; the config keys `mode`, `description`, `prompt`, `model` are OpenCode's docs (from memory; not checked by a run). This changes a part 5 file (section 22).

### 12.5 Codex: not supported in part 4

Part 5 starts Codex with `-c features.multi_agent=false` (CONTRACTS-5.md 5.1), so a Codex chat has no sub-agent. Codex has the stable feature `multi_agent` (`codex features list`, 0.153.4), but how to give each sub-agent its model is not found (ARCHITECTURE.md section 19). The editor shows Codex as not supported; `run_agent` is the way to another model from a Codex chat.

### 12.6 When

A change counts from the next start of each process (10.6).

## 13. `run_agent` (card E414, lead)

### 13.1 The tool

```
{"name":"run_agent",
 "description":"Run another coding agent of Pitwall in this workspace on one task, and get its last answer. It works in the same files. Agents: <id> (<name>), …",
 "inputSchema":{"type":"object","properties":{
   "agent":{"type":"string","description":"The ID of an agent, for example \"opencode\"."},
   "model":{"type":"string","description":"A model of that agent. Leave it out for its default."},
   "task":{"type":"string","description":"What the agent must do."}},
  "required":["agent","task"]}}
```

The list in the description is the registry of the host (CONTRACTS-5.md section 3; before part 5 only `claude`).

### 13.2 The run

1. The engine question of section 9, unless `hub:run_agent` is `ALWAYS`.
2. **One level.** A nested chat is not offered `run_agent`; a call from one gets "A nested chat cannot start another agent.". Reason: no loop of agents that start agents.
3. `agent` must be an entry of the registry, else "No agent <agent>. Agents: <ids>.". `task`: 1 to `PROMPT_TEXT_MAX_BYTES`. `model`: any text; a model that the agent does not know fails the start of the nested chat (rule 9).
4. **One nested run at a time for a workspace** (one worktree). A second call while one runs gets at once "Another agent runs in this workspace now. Try again when it ends.". No queue. The lock is in memory, taken before step 5 and given back at the end of the run.
5. The engine makes the nested chat as `create_chat` does, in the workspace of the calling chat: that `agent`, that `model`, the default account of the organization for that agent, `parent_chat_id` = the calling chat, and the title = the first line of `task`, cut at `CHAT_TITLE_MAX`. `CHATS_MAX` counts: a full workspace gets "This workspace has too many chats.".
6. It writes the note `nested_run` (`chat_id`, `agent`, `model`, `title`) into the journal of the calling chat; the decoder makes the event `nested_run`. Then it sends the prompt (one text block: `task`) to the nested chat, as `send_prompt`.
7. It waits for the end of the first turn of the nested chat, at most `RUN_AGENT_MAX`. The questions of the nested agent are cards of the nested chat; the app notifies them as for any chat.
8. **Stop.** The call is cancelled (5.3), or `RUN_AGENT_MAX` passes: the engine interrupts the nested chat (`interrupt_chat` with `cancel_queued`). For the time limit the result is "The agent did not end in <n> minutes. It was stopped. Its chat stays.".
9. **The result.** A turn `COMPLETED`: the text of its last assistant text item, cut at `RUN_AGENT_RESULT_MAX_BYTES` with the line `[cut by Pitwall]`, then a line end and `(chat: <title>)`; `isError` false. Any other end (a failed start, `FAILED`, `INTERRUPTED`): `isError` true, "The agent's turn ended: <status>. <the error or notice text>".
10. The nested chat stays, as a chat of the owner: he can read it, answer in it and go on. Its usage rows are its own.
11. **Tests before part 5** use the stand-in of `claude` that replays fixtures (`tests/claude-stream/replay_agent.py`, through `claude_path`): the nested chat is a second Claude chat.

## 14. The device tool (cards E415 lead, E416, A406 lead)

### 14.1 The path

```
agent on the host ──hub──▶ host engine ──`device` stream──▶ app of the device ──card──▶ owner
                                                                  │ Run
                     ◀── answer_device_run ◀── app ◀── run_device_command ◀── Local engine of the device
```

The host never reaches the Local engine of the device: the app holds both connections and decides.

### 14.2 Pairing

1. In the app of the device, the menu of a host has the switch "Let agents on <host> run commands on this Mac". Off by default.
2. On: the app sends `register_device { name }` on its connection to that host (the name of the Mac, which the owner can change in the same menu), then subscribes to `device`. The app keeps the switch for each host and registers again at each connection (safe to repeat: it updates the name).
3. `name`: 1 to `DEVICE_NAME_MAX` characters, no control character, unique on the host with no case (`ALREADY_EXISTS`). At most `DEVICES_MAX` devices on a host (`LIMIT_EXCEEDED`). The device is the `device_id` of the connection (CONTRACTS.md 11.2): one Mac with two hosts is two registrations, and each host knows it by its own name.
4. Off: `unregister_device`. The host removes the row and ends every request of that device that waits ("<name> turned the device tool off."). A revoked token (`pitwall token revoke`) removes the row too.
5. `connected` is true while the device holds a `device` subscription.

### 14.3 On the host: a call of `device_run`

```
{"name":"device_run",
 "description":"Run one shell command on another Mac of the owner. The owner approves it on that Mac. Devices: <name> (connected | not connected), …",
 "inputSchema":{"type":"object","properties":{
   "device":{"type":"string"},
   "command":{"type":"string","description":"Run by the login shell of that Mac."},
   "cwd":{"type":"string","description":"A folder of that Mac. Leave it out for the home folder."},
   "timeout":{"type":"integer","minimum":1,"maximum":<DEVICE_RUN_MAX_TIMEOUT>,"description":"Seconds. Default <DEVICE_RUN_DEFAULT_TIMEOUT>."}},
  "required":["device","command"]}}
```

1. Arguments outside the schema or the rules of 14.5 (2 to 4): `isError` with the rule that failed.
2. A name that no device has (no case): "No device named <device>. Devices: <names>.". A device that is not connected: at once, "<name> is not connected now. It must be awake, with Pitwall open.".
3. At most `DEVICE_PENDING_MAX` requests of a device wait: one more gets "<name> has too many commands that wait.".
4. The request gets a `request_id`, the chat title, the workspace name, the name of the agent entry, and `expires_ms` = now + `DEVICE_APPROVAL_WAIT` + `timeout` + `DEVICE_REPLY_MARGIN`. It goes as `device_event` to the subscription of the device. It is kept in memory only.
5. The host waits until `expires_ms`. A device that loses its connection gets the request again in `DeviceReset` when it comes back in time. At `expires_ms`: the event `cancelled`, and the agent gets "<name> did not answer.".
6. `answer_device_run`: only for a request of the device of that connection that waits. Any other `request_id`: `done`, and nothing changes (the first answer counts).
7. **The chat** shows the call as the agent's own tool item, with the command in its input. The engine writes no question in the chat: the question is on the device.
8. The log of the host holds the device, the chat, the decision, the exit code and the time; of the command only its length (the command can hold a secret, and the output can hold files).

### 14.4 On the device: the card (card A406)

1. The app takes requests only on a connection to a host whose switch is on.
2. It checks the rules 2 to 4 of 14.5 first; a request that breaks one is answered `FAILED` with the rule, and no card shows.
3. **The allow list** (14.6) holds this host, this exact command and this exact `cwd`: no card, the decision `ALLOWED_BY_LIST`, and the command runs.
4. **Else the card**, a panel above the other windows of this Mac, also when the app is not in front, and a notification: the host with its color and short name (ARCHITECTURE.md section 20), the chat title, the workspace, the agent, the **whole command** in a monospace font (scrolled, never cut; each control character shown as an escape such as `\x1b`), the folder, the time limit. Three buttons: "Run once", "Always for this exact command", "Deny". Host data is text: the app never parses or runs it before "Run".
5. No answer in `DEVICE_APPROVAL_WAIT` from the time the card showed (the clock of the device): `NO_ANSWER`, and the card goes. The event `cancelled`: the card goes with no answer.
6. Run: `run_device_command` on its own Local engine, then `answer_device_run` with the decision and the result. A Local engine that fails: `FAILED` with "The Local engine could not run it.".
7. Several requests: one card each, in the order they came.

### 14.5 On the device: `run_device_command` (card E416)

1. Only an engine of the role `local`, only on its local socket, never from the device `cli` (`FAILED_PRECONDITION`). Reason: only the app shows the card.
2. `command`: 1 to `DEVICE_COMMAND_MAX_BYTES`, no NUL.
3. `cwd`: at most `DEVICE_CWD_MAX_BYTES`; empty is the home folder; a leading `~` is the home folder; then it must be absolute and an existing folder.
4. `timeout_s`: 1 to `DEVICE_RUN_MAX_TIMEOUT`.
5. **The process:** the login shell of the user (from the user database, as a terminal: CONTRACTS.md 8.2), with the arguments `-l`, `-c`, `<command>`. The environment of the Local engine with `TERM=dumb`. stdin is `/dev/null`. stdout and stderr are one pipe, so the output keeps its order. The process is the leader of its own process group.
6. **Output:** the first `DEVICE_OUTPUT_MAX_BYTES` bytes are kept, the rest is read and dropped (`output_cut`). The text is UTF-8 with bad bytes replaced.
7. **Time:** at `timeout_s`, `SIGTERM` to the group, `STOP_STEP_WAIT`, then `SIGKILL`; `timed_out` is true. After the process ended, the pipe is read for at most `TOOL_DRAIN` more (a child in the background can hold it).
8. **The result:** `exit_code`, or `signal` (its name), `output`, `output_cut`, `timed_out`, `duration_ms`.
9. The log of the Local engine holds the length of the command, the exit and the time, never the command or the output.

### 14.6 The allow list (card A406)

`~/Library/Application Support/Pitwall/device-allow.json`, mode 0600: `{"version":1,"entries":[{"host_id":…,"command":…,"cwd":…,"added_ms":…}]}`. Only "Always" on a card of that Mac adds an entry. The compare is exact, byte for byte, with no trim. **The host never sees it and no command of a host changes it.** The device settings show the entries of each host with "Remove". At most `DEVICE_ALLOW_MAX` entries for a host: then "Always" is off on the card, with "The list is full.".

### 14.7 What the agent gets

| Decision | Result |
|---|---|
| `RUN_ONCE`, `ALWAYS`, `ALLOWED_BY_LIST` | `isError` false. The first line: `exit code <n>`, or `stopped by <signal>`, or `stopped after the time limit of <n> seconds`. Then the output. Then `[output cut at <n> bytes]` when it was cut |
| `DENY` | `isError` true: "The owner denied this command on <name>." |
| `NO_ANSWER` | `isError` true: "Nobody answered on <name> in <n> minutes. The command did not run." |
| `FAILED` | `isError` true: "<name> could not run the command: <error>" |

## 15. Security

| Who | Can | Cannot |
|---|---|---|
| An agent on the host | Call the hub tools of its chat that are on. Read what a tool returns | Read a secret through Pitwall (no command or tool returns one). Run an outside tool or `run_agent` with no card, unless the owner chose "Always". Run a command on a device with no card on that device, unless the owner allowed that exact command there. Start an agent from a nested chat. On Linux it can read `secrets.json` as the same user: not a boundary (7.1) |
| An outside server | See the arguments of its own tools, its own secret (environment or header), and the token of its own login | See another server's secret or calls, a path of a chat, the journals. Its descriptions and results reach the agent as text: a prompt injection is possible, and the card shows the full input before each call that is not "Always" |
| An OAuth login server | Get the redirect of its own flow on `127.0.0.1` of the Mac in front of the owner | Make the app open a page that is not `https` (8.5 rule 2). Finish a flow with another `state` |
| The host (an engine, or a person or program on it) | Ask a device to run a command | Add to the allow list of a device. Run a command with no card when the list does not hold it exactly. Reach the Local engine of the device. Read a file of the device without a command that the owner approved |
| A device | Answer the requests of its own `device` stream. Turn its own registration on and off | Answer a request of another device. Register on the local socket of the host |
| Another device of the owner on the tailnet | What the token checks of CONTRACTS.md 11 allow | Answer a device request in the name of the device that got it |

- The output of a device command goes to the agent, so to the model vendor: the card says "The output goes to the agent." under the command.
- `McpServer.url`, `command` and `env_names` are data of the owner: never in the log of the engine (it names a server by its `name`).
- The catcher (8.5) is the only listener of part 4 that is not the engine's, on `127.0.0.1` only, for at most `OAUTH_LOGIN_WAIT`.
- A secret goes into `tracing` never: `Secret` has no `Display`, and its `Debug` hides the value.

## 16. Limits

The Rust names go into `engine/core/src/limits.rs`, the Swift names into `Limits.swift` (section 22). All come from the lead through this contract (L), except where the last column says more. "Client only" is a Swift name only; "engine only" a Rust name only.

| Name | Value | What | Why |
|---|---|---|---|
| `HUB_NAME_MAX` | 50 characters | A hub name | 64 for a tool name at the model APIs, less `mcp__pitwall__` (5.1) |
| `HUB_TOOLS_MAX` | 100 | Hub tools in one `tools/list` | The OpenAI API took at most 128 tools (not checked); the agent adds its own |
| `HUB_DESCRIPTION_MAX_BYTES` | 2,048 | The description of a hub tool for the agent | Each description costs context in every turn |
| `HUB_RESULT_MAX_BYTES` | 196,608 | The result of an outside tool in a reply | Below `HUB_MESSAGE_MAX_BYTES` (262,144), with room for JSON escapes |
| `HUB_CALLS_MAX` | 8 | Calls of one `pitwall mcp` that wait at once | More parallel calls than an agent makes |
| `HUB_APPROVAL_WAIT` | 900 seconds | An engine question waits | The owner may be in another room; a turn must not hang for ever |
| `MCP_SERVERS_MAX` | 32 | Outside servers of a host | Each one is a process or a connection |
| `MCP_SERVER_NAME_MAX` | 24 characters | A server name | Leaves 25 for the tool in a hub name |
| `MCP_SERVER_TOOLS_MAX` | 200 | Tools kept for one server | Larger lists exist (GitHub's server has about 100; not checked) |
| `MCP_TOOL_SCHEMA_MAX_BYTES` | 32,768 | The input schema of one tool | Above it the tool costs too much context |
| `MCP_COMMAND_ARGS_MAX`, `MCP_COMMAND_ARG_MAX_BYTES` | 64, 4,096 | The command of a stdio server | As `AGENT_ARGS_MAX` of part 5 |
| `MCP_ENV_MAX` | 32 | Environment names of a stdio server | |
| `MCP_URL_MAX_BYTES` | 2,048 | The URL of an HTTP server | |
| `MCP_MESSAGE_MAX_BYTES` | 4,194,304 (4 MiB) | One message from an outside server | A tool result with a picture; cut to `HUB_RESULT_MAX_BYTES` after |
| `MCP_CONNECT_WAIT` | 30 seconds | A connect, TLS, one answer of the handshake, one request of OAuth | `npx` downloads a server at its first start |
| `MCP_CALL_MAX` | 600 seconds | The answer to one `tools/call` | A tool can run a long job |
| `MCP_RETRY_FIRST`, `MCP_RETRY_MAX` | 5, 300 seconds | The waits before a server is connected again | |
| `MCP_STDERR_LOG_BYTES` | 1,048,576 (1 MiB) | `stderr.log` of one server before it moves to `.1` | |
| `SECRET_MAX_BYTES` | 16,384 | One secret | A token with a long JWT fits |
| `OAUTH_LOGIN_WAIT` | 600 seconds | A login flow, and the catcher | Time for a login with a second factor |
| `OAUTH_FLOWS_MAX` | 8 | Flows of a host at once (engine only) | |
| `OAUTH_REFRESH_EARLY` | 60 seconds | A token this close to its end is refreshed first (engine only) | |
| `OAUTH_BODY_MAX_BYTES` | 65,536 | One answer of discovery, registration or token (engine only) | |
| `OAUTH_CATCHER_REQUEST_MAX_BYTES` | 16,384 | One request to the catcher (client only) | |
| `TOOL_KEY_MAX_BYTES` | 160 | A key of the tool profile | `builtin:opencode:` and a Claude agent MCP name |
| `TOOL_DESCRIPTION_SHOW_BYTES` | 512 | A description in the panel | One line, two at most |
| `CHAT_TOOLS_MAX_BYTES` | 786,432 | An encoded `ChatTools` | Below `MAX_MESSAGE_FRAME` |
| `SUBAGENTS_MAX` | 16 | Sub-agents of one organization and family | |
| `SUBAGENT_NAME_MAX` | 32 characters | | |
| `SUBAGENT_DESCRIPTION_MAX_BYTES` | 1,024 | | |
| `SUBAGENT_PROMPT_MAX_BYTES` | 12,288 | | 16 of them stay below `SUBAGENTS_ARG_MAX_BYTES` |
| `SUBAGENT_MODEL_MAX_BYTES` | 128 | | |
| `SUBAGENT_TOOLS_MAX` | 64 | | |
| `SUBAGENTS_ARG_MAX_BYTES` | 262,144 | The JSON of `--agents` (engine only) | macOS takes 1 MiB of arguments and environment together (`ARG_MAX`) |
| `RUN_AGENT_MAX` | 1,800 seconds | A nested run waits for its turn | A real coding task takes minutes |
| `RUN_AGENT_RESULT_MAX_BYTES` | 65,536 | The answer of a nested run for the calling agent | |
| `DEVICES_MAX` | 16 | Devices of a host | |
| `DEVICE_NAME_MAX` | 40 characters | | |
| `DEVICE_COMMAND_MAX_BYTES` | 8,192 | A device command | The card must show all of it |
| `DEVICE_CWD_MAX_BYTES` | 1,024 | | |
| `DEVICE_RUN_DEFAULT_TIMEOUT`, `DEVICE_RUN_MAX_TIMEOUT` | 60, 600 seconds | The time limit of a device command | |
| `DEVICE_APPROVAL_WAIT` | 300 seconds | A device card waits | |
| `DEVICE_REPLY_MARGIN` | 15 seconds | Added to the host's wait for the answer (engine only) | The answer crosses two connections |
| `DEVICE_PENDING_MAX` | 4 | Requests of one device that wait | |
| `DEVICE_OUTPUT_MAX_BYTES` | 65,536 | The output of a device command | Goes to the agent's context |
| `DEVICE_ALLOW_MAX` | 200 | Allow list entries for one host (client only) | |

The two time limits of the hub entry (5.4) are derived, never written a second time: `RUN_AGENT_MAX + HUB_APPROVAL_WAIT` (2,700 seconds). It is above the longest call of each kind: an outside call (`HUB_APPROVAL_WAIT + MCP_CALL_MAX`), a device call (`DEVICE_APPROVAL_WAIT + DEVICE_RUN_MAX_TIMEOUT + DEVICE_REPLY_MARGIN`), a nested run (`HUB_APPROVAL_WAIT + RUN_AGENT_MAX`). A unit test of `limits.rs` (card E403) checks these three sums.

## 17. Paths

```
<root>/state/mcp/<server_id>/              the folder of a stdio server, mode 0700
<root>/state/mcp/<server_id>/stderr.log    its stderr with secrets replaced, mode 0600; and stderr.log.1
<root>/state/secrets.json                  the protected store on Linux, or with "secrets": "file", mode 0600
<root>/state/settings.json                 also: "secrets": "file". Optional
~/Library/Application Support/Pitwall/device-allow.json    the allow list, in the app of a device, mode 0600
```

`remove_mcp_server` removes the folder of the server. `pitwall doctor` gets the check `secrets`: the protected store opens (Keychain: one item written, read and removed under the account `<host_id>/doctor/check`; file: mode 0600). Card E409.

## 18. Errors and fixed texts

No new `ErrorCode`. Every text that comes from a server, a login page or a process goes to the log of the engine (without secrets), never into a field; the field gets one of these fixed texts.

**`McpServer.error`:** "A secret is missing: <slot>." · "The program did not start." · "The server stopped." · "The server could not be reached." · "The certificate of the server is not valid." · "The server did not answer in time." · "The server did not speak MCP." · "The server refused the login." · "The server answered with a redirect." · `NEEDS_LOGIN`: "Log in to use this server." or "The login expired. Log in again.".

**`TOOL_FAILED` of the login:** "The server has no login data." · "The login data of the server does not match its URL." · "The login server could not be reached." · "The login server does not support PKCE." · "This server needs a client ID that Pitwall cannot register." · "The registration of Pitwall failed." · "The login page refused the login." · "The token request failed.". `NOT_FOUND` of `finish_mcp_login`: "The login took too long, or the engine restarted. Log in again.".

**`ToolEntry.why`:** "The server is not connected." · "The server is off." · "Its name clashes with another tool of this server." · "It has no name." · "Its input schema is too large." · "Its input schema is not valid." · "Too many tools: turn some off." · "A nested chat cannot start another agent." · "The agent did not report its tools yet."

**Results for the agent** (`isError` true): the texts of 5.3, 6.5, 9, 13.2 and 14.7, each written once in the module of its card.

## 19. What was decided

The lead's 14 decisions of the card P4C hold as written; the sections that carry them are 6 and 8 (1), 22 (2), 5.1 (3), 9 (4), 7 (5), 10 (6), 12 (7), 13 (8), 14 (9), 16 (10), 4.1 (11), 21 (12, 13), 20 (14). The writer decided these, each with its reason:

| # | Decision | Reason |
|---|---|---|
| W1 | The list `MIGRATIONS` is in the order of the merges; the part that merges second appends its file | `PRAGMA user_version` counts files; no change of the runner (4.1) |
| W2 | Every hub tool says `readOnlyHint` true | Codex would ask a second time; the engine or the device already asks (5.2). Cost: the hint no longer tells an agent which tools only read |
| W3 | No `notifications/tools/list_changed`; a change of the agent's tool list restarts an idle process (10.6) | `pitwall mcp` only answers requests. Claude and the others read `tools/list` at their start; a refusal at the call covers the time between |
| W4 | `hub::handle` and `HubContext` stay; `hub::step` is new beside them | The tests `e40_` must not change (AGENTS.md rule 3) |
| W5 | `pitwall mcp` sends only `tools/call` side by side | The order that the `e40_` tests pin holds for every other line (5.5) |
| W6 | One process (or connection) for each outside server, shared by every chat | One login, one `npx` start; the hub is the client, as ARCHITECTURE.md section 19 says |
| W7 | The stderr of a stdio server goes to its own file with its secrets replaced, never to the engine log | A server can print its token; the engine log is shared with the owner's bug reports |
| W8 | The environment of a stdio server is a short list of the engine's variables plus its secrets | The engine's environment is not the owner's choice for that server |
| W9 | Redirects are never followed by the HTTP client | A redirect would carry the login header to another place |
| W10 | The catcher uses a port that the system chooses; the engine registers the client again when the redirect URI changed | A fixed port can be taken; registration is cheap. Cost: a server keeps one registration for each login |
| W11 | "Always" on an engine question writes the organization scope; a switch in the panel writes the workspace scope | "Always" is "never ask me again for this tool"; the panel is the place for one workspace |
| W12 | One level of nested runs | No loop of agents |
| W13 | The allow list of the device is a file of the app, keyed by host, command and folder | Lead decision 9: the device only. The Local engine never takes a run from a host |
| W14 | Device requests are kept in memory on the host | A restart of the host stops the agent process that waits anyway (CONTRACTS-3.md 6.5) |
| W15 | `run_device_command` is a stored command | A second run of the same `command_id` must not run the command again |
| W16 | `device_run` gives `isError` false for a command that ran, whatever its exit code | The exit code is the answer; `isError` means "it did not run" |
| W17 | The Keychain on macOS through `security-framework`, which `rustls-native-certs` brings anyway | No `security` program with a secret on its command line or stdin; one crate fewer than a separate Keychain crate |
| W18 | `"secrets": "file"` in `settings.json` turns the file store on, on macOS too | Tests never touch the owner's Keychain; a host with a locked Keychain still works |

## 20. Done when (part 4)

| # | What the owner sees | How it is proven | The owner's hands |
|---|---|---|---|
| 1 | He adds an outside MCP server once in the app. A Claude chat lists its tools in the tools panel and calls one after the approval card. A Codex chat and an OpenCode chat do the same | Automatic: `e410_` (a stdio and an HTTP test server, the store, the states), `e411_` (the card, each answer), `e418_hub_outside_claude` (the stand-in of `claude` replays a call of `mcp__pitwall__echo__say`). By hand: `tests/p4/done-mcp.sh` on the 14 with Notion (`https://mcp.notion.com/mcp`): the script prints the steps and checks the store and the journal after each. Codex and OpenCode: the case `hub-outside` of each contract suite of part 5 (card E418), after part 5 merged | Yes: the Notion login in his browser, and "Allow once" on the card in each of the three chats |
| 2 | A switch in the tools panel turns a built-in tool and a hub tool off; the agent no longer has it | Automatic: `e413_off_builtin_is_disallowed_at_next_start` (the stand-in writes its arguments), `e413_idle_process_stops_after_a_change`, `e404_off_tool_is_refused`. By hand: `done-mcp.sh` step 4: `WebSearch` and `notion__search` off; the next `init` frame in the journal has no `WebSearch`, and the next `tools/list` of the hub has no `notion__search` | Yes: two switches and one prompt |
| 3 | He makes a sub-agent with its own model in the editor; a Claude chat uses it and its turn runs on that model | Automatic: `e413_agents_flag_holds_the_subagents`. By hand: `tests/p4/done-subagent.sh`: a sub-agent `quick` with the model `haiku` in a chat on `sonnet`, the prompt "Use the quick agent to list the files"; the script checks a row of `usage_turn` of that turn with a model that holds `haiku` (12.3) | Yes: the editor and one prompt |
| 4 | A Claude chat calls `run_agent` with OpenCode and a DeepSeek model; the nested run shows in the app and its result comes back | Automatic: `e414_` with two stand-in Claude chats. By hand, after part 5: `tests/p4/done-run-agent.sh` with the owner's OpenCode provider for DeepSeek | Yes: his DeepSeek provider in OpenCode, the card of `run_agent`, a look at the nested chat |
| 5 | An agent on the 14 runs `hostname` on the 16 after the approval card on the 16 | Automatic: `e415_` (host side with a fake device client), `e416_` (the run), `a406_` (the card logic and the allow list). By hand: `tests/p4/done-device.sh` on the 14: a Claude chat is asked to run `hostname` on the 16; the result in the journal holds the name of the 16 | Yes: the switch on the 16 once, and "Run once" on the 16 |

## 21. The cards

P4.0 is the lead's skeleton: the signature files with `not_built("<ID>")`, the acceptance tests, `MIGRATIONS` with 0005, the limits of section 16, the schema in Swift and Rust. P4.1 is the lead's crate change of section 22, alone on main, first.

| ID | Card | Writer | Needs | Changes |
|---|---|---|---|---|
| E401 | Store: servers, their tools, the tool profile, the agent tools | builder | P4.0 | `engine/store/src/tools.rs` |
| E402 | Store: sub-agents, devices, the parent of a chat | builder | P4.0 | `engine/store/src/subagents.rs` |
| E403 | Hub names and the tool list of a chat (pure) | builder | P4.0 | `engine/agent/src/tools.rs` |
| E404 | `hub::step` and `hub::call_reply` | builder | E403 | `engine/agent/src/hub.rs` (new items only) |
| E405 | `pitwall mcp` carries calls side by side | builder | P4.0 | `engine/cli/src/mcp.rs` |
| E406 | MCP client over lines (stdio): handshake, list, call, cancel | builder | P4.0 | `engine/agent/src/mcp_client.rs` |
| E407 | Streamable HTTP transport, SSE, TLS | builder; the lead reviews TLS | P4.1 | `engine/net/src/mcp_http.rs` |
| E408 | OAuth: discovery, registration, PKCE, token, refresh | lead | E407 | `engine/net/src/oauth.rs` |
| E409 | The protected store | lead | P4.1 | `engine/work/src/secrets.rs`, `engine/cli/src/doctor.rs` (the check `secrets`) |
| E410 | The server manager and the six server commands | lead | E401, E406 to E409 | `engine/work/src/mcp_servers.rs` |
| E411 | The engine question; the notes `hub_approval` and `nested_run` in the Claude decoder | lead | E404 | `engine/work/src/chats/hub_approval.rs`, `engine/agent/src/notes.rs`, `engine/agent/src/claude/decode.rs` |
| E412 | `list_chat_tools`, `set_tool_state`, the three sub-agent commands | builder | E401, E402, E403 | `engine/work/src/tool_profile.rs` |
| E413 | The Claude start of part 4 and the restart rule of 10.6 | lead | E412 | `engine/work/src/chats/start.rs`, `engine/work/src/chats.rs` |
| E414 | `run_agent` | lead | E411, E413 | `engine/work/src/chats/run_agent.rs` |
| E415 | The device tool on the host: registration, the `device` stream, `device_run` | lead | E402, E404 | `engine/work/src/device_tool.rs` |
| E416 | `run_device_command` on a Local engine | builder | P4.0 | `engine/work/src/device_run.rs` |
| E417 | Codex and OpenCode: the hub time limit, tools off, OpenCode sub-agents, the two notes in their decoders | lead | part 5, E413 | the part 5 files of section 22 |
| E418 | The case `hub-outside` in each contract suite; the `done-*.sh` scripts | lead | E410, E414, E415 | `tests/p4/`, `tests/chat/contract-suite.sh` |
| E419 | The wiring of the engine: commands, the `device` stream, the snapshot, `pitwalld` | lead | E401 to E416 | `engine/work/src/engine.rs`, `engine/work/src/chats/hub_upload.rs`, `engine/net/src/conn.rs`, `engine/cli/src/bin/pitwalld.rs`, `engine/store/src/lib.rs` (22.7), the `delete_workspace` transaction |
| A401 | PitwallKit: the part 4 state of a host and its commands | builder | P4.0 | `apple/PitwallKit/Sources/PitwallKit/Tools/ToolsStore.swift`, `.../Connection/ToolCommands.swift` |
| A402 | The tools drawer | screen | A401 | `apple/MacApp/Sources/PitwallMacUI/Tools/ToolsDrawerView.swift` |
| A403 | The MCP servers sheet and `CommandLine.split` | screen | A401 | `.../PitwallMacUI/Tools/McpServersSheet.swift`, `.../PitwallKit/Tools/CommandLine.swift` |
| A404 | The OAuth catcher | builder | A401 | `.../PitwallKit/Tools/OAuthCatcher.swift` |
| A405 | The sub-agents editor | screen | A401 | `.../PitwallMacUI/Tools/SubAgentsEditor.swift` |
| A406 | The device tool on the device: the switch, the stream, the card, the allow list, the run | lead | A401, E415, E416 | `.../PitwallKit/Tools/DeviceAllowList.swift`, `.../PitwallKit/Tools/DeviceRequests.swift`, `.../PitwallMacUI/Tools/DeviceCardPanel.swift`, `.../PitwallKit/Connection/Connection.swift` (the `device` stream) |
| A407 | The engine question card, the nested run row, nested chats in the list | screen | A401 | `.../PitwallMacUI/Chat/NestedRunViews.swift`, `.../PitwallKit/Chat/NestedRuns.swift` |
| A408 | The wiring of part 4 in the window | lead | A402 to A407 | `ShellModel.swift`, `Shell/FocusShellView.swift`, `AppModel.swift`, `Hosts/HostChipMenu.swift`, `Work/OrganizationSettingsSheet.swift`, `Chat/ChatBlockViews.swift`, `Chat/ChatListView.swift` |

The acceptance tests of each card are named in its card file (`cards-p4/<ID>.md`). Every test that listens on a fixed port uses a port of 47000 to 47999: E407 47401 to 47409, E408 47411 to 47419, E409 47421, E410 47431 to 47439, A404 47441 to 47449.

## 22. Shared changes

Each is the lead's, in its own commit. The text below is the change.

### 22.1 Crates (P4.1, alone on main, first)

The smallest set for HTTPS with no OpenSSL: `rustls` with the `ring` provider, `tokio-rustls` for the stream, `rustls-native-certs` for the roots of the system, and `hyper`'s own client (no `hyper-util` client, no `reqwest`). `security-framework` comes with `rustls-native-certs` on macOS, and the protected store uses it directly (W17). `base64` and `percent-encoding` are in `Cargo.lock` already (as crates of other crates); they become direct dependencies.

`engine/Cargo.toml`, `[workspace.dependencies]` (the `hyper` line is replaced; the others are new):

```toml
hyper = { version = "1.12", features = ["server", "client", "http1"] }
http-body-util = "0.1.5"
base64 = "0.22"
percent-encoding = "2.3"
rustls = { version = "0.23", default-features = false, features = ["ring", "std", "tls12", "logging"] }
tokio-rustls = { version = "0.26", default-features = false, features = ["ring", "tls12", "logging"] }
rustls-native-certs = "0.8"
security-framework = "3"
```

`engine/net/Cargo.toml`, `[dependencies]`: `http-body-util.workspace = true`, `base64.workspace = true`, `percent-encoding.workspace = true`, `rustls.workspace = true`, `tokio-rustls.workspace = true`, `rustls-native-certs.workspace = true`.

`engine/work/Cargo.toml`: `base64.workspace = true` in `[dependencies]`, and

```toml
[target.'cfg(target_os = "macos")'.dependencies]
security-framework.workspace = true
```

`engine/agent/Cargo.toml`: `sha2.workspace = true` when it is not there yet (the hash of 5.1).

| New crate | License | In `deny.toml` |
|---|---|---|
| `rustls` | Apache-2.0 OR ISC OR MIT | allowed |
| `rustls-webpki` | ISC | allowed |
| `rustls-pki-types` | MIT OR Apache-2.0 | allowed |
| `ring` | Apache-2.0 AND ISC (checked: `ring-0.17.14/Cargo.toml` in `.cargo-home`) | allowed: both are in the list |
| `untrusted` | ISC | allowed |
| `tokio-rustls` | MIT OR Apache-2.0 | allowed |
| `rustls-native-certs` | Apache-2.0 OR ISC OR MIT | allowed |
| `openssl-probe` (Linux) | MIT OR Apache-2.0 | allowed |
| `security-framework`, `security-framework-sys`, `core-foundation`, `core-foundation-sys` (macOS) | MIT OR Apache-2.0 | allowed |
| `zeroize` | Apache-2.0 OR MIT | allowed |
| `cc` (to build `ring`) | MIT OR Apache-2.0 | allowed |

The licenses and versions are from memory, except `ring`: the sandbox has no internet. P4.1 runs `cargo deny check licenses` and builds the four targets of `deny.toml`; the exact minor versions are the newest of these majors on that day. **Left out on purpose:** `webpki-roots` (its license, CDLA-Permissive-2.0, is not in the list), `url` (it brings the ICU crates under Unicode-3.0; `http::Uri` and `percent-encoding` are enough), `reqwest` and `oauth2` (large, and each brings `url`).

### 22.2 The limits files

Every name of section 16 goes into `engine/core/src/limits.rs` with the row as its doc comment, but those marked "client only"; the head comment adds "and of CONTRACTS-4.md section 16". `Limits.swift` gets the names that the app uses: `MCP_SERVER_NAME_MAX`, `MCP_COMMAND_ARGS_MAX`, `MCP_COMMAND_ARG_MAX_BYTES`, `MCP_ENV_MAX`, `MCP_URL_MAX_BYTES`, `SECRET_MAX_BYTES`, `OAUTH_LOGIN_WAIT`, `OAUTH_CATCHER_REQUEST_MAX_BYTES`, `TOOL_DESCRIPTION_SHOW_BYTES`, `SUBAGENTS_MAX`, `SUBAGENT_NAME_MAX`, `SUBAGENT_DESCRIPTION_MAX_BYTES`, `SUBAGENT_PROMPT_MAX_BYTES`, `SUBAGENT_MODEL_MAX_BYTES`, `SUBAGENT_TOOLS_MAX`, `DEVICE_NAME_MAX`, `DEVICE_COMMAND_MAX_BYTES`, `DEVICE_CWD_MAX_BYTES`, `DEVICE_RUN_MAX_TIMEOUT`, `DEVICE_APPROVAL_WAIT`, `DEVICE_OUTPUT_MAX_BYTES`, `DEVICE_ALLOW_MAX`.

### 22.3 The schema

Done in this card: `proto/pitwall/v1/pitwall.proto`, section 3. The head comment of the file gets "and part 4 (CONTRACTS-4.md)", and rule 4 gets: "except `folder` (see OpenTerminal) and `McpServer.command` (CONTRACTS-4.md section 3)".

### 22.4 `CONTRACTS.md`

- Section 5, after the table: "Part 4 adds the limits of CONTRACTS-4.md section 16."
- Section 11.3, a last line: "The app opens a loopback port of its own only for an OAuth login (CONTRACTS-4.md 8.5). It is not a listener of the engine."

### 22.5 `CONTRACTS-3.md`

| Where | Change |
|---|---|
| 4 (notes) | Two rows: `hub_approval` (`request_id`, `tool_name`, `title`, `description`, `input`, `server`; CONTRACTS-4.md section 9) and `nested_run` (`chat_id`, `agent`, `model`, `title`; CONTRACTS-4.md section 13). `DECODER_VERSION` of Claude grows by 1 (4 when part 4 merges after part 6 and before part 5) |
| 6.2 | The command line: `--allowedTools mcp__pitwall`, then `[--disallowedTools <names>]`, then `[--agents <json>]`, before `[--resume …]`; the environment gets `MCP_TOOL_TIMEOUT` (CONTRACTS-4.md 5.4, 10.5, 12.3) |
| 8 | A rule 8: "An approval can also be a question of the engine (CONTRACTS-4.md section 9): its `request_id` starts with `hub-`, `server` is set, and its options are `ALLOW_ONCE`, `ALLOW_ALWAYS` and `DENY`. Its answer writes no line to the agent." |
| 9 | `chat` gets `parent_chat_id` (migration 0005) |
| 11.1 | `hub_call` runs beside the later commands of its connection |
| 16.1 | "one call at a time" becomes the rule of CONTRACTS-4.md 5.5 |
| 16.2, 16.3, 16.4 | The engine answers with `hub::step` (CONTRACTS-4.md 5.2, 5.3); `--allowedTools mcp__pitwall`; the tools `run_agent` and `device_run` |

### 22.6 Part 5 (after it merged; card E417)

| File (the module of the part 5 card) | Change |
|---|---|
| The Codex command line (CONTRACTS-5.md 5.1, card E53) | After the two `mcp_servers.pitwall` flags: `-c mcp_servers.pitwall.tool_timeout_sec=<RUN_AGENT_MAX + HUB_APPROVAL_WAIT>`; then the flags of CONTRACTS-4.md 10.5 for each `OFF` tool |
| `OPENCODE_CONFIG_CONTENT` (CONTRACTS-5.md 7.1) | The `deny` rules of 10.5 and the sub-agent entries of 12.4 |
| The Codex and ACP decoders | The notes `hub_approval` and `nested_run` give the events of sections 9 and 13; each `decoder_version` grows by 1 |
| CONTRACTS-5.md section 14 | The rows of `codex` and `acp` keep the owner's own servers off; a line: "His servers reach these chats through the hub (CONTRACTS-4.md)" |

### 22.7 Older code

- `engine/store/src/lib.rs`: `MIGRATIONS` gets `include_str!("../../migrations/0005_part4.sql")` at its end (4.1), and the lead's unit test `assert_eq!(SCHEMA_VERSION, 3)` in that file becomes 4 (a test of the lead's file that pins the count, changed with the count).
- The transaction of `delete_workspace` (part 6, card E45's code) removes the rows of `tool_state` of that workspace (4.2 rule 3).
- `engine/agent/src/hub.rs`: card E404 adds items; `handle`, `HubContext`, `allowed_tools` and `mcp_config` stay (W4). `allowed_tools()` then returns `mcp__pitwall`, and the doc comment says so (the lead, in E413: no `e40_` test pins its value).
- The app: `DrawerKind` (`ShellModel.swift`) gets `case tools` with the title "Tools" (card A408). No `Package.swift` changes: the catcher uses `Network` of the system, which `PitwallKit` may import (no AppKit); the browser is opened in `MacApp`.

## 23. What was checked here, and what was not

**Checked in this sandbox:** `claude --help` (2.1.6): `--agents <json>`, `--allowedTools`, `--disallowedTools`, `--tools`. The D1 fixture `text.frames.jsonl`: the `init` frame of `claude` 2.1.322 with `tools` (29 names), `mcp_servers` (empty) and `agents`. `codex-cli` 0.153.4 `codex features list` (with a scratch `CODEX_HOME`): `shell_tool`, `view_image`, `image_generation`, `multi_agent` stable. `opencode` 1.18.28 `opencode agent create --help`: `--mode subagent`, `--model <provider/model>`, the permission names. `ring` 0.17.14's license in the local crate cache. `protoc` 36.2 accepts the schema. Migration 0005 runs on 0001 to 0003 (first round).

**Not checked** (no internet, no model turn): the licenses and versions of the other new crates; that `--allowedTools mcp__pitwall` allows every tool of the server; `MCP_TOOL_TIMEOUT` of Claude and `tool_timeout_sec` of Codex and their defaults; how long OpenCode waits for an MCP call; the `-c` flags of Codex that turn a tool off, `web_search="disabled"` above all; that OpenCode drops a tool with `deny`; the `model` and `tools` keys of `--agents`; OpenCode's agent keys in its config; that Claude sends `notifications/cancelled` at an interrupt; that a disallowed tool leaves Claude's `init` list (10.3 covers both cases); Notion's OAuth server (dynamic registration, a loopback redirect with any port, the `resource` member); the tool count limits of each vendor; whether the login Keychain of the 14 is unlocked for an engine that runs with no screen.

## 24. Questions for the lead

1. **Decision 5, the Keychain on the host.** The engine on the 14 may run when no one is logged in on its screen; the login Keychain is then locked, and every read fails. Proposal: the lead runs `pitwall doctor` (the check `secrets`, section 17) on the 14 before E409 is built. If it fails, the host uses `"secrets": "file"` (W18), with the same rule as on Linux: not a boundary against an agent of the same user.
2. **Decision 1, OAuth with a loopback redirect.** Some servers accept only a redirect URI that was registered with its exact port, and some refuse dynamic registration. Notion's is not checked. Proposal: before E408, the lead runs one login against `https://mcp.notion.com/mcp` by hand (curl and a browser) to confirm discovery, registration and the port rule; a server with no registration is "not supported" in part 4 (section 18 has the text), and a field for a client ID typed by the owner is part 8.
3. **Decision 2, `ring`.** It needs a C compiler for each target, also for the two Linux musl targets of `deny.toml`. Proposal: P4.1 builds all four targets before it merges; if a musl build fails, the Linux engine reaches HTTP servers only after a fix of the build, and stdio servers work.
4. **Decision 4 with W2.** Every hub tool says `readOnlyHint` true so Codex never asks twice. Codex may use the hint for more than the question (for example to run read-only tools in parallel). Proposal: keep it; the case `hub-outside` of the Codex suite (E418) checks that one card shows and the tool runs once.
5. **Decision 6, the restart.** A change of a built-in tool restarts an idle process. With `--resume` the conversation stays, but the prompt cache of the vendor starts cold: the next turn costs more input tokens. Proposal: keep, with the notice of 10.6; the panel says "Counts from the next prompt.".
6. **Decision 7, a name clash in OpenCode.** A sub-agent named as an agent of the owner's OpenCode config replaces it in a Pitwall chat. Proposal: keep (ours is the last layer); the editor shows the names of his agents when part 5 reads them (`debug config`), and warns.
7. **Decision 13, card sizes.** E410 (the server manager and six commands) and E413 (the start and the restart rule) can pass 400 lines. Proposal: if the skeleton shows that, E410 splits into the manager and the commands, and E413 into the flags and the restart.
8. **This file is about 100 KB**, above the 40 to 70 KB of the card. The OAuth and device sections are long because each step needs a rule that a test can pin. Proposal: keep the length; a checker can mark the parts to cut.
