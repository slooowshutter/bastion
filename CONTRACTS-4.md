# Bastion: contracts of part 4 (tools, MCP, sub-agents, the device tool)

Date: 13 Nov 2026. Third version. The second version, by the contract writer for the lead, took the findings of the first check (`review/p4-contract-check-1.md`) and the lead's answers of round 3. This third version, by the lead's fixer (card P4F), takes the findings of the second check (`review/p4-contract-check-2.md`), the lead's choices of P4F, and the notes of the two skeleton writers of P4.0 (already in the code); section 24 says which findings were not taken as proposed, and why.

Part 4 is "tools" (PLAN.md part 4, IMPLEMENTATION.md section 13, ARCHITECTURE.md sections 11 and 19): the engine becomes an MCP client of the owner's outside MCP servers and offers their tools to every agent through the one hub entry of each agent; a tools panel in each chat turns a tool on or off; the owner edits sub-agents; the hub tool `run_agent` starts another agent in the same workspace; the hub tool `device_run` runs a command on another Mac of the owner, after a card on that Mac.

This file, `proto/`, `engine/migrations/0005_part4.sql`, the signature files and the acceptance tests are the contracts of part 4. They rank as `CONTRACTS.md`, `CONTRACTS-2.md`, `CONTRACTS-3.md`, `CONTRACTS-5.md` and `CONTRACTS-6.md`. Every rule of those still holds unless a line here says that it changes; section 22 lists every such change with its text.

Part 4 is written against main with parts 1, 2, 3 and 6 merged. Part 5 is not merged. Where part 4 needs part 5 (a Codex or an OpenCode chat, a second agent for `run_agent`), the rule is written for both, and the card that touches a part 5 file waits for part 5 (section 21).

## 1. Words

| Word | Meaning |
|---|---|
| Hub | The MCP server of the engine (CONTRACTS-3.md section 16). Each agent reaches it through its one entry `bastion` |
| Outside server | An MCP server that the owner added in the app: a program on the host (stdio), or a URL (Streamable HTTP). The engine is its client |
| Hub tool | A tool in the `tools/list` of the hub: an engine tool or an outside tool |
| Engine tool | A tool that the engine itself answers: `workspace_info` (part 3), `run_agent`, `device_run` |
| Outside tool | A tool of an outside server, offered by the hub under its hub name (5.1) |
| Hub name | The name of a hub tool in the hub's `tools/list`. The agent adds its own prefix: `mcp__bastion__<hub name>` for Claude and Codex, `bastion_<hub name>` for OpenCode |
| Built-in tool | A tool of the agent program itself, for example `WebSearch` of Claude Code or `websearch` of OpenCode |
| Agent MCP tool | A tool of an MCP server of the agent's own config. Only Claude chats have them (CONTRACTS-5.md section 14) |
| Family | `claude`, `codex` or `opencode`: which list of built-in tools a chat has. The kind `claude` is the family `claude`, the kind `codex` the family `codex`, the kind `acp` with the flavor `opencode` the family `opencode`. A plain ACP agent has no family |
| Tool profile | The entries of the table `tool_state`: for an organization, and for a workspace of it. A key and a state (section 10) |
| Protected store | Where the engine keeps the secrets of outside servers: a file of mode 0600 in a folder of mode 0700 in its state folder, on every host (section 7) |
| Slot | The place of one secret of a server: `env:<NAME>`, `header`, `oauth`, `oauth-client` |
| Login flow | One OAuth login of one server, from `begin_mcp_login` to `finish_mcp_login` (section 8) |
| Catcher | The small listener of the app on `127.0.0.1` of the Mac in front of the owner that takes the redirect of a login flow (8.5) |
| Engine question | An approval card that the engine itself asks, before an outside tool or `run_agent` runs (section 9). `ApprovalRequested.server` is set |
| Nested chat | A chat that a `run_agent` call made. `Chat.parent_chat_id` names the chat of the call |
| Device | A Mac of the owner that runs the app (with its Local engine), is connected to the host, and turned the device tool on for that host (section 14) |
| Allow list | The exact commands that the owner allowed on a device with "Always". Kept by the app of that device only (14.6) |
| Caller | Who sent a command, as its connection knows it: the `device_id` of its `hello`, whether it came on the local socket, and the number of the connection (21.2, `Caller` in `engine/term/src/registry.rs`) |
| Role | `host` or `local`: what `bastiond --role` says. The engine knows it as `EngineRole` (21.2), given by `Engine::start_with`; not a field of `EngineOptions` |
| Device `cli` | The device ID `CLI_DEVICE_ID` (`engine/net/src/devices.rs`): the `bastion` command line on the host, whose token any process of the user can read (CONTRACTS.md 9.1) |
| Call that waits | A `hub_call` of an outside tool, of `run_agent` or of `device_run` that has not answered yet: its engine question, its call of the server, its nested run or its device request |

## 2. Commands and events of part 4

Every command is a command of the upper engine (CONTRACTS-2.md section 5). The columns are those of CONTRACTS-6.md section 2: the result, whether the result is stored for a repeated `command_id` (CONTRACTS.md 8.1), and whether it runs beside the later commands of its connection (CONTRACTS-3.md 11.1).

| Command | Result | Stored | Beside | Errors |
|---|---|---|---|---|
| `upsert_mcp_server { server }` | `mcp_server` | no | no | `INVALID_ARGUMENT` (6.1), `ALREADY_EXISTS` (the name of another server), `LIMIT_EXCEEDED` (`MCP_SERVERS_MAX`), `FAILED_PRECONDITION` (a change of `transport`: remove the server and add it again; the device `cli`) |
| `remove_mcp_server { server_id }` | `done` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (the device `cli`) |
| `set_mcp_secret { server_id, slot, value, seen_target }` | `done` | no | no | `NOT_FOUND`, `INVALID_ARGUMENT` (a slot that 7.2 does not allow for this server; a value above `SECRET_MAX_BYTES`, or with a NUL), `FAILED_PRECONDITION` (the device `cli`; the secrets file does not parse: the fixed text of 7.3; added 25 Nov 2026: `seen_target` is set and is no longer the server's `url`, for `header` and `oauth`, or its `command[0]`, for `env:`, with the text "This server changed on another device. Check where it points, then enter the secret again."), `INTERNAL` (the protected store failed: the message holds the cause of the file error, never the value) |
| `begin_mcp_login { server_id, redirect_port }` | `mcp_login` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (the server is not `HTTP` with `OAUTH`; the device `cli`), `INVALID_ARGUMENT` (a port of 0 or above 65535), `TOOL_FAILED` (discovery or registration failed: a fixed text of section 18) |
| `finish_mcp_login { server_id, flow_id, code, state, error }` | `mcp_server` | **yes** | yes | `NOT_FOUND` (the server; a flow that is not known, is used, or expired), `INVALID_ARGUMENT` (`state` is not the one of the flow), `FAILED_PRECONDITION` (the device `cli`; the secrets file does not parse), `TOOL_FAILED` (the login page refused, or the token request failed: a fixed text of section 18) |
| `reconnect_mcp_server { server_id }` | `mcp_server` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (the server is off; the device `cli`) |
| `list_chat_tools { chat_id }` | `chat_tools` | no | yes | `NOT_FOUND` |
| `set_tool_state { organization_id, workspace_id, key, state }` | `done` | no | no | `NOT_FOUND` (the organization; a workspace that is not of it), `INVALID_ARGUMENT` (10.1: a key that does not parse; `ALWAYS` for a key that does not ask; `OFF` for a locked key; `UNSPECIFIED`), `FAILED_PRECONDITION` (the device `cli`) |
| `upsert_subagent { subagent }` | `subagent` | no | no | `NOT_FOUND` (the organization), `INVALID_ARGUMENT` (12.1), `ALREADY_EXISTS` (the name, in the organization and the family), `LIMIT_EXCEEDED` (`SUBAGENTS_MAX`), `FAILED_PRECONDITION` (a change of `organization_id` or of `family`; the device `cli`) |
| `remove_subagent { subagent_id }` | `done` | no | no | `NOT_FOUND`, `FAILED_PRECONDITION` (the device `cli`) |
| `read_subagent { subagent_id }` | `subagent` | no | yes | `NOT_FOUND` |
| `register_device { name }` | `device` | no | no | `INVALID_ARGUMENT` (14.2), `ALREADY_EXISTS` (another device has the name), `LIMIT_EXCEEDED` (`DEVICES_MAX`), `FAILED_PRECONDITION` (the local socket, or the device `cli`) |
| `unregister_device {}` | `done` | no | no | `FAILED_PRECONDITION` (the local socket, or the device `cli`) |
| `answer_device_run { request_id, decision, result }` | `done` | no | no | `INVALID_ARGUMENT` (`UNSPECIFIED`; `FAILED` without `result.error`; no `result` for `RUN_ONCE`, `ALWAYS` or `ALLOWED_BY_LIST`; a result above `DEVICE_OUTPUT_MAX_BYTES`), `FAILED_PRECONDITION` (the local socket, or the device `cli`) |
| `run_device_command { command, cwd, timeout_s }` | `device_run_result` | **yes** | yes | `FAILED_PRECONDITION` (an engine of the role `host`, `EngineRole::Host`; the WebSocket; the device `cli`), `INVALID_ARGUMENT` (14.5 rules 2 to 4) |

- **Safe to repeat.** `upsert_mcp_server`, `set_tool_state`, `upsert_subagent`, `register_device` and the three removes do the same a second time. `set_mcp_secret` writes the same value again. `answer_device_run` for a request that does not wait answers `done` and changes nothing (the first answer counts, as CONTRACTS-3.md section 8 rule 4). `finish_mcp_login` and `run_device_command` are stored: a second run would use a spent code, or run a command two times.
- **Where.** The four device commands of the host are refused on the local socket: a device is a Mac in front of the owner that reaches the host over the tailnet. `run_device_command` is the other way around: only a Local engine takes it, only on its local socket, and never from the device `cli` (14.5).
- **Only the app changes the tools** (section 15). The commands that change what an agent may run with no card are refused for the device `cli` with `FAILED_PRECONDITION` and the text "Use the app.": the six server commands, `set_tool_state`, `upsert_subagent`, `remove_subagent`, and `answer_approval` of a request whose ID starts with `hub-` (an engine question, section 9). The guard is in `engine.rs`, before the function of the card (card E419). Reason: `bastion chat allow` speaks as the device `cli`, and an agent on the host can run it.
- **No secret in a result.** No result and no event holds a secret value. `McpServer.secrets_set` names the slots that hold one.
- A result that fits in no message frame is an error of that command (`INTERNAL`), as before. The byte budgets of section 16 keep each result below the frame.

**Events of the `host` stream** (each one after the store row is written):

| Event | Sent when |
|---|---|
| `mcp_server_upserted` | A server is made or changed by a command, and when its `state`, `error`, `tool_count` or `secrets_set` changes |
| `mcp_server_removed` | `remove_mcp_server` |
| `subagent_upserted` (with an empty `prompt`), `subagent_removed` | `upsert_subagent`, `remove_subagent`. No command removes an organization; when one is removed some day, its rows go by `ON DELETE CASCADE` |
| `device_upserted` | `register_device`, a device that subscribes to its `device` stream or loses it (`connected`, `seen_ms`), a new name |
| `device_removed` | `unregister_device`, and a revoked token (14.2 rule 4) |
| `tools_changed { organization_id, workspace_id }` | `set_tool_state`; "Always" on an engine question (section 9); a server whose tool list changed (`workspace_id` empty, once for each organization) |

`HostSnapshot` gets `mcp_servers`, `subagents` (each with an empty `prompt`) and `devices`. The order: servers by `name`, sub-agents by organization, family, then `name`, devices by `name` with no case. Each card that sends one of these events changes its list of the snapshot in the same `Registry::publish` (as `publish_project` does), in this order: E410 the servers, E412 the sub-agents, E415a the devices. E419 fills the three lists at the start (21.4).

**Events of a `session:` stream:** `nested_run` (section 13), and `approval_requested` and `approval_resolved` of an engine question (section 9).

**The stream `device`** (section 14): a device that registered subscribes to the stream named `device` on its connection to the host (`StreamName::Device` in Rust, `StreamName.device` in Swift, both added by P4.0). The connection asks the upper engine with `Upper::watch_device(&Caller)` (21.2). The answer is `resume_reset` with the reason `SNAPSHOT_ONLY` and a `DeviceReset` (the requests for this device that wait). Then one `device_event` for each new request and for each request that the host stops waiting for. It has no position: a subscribe always gets the reset, as the `host` stream. A device that did not register, the local socket and the device `cli` get `stream_error` `FAILED_PRECONDITION` with `ended` true. When the events end, the stream asks `watch_device` again: a device that still has the tool (its subscription ended because it was too slow for its queue) gets a new `resume_reset` on the same handle, as a slow subscriber of a chat does (CONTRACTS-3.md 11.2 rule 6). A device that unregistered gets `stream_error` `FAILED_PRECONDITION` "The device tool is off for this device." with `ended` true. CONTRACTS.md section 6 gets the stream (22.4).

## 3. The schema

The messages of part 4 are at the end of `proto/bastion/v1/bastion.proto`, after the line `part 4`, and in the envelopes with the field numbers below. Numbers that part 5 takes are left free, so both parts merge in any order.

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

**Rule 4 of the schema** ("no field carries an absolute host path") gets one more exception: `McpServer.command`, which is the program and its arguments exactly as the owner typed them, as `OpenTerminal.folder` is. `DeviceRunRequest.cwd`, `DeviceRunRequest.command`, `RunDeviceCommand.cwd` and `RunDeviceCommand.command` are paths and text of the device, not of the host, and are content of the agent, as `input_json` is. The leak tests of the engine skip these five fields: the home folder has the same path on two Macs of one owner, so a device folder looks like a host path.

`McpServer.url` can hold a token in its query when the owner pasted one there. The engine treats the URL as data of the owner: it goes to the app, and never into the log of the engine, an error or a field other than `url` (the log names the server by its `name`; an error of HTTP or OAuth names the origin and the path only, never the query: `HttpError` and `OAuthError` hold no URL with a query, 6.3 rule 9). The app shows the origin of the URL in the list and the whole URL only in the edit sheet.

**`Debug` of `SetMcpSecret`.** Its `value` is a secret. P4.0 makes prost leave out the derived `Debug` of this one message (`skip_debug` in `engine/protocol/build.rs`) and writes by hand an `impl Debug` that prints `SetMcpSecret { server_id, slot, value: <n> bytes }` (21.2). In Swift, P4.0 gives `BNSetMcpSecret` a `debugDescription` of the same form. The fallback arm of `Engine::run` prints the name of the variant only, never `{other:?}` (21.2). Swift's text form of a parent `BNCommand` still walks every field, so the app never formats a `BNCommand` into a log or a text: it logs the name of the case only (A401).

## 4. The store

### 4.1 Migration 0005

`engine/migrations/0005_part4.sql`. `SCHEMA_VERSION` is `MIGRATIONS.len()` (`engine/store/src/lib.rs`): it grows by 1 when part 4 merges, whatever part 5 did.

```
mcp_server    server_id PK, name UNIQUE, transport, command (JSON), env_names (JSON),
              url, auth, header_name, enabled, oauth_issuer, oauth_redirect_uri, created_ms
mcp_tool      server_id FK (cascade), position, tool, hub_name (NULL: left out, 5.1 rule 4), description,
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

1. **Order with part 5.** Part 5 owns `0004_part5.sql`. 0005 uses only tables of 0001 and 0002 (`organization`, `chat`), and 0004 uses none of 0005. The runner of `engine/store/src/lib.rs` runs the files of the list `MIGRATIONS` in the order of that list and keeps their count in `PRAGMA user_version`. So **the list is in the order of the merges, not of the file numbers**: the part that merges second appends its file at the end. Part 5 merged first (merge M1), so the list is 0001, 0002, 0003, 0004, then 0005, and `SCHEMA_VERSION` is 5. A store that ran four files has run 0004, and runs 0005 next. No change of the runner. P4.0 appends 0005 (21.2); the lead checks the order at each of the two merges (section 22).
2. **No build of a part branch runs on a store that main will open.** `user_version` 4 means 0004 on main (part 5 merged first), and 0005 on a part 4 branch built before M1: a store that ran one branch and then main would skip one file and run the other again. Test engines and pilots of a branch use their own root (CONTRACTS.md: each engine has its own root). The writer took this line of the checker's two options (finding 26), not a check in the runner, because it changes no code; the lead can still choose the check.
3. A migration file that ran is never changed (CONTRACTS-2.md).
4. No column holds a secret.

### 4.2 Rules

1. `mcp_server.command` and `env_names` are JSON lists of texts. `transport` and `auth` are the lower-case names of the enums without the prefix (`stdio`, `http`; `none`, `header`, `oauth`).
2. `mcp_tool` holds the tools of the last successful `tools/list` of a server, in its order, at most `MCP_SERVER_TOOLS_MAX`. The engine replaces the rows of a server in one transaction after each list (`hub_name` from `tools::assign_hub_names`, 5.1 rule 4). A server that is not connected keeps its rows: the panel shows them as not offered (10.4).
3. `tool_state`: no row means the default (10.2). `set_tool_state` with `INHERIT` removes the row. The row of a workspace has the `organization_id` of that workspace. A workspace that is deleted (part 6, `delete_workspace`) loses its rows in the same transaction: `Store::delete_workspace_rows` in `engine/store/src/workspaces.rs` gets `DELETE FROM tool_state WHERE workspace_id = ?1`, and `engine/work/src/archive.rs` calls `ToolMemory::remove_workspace` right after `delete_workspace_rows` (both card E419). A key of a server that is removed: the engine removes every row whose key is `server:<name>` or starts with `hub:<name>__` in the transaction of `remove_mcp_server`. A server whose origin or program changed (6.1) has every `always` row of its `hub:<name>__` keys set back to `on` in the transaction of `upsert_mcp_server`. A hub name that leaves its tool (`replace_mcp_tools`: no new row has the same `tool` and `hub_name`, 5.1 rule 4) has every `always` row of its key `hub:<hub name>` set back to `on` in the same transaction. A reset row gets `changed_ms` of the reset when the call has a time (`upsert_mcp_server`). A rename whose new key a row already holds (written for a name that no server had) keeps the row of the renamed server. **"Starts with `hub:<name>__`" is a compare of the prefix** (`substr(key, 1, length(?1)) = ?1`), never `LIKE`: in SQLite `LIKE` the `_` matches any one character, so `'hub:ghes__x' LIKE 'hub:gh' || '__%'` is true. The existing tests already hold such a pair (`notion` and `notionab` in `e401_rename_server_renames_keys`, `e401_reset_always_of_a_server`, `e401_remove_server_cascades_tools_and_keys`).
4. `agent_tools`: one row for each family that reported. Claude: replaced at each `session_started` of a Claude chat whose list is not the same as the row (10.3). Codex and OpenCode never write a row: their lists are fixed in 10.3.
5. `subagent.tools` is a JSON list of built-in tool names of its family. `'[]'` means all of them.
6. `device_tool`: one row for each device that called `register_device`. `seen_ms` is written when the device subscribes to its `device` stream and when that subscription ends.
7. `chat.parent_chat_id` is written once, by `run_agent` (section 13), and never changes. A nested chat is in the same workspace as its parent, so both rows go with the workspace (part 6). `ChatRow` gets **no** new field (a test of part 6, `engine/store/tests/e47_usage_query.rs`, builds a `ChatRow` with every field): the column is read and written by `Store::parent_chat_id`, `Store::parent_chat_ids` and `Store::set_parent_chat_id` (card E402).
8. **Reads for the hub: `ToolMemory`.** A `tools/list` and a `tools/call` read the tool list of the chat from memory, never from SQLite in the call. Reason: an agent lists tools at each process start, and 20 processes can start at once (`AGENT_PROCESSES_MAX`). The one owner of that memory is `ToolMemory` in `engine/work/src/tool_memory.rs` (card E420, signatures in 21.2): the servers with their state, the `mcp_tool` rows, the `tool_state` rows, the devices, the agents of the registry, and the last built-in list of each chat (10.3). It is loaded at its first use by `Engine::tool_memory()` (P4.0, real), which also gives it the agents (`set_agents`; before part 5 only `claude`, "Claude Code"). The writers: E410 (servers, their tools and states, and every tool state after a rename, a remove, a reset of `always` rows or a new tool list), E411 (the `always` row of "Always"), E412 (tool states), E413 (the built-in list of a chat), E415a (devices), E419 (`remove_workspace` after the delete of a workspace).
   **The order and the lock.** A writer first gets `let memory = self.tool_memory().await?;`, then, inside one `self.store(|s| { … })`, writes the store and calls the method of `memory` for the same change, so a reader never sees a row that the store does not hold. Never call `self.tool_memory()` inside `self.store(|s| …)`: the store lock is a `std::sync::Mutex`, a closure cannot `.await`, and the first (lazy) load takes the same lock, so it would wait for ever. A change that touches many keys (a rename, a remove, a reset, tools that left) calls `memory.set_tool_states(s.tool_states()?)` in the same closure. The event comes after the closure, then the hook `Engine::tools_changed` (10.6 rule 2). `ToolMemory` holds one `std::sync::RwLock`; a reader (`input_for`) takes only that lock, so the two locks never wait for each other.
   **The built-in list of a chat** lives in memory only: after a restart a Claude chat falls back to the `agent_tools` row of `claude` until its next `session_started` (10.3). The map of chats is never shrunk: one short list for each chat that started since the engine started, which is accepted.

## 5. The hub

### 5.1 Hub names

An outside tool is offered as `<server>__<tool>`: the name of the server, two underscores, the cleaned name of the tool. The rule fits every agent: Claude and Codex name a tool `mcp__bastion__<hub name>`, OpenCode `bastion_<hub name>`, and the strictest of these, the model APIs behind them, take a tool name of 1 to 64 characters of `A-Z`, `a-z`, `0-9`, `_` and `-` (not checked against each vendor here; it is the rule that the OpenAI and Anthropic APIs gave in their docs, from memory). `mcp__bastion__` is 14 characters, so a hub name is at most `HUB_NAME_MAX` (50).

1. **Clean.** Each character of the tool name that is not `A-Z`, `a-z`, `0-9`, `_` or `-` becomes `_`. An empty name stays empty and the tool is left out (step 4).
2. **Join.** `<server name>__<cleaned>`. The server name is 1 to `MCP_SERVER_NAME_MAX` (24) characters of `a-z`, `0-9` and `-` (6.1), so it holds no `_`, and the first `__` of a hub name always ends the server name: two servers never clash.
3. **Cut.** A joined name longer than `HUB_NAME_MAX`: its first 41 characters, `_`, and the first 8 hex characters (lower case) of the SHA-256 of the tool name as the server gave it. 41 + 1 + 8 = 50.
4. **Clash in one server, and a name that stays.** At each list of a server, the engine first gives each tool whose name (as the server gives it) had a row in `mcp_tool` before its old `hub_name`, and puts those names into `taken`. Then it takes the other tools in the order of the list. A hub name that is in `taken`: the tool gets the form of step 3 even when it is short (its first 41 characters, or all of it, `_`, the 8 hex characters). Still taken, or an empty name: the tool is left out of the hub, logged with the server name and its place in the list, and shown in the panel with `offered` false and the text "Its name clashes with another tool of this server." or "It has no name.". Reason: the clash rule depends on the order, and a server can change its order; a row `hub:srv__x_y = always` must never move to another tool. For the same reason, a hub name that leaves its tool (no tool of the new list with the same name, as the server gives it, has that hub name; for example `x.y` leaves and `x_y` takes `srv__x_y`) has its `always` rows set back to `on` in the transaction of `replace_mcp_tools` (4.2 rule 3): a later tool that gets the name does not inherit the "Always" of the old one (`e401_tool_that_leaves_loses_always`).
5. The engine tools have names with no `__` (`workspace_info`, `run_agent`, `device_run`), so they never clash with an outside tool. `bastion` is not allowed as a server name (6.1).
6. The functions are `tools::hub_name(server: &str, tool: &str, taken: &HashSet<String>) -> Option<String>` (one name, steps 1 to 4) and `tools::assign_hub_names(server: &str, tools: &[String], before: &HashMap<String, String>) -> Vec<Option<String>>` (the whole list of rule 4; `before` maps a tool name to its old hub name), in card E403. Both pure. `mcp_tool.hub_name` stores the result. A rename of the server changes the first part of every hub name and of every key (6.1); the part after `__` stays.

### 5.2 `tools/list` of a chat

The hub answers `tools/list` with the tools of the chat that are offered (10.4: state `ON` or `ALWAYS`, not `offered` false in `offered_hub_tools`), in the order of 10.4. **The connection of a server does not count:** the known tools (the `mcp_tool` rows) of a server that is enabled are offered whatever its state (`CONNECTING`, `READY`, `NEEDS_LOGIN`, `FAILED`); a call while it is not `READY` gets the text of 6.5 rule 2. Only a server that is off (`enabled` false) is not offered. The panel still shows such rows with `offered` false and "The server is not connected." (10.4 rule 3), for the look. Reason: the offered names are a part of the digest of 10.6; with the connection in them, a process that started while `npx` was still starting a server would never get its tools (no event comes when the server becomes `READY` with the list it had), and a server that fails and retries would restart every live process at each unrelated change. The order of 10.4: the engine tools, then the outside tools by server name and their place in the server's list. Each tool:

```
{"name":<hub name>,"description":<text>,"inputSchema":<schema>}
{"name":<hub name>,"description":<text>,"inputSchema":<schema>,"annotations":{"readOnlyHint":true}}     a tool that only reads
```

- `description`: the one of the server, cut at `HUB_DESCRIPTION_MAX_BYTES` at a character border. For an outside tool the engine puts `[<server name>] ` in front, so the agent knows where a tool comes from.
- `inputSchema`: the one of the server, as it gave it. A tool whose schema is not a JSON object, or is above `MCP_TOOL_SCHEMA_MAX_BYTES`, is not offered ("Its input schema is too large." / "Its input schema is not valid.").
- `annotations`: **only a hub tool that only reads says `readOnlyHint` true** (the owner's order of 16 Nov, card E417): `workspace_info`, and an outside tool whose own server said `readOnlyHint` true (kept in `mcp_tool.read_only`, carried by `ToolMemory` into `HubTool.read_only`). `run_agent`, `device_run` and every other outside tool have no `annotations` member. Reason: Codex runs a tool that carries the hint with no question of its own (CONTRACTS-5.md section 23, finding 33: the recording `hub-readonly`), so the hint says that the tool changes nothing, and a tool of the hub that can change something must never say it. Codex asks before each tool without the hint (CONTRACTS-5.md 5.8, an approval card of 9.2). The engine's own question (section 9) and the card of the device (section 14) stay as they are: in a Codex chat one call can show two cards: Codex's, then the engine's (an outside tool or `run_agent` in state `ON`) or the device's (`device_run`). That is the price of the rule; the engine's question is the guard when Codex runs with no questions. The other annotations of the server are not passed.
- At most `HUB_TOOLS_MAX` tools. More: the last ones in the order above are not offered, with the text "Too many tools: turn some off." in the panel. Reason: the OpenAI API took at most 128 tools in one request (from memory, not checked), and the agent adds its own.
- The engine tools: `workspace_info` (CONTRACTS-3.md 16.4), `run_agent` (13.1), and `device_run` (14.3) when the host has at least one device in `device_tool`. A chat that is nested is never offered `run_agent` (section 13 rule 2).
- **Until card E417 merges, outside tools and `run_agent` go to chats of the family `claude` only.** A Codex or OpenCode chat (after part 5) shows them with `offered` false and "Bastion does not give this tool to this agent yet." (`ChatToolsInput.outside` false, 10.4). Reason: until E417 their decoders do not read the note `hub_approval`, so the card would not show and the call would wait for `HUB_APPROVAL_WAIT`. E417 sets `outside` true for them. `device_run` is offered to every family: its card is on the device.
- No paging. `capabilities` of `initialize` stays `{"tools":{}}`: the hub sends no `notifications/tools/list_changed`, because `bastion mcp` only answers requests. A change of the list reaches the agent at the next start of its process (10.6).

### 5.3 `tools/call`

The hub finds the tool by `params.name` in the list of 5.2 **built at the time of the call**:

| The name is | Then |
|---|---|
| `workspace_info` | As in part 3 |
| An outside tool that is offered | The engine question of section 9, then the call of 6.5 |
| `run_agent` | The engine question of section 9, then section 13 |
| `device_run` | Section 14 (the question is on the device) |
| A hub tool that is off, or not offered | The result `{"content":[{"type":"text","text":"This tool is off in Bastion."}],"isError":true}` (or the `why` of its row). Not an error of JSON-RPC: the agent must read it |
| Anything else | The error -32602 `unknown tool <name>`, as in part 3 |

`params.arguments` that is present and not a JSON object: the error -32602 `arguments must be an object`.

**A call that waits.** `hub::handle` and `HubContext` of part 3 stay exactly as they are, with their tests (`e40_`). Card E404 adds beside them `hub::step(message: &str, ctx: &HubContext, tools: &[HubTool]) -> HubStep` and `hub::call_reply(id: &Value, outcome: &CallOutcome) -> String` (signatures in 21.2). `HubTool` is one tool of the chat (hub name, description, schema, `HubToolKind`, `offered`, `why`, `asks`, and `read_only`, the mark of 5.2 that gives `readOnlyHint`; card E417), built by `tools::offered_hub_tools` (card E403). `HubStep` is `Reply(Option<String>)`, `Call { id, tool, arguments }` for a tool that the engine must run, or `Cancel { request_id }` for `notifications/cancelled`. `step` with only `workspace_info` in `tools` answers as `handle`, except the `annotations` of 5.2 and the -32602 `arguments must be an object` above, which `step` gives for every `tools/call` (`handle` of part 3 does not look at `arguments`, and stays as it is). The engine (`hub_call` in `chats/hub_upload.rs`, whose order P4.0 writes, 21.2) uses `step`, runs a `Call` (sections 9, 13, 14, 6.5), and makes the reply with `call_reply`. Both functions stay pure.

**Cancel.** `notifications/cancelled` with `params.requestId` of a call that waits: the engine stops that call. A call is known by its key `(Caller.connection, JSON-RPC id)`: the `bastion mcp` connection and the `id` of the agent. A cancel for a key that no call holds yet is kept (the last `HUB_CALLS_MAX` keys of each connection): a `hub_call` runs beside the later commands, so its cancel can reach the engine first. A call whose key was kept as cancelled gets no reply and does not run. The hub sends no reply for a cancelled request (MCP says so).

**Every call that waits ends** with the outcome of rule 5 of section 9 (the engine question), a `notifications/cancelled` to the outside server (6.5), an interrupt of the nested chat (13.2 rule 8), or the event `cancelled` to the device (14.3), when one of these comes first:

1. `notifications/cancelled` from the agent for its key;
2. the end of the turn of the chat (the `result` of the agent; the decoder then cancels every pending approval, CONTRACTS-3.md section 8 rule 5);
3. `interrupt_chat` of the chat, and a stop of its process;
4. the end of the `bastion mcp` connection of the call (`Upper::connection_closed`, 21.2).

Reason: Claude sending `notifications/cancelled` at an interrupt is not recorded. Without rules 2 to 4 a card left on a second device, or brought back by a reset, could run an outside tool after the owner stopped the turn.

### 5.4 The entry of each agent

The entry stays the one of CONTRACTS-3.md 16.3 and CONTRACTS-5.md section 14. What changes:

| Kind | Change | Why |
|---|---|---|
| `claude` | `--allowedTools mcp__bastion` in place of the list of read-only hub tools. The environment of the process gets `MCP_TOOL_TIMEOUT=<HUB_CALL_MAX, in ms>` (section 16: `RUN_AGENT_MAX + HUB_APPROVAL_WAIT + DEVICE_REPLY_MARGIN`) | Claude must never ask for a hub tool: the engine or the device asks (decision 4). A rule with the server name alone allows every tool of that server (Claude Code's permission docs; not checked by a run here). A call of `run_agent` can wait for the card and then for the nested turn; Claude's own limit for an MCP call is shorter (documented variable, its default not checked) |
| `codex` | One more flag: `-c mcp_servers.bastion.tool_timeout_sec=<HUB_CALL_MAX, in seconds>` | Codex stops an MCP call after 60 seconds by default (Codex config docs, from memory; not checked here). Part 5 file: section 22 |
| `acp` | Nothing: the stdio form of ACP has no time limit field | How long OpenCode waits for an MCP call is not checked (section 23) |

### 5.5 `bastion mcp` carries calls side by side

Part 3 carried one call at a time (CONTRACTS-3.md 16.1). A call of part 4 can wait many minutes, and Claude can call two tools of one server at once. So:

1. `hub_call` runs beside the later commands of its connection (CONTRACTS-3.md 11.1).
2. `bastion mcp` (`run` in `engine/cli/src/mcp.rs`, its signature unchanged) is **one loop** that waits at once for three things: the next line of stdin, the next frame of the engine (`Client::next`), and a ping timer of `PING_INTERVAL`. It sends with `Client::send_frame` of a frame that it encodes itself (`encode_client`), and keeps a map of the `command_id`s that wait, each with what to do with its result. No new client API: `Client::next` reads a channel, so it can be raced in `tokio::select!` without loss.
3. **A line** that parses as a JSON object with `"method":"tools/call"` and a member `id` is sent as `hub_call` at once, and the loop goes on reading stdin. When `HUB_CALLS_MAX` such calls wait already, the line is not sent: `bastion mcp` writes at once the line `{"jsonrpc":"2.0","id":<its id>,"error":{"code":-32000,"message":"too many tool calls at once"}}`. **Every other line** (`initialize`, `ping`, `tools/list`, a notification, a line that is not JSON) is sent, and stdin is not read again until its answer came; the frames of the engine and the ping timer are still served meanwhile. So the existing tests of card E40 keep their order, and `notifications/cancelled` and `ping` pass while calls wait. The loop never blocks on stdin while a result can come.
4. It writes each `reply` that is not empty as one line to its stdout when it comes. JSON-RPC matches an answer by its `id`, so a reply of a call can come after a later line's. Only the loop writes to stdout, one whole line at a time: two replies never mix.
5. The size rule of part 3 for a line holds for every line.
6. The ping: when nothing was sent for `PING_INTERVAL`, a `ping` frame goes out; its `pong` is dropped. Reason: the host closes a client that sends nothing for `PING_TIMEOUT`, and a call can wait many minutes.
7. The rest of 16.1 holds: no other output on stdout, errors on stderr, the end at the end of stdin (after the answers that wait came, at most `AGENT_STOP_WAIT`) and when the engine closes the connection (exit status 1).
8. **The tests of card E405** run `run` against a fake engine over an in-memory carrier: `tokio::net::UnixStream::pair()` and `bastion_net::local::split` on both sides, with `Client::over` on the side of `run`. The fake (`engine/cli/tests/support/fake_hub.rs`, written by P4.0) answers `hello` with `welcome`, and each `hub_call` after a delay and with a reply that the test gives for each JSON-RPC method and `id`, in any order. No real engine is needed before E419.

## 6. Outside servers

### 6.1 The entry

| Field | Rule (else `INVALID_ARGUMENT`) |
|---|---|
| `server_id` | A UUID v4 in lower case, made by the client |
| `name` | 1 to `MCP_SERVER_NAME_MAX` characters of `a-z`, `0-9` and `-`, the first a letter. Not `bastion`. Unique on the host (`ALREADY_EXISTS`). It can change: the hub names of its tools change with it, and its keys in `tool_state` are renamed in the same transaction |
| `transport` | `STDIO` or `HTTP`. It never changes (`FAILED_PRECONDITION`) |
| `command` | `STDIO`: 1 to `MCP_COMMAND_ARGS_MAX` texts, each 1 to `MCP_COMMAND_ARG_MAX_BYTES` bytes with no NUL, the first one not empty. `HTTP`: empty |
| `env_names` | `STDIO`: at most `MCP_ENV_MAX` names, each 1 to `MCP_ENV_NAME_MAX` characters of `A-Z`, `0-9` and `_`, the first not a digit, no name two times. `HTTP`: empty |
| `url` | `HTTP`: at most `MCP_URL_MAX_BYTES`; the scheme `https`, or `http` with the host `127.0.0.1`, `[::1]` or `localhost`; no user and password part; no fragment. `STDIO`: empty |
| `auth` | `STDIO`: `NONE`. `HTTP`: `NONE`, `HEADER` or `OAUTH` |
| `header_name` | `HEADER`: 1 to `MCP_HEADER_NAME_MAX` characters of the token set of HTTP, not one of `Host`, `Content-Type`, `Content-Length`, `Accept`, `Mcp-Session-Id`, `MCP-Protocol-Version` (no case). Else empty |
| `enabled` | Off: the engine stops the server and keeps its tools and secrets |

- **A server that points elsewhere loses its trust.** A new `auth`, or a new origin of `url` (scheme, host and port), removes the secrets `oauth`, `oauth-client` and `header`: a token and a header value are for one site. A new path or query of the same origin removes `oauth` and `oauth-client` only. A new `command[0]` removes every `env:` secret. A name that leaves `env_names` removes its secret `env:<NAME>`. A new origin of `url` or a new `command[0]` also sets every `always` row of the keys `hub:<name>__…` back to `on`, in the same transaction as the row (4.2 rule 3), and sends `tools_changed` (once for each organization that had such a row). The other secrets stay. Reason: the owner fixes a typo of a domain, or points the server at a test site; his token must not go there in the first request, and an "Always" given to the real site must not count for what is now behind the name.
- `upsert_mcp_server` answers at once with the state `CONNECTING` (or `OFF`), and the connection runs after the answer. A change of only `name` or `enabled` true to true does not connect again.
- **A new server is on in one organization.** At "Add", the app sends, after `upsert_mcp_server`, `set_tool_state { organization_id, "", "server:<name>", OFF }` for every organization but the one that the owner picked in the sheet (by default the organization of the open chat). Reason: a Personal chat that reads web pages must not get the work Notion, even with a card. The engine adds nothing: a new server with no row is `ON` (10.2). **An organization made after "Add"** has no row, so the server is `ON` there; this is accepted in part 4 (section 15): the owner turns it off in the "Tools" tab of the new organization. The engine still asks before each call that is not "Always" (section 9).

### 6.2 A stdio server

1. **The program.** `command[0]`, with the arguments after it, as process arguments, never a shell line. A first text with no `/` is looked up in the `PATH` of the environment below.
2. **The environment.** Only these variables of the engine: `HOME`, `USER`, `LOGNAME`, `SHELL`, `LANG`, `TMPDIR`; `PATH` is the one of the login shell of the user (rule 8); then each name of `env_names` with its secret (7.2). Reason: the engine's own environment can hold anything of the host, and a server gets only what the owner gave it. A name with no secret: the server does not start, the state is `FAILED` with "A secret is missing: env:<NAME>.", and no retry until `set_mcp_secret`.
3. **The folder** is `<root>/state/mcp/<server_id>/`, made with mode 0700. The process is the leader of its own process group. stdin and stdout are pipes.
4. **stderr** goes to `<root>/state/mcp/<server_id>/stderr.log` (mode 0600), never to the log of the engine and never to the app. It is read in lines; a line is cut at `AGENT_STDERR_LINE_MAX` bytes (the rest of it, up to its line end, is read and dropped), so a server that prints 1 GB with no line end holds no memory. Before a line is cut and written, each secret value of that server is replaced by `<secret>` in the text made of the last `SECRET_MAX_BYTES` bytes of the line before and this line, so a secret split by a line end or two writes is caught. The file moves to `stderr.log.1` (replacing an older one) when a write would take it above `MCP_STDERR_LOG_BYTES`. A secret that the server encodes (base64, split into parts, reversed) is not caught. Reason: a server can print its token.
5. **Lines.** One JSON-RPC message for each line, both ways. A line above `MCP_MESSAGE_MAX_BYTES` is dropped; the call it answers fails (6.5). Its `id` is not read, so every call that waits on that connection fails with it (`TooLarge`).
6. **One process for each server**, shared by every chat. The engine numbers its own requests; calls of several chats run side by side.
7. **Stop** (off, removed, a connection field changed, engine stop): the stop sequence of an agent (CONTRACTS-3.md 6.2: stdin closes, `AGENT_STOP_WAIT`, `SIGTERM` to the group, `AGENT_KILL_WAIT`, `SIGKILL`).
8. **The `PATH` of the login shell.** A lazy item of `Servers` (card E410): at the first start of a stdio server, the engine runs once `<login shell> -l -c 'printf "\n<marker>%s" "$PATH"'` (the login shell from the user database, as a terminal finds it, CONTRACTS.md 8.2; `<marker>` a fixed text of the module, for example `@@BASTION-PATH@@`), with stdin `/dev/null`, the environment of the engine with `HOME` set to `EngineOptions.home` and no `ZDOTDIR`, within `MCP_CONNECT_WAIT`, and keeps in memory the text after the **last** marker. A profile that prints something (a greeting, a warning) comes before the marker and is dropped. A shell that fails, times out, or prints no marker: the engine's own `PATH`, and a log line. Reason: an engine started by launchd has no `/opt/homebrew/bin`, and `npx` is there. The output of the shell is not logged. **Which files:** a login shell that is not interactive reads, for `zsh`, `/etc/zshenv`, `~/.zshenv`, `/etc/zprofile`, `~/.zprofile`, `/etc/zlogin`, `~/.zlogin` (not `~/.zshrc`); for `bash`, `/etc/profile` then the first of `~/.bash_profile`, `~/.bash_login`, `~/.profile`. So an `npx` that only `~/.zshrc` puts on the `PATH` (an `nvm` set up there) is not found: accepted in part 4; the owner then types the absolute path of `npx` in the sheet, or moves the line to `~/.zprofile`. The tests give the engine a temp home with their own `~/.zprofile`, `~/.bash_profile` and `~/.profile` (`e410_path_of_the_login_shell`), so they never read the profile of the owner of the Mac.

### 6.3 A Streamable HTTP server

For an explicitly ordered HEADER list, [ordered static HTTP credentials](CONTRACTS-mcp-header-keys.md) governs the first initialize, storage, requests and target changes. This leaves single-header behavior intact.

1. **Each message** is one `POST` to `url` with `Content-Type: application/json`, `Accept: application/json, text/event-stream`, `MCP-Protocol-Version: <the version of initialize>` (not on `initialize` itself), `Mcp-Session-Id` when the server gave one, and the login header: `HEADER`: `<header_name>: <secret>`; `OAUTH`: `Authorization: Bearer <access token>`.
2. **The answer.** `200` with `application/json`: one JSON-RPC message. `200` with `text/event-stream`: events, read until the answer with the `id` of the request; an event is its `data:` lines joined with a line end; an event with an `event:` other than `message` is skipped; `id:` and `retry:` are not used (no resume in part 4). A request of the server inside the stream is answered with a `POST` (`ping`: `{}`; any other: -32601). `202` for a notification. A body above `MCP_MESSAGE_MAX_BYTES` fails the call.
3. **Session.** `Mcp-Session-Id` of the answer to `initialize` is kept in memory. `404` with a session: the engine runs `initialize` again one time and sends the call again. At a stop: `DELETE` with the session, at most `MCP_CONNECT_WAIT`, an error only logged.
4. **401.** `OAUTH`: one refresh (8.4) and the call again one time; a second `401`, or a refresh that fails, gives `NEEDS_LOGIN`. `HEADER` and `NONE`: `FAILED` with "The server refused the login.".
5. **Redirects are not followed**: a `3xx` is `FAILED` with "The server answered with a redirect.". Reason: a redirect would send the login header to another place.
6. **TLS.** `rustls` with the roots of the system (`rustls-native-certs`): the trust settings of the system on macOS (read through `security-framework`, a crate of `rustls-native-certs`), the files of the system on Linux. This reads certificates only, never a secret. No client certificate. HTTP/1.1 only.
7. **No `GET` stream** in part 4: the engine needs no message of the server outside an answer. `notifications/tools/list_changed` inside an answer is read (6.4 rule 5).
8. **Time.** A connect and TLS within `MCP_CONNECT_WAIT`; an answer within `MCP_CALL_MAX`. Both are arguments of the transport (`HttpTransport::new(…, waits)`), so a test sets short ones (16.1).
9. **Errors hold no secret and no query.** `HttpError` and `OAuthError` (card E408) hold the origin and the path of a URL, never its query, never a header value, never a body. Their `Display` and `Debug` follow the same rule. Test: `e407_errors_have_no_query`.

### 6.4 The connection and its states

1. **Handshake**, both transports: `initialize` with `{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"bastion","version":<build>}}`, its answer within `MCP_CONNECT_WAIT`, then `notifications/initialized`, then `tools/list` page by page (`cursor`) until no `nextCursor`, each page within `MCP_CONNECT_WAIT`, at most `MCP_SERVER_TOOLS_MAX` tools (the rest is dropped and logged). Then the rows of `mcp_tool` (4.2 rule 2), the state `READY`, and `tools_changed` when the list differs.
2. The engine offers no client capability: no roots, no sampling, no elicitation. A request of the server: `ping` gets `{}`, any other gets -32601.
3. **States.** `OFF` while `enabled` is false. `CONNECTING` during the handshake. `READY`. `NEEDS_LOGIN`: `OAUTH` with no token, or a refresh that failed. `FAILED`, with `error` (section 18).
4. **Retry.** From `FAILED` the engine connects again after `MCP_RETRY_FIRST`, then doubles the wait up to `MCP_RETRY_MAX` (`Retry::new(first, max)` in `mcp_servers.rs`, so a test sets short ones). `READY` sets the wait back. A stdio process that ends while `READY` is `FAILED` with "The server stopped.". No retry from `NEEDS_LOGIN`, or from a missing secret: `finish_mcp_login`, `set_mcp_secret` and `reconnect_mcp_server` connect at once.
5. `notifications/tools/list_changed`: the engine lists the tools again (rule 1, without `initialize`).
6. **Start of the engine.** It connects each enabled server after it listens, beside the rest: a slow server never holds the start.

### 6.5 A call of an outside tool

1. After the engine question (section 9): `tools/call` with `name` = the tool name **as the server gave it** and `arguments` as the agent gave them (an empty object when missing).
2. A server that is not `READY`: no call; the result is an error for the agent: "The server <name> is not connected now.".
3. No answer within `MCP_CALL_MAX` (`McpClient::call(…, wait)` takes the wait as an argument): the engine sends `notifications/cancelled` to the server, and the agent gets "The server <name> did not answer in <n> seconds.".
4. **The result** of the server is passed as it came (`content`, `isError`, `structuredContent`) when the reply fits in `HUB_RESULT_MAX_BYTES`. Else the engine keeps the text blocks of `content` in order until the budget, cuts the last one at a character border, drops the other blocks and `structuredContent`, and adds one text block `[Bastion cut this result: <n> bytes left out]`, where `<n>` is the bytes of text not kept plus the JSON bytes of each dropped block that is not text and of `structuredContent`. `isError` stays.
5. A JSON-RPC error of the server: `isError` true with the text "<server name> answered with error <code>: <message>", the message cut at `EVENT_TEXT_MAX_BYTES`.
6. The log of the engine holds the chat, the hub name, the time and the outcome of each call, never its arguments or its result (ARCHITECTURE.md section 19, device tool: "no file content or secret goes to the log of the host").

## 7. The protected store (card E409, lead)

### 7.1 Where

One form on every host, macOS and Linux alike:

| What | Value |
|---|---|
| The folder | `<root>/state/secrets/`, mode 0700. Made by `SecretStore::open` when it is missing; a folder with another mode is set to 0700, and that is logged |
| The file | `<root>/state/secrets/secrets.json`, mode 0600 |
| Its form | `{"version":1,"secrets":{"<server_id>/<slot>":"<value>",…}}` |
| A write | The whole file goes to a new file `secrets.json.new` in the same folder, made with mode 0600 from its creation (never a `chmod` after), written, synced, then renamed over `secrets.json`; then the folder is synced. One write at a time (a lock in the store) |

- Each engine has its own root, so the stable and the test engine of one user never share a file.
- **Not a boundary against an agent of the same user.** The file is readable by every process of the user who runs the engine, agents included: an agent that runs `cat` on it reads every secret. The modes keep out the other users of the machine only. This is the last row of the table of ARCHITECTURE.md section 11, on macOS too. The rule "no command and no tool returns a secret" (7.4) still holds: an agent gets a secret only by reading the file itself.
- **Why no Keychain in part 4.** The engine is signed ad hoc, so each build is a new program for the Keychain: a Keychain item made by one build cannot be read by the next one without a click on a dialog of macOS, and the host has no one at its screen. The Keychain comes when the engine has a stable signing identity (a later part); then only `SecretStore` changes, behind the same API (decision W17).
- File reads and writes block: the engine makes them in `tokio::task::spawn_blocking` (AGENTS.md rule 9).

### 7.2 Slots

| Slot | For | Written by |
|---|---|---|
| `env:<NAME>` | `STDIO`, a name of `env_names` | `set_mcp_secret` |
| `header` | `HTTP` with `HEADER` | `set_mcp_secret` |
| `oauth` | `HTTP` with `OAUTH`: `{"access_token":…,"refresh_token":…,"expires_at_ms":…,"scope":…}` | The engine (8.3, 8.4). `set_mcp_secret` takes it only with an empty value: the owner logs out |
| `oauth-client` | `HTTP` with `OAUTH`: `{"client_id":…,"client_secret":…}` from the registration (8.1) | The engine only. `set_mcp_secret` refuses it |

A value is at most `SECRET_MAX_BYTES`, UTF-8, with no NUL. An empty value removes the slot. `set_mcp_secret` of a slot of a running server connects it again (the new value counts at once).

### 7.3 The API

`engine/work/src/secrets.rs`. `Secret` is defined in `engine/core/src/secret.rs` by P4.0 (21.2), because `net` holds secrets too, and `secrets.rs` re-exports it:

```rust
/// A secret value. Its Debug prints `Secret(<n> bytes)`. No Display, no Serialize.
/// In `bastion_core`; `pub use bastion_core::Secret;` here.
pub struct Secret(String);
impl Secret {
    pub fn new(value: String) -> Secret;
    /// The only way to the value. Called only where the value is used:
    /// the environment of a stdio server, the header of a request, the
    /// body of a token request.
    pub fn expose(&self) -> &str;
}

pub struct SecretStore { _private: () }
impl SecretStore {
    /// Makes `state/secrets/` (mode 0700) when it is missing, and reads
    /// `secrets.json` into memory; no file is an empty store. A file that
    /// does not parse: the store opens anyway, logs `SecretError::Corrupt`,
    /// keeps the file as it is, holds no secret (each server that needs one
    /// is `FAILED` with "A secret is missing: <slot>."), and refuses every
    /// later `put`, `remove` and `remove_server` with `SecretError::Corrupt`,
    /// so a write never replaces a file that held secrets. Only an error of
    /// the folder itself (it cannot be made or set to 0700) is an `Err`.
    pub async fn open(paths: &Paths) -> Result<SecretStore, SecretError>;
    pub async fn put(&self, server_id: &str, slot: &str, value: &Secret) -> Result<(), SecretError>;
    pub async fn get(&self, server_id: &str, slot: &str) -> Result<Option<Secret>, SecretError>;
    pub async fn remove(&self, server_id: &str, slot: &str) -> Result<(), SecretError>;
    /// Every slot of the server.
    pub async fn remove_server(&self, server_id: &str) -> Result<(), SecretError>;
    /// The slots of the server that hold a value, from memory: `McpServer.secrets_set`.
    pub fn slots(&self, server_id: &str) -> Vec<String>;
    /// True when the file did not parse at `open`.
    pub fn is_corrupt(&self) -> bool;
}

#[derive(Debug, thiserror::Error)]
pub enum SecretError {
    #[error("the secrets file: {0}")] Io(#[from] std::io::Error),
    #[error("The secrets file of the engine does not parse. Run `bastion doctor` on the host.")] Corrupt,
}
```

No error, no log line and no `Debug` holds a value.

**A file that does not parse** (the lead's answer of round 3). `set_mcp_secret`, and every write of the engine itself (the token of `finish_mcp_login`, a refresh, the `oauth-client` of a registration), is refused with `FAILED_PRECONDITION` and the fixed text of `SecretError::Corrupt`: "The secrets file of the engine does not parse. Run `bastion doctor` on the host.". A refresh that cannot write its new token gives `NEEDS_LOGIN`. The doctor check `secrets` fails (17). The owner moves the file away by hand; the next start of the engine has an empty store.

### 7.4 Never back

1. No command reads a secret. No field of the schema that the host sends holds one (`McpServer.secrets_set` names slots).
2. A secret is never in the store, a journal, a note, an event, the log of the engine, `stderr.log` (6.2 rule 4), a command line (the environment of a stdio server, never its arguments), a card or a test fixture.
3. A value goes to exactly three places: the environment of its stdio server, the header of a request to its URL, the body of a token request to the token endpoint of its login.
4. **The test that proves it** (`e419_secret_never_leaves`, card E419, because it needs the commands, the hub and the server manager joined): an engine on a temp root (`Engine::start_with_waits`, 16.1), a stdio test server (`engine/work/tests/support/mcp_echo.py`, made by P4.0, with no secret in it) and an HTTP test server on `127.0.0.1:0`. The test adds both servers with `upsert_mcp_server`, sets a random marker as `env:TOKEN` and as `header` with `set_mcp_secret`, sets `hub:<name>__echo` to `ALWAYS` for both (so that no card is needed), calls one tool of each through `hub_call` (the servers answer `ok` when they got the marker, and the stdio one also prints the marker to its stderr), runs `list_chat_tools`, subscribes to `host` and to the `session:` stream, and stops the engine. Then it reads every byte that the client got, every file under the root but those in `state/secrets/` (the store with its WAL, the journals, the logs, `stderr.log`), and the arguments of the server process: the marker is in none of them, and both tools said `ok`.
5. `e409_secret_debug_hides`: `format!("{:?}", Secret::new(..))` and the `Debug` of each `SecretError` do not hold the value. `e419_set_secret_debug_hides_value`: the `Debug` of a `pb::Command` that holds a `SetMcpSecret`, and the result of a `set_mcp_secret` that is refused (from the device `cli`; with a bad slot), do not hold the value.
6. `e409_file_mode_is_0600` and `e409_folder_mode_is_0700`: after a `put`, the file is 0600 and the folder 0700; `secrets.json.new` is gone; a folder made 0755 before `open` is 0700 after it. `e409_corrupt_file_refuses_writes`: a file of `{` opens, holds no slot, refuses `put` with `Corrupt`, and is byte for byte the same after.

## 8. The OAuth login (card E408, lead)

The browser step runs on the Mac in front of the owner. The engine on the host makes the URL and keeps the PKCE verifier. Rules from the MCP authorization spec of 2025-06-18, RFC 9728, RFC 8414, RFC 7591, RFC 7636 and RFC 8707 (read from memory, not checked against the texts here).

**Notion, as the lead checked it on 13 Nov 2026** (the server of done-when 1; the tests of E408 replay this shape):

| Step | What `https://mcp.notion.com/mcp` gives |
|---|---|
| A `POST` with no token | `401` with `WWW-Authenticate: Bearer realm="OAuth", resource_metadata="https://mcp.notion.com/.well-known/oauth-protected-resource/mcp", scope="default"` |
| That document | `resource` `https://mcp.notion.com/mcp`; authorization server `https://mcp.notion.com` |
| The issuer's metadata | `registration_endpoint` `/register`; `code_challenge_methods_supported` `["S256"]`; `token_endpoint_auth_methods_supported` holds `none`; the grants `authorization_code` and `refresh_token` |
| The redirect | A loopback redirect with any port is not checked: the registration takes the port of each login (W10) |

So 8.1 takes the path of rule 1 (`WWW-Authenticate`), rule 2 matches, rule 4 finds the issuer at `https://mcp.notion.com/.well-known/oauth-authorization-server` (an issuer with no path), and rule 5 registers with `token_endpoint_auth_method` `none`. The `scope` member of `WWW-Authenticate` (`default`) is the scope of the login (8.1 rule 2).

### 8.1 Discovery and registration (in `begin_mcp_login`)

Each HTTP request of this section: within `MCP_CONNECT_WAIT`, a body of at most `OAUTH_BODY_MAX_BYTES`, no redirect followed, an `https` URL. An `http` URL on loopback (`127.0.0.1`, `[::1]`, `localhost`) is allowed only when the server URL itself is such a loopback `http` URL (a test server, or a server on the host): a remote server must never make the engine `POST` to a local service of the host. For the same reason, when the server URL is not loopback `http`, a URL whose host is on loopback (`localhost`, a name that ends in `.localhost`, `127.0.0.0/8`, `::1`) is refused whatever its scheme. A failure is `TOOL_FAILED` with the fixed text of section 18 for that step; the cause goes to the log of the engine.

1. **The resource.** A `POST` of `initialize` to `url` with no token. A `401` whose `WWW-Authenticate` has `resource_metadata="<url>"` names the metadata. Else the engine tries `<origin>/.well-known/oauth-protected-resource<path of url>`, then `<origin>/.well-known/oauth-protected-resource`.
2. **The resource metadata.** Its `resource` must be the server URL without its query (scheme and host in lower case, no fragment, no trailing `/` compared): else "The login data of the server does not match its URL.". `authorization_servers[0]` is the issuer. The scope of the login: the `scope` of the `WWW-Authenticate` of rule 1, when it had one; else `scopes_supported`, when present; else no scope. Reason: the `401` names what this resource needs; `scopes_supported` lists all it knows.
3. **No resource metadata** (an older server): the issuer is the origin of `url`.
4. **The issuer's metadata.** For an issuer with a path `/p`: `<origin>/.well-known/oauth-authorization-server/p`, then `<origin>/.well-known/openid-configuration/p`, then `<issuer>/.well-known/openid-configuration`. With no path: `<origin>/.well-known/oauth-authorization-server`, then `<origin>/.well-known/openid-configuration`. The first answer `200` counts. Its `issuer` must equal the issuer that the engine used to build the URL (RFC 8414 section 3.3), else "The login data of the server does not match its URL.". It must have `authorization_endpoint` and `token_endpoint` (https, or loopback `http` under the rule above), and `code_challenge_methods_supported` must hold `S256`.
5. **Registration**, when the secret `oauth-client` is missing, or `mcp_server.oauth_issuer` or `oauth_redirect_uri` is not this issuer and `http://127.0.0.1:<redirect_port>/callback`: a `POST` of `{"client_name":"Bastion","redirect_uris":["http://127.0.0.1:<redirect_port>/callback"],"grant_types":["authorization_code","refresh_token"],"response_types":["code"],"token_endpoint_auth_method":"none"}` to `registration_endpoint`. The answer (`201` or `200`) gives `client_id` and maybe `client_secret`. **The new client is kept in the flow, in memory only**; it goes into `oauth-client`, and the issuer and the redirect URI into the two columns, only at a successful `finish_mcp_login` (8.3 rule 4), together with the token. Reason: the redirect port changes at each login, so a login that the owner leaves would otherwise replace the client whose refresh token still works, and the next refresh would fail. No `registration_endpoint`: "This server needs a client ID that Bastion cannot register.". Such a server is not supported in part 4 (the lead's answer of round 3); a client ID typed by the owner is later work.

### 8.2 The flow

1. The verifier: 32 random bytes in base64url with no padding (43 characters). The challenge: base64url of its SHA-256. `state`: 32 random bytes as 64 hex characters. `flow_id`: a UUID v4.
2. The flow is kept in memory only (`Flows::new(wait)`, the engine passes `OAUTH_LOGIN_WAIT`), until `expires_ms` = now + the wait. It holds the verifier, `state`, the issuer's endpoints, the resource, the scope, and the client (new or old). A new flow of a server replaces its older one. At most `OAUTH_FLOWS_MAX` flows: one more replaces the oldest. A restart of the engine forgets every flow.
3. `authorize_url` = `authorization_endpoint` with these query members, each percent-encoded: `response_type=code`, `client_id`, `redirect_uri`, `code_challenge`, `code_challenge_method=S256`, `state`, `resource` (the server URL without its query: a query can hold a token, and the authorization server and the browser history must not get it), and `scope` (the scope of 8.1 rule 2, its words joined with a space) when there is one.

### 8.3 The finish

1. The flow must exist, be of this server and not be expired: else `NOT_FOUND`. `state` must be the one of the flow (compared in constant time): else `INVALID_ARGUMENT`, and the flow stays.
2. `error` not empty: the flow ends; `TOOL_FAILED` with "The login page refused the login." The text of `error` goes to the log only.
3. The token request: a `POST` of a form to `token_endpoint`: `grant_type=authorization_code`, `code`, `redirect_uri`, `client_id`, `code_verifier`, `resource`, and `client_secret` when the registration gave one. The answer must have `access_token` and `token_type` `Bearer` (no case). `expires_at_ms` = now + `expires_in` seconds (no `expires_in`: 0, never refreshed early). The flow ends, whatever the answer.
4. The token goes into `oauth`; when the flow holds a new client, it goes into `oauth-client` and the issuer and the redirect URI into the two columns, in this order (store row, then secrets); the server connects (state `CONNECTING`); the result is the server. A login that is never finished changes nothing that was stored.

### 8.4 Refresh

1. Before a message to the server, when `expires_at_ms` is not 0 and is less than `OAUTH_REFRESH_EARLY` away, and after a `401` (6.3 rule 4).
2. A `POST` of `grant_type=refresh_token`, `refresh_token`, `client_id`, `resource` (and `client_secret`). In every request of section 8, `resource` is the server URL without its query. A new `refresh_token` in the answer replaces the old one.
3. One refresh at a time for a server: the other calls wait for it.
4. An answer `400` or `401`, or no refresh token: `oauth` is removed, the state is `NEEDS_LOGIN`. A network fault: `FAILED` (6.4 retry), and the token stays.

### 8.5 The catcher (card A404)

1. The app binds a TCP listener on `127.0.0.1` with a port that the system chooses, then sends `begin_mcp_login` with that port.
2. It reads `state` from the query of `authorize_url`, checks that the URL is `https` (or loopback `http` when the server URL is loopback `http`, as 8.1), and opens it in the default browser. Any other scheme: no open, and the sheet shows "The server gave a login page that Bastion does not open.".
3. It answers each request: `GET /callback` with the `state` of the flow: a short page "You can close this tab and go back to Bastion.", then it closes the listener and sends `finish_mcp_login` with `code`, `state` and `error` of the query. Another `state`: `400` and it keeps waiting. Another path or method: `404`. A request above `OAUTH_CATCHER_REQUEST_MAX_BYTES`: the connection is closed.
4. It closes by itself after its wait (`OAuthCatcher(wait:)`; the app passes `OAUTH_LOGIN_WAIT`, a test a short one). The wait counts from when the flow waits for the redirect (after the login page opens); a catcher whose port is not ready, or that no flow waits on, one wait after its port opens, closes then: its port is never open more than twice the wait. It holds at most 8 connections and 8 early redirects, and closes a connection that has not sent its request in 5 seconds (card A971, 20 Nov). One catcher at a time.
5. This is a loopback TCP port of the **app**, open only during one login. The rule "no loopback TCP port" (CONTRACTS.md 11.3) is a rule of the engine, and stays.

## 9. The engine asks before an outside tool and `run_agent` (card E411, lead)

1. **When.** A call of an outside tool or of `run_agent` whose state for the chat is `ON` (10.2). Not for `ALWAYS`, not for `workspace_info`, not for `device_run` (the device asks, section 14).
2. **The question.** The engine writes the note `hub_approval` into the journal of the chat: `request_id` (`hub-<UUID v4>`), `tool_name` (`mcp__bastion__<hub name>`), `title` (`<server name>: <tool name as the server gave it>`, or `Run another agent`), `description` (the tool's description), `input` (the arguments), `server` (the server name, or `bastion` for `run_agent`). The decoder makes `approval_requested` from it with `options` `ALLOW_ONCE`, `ALLOW_ALWAYS`, `DENY`, the field `server` set, `item_id` empty, the sizes of CONTRACTS-3.md 5.6, and the state `REQUIRES_ACTION` while it waits.
3. **The answer**, `answer_approval` with that `request_id`: the engine writes the note `approval` (the outcome, by `USER`), then goes on. No line goes to the agent: the answer is the result of the hub call.
   - `ALLOW_ONCE`: the call runs.
   - `ALLOW_ALWAYS`: the engine writes the row `tool_state` `hub:<hub name>` = `always` **at the scope of the row that decided the state** (10.2): the row of the workspace of the chat when there is one for that key, else the organization of the chat (workspace `''`). Then `ToolMemory::set_tool_state` in the same store closure (4.2 rule 8), `tools_changed` for that organization and workspace, the hook `Engine::tools_changed`, and the call runs. The panel shows it and can set it back. Reason: a workspace row `on` (the owner turned the tool off and on in the panel of that workspace) wins over the organization; an "Always" written there would change nothing, and the next call would ask again (`e411_always_over_a_workspace_on_row`). A `server:<name>` row never decides here: it is `OFF` (then the tool is not offered) or `ON`.
   - `DENY`: the result `isError` true, text "The owner denied this tool call." and, when `message` is not empty, a line end and the message.
   - `DENY_AND_STOP` (part 5): as `DENY`, and the turn is interrupted.
   - `ALLOW_SESSION`, and a `choice_id` (part 5) on an engine question: `INVALID_ARGUMENT`.
   - `ALLOW_ALWAYS` on a question of the agent (a `request_id` with no `hub-` prefix): `INVALID_ARGUMENT`. Part 3's `answer_approval` (`engine/work/src/chats.rs`) tells the two apart by the prefix **before** it writes any line to the agent; card E411 changes it.
4. **No answer** in `HUB_APPROVAL_WAIT` (from `Waits`, 16.1): the note `approval` with `EXPIRED` by `TIME_LIMIT`; the result `isError` true, "Nobody answered in <n> minutes. The tool did not run.".
5. **The end of a question that waits** (5.3, "Every call that waits ends"): a cancel of the agent, the end of the turn, `interrupt_chat`, or the end of the `bastion mcp` connection give the note `approval` with `CANCELLED` by `AGENT`; the call does not run, and no reply is written (the agent no longer waits, or its connection is gone). The end of the process: `EXPIRED` by `PROCESS_END`, as for every pending approval (CONTRACTS-3.md section 8 rules 5 and 6). An answer that comes after any of these changes nothing (`done`, CONTRACTS-3.md section 8 rule 4).
6. Several calls at once each get their card.
7. **The question of the agent.** Claude: none, `--allowedTools mcp__bastion` (5.4). OpenCode asks for no MCP tool (CONTRACTS-5.md section 14). Codex asks its own question before each hub tool without `readOnlyHint` (5.2): `run_agent`, `device_run` and each outside tool that its server did not mark read-only. So in a Codex chat such a call can show two cards: Codex's, then the engine's (an outside tool or `run_agent` in state `ON`) or the device's (`device_run`, section 14); the engine and the device still ask when Codex runs with no questions. Reason: Codex runs a tool that carries the hint with no question (CONTRACTS-5.md section 23, finding 33, the recording `hub-readonly`); the hint goes only on tools that only read (card E417, the owner's order of 16 Nov). Until E417 every hub tool said the hint, and this rule said "no second question".
8. CONTRACTS-3.md section 8 rule 7 holds: the engine never answers by itself. `ALWAYS` is an answer of the owner that the engine keeps.
9. The two new note kinds, `hub_approval` and `nested_run` (section 13), make events, so the Claude `DECODER_VERSION` grows by 1 (section 22). **Where the decoder reads them depends on the order of the merges.** Part 4 first: in `engine/agent/src/claude/decode.rs`, beside the other notes (card E411). Part 5 first (the case: merge M1): its skeleton S5 moved the notes out of the Claude decoder into a shared `notes_events.rs` (CONTRACTS-5.md section 25, S5), so E411 writes them there, and the `decoder_version` of each kind grows by 1. The lead fixes the path in E411's card at the start of its wave.

## 10. The tool profile

### 10.1 Keys

| Key | For | Example |
|---|---|---|
| `builtin:<family>:<name>` | A built-in tool, and for Claude an agent MCP tool, by the name that the agent gives | `builtin:claude:WebSearch`, `builtin:claude:mcp__github__create_issue`, `builtin:opencode:websearch` |
| `hub:<hub name>` | A hub tool | `hub:run_agent`, `hub:notion__search` |
| `server:<server name>` | Every tool of an outside server at once | `server:notion` |

A key is at most `TOOL_KEY_MAX_BYTES`. The `<name>` of a `builtin:` key is 1 or more characters of `A-Z`, `a-z`, `0-9`, `_` and `-`: Claude splits `--disallowedTools` at a comma or a space, so a name with one of these would turn off two tools. A name of the init frame that breaks this rule is not shown and gets no key (and is logged). `<family>` is `claude`, `codex` or `opencode`. A key of a tool that does not exist (yet) is allowed: the owner can turn off a tool before an agent reported it.

### 10.2 What holds for a chat

For the chat of workspace W of organization O:

1. `state(key)` is the row `(O, W, key)`, else the row `(O, '', key)`, else `ON`. `scope` is `WORKSPACE`, `ORGANIZATION` or `DEFAULT`.
2. An outside tool: when `state(server:<name>)` is `OFF`, the tool is `OFF` with the scope of that row. Else `state(hub:<hub name>)`.
3. `ALWAYS` is allowed only for the key of an outside tool and for `hub:run_agent` (the tools that ask). `server:` keys take `ON` and `OFF` only. `OFF` is refused for a locked key.
4. **Locked:** `hub:workspace_info` (the agent must know where it works; it changes nothing) and `builtin:codex:apply_patch` (no flag of Codex turns it off).

### 10.3 The built-in tools of each family

| Family | The list | Source |
|---|---|---|
| `claude` | `SessionStarted.tools` of the last `session_started` of this chat (the `tools` of the `system` `init` frame), without the names that start with `mcp__bastion__`. A chat that never started: the row `agent_tools` of `claude`. Then the names of `OFF` rows of `builtin:claude:` keys that are not in the list are added at the end, because a tool that `--disallowedTools` removed may no longer be reported, and the owner must be able to turn it on again | The D1 fixtures (`tests/fixtures/claude-stream/text.frames.jsonl`, `claude` 2.1.322) report 29 tools, among them `Bash`, `Edit`, `Read`, `Write`, `WebSearch`, `Task`; `mcp_servers` is empty there, so no agent MCP tool is in a fixture |
| `codex` | `shell`, `apply_patch`, `web_search`, `view_image`, `image_generation`, `browser_use`, `computer_use`, `sleep_tool`, `tool_suggest` | `codex features list` of `codex-cli` 0.153.4, run in this sandbox with a scratch `CODEX_HOME` (round 4; `codex --version` printed `codex-cli 0.153.4`): `shell_tool`, `unified_exec`, `view_image`, `image_generation`, `browser_use`, `browser_use_external`, `browser_use_full_cdp_access`, `in_app_browser`, `computer_use`, `sleep_tool`, `tool_suggest` and `multi_agent` are stable and on. `web_search` is the config key of Codex (not checked here). The adapter of part 5 reports no tools (CONTRACTS-5.md 6.2), so the list is fixed here. A row is one switch for the owner; 10.5 says which features each one turns off |
| `opencode` | `bash`, `read`, `edit`, `glob`, `grep`, `webfetch`, `task`, `todowrite`, `websearch`, `lsp`, `skill` | `opencode agent create --help` of `opencode` 1.18.28 in this sandbox. The ACP adapter reports no tools (CONTRACTS-5.md 8.3) |
| none (plain ACP) | No list. `builtin_known` false | |

`agent_tools` of `claude` is written when a `session_started` of a Claude chat brings a list that differs from the row (4.2 rule 4). The name of a Claude tool `mcp__<server>__<tool>` that is not `bastion` is an agent MCP tool of `<server>`.

### 10.4 The list of a chat (`list_chat_tools`, card E403)

The pure function `tools::chat_tools(input: &ChatToolsInput) -> ChatTools` makes `ChatTools` (signatures in 21.2). The engine fills the input from `ToolMemory` (4.2 rule 8): the family, the built-in list of 10.3, the rows of `tool_state` of O and W, the servers with their state and `mcp_tool` rows, the devices, the agents of the registry, whether the chat is nested, and `outside` (5.2: false for a family other than `claude` until E417).

1. **Order:** built-in tools in the order of the list; agent MCP tools by server, then name; the engine tools `workspace_info`, `run_agent`, `device_run`; outside tools by server name, then their place in the server's list.
2. **A row** (`ToolEntry`): `key` (empty for a tool left out of the hub, 5.1 rule 4: it has no hub name, so no key; it is then `locked`, `offered` false with its `why`, and the drawer shows no switch and no menu for it); `name` as the agent calls it (`WebSearch`; `mcp__bastion__notion__search` for Claude and Codex, `bastion_notion__search` for OpenCode); `origin`; `server`; `description` cut at `TOOL_DESCRIPTION_SHOW_BYTES`; `state` and `scope` of 10.2; `locked`; `asks` (an outside tool or `run_agent` in state `ON`); `offered` and `why`; `next_prompt`: true for built-in and agent MCP rows, and for a hub row (an engine tool, an outside tool, a `server:` row) whose state is `ON` or `ALWAYS`, because a tool turned on reaches the agent only with its next process (10.6). A hub row in state `OFF` has `next_prompt` false: it is refused at once (5.3).
3. **Not offered** (`offered` false, `why` of section 18): a server that is not `READY` ("The server is not connected.", or "The server is off." for a server that is not enabled); the name, schema and count rules of 5.1 and 5.2; `run_agent` in a nested chat; an outside tool or `run_agent` when `outside` is false. `device_run` with no device is not in the list at all. **The rows of the panel and the hub tools differ in one point:** `offered_hub_tools` does not look at the connection of a server (5.2): a tool of a server that is enabled but not `READY` is a `HubTool` with `offered` true, and its call gets the text of 6.5 rule 2. Only `OFF` (not enabled) leaves the tools of a server out of the hub.
4. Rows from the end are left out when the encoded `ChatTools` would pass `CHAT_TOOLS_MAX_BYTES`; then `cut` is true.

### 10.5 How each family gets it

| Family | Built-in tools that are `OFF` | Hub tools that are `OFF` |
|---|---|---|
| `claude` | `--disallowedTools <names joined with ",">`, after `--allowedTools` (left out with none). Checked: the flag is in `claude --help` | Left out of `tools/list`; a call is refused (5.3) |
| `codex` | `shell`: `-c features.shell_tool=false` **and** `-c features.unified_exec=false` (`unified_exec` gives the model a second command tool, `exec_command`); `web_search`: `-c web_search="disabled"`; `view_image`: `-c features.view_image=false`; `image_generation`: `-c features.image_generation=false`; `browser_use`: `-c features.browser_use=false`, `-c features.browser_use_external=false`, `-c features.browser_use_full_cdp_access=false` and `-c features.in_app_browser=false`; `computer_use`: `-c features.computer_use=false`; `sleep_tool`: `-c features.sleep_tool=false`; `tool_suggest`: `-c features.tool_suggest=false`. The feature names are from `codex features list` (0.153.4); that each flag removes its tool is not checked by a turn (section 23). E417 records one turn with `shell` off and checks that no `commandExecution` item comes | The same |
| `opencode` | In `OPENCODE_CONFIG_CONTENT` (CONTRACTS-5.md 7.1): `"<tool>":"deny"` in the top-level `permission` and in the `permission` of each agent entry, after `bash` and `edit` (so an `OFF` `bash` is `deny`, not `ask`). Not checked by a turn | The same |

### 10.6 When a change counts

1. **A call of a hub tool:** at once. The hub reads the state at each call (5.3).
2. **Everything else** (built-in tools, agent MCP tools, the hub list that the agent holds, sub-agents): from the next start of the agent process. The session manager keeps, for each live process, a digest of what 10.5 and 12.3 to 12.4 put on its command line and in its environment, **and of the sorted list of hub names that `tools/list` offers the chat** (5.2, `ToolMemory::offered_names`), so that a hub tool turned on, or a new tool of a server, also restarts the process, **and of those of them that say `readOnlyHint`** (`ToolMemory::read_only_names`; card E417, its check of 16 Nov, finding 2): Codex reads the hint at its start and runs a tool that carries it with no question, so a mark that changes (a server lists its tool again with another hint, or another tool takes the hub name, 5.1 rule 4) restarts the process too. It holds for every kind since E417: Claude, Codex and OpenCode (on its command line or in `OPENCODE_CONFIG_CONTENT`), and a plain ACP agent (its hub names). A start of Codex or ACP builds its tools beside the lock of the chat, while it runs its side commands, and the hook sees no process then: so the start makes the digest again under the lock, right after its process started, and when it differs the process is stale (the notice below), stops before its first prompt, and the next one starts with the tools of now (finding 1). The connection of a server is not in it (5.2): the digest changes only with what the owner changed, a new tool list, or a device that comes or goes. A hub tool turned off changes the digest too, and it is refused at once meanwhile (5.3). **The trigger** is the hook `Engine::tools_changed(&self, organization_id, workspace_id)` in `engine/work/src/chats.rs` (P4.0: a body that does nothing; card E413 writes it; an empty `organization_id` is every organization). Each writer calls it after its event, outside every store closure: E410 after each `tools_changed` it sends, E411 after "Always", E412 after `set_tool_state`, `upsert_subagent` and `remove_subagent`, E415a after a new device row and after `device_removed` (with `""`: `device_run` enters or leaves the list of every chat; a change of `connected` or of the name does not call it). Then each live process of that organization (or workspace) whose digest changed is stopped: an `IDLE` one at once, one in a turn at the end of that turn and before the next prompt of the queue (reason `stopped`, as `update_chat` with an empty model in CONTRACTS-3.md 11.1). The next prompt starts it again with `--resume` (or the native session of part 5). The engine writes one note `notice` with the level `info`: "The tools changed. They count from the next prompt.". Cost, accepted by the lead: with `--resume` the conversation stays, but the prompt cache of the vendor starts cold at that next turn.

## 11. The app (cards A401 to A408)

1. **The tools panel** is a drawer of design 15, `DrawerKind.tools` with the title "Tools", beside Files, Changes, Checks and Terminal. Its head: "Tools" and the name of the agent of the chat. Groups: "Built-in" (with a sub-head for each agent MCP server), "Bastion", then one group for each outside server with its state dot (`ok` for `READY`, `warn` for `CONNECTING` and `NEEDS_LOGIN`, `del` for `FAILED`, `faint` for `OFF`) and a switch for the whole server. A row: the name in `body`, the description on one line in `soft`, a switch; a lock mark for `locked`; for a row that asks, a small menu "Ask each time" / "Always"; a row with `offered` false in `mute` with its `why`. After a change of a row with `next_prompt`, the row says "Counts from the next prompt.". The colors and sizes come from `Theme` (design 15, `design/reference/SHEET.md`).
2. **Scope.** A switch in the panel writes the workspace of the chat. A row whose `scope` is `WORKSPACE` has the menu item "Use the setting of the organization" (`INHERIT`). The organization settings sheet (`OrganizationSettingsSheet`) gets a "Tools" tab with the same rows for the organization scope; it lists the keys of the last chat that the app read for that organization, plus the hub tools.
3. **When the app reads the list:** when the drawer opens; on `tools_changed` for the organization or workspace of the chat; on `mcp_server_upserted` and `mcp_server_removed`; on a `session_started` of the chat.
4. **The MCP servers sheet**, from the host menu: the list with state dots; "Add", "Edit", "Remove" (with a confirmation), "Reconnect", "Log in" (OAuth, 8.5), and the `error` text. The add sheet also has "On in": the organization where the new server is on (6.1, by default the organization of the open chat). The edit sheet: name; transport; for stdio the command line (split into arguments by `CommandSplit.split`: spaces, double and single quotes, backslash; never run by a shell) and the environment names, each with a secure field; for HTTP the URL, the login kind, the header name and a secure field. **A secure field is write-only:** after a save it shows "Set" (from `secrets_set`) and a "Replace" button, never a value. The app sends a value only in `set_mcp_secret`, never keeps it after the command, and never logs it.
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
| `model` | Empty, or a model name (13.2 rule 3: 1 to `SUBAGENT_MODEL_MAX_BYTES`, no space, no control character, not starting with `-`). `opencode`: `<provider>/<model>` (one `/` or more) |
| `tools` | At most `SUBAGENT_TOOLS_MAX` names. `opencode`: each a name of 10.3. `claude`: each of `A-Z`, `a-z`, `0-9`, `_` (the list of Claude is not fixed) |

At most `SUBAGENTS_MAX` for one organization and one family.

Two more rules for the family `opencode` (card E417, its check of 16 Nov, findings 3 and 4):
- `name` is not a built-in agent of OpenCode: `build`, `plan`, `general`, `explore` (`wire::BUILT_IN_AGENTS`). Reason: our entry takes the place of the agent of that name (12.4); a sub-agent `build` left OpenCode with the mode `plan` only, in every chat of the organization (a run of `opencode acp` 1.18.28).
- `description`, `prompt` and `model` hold no `{env:` and no `{file:`, in any case: the error is the text of section 18. Reason: OpenCode fills in `{env:NAME}` with a variable of its environment and `{file:path}` with a file of the host, also inside `OPENCODE_CONFIG_CONTENT` and after the JSON is read (a run of `opencode debug config` 1.18.28), so such a text would put a secret of the host into the model context of every OpenCode chat of the organization.

### 12.2 In the `host` stream

`HostSnapshot.subagents` and `subagent_upserted` carry each one with an empty `prompt`: a prompt can be long, and the snapshot must stay small. `read_subagent` gives the prompt; the editor reads it when the owner opens one.

### 12.3 Claude

The command line of a Claude chat gets `--agents <json>`, one line, with the sub-agents of family `claude` of the chat's organization:

```
{"<name>":{"description":<description>,"prompt":<prompt>,"model":<model>,"tools":[<tools>]},…}
```

`model` is left out when empty (the agent's default), `tools` when empty (all). Built with `serde_json`. Left out with no sub-agent. Checked: `claude --help` (version 2.1.6 in this sandbox) shows `--agents <json>` with the example `{"reviewer": {"description": "Reviews code", "prompt": "You are a code reviewer"}}`. The keys `model` and `tools` are those of Claude Code's sub-agent files (its docs, from memory; not checked by a run). When the JSON is above `SUBAGENTS_ARG_MAX_BYTES`, the flag is left out, and the note `notice` with the level `warning` says "The sub-agents are too large for one command line. They are off in this chat.". The limit is the same on every host: Linux refuses one argument or environment string above `MAX_ARG_STRLEN` (32 pages, 131,072 bytes) with `E2BIG` (from memory, not run here), and the behavior must not differ between a Mac and a Linux host. With `SUBAGENT_PROMPT_MAX_BYTES` at 6,144, 16 sub-agents fit unless JSON escapes double their prompts; then the notice shows.

**The proof that a sub-agent runs on its model:** its turn has a row of `usage_turn` (CONTRACTS-3.md section 9) whose `model` is the sub-agent's model (for an alias: a model whose name holds the alias), beside the row of the chat's model. Claude's `result` frame lists each model that the turn used (`modelUsage`).

### 12.4 OpenCode (needs part 5)

The variable `OPENCODE_CONFIG_CONTENT` of CONTRACTS-5.md 7.1 gets one entry in `agent` for each sub-agent of family `opencode`:

```
"<name>":{"mode":"subagent","description":…,"prompt":…,"model":…,"permission":{"bash":"ask","edit":"ask",…}}
```

`model` is left out when empty. The whole environment string `OPENCODE_CONFIG_CONTENT=<value>` with the sub-agent entries is at most `SUBAGENTS_ARG_MAX_BYTES` (the variable is one environment string, with the limit of 12.3, and the rest of the variable counts: the agents of the owner, `mcp`, `instructions`); above it every sub-agent entry is left out, with the same notice as 12.3. The name and the texts of a sub-agent follow the two rules of 12.1 for `opencode` (no built-in agent of OpenCode, no `{env:` and no `{file:`); a row stored before those rules that breaks one is left out of the variable, with a line in the log. `permission` holds the two `ask` rules of part 5, then `"<tool>":"deny"` for each built-in tool of 10.3 that is not in `tools` (when `tools` is not empty) and for each `OFF` tool of 10.5. A name that is also an agent of the owner's config: ours wins in a Bastion chat (the variable is the last layer, CONTRACTS-5.md 7.1). A warning in the editor about such a name needs the owner's agents from part 5 (`debug config`): not in part 4. The wildcard check of 7.1 runs for these entries too. Checked: `opencode agent create --help` has `--mode subagent`, `--model <provider/model>` and the permission names; the config keys `mode`, `description`, `prompt`, `model` are OpenCode's docs (from memory; not checked by a run). This changes a part 5 file (section 22).

### 12.5 Codex: not supported in part 4

Part 5 starts Codex with `-c features.multi_agent=false` (CONTRACTS-5.md 5.1), so a Codex chat has no sub-agent. Codex has the stable feature `multi_agent` (`codex features list`, 0.153.4), but how to give each sub-agent its model is not found (ARCHITECTURE.md section 19). The editor shows Codex as not supported; `run_agent` is the way to another model from a Codex chat.

### 12.6 When

A change counts from the next start of each process (10.6).

## 13. `run_agent` (card E414, lead)

### 13.1 The tool

```
{"name":"run_agent",
 "description":"Run another coding agent of Bastion in this workspace on one task, and get its last answer. It works in the same files. Agents: <id> (<name>), …",
 "inputSchema":{"type":"object","properties":{
   "agent":{"type":"string","description":"The ID of an agent, for example \"opencode\"."},
   "model":{"type":"string","description":"A model of that agent. Leave it out for its default."},
   "task":{"type":"string","description":"What the agent must do."}},
  "required":["agent","task"]}}
```

The list in the description is the registry of the host (CONTRACTS-5.md section 3; before part 5 only `claude`). Changed 25 Nov 2026: the list is the host's registry; every entry, Codex and OpenCode too.

### 13.2 The run

1. The engine question of section 9, unless `hub:run_agent` is `ALWAYS`.
2. **One level.** A nested chat is not offered `run_agent`; a call from one gets "A nested chat cannot start another agent.". Reason: no loop of agents that start agents.
3. `agent` must be an entry of the registry, else "No agent <agent>. Agents: <ids>.". `task`: 1 to `PROMPT_TEXT_MAX_BYTES`. `model`: empty, or a **model name**: 1 to `SUBAGENT_MODEL_MAX_BYTES` bytes, no space, no control character, and not starting with `-`; else "Not a model name: <model>." (the text cut at 64 bytes). Reason: the model goes onto the command line of the other agent (`--model <model>`), and it comes from an agent that may have read a prompt injection; `--dangerously-skip-permissions` must never reach a parser. How Claude's parser reads `--model -x` is not checked. The same rule holds for `model` of `create_chat` and `update_chat` (a change of CONTRACTS-3.md 11.1, 22.5). A model that the agent does not know fails the start of the nested chat (rule 9). The check is `bastion_agent::tools::is_model_name(model: &str) -> bool` (pure, card E403); card E414 calls it in `run_agent`, `create_chat` and `update_chat`, and card E412 in `check_subagent`.
4. **One nested run at a time for a workspace** (one worktree). A second call while one runs gets at once "Another agent runs in this workspace now. Try again when it ends.". No queue. The lock is in memory, taken before step 5 and given back at the end of the run.
5. The engine makes the nested chat as `create_chat` does, in the workspace of the calling chat: that `agent`, that `model`, the default account of the organization for that agent, `parent_chat_id` = the calling chat, and the title made from the first line of `task` as the title of a first prompt (CONTRACTS-3.md 3.1). `CHATS_MAX` counts: a full workspace gets "This workspace has too many chats.".
6. It writes the note `nested_run` (`chat_id`, `agent`, `model`, `title`) into the journal of the calling chat; the decoder makes the event `nested_run`. Then it sends the prompt (one text block: `task`) to the nested chat, as `send_prompt`.
7. It waits for the end of the first turn of the nested chat, at most `RUN_AGENT_MAX` (from `Waits`, 16.1), counted from the answer of the question. The questions of the nested agent are cards of the nested chat; the app notifies them as for any chat.
8. **Stop.** The call ends by one of the four ways of 5.3 ("Every call that waits ends": a cancel of the agent, the end of the turn of the calling chat, `interrupt_chat` of the calling chat or a stop of its process, the end of its `bastion mcp` connection), or `RUN_AGENT_MAX` passes: the engine interrupts the nested chat (`interrupt_chat` with `cancel_queued`) and gives back the lock of rule 4. For the time limit the result is "The agent did not end in <n> minutes. It was stopped. Its chat stays."; for the other ways no reply is written.
9. **The result.** A turn `COMPLETED`: the text of its last assistant text item, cut at `RUN_AGENT_RESULT_MAX_BYTES` with the line `[cut by Bastion]`, then a line end and `(chat: <title>)`; `isError` false. Any other end (a failed start, `FAILED`, `INTERRUPTED`): `isError` true, "The agent's turn ended: <status>. <the error or notice text>".
10. The nested chat stays, as a chat of the owner: he can read it, answer in it and go on. Its usage rows are its own.
11. **Tests before part 5** use the stand-in of `claude` that replays fixtures (`tests/claude-stream/replay_agent.py`, through `claude_path`): the nested chat is a second Claude chat.

## 14. The device tool (cards E415a and E415b lead, E416, A406 lead)

### 14.1 The path

```
agent on the host ──hub──▶ host engine ──`device` stream──▶ app of the device ──card──▶ owner
                                                                  │ Run
                     ◀── answer_device_run ◀── app ◀── run_device_command ◀── Local engine of the device
```

The host never reaches the Local engine of the device: the app holds both connections and decides.

### 14.2 Pairing (card E415a on the host, A406 on the device)

1. In the app of the device, the menu of a host has the switch "Let agents on <host> run commands on this Mac". Off by default.
2. On: the app sends `register_device { name }` on its connection to that host (the name of the Mac, which the owner can change in the same menu), then subscribes to `device`. The app keeps the switch for each host, in its host record (`HostRecord.deviceTool: DeviceToolSwitches?`, 21.3; `nil` is both off), and registers again at each connection (safe to repeat: it updates the name). `Connection.setDeviceTool(_:name:expectedHostID:)` does what this rule and rule 6 say at each connection (21.3). **Off: the app sends `unregister_device` at each connection to that host**, not only when the owner turns it off, so a registration that a lost connection left on the host goes.
3. `name`: 1 to `DEVICE_NAME_MAX` characters, no control character, unique on the host with no case (`ALREADY_EXISTS`). At most `DEVICES_MAX` devices on a host (`LIMIT_EXCEEDED`). The device is the `Caller.device_id` of the connection (CONTRACTS.md 11.2, 21.2): one Mac with two hosts is two registrations, and each host knows it by its own name. The local socket and the device `cli` are refused (`FAILED_PRECONDITION`).
4. Off: `unregister_device`. The host removes the row, ends every request of that device that waits (the agent gets "<name> turned the device tool off."), and ends its `device` stream (section 2). A revoked token (`bastion token revoke`) removes the row too, at the next start of the engine: `Engine::start_with` calls `forget_revoked_devices` (E415a) at each start, before the snapshot (P4.0 wrote the call, with a body that does nothing until E415a).
5. `connected` is true while the device holds a `device` subscription. The engine learns the end of it when the receiver of `DeviceSubscription.events` is dropped (`Sender::closed`), and then writes `seen_ms` and sends `device_upserted`.
6. **The app checks the host.** The app keys everything of the device tool (the switch, the allow list, the answers it keeps) by **its own host record ID** (the record of `HostStore`), never by what the host says. At each connection it compares `Welcome.host_id` with the `host_id` that the record saw first; another one: the app does not register, does not subscribe to `device`, shows "This host says it is another host. The device tool is off for it.", and logs it. Reason: a host that was taken over can say the ID of another host. **Where the first host ID is kept** (the lead's choice): beside the other fields of the host record, `HostRecord.firstHostID: String?` in `BastionKit/Hosts/HostRecord.swift` (P4.0; optional, so the host records that exist still decode). The app (card A408) writes it at the first `welcome` of a record whose `firstHostID` is `nil`, saves the records file, and passes it to `Connection.setDeviceTool` as `expectedHostID` (`""` while it is `nil`: the first connection takes any ID). A406 tests the check with `expectedHostID` directly (`a406_otherHostIdIsRefused`, `a406_reRegistersOnConnect`).
7. **"Always" is opt-in for each host.** The device settings of a host have a second switch, "Allow 'Always' for <host>", off by default (ARCHITECTURE.md section 19: "an allow list for exact commands is opt-in for each device"). While it is off, the card has no "Always" button and the allow list of that host is not used.

### 14.3 On the host: a call of `device_run` (card E415b)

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

1. **What the host checks**, else `isError` with the rule that failed: `command` 1 to `DEVICE_COMMAND_MAX_BYTES` with no NUL; `cwd` at most `DEVICE_CWD_MAX_BYTES` with no NUL; `timeout` 1 to `DEVICE_RUN_MAX_TIMEOUT`. Nothing else: the host cannot know the folders of the device, so the device checks the folder (14.5 rule 3).
2. A name that no device has (no case): "No device named <device>. Devices: <names>.". A device that is not connected: at once, "<name> is not connected now. It must be awake, with Bastion open.".
3. At most `DEVICE_PENDING_MAX` requests of a device wait: one more gets "<name> has too many commands that wait.".
4. The request gets a `request_id`, the chat title, the workspace name, the name of the agent entry, and `expires_ms` = now + `DEVICE_APPROVAL_WAIT` + `timeout` + `DEVICE_REPLY_MARGIN` (the waits from `Waits`, 16.1). It goes as `device_event` to the subscription of the device. It is kept in memory only.
5. The host waits until `expires_ms`. A device that loses its connection gets the request again in `DeviceReset` when it comes back in time. At `expires_ms`: the event `cancelled`, and the agent gets "<name> did not answer.".
6. **The end of the call** (5.3, "Every call that waits ends": a cancel of the agent, the end of the turn, `interrupt_chat` or a stop of the process, the end of the `bastion mcp` connection): the host sends the event `cancelled` for the request, forgets it, and writes no reply. A "Run once" that comes after it changes nothing.
7. `answer_device_run`: only for a request that waits **and that was sent to the device of `Caller.device_id`**. Any other `request_id`: `done`, and nothing changes (the first answer counts). Nothing of the answer can name another device.
8. **The chat** shows the call as the agent's own tool item, with the command in its input. The engine writes no question in the chat: the question is on the device.
9. The log of the host holds the device, the chat, the decision, the exit code and the time; of the command only its length (the command can hold a secret, and the output can hold files).

### 14.4 On the device: the card (card A406)

1. The app takes requests only on a connection to a host whose switch is on and whose `host_id` matches (14.2 rule 6).
2. **No run twice.** The app keeps the answer of the last `DEVICE_PENDING_MAX × 4` request IDs of each host (in memory), and the IDs of the requests that run now. A request that it answered already gets the same answer again, at once, with no card and no run. A request that runs now gets no card and no answer: its answer goes when the run ends (`DeviceRequests.ran`). Reason: the connection can drop between the run and the answer, or during the run, and the host then sends the request again in `DeviceReset` (`a406_answeredRequestIsNotRunAgain`, `a406_requestAgainDuringRunIsNotShown`). A request whose ID shows or runs now for **another** host is answered `FAILED` with "The request ID is in use.", with no card: a live request ID belongs to one host, so no host can reach the card, the run or the answer of another (`a406_sameRequestIDOfAnotherHostIsRefused`).
3. **A `DeviceReset` replaces the cards of that host**: a card whose request is not in the reset goes, with no answer (the host restarted, or stopped waiting).
4. It checks the rules of 14.5 (2 to 4) first; a request that breaks one is answered `FAILED` with the rule, and no card shows.
5. **At most `DEVICE_PENDING_MAX` cards for one host.** One more request is answered `FAILED` with "Too many requests.", with no card. Reason: the host checks this limit too, but the host is the party that may have been taken over.
6. **The allow list** (14.6) holds this host, this exact command and this exact `cwd`, and "Always" is on for this host (14.2 rule 7): no card, the decision `ALLOWED_BY_LIST`, and the command runs. A notification says "<host short name> ran <the first 80 characters of the command, escaped as rule 7>".
7. **Else the card**, a panel above the other windows of this Mac, also when the app is not in front, and a notification: the host with its color and short name (ARCHITECTURE.md section 20), the chat title, the workspace, the agent, the **whole command** in a monospace font (scrolled, never cut), its byte length and its line count, the folder, the time limit, and "The output goes to the agent.". **Every character of the Unicode classes Cc, Cf, Zl and Zp** (control characters; format characters such as U+202E, U+2066 to U+2069 and the zero-width ones; U+2028; U+2029) is shown as an escape `\u{XXXX}` (and `\n`, `\t` as such, with the line also broken after `\n`), so the command on screen is the bytes that run. Host data is text: the app never parses or runs it before "Run".
8. **The card never takes the keyboard.** The panel does not become the key window, it has no default button, and Return or Space typed while it shows do nothing. "Run once" and "Always for this exact command" are disabled for the first `DEVICE_CARD_ARM` after the card shows. Reason: a card that shows under the cursor or while the owner types in another app must not be pressed by mistake. Three buttons: "Run once", "Always for this exact command" (only when 14.2 rule 7 allows it, and the list is not full), "Deny".
9. No answer in `DEVICE_APPROVAL_WAIT` from the time the card showed (the clock of the device; `DeviceRequests(wait:)` takes it, so a test sets a short one): `NO_ANSWER`, and the card goes. The event `cancelled`: the card goes with no answer.
10. **Before a run** ("Run once", "Always", or the allow list), the app checks two things, else it answers `FAILED` with "The request expired." and runs nothing: the connection that brought the request is up, and, by the clock of the host (the device's clock plus the offset that it measured from `Welcome.host_time_ms` at the connect), at least `timeout_s + DEVICE_REPLY_MARGIN` is left before `expires_ms`. Reason: a run that the host no longer waits for gives the agent "did not answer", and the agent tries again.
11. Run: `run_device_command` on its own Local engine, then `answer_device_run` with the decision and the result. A Local engine that fails: `FAILED` with "The Local engine could not run it.".
12. Several requests: one card each, in the order they came.

### 14.5 On the device: `run_device_command` (card E416)

1. Only an engine of the role `local`, only on its local socket, never from the device `cli` (`FAILED_PRECONDITION`). Reason: only the app shows the card. The guard is in `engine.rs` (card E419), with `Caller` and `Inner.role` (`EngineRole`, given by `Engine::start_with`; `bastiond` passes its `--role`, P4.0); `device_run::run` itself only runs. Test: `e419_run_device_command_only_on_local` (a host engine refuses the app on its local socket; a Local engine refuses the WebSocket and the device `cli`, and runs it for the app).
2. `command`: 1 to `DEVICE_COMMAND_MAX_BYTES`, no NUL.
3. `cwd`: at most `DEVICE_CWD_MAX_BYTES`, no NUL. Empty is the home folder. Exactly `~` is the home folder, and `~/` followed by more is that path under the home folder; `~user` and every other form are taken as they are (and then fail the next check, as a relative path). Then it must be absolute and an existing folder.
4. `timeout_s`: 1 to `DEVICE_RUN_MAX_TIMEOUT`.
5. **The process:** the login shell of the user (from the user database, as a terminal: CONTRACTS.md 8.2), with the arguments `-l`, `-c`, `<command>`. The environment of the Local engine with `TERM=dumb`, `HOME` set to the `home` argument of `device_run::run` (the engine passes `EngineOptions.home`, so nothing changes for the owner) and no `ZDOTDIR`, so the shell reads the profiles of that home: a test gives a temp folder and never reads the profile of the owner of the Mac (`e416_runs_in_the_login_shell`). stdin is `/dev/null`. stdout and stderr are one pipe, so the output keeps its order. The process is the leader of its own process group.
6. **Output:** the first `DEVICE_OUTPUT_MAX_BYTES` bytes are kept, the rest is read and dropped (`output_cut`). The text is UTF-8 with bad bytes replaced.
7. **Time:** at `timeout_s`, `SIGTERM` to the group, `STOP_STEP_WAIT`, then `SIGKILL`; `timed_out` is true. After the process ended, the pipe is read for at most `TOOL_DRAIN` more (a child in the background can hold it).
8. **The result:** `exit_code`, or `signal` (its name), `output`, `output_cut`, `timed_out`, `duration_ms`.
9. The log of the Local engine holds the length of the command, the exit and the time, never the command or the output.

### 14.6 The allow list (card A406)

`~/Library/Application Support/Bastion/device-allow.json`, mode 0600: `{"version":1,"entries":[{"host_record":…,"command":…,"cwd":…,"added_ms":…}]}`. `host_record` is the app's own ID of the host record (14.2 rule 6), never `Welcome.host_id`. Only "Always" on a card of that Mac adds an entry. The compare is exact, byte for byte, with no trim and no Unicode normalization. **The host never sees it and no command of a host changes it.** The device settings show the entries of each host with "Remove". At most `DEVICE_ALLOW_MAX` entries for a host: then "Always" is off on the card, with "The list is full.". The app writes the file to a new file of mode 0600 and renames it.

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
| An agent on the host | Call the hub tools of its chat that are on. Read what a tool returns. **As a process of the same user, with shell commands:** read `state/secrets/secrets.json` (7.1), read `state/cli.token` and speak to the engine as the device `cli` (CONTRACTS.md 9.1), read the journals | Read a secret through a command or a tool of Bastion (none returns one). Answer an engine question, change the tool profile, change a server or a sub-agent, or log a server in **through the device `cli`**: those commands are refused for it (section 2, "Only the app changes the tools"), so `bastion chat allow` cannot approve the agent's own call. Run a command on a device with no card on that device, unless the owner allowed that exact command there and turned "Always" on for the host. Start an agent from a nested chat |
| An outside server | See the arguments of its own tools, its own secret (environment or header), and the token of its own login | See another server's secret or calls, a path of a chat, the journals. Its descriptions and results reach the agent as text: a prompt injection is possible, and the card shows the full input before each call that is not "Always" |
| An OAuth login server | Get the redirect of its own flow on `127.0.0.1` of the Mac in front of the owner | Make the app open a page that is not `https` (8.5 rule 2). Finish a flow with another `state` |
| The host (an engine, or a person or program on it) | Ask a device to run a command | Add to the allow list of a device. Run a command with no card when the list does not hold it exactly. Reach the Local engine of the device. Read a file of the device without a command that the owner approved |
| A device | Answer the requests of its own `device` stream. Turn its own registration on and off | Answer a request of another device. Register on the local socket of the host |
| Another device of the owner on the tailnet | What the token checks of CONTRACTS.md 11 allow | Answer a device request in the name of the device that got it |

**The engine question is not a boundary against an agent on the host.** An agent that runs shell commands as the owner's user can do what any process of that user can: read the secrets file, read `cli.token` and send every command that the device `cli` may still send, read the journals, or read the token of an app that runs on the same Mac. Part 4 closes the one-command path (`bastion chat allow`) and keeps no promise beyond it, as ARCHITECTURE.md section 11 accepts "full control" for a process of the same user. **Only the device card is a boundary**: it is on another Mac, and nothing of the host can press it or add to its allow list.

- The output of a device command goes to the agent, so to the model vendor: the card says "The output goes to the agent." under the command.
- **One session of an outside server is shared** by the chats of every organization that has it on (W6): a stateful server sees the calls of all of them in one session, and its own login is one login. A server that must not mix organizations is added once for each, under two names.
- `McpServer.url`, `command` and `env_names` are data of the owner: never in the log of the engine (it names a server by its `name`).
- The catcher (8.5) is the only listener of part 4 that is not the engine's, on `127.0.0.1` only, for at most twice `OAUTH_LOGIN_WAIT` (8.5 rule 4).
- A secret goes into `tracing` never: `Secret` has no `Display`, and its `Debug` hides the value.
- **Accepted in part 4 (card A971c, 20 Nov):** a local process can delay or block a login by filling the catcher's places; it can never finish one (the `state` is 256-bit random and checked in constant time, and PKCE protects the code).
- **Accepted in part 4:** a server added with "On in" one organization is `ON` in an organization made later (6.1); the engine still asks before each call that is not "Always". A stdio server that only `~/.zshrc` puts on the `PATH` is not found (6.2 rule 8).

## 16. Limits

The Rust names go into `engine/core/src/limits.rs`, the Swift names into `Limits.swift` (section 22). All come from the lead through this contract (L), except where the last column says more. "Client only" is a Swift name only; "engine only" a Rust name only.

| Name | Value | What | Why |
|---|---|---|---|
| `HUB_NAME_MAX` | 50 characters | A hub name | 64 for a tool name at the model APIs, less `mcp__bastion__` (5.1) |
| `HUB_TOOLS_MAX` | 100 | Hub tools in one `tools/list` | The OpenAI API took at most 128 tools (not checked); the agent adds its own |
| `HUB_DESCRIPTION_MAX_BYTES` | 2,048 | The description of a hub tool for the agent | Each description costs context in every turn |
| `HUB_RESULT_MAX_BYTES` | 196,608 | The result of an outside tool in a reply | Below `HUB_MESSAGE_MAX_BYTES` (262,144), with room for JSON escapes |
| `HUB_CALLS_MAX` | 8 | Calls of one `bastion mcp` that wait at once | More parallel calls than an agent makes |
| `HUB_APPROVAL_WAIT` | 900 seconds | An engine question waits | The owner may be in another room; a turn must not hang for ever |
| `MCP_SERVERS_MAX` | 32 | Outside servers of a host | Each one is a process or a connection |
| `MCP_SERVER_NAME_MAX` | 24 characters | A server name | Leaves 25 for the tool in a hub name |
| `MCP_SERVER_TOOLS_MAX` | 200 | Tools kept for one server | Larger lists exist (GitHub's server has about 100; not checked) |
| `MCP_TOOL_SCHEMA_MAX_BYTES` | 32,768 | The input schema of one tool | Above it the tool costs too much context |
| `MCP_COMMAND_ARGS_MAX`, `MCP_COMMAND_ARG_MAX_BYTES` | 64, 4,096 | The command of a stdio server | As `AGENT_ARGS_MAX` of part 5 |
| `MCP_ENV_MAX` | 32 | Environment names of a stdio server | |
| `MCP_ENV_NAME_MAX` | 64 characters | One environment name of a stdio server (6.1) | Longer than any name a server documents |
| `MCP_HEADER_NAME_MAX` | 64 characters | The header name of `HEADER` (6.1) | Longer than any login header a server documents |
| `MCP_URL_MAX_BYTES` | 2,048 | The URL of an HTTP server | |
| `MCP_MESSAGE_MAX_BYTES` | 4,194,304 (4 MiB) | One message from an outside server | A tool result with a picture; cut to `HUB_RESULT_MAX_BYTES` after |
| `MCP_CONNECT_WAIT` | 30 seconds | A connect, TLS, one answer of the handshake, one request of OAuth | `npx` downloads a server at its first start |
| `MCP_CALL_MAX` | 600 seconds | The answer to one `tools/call` | A tool can run a long job |
| `MCP_RETRY_FIRST`, `MCP_RETRY_MAX` | 5, 300 seconds | The waits before a server is connected again | |
| `MCP_STDERR_LOG_BYTES` | 1,048,576 (1 MiB) | `stderr.log` of one server before it moves to `.1` | |
| `SECRET_MAX_BYTES` | 16,384 | One secret | A token with a long JWT fits |
| `OAUTH_LOGIN_WAIT` | 600 seconds | A login flow, and the catcher | Time for a login with a second factor |
| `OAUTH_CATCHER_IDLE` | 5 seconds | A connection to the catcher that has not sent its request | A browser sends its request at once; a silent one holds a place (card A971c, 20 Nov) |
| `OAUTH_CATCHER_CONNECTIONS_MAX` | 8 | Connections held by the catcher at once, and redirects held before the flow waits | When all are held, the oldest silent one is closed to make room (card A971c) |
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
| `SUBAGENT_PROMPT_MAX_BYTES` | 6,144 | | 16 of them (98,304 bytes) stay below `SUBAGENTS_ARG_MAX_BYTES` with room for the other fields; JSON escapes can still pass it (12.3) |
| `SUBAGENT_MODEL_MAX_BYTES` | 128 | | |
| `SUBAGENT_TOOLS_MAX` | 64 | | |
| `SUBAGENTS_ARG_MAX_BYTES` | 131,000 | The JSON of `--agents`, and the sub-agent part of `OPENCODE_CONFIG_CONTENT` (engine only) | Linux refuses one argument or environment string above `MAX_ARG_STRLEN`, 131,072 bytes (from memory, not run); the same value on every host |
| `RUN_AGENT_MAX` | 1,800 seconds | A nested run waits for its turn | A real coding task takes minutes |
| `RUN_AGENT_RESULT_MAX_BYTES` | 65,536 | The answer of a nested run for the calling agent | |
| `DEVICES_MAX` | 16 | Devices of a host | |
| `DEVICE_NAME_MAX` | 40 characters | | |
| `DEVICE_COMMAND_MAX_BYTES` | 8,192 | A device command | The card must show all of it |
| `DEVICE_CWD_MAX_BYTES` | 1,024 | | |
| `DEVICE_RUN_DEFAULT_TIMEOUT`, `DEVICE_RUN_MAX_TIMEOUT` | 60, 600 seconds | The time limit of a device command | |
| `DEVICE_APPROVAL_WAIT` | 300 seconds | A device card waits | |
| `DEVICE_REPLY_MARGIN` | 15 seconds | Added to the host's wait for the answer; the app runs nothing with less time left (14.4 rule 10) | The answer crosses two connections |
| `DEVICE_PENDING_MAX` | 4 | Requests of one device that wait | |
| `DEVICE_OUTPUT_MAX_BYTES` | 65,536 | The output of a device command | Goes to the agent's context |
| `DEVICE_ALLOW_MAX` | 200 | Allow list entries for one host (client only) | |
| `DEVICE_CARD_ARM` | 1 second | "Run once" and "Always" are disabled this long after a card shows (client only) | A card that shows under the cursor must not be clicked by mistake (14.4 rule 8) |

The two time limits of the hub entry (5.4) are one derived limit, written once: `HUB_CALL_MAX` = `RUN_AGENT_MAX + HUB_APPROVAL_WAIT + DEVICE_REPLY_MARGIN` (2,715 seconds), a `const` of `limits.rs` computed from the three (engine only). It is strictly above the longest call of each kind: an outside call (`HUB_APPROVAL_WAIT + MCP_CALL_MAX`, 1,500), a device call (`DEVICE_APPROVAL_WAIT + DEVICE_RUN_MAX_TIMEOUT + DEVICE_REPLY_MARGIN`, 915), a nested run (`HUB_APPROVAL_WAIT + RUN_AGENT_MAX`, 2,700); `DEVICE_REPLY_MARGIN` is the room for the interrupt of a nested chat and the reply. The acceptance test `e403_limit_sums` checks `HUB_CALL_MAX` and that each sum is strictly below it. The cache of answers of 14.4 rule 2 is `DEVICE_PENDING_MAX × 4`, derived in the code, not a new limit.

### 16.1 Short waits in tests

No test waits for a limit of minutes (`HUB_APPROVAL_WAIT` 900 s, `RUN_AGENT_MAX` 1,800 s, `DEVICE_APPROVAL_WAIT` 300 s, `OAUTH_LOGIN_WAIT` 600 s, `MCP_CALL_MAX` 600 s, `MCP_RETRY_MAX` 300 s), and no limit is written a second time (AGENTS.md rule 8). So:

1. **A module takes its wait as an argument**, and the engine passes the limit: `McpClient::call(…, wait)` (E406), `HttpTransport::new(…, waits: HttpWaits)` (E407), `Flows::new(wait)` (E408), `Retry::new(first, max)` (E410), `DeviceRequests(wait:)` and `OAuthCatcher(wait:)` (A406, A404). A test of the module passes a wait of milliseconds.
2. **An engine test** starts the engine with `Engine::start_with(options, waits, role)` (21.2; `bastiond` calls it too, with `Waits::default()` and its role), or `Engine::start_with_waits(options, waits)` (`#[doc(hidden)]`, the role `Host`). `Waits` (in `engine.rs`) has one field for each of: `hub_approval`, `run_agent`, `device_approval`, `device_reply_margin`, `mcp_connect`, `mcp_call`, `mcp_retry_first`, `mcp_retry_max`, `oauth_login`. `Waits::default()` takes each from `limits.rs`; `Engine::start(options)` is `start_with(options, Waits::default(), EngineRole::Host)`. `EngineOptions` gets no field: four tests that exist build it with every field. The role is no field of `Waits` either: `Waits` holds times only.
3. The tests of the cards say which way each one uses: `e406_call_time_limit_sends_cancelled` (1), `e408_expired_flow_is_not_found` (1), `e410_retry_doubles_up_to_max` (1, with `Retry`), `e410_connect_time_limit` (2), `e411_time_limit_expires` (2), `e414_time_limit_interrupts` (2), `e415b_expiry_cancels` (2), `a404_closesAfterTheWait` (1), `a406_noAnswerAfterWait` (1).

## 17. Paths

```
<root>/state/mcp/<server_id>/              the folder of a stdio server, mode 0700
<root>/state/mcp/<server_id>/stderr.log    its stderr with secrets replaced, mode 0600; and stderr.log.1
<root>/state/secrets/                      the folder of the protected store, mode 0700
<root>/state/secrets/secrets.json          the protected store, mode 0600 (7.1)
<root>/state/secrets/secrets.json.new      only during a write, then renamed
~/Library/Application Support/Bastion/device-allow.json    the allow list, in the app of a device, mode 0600
```

`remove_mcp_server` removes the folder of the server. `bastion doctor` gets the check `secrets` (card E409): it passes when the folder `state/secrets/` is missing, or has mode 0700 and the file is missing or has mode 0600 and parses. It fails, with what is wrong, for another mode or a file that does not parse ("The secrets file does not parse. Move it away; the engine then starts with no secrets, and each server asks for its secret again."). It reads no value and prints none: it names the count of slots only. `state/settings.json` gets no new key in part 4.

## 18. Errors and fixed texts

No new `ErrorCode`. Every text that comes from a server, a login page or a process goes to the log of the engine (without secrets), never into a field; the field gets one of these fixed texts.

**`McpServer.error`:** "A secret is missing: <slot>." · "The program did not start." · "The server stopped." · "The server could not be reached." · "The certificate of the server is not valid." · "The server did not answer in time." · "The server did not speak MCP." · "The server refused the login." · "The server answered with a redirect." · `NEEDS_LOGIN`: "Log in to use this server." or "The login expired. Log in again.".

**`TOOL_FAILED` of the login:** "The server has no login data." · "The login data of the server does not match its URL." · "The login server could not be reached." · "The login server does not support PKCE." · "This server needs a client ID that Bastion cannot register." · "The registration of Bastion failed." · "The login page refused the login." · "The token request failed.". `NOT_FOUND` of `finish_mcp_login`: "The login took too long, or the engine restarted. Log in again.".

**`ToolEntry.why`:** "The server is not connected." · "The server is off." · "Its name clashes with another tool of this server." · "It has no name." · "Its input schema is too large." · "Its input schema is not valid." · "Too many tools: turn some off." · "A nested chat cannot start another agent." · "The agent did not report its tools yet." · "Bastion does not give this tool to this agent yet."

**`DeviceRunResult.error`** (with `FAILED`, written by the app of the device): the rule of 14.5 that failed ("The command is empty." · "The command is longer than <n> bytes." · "The command holds a NUL." · "The folder is longer than <n> bytes." · "The folder is not an absolute path." · "The folder does not exist." · "The time limit is not 1 to <n> seconds.") · "Too many requests." · "The request ID is in use." · "The request expired." · "The Local engine could not run it.".

**Errors of commands:** "An OpenCode sub-agent cannot hold {env: or {file: in its description, prompt or model: OpenCode would fill in a variable or a file of the host there." (`INVALID_ARGUMENT` of `upsert_subagent`, 12.1) · "Use the app." (`FAILED_PRECONDITION`, the device `cli`, section 2) · "The secrets file of the engine does not parse. Run `bastion doctor` on the host." (`FAILED_PRECONDITION`, 7.3) · "Not a model name: <model>." (`INVALID_ARGUMENT` of `create_chat` and `update_chat`; the result text of `run_agent`, 13.2 rule 3).

**Results for the agent** (`isError` true): the texts of 5.3, 6.5, 9, 13.2 and 14.7, each written once in the module of its card.

## 19. What was decided

The lead's 14 decisions of the card P4C hold as written, but decision 5: its macOS half (the login Keychain) is replaced by W17, after the lead's answer of round 2, and its Linux half now holds on every host. Decision 9 gets the opt-in of "Always" (14.2 rule 7) and the checks of 14.4, from the checker. The lead's answers of round 3: a secrets file that does not parse refuses every write (7.3), and a server with no dynamic registration is not supported in part 4 (8.1 rule 5). The sections that carry them are 6 and 8 (1), 22 (2), 5.1 (3), 9 (4), 7 (5), 10 (6), 12 (7), 13 (8), 14 (9), 16 (10), 4.1 (11), 21 (12, 13), 20 (14). The writer decided these, each with its reason:

| # | Decision | Reason |
|---|---|---|
| W1 | The list `MIGRATIONS` is in the order of the merges; the part that merges second appends its file | `PRAGMA user_version` counts files; no change of the runner (4.1) |
| W2 | Only a hub tool that only reads says `readOnlyHint` true: `workspace_info`, and an outside tool whose own server said it (5.2). Changed by card E417 (the owner's order of 16 Nov); before, every hub tool said it | Codex runs a tool that carries the hint with no question of its own (CONTRACTS-5.md section 23, finding 33, the recording `hub-readonly`), so the hint on a tool that can change something takes away a question that should come. Cost: in a Codex chat an outside tool or `run_agent` in state `ON` shows two cards for one call (Codex's, then the engine's, section 9 rule 7); the case `hub-outside` of the Codex suite (`tests/chat/contract-suite-codex.sh`, written by E417) sees two cards for a tool that its server did not mark read-only and none for one that it marked, and the tool runs once |
| W3 | No `notifications/tools/list_changed`; a change of the agent's tool list restarts an idle process (10.6) | `bastion mcp` only answers requests. Claude and the others read `tools/list` at their start; a refusal at the call covers the time between |
| W4 | `hub::handle` and `HubContext` stay; `hub::step` is new beside them | The tests `e40_` must not change (AGENTS.md rule 3) |
| W5 | `bastion mcp` sends only `tools/call` side by side | The order that the `e40_` tests pin holds for every other line (5.5) |
| W6 | One process (or connection) for each outside server, shared by every chat | One login, one `npx` start; the hub is the client, as ARCHITECTURE.md section 19 says |
| W7 | The stderr of a stdio server goes to its own file with its secrets replaced, never to the engine log | A server can print its token; the engine log is shared with the owner's bug reports |
| W8 | The environment of a stdio server is a short list of the engine's variables plus its secrets | The engine's environment is not the owner's choice for that server |
| W9 | Redirects are never followed by the HTTP client | A redirect would carry the login header to another place |
| W10 | The catcher uses a port that the system chooses; the engine registers the client again when the redirect URI changed | A fixed port can be taken; registration is cheap. Cost: a server keeps one registration for each login |
| W11 | "Always" on an engine question writes the scope of the row that decided the state: the workspace row when the workspace of the chat has one for the key, else the organization; a switch in the panel writes the workspace scope | "Always" is "never ask me again for this tool"; a workspace row `on` would hide an organization row `always` (finding 11 of the second check) |
| W12 | One level of nested runs | No loop of agents |
| W13 | The allow list of the device is a file of the app, keyed by host, command and folder | Lead decision 9: the device only. The Local engine never takes a run from a host |
| W14 | Device requests are kept in memory on the host | A restart of the host stops the agent process that waits anyway (CONTRACTS-3.md 6.5) |
| W15 | `run_device_command` is a stored command | A second run of the same `command_id` must not run the command again |
| W16 | `device_run` gives `isError` false for a command that ran, whatever its exit code | The exit code is the answer; `isError` means "it did not run" |
| W17 | The protected store is a file of mode 0600 in a folder of mode 0700 in the engine's state folder, on every host, written by a new file and a rename; no Keychain code in part 4 (the lead's answer of round 2) | The engine is signed ad hoc, so each build is a new program for the Keychain: on a host with no one at its screen, an item made by one build cannot be read by the next one without a click. Cost: the file is not a boundary against an agent of the same user (7.1). The Keychain comes with a stable signing identity, behind the same `SecretStore` API |
| W18 | The commands that change what an agent may run with no card are refused for the device `cli` ("Use the app.") | `bastion chat allow` speaks as the device `cli`, whose token any process of the user reads; an agent must not approve its own call in two commands (finding 6). Cost: the owner cannot answer an engine question from a terminal of the host |
| W19 | `Caller` (device, local, connection) reaches the upper engine through `Upper::execute_from`, with a default body that calls `execute`; `watch_device` and `connection_closed` are new methods with default bodies | The five test implementations of `Upper` in `engine/net/tests/` must build unchanged (AGENTS.md rule 3) |
| W20 | `ToolMemory` is one struct of its own card (E420) that E410, E412, E413 and E415a call | One owner for the memory copy of 4.2 rule 8; no two cards write it differently |
| W21 | `bastion mcp` is one `select!` loop over stdin, the engine and a ping timer, with no new client API | `Client::command` takes `&mut self` and waits for its own result; `run(&mut Client, …)` keeps its signature, which the `e40_` tests call |
| W22 | Outside tools and `run_agent` go to `claude` chats only until E417 | A Codex or OpenCode decoder that does not read `hub_approval` would show no card, and the call would hang for 15 minutes |
| W23 | The hub names of the digest (10.6) restart a live process when a hub tool is turned on or a server lists a new tool | The hub sends no `list_changed` (W3); without the restart the agent would not see a tool that the panel shows on |
| W24 | A new origin of `url` or a new program of a stdio server drops its `header`, `env:` and OAuth secrets and its "Always" rows | A token or an "Always" is for one site or program (6.1) |
| W25 | `parent_chat_id` is read through `Store` functions, not a field of `ChatRow` | `engine/store/tests/e47_usage_query.rs` builds a `ChatRow` with every field |
| W26 | The role reaches the engine as `EngineRole` through `Engine::start_with(options, waits, role)`; `start` and `start_with_waits` are the role `Host` | The lead's choice: no field of `EngineOptions` (four tests build it with every field), and `Waits` holds times only |
| W27 | `HubCalls` and `CallGuard` are real code of P4.0, and the switch of `hub_call` to the steps is card E420's | E410 needs the calls of its tests to reach `call_outside_tool` before E411, and E411 needs an outside tool of E410: the two cards needed each other (finding 1 of the second check). With "Always" set, E410's calls need no question |
| W28 | The connection of a server is not in what the hub offers: only `enabled` counts (5.2, 10.4 rule 3) | The digest of 10.6 then changes only with what the owner changed or a new tool list; a process that started while a server was connecting has its tools (finding 7 of the second check) |
| W29 | The first `host_id` of a host record and the switches of the device tool are optional fields of `HostRecord` | The lead's choice: beside the host records, in the smallest form; an optional field keeps the records file that exists readable |
| W30 | The hook `Engine::tools_changed` is the one trigger of the restart rule; the writers call it | E413 cannot change the modules that send the events (finding 22 of the second check) |

## 20. Done when (part 4)

Every step by hand is in card E418 (the `done-*.sh` scripts) and card A408 (the app), the last two cards: they need the app, the wiring of the engine and the question. No earlier card has a step by hand in its "Done when".

| # | What the owner sees | How it is proven | The owner's hands |
|---|---|---|---|
| 1 | He adds an outside MCP server once in the app. A Claude chat lists its tools in the tools panel and calls one after the approval card. A Codex chat and an OpenCode chat do the same | Automatic: `e410_` (a stdio and an HTTP test server, the store, the states), `e411_` (the card, each answer), `e418_hub_outside_claude` (the stand-in of `claude` replays a call of `mcp__bastion__echo__say`). By hand: `tests/p4/done-mcp.sh` on the 14 with Notion (`https://mcp.notion.com/mcp`): the script prints the steps and checks the store and the journal after each. Codex and OpenCode: the case `hub-outside` of each contract suite of part 5 (written by card E417: for Codex also the question of Codex before a tool that writes, and none before a tool that only reads), after part 5 merged | Yes: the Notion login in his browser, and "Allow once" on the card in each of the three chats |
| 2 | A switch in the tools panel turns a built-in tool and a hub tool off; the agent no longer has it | Automatic: `e413_off_builtin_is_disallowed_at_next_start` (the stand-in writes its arguments), `e413_idle_process_stops_after_a_change`, `e404_off_tool_is_refused`. By hand: `done-mcp.sh` step 4: `WebSearch` and `notion__search` off; the next `init` frame in the journal has no `WebSearch`, and the next `tools/list` of the hub has no `notion__search` | Yes: two switches and one prompt |
| 3 | He makes a sub-agent with its own model in the editor; a Claude chat uses it and its turn runs on that model | Automatic: `e413_agents_flag_holds_the_subagents`. By hand: `tests/p4/done-subagent.sh`: a sub-agent `quick` with the model `haiku` in a chat on `sonnet`, the prompt "Use the quick agent to list the files"; the script checks a row of `usage_turn` of that turn with a model that holds `haiku` (12.3) | Yes: the editor and one prompt |
| 4 | A Claude chat calls `run_agent` with OpenCode and a DeepSeek model; the nested run shows in the app and its result comes back | Automatic: `e414_` with two stand-in Claude chats. By hand, after part 5: `tests/p4/done-run-agent.sh` with the owner's OpenCode provider for DeepSeek | Yes: his DeepSeek provider in OpenCode, the card of `run_agent`, a look at the nested chat |
| 5 | An agent on the 14 runs `hostname` on the 16 after the approval card on the 16 | Automatic: `e415a_` and `e415b_` (host side with a fake device client), `e416_` (the run), `a406_` (the card logic and the allow list). By hand: `tests/p4/done-device.sh` on the 14: a Claude chat is asked to run `hostname` on the 16; the result in the journal holds the name of the 16 | Yes: the switch on the 16 once, and "Run once" on the 16 |

## 21. The cards

P4.1 is the lead's crate change of 22.1: merged on main. P4.0 is the lead's skeleton, in two commits that two writers can make from this section alone: one for `engine/` (21.2), one for `apple/` (21.3). After P4.0 every test that existed before passes, `cargo clippy --workspace --all-targets -- -D warnings` passes, both Swift packages build, and every acceptance test of part 4 exists and fails (or does not build its card's path yet). P4.0 is merged; the fixes of card P4F (after the second check) are part of it and are marked "P4F" below where they changed the skeleton. The card files are `tasks/<ID>.md`; the cards that P4F rewrote are in `cards-p4/<ID>.md` until the lead moves them into `tasks/`.

### 21.1 The table

| ID | Card | Writer | Needs | Changes |
|---|---|---|---|---|
| E401 | Store: servers, their tools, the tool profile, the agent tools | builder | P4.0 | `engine/store/src/tools.rs` |
| E402 | Store: sub-agents, devices, the parent of a chat | builder | P4.0 | `engine/store/src/subagents.rs` |
| E403 | Hub names, the tool list of a chat, the hub tools of a chat (pure) | builder | P4.0 | `engine/agent/src/tools.rs` |
| E404 | `hub::step` and `hub::call_reply` | builder | P4.0 | `engine/agent/src/hub.rs` (new items only) |
| E405 | `bastion mcp` carries calls side by side | builder | P4.0 | `engine/cli/src/mcp.rs` |
| E406 | MCP client over whole messages, and the stdio transport | builder | P4.0 | `engine/agent/src/mcp_client.rs` |
| E407 | Streamable HTTP transport, SSE, TLS, the small HTTPS client | builder; the lead reviews TLS | P4.0, P4.1, E406 | `engine/net/src/mcp_http.rs` |
| E408 | OAuth: discovery, registration, PKCE, token, refresh | lead | E407 | `engine/net/src/oauth.rs` |
| E409 | The protected store (a file), the doctor check | lead | P4.0 | `engine/work/src/secrets.rs`, `engine/cli/src/doctor.rs` (the check `secrets`) |
| E420 | `ToolMemory`, and the switch of `hub_call` to the steps | builder | E401, E402, E403, E404 | `engine/work/src/tool_memory.rs`, `engine/work/src/chats/hub_upload.rs` (only the body of `hub_call`: `self.hub_call_steps(call, caller).await`) |
| E412 | `list_chat_tools`, `set_tool_state`, the three sub-agent commands | builder | E401, E402, E403, E420 | `engine/work/src/tool_profile.rs` |
| E410 | The server manager and the six server commands | lead | E401, E406 to E409, E412, E420 | `engine/work/src/mcp_servers.rs` |
| E415a | The device tool on the host: registration and the `device` stream | lead | E402, E412, E420 | `engine/work/src/device_tool.rs` (the items of 21.2 marked E415a) |
| E411 | The engine question, the ends of the calls that wait, the two notes in the decoder | lead | E403, E404, E410, E412, E420 | `engine/work/src/chats/hub_approval.rs`, `engine/work/src/chats.rs` (`answer_approval`; the turn end, `interrupt_chat` and a process stop call `hub_calls.end_chat`), `engine/agent/src/notes.rs`, `engine/agent/src/claude/decode.rs` (or the shared notes module of part 5, 9 rule 9) |
| E413 | The Claude start of part 4 and the restart rule of 10.6 | lead | E410, E411, E412 | `engine/agent/src/claude/driver.rs` (`arguments`), `engine/work/src/chats/start.rs`, `engine/work/src/chats.rs` (the hook `tools_changed`, the digest and the stop; the built-in list at `session_started`) |
| E415b | The device tool on the host: the `device_run` call | lead | E411, E415a | `engine/work/src/device_tool.rs` (the items marked E415b) |
| E414 | `run_agent`, `Chat.parent_chat_id`, and the model rule of `create_chat` and `update_chat` | lead | E413 | `engine/work/src/chats/run_agent.rs`, `engine/work/src/chats.rs` (a chat with a parent, and `parent_chat_id` in `State::chat` and wherever a `pb::Chat` is made, from `Store::parent_chat_ids` at the load; the wait for its first turn; `tools::is_model_name` in `create_chat` and `update_chat`) |
| E416 | `run_device_command` on a Local engine | builder | P4.0 | `engine/work/src/device_run.rs` |
| E419 | The wiring: the guards of the device `cli`, the role and the carrier; the start (secrets, servers); the stop; the snapshot; the leak test | lead | E401 to E413, E415a, E415b, E416, E420 | `engine/work/src/engine.rs`, `engine/store/src/workspaces.rs` (`delete_workspace_rows`), `engine/work/src/archive.rs` (one call of `ToolMemory::remove_workspace` after `delete_workspace_rows`) |
| E417 | Codex and OpenCode: the hub time limit, tools off, OpenCode sub-agents, the two notes in their decoders, `outside` true | lead | part 5, E413 | the part 5 files of 22.6, `engine/work/src/tool_memory.rs` (`outside`) |
| E418 | The case `hub-outside` in each contract suite; the `done-*.sh` scripts; every step by hand of section 20 | lead | E411, E419, A408 | `tests/p4/`, `tests/chat/contract-suite.sh`, `engine/work/tests/e418_hub_outside.rs` |
| A401 | BastionKit: the part 4 state of a host and its commands | builder | P4.0 | `apple/BastionKit/Sources/BastionKit/Tools/ToolsStore.swift`, `.../Connection/ToolCommands.swift` |
| A402 | The tools drawer | screen | A401 | `apple/MacApp/Sources/BastionMacUI/Tools/ToolsDrawerView.swift` |
| A403 | The MCP servers sheet and `CommandSplit` | screen | A401 | `.../BastionMacUI/Tools/McpServersSheet.swift`, `.../BastionKit/Tools/CommandSplit.swift` |
| A404 | The OAuth catcher | builder | A401 | `.../BastionKit/Tools/OAuthCatcher.swift` |
| A405 | The sub-agents editor | screen | A401 | `.../BastionMacUI/Tools/SubAgentsEditor.swift` |
| A406 | The device tool on the device: the switches, the stream, the card, the allow list, the run | lead | A401 | `.../BastionKit/Tools/DeviceAllowList.swift`, `.../BastionKit/Tools/DeviceRequests.swift`, `.../BastionMacUI/Tools/DeviceCardPanel.swift`, `.../BastionKit/Connection/Connection.swift` (`setDeviceTool`, the `device` stream, the clock offset, the check of `host_id`) |
| A407 | The engine question card, the nested run row, nested chats in the list | screen | A401 | `.../BastionMacUI/Chat/NestedRunViews.swift`, `.../BastionKit/Chat/NestedRuns.swift` |
| A408 | The wiring of part 4 in the window | lead | A402 to A407 | `ShellModel.swift`, `Shell/FocusShellView.swift`, `AppModel.swift` (with `McpLoginFlow.run`; `HostRecord.firstHostID` and `deviceTool` written and saved), `Hosts/HostChipMenu.swift`, `Work/OrganizationSettingsSheet.swift`, `Chat/ChatBlockViews.swift`, `Chat/ChatListView.swift`, `Review/ReviewController.swift` (the arm of `.tools`), `Fixture/`, `BastionKit/.../Stores/HostStore.swift` |

**Waves.** 1: E401, E402, E403, E404, E405, E406, E409, E416, A401. 2: E407, E420, A402 to A405, A407. 3: E408, E412, A406. 4: E410, E415a. 5: E411. 6: E413, E415b, A408. 7: E414, E419. 8: E418, then E417 after part 5. Two cards of one wave never change the same file: `chats.rs` goes E411, E413, E414 in that order (by Needs), `device_tool.rs` E415a, then E415b, and `hub_upload.rs` is E420's only. The second check made the engine side two waves longer: E410 now comes before E411 (W27), and E415a waits for E412 (its test reads `list_chat_tools`).

**Main between waves.** From E420 (wave 2) the hub answers through the steps: it offers `run_agent` to every Claude chat, and `device_run` once a device registered (E415a), and a call of an outside tool that asks reaches `hub_approval::ask`. Their bodies are `not_built` until E414, E415b and E411, so such a call panics in its task. Nobody runs main between waves: the lead deploys part 4 to a host only after E419, and a pilot engine of the lead uses its own root (4.1 rule 2).

**A split.** When the skeleton shows that E410 or E413 passes about 400 lines of diff, the lead splits it before its wave: E410 into `E410a` the manager (6.2 to 6.5) and `E410b` the six commands; E413 into `E413a` the flags of the start (10.5, 12.3) and `E413b` the restart rule (10.6). The tests keep their names; each goes to the card that makes it pass.

**Test servers.** Every test server listens on `127.0.0.1:0` and gives its port to the code under test. No part 4 test uses a fixed port (decision 12 then has nothing to number). The servers and fixtures of the tests are made by P4.0 (21.2), never by a builder.

**How the tests reach the code.** Through `Engine::execute_from` (or `execute`) of a real engine on a temp root, started with `Engine::start_with` (16.1; `P4World` of `engine/work/tests/support/mod.rs`, the role `Host` unless the test asks for `P4World::local()`), with `Caller` values that the test makes (a device, the device `cli`, a `bastion mcp` connection): E410, E411, E412, E413, E414, E415a, E415b (with `Upper::watch_device` for the stream). E410's calls set the tool to "Always" first (`set_tool_state`, E412), so they need no question. Through a real connection of `bastion_net` (the guards of the local socket and the WebSocket): E419; its engine sits behind the test's `Relay` (an `Upper` that runs each command in a task of its own and turns a panic into an error that the test raises), so a body that is not built yet fails the test at once instead of after `PATIENCE`. By calling the module: E401, E402 (the `Store`), E403, E404 (pure), E405 (`run` against the fake hub of 5.5 rule 8), E406 (`McpClient` over a fake server), E407 (functions against a test server; the certificate test runs the test binary a second time as a child with `SSL_CERT_FILE` set to the fixture, so no constructor for tests is needed), E408 (functions against a test server), E409 (`SecretStore`), E416 (`device_run::run`), E420 (`ToolMemory` over a store in memory). The `pub` modules that tests in `tests/` reach: `tool_memory`, `mcp_servers` (`Retry`), `secrets`, `device_run` in `bastion-work` (`Servers` and the `impl Engine` items stay `pub(crate)`).

### 21.2 P4.0 in `engine/`

The engine writer of P4.0 does exactly this, in one commit, and runs `cargo build --workspace`, `cargo test --workspace` (every test that existed passes; the part 4 tests fail or panic with "not built yet"), and `cargo clippy --workspace --all-targets -- -D warnings`. A body marked `not_built("<ID>")` is `bastion_core::not_built("<ID>")`; every other body below is real code of P4.0.

**Cargo.** `engine/net/Cargo.toml`: `bastion-agent.workspace = true` (E407 implements `McpTransport` of the agent crate). `engine/work/Cargo.toml`: `bastion-net.workspace = true` (E410 uses `mcp_http` and `oauth`). No cycle: `agent` depends on neither. `bastion-protocol`'s build script: 22.3.

**The fixes of HEAD** (the schema of this card does not build without them; all done in P4.0):
- `engine/agent/src/claude/decode.rs:788`: `server: String::new(),` in the `ApprovalRequested` of an agent's question.
- `decode.rs`, `fn bound`: an arm `Some(Body::NestedRun(run)) => { bound_name(&mut run.chat_id); bound_name(&mut run.agent); bound_name(&mut run.model); bound_title(&mut run.title) }` (the helpers that the function already has; the second version said `bound_text`, which does not exist). P4F adds `bound_name(&mut requested.server)` to the arm of `ApprovalRequested`.
- `engine/agent/src/notes.rs`: `outcome_name` gets `pb::ApprovalOutcome::AllowAlways => "allow_always"` and `outcome_of` `"allow_always" => pb::ApprovalOutcome::AllowAlways`; `by_name` gets `pb::ApprovalBy::TimeLimit => "time_limit"` and `by_of` `"time_limit" => pb::ApprovalBy::TimeLimit`.
- `engine/work/src/chats.rs`: `parent_chat_id: String::new()` in `State::chat` (E414 fills it), and `disallowed_tools: Vec::new(), agents_json: String::new()` in the `Spec` that the start builds with every field (E413 fills them).
- `engine/cli/src/tool.rs`, `event_line`: an arm `Some(Event::NestedRun(run)) => ("nested_run", …)` (the chat, the agent and the title).

**The test changes of the lead** (AGENTS.md rule 3 lets only the lead change a test; each is a decision of the lead, as the count of `SCHEMA_VERSION`; all done in P4.0):
- `engine/agent/src/hub.rs`: `allowed_tools()` returns `format!("mcp__{SERVER_NAME}")`, and its doc comment says "The whole hub: the engine or the device asks before each call that changes something (CONTRACTS-4.md 5.4)".
- `engine/agent/tests/e40_hub.rs`, `e40_allowed_tools_names_the_tool_as_the_agent_does`: `assert_eq!(allowed_tools(), "mcp__bastion");`.
- `engine/work/tests/e37_chats.rs` (line 723): `assert_eq!(argv[12..14], ["--allowedTools", "mcp__bastion"]);` (still 14 arguments: no tool off, no sub-agent).
- `engine/agent/tests/e34_decoder.rs`, the helper `kind`: `Body::NestedRun(_) => "nested_run"`; `engine/work/tests/e37_chats.rs`, its event helper: the same arm. Both match every `Body`, so a new variant breaks them.
- `engine/store/src/lib.rs`: the **six** asserts of the count in its unit tests (`store.version()`, `SCHEMA_VERSION` and `StoreError::Newer { known }`) become 4.
- `apple/MacApp/Tests/BastionMacUITests/A35WiringTests.swift:66`: `case .terminal, .tools` in a `switch kind` with no `default`.
- The unit test in `engine/agent/src/claude/driver.rs` builds its own `Spec` with the literal `mcp__bastion__workspace_info`; it does not call `allowed_tools()` and stays as it is.

**`engine/store/src/lib.rs`.** `MIGRATIONS` becomes `[&str; 4]` with `include_str!("../../migrations/0005_part4.sql")` last (`[&str; 5]` after merge M1, behind `0004_part5.sql`; 4.1 rule 1). `pub mod tools; pub mod subagents;` and `pub use tools::{McpServerRow, McpToolRow, ToolStateRow}; pub use subagents::{DeviceToolRow, SubAgentRow};`. The six asserts above.

**`engine/core/src/limits.rs`.** Every engine name of section 16 with its row as the doc comment; the head comment adds "and of CONTRACTS-4.md section 16". Sizes are `usize`, counts `usize`, times `Duration`. P4F adds `MCP_ENV_NAME_MAX`, `MCP_HEADER_NAME_MAX` (64 each) and the derived `HUB_CALL_MAX = RUN_AGENT_MAX.saturating_add(HUB_APPROVAL_WAIT).saturating_add(DEVICE_REPLY_MARGIN)` (a `const`, so the sum is written once).

**`engine/core/src/secret.rs`** (new, real; `pub mod secret; pub use secret::Secret;` in `lib.rs`): `pub struct Secret(String)` with `new(String) -> Secret`, `expose(&self) -> &str`, `len(&self) -> usize`, `is_empty(&self) -> bool`, `Clone`, `PartialEq`, a `Debug` that prints `Secret(<n> bytes)`, no `Display`, no `Serialize`. It is in `core` because `net` (E407, E408) and `work` (E409, E410) both hold secrets; `engine/work/src/secrets.rs` re-exports it (`pub use bastion_core::Secret;`), so 7.3 holds.

**`engine/protocol`.** `build.rs`: `.skip_debug(["bastion.v1.SetMcpSecret"])` on the `prost_build::Config`. `src/lib.rs` (or the module that includes `pb`): `impl std::fmt::Debug for pb::SetMcpSecret` printing `SetMcpSecret { server_id: <its value>, slot: <its value>, value: <n> bytes }`. `src/ids.rs`: `StreamName::Device`, read from and written as `"device"`, with a unit test `e419_device_stream_name` (its prefix is E419's; it passes from P4.0).

**`engine/term/src/registry.rs`.**

```rust
/// Who sent a command or a subscribe (CONTRACTS-4.md 21.2).
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Caller {
    /// The device ID of the `hello`. Empty when not known (a call of `Upper::execute`).
    pub device_id: String,
    /// True on the local socket.
    pub local: bool,
    /// The number of the connection, from 1, unique in this run of the engine. 0: none.
    pub connection: u64,
}

/// What a subscriber of the `device` stream gets.
pub struct DeviceSubscription {
    /// The requests for this device that wait.
    pub reset: pb::DeviceReset,
    /// Each later event. `None`: this subscription ended, because the device
    /// tool is off for this device, or because the subscriber was too slow
    /// for its queue. A new `watch_device` tells which.
    pub events: tokio::sync::mpsc::Receiver<pb::device_event::Event>,
}

// In `trait Upper`, three new methods with default bodies:
fn execute_from(&self, command: pb::Command, caller: &Caller)
    -> Pin<Box<dyn Future<Output = pb::CommandResult> + Send>> { self.execute(command, caller.local) }
fn watch_device(&self, caller: &Caller)
    -> Pin<Box<dyn Future<Output = Result<DeviceSubscription, EngineError>> + Send>> {
    Box::pin(async move { Err(EngineError::new(ErrorCode::FailedPrecondition, "no device stream on this engine")) })
}
/// The connection of `caller` ended. Called once, after its last command.
fn connection_closed(&self, _caller: &Caller) {}
```

The five test implementations of `Upper` in `engine/net/tests/` build unchanged.

**`engine/net/src/conn.rs`** (as P4.0 wrote it). `serve` spawns `command_loop` at once with the receiver of a `oneshot::channel::<Caller>()`; `run` builds the `Caller { device_id: hello.device_id, local, connection }` after a good `hello` (its number from a static `AtomicU64`, from 1), sends it on the `oneshot`, then sends `welcome`. `command_loop` first awaits the `Caller`: a connection that never got past `hello` drops the sender, and the loop returns at once, takes no command and calls nothing. Then it calls `upper.execute_from(command, &caller)` where it called `upper.execute(command, local)`; `takes` and `beside` stay. After the queue of commands ends (the connection ended and dropped its sender), the loop calls `upper.connection_closed(&caller)` once; a command that runs beside may still run then, and that is the point: its call ends (5.3 rule 4). `subscribe_to` takes `&Caller`; its `match` gets `StreamName::Device => device_stream(registry, caller, handle, outbox)`: `upper.watch_device(&caller)`; an `Err` is a `stream_error` with its code and `ended` true; an `Ok` sends `resume_reset` with `reason` `SNAPSHOT_ONLY` and `device` = `reset`, then each event as `HostMessage.device_event { handle, event }`, and at `None` it calls `watch_device` again: an `Ok` gives a new reset on the same handle, a `FAILED_PRECONDITION` gives `stream_error` `FAILED_PRECONDITION` "The device tool is off for this device." with `ended` true. With no upper engine: `stream_error` `FAILED_PRECONDITION`.

**`engine/net/src/lib.rs`.** `pub mod mcp_http; pub mod oauth;`.

**`engine/work/src/engine.rs`.**
- `pub struct Waits { pub hub_approval: Duration, pub run_agent: Duration, pub device_approval: Duration, pub device_reply_margin: Duration, pub mcp_connect: Duration, pub mcp_call: Duration, pub mcp_retry_first: Duration, pub mcp_retry_max: Duration, pub oauth_login: Duration }` with `impl Default` from `limits.rs`, `#[derive(Debug, Clone)]`.
- `#[derive(Debug, Clone, Copy, PartialEq, Eq)] pub enum EngineRole { Host, Local }` (P4F, W26).
- `pub async fn start_with(options: EngineOptions, waits: Waits, role: EngineRole) -> Result<Engine, EngineError>`: the start. `#[doc(hidden)] pub async fn start_with_waits(options, waits)` is `start_with(options, waits, EngineRole::Host)`, and `start(options)` is `start_with(options, Waits::default(), EngineRole::Host)`. `engine/cli/src/bin/bastiond.rs` calls `start_with(options, Waits::default(), role)` with `Local` for `--role local` and `Host` else (P4F). E419 adds to `start_with` the start of part 4 (the order of 21.4).
- In `start_with`, after `load_chats` and before `publish_everything`: `engine.forget_revoked_devices().await` (P4F; its body does nothing until E415a, 14.2 rule 4).
- `Inner` gets: `role: EngineRole` (read by the guard of E419); `waits: Waits`; `secrets: tokio::sync::OnceCell<SecretStore>`; `tool_memory: tokio::sync::OnceCell<ToolMemory>`; `hub_calls: HubCalls` (`HubCalls::new()`, real and empty, 21.2 `hub_calls.rs`); `servers: Servers` (`Servers::new()`, real and empty); `devices: DeviceTools` (`DeviceTools::new()`, real and empty); `run_locks: std::sync::Mutex<HashSet<String>>` (13.2 rule 4).
- `pub(crate) async fn secrets(&self) -> Result<&SecretStore, EngineError>`: `get_or_try_init(|| SecretStore::open(self.paths()))`. `pub(crate) async fn tool_memory(&self) -> Result<&ToolMemory, EngineError>`: `get_or_try_init` of `ToolMemory::load` under the store lock, then `set_agents(agents())`, where the private `fn agents() -> Vec<(String, String)>` is the registry of 13.1 (before part 5: `[("claude", "Claude Code")]`; part 5 gives its registry here) (P4F). Both lazy, so no engine test that existed reaches a body of part 4. Never call `tool_memory()` inside `self.store(|s| …)` (4.2 rule 8).
- `execute_command(command, caller: &Caller)` and `run(body, caller: &Caller)` take the `Caller` in place of `local` (`local` is `caller.local`). `impl Upper for Engine`: `execute(command, local)` calls `execute_from` with `Caller { local, ..Default::default() }`; `execute_from` runs `execute_command`; `watch_device` calls `Engine::watch_device(&caller)` of `device_tool.rs`; `connection_closed` calls `Engine::hub_connection_closed(&caller)` of `hub_upload.rs`.
- **The arms of `run`** (each before the fallback):

```rust
Body::HubCall(call) => self.hub_call(call, caller).await.map(Outcome::HubReply),          // the arm of part 3, with `caller`
Body::UpsertMcpServer(up) => self.upsert_mcp_server(up).await.map(Outcome::McpServer),
Body::RemoveMcpServer(rm) => self.remove_mcp_server(&rm.server_id).await.map(done),
Body::SetMcpSecret(set) => self.set_mcp_secret(set).await.map(done),
Body::BeginMcpLogin(begin) => self.begin_mcp_login(begin).await.map(Outcome::McpLogin),
Body::FinishMcpLogin(finish) => self.finish_mcp_login(finish).await.map(Outcome::McpServer),
Body::ReconnectMcpServer(re) => self.reconnect_mcp_server(&re.server_id).await.map(Outcome::McpServer),
Body::ListChatTools(list) => self.list_chat_tools(&list.chat_id).await.map(Outcome::ChatTools),
Body::SetToolState(set) => self.set_tool_state(set).await.map(done),
Body::UpsertSubagent(up) => self.upsert_subagent(up).await.map(Outcome::Subagent),
Body::RemoveSubagent(rm) => self.remove_subagent(&rm.subagent_id).await.map(done),
Body::ReadSubagent(read) => self.read_subagent(&read.subagent_id).await.map(Outcome::Subagent),
Body::RegisterDevice(reg) => self.register_device(caller, reg).await.map(Outcome::Device),
Body::UnregisterDevice(_) => self.unregister_device(caller).await.map(done),
Body::AnswerDeviceRun(answer) => self.answer_device_run(caller, answer).await.map(done),
Body::RunDeviceCommand(run) => device_run::run(&run, &self.inner.options.home).await.map(Outcome::DeviceRunResult),
other => Err(EngineError::internal("a command", format!("{} is not a command of this engine", body_name(&other)))),
```

  `body_name(&Body) -> &'static str` (new, real) gives the snake-case name of the variant, so no field of a command reaches an error (finding 18). The guards of section 2 and 14.5 rule 1 are **not** in P4.0: E419 puts them before these arms.
- `is_stored` gets `Body::FinishMcpLogin(_) | Body::RunDeviceCommand(_)`. `beside` (in `impl Upper`) gets the "yes" rows of section 2: `RemoveMcpServer`, `BeginMcpLogin`, `FinishMcpLogin`, `ReconnectMcpServer`, `ListChatTools`, `ReadSubagent`, `RunDeviceCommand`, and `HubCall`.

**`engine/work/src/chats/hub_upload.rs`.**

```rust
/// Section 16.2 of CONTRACTS-3.md. Until card E420, the part 3 path;
/// E420 replaces this body with `self.hub_call_steps(call, caller).await`.
pub(crate) async fn hub_call(&self, call: pb::HubCall, caller: &Caller) -> Result<pb::HubReply, EngineError>;
/// CONTRACTS-4.md 5.3. Real code of P4.0, in this order.
pub(crate) async fn hub_call_steps(&self, call: pb::HubCall, caller: &Caller) -> Result<pb::HubReply, EngineError>;
/// The `bastion mcp` connection of `caller` ended (5.3, rule 4 of the end).
/// Real (P4F): `self.inner.hub_calls.end_connection(caller.connection)`.
pub(crate) fn hub_connection_closed(&self, caller: &Caller);
```

**The switch is E420's** (P4F, W27; the second version gave it to E411). The steps need E403 (`offered_hub_tools`), E404 (`step`) and E420 (`ToolMemory`); E420 comes last of the three, and its gate runs the `e37_` and `e40_` tests through the steps. From then on an outside tool in "Always" (or `workspace_info`) needs no card of E411, so E410's tests can call through `hub_call` before E411.

`hub_call_steps`: (1) the size check and the `HubContext` of part 3; (2) `let input = self.tool_memory().await?.input_for(&chat_facts)` (E420); (3) `let tools = tools::offered_hub_tools(&input)` (E403); (4) `match hub::step(&call.message, &context, &tools)` (E404): `Reply(r)` → `HubReply { reply: r.unwrap_or_default() }`; `Cancel { request_id }` → `self.inner.hub_calls.cancel(caller.connection, &request_id)`, empty reply; `Call { id, tool, arguments }` → (5) `let Some(guard) = self.inner.hub_calls.register(caller.connection, &id, &chat.chat_id) else { empty reply }`; (6) when `tool.asks`: `hub_approval::ask(self, &chat.chat_id, &tool, &arguments, &guard).await` (E411), whose `Asked::Ended` gives an empty reply, `Asked::Reply(outcome)` the reply of that outcome, `Asked::Run` goes on; (7) by `tool.kind`: `Outside { server, tool }` → `self.call_outside_tool(&server, &tool, arguments, &guard).await` (E410), `RunAgent` → `self.run_agent(&chat, arguments, &guard).await` (E414), `DeviceRun` → `self.device_run(&chat, arguments, &guard).await` (E415b), `WorkspaceInfo` → `step` never gives it, so a text error "internal: workspace_info is answered by the hub"; (8) `Some(outcome)` → `HubReply { reply: hub::call_reply(&id, &outcome) }`, `None` → an empty reply. `chat_facts` is `ChatFacts { chat_id, organization_id, workspace_id, family, nested: !parent.is_empty() }` (21.2 `tool_memory.rs`).

**Signature files** (each body `not_built("<ID>")` unless marked real; doc comments say what this contract says):

`engine/store/src/tools.rs` (E401):

```rust
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpServerRow { pub server_id: String, pub name: String, pub transport: String, pub command: Vec<String>,
    pub env_names: Vec<String>, pub url: String, pub auth: String, pub header_name: String, pub enabled: bool,
    pub oauth_issuer: String, pub oauth_redirect_uri: String, pub created_ms: u64 }
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct McpToolRow { pub server_id: String, pub position: u32, pub tool: String, pub hub_name: Option<String>,
    pub description: String, pub input_schema: String, pub read_only: bool, pub listed_ms: u64 }
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ToolStateRow { pub organization_id: String, pub workspace_id: String, pub key: String, pub state: String, pub changed_ms: u64 }
impl Store {
    pub fn mcp_servers(&self) -> Result<Vec<McpServerRow>>;                       // by name
    pub fn mcp_server(&self, server_id: &str) -> Result<Option<McpServerRow>>;
    /// Insert or replace. A new name renames the keys `server:<old>` and `hub:<old>__…` and the
    /// `hub_name` of its tools, in the same transaction. `reset_always`: every `always` row of
    /// `hub:<name>__…` becomes `on` (6.1); the answer is the organizations whose rows changed.
    pub fn upsert_mcp_server(&self, row: &McpServerRow, reset_always: bool, now_ms: u64) -> Result<Vec<String>>;
    /// `NotFound`. Its tools go by cascade; its keys in the same transaction (4.2 rule 3).
    pub fn remove_mcp_server(&self, server_id: &str) -> Result<()>;
    pub fn set_oauth_client(&self, server_id: &str, issuer: &str, redirect_uri: &str) -> Result<()>;
    pub fn mcp_tools(&self) -> Result<Vec<McpToolRow>>;                           // by server_id, position
    pub fn replace_mcp_tools(&self, server_id: &str, tools: &[McpToolRow]) -> Result<()>;
    pub fn tool_states(&self) -> Result<Vec<ToolStateRow>>;
    pub fn set_tool_state(&self, row: &ToolStateRow) -> Result<()>;
    pub fn remove_tool_state(&self, organization_id: &str, workspace_id: &str, key: &str) -> Result<()>;
    pub fn agent_tools(&self, family: &str) -> Result<Option<Vec<String>>>;
    pub fn set_agent_tools(&self, family: &str, tools: &[String], now_ms: u64) -> Result<()>;
}
```

`engine/store/src/subagents.rs` (E402):

```rust
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SubAgentRow { pub subagent_id: String, pub organization_id: String, pub name: String, pub family: String,
    pub description: String, pub prompt: String, pub model: String, pub tools: Vec<String>, pub updated_ms: u64 }
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceToolRow { pub device_id: String, pub name: String, pub paired_ms: u64, pub seen_ms: u64 }
impl Store {
    pub fn subagents(&self) -> Result<Vec<SubAgentRow>>;                         // empty prompts; by organization, family, name
    pub fn subagents_of(&self, organization_id: &str, family: &str) -> Result<Vec<SubAgentRow>>; // with prompts, by name
    pub fn subagent(&self, subagent_id: &str) -> Result<Option<SubAgentRow>>;   // with its prompt
    pub fn count_subagents(&self, organization_id: &str, family: &str) -> Result<usize>;
    pub fn upsert_subagent(&self, row: &SubAgentRow) -> Result<()>;             // `Exists` for the name
    pub fn remove_subagent(&self, subagent_id: &str) -> Result<()>;             // `NotFound`
    pub fn device_tools(&self) -> Result<Vec<DeviceToolRow>>;                   // by name with no case
    pub fn upsert_device_tool(&self, row: &DeviceToolRow) -> Result<()>;        // `Exists` for a name of another device
    pub fn remove_device_tool(&self, device_id: &str) -> Result<bool>;
    pub fn set_device_seen(&self, device_id: &str, seen_ms: u64) -> Result<()>;
    pub fn parent_chat_id(&self, chat_id: &str) -> Result<String>;              // `NotFound` for no chat
    pub fn parent_chat_ids(&self) -> Result<HashMap<String, String>>;           // only chats with a parent
    /// Writes only when the column is ''. The same value again: Ok. Another value: `Refused`.
    pub fn set_parent_chat_id(&self, chat_id: &str, parent_chat_id: &str) -> Result<()>;
}
```

`engine/agent/src/tools.rs` (E403; `pub mod tools;` in `lib.rs`):

```rust
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Family { Claude, Codex, OpenCode }
impl Family {
    /// `claude` → Claude; `codex` → Codex; `acp` with the flavor `opencode` → OpenCode; else None.
    pub fn of(kind: &str, flavor: &str) -> Option<Family>;
    pub fn name(self) -> &'static str;                 // "claude", "codex", "opencode"
    /// The fixed lists of 10.3 (Codex, OpenCode). Empty for Claude.
    pub fn builtins(self) -> &'static [&'static str];
}
pub fn hub_name(server: &str, tool: &str, taken: &HashSet<String>) -> Option<String>;
pub fn assign_hub_names(server: &str, tools: &[String], before: &HashMap<String, String>) -> Vec<Option<String>>;
pub fn parse_key(key: &str) -> Option<ToolKey>;      // 10.1; None for a key that does not parse
/// 13.2 rule 3: empty, or 1 to SUBAGENT_MODEL_MAX_BYTES, no space, no control character, not starting with '-'.
pub fn is_model_name(model: &str) -> bool;
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ToolKey { Builtin { family: Family, name: String }, Hub(String), Server(String) }
#[derive(Debug, Clone, PartialEq)]
pub struct ServerFacts { pub name: String, pub state: pb::McpServerState, pub tools: Vec<McpToolRow> }
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ChatToolsInput {
    pub chat_id: String,
    pub family: Option<Family>,
    /// 10.3: the built-in list; None when the agent never reported (Claude) or has no family.
    pub builtins: Option<Vec<String>>,
    pub organization: HashMap<String, pb::ToolState>, // key → state of the organization rows
    pub workspace: HashMap<String, pb::ToolState>,    // key → state of the workspace rows
    pub servers: Vec<ServerFacts>,                    // by name
    pub devices: Vec<(String, bool)>,                 // name, connected; by name with no case
    pub agents: Vec<(String, String)>,                // the registry: id, name
    pub nested: bool,
    pub outside: bool,                                // 5.2
}
#[derive(Debug, Clone, PartialEq)]
pub enum HubToolKind { WorkspaceInfo, RunAgent, DeviceRun, Outside { server: String, tool: String } }
#[derive(Debug, Clone, PartialEq)]
pub struct HubTool { pub hub_name: String, pub description: String, pub input_schema: serde_json::Value,
    pub kind: HubToolKind, pub offered: bool, pub why: String, pub asks: bool,
    pub read_only: bool }                             // 5.2: `workspace_info`, or `mcp_tool.read_only` (E417)
pub fn chat_tools(input: &ChatToolsInput) -> pb::ChatTools;
/// Every hub tool of the chat in the order of 5.2, `offered` false ones included (a call of
/// one is refused with its `why`); a tool whose state is OFF is in the list with `offered` false
/// and `why` "This tool is off in Bastion.". `HUB_TOOLS_MAX` counts the offered ones.
pub fn offered_hub_tools(input: &ChatToolsInput) -> Vec<HubTool>;
```

`McpToolRow` comes from `bastion_store` (the agent crate depends on the store crate already).

`engine/agent/src/hub.rs` (E404, new items beside the old):

```rust
#[derive(Debug, Clone, PartialEq)]
pub enum HubStep { Reply(Option<String>), Call { id: serde_json::Value, tool: HubTool, arguments: serde_json::Value },
    Cancel { request_id: serde_json::Value } }
#[derive(Debug, Clone, PartialEq)]
pub enum CallOutcome {
    /// The `result` of an outside server, passed as it came (6.5 rule 4).
    Result(serde_json::Value),
    /// A text for the agent.
    Text { text: String, is_error: bool },
    /// A JSON-RPC error of the server (6.5 rule 5).
    ServerError { server: String, code: i64, message: String },
}
pub fn step(message: &str, ctx: &HubContext, tools: &[HubTool]) -> HubStep;
pub fn call_reply(id: &serde_json::Value, outcome: &CallOutcome) -> String;
```

`engine/cli/src/mcp.rs` (E405): the signature of `run` stays; its doc comment becomes 5.5.

`engine/agent/src/mcp_client.rs` (E406; `pub mod mcp_client;`):

```rust
/// Carries whole JSON-RPC messages. `send` returns when the message is handed over, never when
/// its answer comes; answers and requests of the server come through `recv`.
pub trait McpTransport: Send + 'static {
    fn send(&mut self, message: String) -> impl Future<Output = Result<(), McpClientError>> + Send;
    /// `Ok(None)`: the connection ended.
    fn recv(&mut self) -> impl Future<Output = Result<Option<String>, McpClientError>> + Send;
}
pub struct StdioTransport { _private: () }
impl StdioTransport { pub fn new(stdin: tokio::process::ChildStdin, stdout: tokio::process::ChildStdout) -> StdioTransport; }
impl McpTransport for StdioTransport { /* not_built("E406") */ }
#[derive(Debug, Clone, PartialEq)]
pub struct ServerTool { pub name: String, pub description: String, pub input_schema: serde_json::Value, pub read_only: bool }
#[derive(Debug, thiserror::Error)]
pub enum McpClientError {
    #[error("the server did not answer in time")] Timeout,
    #[error("the server did not speak MCP: {0}")] NotMcp(String),
    #[error("the connection ended")] Closed,
    #[error("a message above the limit")] TooLarge,
    #[error("{0}")] Transport(String),
}
#[derive(Clone)]
pub struct McpClient { _private: () }
pub enum ServerEvent { ToolsChanged, Closed }
impl McpClient {
    /// The handshake of 6.4 rule 1 within `wait` for each answer, then the list. One reader task.
    pub async fn start<T: McpTransport>(transport: T, version: &str, wait: Duration)
        -> Result<(McpClient, Vec<ServerTool>, tokio::sync::mpsc::Receiver<ServerEvent>), McpClientError>;
    pub async fn list_tools(&self, wait: Duration) -> Result<Vec<ServerTool>, McpClientError>;
    /// Dropping the future before the answer sends `notifications/cancelled` for it.
    pub async fn call(&self, tool: &str, arguments: serde_json::Value, wait: Duration)
        -> Result<Result<serde_json::Value, (i64, String)>, McpClientError>;
    pub async fn close(&self);
}
```

`engine/net/src/mcp_http.rs` (E407):

```rust
pub trait TokenSource: Send + Sync + 'static {
    fn token(&self) -> Pin<Box<dyn Future<Output = Result<Secret, HttpError>> + Send + '_>>;
    /// The server answered 401 with `token`: refresh once (8.4).
    fn refused(&self, token: &Secret) -> Pin<Box<dyn Future<Output = Result<Secret, HttpError>> + Send + '_>>;
}
#[derive(Clone)]
pub enum LoginHeader { None, Header { name: String, value: Secret }, Bearer(Arc<dyn TokenSource>) }
#[derive(Debug, Clone, Copy)]
pub struct HttpWaits { pub connect: Duration, pub answer: Duration }
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum HttpError {      // each Display is the fixed text of section 18; `at` is the origin and path only
    #[error("The server could not be reached.")] Unreachable { at: String, cause: String },
    #[error("The certificate of the server is not valid.")] Certificate { at: String, cause: String },
    #[error("The server did not answer in time.")] Timeout { at: String },
    #[error("The server did not speak MCP.")] NotMcp { at: String, cause: String },
    #[error("The server refused the login.")] Refused { at: String },
    #[error("The server answered with a redirect.")] Redirect { at: String },
    #[error("The server did not speak MCP.")] TooLarge { at: String },
    #[error("Log in to use this server.")] NeedsLogin,
}
pub struct HttpTransport { _private: () }
impl HttpTransport { pub fn new(url: &str, login: LoginHeader, version: &str, waits: HttpWaits) -> Result<HttpTransport, HttpError>; }
impl McpTransport for HttpTransport { /* not_built("E407") */ }
/// One HTTPS (or loopback HTTP) request, no redirect followed, a body of at most `max_bytes`. For OAuth (E408).
pub struct HttpAnswer { pub status: u16, pub headers: Vec<(String, String)>, pub body: Vec<u8> }
pub async fn request(method: &str, url: &str, headers: &[(&str, &str)], body: Option<Vec<u8>>,
    max_bytes: usize, waits: HttpWaits, allow_loopback_http: bool) -> Result<HttpAnswer, HttpError>;
pub struct SseReader { _private: () }
impl SseReader { pub fn new() -> SseReader; pub fn push(&mut self, bytes: &[u8]) -> Vec<String>; } // the data of each event
```

`engine/net/src/oauth.rs` (E408):

```rust
#[derive(Debug, Clone, PartialEq)]
pub struct Discovery { pub issuer: String, pub authorization_endpoint: String, pub token_endpoint: String,
    pub registration_endpoint: Option<String>, pub scope: Option<String>, pub resource: String }
#[derive(Debug, Clone)]
pub struct OAuthClient { pub client_id: String, pub client_secret: Option<Secret> }
#[derive(Debug, Clone)]
pub struct Token { pub access_token: Secret, pub refresh_token: Option<Secret>, pub expires_at_ms: u64, pub scope: String }
impl Token { pub fn to_secret(&self) -> Secret; pub fn from_secret(value: &Secret) -> Result<Token, OAuthError>; }
impl OAuthClient { pub fn to_secret(&self) -> Secret; pub fn from_secret(value: &Secret) -> Result<OAuthClient, OAuthError>; }
pub struct Flow { pub flow_id: String, pub server_id: String, pub discovery: Discovery, pub client: OAuthClient,
    pub new_client: bool, pub redirect_uri: String, pub expires_ms: u64, /* private: the verifier, the state */ }
pub struct Flows { _private: () }
impl Flows {
    pub fn new(wait: Duration) -> Flows;
    pub fn begin(&self, server_id: &str, discovery: Discovery, client: OAuthClient, new_client: bool, redirect_uri: &str, now_ms: u64) -> pb::McpLogin;
    /// `FlowNotFound`; `StateMismatch` keeps the flow (8.3 rule 1).
    pub fn take(&self, server_id: &str, flow_id: &str, state: &str, now_ms: u64) -> Result<Flow, OAuthError>;
}
pub async fn discover(server_url: &str, waits: HttpWaits) -> Result<Discovery, OAuthError>;
pub async fn register(discovery: &Discovery, redirect_uri: &str, waits: HttpWaits) -> Result<OAuthClient, OAuthError>;
pub async fn exchange(flow: &Flow, code: &str, now_ms: u64, waits: HttpWaits) -> Result<Token, OAuthError>;
pub async fn refresh(discovery: &Discovery, client: &OAuthClient, token: &Token, now_ms: u64, waits: HttpWaits) -> Result<Token, OAuthError>;
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum OAuthError {     // each Display is a fixed text of section 18; `at` holds no query
    #[error("The server has no login data.")] NoLoginData { at: String },
    #[error("The login data of the server does not match its URL.")] Mismatch { at: String },
    #[error("The login server could not be reached.")] Unreachable { at: String, cause: String },
    #[error("The login server does not support PKCE.")] NoPkce,
    #[error("This server needs a client ID that Bastion cannot register.")] NoRegistration,
    #[error("The registration of Bastion failed.")] RegistrationFailed { cause: String },
    #[error("The login page refused the login.")] Refused,
    #[error("The token request failed.")] TokenFailed { cause: String },
    #[error("The login took too long, or the engine restarted. Log in again.")] FlowNotFound,
    #[error("the state of the redirect is not the one of the login")] StateMismatch,
    #[error("The login expired. Log in again.")] LoginAgain,
}
```

`engine/work/src/secrets.rs` (E409): 7.3, with `pub use bastion_core::Secret;` and `impl From<SecretError> for EngineError` (`Corrupt` → `FAILED_PRECONDITION`, `Io` → `INTERNAL`). `engine/cli/src/doctor.rs`: the check `secrets` as a function `fn check_secrets(paths: &Paths) -> Check` (the type of the other checks) whose body is `not_built("E409")`, **not yet called** by the list of checks (E409 adds the call), so `bastion doctor` keeps working. `pub mod secrets;` in `engine/work/src/lib.rs`: `engine/work/tests/e409_secrets.rs` uses `SecretStore`. The doctor test is `e409_doctor_check_secrets` in `engine/cli/tests/e409_doctor.rs`.

`engine/work/src/tool_memory.rs` (E420; `pub mod tool_memory;`, so `engine/work/tests/e420_tool_memory.rs` reaches it):

```rust
#[derive(Debug, Clone, PartialEq)]
pub struct ChatFacts { pub chat_id: String, pub organization_id: String, pub workspace_id: String,
    pub family: Option<Family>, pub nested: bool }
pub struct ToolMemory { _private: () }
impl ToolMemory {
    /// Reads the servers, their tools, the tool states, the devices and the `agent_tools` rows.
    pub fn load(store: &Store) -> Result<ToolMemory, StoreError>;
    pub fn set_server(&self, row: McpServerRow);
    pub fn set_server_state(&self, server_id: &str, state: pb::McpServerState);
    pub fn remove_server(&self, server_id: &str);
    pub fn set_tools(&self, server_id: &str, tools: Vec<McpToolRow>);
    pub fn set_tool_state(&self, organization_id: &str, workspace_id: &str, key: &str, state: Option<pb::ToolState>);
    /// P4F: every row of the tool profile, as `Store::tool_states` reads it now, replaces
    /// all the tool states of the memory (after a rename, a remove, a reset, tools that left).
    pub fn set_tool_states(&self, rows: Vec<ToolStateRow>);
    pub fn remove_workspace(&self, workspace_id: &str);
    pub fn set_devices(&self, devices: Vec<(String, bool)>);
    /// The last built-in list of a chat (10.3), and the `agent_tools` row of its family.
    pub fn set_chat_builtins(&self, chat_id: &str, family: Family, tools: Vec<String>);
    pub fn set_agents(&self, agents: Vec<(String, String)>);
    /// Every field of `ChatToolsInput` for this chat (10.4). `outside` is true since E417 (5.2;
    /// before, `family == Some(Claude)`).
    pub fn input_for(&self, chat: &ChatFacts) -> ChatToolsInput;
    /// The sorted hub names that `tools/list` offers the chat: a part of the digest of 10.6.
    pub fn offered_names(&self, chat: &ChatFacts) -> Vec<String>;
    /// E417: the sorted offered hub names that say `readOnlyHint` (5.2): a part of the digest of 10.6.
    pub fn read_only_names(&self, chat: &ChatFacts) -> Vec<String>;
    /// E417: the built-in tools of the chat's family (10.3) that are `OFF` for it, in the order
    /// of 10.3; empty for Claude and for no family (10.5).
    pub fn off_builtins(&self, chat: &ChatFacts) -> Vec<String>;
}
```

`engine/work/src/mcp_servers.rs` (E410; `pub mod mcp_servers;`, so `e410_retry_doubles_up_to_max` reaches `Retry`; `Servers` and the `impl Engine` items stay `pub(crate)`): `pub(crate) struct Servers { _private: () }` with a real `Servers::new()` (E410 adds its private fields: the running servers, and the lazy `PATH` of the login shell of 6.2 rule 8); `pub struct Retry` with `new(first, max)`, `next(&mut self) -> Duration`, `reset(&mut self)`; `impl Engine`: `upsert_mcp_server(&self, pb::UpsertMcpServer) -> Result<pb::McpServer, EngineError>`, `remove_mcp_server(&self, &str) -> Result<(), EngineError>`, `set_mcp_secret(&self, pb::SetMcpSecret) -> Result<(), EngineError>`, `begin_mcp_login(&self, pb::BeginMcpLogin) -> Result<pb::McpLogin, EngineError>`, `finish_mcp_login(&self, pb::FinishMcpLogin) -> Result<pb::McpServer, EngineError>`, `reconnect_mcp_server(&self, &str) -> Result<pb::McpServer, EngineError>`, `start_mcp_servers(&self)` (6.4 rule 6; E419 calls it), `stop_mcp_servers(&self)` (async; E419 calls it at the stop), `call_outside_tool(&self, server: &str, tool: &str, arguments: Value, guard: &CallGuard) -> Option<CallOutcome>`, and `mcp_server_snapshot(&self) -> Vec<pb::McpServer>` (for `HostSnapshot`). All `pub(crate)`, all async but `start_mcp_servers` and the snapshot.

`engine/work/src/tool_profile.rs` (E412; `pub(crate) mod tool_profile;`): `impl Engine`: `list_chat_tools(&self, &str) -> Result<pb::ChatTools, EngineError>`, `set_tool_state(&self, pb::SetToolState) -> Result<(), EngineError>`, `upsert_subagent(&self, pb::UpsertSubAgent) -> Result<pb::SubAgent, EngineError>`, `remove_subagent(&self, &str) -> Result<(), EngineError>`, `read_subagent(&self, &str) -> Result<pb::SubAgent, EngineError>`, `subagent_snapshot(&self) -> Result<Vec<pb::SubAgent>, EngineError>`, and the pure `pub fn check_subagent(&pb::SubAgent) -> Result<(), EngineError>` (12.1).

`engine/work/src/chats/hub_calls.rs` (**real code of P4F**, W27; the second version gave it to E411): `HubCalls` with `new()`; `register(&self, connection: u64, id: &Value, chat_id: &str) -> Option<CallGuard>` (None: the key was cancelled before; that kept key is used up), `cancel(&self, connection: u64, id: &Value)` (ends a live call, else keeps the key: the last `HUB_CALLS_MAX` of each connection), `end_chat(&self, chat_id: &str)`, `end_connection(&self, connection: u64)` (also drops its kept keys); `CallGuard` (dropping it removes its own key, never a later call's with the same key) with `async fn ended(&self)` (cancel safe) and `fn chat_id(&self) -> &str`. The key is the connection and the JSON text of the `id`. Its unit tests (`e411_calls_…`, four) pass from P4F. E411 calls `end_chat` from `chats.rs`.

`engine/work/src/chats.rs` (P4F): the hook `pub(crate) fn tools_changed(&self, organization_id: &str, workspace_id: &str)` of 10.6 rule 2, with a body that does nothing; E413 writes it. `State::chat` keeps `parent_chat_id: String::new()` until E414.

`engine/work/src/chats/hub_approval.rs` (E411): `pub(crate) enum Asked { Run, Reply(CallOutcome), Ended }`; `pub(crate) async fn ask(engine: &Engine, chat_id: &str, tool: &HubTool, arguments: &Value, guard: &CallGuard) -> Asked`; and `pub(crate) async fn answer_engine_question(engine: &Engine, answer: &pb::AnswerApproval) -> Result<(), EngineError>`, which `answer_approval` of `chats.rs` calls for a `hub-` request (E411 adds that call). `engine/agent/src/notes.rs`: `pub fn hub_approval(request_id: &str, tool_name: &str, title: &str, description: &str, input: &serde_json::Value, server: &str) -> Vec<u8>` and `pub fn nested_run(chat_id: &str, agent: &str, model: &str, title: &str) -> Vec<u8>` (E411).

`engine/work/src/chats/run_agent.rs` (E414): `impl Engine { pub(crate) async fn run_agent(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome> }`.

`engine/work/src/device_tool.rs` (E415a, E415b; `pub(crate) mod device_tool;`): `pub(crate) struct DeviceTools { _private: () }` with a real `new()`; `impl Engine`: E415a `register_device(&self, caller: &Caller, pb::RegisterDevice) -> Result<pb::DeviceTool, EngineError>`, `unregister_device(&self, caller: &Caller) -> Result<(), EngineError>`, `watch_device(&self, caller: &Caller) -> Result<DeviceSubscription, EngineError>`, `device_snapshot(&self) -> Result<Vec<pb::DeviceTool>, EngineError>`, `async fn forget_revoked_devices(&self)` (P4F: called by `start_with` at each start; its P4.0 body does nothing, so every engine starts before E415a; E415a reads the devices file with `bastion_net::devices::DeviceStore` and removes the rows of devices that are revoked or unknown, logging an error and going on); E415b `answer_device_run(&self, caller: &Caller, pb::AnswerDeviceRun) -> Result<(), EngineError>`, `device_run(&self, chat: &pb::Chat, arguments: Value, guard: &CallGuard) -> Option<CallOutcome>`.

`engine/work/src/device_run.rs` (E416; `pub mod device_run;`): `pub async fn run(command: &pb::RunDeviceCommand, home: &Path) -> Result<pb::DeviceRunResult, EngineError>` (14.5 rules 2 to 9; the checks of rule 1 are E419's guard; the shell gets `HOME` = `home` and no `ZDOTDIR`, 14.5 rule 5).

`engine/agent/src/claude/driver.rs`: `Spec` gets `pub disallowed_tools: Vec<String>` and `pub agents_json: String` (empty: no flag), both empty by `Default`; `arguments` does not read them yet (E413 does). No test builds a `Spec` with every field; the start in `engine/work/src/chats.rs` does, and P4.0 gave it the two empty fields (the fixes of HEAD above).

`create_chat` and `update_chat` keep the model check of part 3 until E414 replaces it with `tools::is_model_name`: `e414_create_chat_refuses_a_bad_model` fails on an assertion (not on `not_built`) until E414, and so does `e414_chat_has_parent_chat_id` once E402 is merged.

**Acceptance tests** (each in its card; they exist after P4.0 and fail): `engine/store/tests/e401_tools.rs`, `engine/store/tests/e402_subagents.rs`, `engine/agent/tests/e403_tools.rs`, `engine/agent/tests/e404_hub_step.rs`, `engine/cli/tests/e405_mcp_calls.rs`, `engine/agent/tests/e406_mcp_client.rs`, `engine/net/tests/e407_mcp_http.rs`, `engine/net/tests/e408_oauth.rs`, `engine/work/tests/e409_secrets.rs`, `engine/cli/tests/e409_doctor.rs`, `engine/work/tests/e410_mcp_servers.rs`, `engine/agent/tests/e411_notes.rs`, `engine/work/tests/e411_hub_approval.rs`, `engine/work/tests/e412_tool_profile.rs`, `engine/work/tests/e413_claude_start.rs`, `engine/work/tests/e414_run_agent.rs`, `engine/work/tests/e415a_device_register.rs`, `engine/work/tests/e415b_device_run.rs`, `engine/work/tests/e416_device_run.rs`, `engine/work/tests/e419_wiring.rs` (with a real connection: `bastion_net` over the local socket and the WebSocket of a test engine), `engine/work/tests/e420_tool_memory.rs`, and the unit test `e419_device_stream_name` in `engine/protocol/src/ids.rs`. Their test names are in each card. P4F moved `e419_chat_has_parent_chat_id` to E414 as `e414_chat_has_parent_chat_id` (it now restarts the engine, because the parent is written behind the engine), and added `e401_tool_that_leaves_loses_always`, `e411_always_over_a_workspace_on_row`, `e413_server_ready_later_needs_no_restart`, `e420_set_tool_states_replaces_all`, `a406_requestAgainDuringRunIsNotShown`, and cases to `e403_not_offered_reasons`, `e403_limit_sums`, `e410_upsert_checks`, `e410_path_of_the_login_shell`, `e416_runs_in_the_login_shell`, `e419_run_device_command_only_on_local`, `e420_offered_names_sorted`, `a402_notOfferedShowsWhy` and `a403_validationMatchesContract`.

**Test support** (P4.0, no secret in any): `engine/cli/tests/support/fake_hub.rs` (5.5 rule 8); `engine/agent/tests/support/fake_mcp_server.py` (a stdio MCP server whose answers, pages, delays, pings and requests the test sets by arguments); `engine/work/tests/support/mcp_echo.py` (a stdio server with one tool `echo` that answers `ok` when `TOKEN` is the value of its argument `expect`, and prints the value of `TOKEN` to stderr; P4F adds `--start-delay <s>`, a slow start); `engine/work/tests/support/mod.rs` (`P4World`: a real engine on a temp root with `Engine::start_with`, the role `Host`, or `Local` with `P4World::local()`; its `home` is a temp folder, so the login shell reads no profile of the owner) and `engine/work/tests/support/http.rs` (an MCP server over HTTP on `127.0.0.1:0` for the engine tests, `HttpServer` and `mcp_handler`); `engine/net/tests/support/http_server.rs` (an HTTP/1.1 test server on `127.0.0.1:0` whose answers each test scripts, with TLS from the fixture below); `engine/net/tests/fixtures/self-signed.pem` and `self-signed.key` (a certificate for `127.0.0.1` that no system trusts, made once by the lead with `openssl req -x509`, valid 100 years; not a secret); `tests/fixtures/p4/` (the `init` frame of D1 with one agent MCP tool added, for E403 and E413).

**`tasks/xfail.txt`**, one line each: `E401`, `E402`, `E403`, `E404`, `E405`, `E406`, `E407`, `E408`, `E409`, `E410`, `E411`, `E412`, `E413`, `E414`, `E415a`, `E415b`, `E416`, `E417`, `E418`, `E419`, `E420`, `A401`, `A402`, `A403`, `A404`, `A405`, `A406`, `A407`, `A408`. The lead removes a line in the commit that merges the card.

### 21.3 P4.0 in `apple/`

The app writer of P4.0 does exactly this, in one commit, and runs `swift build` and `swift test` of both packages (every test that existed passes; the part 4 tests fail or stop at "not built yet" and are left out by `xfail.txt`).

- `apple/BastionKit/Sources/BastionKit/Proto/bastion.pb.swift`: already generated from the schema of this card (it has `BNMcpServer`); P4.0 does not generate it again (`protoc-gen-swift` is not on the `PATH` of the sandbox). Every `switch` of the two packages that no longer compiles (a new case of an enum, a new `oneof`) gets the arm that the nearest arm gives an unknown value; no behavior: `HostStore.swift` (the seven host events of part 4), `Connection.swift` (`.device` of a reset, `.deviceEvent` of a host message), and the test `A35WiringTests.swift:66` (`case .terminal, .tools`, 21.2).
- `Proto/SecretDebug.swift` (new, real): `extension BNSetMcpSecret { public var debugDescription: String }` printing `SetMcpSecret(serverID: …, slot: …, value: <n> bytes)`.
- `Codec/IDs.swift`: `StreamName.device`, read from and written as `"device"` (real). A test `a401_deviceStreamName` (its prefix is A401's; it passes from P4.0).
- `Limits.swift`: the names of 22.2, in the lower camel case of the file (`MCP_SERVER_NAME_MAX` → `mcpServerNameMax`), times as `TimeInterval`.
- `BastionKit/Hosts/HostRecord.swift` (P4F, the lead's choice, W29): two optional fields, `public var firstHostID: String?` (the `Welcome.host_id` of the first connection of the record, 14.2 rule 6) and `public var deviceTool: DeviceToolSwitches?` (the two switches of 14.2; `nil` is both off). Optional, so the records file that exists still decodes, and `init` keeps its signature. A408 writes both and saves the file; A406 tests the check with `expectedHostID` directly.
- `MacApp/Sources/BastionMacUI/ShellModel.swift`: `DrawerKind.tools` last, title "Tools", symbol `wrench.and.screwdriver`, empty text "Open a chat to see its tools."; `Shell/ShellMarks.swift`: a mark for it; `Review/ReviewController.swift`: `case .tools` beside `case .terminal` in each `switch` (no behavior; A408 gives it its drawer). The `a02_` tests iterate `DrawerKind.allCases`; the writer checks that they pass with five drawers, and stops and tells the lead if one does not.
- **Signature files** (every body `notBuilt("<ID>")`, every type `Sendable`, stores `@MainActor` as `HostStore`):
  - `BastionKit/Tools/ToolsStore.swift` (A401): `@MainActor public final class ToolsStore` with `servers: [BNMcpServer]`, `subagents: [BNSubAgent]`, `devices: [BNDeviceTool]`, `init()`, `apply(snapshot: BNHostSnapshot)`, `apply(event: BNHostEvent) -> ToolsChange?` (`enum ToolsChange: Equatable, Sendable { case servers, subagents, devices, tools(organizationID: String, workspaceID: String) }`, with `func asksForChat(organizationID:workspaceID:) -> Bool`: the rule of 11.3).
  - `BastionKit/Connection/ToolCommands.swift` (A401): `extension Connection` with one `async throws` function for each command of section 2 but `run_device_command` and the three device commands of the host: `upsertMcpServer(_:) -> BNMcpServer`, `removeMcpServer(_:)`, `setMcpSecret(serverID:slot:value:)`, `beginMcpLogin(serverID:redirectPort:) -> BNMcpLogin`, `finishMcpLogin(serverID:flowID:code:state:error:) -> BNMcpServer`, `reconnectMcpServer(_:) -> BNMcpServer`, `listChatTools(_:) -> BNChatTools`, `setToolState(organizationID:workspaceID:key:state:)`, `upsertSubAgent(_:) -> BNSubAgent`, `removeSubAgent(_:)`, `readSubAgent(_:) -> BNSubAgent`; and, for A406, `registerDevice(name:) -> BNDeviceTool`, `unregisterDevice()`, `answerDeviceRun(requestID:decision:result:)`, `runDeviceCommand(_:cwd:timeoutS:) -> BNDeviceRunResult`.
  - `BastionKit/Tools/CommandSplit.swift` (A403): `public enum CommandSplit { public static func split(_ line: String) throws -> [String] }`, `public struct CommandSplitError: Error, Equatable`. Not `CommandLine`: that name is the standard library's, and `main.swift` uses `CommandLine.arguments`.
  - `BastionKit/Tools/OAuthCatcher.swift` (A404): `public final class OAuthCatcher: Sendable` with `init(wait: TimeInterval)`, `start() async throws -> UInt16` (the port), `redirect(forState:) async throws -> OAuthRedirect`, `stop()`, and `static func mayOpen(_ url: URL, serverURL: URL) -> Bool`; `public struct OAuthRedirect: Equatable, Sendable { code, state, error }`; `OAuthCatcherError` (its errors).
  - `BastionKit/Tools/DeviceAllowList.swift` (A406): `public struct DeviceAllowList: Sendable` with `init(file: URL) throws`, `contains(hostRecord:command:cwd:) -> Bool`, `mutating add(hostRecord:command:cwd:now:) throws`, `mutating remove(hostRecord:command:cwd:) throws`, `entries(hostRecord:) -> [Entry]`, `isFull(hostRecord:) -> Bool`. `DeviceRequests` owns the one copy (`allowList`, `removeAllowed`).
  - `BastionKit/Tools/DeviceRequests.swift` (A406): `public struct DeviceToolSwitches: Equatable, Sendable, Codable { enabled, allowAlways }` (both off by default); `@MainActor public final class DeviceRequests` with `init(wait: TimeInterval, allowList: DeviceAllowList, clock: @escaping @Sendable () -> Date)`, `onTimeout`, `allowList`, `setSwitches(_:hostRecord:) -> [DeviceAction]` (the switch of a host and "Allow 'Always'", 14.2 rules 1 and 7), `removeAllowed(hostRecord:command:cwd:) throws`, `reset(hostRecord:pending:hostOffset:) -> [DeviceAction]` (the connection counts as up from here; `hostOffset` is the clock offset of 14.4 rule 10), `receive(hostRecord:event:) -> [DeviceAction]`, `answer(requestID:decision:) -> [DeviceAction]` (the check of 14.4 rule 10 before a run), `ran(requestID:decision:result:) -> [DeviceAction]`, `disconnected(hostRecord:)`, `cards(hostRecord:) -> [DeviceCard]`, `static func escaped(_ command: String) -> String` (14.4 rule 7); `public enum DeviceAction: Equatable, Sendable { case show(DeviceCard), remove(String), run(BNDeviceRunRequest, BNDeviceDecision), answer(requestID: String, decision: BNDeviceDecision, result: BNDeviceRunResult?), notify(String) }`; `public struct DeviceCard: Equatable, Sendable`.
  - `BastionKit/Connection/Connection.swift` (A406): `public func setDeviceTool(_ switches: DeviceToolSwitches, name: String, expectedHostID: String)` (what to send at each connect: 14.2 rules 2 and 6), `public nonisolated let deviceEvents: AsyncStream<DeviceStreamEvent>`, `public enum DeviceStreamEvent: Sendable { case reset(pending:hostOffset:), event(BNDeviceEvent), disconnected, otherHost(hostID:), ended(code:message:) }`.
  - `BastionKit/Chat/NestedRuns.swift` (A407): `public enum NestedRuns { static func row(_ run: BNNestedRun) -> NestedRunRow; static func ordered(_ chats: [BNChat]) -> [(chat: BNChat, depth: Int, orphan: Bool)] }`, `public struct NestedRunRow: Equatable, Sendable`.
  - `MacUI/Tools/ToolsDrawerView.swift` (A402): `ToolsDrawerModel` (built from `BNChatTools` and the agent name), `enum ToolsDrawerAction { case set(key: String, state: BNToolState) }`, `final class ToolsDrawerView: NSView` with `model` and `onAction`.
  - `MacUI/Tools/McpServersSheet.swift` (A403): `McpServersModel`, `McpServerForm` (with `validate() -> [String]` of 6.1), `enum McpServersAction`, `final class McpServersSheet: NSView`.
  - `MacUI/Tools/SubAgentsEditor.swift` (A405): `SubAgentsModel`, `SubAgentForm` (with `validate() -> [String]` of 12.1), `enum SubAgentsAction`, `final class SubAgentsEditor: NSView`.
  - `MacUI/Tools/DeviceCardPanel.swift` (A406): `final class DeviceCardPanel: NSPanel` with `init(card: DeviceCard)`, `onDecision`, `DeviceCardID` (the IDs of its views), and `override var canBecomeKey: Bool { false }` (real: 14.4 rule 8). No clock: the arm of `DEVICE_CARD_ARM` is real time, and `a406_buttonsArmAfterOneSecond` spins the run loop about 1.4 s.
  - `MacUI/Chat/NestedRunViews.swift` (A407): `final class NestedRunRowView: NSView`, `final class EngineQuestionButtons: NSView`, `NestedRunID`.
  - The row, ID and dot types that the screen cards draw from: `ToolsDrawerRow`, `ToolsDrawerID`, `ToolsDot` (A402); `McpServerRow`, `McpServersID` (A403); `SubAgentsRow`, `SubAgentsID` (A405).
  - For A408: `McpLoginFlow.run(serverID:serverURL:on:wait:open:)` in `AppModel.swift` (8.5, the browser opens in MacApp); `HostChipMenu.addDeviceItems(to:hostName:switches:change:)` and the names `HostChipMenuID.deviceTool`, `allowAlways`, `mcpServers` in `Hosts/HostChipMenu.swift`; the `Fixture` members `chatTools()`, `mcpServers()`, `subAgents()`, `deviceRequest()` in `Fixture/Fixture.swift`.
- **Acceptance tests**: `BastionKit/Tests/BastionKitTests/A401ToolsTests.swift`, `A403CommandSplitTests.swift`, `A404CatcherTests.swift`, `A406DeviceTests.swift`, `A407NestedTests.swift`; `MacApp/Tests/BastionMacUITests/A402ToolsDrawerTests.swift`, `A403ServersSheetTests.swift`, `A405SubAgentsTests.swift`, `A406CardPanelTests.swift`, `A407NestedViewsTests.swift`, `A408WiringTests.swift`. Names in each card.
- **Fixtures**, in `MacApp/Sources/BastionMacUI/Resources/Fixtures/` (the resources folder of the target, not `Fixture/`): `chat-tools.json` (a `ChatTools` of a Claude chat with every kind of row of 10.4), `mcp-servers.json` (one server in each state), `subagents.json`, `device-request.json` (a command with a U+202E and a line end), in the JSON form of SwiftProtobuf.
- `a401_deviceStreamName` passes from P4.0.

### 21.4 The start of part 4 in the engine (card E419)

In `start_with`, after the engine listens, beside the rest: `secrets()` (a `Corrupt` file is logged and the engine starts, 7.3), then `start_mcp_servers()`. In the stop of the engine: `stop_mcp_servers()` before the agents stop. `HostSnapshot` gets `mcp_servers`, `subagents` and `devices` at the start, in `publish_everything` (section 2). The rest of the start of part 4 is earlier now (P4F, finding 4 of the second check): the load of `ToolMemory` and `set_agents` are the lazy `tool_memory()` of P4.0; the `PATH` of the login shell is a lazy item of `Servers` (E410, 6.2 rule 8); `forget_revoked_devices()` is called by `start_with` since P4.0 (E415a writes it); `Chat.parent_chat_id` is E414's (in `chats.rs`, where every `pb::Chat` is made). E419 also calls `ToolMemory::remove_workspace` after `delete_workspace_rows` in `archive.rs` (4.2 rule 3).

## 22. Shared changes

Each is the lead's, in its own commit. The text below is the change.

### 22.1 Crates (P4.1: merged on main)

**P4.1 is merged on main** as this section says, without `security-framework` as a direct dependency, and with `base64` in `bastion-work` too. **No card uses `base64` in `work` yet**: PKCE (E408) is in `net`, and `work` stores tokens as JSON text. The lead may take the line out of `engine/work/Cargo.toml` in a later commit; no card of part 4 needs it. P4.0 adds two path dependencies (21.2, "Cargo"): `bastion-agent` to `net`, `bastion-net` to `work`.

The smallest set for HTTPS with no OpenSSL: `rustls` with the `ring` provider, `tokio-rustls` for the stream, `rustls-native-certs` for the roots of the system, and `hyper`'s own client (no `hyper-util` client, no `reqwest`). `security-framework` is not a direct dependency: the protected store is a file (W17). It may still come into `Cargo.lock` on macOS as a crate of `rustls-native-certs`, which reads the trust settings of the system through it (6.3 rule 6). `base64` and `percent-encoding` are in `Cargo.lock` already (as crates of other crates); they become direct dependencies.

`engine/Cargo.toml`, `[workspace.dependencies]` (the `hyper` line is replaced; the others are new):

```toml
hyper = { version = "1.12", features = ["server", "client", "http1"] }
http-body-util = "0.1.5"
base64 = "0.22"
percent-encoding = "2.3"
rustls = { version = "0.23", default-features = false, features = ["ring", "std", "tls12", "logging"] }
tokio-rustls = { version = "0.26", default-features = false, features = ["ring", "tls12", "logging"] }
rustls-native-certs = "0.8"
```

`engine/net/Cargo.toml`, `[dependencies]`: `http-body-util.workspace = true`, `base64.workspace = true`, `percent-encoding.workspace = true`, `rustls.workspace = true`, `tokio-rustls.workspace = true`, `rustls-native-certs.workspace = true`.

`engine/work/Cargo.toml`: `base64.workspace = true` in `[dependencies]` (merged; no user yet, see above). No target-specific section.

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
| `security-framework`, `security-framework-sys`, `core-foundation`, `core-foundation-sys` (macOS, only as crates of `rustls-native-certs`; not direct) | MIT OR Apache-2.0 | allowed |
| `zeroize` | Apache-2.0 OR MIT | allowed |
| `cc` (to build `ring`) | MIT OR Apache-2.0 | allowed |

The licenses and versions are from memory, except `ring`: the sandbox has no internet. P4.1 runs `cargo deny check licenses` and builds the four targets of `deny.toml`; the exact minor versions are the newest of these majors on that day. **Left out on purpose:** `webpki-roots` (its license, CDLA-Permissive-2.0, is not in the list), `url` (it brings the ICU crates under Unicode-3.0; `http::Uri` and `percent-encoding` are enough), `reqwest` and `oauth2` (large, and each brings `url`).

### 22.2 The limits files

Every name of section 16 goes into `engine/core/src/limits.rs` with the row as its doc comment, but those marked "client only"; the head comment adds "and of CONTRACTS-4.md section 16". `Limits.swift` gets the names that the app uses: `MCP_SERVER_NAME_MAX`, `MCP_COMMAND_ARGS_MAX`, `MCP_COMMAND_ARG_MAX_BYTES`, `MCP_ENV_MAX`, `MCP_ENV_NAME_MAX`, `MCP_HEADER_NAME_MAX`, `MCP_URL_MAX_BYTES`, `SECRET_MAX_BYTES`, `OAUTH_LOGIN_WAIT`, `OAUTH_CATCHER_REQUEST_MAX_BYTES`, `TOOL_DESCRIPTION_SHOW_BYTES`, `SUBAGENTS_MAX`, `SUBAGENT_NAME_MAX`, `SUBAGENT_DESCRIPTION_MAX_BYTES`, `SUBAGENT_PROMPT_MAX_BYTES`, `SUBAGENT_MODEL_MAX_BYTES`, `SUBAGENT_TOOLS_MAX`, `DEVICE_NAME_MAX`, `DEVICE_COMMAND_MAX_BYTES`, `DEVICE_CWD_MAX_BYTES`, `DEVICE_RUN_MAX_TIMEOUT`, `DEVICE_APPROVAL_WAIT`, `DEVICE_OUTPUT_MAX_BYTES`, `DEVICE_PENDING_MAX`, `DEVICE_REPLY_MARGIN`, `DEVICE_ALLOW_MAX`, `DEVICE_CARD_ARM`. In `Limits.swift` each name is in the lower camel case of that file (`MCP_SERVER_NAME_MAX` → `mcpServerNameMax`), and a time is a `TimeInterval`. `DEVICE_PENDING_MAX` and `DEVICE_REPLY_MARGIN` go to both files (the app caps its cards and checks the time left, 14.4).

### 22.3 The schema

Done in this card: `proto/bastion/v1/bastion.proto`, section 3. The head comment of the file gets "and part 4 (CONTRACTS-4.md)", and rule 4 gets: "except `folder` (see OpenTerminal) and `McpServer.command` (CONTRACTS-4.md section 3)".

`engine/protocol/build.rs` (P4.0): `prost_build::Config::new().skip_debug(["bastion.v1.SetMcpSecret"])` before `.file_descriptor_set_path(…)`, and the hand-written `Debug` of section 3.

### 22.4 `CONTRACTS.md`

- Section 5, after the table: "Part 4 adds the limits of CONTRACTS-4.md section 16."
- Section 11.3, a last line: "The app opens a loopback port of its own only for an OAuth login (CONTRACTS-4.md 8.5). It is not a listener of the engine."
- Section 6 (the streams): a new section 6.5 "Other streams" (done in P4.0, as a table) with the row "`device` (part 4): the requests of the device tool for the device of this connection. No position; a subscribe always gets a reset. Only on the WebSocket, only for a device that called `register_device` (CONTRACTS-4.md section 2)."
- Section 9.1, a line: "The device `cli` may not send the commands of CONTRACTS-4.md section 2 that change the tools, nor answer an engine question."

### 22.5 `CONTRACTS-3.md`

| Where | Change |
|---|---|
| 4 (notes) | Two rows: `hub_approval` (`request_id`, `tool_name`, `title`, `description`, `input`, `server`; CONTRACTS-4.md section 9) and `nested_run` (`chat_id`, `agent`, `model`, `title`; CONTRACTS-4.md section 13). `DECODER_VERSION` of each kind grows by 1 when E411 lands (part 5 merged first, M1): Claude 3 to 4, Codex 1 to 2, ACP 1 to 2. M1 bumps none: neither side had bumped it |
| 6.2 | The command line: `--allowedTools mcp__bastion`, then `[--disallowedTools <names>]`, then `[--agents <json>]`, before `[--resume …]`; the environment gets `MCP_TOOL_TIMEOUT` (CONTRACTS-4.md 5.4, 10.5, 12.3) |
| 8 | A rule 8: "An approval can also be a question of the engine (CONTRACTS-4.md section 9): its `request_id` starts with `hub-`, `server` is set, and its options are `ALLOW_ONCE`, `ALLOW_ALWAYS` and `DENY`. Its answer writes no line to the agent. `ALLOW_ALWAYS` on a question of the agent, and `choice_id` on a question of the engine, are `INVALID_ARGUMENT`. The device `cli` may not answer a question of the engine (`FAILED_PRECONDITION`)." |
| 9 | `chat` gets `parent_chat_id` (migration 0005) |
| 11.1 | `hub_call` runs beside the later commands of its connection. `model` of `create_chat` and `update_chat` is empty or a model name (CONTRACTS-4.md 13.2 rule 3: no space, no control character, not starting with `-`, at most `SUBAGENT_MODEL_MAX_BYTES`), else `INVALID_ARGUMENT` "Not a model name: <model>." |
| 16.1 | "one call at a time" becomes the rule of CONTRACTS-4.md 5.5 |
| 16.2, 16.3, 16.4 | The engine answers with `hub::step` (CONTRACTS-4.md 5.2, 5.3); `--allowedTools mcp__bastion`; the tools `run_agent` and `device_run` |

### 22.6 Part 5 (after it merged; card E417)

| File (the module of the part 5 card) | Change |
|---|---|
| The Codex command line (CONTRACTS-5.md 5.1, card E53) | After the two `mcp_servers.bastion` flags: `-c mcp_servers.bastion.tool_timeout_sec=<HUB_CALL_MAX, in seconds>`; then the flags of CONTRACTS-4.md 10.5 for each `OFF` tool |
| `OPENCODE_CONFIG_CONTENT` (CONTRACTS-5.md 7.1) | The `deny` rules of 10.5 and the sub-agent entries of 12.4 |
| The Codex and ACP decoders | The notes `hub_approval` and `nested_run` give the events of sections 9 and 13; each `decoder_version` grows by 1 |
| CONTRACTS-5.md section 14 | The rows of `codex` and `acp` keep the owner's own servers off; a line: "His servers reach these chats through the hub (CONTRACTS-4.md)" |

### 22.7 Older code

Every change of P4.0 (with P4F) to code and tests that exist is in 21.2 and 21.3, and each change of a test is the lead's: the fixes of HEAD (`decode.rs`, `notes.rs`, `chats.rs` `State::chat` and the `Spec` of the start, `cli/src/tool.rs` `event_line`), the test changes (the three pins of `--allowedTools`, the `NestedRun` arms of `e34_decoder.rs` and `e37_chats.rs`, the six asserts of the count in `engine/store/src/lib.rs`, `A35WiringTests.swift:66`), `Upper` and `Caller`, `conn.rs`, `StreamName` in Rust and Swift, the arms of `engine.rs`, `EngineRole` and `Engine::start_with` (P4F), the call of `forget_revoked_devices` at the start (P4F), the role in `bastiond.rs` (P4F), `hub_upload.rs`, the hook `tools_changed` in `chats.rs` (P4F), `Spec`, the `Debug` of `SetMcpSecret`, `DrawerKind.tools`, the arms of `HostStore.swift` and `Connection.swift`, the two fields of `HostRecord` (P4F). Later changes of older code by cards: `Store::delete_workspace_rows` and one call in `archive.rs` (E419, 4.2 rule 3), `answer_approval`, the turn end and `interrupt_chat` in `chats.rs` (E411), `arguments` in `driver.rs`, the start in `start.rs` and the hook `tools_changed` (E413), `create_chat`, `update_chat` and `State::chat` (E414), the body of `hub_call` (E420). No `Package.swift` changes: the catcher uses `Network` of the system, which `BastionKit` may import (no AppKit); the browser is opened in `MacApp`.

**Merge with part 5.** Part 5's card E65 changes `e40_` tests (the `annotations` of `workspace_info`). The `e40_allowed_tools…` change of P4.0 touches another test; the lead joins the two by hand at the second merge.

## 23. What was checked here, and what was not

**Checked in this sandbox:** `claude --help` (2.1.6): `--agents <json>`, `--allowedTools`, `--disallowedTools`, `--tools`. The D1 fixture `text.frames.jsonl`: the `init` frame of `claude` 2.1.322 with `tools` (29 names), `mcp_servers` (empty) and `agents`. `codex-cli` 0.153.4 (`codex --version` printed it in round 4) `codex features list` (with a scratch `CODEX_HOME`): `shell_tool`, `unified_exec`, `view_image`, `image_generation`, `browser_use`, `browser_use_external`, `browser_use_full_cdp_access`, `in_app_browser`, `computer_use`, `sleep_tool`, `tool_suggest`, `multi_agent` stable and on. The code of the repository at HEAD, for the facts of 21.2: `Upper` and its five test implementations, `conn.rs` (`command_loop` gets `local` only), `StreamName` in Rust and Swift, `Client` (built on channels; `next` can be raced), `EngineOptions` built by four tests, `ChatRow` built by `e47_usage_query.rs`, the three pins of `--allowedTools`, the four asserts of the count, `engine.rs:770` `{other:?}`, the crate graph (`work` has no `net`, `net` has no `agent`), `cargo build -p bastion-agent` failing with the four errors of 21.2. Migration 0005 (with `hub_name` now nullable) runs after 0001 to 0003 in `sqlite3`. `opencode` 1.18.28 `opencode agent create --help`: `--mode subagent`, `--model <provider/model>`, the permission names. `ring` 0.17.14's license in the local crate cache. `protoc` 36.2 accepts the schema. Migration 0005 runs on 0001 to 0003 (first round).

**Not checked** (no internet, no model turn): the licenses and versions of the other new crates; that `--allowedTools mcp__bastion` allows every tool of the server; `MCP_TOOL_TIMEOUT` of Claude and `tool_timeout_sec` of Codex and their defaults; how long OpenCode waits for an MCP call; the `-c` flags of Codex that turn a tool off, `web_search="disabled"` above all, and that `features.unified_exec=false` removes `exec_command`; Linux `MAX_ARG_STRLEN` (12.3); how Claude parses `--model -x` (13.2); whether `protoc-gen-swift` of the repository's version is on the Mac of the lead (21.3); that the `a02_` tests pass with five drawers (21.3); that OpenCode drops a tool with `deny`; the `model` and `tools` keys of `--agents`; OpenCode's agent keys in its config; that Claude sends `notifications/cancelled` at an interrupt; that a disallowed tool leaves Claude's `init` list (10.3 covers both cases); that Notion's token endpoint takes the `resource` member and gives a `refresh_token` (its metadata names the grant); the tool count limits of each vendor.

**Checked by P4F in this sandbox (13 Nov 2026):** after the fixes, `cargo fmt --all --check`, `cargo clippy --workspace --all-targets -- -D warnings` and `cargo build --workspace --all-targets` pass; the `e34_`, `e37_` and `e40_` tests and the tests of the store that existed pass; `swift build --build-tests` of both packages passes; the `e419_` tests fail at once on the `not_built` they reach (through `Relay`), not after `PATIENCE`. Read in the code: the five `e410_` tests that call through `hub_call` (finding 1), `conn.rs` (the `oneshot` of the `Caller`), the child run of `e407_https_with_untrusted_certificate_fails`, the pair `notion` and `notionab` in the tests of E401, `publish` of the registry (each card keeps its list of the snapshot), the `e415a_` tests that need `list_chat_tools` and a restart. **Not checked by P4F:** that `Duration::saturating_add` stays a `const fn` in every toolchain of `rust-toolchain.toml` (it built here); `swift test` of the new and changed Swift tests (they stop on `notBuilt` of their card).

**Checked by the lead (13 Nov 2026), not here:** Notion's discovery, as the table at the head of section 8 shows: the `401` with `resource_metadata` and `scope`, the resource document, the issuer's metadata with `registration_endpoint`, `S256`, `none` and the two grants, and that a loopback redirect with any port is not checked.

## 24. Questions for the lead

The questions of rounds 1 to 3 are answered: the file store (W17, 7.1), Notion (section 8), `ring` (22.1), `readOnlyHint` (W2), the restart with its notice (10.6), our sub-agents as the last layer in OpenCode (12.4), the split of E410 and E413 (21.1), a secrets file that does not parse (7.3), and a server with no dynamic registration (8.1 rule 5: not supported in part 4).

**Open.**

1. **Two path dependencies in P4.0** (21.2, "Cargo"): `bastion-agent` in `net` and `bastion-net` in `work`. The first version put the HTTP transport in `net` and its trait and its user in crates that cannot see it; nobody had seen it. The other way is to move `mcp_http.rs` and `oauth.rs` into `agent` and the TLS crates with them, which changes the merged P4.1. Proposal: the two lines.
2. **The size of this file** is about 180 KB, against the 40 to 70 KB of the card: 21.2 and 21.3 hold every signature of P4.0, as round 4 asked. Proposal: keep it; the cards point at sections.

**First check: findings not taken** (`review/p4-contract-check-1.md`), with their number:

- **1, in part.** The unit test of `engine/agent/src/claude/driver.rs` does not change: it builds its own `Spec` with the literal `mcp__bastion__workspace_info` and never calls `allowed_tools()`, so it passes with the new value. The two other pins change in P4.0 (21.2). E413 does not change `allowed_tools`: P4.0 does, because the changed `e40_` test must pass from P4.0.
- **3, the card.** `e409_secret_never_leaves` moves to E419 (not E418) as `e419_secret_never_leaves`: E419 is the card that joins the commands, the hub and the manager, and E418 waits for the app.
- **4, `hub_upload.rs`.** P4.0 writes the order of `hub_call` as `hub_call_steps`, but the arm still runs the part 3 path until one line switches it (E411 in the second version; E420 since P4F, W27). Reason: the steps call `ToolMemory`, `offered_hub_tools` and `step`, which panic until E420, E403 and E404 merge; the `e40_` tests of the CLI run `hub_call` through a real engine, and they would fail in every gate of waves 1 and 2.
- **5, the signature.** `watch_device` takes `&Caller`, not `device_id` alone: the local socket and the device `cli` must be refused by the same function. A third method, `connection_closed`, is added for finding 8 (rule 4 of the end of a call).
- **6, the guard of `begin_mcp_login` and `finish_mcp_login`.** Taken. But `list_chat_tools` and `read_subagent` stay open to the device `cli`: they change nothing.
- **11, the API.** No `Client::split` and no change of `client.rs`: `run` is one `select!` loop over the public `Client::next` and `Client::send_frame` (5.5, W21). `run(&mut Client, …)` must keep its signature for the `e40_` tests, so it cannot hand the client to a new type.
- **12, `EngineOptions`.** The waits are not a field of `EngineOptions`: four tests that exist build it with every field. They come through `Engine::start_with_waits` (16.1).
- **13, decision 12.** Taken: no fixed port at all. Decision 12 of the lead then has nothing to number.
- **19, `next_prompt` of a hub row turned off.** It stays false: an off hub tool is refused at once (5.3).
- **21, one name.** `e404_description_cut` is `e403_hub_description_cut`: the description of a hub tool is cut in `offered_hub_tools` (E403), and `step` only passes it on.
- **22, the test.** `e419_codex_gets_no_outside_tool_before_e417` cannot run before part 5 (no Codex chat exists). The rule is tested where it lives: `e420_outside_only_for_claude` (`ToolMemory` sets `outside`) and `e403_outside_false_not_offered` (the rows).
- **24.** P4.0 writes the four fixes, and also the arm of `NestedRun` in `bound` with the helpers that the function already has.
- **31, the event of an organization that is removed.** Removed, with the test `e402_remove_organization_removes_subagents`: no command removes an organization.
- **33.** No reference picture: the snapshot tests become tests of the model rows and the frames (`a402_rowsMatchTheFixture`, `a403_sheetRowsMatchTheFixture`, `a405_rowsMatchTheFixture`); the look is checked by the screenshot of each card's "Done when" and by the lead.
- **35, the card path.** The cards say `tasks/<ID>.md`: the lead moves them there from `cards-p4/`.
- **37.** The `PATH` comes from the login shell (6.2 rule 8), not from an absolute path in the sheet: `npx` must work as the owner types it.
- **40.** E415 is split (E415a, E415b). E419 is not split: P4.0 now holds its arms and the order of `hub_call`, so E419 keeps the guards, the start, the snapshot, `bastiond`, `delete_workspace_rows` and the leak test.

**Second check: the findings** (`review/p4-contract-check-2.md`). Taken as proposed, with the place: 2 (21.2, 22.7: the fixes were already in the code; written down), 3 for `tool_memory`, `mcp_servers` and `secrets` (`pub mod`, 21.2), 4 (`set_agents` in the lazy `tool_memory()`, the `PATH` a lazy item of `Servers`, `parent_chat_id` and its test to E414), 5 (W26, `EngineRole`, 14.5 rule 1), 6 (`set_tool_states`, E411 a writer, `archive.rs` to E419, the lock in 4.2 rule 8), 7 (W28, 5.2, 10.4 rule 3, 10.6, `e413_server_ready_later_needs_no_restart`), 8 (21.3, W29), 9 (the trap of E405), 10 (21.2 `conn.rs`: the writer had already used a `oneshot`), 11 (9 rule 3, W11, `e411_always_over_a_workspace_on_row`), 12 (the trap of E401, 4.2 rule 3), 13 (`HUB_CALL_MAX`), 14 (5.1 rule 4, 4.2 rule 3), 15 (the device triggers of 10.6), 17 (14.4 rule 2, `a406_requestAgainDuringRunIsNotShown`), 18 (6.2 rule 8, 14.5 rule 5), 19 (10.4 rule 2), 20 (`MCP_ENV_NAME_MAX`, `MCP_HEADER_NAME_MAX`), 21 (accepted, 6.1 and 15), 22 (W30, the hook; the `e412_` test already seeds `agent_tools` before a restart; the growth of the chat map is accepted, 4.2 rule 8), 23 (each small mismatch: "five fields", the doctor test's file, `bound_title` and the cut of `server`, the names of the checks, `cards-p4/`, `bastion.pb.swift`, the Needs).

**Second check: not taken as proposed**, with the reason:

- **1, the cycle of E410 and E411.** Not order (a) as written: moving two `e410_` tests was not enough, because five `e410_` tests call through `hub_call` (`e410_http_server_ready_and_listed`, `e410_set_secret_connects_again`, `e410_server_exit_is_failed_and_retried` and the two the checker named), and each needs the switch of `hub_call`, `HubCalls::register` and `CallGuard::ended`. So `HubCalls` and `CallGuard` are real code of P4F (about 100 lines, with four unit tests), the switch is E420's (the last of E403, E404, E420), and E410's calls set the tool to "Always" (they did already), so they need no question. No test moves. E410 then Needs E412 (for `set_tool_state`), and E411 Needs E410 and E412. Not (b): a seam for tests only is more code.
- **3, E407.** No `#[doc(hidden)] HttpTransport::with_roots`: the skeleton writer had already written the test so that it runs the test binary a second time as a child process with `SSL_CERT_FILE` set to the fixture (`rustls-native-certs` reads it). The variable is set for the child only, so the first case of the file is not touched, and no API exists for tests only. The trap of E407 says so.
- **4, `forget_revoked_devices`.** Neither the lazy load of `ToolMemory` (it would panic in every test of E410 and E412 until E415a) nor a restart after E419: `start_with` calls it since P4F, and its P4.0 body does nothing, so every engine starts before E415a, and `e415a_revoked_device_is_forgotten` (which restarts the engine) passes in E415a's own gate. E415a also Needs E412 now: `e415a_snapshot_and_memory_have_the_devices` reads `list_chat_tools`.
- **5, the form.** `Engine::start_with(options, waits, role)` and `pub enum EngineRole { Host, Local }`, not a `StartExtras` struct: one argument more is smaller, and `start` and `start_with_waits` keep their signatures. `bastiond` passes the role in P4F (a few lines), not in E419.
- **8, `DeviceRequests.setHost(…)` and `DeviceCardPanel(card:clock:)`.** The app writer had already given `setSwitches(_:hostRecord:)`, `reset` (the connection is up from it), `disconnected(hostRecord:)`, `ran` and `Connection.setDeviceTool(_:name:expectedHostID:)`, which together cover every test the checker named; they are written into 21.3. No clock for the panel: the one test that needs the arm spins the run loop about 1.4 s, which is short, and a clock would be an API for one test. No `DeviceSettings` file: the first host ID and the switches are two optional fields of `HostRecord` (W29, the lead's choice).
- **12, the new test.** No `e401_prefix_of_one_server_only`: the tests of E401 already hold the pair `notion` and `notionab`, whose keys `hub:notionab__…` match `LIKE 'hub:notion__%'`; the trap of E401 and 4.2 rule 3 say why.
- **14, the test.** `e401_tool_that_leaves_loses_always` in the store (E401), where the transaction is, in place of `e410_always_does_not_pass_to_a_new_tool`.
- **15.** Not "offer `device_run` always": `e403_device_run_only_with_a_device` and 5.2 keep it out with no device. The triggers instead: E415a calls the hook for a new device row and for `device_removed`.
- **16.** Not a `const` flag and not a text body: P4.0 keeps `not_built`, so each test still fails on its own card. 21.1 says that nobody runs main between waves.
- **21.** Accepted, in 6.1 and 15, with no code: the smallest choice, and no test changes.
- **22, `remove_chat`.** Not added: the map holds one short list for each chat that started since the start of the engine; accepted in 4.2 rule 8.
