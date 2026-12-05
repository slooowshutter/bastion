# Bastion: contracts of part 5

Date: 12 Nov 2026. **Fifth and last version**: the fixes for the 12 findings of the fourth checker (no blocker, 3 major, 9 minor), by the lead's decisions: a path is given to git as a name, never as a pattern (5.7 rule 8, section 16 rule 6); the check of 5.10 also runs before each prompt of a Claude chat and at the end of every turn in the workspace, and a line rule reads the files of the three prompt folders of Claude (5.10); the list of a checkpoint's objects that fails means damaged (section 16 rule 5); the wildcard check of OpenCode covers the top-level rules and `explore` (7.1). No model turn was run for it. **Fourth version, with decision 41** (the check of 5.10 covers Claude chats too: `.claude/` and `.mcp.json`): it holds the fixes for the 18 findings of its third checker (1 blocker, 7 major, 10 minor) and the lead's decisions on them. What changed in it: what the sandbox promises and what the engine promises (5.7); no git command of the engine walks into a gitlink, the checkpoint's `git add -u` too (section 16 rule 6); the check of a project's own agent config covers the whole `.codex` folder, and OpenCode's project config in the same way, before the engine runs any program of the agent (5.10); a checkpoint is checked by hashing its own objects, not by `git fsck` (section 16 rule 5); the test rows that could not pass (19.2). No model turn was run for it. **Third version**: it holds the fixes for the 19 findings of its second checker (2 blockers, 8 major, 9 minor) and the lead's decisions on them. What changed in it: a git repository that an agent makes inside a workspace (5.7 rule 8, section 16 rule 6); the project config file of Codex (5.8); `GIT_NO_REPLACE_OBJECTS` and a check of the objects before a restore (section 16 rule 5); a server that starts against the rule stops the process (5.8); the names of the owner's servers come from `config/read` (5.8); the permission of each OpenCode agent (7.1); `list_models` stops a start after step 2 (11.2); the trust line that Codex writes (5.1, decision 34). No model turn was run for it. **Second version**, with one decision of the lead added after it (the owner's own MCP servers are off in an OpenCode chat too: 7.1, section 14, decision 11): it holds the fixes for the 28 findings of its first checker (1 blocker, 10 major, 17 minor) and the lead's decisions on them, and it is built on six more model turns that were recorded for it. What changed: the sandbox of Codex is a named permission profile, proven in a real turn (5.7); the owner's own MCP servers are off in a Codex chat, and an MCP tool that Codex asks about is an approval card (5.8, section 14); the frames of another thread (6.1); the token buckets of an ACP turn with a tool call are "not reported" (12.1); limits are keyed by kind and account (12.3); no key and no address is stored: an agent entry names a provider of the agent's own setup (section 17); every wait has a number (section 20) and every blocked state a button (18.6); the engine does not trust a checkpoint ref after a Codex turn (section 16). Part 5 is "more agents" (PLAN.md part 5, IMPLEMENTATION.md section 13, ARCHITECTURE.md sections 7.2, 8, 16, 17, 19, 21 and 22.3): beside Claude Code, a chat can run Codex through `codex app-server`, and OpenCode or any other ACP agent through one ACP client. This file, `proto/`, `engine/migrations/`, the signature files and the acceptance tests are the contracts of part 5. They rank as `CONTRACTS.md`, `CONTRACTS-2.md`, `CONTRACTS-3.md` and `CONTRACTS-6.md`, and every rule of those still holds unless a line here says that it changes. Section 22 lists every such change.

Only the lead changes this file, in a commit of its own. Every number that code needs is in section 20. Section 24 lists what was decided here, with the owner's open questions answered by a default. Section 23 lists what no recording proves.

**The cards of part 5 start when part 6 is finished.** This file is written against the schema with the change of part 6 applied (`TurnCompleted.limit`, `UpdateChat.account`, `Chat.resets_at_ms`, `Organization.account_change`, the notes `account` and `limit_wait`, `DECODER_VERSION` 3 of Claude, migration 0003).

**What this file is built on.** The recordings of 12 Nov 2026: `tests/fixtures/codex-stream/` (`codex-cli` 0.153.4, fifteen scenarios, and its JSON schema in `schema/`) and `tests/fixtures/opencode-acp/` (OpenCode 1.18.28, ACP `protocolVersion` 1, seven scenarios), each with a `README.md`. The second set of each (`profile-commit`, `hub-resume`, `hub`; `hub-resume`) was recorded for the second version, and `config-read` (no model, a scratch `CODEX_HOME`) for the third. The rule of CONTRACTS-3.md holds: **a frame kind that no recording holds has no rule here and becomes a `raw` event**, with one kind of exception. The Codex schema is a published contract of the wire, so a few rules are taken from the schema alone. Each such rule is marked "(schema)", and section 23 lists it. A few names were read in the two installed programs with `strings`, as the recorder did for the ACP methods: the config keys of Codex (`developer_instructions`, `mcp_servers`, `model_providers`, `env_key`, `base_url`, `model_provider`, `notify`) and its text "You've hit your usage limit"; for OpenCode `OPENCODE_CONFIG_CONTENT`, `{env:…}`, `@ai-sdk/openai-compatible`, the usage keys and the stop reasons. A name in a program is not a run: section 23 says what no run proves.

**Done when** (ARCHITECTURE.md section 16, test 11, and PLAN.md): the owner does one real task in a Codex chat and one in an OpenCode chat, from the prompt to a commit, and tests 11 and 15 pass.

## 1. Words

| Word | Meaning |
|---|---|
| Agent | One entry of the registry (section 3): a kind, a command, an environment, and for some a model provider. A chat names its agent by the ID of the entry |
| Kind | `claude`, `codex` or `acp`. The kind chooses the driver and the decoder. Nothing else in the engine depends on the agent |
| Wire | What goes over stdin and stdout of an agent process. For `codex` and `acp` it is JSON-RPC, one message for each line |
| Request, notification, answer | The three message forms of JSON-RPC. A request has `id` and `method`. A notification has `method` and no `id`. An answer has `id` and `result` or `error`. Both sides send requests |
| Host request | A request that the engine sent to the agent. Agent request: one that the agent sent to the engine |
| Conversation | The part of a driver that knows the order of the wire: the handshake, a prompt, an interrupt, an answer to an approval. One for each kind, written by the lead |
| Native session | The thread of Codex (`thread.id`) or the session of an ACP agent (`sessionId`). It is `Chat.native_session_id` |
| Native turn | The turn of Codex (`turn.id`). ACP has none. The `turn_id` of every event is the one of the engine's `turn` note, for every kind |
| Side process | A short `codex app-server` process with no thread: it answers a few requests and ends (5.9). It is never the process of a chat |
| Model provider | A provider of the agent's own setup (for example a compatible service that the owner set up in OpenCode or in Codex), named in one agent entry with its models (section 17). Bastion stores no address and no key |
| Choice | One answer that an ACP agent offers for one approval: an ID, a label and a kind (section 9) |

## 2. Commands of part 5

Every command is a command of the upper engine (CONTRACTS-2.md section 5). The columns are those of CONTRACTS-6.md section 2.

| Command | Result | Stored | Beside | Errors |
|---|---|---|---|---|
| `upsert_agent { agent }` | `agent` | no | no | `INVALID_ARGUMENT` (3.1), `FAILED_PRECONDITION` (a built-in entry: only `name` may differ, 3.2; the device `cli`), `LIMIT_EXCEEDED` (`AGENTS_MAX`) |
| `remove_agent { agent_id }` | `done` | no | no | `NOT_FOUND`, `FAILED_PRECONDITION` (a built-in entry; an entry that a chat names; the device `cli`) |
| `check_agent { agent_id, account }` | `agent_status` | no | yes | `NOT_FOUND` (the agent; an account that 13.1 does not allow) |
| `open_agent_login { agent_id, account }` | `terminal` | **yes** | no | `NOT_FOUND` |
| `read_project_config { workspace_id, kind }` | `project_config` | no | yes | `NOT_FOUND`, `INVALID_ARGUMENT` (no kind) |
| `allow_project_config { workspace_id, kind, digest }` | `done` | no | no | `NOT_FOUND`, `INVALID_ARGUMENT` (a digest that is not 64 hex characters), `FAILED_PRECONDITION` (the files have another digest now: the app reads them again); the device `cli`, "Use the app.": its token is readable by any process of the user, and an entry names the program that the engine starts, as an allowed config runs programs outside the sandbox (CONTRACTS-4.md section 2; lead decision at the merge of part 4, 15 Nov) |
| `remove_nested_repo { workspace_id, path }` | `done` | no | yes | `NOT_FOUND` (the workspace; no such folder), `INVALID_ARGUMENT` (a path that leaves the workspace, or that is not a repository that 5.7 rule 8 reported), `FAILED_PRECONDITION` (a turn of a chat of that workspace runs) |
| `list_models { chat_id, agent_id }` | `models` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (the agent gave no list, or an ACP entry with no chat: the message says why). Changed 25 Nov 2026: a Claude chat gets the host's Claude list, and an empty `chat_id` lists the models of the entry `agent_id` |
| `create_chat` | as before | | | gets `agent` (3.3) |
| `update_chat` | as before | | | gets `new_session` (5.5) |
| `answer_approval` | as before | | | gets `choice_id`, and the decision `DENY_AND_STOP` (section 9) |
| `restore_checkpoint` | `checkpoint`, or `check_needed` | | | gets `check` (section 16 rule 5) |

`upsert_agent` and `remove_agent` are safe to repeat by what they do. A result that fits in no message frame is an error of that command (`INTERNAL`), as before.

## 3. The agents

### 3.1 The entry

The table `agent` (section 21) and the message `Agent` of the schema. The registry is data of the host: `HostSnapshot.agents`, and the events `agent_upserted` and `agent_removed`.

| Field | Rule |
|---|---|
| `agent_id` | 1 to `AGENT_ID_MAX` characters of `a` to `z`, `0` to `9` and `-`, the first a letter. Made by the client. It never changes. It is `Chat.agent`, `usage_turn.agent` and `limit_sample.agent` |
| `kind` | `CLAUDE`, `CODEX` or `ACP`. It never changes |
| `name` | For people: 1 to `AGENT_NAME_MAX` characters, no control character |
| `command` | The program and its first arguments: 1 to `AGENT_ARGS_MAX` entries of at most `AGENT_ARG_MAX_BYTES`. **The first entry is a program name with no `/`, and no entry starts with `/` or `~`** (rule 4 of the schema: no path of the host in a field; `INVALID_ARGUMENT`). The engine finds the program by 3.4. The engine runs the command itself, never through a shell |
| `env` | 0 to `AGENT_ENV_MAX` variables, each a name (`[A-Za-z_][A-Za-z0-9_]*`, at most `AGENT_ENV_NAME_MAX` characters) and a value of at most `AGENT_ENV_VALUE_MAX_BYTES`. A value that starts with `/` or `~` is `INVALID_ARGUMENT` (rule 4). **A name that ends with `KEY`, `TOKEN`, `SECRET` or `PASSWORD` (no case) is `INVALID_ARGUMENT`.** This is a guard against a mistake, not a proof: a key under another name would be stored. So the sheet says it (18.4), no value of `env` is ever written to a log or a notice, and Bastion has no field that is meant for a key (section 17). A name that the engine sets itself or that moves an agent's config (every name that starts with `CODEX_`, `CLAUDE_CONFIG`, `OPENCODE_CONFIG`, `BASTION_` or `XDG_`, and `HOME`; names compare with their case) is `INVALID_ARGUMENT`: `OPENCODE_CONFIG=opencode.local.json` would load a workspace file that 5.10 never checks (lead decision, S5c review). Two variables with the same name, and a model name of 0 bytes, are `INVALID_ARGUMENT` |
| `flavor` | Empty, or `opencode` for kind `ACP`: the engine then gives the agent its settings in OpenCode's own way (7.1). Or `antigravity` for kind `ACP` (1 Dec 2026, TODO 112.2): a plain ACP agent in every way but its login line (3.5) and its row in the app. Another value: `INVALID_ARGUMENT` |
| `model_provider` | Not set, or the provider of section 17. Only for kind `CODEX`, and for kind `ACP` with the flavor `opencode`. Else `INVALID_ARGUMENT` |
| `built_in` | Set by the engine. True for the entries of 3.2 |

One encoded `Agent` is at most `AGENT_ENTRY_MAX_BYTES` (`LIMIT_EXCEEDED`), so the `AGENTS_MAX` entries of a snapshot fit in one message frame with room to spare.

### 3.2 The built-in entries

Four entries exist on every host and cannot be removed (the fourth since 1 Dec 2026, TODO 112.2). The engine makes them at its start when they are missing. `upsert_agent` can change only the `name` of one.

| `agent_id` | Kind | Flavor | `command` | Name |
|---|---|---|---|---|
| `claude` | `CLAUDE` | | `claude` | Claude Code |
| `codex` | `CODEX` | | `codex` | Codex |
| `opencode` | `ACP` | `opencode` | `opencode`, `acp` | OpenCode |
| `antigravity` | `ACP` | `antigravity` | `agy`, `acp` | Antigravity |

The owner adds an entry for another ACP agent (its command, kind `ACP`), and an entry with a model provider (for example `codex-local`, kind `CODEX`, the command `codex`, the provider `local` of his Codex config). Every chat row of part 3 has `agent` = `claude`, which is the ID of the first entry: no row changes.

The driver adds its own arguments after `command`: `app-server` and the `-c` flags of 5.1 for kind `CODEX`, nothing for kind `ACP`, the flags of CONTRACTS-3.md 6.2 for kind `CLAUDE`.

### 3.3 The agent of a chat

`create_chat` gets `agent`: the ID of an entry. Empty: `claude`. An ID that the registry does not hold: `NOT_FOUND`. The agent of a chat never changes ("run another agent" is part 4). `Chat.agent` holds the ID. The engine reads the entry at each start of a process of the chat, so a change of the command counts from the next start. An entry that a chat names cannot be removed.

### 3.4 The program and its versions

The program of an agent is, in this order: the value of `agent_paths.<agent_id>` in `state/settings.json`; for the agent `claude`, `claude_path` of that file (CONTRACTS-3.md 6.2); the first program with the name `command[0]` in the `PATH` of the engine. With none: a start fails as CONTRACTS-3.md 7.3 says, and the notice names the agent by its name, never by a path.

The tested versions are constants of the engine (section 20): `CODEX_TESTED_VERSION`, `OPENCODE_TESTED_VERSION`, `ACP_PROTOCOL_VERSION`. An agent of another version still runs: the frames that the decoder does not know are `raw` events, and `check_agent` says `tested` false. An ACP agent that answers `initialize` with another `protocolVersion` than `ACP_PROTOCOL_VERSION` does not start: the notice says "This agent speaks version <n> of ACP. Bastion speaks version 1." Section 19 has the suites that test a new version.

### 3.5 `check_agent` and `open_agent_login`

`check_agent { agent_id, account }` gives `agent_status { found, version, tested, login }`. `account` empty: `a`. The app names the account that a new chat would get (the first account of the organization for that kind, 13.1).

| Field | How |
|---|---|
| `found` | The program of 3.4 exists and can run |
| `version` | The first run of digits and dots in the first line that `<program> --version` prints, at most `EVENT_NAME_MAX_BYTES`. Empty when the program printed none in `AGENT_STATUS_WAIT` |
| `tested` | Kind `CODEX`: `version` is `CODEX_TESTED_VERSION`. Flavor `opencode`: `OPENCODE_TESTED_VERSION`. Kind `CLAUDE` and a plain ACP agent: false, and the app does not show the field |
| `login` | Kind `CODEX`: `<program> login status` with the environment of 5.1 for that account, at most `AGENT_STATUS_WAIT`. Status 0: `LOGGED_IN`. Another status: `LOGGED_OUT` (the checker ran it: status 1 and "Not logged in" under an empty `CODEX_HOME`). No end in time: `UNKNOWN`. Nothing that the command printed is kept: it can hold the email of the owner. An entry with a model provider: `UNKNOWN` (its login is the provider's, not the one of `codex login`). Kinds `CLAUDE` and `ACP`: `UNKNOWN` (section 24, decision 21) |

The engine keeps a status for `AGENT_STATUS_FRESH` for each agent and account, so the app can ask at each open of the picker. It runs no model request.

`open_agent_login { agent_id, account }` opens a terminal of no workspace in the home folder of the host user, named `<name of the agent> login`, with the environment that a chat of that agent and account would have (the config folder of the account, the `env` of the entry). **The engine then types the login command of the agent and a Return**, as it types a setup command (CONTRACTS-2.md): `<program> login` for kind `CODEX`, `<program> auth login` for the flavor `opencode` and `<program> acp --login` for the flavor `antigravity` (Google's login in a terminal: a link to open, a code to paste back), where `<program>` is the absolute path that 3.4 finds, quoted for the shell (never a bare name that the shell would look up in its own `PATH`). The typed line starts with `env -u <name>` for each variable of the engine's own environment that a chat of that kind drops (`CODEX_` for kind `CODEX`, 5.1; the `OPENCODE_` ones of 7.1 for the flavors `opencode` and `antigravity`), except a name that the terminal itself sets (the `CODEX_HOME` of an account), so the terminal has the variables of a chat of that account (lead decisions, S5c review). For kind `CLAUDE`, for a plain ACP agent, and for an entry of kind `CODEX` with a model provider, it types nothing, and the app says what to do (18.5). When the program is not found the terminal opens all the same, with nothing typed: it is where the owner installs it (18.6). The result is the `TerminalInfo`.

### 3.6 Capabilities

`Chat.capabilities` is a list of names that the engine defines. **The app shows a control only when the chat has the capability** (ARCHITECTURE.md 7.2). The list is set at `create_chat` from the column "from the start", and after each handshake from the answer of the agent. A change is sent as `chat_upserted`. The list of a chat is stored (section 21), so it is there after a restart.

| Capability | The control | `claude` | `codex` | `acp`: from the start | `acp`: after a handshake |
|---|---|---|---|---|---|
| `images` | A picture goes to the agent as a picture, not only as its path | yes | yes | no | `agentCapabilities.promptCapabilities.image` is true |
| `model_list` | The picker asks `list_models` | yes (the host's list; until 25 Nov 2026 the app had its own) | yes | yes | the session has a config option of the category `model` |
| `effort` | The effort picker | yes | yes | no | the session has a config option of the category `thought_level` now. It can come and go with the model |
| `deny_message` | A deny can carry a text for the model | yes | no | no | no |
| `account` | The account chip can change the account (CONTRACTS-6.md 9) | yes | yes, unless the entry has a model provider | no | no |
| `limits` | The account has limit windows (section 12) | yes | yes, unless the entry has a model provider | no | no |
| `steer` | A message sent while a turn runs can go into that turn (CONTRACTS-3.md section 18, 5 Dec 2026). It belongs to the kind: a handshake never takes it out, and a chat made before it has it too | yes | yes | no | no |

Interrupt, the queue, checkpoints and attachments work for every kind and need no capability. `rewind` and `fork` are reported by no kind.

`SessionStarted.capabilities` keeps what it held in part 3 for Claude (the native list of the `init` frame). The decoders of `codex` and `acp` fill it with the names of this table.

### 3.7 What is common, and what each kind owns

**Common to every kind (the code of part 3, unchanged in what it does):** the journal and its three sources; the notes of the engine; one path for every record (`Engine::record`: journal, decoder, numbers, subscribers); the sequence numbers, the epoch and the `session:` stream; `chat_turn` and the reread at a start; the queue and the two states of a prompt; `send_prompt`, `cancel_prompt`, `stop_chat`, `retry_chat`, `read_events`; the idle stop and `AGENT_PROCESSES_MAX` (one count for all kinds); the stop sequence of a process; checkpoints; the fold of the usage tables; attachments; the hub.

**Each kind owns three things:**

| What | Where | Writer |
|---|---|---|
| The decoder: records to events. Pure | `engine/agent/src/<kind>/decode.rs` | Builder, from the recordings |
| The wire: the lines that the engine writes, as pure functions | `engine/agent/src/<kind>/wire.rs` | Builder, from the `sent` files of the recordings |
| The conversation and the process: the handshake, what `send_prompt`, `interrupt_chat`, `answer_approval` and `update_chat` write and when, the timers | `engine/work/src/chats/<kind>.rs`, and the process driver (the one of part 3, with the command line of the kind) | Lead |

The seam, in `engine/agent/src/decode.rs` (the lead writes it in the skeleton):

```
enum AgentKind { Claude, Codex, Acp }
fn decoder_version(kind: AgentKind) -> u32
fn journaled(kind: AgentKind, source: Source, payload: &[u8]) -> bool      section 4.2
enum AnyDecoder { Claude(claude::decode::Decoder), Codex(codex::decode::Decoder), Acp(acp::decode::Decoder) }
AnyDecoder::new(kind) / from_state(kind, &str) / state() / push(source, ts_ms, payload, at)
```

`push`, `state` and `from_state` of each decoder have the signature and the six rules of CONTRACTS-3.md 5.1. The rows of the notes (CONTRACTS-3.md 5.3: `prompt`, `turn`, `cancel`, `process`, `notice`, `approval`, `exit`, `checkpoint`, `restore`; CONTRACTS-6.md 9: `account`, `limit_wait`) give the same events in the same order for every kind. The lead moves that code out of the Claude decoder into `engine/agent/src/notes_events.rs` in the skeleton, with no change of an event (the tests `e34_` stay green), and each decoder calls it. The limits of CONTRACTS-3.md 5.6 hold for every decoder, through the same function.

What the session manager needs of a frame it takes from the events (`session_started`: the handshake is done; `approval_requested`; `turn_completed`) and from the answers to its own requests, which the conversation matches by their `id` (4.3). One kind of frame gives no event and is read by the conversation itself: `mcpServer/startupStatus/updated` of Codex (the `ready` of `bastion`, 5.2 step 4; the start of another server, 5.8 rule 5).

**One process for each chat, for every kind** (section 24, decision 1). A `codex app-server` can hold many threads; the engine gives it one.

## 4. The journal and JSON-RPC

### 4.1 Records

The journal of CONTRACTS-3.md section 2 is unchanged: a record is one line, with the source 1 (the agent printed it), 2 (the engine wrote it) or 3 (a note). For `codex` and `acp`, **every line in both directions is a record**: the requests, the notifications and the answers of both sides, except the lines of 4.2. Every line that the engine writes is journaled first, then written (CONTRACTS-3.md 6.3). The base64 data of a picture in a sent line is replaced in the record as CONTRACTS-3.md 6.3 says.

### 4.2 What is not journaled

`journaled(kind, source, payload)` is false for these lines of the agent, and true for every other line. They are the partial parts of an item, as the `stream_event` frames of Claude are: the frame that ends the item holds all of it.

| Kind | Not journaled: a notification with this method |
|---|---|
| `codex` | `item/agentMessage/delta`, `item/commandExecution/outputDelta`, `turn/diff/updated` (the whole diff of the turn again at each change: 19 frames in the first recordings, and no event), and (schema) `item/reasoning/summaryTextDelta`, `item/reasoning/summaryPartAdded`, `item/reasoning/textDelta`, `item/plan/delta`, `item/fileChange/outputDelta`, `item/fileChange/patchUpdated`, `item/mcpToolCall/progress`, `command/exec/outputDelta`, `process/outputDelta`, and every method that starts with `thread/realtime/` |
| `acp` | None. A chunk of a message is the only place of its text (8.2) |

A line that is not journaled goes to the decoder with no place, and its events are transient (CONTRACTS-3.md 5.1 rules 3 and 5).

### 4.3 `rpc.rs` (card E50)

Pure functions for one line of JSON-RPC, in `engine/agent/src/rpc.rs`. The decoders and the conversations use them, so the form of a message is written in one place.

```
enum Dialect { Bare, V2 }          Bare: no "jsonrpc" key (codex). V2: "jsonrpc":"2.0" in every message (acp)
enum Shape<'a> {
    Request { id: &'a Value, method: &'a str },      an "id" and a text "method"
    Notification { method: &'a str },                a text "method", no "id"
    Result { id: &'a Value },                        an "id" and "result", no "method"
    Error { id: &'a Value, code: i64, message: &'a str },
    Other,                                           an object of another form, or not an object
}
fn shape(message: &Value) -> Shape
fn request(dialect, id: u64, method: &str, params: Option<Value>) -> Vec<u8>
fn notification(dialect, method: &str, params: Option<Value>) -> Vec<u8>
fn result(dialect, id: &Value, result: Value) -> Vec<u8>
fn error(dialect, id: &Value, code: i64, message: &str) -> Vec<u8>
fn id_text(id: &Value) -> String                     the JSON text of the id: 0, or "abc" with its quotes
```

1. `shape` accepts a message with or without the `jsonrpc` key, for both dialects: Codex took requests without it, and a later version can add it.
2. The lines of `request`, `notification`, `result` and `error` have their top-level keys in the order of the recordings (`jsonrpc`, `id`, `method`, `params`; `jsonrpc`, `id`, `result`), with no space and no line end. `params` not set: the key is left out. **The order of the keys inside `params` and `result` is free**: `serde_json` of the engine writes the keys of a `Value` sorted, and JSON-RPC gives the order no meaning. So a test of a wire line compares the parsed JSON with the recorded line, and the bytes only for the order of the top-level keys.
3. **The IDs of host requests** are numbers from 1, one series for each process, made by the conversation. **The IDs of agent requests** start at 0 for each process and are another series: an answer of the agent is matched only against host requests, and an answer of the host only against agent requests. An `id` is kept as the JSON value that came (a number or a text) and is sent back as that value.

### 4.4 The decoders and their versions

`DECODER_VERSION` is one number for each kind: `decoder_version(Claude)` is 3 (after part 6), `decoder_version(Codex)` is 1, `decoder_version(Acp)` is 1. `chat_turn.decoder_version` and the epoch of a `session:` stream (CONTRACTS-3.md 11.2 rule 1) use the number of the kind of the chat. A fix of one decoder makes only the chats of that kind read again. Derived events are made again from the journal exactly as in part 3 (6.5 of CONTRACTS-3.md, and `bastion chat rebuild-usage`): nothing of that is new.

What every decoder of part 5 does:

1. It never fails and never panics, for any bytes. A payload that is not a JSON object gives `raw` with the native type `not_json`.
2. **`raw`.** A request or a notification with a method that its table does not name: `raw` with `native_type` = the method. An answer whose `id` matches no open host request: `raw` with `response`. An object of another form: `raw` with `unknown`. A note of an unknown kind: `bastion/<kind>`. A `raw` event of a record with a place is stored. Unknown keys of a known message are ignored.
3. **Open host requests.** The decoder keeps, for each sent request with no answer yet, its `id` and its method, and for `session/resume` and `session/load` the `sessionId` that was sent. So it knows what an answer answers. This is in its state. A `process` note empties it.
4. **The request ID of an approval** is `<n>:<id>`: `<n>` is the count of `process` notes of the chat so far (in the state), `<id>` is `id_text` of the agent request. It is unique in a chat, though the agent counts from 0 in each process. The session manager keeps, for each pending approval, the JSON `id` to answer.
5. **Time.** `ts_ms` of an event is the time of its record. `emittedAtMs` and the other times of a frame are not read.
6. **The state** holds what CONTRACTS-3.md 5.1 rule 6 lists, for its wire: the native session, the model that the agent reported, the open turn and its native turn, the sums of the usage of the open turn, the tool calls with no result (ID, name, title, if it was declined), the pending approvals, the open host requests, the count of `process` notes. Two things more, **only while a turn is open**: for `codex`, the `changes` of each file change that runs, cut as an `input_json` (6.4); for `acp`, the text of each message part that is open, at most `ITEM_TEXT_EVENT_MAX_BYTES` (8.2). At a turn start both are empty, so the state that `chat_turn` stores holds no content.
7. **No path of a handshake is taken**: not `thread.path`, `codexHome`, `cwd`, `instructionSources`. Nothing of an account is taken: not `accountId`, not an email. The content of the agent (texts, tool inputs and outputs) can hold paths, as CONTRACTS-3.md 5.6 says.

## 5. Codex: the process and the conversation (card E59, lead)

### 5.1 The command line and the environment

```
<program> <the rest of command> app-server
          -c notify=[]
          -c features.multi_agent=false
          -c features.apps=false -c features.plugins=false
          -c mcp_servers.<name>.enabled=false          one for each MCP server of the owner's config (5.8)
          -c mcp_servers.bastion.command=<"tool">
          -c mcp_servers.bastion.args=<["--root","<root>","mcp","--chat","<chat_id>"]>
          -c permissions.bastion.filesystem=<the table of 5.7>
          -c permissions.bastion.network.enabled=false
          -c default_permissions="bastion"
          [-c model_provider=<"provider">, 17.2]
```

- Each value is TOML. A text and a list of texts are written with `serde_json` (a JSON string of `serde_json` is a TOML basic string, once its U+007F is written `\u007f`: `serde_json` leaves that character as it is and TOML refuses it; lead decision, E53 review); the table of 5.7 is an inline table whose keys and values are such strings, **written on one line** (TOML keeps an inline table on one line). The flags are arguments of the process, never a shell line. Every flag is built from data (paths, names of servers): card E53 builds them, and the lead reviews each as command-line data. **The engine never writes into a config file of the owner**, and never runs `codex mcp add`.
- **Codex itself writes one line there.** At `thread/start` in a project that the file does not hold yet, Codex adds `[projects."<main folder of the project>"] trust_level = "trusted"` to `config.toml` of the config folder of the account, as it does when the owner opens a folder in Codex himself. It did so in every run of the checker with a scratch `CODEX_HOME`, also with `-c projects."<path>".trust_level="untrusted"`, and no flag was found that stops it. The engine writes nothing there and removes nothing (section 24, decision 34). So each Bastion project becomes a trusted project of his terminal Codex too, once, and that trust is what loads the project's own config of 5.10.
- `notify=[]` turns the owner's `notify` program off for this process: the app notifies by itself (CONTRACTS-6.md section 8), and his program would notify a second time for every turn.
- `features.multi_agent=false`: a chat is one thread (6.1). The answer to `thread/start` said `multiAgentMode: "explicitRequestOnly"` with and without this flag, so the flag alone is no proof: 6.1 has the rule for a frame of another thread.
- The three kinds of flags after it turn the owner's own MCP servers, apps and plugins off, and the two `mcp_servers.bastion` flags are the entry of the hub (5.8, section 14).
- The three `permissions` flags are the sandbox of 5.7.
- No model and no effort on the command line: they go in the protocol (5.6).
- The folder of the process is the folder of the workspace. The environment is the one of CONTRACTS-3.md 6.2 (the engine, plus the workspace), then the `env` of the entry, with these changes: every variable of the engine whose name starts with `CODEX_` is removed (an engine that a developer started inside Codex must not pass its settings on); `CODEX_HOME` is set by the account (13.1) or stays removed.
- Pipes, the process group, the stderr lines in the log, the line limit, the stop sequence, the idle stop, the engine stop and `AGENT_PROCESSES_MAX` are those of CONTRACTS-3.md 6.2. The process ends with status 0 when stdin closes, also in a turn.

### 5.2 The handshake

After the note `process`, the engine writes, in this order:

1. `{"id":1,"method":"initialize","params":{"clientInfo":{"name":"bastion","title":"Bastion","version":"<build of the engine>"}}}`, and waits for its answer.
2. `{"method":"initialized"}`.
3. For a chat with no native session: `thread/start` with `cwd` (the folder of the workspace), `model` (only when `Chat.model` is not empty), `approvalPolicy` `"on-request"` and `developerInstructions` (the start instruction, section 15). **No `sandbox`**: the profile of the command line is the sandbox, and the schema says that a profile cannot be combined with a sandbox policy (recording `profile-commit`: the answer has `activePermissionProfile: {"id":"bastion"}`). For a chat with one: `thread/resume` (5.5).
4. It waits for the notification `mcpServer/startupStatus/updated` of the server `bastion` with the status `ready` or `failed`, at most `HUB_READY_WAIT`. **A `ready` or a `failed` that came at any time since the start of the process counts**: the first frames of the server can come before the answer to step 3 (recording `hub-resume`, process 2: `starting` 90 ms before the answer to `thread/resume`). A turn that starts before the hub is ready has no hub tool (recording `hub-resume`: the agent then called a tool that failed). `failed`, or no notification in time: the chat goes on with the notice of 6.2, and no hub.

The answer to step 3 gives `session_started` (6.2). The process is ready after step 4, and the head of the queue is delivered. A request of step 1 or 3 with no answer in `AGENT_INIT_WAIT`, an answer that is an error, or a handshake that is not done in `AGENT_INIT_MAX` from the start: the start failed (CONTRACTS-3.md 7.3: a notice with the cause and an action of 18.6, the process is stopped, the prompt stays `ACCEPTED`). Before the program starts, the engine does the check of 5.10 (the project's own config) and then reads the names of the owner's servers (5.8). After a failed start the engine runs the login check of 3.5 for the account (a status that is kept counts): with `LOGGED_OUT` the notice is "<name> is not logged in on account <x>." with the action `login`; else the notice holds the message of the agent, with the action `retry`. The hook rule of CONTRACTS-3.md 6.2 is for Claude only.

**Every host request has a wait.** After the handshake, a request of the engine (`turn/start`, `turn/interrupt`) with no answer in `AGENT_REQUEST_WAIT`: the engine writes a note `notice` with the level `error` ("<name> does not answer.", action `retry`) and stops the process; a turn that was open ends by the note `exit`.

The thread is written to the session files of the account (`ephemeral` is not set): the owner sees the chats of the engine in his own Codex thread list. This is the same as for Claude, whose transcripts are in his session folder.

### 5.3 A prompt

The order of one turn is the one of CONTRACTS-3.md 6.4. Step 3 writes the note `turn`, the row, then:

```
{"id":<n>,"method":"turn/start","params":{"threadId":…,"input":[…],"model":…,"effort":…}}
```

- `input`: a text block is `{"type":"text","text":…}`. A picture (CONTRACTS-3.md 6.3: the four media types, at most `ATTACHMENT_IMAGE_MAX_BYTES`) is `{"type":"localImage","path":"<absolute path of the file>"}` followed by a text block with its relative path; any other attachment is a text block with its relative path. `localImage` is in the schema and in no recording (section 23).
- `model` and `effort`: only when the field of the chat is not empty. So a change of the model or of the effort counts from the next turn, with no other line (5.6).
- No `sandboxPolicy`: the profile of the process is the sandbox of every turn (5.7).
- The answer comes at once and holds the native turn (`turn.id`). An answer that is an error ends the turn (6.3). No answer in `AGENT_REQUEST_WAIT`: 5.2.

A prompt that comes while a turn runs waits in the queue (CONTRACTS-3.md decision 5), unless the client steers it: then `turn/steer` with the native turn as `expectedTurnId` and the same `input` (CONTRACTS-3.md section 18.5).

### 5.4 Interrupt

`interrupt_chat` with a turn that runs writes `{"id":<n>,"method":"turn/interrupt","params":{"threadId":…,"turnId":<native turn>}}`. When the answer to `turn/start` did not come yet, the engine writes the interrupt as soon as that answer comes. The turn ends by `turn/completed` with the status `interrupted`. **`AGENT_INTERRUPT_WAIT` runs from the command `interrupt_chat`**, written or not: with no `turn/completed` of the turn in that time, the engine stops the process, and the turn ends by the note `exit` (CONTRACTS-3.md 7.5). The thread stays usable in the same process: the next prompt of the queue starts as after any turn, when the owner did not cancel the queue.

### 5.5 Resume, a new session, no fork

After an idle stop, a stop by the owner, a crash, or a restart of the engine, the next process of a chat with a native session sends, as step 3 of 5.2:

```
{"id":<n>,"method":"thread/resume","params":{"threadId":<native_session_id>,"excludeTurns":true,"cwd":…,"model":…,"approvalPolicy":"on-request","developerInstructions":…}}
```

`excludeTurns` true: the engine has the history in its journal, and Codex calls the answer with the whole history deprecated. `model` as in 5.2. This exact request is in the recording `hub-resume`: the answer has `turns: []`, and the next turn knew the turn before and the start instruction. The engine reads no history of the agent, for any kind: the chat that the app shows is the journal.

**A resume that the agent refuses** (an error answer: the session file is gone, or the account has none): the start failed. The notice is "<name of the agent> could not find the session of this chat.", with the action `new_session`. The engine never starts a new session by itself: the agent would answer with no memory of the chat, and the owner would not know why. The app shows the button "Start a new session" (18.6), which sends `update_chat` with `new_session` true: `native_session_id` becomes empty, a process that lives is stopped (at the end of a turn that runs), the engine writes a note `notice` with the level `info` and the text "A new session of the agent starts here. The agent does not remember the turns above.", and the next process starts with `thread/start`. `new_session` works for every kind (for Claude: no `--resume`). The journal and the events of the chat stay.

**No fork** in part 5: `thread/fork` and `session/fork` are in no recording, and no screen asks for one.

### 5.6 The model and the effort

`update_chat` with `model` or `effort` changes the row. For `codex` there is no line to write: the next `turn/start` holds both. A model that is set back to empty: Codex has no way to say "the default again" in `turn/start`, so the engine stops the idle process (or stops it at the end of the turn), and the next process sends no `model` in `thread/resume` and none in `turn/start`. Which model the agent then takes is its own choice (section 23).

**A model that Codex does not have** fails the turn with the message of the agent. So that the cause has a button: when a turn of a Codex chat ends `FAILED` and `Chat.model` is not empty and is not in the model list of 11.1 for the account (the kept list, or one side process), the engine writes a note `notice` with the level `error`, "<model> is not a model of <name> on this account.", with the action `choose_model`.

### 5.7 The sandbox, and the git trap (card E62, lead)

**The trap** (recording `git-sandbox`, no model): under `workspace-write`, `git add` and `git commit` fail with `index.lock: Operation not permitted` in a linked worktree (its git folder is outside the workspace) and in a main checkout too (Codex keeps `.git` read-only inside a writable folder). Every workspace of a git project is a linked worktree.

**What the first version asked for was a way out of the sandbox.** It made the whole git folder of the worktree a writable root. The checker proved (`rule7.py D`, no model): a sandboxed command rewrites `<gitdir>/commondir` to a folder that it made, with its own `config`, and the next git command of the host in that workspace (a checkpoint of the engine, the diff of the app, the owner's prompt) runs the program of the agent. `/tmp` was writable too, so every test under `/tmp` proved nothing.

**What the sandbox promises, and what the engine promises** (the lead's decision on the third check; section 24, decision 40). The sandbox of the agent limits accidents and casual escapes, as it does when the owner runs Codex by hand. It is not promised as a wall against an agent that is set on getting out: three checks each found one more way, and each way went through a program that the host runs later. **The duty of the engine is narrower, and it is absolute: no program that the agent wrote or planted runs because of something that the engine does on its own** (a checkpoint, a diff, a status, a start of an agent, a probe), **unless the owner allowed it once, with the commands shown.** The owner's own terminal is his: what he runs there himself is outside this contract, and where the engine can see a trap for it, it says so (rule 8). Every rule of this section, of 5.10 and of section 16 is read against that sentence, and each test of them checks it: after the plant, the engine's own command sequence runs, and no marker file exists.

**The sandbox is a named permission profile of Codex**, given at the start of the process (5.1), with the approval policy `on-request` from the handshake:

The table is shown on several lines here; the flag holds it on one.

```
-c permissions.bastion.filesystem={
     ":minimal" = "read", ":root" = "read", ":project_roots" = { "." = "write" }, ":tmpdir" = "write",
     "<gitdir>" = "write",
     "<gitdir>/commondir" = "read", "<gitdir>/gitdir" = "read", "<gitdir>/config.worktree" = "read", "<gitdir>/hooks" = "read", "<gitdir>/info" = "read",
     "<common>/objects" = "write", "<common>/refs" = "write", "<common>/logs" = "write",
     "<common>/refs/bastion" = "read",
     "<common>/packed-refs" = "write", "<common>/packed-refs.lock" = "write", "<common>/packed-refs.new" = "write",
     "<the real folder of each shared folder>" = "write" }
-c permissions.bastion.network.enabled=false
-c default_permissions="bastion"
```

1. `<gitdir>` is `git rev-parse --absolute-git-dir` in the workspace (`<main>/.git/worktrees/<name>`: the index, `HEAD`, the lock files). `<common>` is `git rev-parse --git-common-dir`, made absolute. Both are made canonical (no link in the path). **Writable:** the git folder of the worktree, and of the common folder the objects, the refs, the logs and the three `packed-refs` files (without them every commit prints an error for `packed-refs.lock`, and `git pack-refs` fails). **Read-only, though inside a writable folder:** `commondir`, `gitdir`, `config.worktree`, `hooks` and `info` of the git folder of the worktree (git reads `info/exclude` and `info/attributes` from the common folder today, so `info` there is closed for good measure: the checker could make it). **Never writable:** the rest of the common folder (`hooks`, `config`, `info`, the git folders of the other worktrees), and `<common>/refs/bastion` (rule 6). An entry for a path that does not exist is given all the same: it then cannot be made.
2. The real folder of each shared folder of the project (CONTRACTS-2.md: a workspace has a link to it), made canonical: the start instruction tells the agent that it may change them. The profile is built at each start of a process. A change of the shared folders of a project counts from the next process of each chat. Only "not found" makes a part of the path "not made yet": a part that cannot be read leaves the folder out (an agent made a folder unreadable to hide a link below it), and so does a shared folder that holds `<common>` or `<gitdir>` (lead decision, review of 14 Nov).
   **A path of the table with `*`, `?`, `[` or `]`** cannot be written: Codex 0.153.4 reads such a key as a pattern, allows a pattern only `deny`, and then loads no config at all. The start is refused with `FAILED_PRECONDITION` ("rename the folder"), the path in the log (lead decision, review of 14 Nov). A key with U+007F is written `\u007f` (5.1).
3. A project of kind `FOLDER`: only the first four entries. When the folder is a git repository by itself, a commit there needs an approval (rule 5): Codex keeps the `.git` of the start folder read-only.
4. `/tmp` is not writable (the answer to `thread/start` shows the profile as a policy with `excludeSlashTmp: true`). `:tmpdir` is the temp folder of the user (`$TMPDIR`): with it out of the sandbox every `git` call took about 10 seconds (surprise 10 of the first recordings, which is about `excludeTmpdirEnvVar`). **A test of the sandbox never has its repository under `/tmp` or `$TMPDIR`**: there everything is writable or nothing is, and the test passes or fails for the wrong reason.
5. **With or without an approval.** With the profile a commit needs no approval. Under `on-request` the agent can still ask to run a command outside the sandbox, with a `reason` (recording `commit-in-worktree`): the owner sees an approval card with that reason. The network is off in the sandbox, so `git push`, `gh` and a package install ask in that way.
6. **What the agent can still do in git, and what the engine trusts.** `refs` is writable, so a sandboxed command can make, move and delete any branch and tag of the project (`git update-ref refs/heads/main HEAD` ended with status 0 in the recording), and it can delete objects. This is accepted: a Claude chat has no sandbox at all, a branch is restored from the log of the branch or from origin, and narrowing `refs` to one branch breaks `git checkout -b`, `git stash` and `git tag`. **The refs of the engine are not trusted**: `<common>/refs/bastion` is read-only in the profile (the write of a checkpoint ref ended with status 128 in the recording), and section 16 rule 5 says what the engine does all the same, because `packed-refs` is writable.
7. The engine sends this profile for every Codex chat, whatever the owner's `config.toml` says about approvals and the sandbox (section 24, decision 9). A project config file cannot change it: with `default_permissions` and `approval_policy` in `<workspace>/.codex/config.toml`, the answer to `thread/start` still said the profile `bastion` and `on-request` (checked with no model): the flags of the command line win.
8. **A git repository that the agent makes inside the workspace.** A sandboxed command can make a repository in a subfolder (`git init sub`), set `core.fsmonitor` or a `filter` in that repository's own config (it is inside the workspace, so it is writable), and stage the folder (`git add sub`: a gitlink). A git command of the host that then walks into the folder runs the agent's program outside the sandbox (the second and third checkers, no model).
   - **The engine and the app never walk into it**: section 16 rule 6, for every git command of the engine that reads the work tree. This is the engine's duty, and it has no exception.
   - **The owner's own shell stays exposed** (his prompt, his editor, another git tool run a plain `git status`). So the engine looks, and says it. At the end of each turn of a Codex chat in a workspace of a git project, the engine compares two lists with the ones of the start of that turn: the gitlink entries of the index (`git ls-files -s -z`, mode 160000), and the folders below the workspace folder that hold a `.git` entry and that git reports as untracked (`git ls-files --others --exclude-standard --directory -z`, each entry that ends with `/` and holds `.git`). Both lists are read with `-z`: without it git quotes a name with a special character, and the agent chooses the name. For each one that was not there at the start of the turn, it writes a note `notice` with the level `warning`, the text "The agent made a git repository inside this workspace: <path>", the action `nested_repo` and the `subject` <path> (relative). The engine keeps the paths that it reported, for each workspace, in `workspace.nested_reported` (section 21): `remove_nested_repo` takes only one of them.
   - **"Remove it"** sends `remove_nested_repo`. The engine resolves the path again at the click, part by part, and refuses it when a part is a link or leaves the workspace (the notice stays in the chat, and a later turn can swap a part): `INVALID_ARGUMENT`. It takes the gitlink out of the index when there is one, with **`git --literal-pathspecs rm --cached -f -- <path>`**. `--literal-pathspecs`: git reads a path argument as a pattern, and the agent chooses the name of the folder. The fourth checker made a repository in a folder named `*` from the sandbox: without the flag the command took every tracked file out of the owner's index, and for a folder named `:colon` it failed, so the button could never work. With the flag only the one entry goes. `-f`: without it git refuses when the nested repository changed since it was staged, which is the normal case (the third checker). **Every path that the engine gives to a git command is given as a name** (section 16 rule 6). It moves the folder to `<root>/state/trash/<workspace_id>/<time in ms>-<n>/` (`<n>` counts from 1: the name of the folder is not a part of the path, so no name is too long), by a rename, or across disks by a copy that copies a link as a link, then a delete. **Inside the moved folder it renames `.git` to `git-removed`**, so that a shell prompt in the trash runs nothing of it. A file `origin.txt` beside the moved folder holds the relative path that it came from. Nothing of the trash is ever deleted by the engine in part 5: the owner can put a folder back by hand.
   - **"Keep it"** does nothing on the host: the repository is in the list of the next turn's start, and is not reported again. That is for good: a later change of the config of a kept repository is never reported.
   - **Known limits, written as they are.** (a) The notice comes at the end of the turn. A turn has no time limit, and the owner's shell is exposed from the moment of the agent's `git add`. (b) The first list sees a gitlink at any depth, also inside a folder that git ignores (the third checker). The second list does not see: a repository inside an ignored folder (also one that the agent ignored itself with a line of `.gitignore`), a repository below a new untracked folder (`--directory` prints the outer folder, which holds no `.git`), and a folder in the form of a bare repository with `core.worktree` (no `.git` entry). A git command at the root of the workspace does not walk into these three; a git command that the owner, or an editor that opens every repository that it finds, runs inside such a folder does. Those are the owner's terminal. (c) A repository that a Claude or OpenCode chat makes is not reported: those agents have no sandbox, and need no such door.
   - This is a property of every `workspace-write` sandbox of Codex, also in his terminal. It is written here because Bastion runs the agent while no one watches.

**Proven.** With no model (the checker, `profile.py`): `git add`, two commits, `git stash` and `git checkout -b` end with status 0; writes to `<common>/hooks/x`, `<common>/config`, `commondir` (write, rename over it, delete), `gitdir`, `config.worktree`, `<gitdir>/hooks`, the home folder and `/tmp` fail. **In a real turn** (recording `profile-commit`, a repository under the home folder): the turn committed with no request for approval; the writes to `<common>/hooks/x`, `<common>/config`, `<gitdir>/commondir`, `<gitdir>/config.worktree` and `mkdir <gitdir>/hooks` failed with status 1, and `git update-ref refs/bastion/cp/ws/1 HEAD` with status 128; the host then found the commit, the old `commondir`, no hook, the old `config` and the old checkpoint ref. So decision 8 stands: a commit needs no approval.

The second checker ran the whole table again with no model (`prof.py`), on one line and with line ends, with a shared folder: the same results, and `/private/tmp`, the `.git` file of the workspace, `<common>/info`, `<common>/worktrees` and a link to a file of the home folder are refused too.

**The first step of card E62**, with no model and no cost, in a repository outside every temp folder, **with a scratch `CODEX_HOME`** (a thread writes a trust line into the config of the account, 5.1: a test never does that to the owner's file; `command/exec` needs no login): the two checkers' scripts as a test of the repository (`tests/codex-stream/test_profile.py`, run by the suite, never by the gate: it needs the real `codex`), with the profile that `sandbox_profile(…)` of the engine builds, a shared folder, and the entries of `refs/bastion` and `<gitdir>/info`. Its pass list: the commit, the stash and the new branch end with status 0; the writes of the table of the second checker's report fail; **and the nested repository**: a sandboxed command plants a repository with `core.fsmonitor` and a `filter`, changes a file in it, and stages it; a control (a plain `git status` in a copy of the workspace) must make the marker, so that the plant is known to work; then **the engine's real checkpoint function** runs on the host with the gitlink already in the owner's index (section 16 rule 6), then its status, its diff, its two lists of rule 8 and a restore of that checkpoint: no marker file, and the lists name the folder. The same with a planted `.codex` folder and a planted `.opencode` folder (5.10): the engine starts no program of an agent.

The checkpoints of the engine (section 16) run in the engine, outside every sandbox.

### 5.8 MCP servers, the project config file, and the other requests of the agent

**The owner's own MCP servers, apps and plugins are off in a Codex chat** (section 24, decision 11). The reason is a recording (`hub-resume`): a tool of his server `node_repl`, which runs JavaScript, ran with no approval and no question, outside the sandbox (an MCP tool runs in the process of its server, and this one says `readOnlyHint: true`). One of his servers is his computer-use server. So a Codex chat would have a way around the sandbox with no card. Part 4 brings his servers back through the hub, where the engine decides who asks.

1. `features.apps=false` and `features.plugins=false` turn off the servers that apps and plugins bring.
2. **The names of the servers of his `config.toml` come from `config/read`**, asked in a side process (5.9) before each start of a chat process: `{"id":2,"method":"config/read","params":{"includeLayers":false}}`; the names are the keys of `result.config.mcp_servers` (recording `config-read`: `a.b` and `plain`, in 0.03 seconds, and no program of a server ran). The engine passes `-c mcp_servers.<name>.enabled=false` for each, **except the name `bastion`**: a server of his own with that name would be turned off together with the hub entry (the third checker: then no `bastion` started), so the start failed, with the notice "An MCP server of your Codex config is named bastion. Bastion needs that name. Rename it in the config of Codex." and the action `fix_on_host`. Nothing is kept from one start to the next: a server that the owner added a minute ago is in the list. (`mcpServerStatus/list`, which the second version used, connects to every server to list its tools: it started each of his programs and took 3 to 8 seconds. It is not used.)
3. The side process fails, or its answer has no such object: the start failed, with the notice "Bastion could not read the MCP servers of Codex." and the action `retry`.
4. The name goes into the flag as a bare key. A name with a character other than a letter, a digit, `_` and `-` cannot be written (a quoted key ends the process: `mcp_servers."a.b"` gave "invalid transport"): the start failed, with the notice "The MCP server <name> of Codex has a name that Bastion cannot turn off. Rename it in the config of Codex." and the action `retry`.
5. **A server other than `bastion` that sends a start notification** (any status) in a chat process, at any time: the engine stops the process at once (a turn that runs ends by the note `exit`; no prompt is delivered on such a process), and starts it one more time, with the names read again. The second time in a row: no restart, and a note `notice` with the level `error`, "The MCP server <name> of Codex starts in this chat, and Bastion cannot turn it off.", with the action `retry`. A chat never runs a turn beside a server that the rules above did not allow. The one exception is a project config that the owner allowed (5.10).
6. **A line in the chat says it**, once for each chat: with the first `process` note of a chat of kind `codex`, the engine writes a note `notice` with the level `info`: "Your own MCP servers, apps and plugins of Codex are off in a Bastion chat. The tools of Bastion are on."

**The project's own config of Codex** (`<workspace>/.codex/`) can start programs too, and no flag turns it off. The engine checks it before every start: 5.10. In a process that started with an allowed project config, rule 5 above does not stop the process for a server that starts (the engine cannot know the names of that file for sure): each server other than `bastion` gives a `notice` with the level `warning`, "The MCP server <name> of the project's Codex config started in this chat.", once for each server and process.

**An MCP tool that Codex asks about is an approval** (recording `hub`). Before a tool call of an MCP server with no `readOnlyHint`, Codex sends the request `mcpServer/elicitation/request` with `mode` `form`, `serverName`, `message` and `_meta.codex_approval_kind` = `mcp_tool_call`. That request is an approval of section 9 (9.2). An elicitation of another form (another `mode`, or no such `_meta`) is one of "the others" below.

**The others.** The schema has ten requests of the agent. Two are approvals, and the MCP question above is a third. For each of the others (`item/tool/requestUserInput`, `item/permissions/requestApproval`, another `mcpServer/elicitation/request`, `item/tool/call`, `account/chatgptAuthTokens/refresh`, `attestation/generate`, `applyPatchApproval`, `execCommandApproval`), and for a request with a method that the schema does not have, the engine answers at once with the error `-32601` and the message `not supported by this host`, so that the agent never waits for ever. The decoder gives `raw` for the request, and a `notice` with the level `warning`: "The agent asked for something that Bastion does not support yet (<method>)." None of these is in a recording (section 23).

### 5.9 The side process

```
<program> <the rest of command> app-server -c notify=[] -c features.apps=false -c features.plugins=false [-c model_provider=…]
```

in the folder `<root>/state/probe/` (CONTRACTS-3.md 17.1), with the environment of 5.1 for one account. The engine writes `initialize`, `initialized`, then the requests of the caller, reads up to the last answer, at most `PROBE_WAIT`, and closes stdin. No thread starts, so no model request is made, no trust line is written (5.1), and none of its three requests starts an MCP server of the owner (recordings `limits`: four answers in 2.5 seconds; `config-read`: no program ran). Nothing of a side process goes into a journal. It has three callers: the limit probe (12.3, `account/rateLimits/read`), `list_models` (11.1, `model/list`) and the names of the owner's MCP servers (5.8, `config/read`). Callers that ask the same thing for the same agent and account while a side process runs share its answer: one process, not one for each caller.

### 5.10 The project's own config of an agent (Codex, OpenCode and Claude Code; cards E54, E55, E59, E60, E66)

A project can hold config of an agent in its own folder, and both agents run programs that such config names, outside every sandbox and with no card: an MCP server, a hook, a plugin. The folder is inside the workspace, so a file of the repository, a chat with no sandbox, or (for `.opencode/`) even the sandboxed Codex agent can put it there. By the engine's duty of 5.7, **the engine starts no program of an agent, not the agent itself and not a probe of it, in a workspace whose project config it did not find plain or the owner did not allow.** This is owner question 5-6, for the three agents (section 24, decisions 33 and 41).

**1. Where each agent reads** (each checked with no model: a marker server for Codex with a scratch `CODEX_HOME`, `debug config` for OpenCode in a scratch folder):

| Agent | What it reads, from the folder where it starts up to the folder that holds the `.git` entry | Not read |
|---|---|---|
| Codex | `.codex/config.toml`; and, once the project is trusted (Codex trusts it at the first `thread/start`, 5.1), hooks and exec policy rules of that folder (`.codex/hooks.json`, `.codex/rules/*.rules`: Codex says so in its own warning for an untrusted project; that they take effect is not proven, so they count) | A subfolder; the main folder of the project (another folder than a linked worktree); a folder above the `.git` entry |
| Claude Code | `.claude/settings.json`, `.claude/settings.local.json` and `.mcp.json`; and the folder `.claude/` itself. The help of the installed version (2.1.322, `--restricted`) lists what it loads from a working directory: "CLAUDE.md, skills, installed plugins, hooks, MCP servers, custom commands and agents, output styles, workflows". A settings file can name programs in several keys (`hooks`, `statusLine`, `apiKeyHelper`, the credential helpers, `env`), and its `permissions` can allow a tool with no question | `CLAUDE.md` is read, and is not checked: it is an instruction, as the files of the repository are. What the limit probe loads: nothing of a project (it runs in `<root>/state/probe/` with `--setting-sources ""`, CONTRACTS-3.md 17.1). The places were read in the help and in the docs of the settings, not seen in a run with a marker (section 23) |
| OpenCode | `opencode.json`, `opencode.jsonc`, `.opencode/opencode.json`, `.opencode/opencode.jsonc`; and the folder `.opencode/` itself: a file in `.opencode/plugin/`, `.opencode/plugins/` runs at each start, also at `debug config` (the third checker: four markers), and OpenCode reads agents, commands and tools from that folder | `.opencode/config.json`; a subfolder; the main folder of the project; a folder above the `.git` entry |

The engine starts every agent in the folder of the workspace, and a worktree holds a `.git` entry. So **for a workspace of a git project the places are, in the workspace folder: `.codex/` (Codex); `opencode.json`, `opencode.jsonc` and `.opencode/` (OpenCode); `.claude/` and `.mcp.json` (Claude Code).** For a project of kind `FOLDER`: the same, and the same names in each folder above it, up to the first folder with a `.git` entry (with none above: only the folder itself), but never the home folder of the host user or a folder above it: there `.claude/` and `.codex/` are the owner's own user config, which the agent reads anyway, and a home folder that is a repository (of dotfiles) would refuse every start with no way forward (lead decision, E66 check).

**2. Plain.** A place that is not there is plain. Else:

- **Codex.** `.codex/` holds nothing but one regular file `config.toml`, and that file is plain: it is valid UTF-8 with no BOM and no control character other than a tab and a line end (`\n` or `\r\n`), at most `PROJECT_CONFIG_FILE_MAX_BYTES`, and every line matches one of: only spaces and tabs; `^[ \t]*#[^\r\n]*$`; `^(model|model_reasoning_effort|model_reasoning_summary|model_verbosity|personality|service_tier)[ \t]*=[ \t]*"[^"\\\r\n]*"[ \t]*(#[^\r\n]*)?$`. No line starts a table. The engine has no TOML parser and gets none (rule 4 of AGENTS.md), so this is a list of what is known to start nothing, not a search for what does.
- **OpenCode.** Each of `opencode.json`, `opencode.jsonc`, `.opencode/opencode.json`, `.opencode/opencode.jsonc` that is there is a regular file of at most `PROJECT_CONFIG_FILE_MAX_BYTES` that `serde_json` reads as one JSON object (so a `.jsonc` file with a comment is not plain) whose keys are only `$schema`, `model` and `small_model`, each with a text that holds no `{`, **and no `{` in the bytes but the one that opens the object** (OpenCode replaces the words on the raw text before it parses, so a repeated key, of which `serde_json` keeps the last, hid one from the check of the values: lead decision, review of 14 Nov) (OpenCode puts the value of a variable or the bytes of a file in place of `{env:…}` and `{file:…}` in a text of its config, so a file of the workspace could bring a secret of the owner into the name of a model; lead decision, E55 review). And `.opencode/` holds nothing else, except a regular file `.gitignore` (OpenCode writes one there by itself).
- **Claude Code.** The rule is what the framing of 5.7 needs: no program runs because the engine starts the agent or delivers a prompt to it. `.claude/` holds nothing but:
  - the regular files `settings.json` and `settings.local.json`, each of at most `PROJECT_CONFIG_FILE_MAX_BYTES` and read by `serde_json` as one JSON object whose keys are only from this list: `$schema`, `model`, `outputStyle`, `includeCoAuthoredBy`, `spinnerTipsEnabled`, and `permissions` when it is an object whose keys are only `deny` and `ask`. (`cleanupPeriodDays` is not on the list: the program deletes older transcripts at a start with it, so a file of a repository could delete the owner's sessions and the resume of his chats.)
  - the file `CLAUDE.md` and the folder `rules/` with any files: they are instructions, as `CLAUDE.md` of the workspace is;
  - the folders `skills/`, `commands/` and `agents/`, **when every regular file in them passes the line rule below**. These files are prompts, but a prompt file of the installed version can carry more than a prompt (the fourth checker, from the text of the program): `hooks` in its frontmatter (a shell command, with no question), `allowed-tools` (a tool allowed with no question, which this rule refuses as `permissions.allow` in a settings file), `!` command blocks with a `shell` key, and for an agent file hooks and MCP servers. As far as that text shows, these run when the skill is used, not when the agent starts; they still are a program with no card. **The line rule:** the file is valid UTF-8 of at most `PROJECT_CONFIG_FILE_MAX_BYTES`, with no `\r` that a `\n` does not follow; when its text (after a BOM) starts with `---`, the frontmatter is the lines after that first one up to the next line that is `---` (with none: the whole file), and each line of it, after its leading spaces and tabs, is blank, a comment (`#`), a list item (`-` then a space, a tab or the end of the line: an item belongs to the value of a key or makes the frontmatter a list, never a key), or a plain key, `^[A-Za-z0-9_][A-Za-z0-9_.-]*[ \t]*:([ \t]|$)`, whose name is none of `hooks`, `allowed-tools`, `shell`, `mcpServers`, `permissionMode` (no case); and no `!` in the file stands right before or right after a backtick (the two forms of a command block in 2.1.322: ``!`…` `` and the fence `` ```! ``). Claude Code reads the frontmatter as YAML (`Bun.YAML.parse`, from a first `---` with any white space to the next `---`), where a flow mapping, a quoted key with an escape, a tag, an anchor or a merge key names a key that no line shows: so a line of any other form (the next line of a text of several lines too) is not plain (lead decision, E66 check, 16 Nov: the line rule of 13 Nov let `{hooks: …}`, `"hoo\x6bs":`, `<<: *a` and the fence through). A file that is not regular, or that fails one of these, makes the place not plain. A folder inside the three folders is walked the same way.
  - And `.mcp.json` is not there, or is a JSON object whose only key is `mcpServers` with an empty object.
  - A regular file whose name ends with `.lock`, anywhere in `.claude/`, is left out of this rule, as it is left out of the digest (rule 6): Claude Code makes such files while it runs (lead decision, E66 card, 15 Nov). A `.lock` entry that is a link, a folder or another kind is not plain.
  - **Not plain:** `hooks`, `statusLine`, `apiKeyHelper`, `env`, `enabledPlugins`, `extraKnownMarketplaces`, `enableAllProjectMcpServers`, `enabledMcpjsonServers`, `cleanupPeriodDays`; `permissions` with `allow`, `defaultMode` or `additionalDirectories` (a planted allow would let later commands run with no question); an `.mcp.json` with a server; a prompt file that fails the line rule; any other file or folder in `.claude/` (for example a `hooks/` folder); and every key that the list does not name. The engine does not pass `disableSkillShellExecution` or any other setting to Claude for this: it would change what the owner's own skills do. Every entry of the place is in the digest when the place is not plain, so the owner sees what he allows; while the place is plain, a change in the prompt folders is checked again by the line rule and asks nothing.
- **Why the lists of Codex and OpenCode are not relaxed in the same way.** `.codex/` has no prompt-only folder that Codex is known to read from a project (its instructions are `AGENTS.md`, outside `.codex/`, and not checked). In `.opencode/`, an agent file can carry its own `permission`, which is the override of 7.1 and not a prompt, and whether a command file can run a shell line with no question was not looked at: so every entry there still asks. A later version can open `.opencode/command/` when that is known (section 23).
- Anything else is **not plain**: another key (`plugin`, `mcp`, `permission`, `agent`, `instructions`, `command`, `provider`, and every key that this list does not name), another file or folder in `.codex/` or `.opencode/` (a hooks file, rules, a plugin, an agent, `node_modules`), a link, a FIFO or any entry that is not a regular file or a folder, a file that cannot be read. The engine opens each entry without following a link and without blocking, and reads at most the limit.

**3. Not plain, and not allowed with these bytes: the start is refused.** The engine runs nothing of the agent: not the process of the chat, not a side process, not `debug config`, not `check_agent`'s login check in that folder (it runs in the home folder). The note `notice` has the level `error`, the action `project_config`, and as `subject` the first entry that is not plain: a regular file, or a folder (with `/` at its end), or another kind of entry. Its text: "This workspace has config of <name> that can start programs outside the sandbox: <the relative paths of the entries that are not plain, at most ten>." and, for Codex, each line of `config.toml` that starts with `[mcp_servers.` with the `command` and `args` lines that follow it, as they are written (cut at `EVENT_TEXT_MAX_BYTES`; the file is content of the workspace, as a tool output is).

**4. The buttons** (18.6): for a `subject` that is a regular file, "Open the file" (the editor of part 6); for a folder, **"Show the folder"** (the Files drawer at that path); for a link, a FIFO or another kind of entry, the engine leaves `subject` empty and writes the path in the text of the notice, and the app shows "Open a terminal there" (a terminal in the folder of the workspace) for an empty `subject` (lead decision, S5a review). And "Start anyway".

**5. "Start anyway".** The app sends `read_project_config { workspace_id, kind }` and shows what it gives: each file of the places of rule 1 with its relative path, its size and the start of its text (`PROJECT_CONFIG_SHOW_BYTES`). The confirmation says, above the files: **"<name> will run the commands of these files outside the sandbox, with no question. The files can name programs of this workspace, and the agent can change those programs. So Start anyway trusts the code of this workspace from now on, until one of these files changes."** The app then sends `allow_project_config` with the `digest` that came with the files. The engine computes the digest again (else `FAILED_PRECONDITION`: the owner would allow bytes that he did not see), stores it in `workspace.codex_config_ok`, `workspace.opencode_config_ok` or `workspace.claude_config_ok` (section 21), and the app sends `retry_chat`.

**6. The digest** (no digest, and the notice of `fix_on_host`, when the relative path of an entry holds a control character: a tab or a line end in a name would let two different sets of files give one digest; lead decision, E54 review) is the SHA-256, as 64 hex characters, of the lines `<relative path>\t<kind>\t<SHA-256 of the bytes, or of the target text of a link>\n` of every entry of the places of rule 1, sorted by the bytes of the path; `<kind>` is `file`, `dir`, `link` or `other`. Two things are left out of it: a file of `.claude/` whose name ends with `.lock` (Claude Code makes such files while it runs), and `.opencode/node_modules` (OpenCode fills it after a plugin was allowed, and it is code of the workspace, which rule 5 says is trusted then). These count for no limit, but the walk still stops: more than twice `PROJECT_CONFIG_FILES_MAX` entries of any kind is too large as well (a folder of a million `.lock` files would else be walked at each check; lead decision, automated review of E66). At most `PROJECT_CONFIG_FILES_MAX` entries and `PROJECT_CONFIG_TOTAL_MAX_BYTES`: above either, there is no digest, `read_project_config` answers with an empty `digest`, the app shows no "Start anyway", and the notice has the action `fix_on_host` with "The config of <name> in this workspace is too large to show. Make it smaller on the host, then press Retry." The same for a folder of a place that cannot be listed, and an entry that cannot be looked at or read: no digest (the owner would allow bytes that he cannot see, and a change behind them would never ask again), and `fix_on_host` with "The config of <name> in this workspace cannot be read: <the relative path>. Make it readable on the host, then press Retry." (lead decision, E66 check; the engine logs the error).

**7. How long a choice holds.** At each start the engine computes the digest and compares it with the stored one. **For OpenCode, after a start that the owner allowed, the engine takes the digest once more when the session is up (the answer to `session/new` or `session/resume`) and stores that one as allowed**: OpenCode writes `package.json` and a lock file into `.opencode/` when it loads a plugin for the first time, and the owner already trusted the code of the workspace; without this the next start would ask a second time for nothing. Any change of a file of the places, a new file and a removed file ask again. What "Start anyway" does not cover is said in the confirmation: the programs that the files name. A sandboxed Codex agent cannot change `.codex/` once it exists (the third checker: write, rename and move all refused), so it cannot race the digest; it can change a script that the file names. That is why the choice is "trust this workspace", and not "trust these bytes".

**8. A place above a `FOLDER` project** (rule 1) that is not plain cannot be shown or allowed in the app (it is outside the workspace). The start is refused with "A folder above this project has config of <name> that can start programs: <the path, relative to the folder of the project, for example ../../.codex>. Remove it or empty it on the host, then press Retry." and the action `fix_on_host`.

**9. The engine's own probe of OpenCode.** `opencode debug config` (7.1) loads the project config like a start does: it ran the plugin files, and it writes into `<workspace>/.opencode/` (a `.gitignore`; with a plugin also `package.json`, `package-lock.json` and `node_modules`). So it runs only after this check passed, and "it started no server" of the third version is true only for a project with plain config.

**10. A race** between the engine's read and the start of the agent is accepted for a file that a chat with no sandbox writes at that moment; such a chat needs no race.

**Claude chats** (decision 41). The check runs before each start of a `claude` process of a chat (CONTRACTS-3.md 6.2), with the same notice, the same buttons, the same confirmation and the same digest. A project that carries only instructions, plain settings and prompt files that pass the line rule starts with no notice. A project whose settings hold hooks, a status line, allowed permissions, an `env` block, an `.mcp.json` with a server, or a skill with `allowed-tools` asks: the owner sees the notice once for each workspace and for each change. That is the price of the rule.

**A Claude process that lives reads its settings again** (the fourth checker, from the text of the program: it watches the settings and the skills of the project and takes new hooks into the running process; not seen in a run). A process stays up to `AGENT_IDLE_STOP`, and a sandboxed Codex chat of the same workspace can write `.claude/settings.json` in that time (`.claude/` is not guarded by the sandbox as `.codex/` is). So a check at the start alone is not enough, and for Claude it also runs:

- **before each prompt that the engine delivers** to a `claude` process that lives (step 3 of CONTRACTS-3.md 6.4, before the note `turn`);
- **at the end of every turn of every chat of the workspace**, of any agent (after the checkpoint `TURN_END`), for each `claude` process of that workspace that lives.

When the place is then not plain and not allowed with its bytes of now, **the live process is stopped at its turn boundary** (an idle one now, with the reason `stopped`; one in a turn at the end of that turn), by `SIGKILL` to its process group and not by the end of its stdin and `SIGTERM`: a Claude that ends by itself runs its `SessionEnd` hooks, which may be the ones just written (lead decision, E66 check; its transcript is written as it goes, so a resume still works), the prompt that waited stays `ACCEPTED`, and the notice is the one of a refused start (`project_config`). The process starts again only after the check passes. **Every other stop of a `claude` process** (the owner's stop, the idle stop, a change of account, the stop of the engine, a stop at a limit) runs the check first, in the background of the stop: when the place is not plain and not allowed with its bytes of now, or the check cannot end, the stop is that `SIGKILL` too; else it is the stop of CONTRACTS-3.md 7 (lead decision, automated review of E66, 16 Nov: a hook written by a program outside the engine, before any check, must not run at a graceful stop). Such a stop writes no notice of its own: the check of the next start writes it. The engine does not start Claude with `--setting-sources` or its own copy of the settings: that would change what the owner's Claude chats load. **What is left** is written in section 23: a Claude turn that runs while a turn of another chat of the same workspace writes the place, and a hook event that fires in an idle process between the write and the end of the writer's turn. The same two moments apply to no other agent: Codex and OpenCode are not known to read their project config again while they run (section 23).

**Places that Claude Code finds while it runs** (card E66b; the research and two runs of 16 Nov, `research/2026-11-16-claude-nested-skills.md`). Two more sources of skills, seen in 2.1.322:
- **The main folder of the project.** In a linked worktree (every workspace of a git project) that has no `.claude/skills/`, `.claude/commands/` or `.claude/agents/` of its own, Claude Code loads those of the main folder of the project (its own files there, tracked or not). So for Claude, rule 1 also has these places: `<main folder>/.claude/skills/`, `commands/` and `agents/`, each when the workspace has none of that name; walked with the rule of the Claude places (the line rule for their files), in the digest under the relative path `<main>/.claude/…` (the word `<main>` in place of the path of the main folder), at every moment of the check.
- **A `.claude/skills/` folder below the workspace folder.** Claude Code adds the skills of `<D>/.claude/skills/` for a folder `D` below its starting folder when a file under `D` is read, written or named with `@`, unless `D` is ignored by git; it follows links, and a skill acts when it is used: one with `allowed-tools` runs the commands it allows with no question (run 1). What Claude lists is no evidence of what it loaded (the E66b checkers: a skill's own description can name another folder; a skill with `user-invocable: false` is never in the list, and the model can still use it). So the engine does not wait for Claude: **at every moment of the check** (start, prompt, end of a turn, every stop of claude) **and at every `commands_changed`** of a live process, it lists the places below the workspace folder with git, `git ls-files -z --cached --others --exclude-standard` in the workspace folder (the engine's git, no global excludes file, so the engine never ignores more than Claude does; in its own process group, within `TOOL_TIMEOUT`), and takes:
  - every `<D>/.claude/skills/` such that a listed path has a part `.claude` (no case) with a part after it, at `<D>/.claude/` (`D` not empty: the workspace's own is rule 1's): the disk decides whether `<D>/.claude/skills` is there (the disk of the Mac opens `skills` also for `ſkills` and `sKills` with the Kelvin sign, which git lists as they are written; the E66c checker);
  - every listed entry named `.claude` or `skills` below the workspace folder that is a link (a link anywhere on the way into a place is not plain), and every listed link to a folder whose target holds `.claude/skills` (Claude follows it; not plain), and every listed link whose target is the workspace folder, a folder above it or a folder inside it (through it, git's answer about an ignored folder is an error and Claude loads it; not plain).
  - Claude asks git only whether `D` (the folder that holds `.claude`) is ignored, not the files: so a second listing, `git ls-files -z --others --ignored --exclude-standard --directory`, and every entry with a `.claude` part (an ignore line on `.claude/` lists `<D>/.claude/`) gives `D` (git lists an ignored folder whole, so a `D` seen inside an entry is not ignored itself); its `<D>/.claude/skills/` is taken from the disk; an ignored entry whose path holds `*`, `?`, `[` or `\\` is looked into as a nested repository is (Claude asks git with the path as a pattern, which then matches tracked paths and is not ignored);
  - a nested repository below the workspace (an index entry that is a gitlink, or an `--others` entry that holds a `.git`): Claude's question to git fails there, so it loads every `.claude/skills` inside, ignored or not: the engine looks for every folder named `.claude` and every link inside it (as `LC_ALL=C find <repo> \( -type d -name .claude -prune -print0 \) -o \( -type l -print0 \) -o \( -type d -name '*[[:cntrl:]]*' -prune -print0 \)`, no link followed, a folder the engine cannot search skipped: Claude cannot reach below it either; a name with a control character makes the look not whole, since the errors of `find` and the warnings of git are read by lines), and takes them as above; when git warns that it could not open a folder, the same look for a name with a control character runs over the workspace first, and finding one gives `fix_on_host`;
  - a workspace with no `.git` entry (a `FOLDER` project outside a repository): the same look for `.claude` folders and links from the workspace folder, within `TOOL_TIMEOUT` (not the walk bound: a folder with `node_modules` must not be refused at every start).
  The names `.claude` and `skills` are compared with no case (the disk of the Mac does). Each place is checked with the line rule, as the Claude places of rule 2; it is one of the places of the workspace for Claude (`read_project_config`, the digest, "Start anyway"). All the listings and looks of one check share one `TOOL_TIMEOUT`, and run with no lock of the chat held (the chat is locked again after them, and the check is taken back when a stop came meanwhile). More than `PROJECT_CONFIG_FILES_MAX` places with a `.claude/skills`, or a list or a look that cannot end (an error, the time limit): the notice of `fix_on_host` with "The config of <name> in this workspace cannot be read: the folders below it. Make it readable on the host, then press Retry." When a place is not plain and not allowed at a `commands_changed`, **the process is stopped at once**, also in the middle of a turn (`SIGKILL` to its group, the reason `stopped`; the turn ends `FAILED` with the cause `process_exit`), with the notice of rule 3. Nothing is matched by the names that Claude lists.
- **The main folder, how it is found.** From the store (the project's main folder, where the engine made the worktree) and, when it is another folder, also from the worktree's `.git` file read as Claude Code reads it (the text trimmed, the `gitdir:` path trimmed and resolved, `commondir`, and only when the git folder is `<common>/worktrees/<name>` with a `gitdir` file that points back; the main folder is the parent of `<common>` when `<common>` is named `.git`, else `<common>` itself unless it holds a `.git`, as Claude's `cr`): both are walked. "The workspace has none of that name" is decided as Claude does, following links (a dangling `.claude/skills` link is none). For a `FOLDER` project, the `.git` of the folder that rule 1's walk above finds.
- What is left (section 23 items 27 and 32): a nested place written during a Claude turn (by that Claude or by another chat) and used in the same turn, before the next moment of the check (a `commands_changed` comes only when the list of commands that the owner can type changes); a link to a folder whose target holds a `.claude/skills` only deeper than its first level; a repository inside a git-ignored folder (Claude's base moves to it after a `cd` there); the `.git` folder of the workspace.

## 6. Codex: records to events (card E51)

### 6.1 Turn and item IDs

The `turn` note opens a turn with the `turn_id` of the engine, as for Claude. `turn/completed` closes it, and so does an error answer to `turn/start`, and the note `exit`. A `turn/started` notification that comes while no turn is open (the agent began by itself) opens a turn with the ID `auto-<turn.id>`: one `turn_started` with an empty `prompt_id`, then `session_state` `RUNNING`.

The `item_id` of an item is the `id` of the item of Codex (`msg_…`, `rs_…`, `exec-…`). The prompt of the owner is `prompt-<prompt_id>`.

**Another thread, another turn.** A chat is one thread, but Codex can make threads of its own on the same process (sub-agents: the item types `collabAgentToolCall` and `subAgentActivity` of the schema), and `features.multi_agent=false` is not proven to stop that. So, before every row of 6.2:

1. A notification whose `params.threadId` (or `params.thread.id`) is there and is not the native session of the chat: `raw`, with the native type `other-thread/<method>`. It changes nothing: no turn ends, no item is made.
2. An approval request (9.2) of another thread is **still an approval**: it is shown and answered as every other, with an empty `item_id`, and its `description` starts with "From a sub-agent. ". An agent request that nobody answers would hold the process for ever.
3. `turn/completed` whose `turn.id` is not the native turn of the open turn: `raw` (`other-turn/turn/completed`). The same for `turn/started` in an open turn with another ID.

No recording holds a second thread (section 23).

### 6.2 The table

Stored unless the row says transient. A method marked (schema) is in no recording.

| Record | Events |
|---|---|
| A note | CONTRACTS-3.md 5.3, through `notes_events` (3.7) |
| sent: any request, any notification, any answer | None. The decoder keeps a sent request (4.4 rule 3) |
| answer to `initialize` | None |
| answer to `thread/start`, to `thread/resume` | `session_started`: `native_session_id` = `thread.id`, `agent_version` = `thread.cliVersion`, `model` = `model` of the answer, `permission_mode` = `approvalPolicy` when it is a text, else `granular`, `capabilities` = the names of 3.6 for `codex`. Then, with no open turn, `session_state` `IDLE` |
| error answer to `initialize`, `thread/start`, `thread/resume` | `notice` with the level `error` and `error.message` |
| answer to `turn/start` | None. The decoder keeps `turn.id` as the native turn |
| error answer to `turn/start` | The end of a turn (6.3) with the status `FAILED`, the category `agent` and `error.message` |
| answer or error answer to `turn/interrupt` | None |
| answer to another host request | None. An error answer: `notice` with the level `error` and `error.message` |
| `thread/started`, `thread/status/changed`, `turn/started` of the native turn, `turn/diff/updated` (it has no place: 4.2), `serverRequest/resolved` for a request that is not pending, `remoteControl/status/changed`, `thread/goal/cleared`, `deprecationNotice` | None. The state of a chat comes from the notes, the approvals and the end of a turn (CONTRACTS-3.md decision 18). The diff of the app comes from git (CONTRACTS-6.md section 4) |
| `mcpServer/startupStatus/updated` | For the server `bastion`: none, except the status `failed`: `notice` with the level `error`, "The tools of Bastion did not start in this chat.", with the action `retry`. For another server: none by the decoder. The session manager stops the process (5.8 rule 5), or, with an allowed project config (5.10), writes the notice of 5.8 |
| `item/started`, `item/completed` of a `userMessage` | None. The `turn` note carries the prompt |
| `item/started` of an `agentMessage` | Transient `item_started`: `assistant_text` with an empty text (the record has a place, the event has no `raw_ref`) |
| `item/agentMessage/delta` | Transient `item_delta`, channel `TEXT`, with `offset` as CONTRACTS-3.md 5.3 says |
| `item/completed` of an `agentMessage` | `item_completed`: `assistant_text` with `text` and the model of the session. `phase` is not kept |
| `item/started` of a `reasoning` | Transient `item_started`: `reasoning` |
| `item/reasoning/summaryTextDelta`, `item/reasoning/textDelta` (schema) | Transient `item_delta`, channel `REASONING` |
| `item/completed` of a `reasoning` | With `summary` and `content` both empty (all 16 of the recordings): none. Else `item_completed`: `reasoning`, the text is the entries of `summary` joined with an empty line, or those of `content` when `summary` is empty (schema) |
| `item/started` of a `commandExecution` | `item_completed`: `tool_call` with the status `RUNNING` (6.4) |
| `item/commandExecution/outputDelta` | Transient `item_delta`, channel `OUTPUT` (new in the schema), on the tool call |
| `item/completed` of a `commandExecution` | `item_completed`: the tool call with its last status and `output` = `aggregatedOutput` (6.4) |
| `item/started`, `item/completed` of a `fileChange` | As the two rows above, for a file change (6.4). No output |
| `item/started`, `item/completed` of an `mcpToolCall` | As the two rows above, for an MCP call (6.4; recordings `hub`, `hub-resume`) |
| `item/started`, `item/completed` of another item type | `raw`, native type `item/<type>` |
| `item/commandExecution/requestApproval`, `item/fileChange/requestApproval`, and `mcpServer/elicitation/request` with `_meta.codex_approval_kind` `mcp_tool_call` (agent requests) | `approval_requested` (9.2), then `item_updated` for its tool call with the status `AWAITING_APPROVAL` (none when the decoder does not know the call), then `session_state` `REQUIRES_ACTION` |
| `serverRequest/resolved` for a pending approval that no `approval` note answered | `approval_resolved` with `CANCELLED`, by `AGENT`. With no other approval pending in an open turn: `session_state` `RUNNING` |
| another agent request | `raw`, then `notice` (5.8) |
| `thread/tokenUsage/updated` | `usage_updated` with `context_used` = `tokenUsage.last.inputTokens` and the model of the session, no turn amounts. The decoder adds `last` to the sums of the open turn (12.1) |
| `account/rateLimits/updated` | `ratelimit_updated` with the source `event` (12.2) |
| `error` (schema) | `notice` with `error.message`: the level `warning` when `willRetry` is true, else `error`. The decoder keeps `error.codexErrorInfo` of the open turn for the limit rule (12.4). With `willRetry` true, then `api_retry` (CONTRACTS-3.md 5.11 rule 3, to-do 24) |
| `turn/completed` | The end of a turn (6.3) |
| any other | `raw` (4.4 rule 2) |

### 6.3 The end of a turn

In this order: every tool call of the turn with no result gets `item_completed` with the status `CANCELLED`; every pending approval gets `approval_resolved` with `CANCELLED`, by `AGENT`; `usage_updated` with the amounts of the turn (12.1); `turn_completed`; `session_state` `IDLE`.

`turn_completed`: `turn.status` `completed` is `COMPLETED`, `interrupted` is `INTERRUPTED`, `failed` is `FAILED` with the category `agent` and `turn.error.message`. `duration_ms` = `turn.durationMs`. `num_turns` is not set. `limit` by 12.4.

**A turn that ends by the note `exit`** (the process ended in the turn): the rows of CONTRACTS-3.md 5.3 for that note, and before its `turn_completed` one `usage_updated` with the sums of the usage frames that came (12.1). The tokens were used: the recording `commit-in-worktree-unanswered` has eight usage frames (183,013 tokens) and no `turn/completed`. Its row has the status `failed`.

**A command that the sandbox refused can have no item.** In the recording `profile-commit` the model made 11 requests, and the six commands that the profile refused have no `item/started` and no `item/completed`: only the agent's last text names them. The decoder has nothing to show for them (section 23).

**An interrupted message gets no `item/completed`** (recording `interrupt`). Its text was in deltas that are not journaled, so the chat does not keep it: at `turn_completed` a client drops every item that it knows only from transient events (CONTRACTS-3.md 5.5). This is what part 3 does for a block that Claude leaves. Section 23 names the way to keep it later.

### 6.4 Tool calls

| | `commandExecution` | `fileChange` | `mcpToolCall` |
|---|---|---|---|
| `name` | `shell` | `apply_patch` | `mcp__<server>__<tool>`, so that `tool_call.source` is `mcp:<server>` by the rule of part 3 |
| `tool_kind` | `EXECUTE` | `EDIT` | `MCP` |
| `title` | `commandActions[0].command`, else `command`, its first line | The last part of the path of the first change; with more than one change, ` and <n> more` after it | `tool` |
| `input_json` | `{"command":…,"cwd":…}` | `{"changes":[{"path","kind","diff"}…]}`: `kind` is the text `kind.type` of the frame (`add`, `delete`, `update`; the frame holds an object), and a change with `kind.move_path` set also has `"move_path"` | `arguments` |
| Last status | `completed` is `COMPLETED`, `failed` is `FAILED` (also with an exit code), `declined` is `DECLINED` | The same | `completed` is `COMPLETED`, `failed` is `FAILED` |
| `output` | `aggregatedOutput` | Empty | The text entries of `result.content`, joined with a line end; for `failed`, `error.message` |

A hub call of the recording `hub`: `server` `bastion`, `tool` `workspace_info`, `arguments` `{}`, and `result.content` with one text. All are cut as CONTRACTS-3.md 5.6 says. The `item_completed` with `RUNNING` holds the input; the later events of the call hold an empty `input_json`, and a client keeps the one that it has (CONTRACTS-3.md 5.10 rule 1). The decoder keeps the `changes` of a file change that runs until its last `item_completed`, for its approval (9.2).

## 7. ACP: the process and the conversation (card E60, lead)

### 7.1 The command line and the environment

```
<program> <the rest of command>            for the built-in entry: opencode acp
```

No argument is added. The folder and the environment are those of 5.1, with this in place of the `CODEX_` rule: every variable of the engine whose name starts with `OPENCODE_` is removed (the builders of this project run inside OpenCode), except `OPENCODE_CONFIG` and `OPENCODE_CONFIG_DIR`, which name the owner's own config and stay. For the flavor `opencode` the engine then sets one variable:

```
OPENCODE_CONFIG_CONTENT={"permission":{"bash":"ask","edit":"ask"},"agent":{"<name>":{"permission":{"bash":"ask","edit":"ask"}},…},"instructions":["<root>/state/chats/<chat_id>/instruction.md"],"mcp":{"<name>":{"enabled":false},…}}
```

- `permission`: OpenCode asks only where its config says `ask`, and its default allows every command and every edit. With these two lines the owner gets an approval card for a command and for an edit, as for the other agents. The variable adds to the owner's config files for this process: no file of his changes.
- `instructions`: the start instruction (section 15). The recording `hub-resume` holds this variable with both keys: the agent knew the instruction.
- **The permission of each agent of OpenCode.** OpenCode puts the rules of an agent after the top-level ones, and the last match wins (the second checker, `opencode debug agent build`, no model): an agent of the owner's config, or of an `opencode.json` of the project, with `"permission":{"bash":"allow"}` would give a chat with no card. So the variable also holds `"agent":{"<name>":{"permission":{"bash":"ask","edit":"ask"}},…}`, one entry for each key of the member `agent` of the `debug config` output (below) and for the four built-in agents `build`, `plan`, `general` and `explore`. With it the last rules of the agent are `ask` (checked the same way). The variable wins over a project `opencode.json` for `mcp.<name>.enabled` and for the top-level `permission` too. **One case is left: a wildcard key.** A merged object keeps the key order of the file that came first, so an agent with `{"bash":"allow","*":"allow"}` ends as `bash ask, …, * allow`, and `*` matches `bash` (the third checker). So, for each agent whose `permission` object in the `debug config` output has a key with `*` or `?`, **and for every agent (the four built-in ones too) when the top-level `permission` of that output has such a key, or its old form `tools` has one** (with a top-level `{"bash":"allow","*":"allow"}` the built-in `explore` ended as `allow` for bash: the fourth checker), the engine runs `<program> debug agent <name>` with the variable set (1 to 2 seconds, `AGENT_STATUS_WAIT`), and reads the rules that it prints: the last rule that matches `bash` and the last that matches `edit` must be `ask`. Else the start failed, with the notice "The agent <name> of your OpenCode config allows commands or edits with a rule that Bastion cannot override. Change its permission in the config of OpenCode." and the action `fix_on_host`. An agent of a project file can only be there when the owner allowed that file (5.10), and gets the same check.
- `mcp`: **one `{"enabled":false}` for each MCP server of the owner's own OpenCode config**, so that only the hub entry `bastion` (given in `mcpServers`, section 14) starts. The reason is the one of Codex (5.8): the tool of an MCP server ran with no `session/request_permission` (recording `hub-resume`), so his servers would run in a chat with no card. The first recordings turned one server off in exactly this way. **The names are read from the agent's config at each start of a process, after the check of 5.10 passed** (the command loads the project config and runs its plugins, so the engine never runs it in a workspace whose config it did not find plain or the owner did not allow): the engine runs `<program> debug config` in the folder of the workspace, with the environment of the chat and without `OPENCODE_CONFIG_CONTENT`, at most `AGENT_STATUS_WAIT`. It prints the resolved config as one JSON object (checked with no model: the keys of its member `mcp` are the names of the servers, and the keys of its member `agent` the names of the agents; it took 0.5 to 2.4 seconds, and in a project with plain config it started no program). The engine reads only those keys, and the keys of the `permission` object of each agent (below): nothing else of the output is kept or logged, because the object also holds his providers. A name of any form goes into the JSON as a key, so no name is a problem here. When the command fails, prints no JSON object, or does not end in time: the start failed, with the notice "Bastion could not read the MCP servers of <name>." and the action `retry`: a chat never starts with servers that could not be turned off. A plain ACP agent has no such setting: its own servers are its own.
- **A line in the chat says it**, once for each chat, with the first `process` note of a chat of the flavor `opencode`: a note `notice` with the level `info`, "Your own MCP servers of OpenCode are off in a Bastion chat. The tools of Bastion are on."

A plain ACP agent (no flavor) gets no settings of this kind: it asks for what it asks.

### 7.2 The handshake

After the note `process`:

1. `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false},"clientInfo":{"name":"bastion","title":"Bastion","version":"<build>"}}}`. The answer must have `protocolVersion` = `ACP_PROTOCOL_VERSION` (3.4). The engine never sends `authenticate`: the agent uses its own stored login (section 13).
2. For a chat with no native session: `session/new` with `cwd` and `mcpServers` (the entry of the hub, section 14). For a chat with one: 7.5.
3. When `Chat.model` is not empty and is not the current value of the config option of the category `model`: `session/set_config_option` with `sessionId`, `configId` (the `id` of that option) and `value`. Then the same for `Chat.effort` and the option of the category `thought_level`, read from the answer to the model change (the effort option depends on the model). **A value that the option does not list**: nothing is sent, and the start failed with the notice "<value> is not a model of this agent." (or "…not an effort of this model.") and the action `choose_model`: a prompt never runs on another model than the one that the chat shows. **Each `session/set_config_option` waits `AGENT_INIT_WAIT` for its answer.** No answer, or an error answer: the same failed start (in a handshake), or the rule of 11.3 (after it).

The timers are those of 5.2: each request of the handshake waits `AGENT_INIT_WAIT`, the whole handshake `AGENT_INIT_MAX` (OpenCode took 12 to 17 seconds for a resume, and 7 to 16 seconds for a step under load). An error answer whose message holds `auth`, `login` or `api key` (no case): the notice is "<name> is not logged in." with the action `login`; any other: the message of the agent, with the action `retry`. This word rule is a guess: no recording holds an agent that is not logged in (section 23). The answer to step 2 gives `session_started`. The process is ready after the last answer of step 3.

The engine keeps, in memory, the newest `configOptions` list of each chat that has a process (the answers to `session/new`, `session/resume`, `session/load` and `session/set_config_option` each hold the whole list). `list_models` reads it (11.2).

### 7.3 A prompt

```
{"jsonrpc":"2.0","id":<n>,"method":"session/prompt","params":{"sessionId":…,"prompt":[…]}}
```

A text block is `{"type":"text","text":…}`. A picture, when the chat has the capability `images`: `{"type":"image","mimeType":…,"data":<base64>}` followed by a text block with its relative path (no recording holds an image block, section 23). Without the capability, and for any other attachment: a text block with its relative path. For a plain ACP agent the first prompt of a new native session starts with the block of 15.3.

**The answer comes only when the turn ends.** So a `session/prompt` is the one host request with no wait: it is open for the whole turn. There is no native turn. An error answer with the words of 7.2 gets the action `login`.

Before a prompt, a model or an effort that changed since the last turn is set as in step 3 of 7.2, with the wait and the failure rule of 11.3.

### 7.4 Interrupt

`interrupt_chat` with a turn that runs: first, for each pending approval of the chat, the note `approval` with the outcome `cancelled` by `user`, and the answer `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"cancelled"}}}` (the outcome that ACP has for "the prompt was cancelled"); then the notification `{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":…}}`. The turn ends by the answer to the open `session/prompt`, with `stopReason` `cancelled`. With no answer in `AGENT_INTERRUPT_WAIT` from the command `interrupt_chat`: the process is stopped, as for every kind.

### 7.5 Resume

The next process of a chat with a native session sends, as step 2 of 7.2, the first of these that the answer to `initialize` allows:

1. `agentCapabilities.sessionCapabilities.resume` is there: `session/resume` with `sessionId`, `cwd` and `mcpServers`. It sends no history: the engine has it. A prompt after it works, and the session keeps its model (recording `hub-resume`, process 2).
2. `agentCapabilities.loadSession` is true: `session/load` with the same params. The agent then sends the history again as `session/update` notifications before its answer. They are journaled, and they give no event (8.1).
3. Neither: `session/new`, and a note `notice` with the level `warning`: "This agent cannot continue a session. It does not remember the turns above."

An error answer to 1 or 2: the start failed, with the notice and the button of 5.5. `update_chat` with `new_session` works as in 5.5.

### 7.6 The requests of the agent

- `session/request_permission`: an approval (section 9).
- `fs/read_text_file`, `fs/write_text_file`, `terminal/create`, `terminal/output`, `terminal/wait_for_exit`, `terminal/kill`, `terminal/release`, and any other request: the engine declared none of these capabilities, and answers at once with the error `-32601` and the message `not supported by this host`. **`fs/write_text_file` does come from OpenCode** (recording `permission-edit`), though the host said false: OpenCode had written the file itself, and its tool call completed with no answer of the host. So the engine never writes a file for an agent, and never says that it did. The decoder gives no event for `fs/write_text_file` and `fs/read_text_file` (they are expected), and `raw` with a `notice` for the others, as 5.8. What OpenCode does with the error answer is not recorded (section 23).

## 8. ACP: records to events (card E52)

### 8.1 The table

| Record | Events |
|---|---|
| A note | CONTRACTS-3.md 5.3, through `notes_events`. The note `exit`, and a `turn` note, first close the open parts (8.2) |
| sent: any request, notification or answer | None. The decoder keeps a sent request, and the `sessionId` of a sent `session/resume` or `session/load` |
| answer to `initialize` | None. The decoder keeps `agentInfo.version` and the capabilities of 3.6 |
| answer to `session/new`, `session/resume`, `session/load` | `session_started`: `native_session_id` = `sessionId` of the answer (`session/new`) or of the sent request; `agent_version`; `model` = the current value of the config option of the category `model`, else empty; `permission_mode` = the current value of the option of the category `mode`, else empty; `capabilities` = the names of 3.6 that hold now. Then, with no open turn, `session_state` `IDLE` |
| answer to `session/set_config_option` | None when the capabilities of 3.6 are the same as before. Else `session_started` again, with the new model and capabilities. The decoder keeps the current model |
| error answer to one of these five | `notice` with the level `error` and `error.message` |
| a `session/update` that comes while a sent `session/load` has no answer | None: it is the history, which the engine has |
| `session/update` `available_commands_update` | `session_started` again with `commands` = the `name` of each entry, at most `EVENT_LIST_MAX`. No description is kept. It closes no part (8.2) |
| `session/update` `agent_message_chunk`, `agent_thought_chunk` | Transient `item_started` for the first chunk of a part, then transient `item_delta` (channel `TEXT` or `REASONING`). The record has a place; the events have no `raw_ref` (8.2) |
| `session/update` `user_message_chunk` | None |
| `session/update` `tool_call` | `item_completed`: `tool_call` with the status `PENDING` (8.3) |
| `session/update` `tool_call_update` | 8.3 |
| `session/update` `usage_update` | `usage_updated` with `context_used` = `used` and the current model; with `used` 0: none (after a cancel the agent sends 0, which is "not reported", and the context of the chat did not become empty). The decoder keeps `cost.amount` and `size` in both cases (12.1) |
| `session/update` of another kind | `raw`, native type `session/update/<sessionUpdate>` |
| `session/request_permission` (agent request) | `approval_requested` (9.3), then `item_updated` for the tool call with `AWAITING_APPROVAL`, then `session_state` `REQUIRES_ACTION` |
| `fs/write_text_file`, `fs/read_text_file` (agent requests) | None |
| another agent request | `raw`, then `notice` (7.6) |
| answer to `session/prompt` | The end of a turn (8.4) |
| error answer to `session/prompt` | The end of a turn with the status `FAILED`, the category `agent` and `error.message` |
| any other | `raw` (4.4 rule 2) |

A notification or a request with a `sessionId` that is not the native session of the chat: `raw`. **A chunk, a `tool_call` or a `tool_call_update` that comes while no turn is open** (a late frame after the answer to a cancelled prompt): `raw`, with the native type `late/<sessionUpdate>`. It makes no item: an item outside a turn would have no end.

### 8.2 Message parts

ACP has no frame that holds a whole message: the text comes only in chunks, and a chunk can be one letter or a paragraph. So the chunks are journaled, and the decoder joins them.

1. A **part** is a run of chunks of one kind (`agent_message_chunk` or `agent_thought_chunk`) with one `messageId`, with no other record of the agent between them except `usage_update` and `available_commands_update`. Its `item_id` is `<messageId>/<n>`: `<n>` counts the parts of the turn from 0. (A thought and the text of one answer share a `messageId`: they are two parts.)
2. The decoder keeps the text of an open part (4.4 rule 6). A text above `ITEM_TEXT_EVENT_MAX_BYTES` keeps its start, and `text_cut` is true.
3. **A part closes** at the next record of the agent that is not one of its chunks, not a `usage_update` and not an `available_commands_update`, at a `turn` note, and at the note `exit`. Closing gives one stored `item_completed`, before the events of the record that closed it and with the place of that record as its `raw_ref`: `assistant_text` (with the current model) or `reasoning`, with the whole text. A part with an empty text gives none.
4. So a turn that the owner cancelled keeps the text that came (the answer to `session/prompt` closes the part), and a chat that is read again shows the same texts as the live one.
5. A chunk whose `content.type` is not `text` adds nothing to the text, and gives `raw` with the native type `session/update/chunk/<type>`.

### 8.3 Tool calls

| Record | Event |
|---|---|
| `tool_call` | `item_completed` with `item_id` = `toolCallId`, `name` = `title` of this frame (OpenCode puts the name of the tool there: `bash`, `write`), `tool_kind` from `kind`, `input_json` = `rawInput`, the status `PENDING`. A name that starts with `bastion_` is the hub tool `mcp__bastion__<the rest>`, with the kind `MCP` (recording `hub-resume`: the title `bastion_workspace_info`, the ACP kind `other`) |
| The first `tool_call_update` of the call with the status `in_progress` | `item_completed` with the status `RUNNING`, `title` = `title` of this frame, `input_json` = `rawInput` (now whole). It is the start of the call for the fold |
| A later `tool_call_update` with `in_progress` | None |
| `tool_call_update` with `completed` or `failed` | `item_completed` with the last status: `DECLINED` when the approval of the call was rejected, else `COMPLETED` or `FAILED`. `output`: the `text` of each entry of `content` of the type `content`, joined with a line end |
| `tool_call_update` for a call that the decoder does not know | The item with the `toolCallId`, an empty name and the kind `OTHER` |

`tool_kind` from the ACP `kind`: `read` is `READ`; `edit`, `delete`, `move` are `EDIT`; `search` is `SEARCH`; `execute` is `EXECUTE`; `fetch` is `FETCH`; every other is `OTHER`. The recordings hold `execute`, `edit` and `other`.

### 8.4 The end of a turn

In this order: the open parts close (8.2); every tool call with no last status gets `item_completed` with `CANCELLED`; every pending approval gets `approval_resolved` with `CANCELLED`, by `AGENT`; `usage_updated` with the amounts of the turn (12.1); `turn_completed`; `session_state` `IDLE`.

`turn_completed`: `stopReason` `end_turn` is `COMPLETED`; `cancelled` is `INTERRUPTED`; `max_turn_requests` is `MAX_TURNS` (the program names this reason; no recording holds it); any other (`max_tokens`, `refusal`) is `FAILED` with the category `agent` and the reason as the message. `duration_ms` is the time of this record minus the time of the `turn` note (the agent reports none). `limit` is always false (12.4).

**After a rejected approval OpenCode ends the turn at once, with no text** (recording `permission-deny`): the tool call is `DECLINED`, and the turn is `COMPLETED`. Claude and Codex let the model go on. The decoder does nothing for this, and the app says it on the card (18.3).

## 9. Approvals (card E61, lead)

### 9.1 The rules for every kind

1. A pending approval lives in the state of the decoder and in the session manager (CONTRACTS-3.md section 8). The engine never allows and never denies one by itself; the one answer that it gives with no click is `cancelled`, at an interrupt of the owner (7.4). No time limit: an agent waits as long as the owner (158 seconds with no answer in a recording, and Codex still waited).
2. `answer_approval` for a pending request writes the note `approval` first, then the answer to the agent. An answer for a request that is not pending answers `done` and changes nothing (CONTRACTS-3.md section 8 rule 4).
3. **Expiry.** When the process ends, every pending approval is `EXPIRED` by `PROCESS_END` (the note `exit`). After a restart of the engine they are all expired. When the turn ends with a request still open, or the agent takes it back, it is `CANCELLED` by `AGENT`.
4. **No input edit.** The answer of Codex is one decision, and the answer of ACP is one option ID: neither can change the input of the tool. `message` of `answer_approval` is read only for a chat with the capability `deny_message`, and ignored for the others.
5. `ApprovalRequested.options` lists the kinds of answer, as in part 3. `ApprovalRequested.choices` is new: when it is not empty, the app shows one button for each choice, in its order, and answers with `choice_id` (9.3). The words of the notes get `deny_and_stop`, and the note `approval` gets the key `choice` (the option ID, or empty).

### 9.2 Codex

`approval_requested`: `request_id` by 4.4 rule 4; `options` = `ALLOW_ONCE`, `DENY`, `DENY_AND_STOP`; no `choices`.

| | Command | File change | MCP tool |
|---|---|---|---|
| The request | `item/commandExecution/requestApproval` | `item/fileChange/requestApproval` | `mcpServer/elicitation/request` with `_meta.codex_approval_kind` `mcp_tool_call` |
| `item_id` | `itemId` | `itemId` | The request has none: the newest `mcpToolCall` of the open turn that runs and whose `server` is `serverName`; with none, empty |
| `tool_name` | `shell` | `apply_patch` | `mcp__<serverName>__<tool of that call>`; with no call, `mcp__<serverName>__` |
| `title` | As the tool call (6.4) | As the tool call | `tool` of that call |
| `description` | `reason`, or empty. It is set when the agent asks to leave the sandbox ("May I access the linked Git worktree metadata to stage and commit note.txt?") | `reason`, or empty | `message` ("Allow the bastion MCP server to run tool \"workspace_info\"?") |
| `input_json` | `{"command":…,"cwd":…}` of the request | `{"changes":[…]}` of the `fileChange` item with the same `itemId`: the request holds no patch | `_meta.tool_params`, else `{}` |

An approval whose `itemId` names a call that the decoder does not know (its `item/started` did not come) is still shown: `title` is the `tool_name`, `input_json` is the one of the request for a command and `{}` for a file change, and no `item_updated` follows.

The answer, for a command and a file change `{"id":<id>,"result":{"decision":<d>}}`, for an MCP tool `{"id":<id>,"result":{"action":<a>,"content":{}}}` (for `accept`; no `content` for the two others):

| Decision of the owner | `<d>` | `<a>` | Outcome | What Codex does |
|---|---|---|---|---|
| `ALLOW_ONCE` | `accept` | `accept` | `ALLOW_ONCE` | Runs it (recordings `command-approval`, `file-change`, `hub`) |
| `DENY` | `decline` | `decline` | `DENY` | The item completes with `declined`, and the turn goes on (`deny`; for an MCP tool: schema) |
| `DENY_AND_STOP` | `cancel` | `cancel` | `DENY_AND_STOP` | The turn is interrupted too (schema; no recording) |

`availableDecisions` of the request is not read: `decline` was not in that list, and the agent accepted it (surprise 3). `acceptForSession`, `acceptWithExecpolicyAmendment`, `applyNetworkPolicyAmendment` and the `persist` values of an MCP question (`session`, `always`) are not offered: no recording holds one, and they write rules that outlive the chat (section 24, decision 12). Another decision: `INVALID_ARGUMENT`.

### 9.3 ACP

`approval_requested`: `request_id` by 4.4 rule 4; `item_id` = `toolCall.toolCallId`; `tool_name` = the name of the tool call (8.3); `title` = `toolCall.title`; `description` empty; `input_json` = `toolCall.rawInput` (for an edit of OpenCode it holds the path and the diff).

`choices`: one for each entry of `options` of the request, in its order, at most `APPROVAL_CHOICES_MAX`: `id` = `optionId`, `label` = `name`, `kind` from the ACP `kind`: `allow_once` is `ALLOW_ONCE`, `allow_always` is `ALLOW_SESSION`, `reject_once` and `reject_always` are `DENY`. An entry with another kind is left out. `options` = the kinds of the choices, each once. **A request with no usable choice** (no entry, or only kinds that the engine does not know: a second ACP agent can have its own) has no `choices`, and `options` is `DENY` alone: the card shows one button, "Deny". Its answer is `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"cancelled"}}}`, the one outcome of ACP that needs no option ID, and the outcome of the note is `DENY`. No card is ever without a button.

`answer_approval` with `choice_id`: the ID must be one of the choices of the pending request (`INVALID_ARGUMENT` else). The answer is `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"selected","optionId":<choice_id>}}}`, and the outcome of the note is the kind of the choice. With no `choice_id`, the engine takes the first choice whose kind is the `decision`; with none of that kind: `INVALID_ARGUMENT` (except the `DENY` of a request with no usable choice, above). So a client that knows only the three decisions of part 3 still works.

The option `always` of OpenCode is offered because the agent sends it. No recording holds its answer (section 23).

## 10. A turn, for each kind

| | `claude` (part 3) | `codex` | `acp` |
|---|---|---|---|
| The engine writes, after the note `turn` | A `user` line | `turn/start` (5.3) | `session/prompt` (7.3) |
| `DELIVERED` | The note `turn` | The same | The same |
| A prompt while a turn runs | Waits in the queue of the engine; a steered one is a `user` line into the turn (CONTRACTS-3.md 18.5) | Waits; a steered one is `turn/steer` | Waits: no steering |
| The turn ends by | `result` | `turn/completed`, or an error answer to `turn/start` | The answer to `session/prompt` |
| `COMPLETED` | `success` | `completed` | `end_turn` |
| `INTERRUPTED` | `error_during_execution` after an interrupt | `interrupted` | `cancelled` |
| `MAX_TURNS` | `error_max_turns` | Never | `max_turn_requests` |
| `FAILED`, category `agent` | Any other | `failed`; an error answer to `turn/start` | Any other reason; an error answer |
| `FAILED`, category `process_exit` | The note `exit` in a turn | The same | The same |
| Interrupt | A `control_request` | `turn/interrupt` with the native turn (5.4) | The pending approvals answered `cancelled`, then `session/cancel` (7.4) |
| No end in `AGENT_INTERRUPT_WAIT` from `interrupt_chat` | The process is stopped | The same | The same |
| The tokens of an interrupted request | Not reported | Not reported | All zero: taken as not reported (12.1) |
| After a deny | The model goes on | The model goes on | The turn ends |
| When the queue goes on | CONTRACTS-3.md 7.4 and CONTRACTS-6.md 9.2 | The same four moments | The same |

The session states are those of CONTRACTS-3.md 6.1 for every kind. One addition: the answer to the last step of a handshake gives `IDLE` when no turn is open (6.2, 8.1), because a process of part 5 can start with no prompt (`list_models`, 11.2).

## 11. The model and the effort

`list_models { chat_id }` gives `models { models, efforts, cut }`: each model with `id`, `name`, `is_default` and `note`; `efforts` are the efforts of the model that the chat has now (of the default model when `Chat.model` is empty). At most `MODEL_LIST_MAX` models and `MODEL_LIST_BYTES`, `cut` when more. A chat of kind `claude` (changed 25 Nov 2026): the host's own list, one row of the agent table of the engine, in this order: `""` "Default" (note "The model of your Claude settings", `is_default`), `fable` "Fable 5.2" ("For the hardest work"), `opus` "Opus 5.5" ("Deep work"), `sonnet` "Sonnet 5.5" ("Everyday work"), `haiku` "Haiku 5.5" ("Fast and light"); `efforts` `low`, `medium`, `high`, `xhigh`, `max` when the chat has `effort`, else none. Every Claude chat has `model_list`: one stored before without it gets it when the engine loads it. `list_models { agent_id }` with an empty `chat_id` gives the list of a new chat of that entry: Claude's as above (with the efforts), Codex's as 11.1 gives it for the account `a` and no model, and for an ACP entry `FAILED_PRECONDITION` "An ACP agent lists its models only inside a chat.". Both empty: `INVALID_ARGUMENT`; an entry that is not there: `NOT_FOUND`.

### 11.1 Codex

From `model/list` with `{"includeHidden":false}` in a side process (5.9) of the account of the chat. An answer with a `nextCursor` that is not null: the engine asks again with `{"includeHidden":false,"cursor":<nextCursor>}` in the same side process, until the cursor is null, `MODEL_LIST_MAX` models came, or `PROBE_WAIT` is over (then `cut` is true). The recording has one page of six models. A model: `id` = `model`, `name` = `displayName`, `is_default` = `isDefault`. `efforts`: `supportedReasoningEfforts[].reasoningEffort` of the model of the chat. The engine keeps a list for `MODEL_LIST_FRESH` for each agent and account. A side process that fails: `FAILED_PRECONDITION` with a fixed text, and the cause in the log. A chat whose entry has a model provider: the models of the entry (17.1), with no side process and no efforts. An empty list (the agent gave no model): `FAILED_PRECONDITION` with "<name> lists no model for this account."

### 11.2 ACP

From the newest `configOptions` of the chat (7.2): the models are the `options` of the option of the category `model` (`id` = `value`, `name` = `name`, `is_default` false), `efforts` the values of the option of the category `thought_level`, or none. **A chat with no process**: `list_models` starts one, with **steps 1 and 2 of the handshake of 7.2 only** (the answer to `session/new` or `session/resume` holds the `configOptions`), and answers after step 2. Step 3 (the model and the effort of the chat) is not sent for this start: it is sent before the first prompt, as 7.3 says. So a chat whose model the agent does not list still gets its list, and the button "Choose a model" (18.6) is never a dead end. The same holds for a start that failed at step 3: the list of step 2 is kept, and `list_models` answers from it. The process then stops by the idle stop like every other. For a chat with no native session this makes the session (an entry in the owner's OpenCode session list, with no prompt). It waits at most `AGENT_INIT_MAX`. A start that failed, or that wait over: `FAILED_PRECONDITION` with the text of the notice.

### 11.3 A change

`update_chat` with `model` or `effort` changes the row at once and is sent as `chat_upserted`. It reaches the agent at a turn boundary: for `codex` in the next `turn/start`; for `acp`, with a process that is idle, `session/set_config_option` now (and the effort option is read again from its answer: an effort that the new model does not have is set back to empty in the row), and with a turn that runs, before the next prompt. **When that request gets no answer in `AGENT_INIT_WAIT`, or an error answer:** the row goes back to the value that the agent has now (the current value of the newest `configOptions`), which is sent as `chat_upserted`; the engine writes a note `notice` with the level `error` ("<name> did not take the model <value>.") and the action `choose_model`; a prompt that waited for the change stays `ACCEPTED`. So the chat never shows a model that the agent does not have. The app asks `list_models` again when the picker opens and after each `chat_upserted` that changed the model: the efforts depend on the model.

The option `mode` of OpenCode (`build`, `plan`) and every other config option are not shown in part 5.

## 12. Usage and limits

### 12.1 The usage of a turn

The rules 1 to 7 of ARCHITECTURE.md section 21 hold. **The table of that section is corrected here** (the two right columns were written before the recordings):

| Standard | Claude Code | Codex (`codex app-server`) | An ACP agent |
|---|---|---|---|
| Source frames | `assistant.message.usage`, `result.modelUsage` | `thread/tokenUsage/updated` after each model request: `tokenUsage.last`. **Not `turn/completed`, which holds no usage** | The `usage` of the answer to `session/prompt`, and `usage_update` |
| `inputNew` | `input_tokens` | `inputTokens` − `cachedInputTokens` − `cacheWriteInputTokens` | `inputTokens` |
| `cacheRead` | `cache_read_input_tokens` | `cachedInputTokens` | `cachedReadTokens` (rule below for a missing key) |
| `cacheWrite` | `cache_creation_input_tokens` | `cacheWriteInputTokens` (a field of 0.153.4, always 0 in the recordings) | `cachedWriteTokens` (in no recording; rule below) |
| `output` | `output_tokens` | `outputTokens` − `reasoningOutputTokens` | `outputTokens` |
| `reasoning` | Not reported: inside `output` | `reasoningOutputTokens` | `thoughtTokens` (in no recording; rule below) |
| `costReportedUsd` | `costUSD` of `modelUsage` | Not reported | `usage_update.cost.amount`, by the rule below |
| The total of the agent | `modelUsage` | `totalTokens` = `inputTokens` + `outputTokens` | `totalTokens` = `inputTokens` + `outputTokens` + `cachedReadTokens` + `cachedWriteTokens` + `thoughtTokens` |
| Limit windows | `rate_limit_event`, the `/usage` probe | `account/rateLimits/updated`, `account/rateLimits/read` | None |

**Codex.** The `usage_updated` of the end of a turn has one `ModelUsage`: the model of the turn (the `model` of its `turn/start`, else the model of the session), and each bucket is the sum, over the `thread/tokenUsage/updated` frames of the turn, of the formula of the table on `tokenUsage.last`. `context_window` = `modelContextWindow` of the last one. `tokenUsage.total` is not read: it starts again from 0 in each process. A turn with no such frame (an interrupt before the first request ended) has no entry, and so no row. A turn that ends by the note `exit` gets the sums so far (6.3). Item 18 of ARCHITECTURE.md section 17 is closed for Codex: `cachedInputTokens` is inside `inputTokens`, and `reasoningOutputTokens` inside `outputTokens`, in every frame of the recordings. That `cacheWriteInputTokens` is inside `inputTokens` too is an assumption (it was always 0).

**ACP.** One `ModelUsage`: the current model, and the buckets of the table from the `usage` of the answer. **A missing key:** OpenCode leaves `cachedReadTokens`, `cachedWriteTokens` and `thoughtTokens` out when they are 0 (the recordings show it for `cachedReadTokens`; the installed program, read with `strings`, builds the three keys that way and adds all five to `totalTokens`). So the rule, for every ACP agent: when `totalTokens` equals the sum of the keys that are there, each missing key of the three is 0 (the total has no room for it); else a missing key is not set (rule 2). **A turn with at least one tool call has its five token buckets not set** ("not reported", rule 2): the `ModelUsage` holds the model, `context_window` and the cost only. The recordings show why: `permission-allow` made two model requests on a context of about 16,900 tokens and its answer says `inputTokens` 222 and `cachedReadTokens` 16,768, total 16,993; `permission-edit` says 17,003; the hub turn of `hub-resume` says 17,168. Each is the last request alone, where a sum would be above 33,000. A row with those numbers would break rule 1 ("their sum is the total of the turn") with no mark. A turn with no tool call made one request, and its numbers are the turn. This holds for every ACP agent until the suite case `usage` proves a sum for one (section 23). **A turn with the stop reason `cancelled` has no entry**: its usage is all zeros, which means "not reported" (recording `cancel`), and a row of zeros would be a false fact. `context_window` = `size` of the last `usage_update`. `cost_reported_usd`: `cost.amount` of the last `usage_update` of the turn minus the one of the last `usage_update` before the turn, in the same native session (the decoder keeps it across processes; the first one counts from 0; a difference below zero is taken as the value of the frame); only when `cost.currency` is `USD`, else not set. The cost was 0 in every recording, so this rule is a guess (section 23).

The fold (CONTRACTS-3.md section 9, card E35) reads events and knows no kind. Its `FoldContext` gets one more field, `kind`: **`usage_turn.agent` holds the ID of the agent entry, and `limit_sample.agent` holds the kind** (`claude`, `codex`), because a limit belongs to an account of a vendor, and two entries of one kind share their accounts (12.3).

### 12.2 Limit samples from the stream (Codex)

`ratelimit_updated` with the source `event`, for each `account/rateLimits/updated`: one window for each of `rateLimits.primary` and `rateLimits.secondary` that is not null. `id` = `<limitId>:<slot>:<windowDurationMins>`, for example `codex:primary:300` and `codex:secondary:10080` (`limitId` null: `codex`; no duration: the last part is left out). The wire does not name the kind of a window, only its length: so the length is a part of the name. `used_percent` = `usedPercent`. `resets_at_ms` = `resetsAt` times 1,000, or 0. `status`: `limited` for a window whose `usedPercent` is 100 or more; when `rateLimitReachedType` is not null or `spendControlReached` is true and no window is at 100, both windows are `limited` (these two fields are of the whole snapshot, and do not say which window); else `allowed`. `individualLimit` and the credits are not windows and are not kept. The frame comes after each model request, and each one is a sample (ARCHITECTURE.md section 21, "Passive").

The standard window (CONTRACTS-6.md 10.2) gets two rows: `codex:<slot>:300` is `session`, `codex:<slot>:10080` is `weekly_all`. Any other name stays native.

### 12.3 The limit probe (Codex)

The rules of CONTRACTS-3.md 17.3 and 17.4 hold, with these words changed: the probe of an account of kind `codex` is a side process (5.9) that sends `{"id":2,"method":"account/rateLimits/read"}`. It makes no model request and adds nothing to a thread. For each entry of `rateLimitsByLimitId` of the answer (or `rateLimits` alone when that key is missing), the two windows as in 12.2: `parse_rate_limits(answer) -> Vec<ProbeWindow>` (card E54). Each window is one row of `limit_sample` with the source `probe`.

- The triggers, the back-off and "one probe at a time for an account, at most one in `PROBE_MIN_INTERVAL`" are unchanged.
- **Every lookup of a limit is by the kind and the account together.** Account `a` of Claude and account `a` of Codex are two accounts with two vendors. This holds for the key of the probe rule, for the rows (`limit_sample.agent` is the kind, 12.1), for the choice of the next account in CONTRACTS-6.md 9.2 ("its newest sample" is the newest sample of that kind and account: without this a full Claude `a` would disqualify Codex `a`, since both have a `session` window), and for the usage sheet: `limit_history` filters by `account` as before, each `LimitSample` holds `agent`, and the app draws one line for each kind, account and window.
- Never on the process of a chat: one code path with the Claude probe, the same rows, and a journal holds only what belongs to its chat.
- No probe, and no sample at all, for a chat whose entry has a model provider, and for every chat of kind `acp`: no windows exist (ARCHITECTURE.md section 21).
- `account/usage/read` (the tokens of each day of the account) is not asked: the ledger of the engine is the record.

### 12.4 The limit rule (CONTRACTS-6.md 9.2)

`TurnCompleted.limit` for `codex` is true when the turn ended `FAILED` **and** either `turn.error.codexErrorInfo`, or the `codexErrorInfo` of an `error` notification of this turn with `willRetry` false, is `usageLimitExceeded`, or the error message holds `usage limit` (no case). Never for `contextWindowExceeded`, `rateLimitExceeded` and `sessionBudgetExceeded` (a full context, too many requests in a short time, and a budget of one session are no usage limit of the account: another account would not help the first, and the owner decides for the two others). No recording holds a limit: the names are those of the schema, and the text is in the program ("You've hit your usage limit"). The journal keeps the frames, so a fix reads every chat again.

With `limit` true, CONTRACTS-6.md 9.2 runs as written, with "the accounts of the organization for `claude`" read as "for the kind of the chat" (13.1), and the change of account of 13.2. For `acp`, and for an entry with a model provider, `limit` is never true and no account changes.

### 12.5 Test 15

For each recorded turn of each agent, the sum of the standard buckets of its row equals the agent's own total. `tests/chat/test15.sh` plays the recordings through the engine with the replay agents (for Codex with `--hub-ready` and `--only-hub`, 19.2, so that no process is stopped for a server of the owner) and reads `usage_turn`; the same numbers are unit tests of the two decoders.

- Codex: the sum of the five buckets = the sum of `tokenUsage.last.totalTokens` of the frames of the turn. For example `deny`: `input_new` 18,084, `cache_read` 17,536, `cache_write` 0, `output` 97, `reasoning` 77, sum 35,794. The turns, with their sums: `text` 20,430, `command-approval` 39,642, `deny` 35,794, `file-change` 39,643, the second turn of `interrupt` 20,526 (the first has no frame and no row), both turns of `resume` 20,435 and 20,463, `commit-in-worktree` 104,612, and `commit-in-worktree-unanswered`, which ends by the note `exit`: 183,013, with the status `failed` (6.3). The second set, as `input_new` / `cache_read` / `cache_write` / `output` / `reasoning`: `profile-commit` 245,179 (24,733 / 219,264 / 0 / 999 / 183); `hub` 49,912 (17,142 / 32,640 / 0 / 107 / 23); `hub-resume` 215,992 (30,918 / 184,320 / 0 / 313 / 441) and 29,864 (288 / 29,568 / 0 / 8 / 0).
- ACP: the sum of the five buckets = `totalTokens` of the answer. For example `text`: `input_new` 15,112, `cache_read` 1,792, `cache_write` 0, `output` 4, `reasoning` 0, sum 16,908. **Only the turns with no tool call are checked**: `text` 16,908, the second turn of `cancel`, both turns of `load`, and the second turn of `hub-resume` (17,231). The cancelled turn has no row. The turns with a tool call (`permission-allow`, `permission-deny`, `permission-edit`, the first turn of `hub-resume`) are checked for the opposite: a row with the five token columns NULL, and its context size and cost.

## 13. Accounts

### 13.1 The account of a chat

`AgentAccount.agent` names a **kind**: `claude`, `codex` or `acp` (the comment of the schema since part 2). The accounts of a chat are those of its organization whose `agent` is the kind of its agent, in their order. `create_chat` and `update_chat` take an account by the rule of CONTRACTS-3.md 3.2 and CONTRACTS-6.md 9.1, for that kind.

| Kind | What an account is | The config folder |
|---|---|---|
| `claude` | CONTRACTS-3.md 3.2 | Alias `a`: `CLAUDE_CONFIG_DIR` not set. `<x>`: `<home>/.claude-<x>` |
| `codex` | One `CODEX_HOME` folder, with its own login (`codex login`), config and session files | Alias `a`: `CODEX_HOME` not set (the default, `<home>/.codex`). `<x>`: `<home>/.codex-<x>`, in `CODEX_HOME` |
| `codex` with a model provider | `Chat.account` is `provider:<provider>` (rule 6 of ARCHITECTURE.md section 21: an alias or the name of a key; the engine knows no key, so it names the provider). `create_chat` sets it; `account` in the command must be empty | As alias `a` |
| `acp` | Always `a`: the agent's own stored login of the host user (for OpenCode: its providers, `opencode auth login`). The provider is a part of the model name (`openrouter/…`), so the ledger shows it. Another account: `NOT_FOUND`. Accounts of the kind `acp` in an organization are not used in part 5 | None |

An account of Codex that is not logged in: `check_agent` says `LOGGED_OUT` (the app asks it when the picker opens, 18.1), and a start that fails gets the action `login` by the check of 5.2.

### 13.2 A change of account (Codex)

By hand (CONTRACTS-6.md 9.1) and at a limit (12.4). The three steps of 9.1, with step 2 for Codex:

1. The engine checks that `native_session_id` is a UUID (36 characters of hex digits and `-`, in the form 8-4-4-4-12). Else there is no copy, and the change ends with the notice of a resume that failed (5.5).
2. It finds the session file of the thread, `<CODEX_HOME of from>/sessions/<yyyy>/<mm>/<dd>/rollout-<time>-<native_session_id>.jsonl`, by reading the folders under `sessions/` (three levels, names of digits only) and comparing the end of each file name with `-<native_session_id>.jsonl` as text. The ID is never put into a pattern or a shell line.
3. It copies the file to the same relative path under the folder of `to`, as a new file and a rename.

Step 3 of 9.1: the process starts under the folder of `to` with `thread/resume`. A resume that the agent then refuses: the notice and the button of 5.5. No recording holds a resume under another account (section 23).

## 14. The tool hub

The hub is the one of CONTRACTS-3.md section 16: `bastion mcp --chat <chat_id>`, a stdio MCP server that carries lines to the engine. **Each kind gets one entry, named `bastion`, in the agent's own format, on the command line or on the wire, never in a config file of the owner.**

| Kind | The entry | How the agent names the tool |
|---|---|---|
| `claude` | `--mcp-config` and `--allowedTools` (CONTRACTS-3.md 16.3) | `mcp__bastion__workspace_info` |
| `codex` | The two `-c mcp_servers.bastion…` flags of 5.1 (recordings `hub-resume`, `hub`). The engine waits for the server to be ready before the first turn (5.2 step 4) | An `mcpToolCall` item with `server` `bastion`: the decoder names it `mcp__bastion__workspace_info` (6.4) |
| `acp` | `mcpServers` of `session/new`, `session/resume` and `session/load`: `[{"name":"bastion","command":"<tool>","args":["--root","<root>","mcp","--chat","<chat_id>"],"env":[]}]` (the stdio form of ACP, for every ACP agent; recording `hub-resume`) | OpenCode: `bastion_workspace_info`; the decoder names it `mcp__bastion__workspace_info` (8.3) |

So `tool_call.source` is `mcp:bastion` for every kind (CONTRACTS-3.md decision 14), and the usage dashboard needs no rule for an agent.

**The owner's own MCP servers.**

| Kind | In a Bastion chat | Why |
|---|---|---|
| `claude` | On, as in part 3: no `--strict-mcp-config` | Each MCP call of Claude goes through the permission prompt (`--permission-prompt-tool stdio`), so it is an approval card unless the owner's own settings allow it |
| `codex` | **Off** (5.8), with one line in the chat that says so. His servers reach these chats through the hub (CONTRACTS-4.md) | A tool of his server ran with no approval and no question, outside the sandbox (recording `hub-resume`). Part 4 brings his servers through the hub |
| `acp` with the flavor `opencode` | **Off** (7.1), with the same line in the chat. His servers reach these chats through the hub (CONTRACTS-4.md) | The same fact: the hub tool ran with no `session/request_permission` (recording `hub-resume` of OpenCode), so a tool of his own servers would run with no card, and OpenCode has no sandbox. Part 4 brings his servers through the hub |
| `acp`, a plain agent | Its own | The engine knows no setting of that agent |

**The hub tool and a question.**

- Claude: `--allowedTools` allows the read-only tool, so no question (part 3).
- Codex: it asks before an MCP tool that has no `readOnlyHint`, through the request of 5.8, and the owner gets an approval card (recording `hub`: the tool ran after `accept`). A tool with `readOnlyHint: true` ran with no question (the owner's `node_repl`). So the hub marks its read-only tools: **`tools/list` of the hub gives `workspace_info` the member `"annotations":{"readOnlyHint":true}`** (a change of CONTRACTS-3.md 16.2, section 22). That the hub tool then runs with no card is the case `hub` of the suite, not a recording yet (section 23). The card is the proven way, and stays for every hub tool that changes something.
- OpenCode: no question for an MCP tool (above).

The hub proof of ARCHITECTURE.md section 19 ("the agent lists the hub tools and calls one of them") is recorded for both agents with a stand-in for `bastion mcp` (`tests/codex-stream/hub_stand_in.py`), and is the case `hub` of each contract suite with the real hub (section 19).

## 15. The start instruction

The text is the one of CONTRACTS-3.md section 13, from `start_instruction(project, workspace)`, the same for every kind. Item 22 of ARCHITECTURE.md section 17 is closed for Codex and for OpenCode: each way below is in a recording, where the agent said a code word that only the instruction held. The way for a plain ACP agent is in no recording.

1. **Codex:** the field `developerInstructions` of `thread/start` and of `thread/resume` (recordings `profile-commit`, `hub-resume`). It adds to the instructions of Codex and of the owner (`baseInstructions` would replace them, and is not sent).
2. **OpenCode (flavor `opencode`):** the engine writes the text to `<root>/state/chats/<chat_id>/instruction.md` (mode 0600) before each start of a process, and names that file in `instructions` of `OPENCODE_CONFIG_CONTENT` (7.1). This is OpenCode's own way: a list of files that it reads as instructions (recording `hub-resume`). The installed program joins the `instructions` lists of two config layers (each entry once), so the owner's own list stays. The file is in the folder of the journal, never in the workspace.
3. **A plain ACP agent:** the protocol has no field for it. The first `session/prompt` of each new native session starts with one more text block, before the blocks of the owner: `<bastion>\n<the text>\n</bastion>`. The `turn` note and the events hold only the blocks of the owner; the sent record holds what was sent.

## 16. Checkpoints

Checkpoints are made by the engine, not by the agent, so they work the same for every kind: steps 2 and 5 of CONTRACTS-3.md 6.4 run for every turn, with the same refs, rows, notes and limits, and "Restore to here" is `restore_checkpoint` as in part 3. What part 5 adds:

1. `restore_checkpoint` is refused while a turn of a chat of that workspace runs, for every kind (CONTRACTS-3.md 10.7). An agent process that is idle keeps running: Codex and OpenCode read the files again at their next turn.
2. A restore cuts no chat back, for any kind: `thread/rollback`, `thread/revert` and `session/fork` are in no recording (item 21 of ARCHITECTURE.md section 17 stays open). The agent still remembers the turns after the checkpoint, and the line "restored" in the chat says what happened to the files.
3. The git commands of a checkpoint run in the engine, outside the sandbox of Codex. The temporary index and the two lists (`bastion-index-*`, `bastion-list-*`, `bastion-keep-*`) are in **`<gitdir>/info`**, which 5.7 keeps read-only for the agent: git reads each of them after the engine wrote it, and in `<gitdir>` itself a process of the agent swapped the list of pathspecs in between, so `git add -u` walked into a gitlink and ran its program (lead decision, review of 14 Nov). Rule 6 of CONTRACTS-3.md section 10 removes what a crash left, in both folders.
4. Codex has its own snapshots of a turn (`turn/diff/updated`, its `ghost_snapshot` setting). The engine does not use them.
5. **The engine trusts its own record of a checkpoint, never a ref.** An agent in the sandbox of 5.7 can write `refs` and `packed-refs` of the project, and an agent with no sandbox (Claude, OpenCode) can write everything. So, for every kind:
   - The commit of checkpoint `n` is `checkpoint.commit_id` of the store row. `restore_checkpoint`, `diff_checkpoints`, the archive and the restore of a workspace (CONTRACTS-6.md section 7) and the parent of the next checkpoint (CONTRACTS-3.md 10.3) take the commit from the row. **No code resolves `refs/bastion/cp/…` to learn a commit.** The ref has one job: it keeps the objects from `git gc`.
   - **Every git command of the engine runs with `GIT_NO_REPLACE_OBJECTS=1`**, set in the one place where the engine builds the environment of a git process. Without it, a `refs/replace/<checkpoint commit>` that an agent wrote makes every git command read the agent's commit under the engine's ID (the second checker: exit 0 in the sandbox, and the host then read another tree).
   - Before a commit of a row is used, the engine checks that the object exists, is a commit, and has a message whose first line is `bastion checkpoint <n> <kind>`. Else the command answers `FAILED_PRECONDITION` with "Checkpoint <n> is gone from the repository. Choose another checkpoint.", and no file changes (the app shows the list of checkpoints under it, 18.6).
   - **What this proves, and what it does not.** The ID of a commit is the hash of its bytes, and with replace objects off git gives the bytes of that name. But an agent that can write `objects` can put other bytes into the file of an object (a tree or a blob of the checkpoint), or delete it. Git checks the hash when it reads a loose object: `git read-tree --reset -u <commit>^{tree}`, the command of a restore, ended with status 128 ("hash mismatch") and changed no file against a swapped loose tree (run for this version, git 2.54.0). That is not a promise of git for every path and every pack. So: **an agent that can write objects can destroy a checkpoint, and the engine makes sure that it cannot change one unseen**, by the next rule.
   - **The check before a restore: the checkpoint's own objects are hashed again.** `restore_checkpoint` first lists the objects of the commit of the row (`git rev-list --objects --no-walk <commit>`: the commit, its trees and its blobs; a gitlink entry names no object of this repository and is not followed), reads each with `git cat-file --batch`. **A status other than 0 of the list command means damaged** (it ends with status 128 and a cut list when a tree or a blob is missing: a check that read only the lines would call the rest "all right"). It and computes the ID of each from its type, its size and its bytes (SHA-1, or SHA-256 for a repository of that format, `git rev-parse --show-object-format`). An object that is missing, or whose ID is not the one that was asked for: `FAILED_PRECONDITION`, "Checkpoint <n> is damaged in the repository. Choose another checkpoint.", and no file changes. So the check reads exactly what the restore reads, costs what the checkpoint weighs, and is blind to other damage of the repository (a junk file under `refs`, a malformed old commit: `git fsck`, which the third version used, answers for the whole repository, and the third checker blocked every restore of a project with one line). Measured for this version: 50,502 objects (25 MB) in 0.5 seconds; a blob of the checkpoint forged inside a pack, with the real loose object deleted, is found (the plain restore command wrote the forged bytes with status 0: that is what `check` `NONE` does); a junk ref elsewhere changes nothing.
   - It runs at most `CHECKPOINT_CHECK_WAIT`. **Over the limit** the check is stopped, nothing is restored, and the answer is the result `check_needed { n, estimated_ms }`: the estimate is the time so far times the count of all objects divided by the count that were hashed (the list of the objects comes first, so the count is known; 0 when the list itself did not end). The app asks: "Checking checkpoint <n> takes about <time>." with "Check, then restore" (`restore_checkpoint` with `check` `FULL`) and "Restore without the check" (`check` `NONE`, after a confirmation: "The files can then differ from the checkpoint, if an agent changed it in the repository.").
   - **`check` `FULL`** has the tool limit (`TOOL_TIMEOUT`); over it the processes of the check are stopped and the answer is `TOOL_FAILED` with the cause, never `check_needed`, so "Check, then restore" cannot come back to the same choice (lead decision, E62 checker). It does not hold the line of the workspace while it hashes (a turn can start meanwhile; the restore then answers `FAILED_PRECONDITION` by rule 1, and nothing changed; **so does a turn that started and ended during the check**, and the cause of an answer over the limit is the answer itself, as it names no path: lead decision, review of 14 Nov). One check runs for a workspace at a time: a second `restore_checkpoint` of that workspace meanwhile answers `FAILED_PRECONDITION`, "A check of a checkpoint runs for this workspace.", and it runs to its end or to its limit: `stop_chat` does not stop it (lead decision, E62 second check: the limit bounds it).
   - **A race that is accepted.** The objects are shared by all workspaces of the project. A turn in another workspace of the project can change an object between the check and the read of the restore (rule 1 refuses a restore only while a turn of the same workspace runs). The window is the time of the restore's own commands.
   - The archive and the restore of a workspace (CONTRACTS-6.md section 7) run the check within `TOOL_TIMEOUT`, and its processes are stopped at the limit; the archive then stops with its cause, as for any failed tool (lead decision, E62 checker).
   - **The commit-graph is off** for every git command of the engine (`core.commitGraph=false`, set with `GIT_NO_REPLACE_OBJECTS` in the git helper): `objects/info/commit-graph` is writable for the agent, and git takes the tree and the parents of a commit from it, so a forged graph made the check hash another tree than the restore wrote (git 2.54; lead decision, review of 14 Nov).
   - A row whose commit is gone (the agent can delete objects) is not the checkpoint before the next one: the next one is made with no second parent, and a gone tree compares as different (lead decision, review of 14 Nov).
   - The number of the next checkpoint is one more than the highest of the **rows** only. Ref names are never read for it: a planted `refs/bastion/cp/<ws>/4294967295` overflowed the old rule (lead decision, E62 checker; a change of CONTRACTS-3.md 10.1).
   - At the end of each turn, after the checkpoint `TURN_END`, the engine reads the refs under `refs/bastion/cp/<workspace_id>/` once (`git for-each-ref`): a ref whose value is not the `commit_id` of its row is set back to the row (`git update-ref`), a ref with no row is deleted (**and so is every name there that the engine does not write**: `<n>/x` in `packed-refs` stops git from making `<n>`; when git refuses a checkpoint ref or `index-<n>`, the refs in its way are deleted and it is written once more: lead decision, review of 14 Nov), and each such repair is a warning in the log with the chat ID. It also runs after a `TURN_END` checkpoint that failed, and it reads the whole list (not the end that `TOOL_OUTPUT_MAX_BYTES` keeps). This runs under the line of the workspace (CONTRACTS-3.md 10.6), so no checkpoint of another chat is between its ref and its row. A row whose ref is missing gets its ref again when its commit is still there.
   - The ref `index-<n>` of an archive (CONTRACTS-6.md 7.5) is not trusted either. When it holds the index of now, nothing is written; else the engine writes its own commit over it, with the commit that it held as a second parent, by a compare-and-swap on the value read: a staged version kept before is never lost, and a planted ref never stops an archive. With no index, a ref that is there stays (lead decision at the merge of main on 14 Nov: this rule with review finding 1 of 13 Nov).
   - For Codex, `<common>/refs/bastion` is also read-only in the profile (5.7). That is a second line, not the rule: `git pack-refs` by anyone moves the refs into `packed-refs`, which the agent can write.
   - The test (card E62, `e62_`, with no agent): after a checkpoint, a plain `git update-ref` moves its ref to another commit and makes a ref with no row; then `restore_checkpoint` gives the files of the row's commit, the end-of-turn repair sets the first ref back and deletes the second, and a row whose commit object was removed answers `FAILED_PRECONDITION` with no file changed. **The replace case:** a `refs/replace/<checkpoint commit>` that points to a commit with the right first line and another tree: the restore gives the files of the engine's commit. **The swapped object:** the loose tree of the checkpoint replaced by the bytes of another tree, and a blob of it forged inside a pack with the loose one deleted: the restore answers `FAILED_PRECONDITION` (damaged) and no file changes. **A missing blob:** a blob of the checkpoint deleted from the store: damaged, by the status of the list. **Other damage:** a junk file under `refs/heads` and a malformed commit on no branch: the restore works. **The limit:** with `CHECKPOINT_CHECK_WAIT` set to zero by the test, the answer is `check_needed`, and `check` `NONE` then restores. **The gitlink (rule 6):** the owner's index holds a gitlink to a nested repository with `core.fsmonitor` and a `filter`, changed after it was staged; a plain `git status` makes the marker (the control); then the engine's real checkpoint function, its status and diff, and a restore of that checkpoint: no marker. **Names (5.7 rule 8):** the same with a nested repository in a folder named `*` and one in a folder named `:x`: the checkpoint holds the change of a tracked file beside them (an exclude that is read as a pattern would leave everything out), and `remove_nested_repo` takes exactly the one entry out of the index and leaves every other entry.
6. **No git command of the engine or of the app walks into a repository inside a workspace.** Git runs `git status` inside a folder that the index names as a gitlink (mode 160000) whenever a command of the outer repository compares the work tree with the index, and that inner status runs the inner repository's own `core.fsmonitor` and `filter` programs (5.7 rule 8). The rule is written once, in the git helper of the engine, and it covers **every git command of the engine that reads the work tree**, in a workspace of any kind of chat and of no chat:

   | Command of the engine | What the helper adds |
   |---|---|
   | `git status` (the Files drawer, the archive preview, the `git:` stream: CONTRACTS-6.md 3.2, 7.3; CONTRACTS-2.md section 9) | `--ignore-submodules=all` |
   | `git diff`, also `git diff --stat` and a diff of the work tree against a commit (CONTRACTS-6.md section 4) | `--ignore-submodules=all` |
   | **`git add -u` of a checkpoint** (CONTRACTS-3.md 10.5: on the temporary index, which starts as a hard link of the owner's index and so holds every gitlink that the owner or an agent staged) | The pathspecs `-- . ':(exclude,literal)<path>'`, one for each mode-160000 entry of that same index, read first with `git ls-files -s -z`. **Only this form**: with `:(exclude)<path>` and a folder named `*`, `git add -u` leaves everything out, with status 0, and the checkpoint silently holds no change of a tracked file (the fourth checker). This one command runs **without** the global flag `--literal-pathspecs` (with it the magic word is refused, status 128); the `literal` inside the pathspec does that job. The third checker: without it, the checkpoint at the end of a Codex turn ran the planted program, with no action of the owner |
   | `git add --pathspec-from-file` of a checkpoint (the untracked files) | `--literal-pathspecs`, as today. The list holds no path of an existing gitlink. A folder of the list that is a repository of its own becomes a link entry of the temporary index, as before |
| `git rev-parse --verify --quiet HEAD^{commit}` **inside** an untracked nested folder (the checkpoint asks if that repository has a commit: `commit_of` in `checkpoint.rs`) | Nothing is needed: it ran against an inner config with `core.fsmonitor`, a `filter`, `core.hooksPath` and `diff.external`, and no marker came (the fourth checker). **It is the only git command that the engine runs with a nested folder as its folder**, and no other may be added without a row here |
| `git rm --cached` of `remove_nested_repo` (5.7 rule 8) | `--literal-pathspecs` and `-f` |
   | `git ls-files -s`, `git ls-files --others --exclude-standard` (with and without `--directory`), `git write-tree`, `git commit-tree`, `git read-tree <tree>`, `git reset -q <commit>` | Nothing is needed |
   | `git read-tree --reset -u <tree>` of a restore | `-c submodule.recurse=false`, so that a setting of the owner cannot make it walk in |
   | Any other git command that a later card adds and that reads the work tree (`git stash`, `git checkout`, `git clean`, `git grep`, `git describe --dirty`) | It is not used in a workspace until this table has its row, with a test |

   Run on the host for this version, with a nested repository that has `core.fsmonitor`, changed after it was staged, and a second one that is not staged (a plain `git status` and a plain `git add -u` on the hard-linked index both made the marker first): `ls-files -s`, `add -u` with the excludes, both `ls-files --others`, the add of the untracked files, `write-tree`, `commit-tree`, `status` and `diff` with the flag, a tree-to-tree diff, `read-tree`, `read-tree --reset -u`, `reset -q`, the add of the untracked repository as a link entry, and `rm --cached -f`: no marker after any of them. The third checker ran the `add -u` with the excludes against a `filter` too: no marker. The fourth ran the whole sequence with the literal excludes against seven shapes (a staged gitlink, a committed one, an untracked repository, one with no commit, one below a new folder, a tracked file replaced by a repository, and odd names), each with `core.fsmonitor` and `filter.clean`: no marker after any command, the restore included, and both controls made the marker. (`-c core.fsmonitor=false` is not enough: a `filter` of the inner config still ran. `-c diff.ignoreSubmodules=all` and `-c submodule.<name>.ignore=all` do not stop `git add -u`.)

   **What a checkpoint holds for a gitlink:** the entry as the owner's index has it (the commit ID), and none of the files of the inner repository. A restore puts the entry back and touches no file of that folder. This was so before; the change is only that the entry is not refreshed from the inner repository.

   This changes CONTRACTS-3.md 10.5 and the part 6 cards that run status and diff (section 22). It is a card of the lead (E62), with the test of rule 5.

## 17. The OpenAI-compatible address

### 17.1 What it is

**A setting of the agent itself, in the agent's own setup. Bastion stores no address and no key in part 5** (the lead's decision on the first check; ARCHITECTURE.md section 19: "an OpenAI-compatible endpoint is a setting of an agent that supports it"). The app runs no model loop. The owner sets up a compatible service where the agent keeps its providers:

- **OpenCode:** a provider in his own OpenCode config (the address), and its key with `opencode auth login`, which OpenCode keeps in its own file. The models of his providers are already in the model list of a session (401 models in the recordings, each named `<provider>/<model>`). So a plain OpenCode chat can use a compatible service with no setting of Bastion at all.
- **Codex:** a `[model_providers.<id>]` table in his own `config.toml`, with its address and the name of its key variable, as Codex documents it.

What the registry adds is only a name, so that a chat can start on that provider: `Agent.model_provider`.

| Field | Rule |
|---|---|
| `provider` | The ID of a provider of the agent's own setup: 1 to `AGENT_ID_MAX` characters of letters, digits, `_`, `-` and `.` |
| `models` | 1 to `AGENT_MODELS_MAX` model names of that provider, each at most `EVENT_NAME_MAX_BYTES`. The first is the default of a new chat |

**Where it is stored:** these two fields, in the row of the agent (section 21), and sent to the app in `Agent`. There is no field for an address and none for a key or for the name of a key variable. **No key value is in any table, any message, any journal note or any log of the engine**, and no part of Bastion reads one. When part 4 builds the protected store, an address and a key can become a setting of Bastion; that is a contract of part 4.

### 17.2 How each kind takes it

- **Codex:** one more flag on the command line of 5.1 and 5.9: `-c model_provider=<"provider">`. The model of a chat is one of `models` (`Chat.model` empty: the first), sent in `thread/start` and `turn/start`.
- **OpenCode:** no flag and no variable. The model of a chat is `<provider>/<model>` (`Chat.model` empty: the first of `models`), set as every model of ACP (7.2). A model that the session does not list fails the start with the action `choose_model`, as every other.
- **Claude Code** takes a gateway through its own settings, and a plain ACP agent through its own config: no `model_provider`.

A chat of an entry of kind `codex` with a model provider has no limit windows, no probe and no change of account (12.3, 13.1). Its usage rows are as for the kind.

### 17.3 When the provider is not set up

A start or a turn that fails because the provider is not known or has no key is a failed start or a failed turn like every other: the notice holds what the agent said, never a value. By the word rule of 7.2 (and the same words in an error answer or in `turn.error.message` of Codex, for an entry with a model provider) the notice is "<name> is not logged in to <provider>." with the action `login`. The button opens the login terminal (3.5): for OpenCode the engine types `opencode auth login`; for Codex it types nothing, and the line above the terminal says "Set up the provider <provider> in the config of Codex, and its key as Codex asks for it. Then press Retry." Neither form is in a recording (section 23).

## 18. The app

Owner's rule: no redesign of an existing screen. Part 5 adds a control only where this section names one. Every state that is empty or blocked says what to do, and has a button that does it.

### 18.1 The agent of a new chat (card A37)

The button that makes a chat (part 3) gets a menu, opened by its arrow: one line for each agent of `HostSnapshot.agents`, the built-in ones first, with its name. A click on the button itself makes a chat of the agent that this workspace used last (the app remembers it; the first time: `claude`). When the menu opens, the app asks `check_agent` for each agent with the account that a new chat would get, and a line shows what blocks it:

| State | The line | The buttons |
|---|---|---|
| `found` false | "<name> is not installed on <host>" | "Copy the install command" (the text of 18.6 for the agent; not shown for an agent with none), "Open a terminal on <host>" (`open_agent_login`: a terminal with nothing typed), and "Check again" (`check_agent`) |
| `login` `LOGGED_OUT` | "<name> is not logged in" | "Log in…" (`open_agent_login`, then the terminal opens, 18.5) |
| `tested` false with a version | "<name> <version>, not tested with Bastion" (the line still makes a chat) | None is needed: it is not blocked |

The header of a chat shows the name of its agent as a chip, before the account chip of CONTRACTS-6.md 9. The chip is a label: the agent of a chat does not change.

### 18.2 Controls by capability (cards A37, A39)

| Control | Shown when |
|---|---|
| The model picker with the list of the engine | `model_list`. It asks `list_models` when it opens. While it waits: a spinner in the menu. When the command fails, or the list is empty: the text of the error ("<name> lists no model for this account.") and "Try again"; the free text field of part 3 stays under it, so a model can always be named. Without the capability: the picker of part 3 |
| The effort picker | `effort`, and for a chat with `model_list` only the efforts of `list_models`. Without the capability it is not shown |
| The account chip as a menu | `account`. Without it the chip is a label (`a` is shown as the name of the agent's own login, "Own login") |
| The limit lines of the usage sheet for the account | `limits` |
| The text field of a deny | `deny_message`. **Not built in part 5** (lead decision, S5a review): no screen has a deny text field; the capability is kept for a later card |
| The paperclip, paste and drop | Always: without `images` a picture goes as its path, and the chip of the attachment says "sent as a file path" |

### 18.3 Approval cards and tool cards (card A38)

- A card with `choices`: one button for each, with its label, in its order; the kinds `ALLOW_ONCE` and `ALLOW_SESSION` have the style of "Allow", `DENY` the style of "Deny". A card without: the buttons of `options`, as in part 3, and `DENY_AND_STOP` is a third button, "Deny and stop".
- `description`, when not empty, is shown above the input: it is the reason of the agent ("May I access the linked Git worktree metadata…").
- The input cannot be changed for any agent, as in part 3.
- For a chat of kind `acp`, a small line under the deny button: "This agent ends its turn after a deny."
- A tool card shows the text of the channel `OUTPUT` as it comes, in the place of the output, until `item_completed` replaces it.
- A card whose approval is `EXPIRED` or `CANCELLED` goes away, as in part 3.

### 18.4 The agents sheet (card A40)

A sheet "Agents", from the menu of the app and from the last line of the menu of 18.1 ("Manage agents…"). It lists the entries with name, kind, command, and the status of `check_agent` (found, version, tested, login). For an entry that is not built-in: edit and remove (`remove_agent`; when a chat names it, the button is off and says "Used by <n> chats"). "Add an agent": name, kind (`ACP` or `Codex`), command, variables, and for an entry that can have one, the model provider (the ID of the provider, the models). Under the provider: "The address and the key of a provider live in the agent's own setup. Bastion stores neither.", with the button "Log in…" (18.5). Under the variables: "Never put a key or a password here. A variable is stored as it is." A status that is blocked has the buttons of 18.1. An empty list cannot happen (four entries are built in).

### 18.5 The login terminal

After `open_agent_login` the app shows the terminal, with a line above it. The engine typed the command for Codex, OpenCode and Antigravity (3.5): "Follow the login of <name> below, then close this tab." Where it typed nothing: for Claude Code "Run `claude` here and log in, then close this tab."; for a plain ACP agent the `description` of the first entry of `authMethods` that the agent sent, when the engine has one (`AgentStatus.login_hint`: from the agent's last handshake for that account), else "Log in with the agent's own command, then close this tab."; for a Codex entry with a model provider, the line of 17.3. When the tab closes, the app asks `check_agent` again, and for a blocked chat sends `retry_chat`.

### 18.6 Blocked chats (card A41)

**Nothing is a dead end.** Every note `notice` that the engine writes with the level `error` for a chat that cannot go on has the key `action`, and the event `notice` has the same field. Two actions also have `subject`, a path relative to the folder of the workspace (the keys `action` and `subject` of the note; `Notice.action` and `Notice.subject` of the schema). The app shows the button of the action under the notice. A notice of the level `error` with no action is a fault of the engine that test `a41_` and the engine tests look for: every row below has a test that makes it.

| `action` | The causes | The buttons |
|---|---|---|
| `install` | The program of the agent is not found (3.4) | "Copy the install command", "Open a terminal on <host>" (`open_agent_login`), "Check again" (`check_agent`, then `retry_chat` when found) |
| `login` | Codex: the login check after a failed start says `LOGGED_OUT` (5.2). ACP: an error with the words of 7.2. A provider that is not set up (17.3) | "Log in…" (`open_agent_login`, 18.5), then `retry_chat` when the tab closes |
| `new_session` | The agent could not find the session (5.5, 7.5) | "Start a new session" (`update_chat` with `new_session`, after a confirmation that says "The agent will not remember this chat."), then `retry_chat` |
| `choose_model` | The model or the effort is not one of the agent's (7.2); the agent did not take a model (11.3); a turn of Codex failed on a model that the account does not list (5.6) | "Choose a model" (opens the picker; a choice sends `update_chat`, then `retry_chat`) |
| `manage_agents` | "This chat's agent is not in the list of agents." (section 21 rule 2). "This agent speaks version <n> of ACP. Bastion speaks version 1." (3.4) | "Manage agents…" (the sheet of 18.4), and for the second "Check again" |
| `project_config` | The workspace has config of Codex, of OpenCode or of Claude Code that is not plain and not allowed (5.10) | "Open the file", or "Show the folder" (the Files drawer at `subject`) when `subject` ends with `/`, or "Open a terminal there" when `subject` is empty (a link, a FIFO or another kind of entry: the path is in the text; 5.10 rule 4); and "Start anyway" (`read_project_config`, the confirmation with the files and the sentence of 5.10 rule 5, `allow_project_config`, then `retry_chat`). With an empty `digest` the second button is not shown, and the notice is the one of `fix_on_host` |
| `fix_on_host` | Something on the host that the app cannot show or change: config of an agent above a `FOLDER` project, or too large to show (5.10); an owner server named `bastion` (5.8); an agent of OpenCode with a rule that cannot be overridden (7.1) | "Open a terminal there" (`open_terminal` with the workspace: an engine terminal in the folder of the workspace; the notice names the path from there), and "Retry" (`retry_chat`) |
| `nested_repo` | The agent made a git repository inside the workspace (5.7 rule 8). The level is `warning`: the chat goes on | "Remove it" (`remove_nested_repo` with `subject`), "Keep it" (the app hides the buttons) |
| `retry` | Every other failed start and every other stop by the engine: no answer in time (5.2), the message of the agent, "<n> agent processes run, and none of them is idle" (CONTRACTS-3.md 6.2), "The tools of Bastion did not start in this chat.", an MCP server whose name cannot be turned off or that starts all the same (5.8), the MCP servers of Codex or of OpenCode that could not be read (5.8, 7.1), a frame that the journal did not take | "Retry" (`retry_chat`; for a chat with a live process whose hub did not start: `stop_chat`, then `retry_chat`) |

The install commands are texts of the app (`AgentInstall.swift` in BastionKit), for the built-in agents only: `npm install -g @openai/codex` (Codex), `curl -fsSL https://opencode.ai/install | bash` (OpenCode), `curl -fsSL https://claude.ai/install.sh | bash` (Claude Code), `curl -fsSL https://antigravity.google/cli/install.sh | bash` (Antigravity). The app copies; it never runs one. An agent that the owner added has no such text, and gets the terminal button alone.

The notices that the Claude driver of part 3 writes get their action in part 5 too (card E61): the program is not found (`install`), every other failed start (`retry`).

**Errors of a command with a next step.** "Checkpoint <n> is gone from the repository." and "Checkpoint <n> is damaged in the repository." (section 16) are shown with the button "Choose another checkpoint", which opens the list of the checkpoints of the workspace; the second also with "Restore without the check" (`check` `NONE`, with its confirmation), because the owner can know that the damage is his own. The result `check_needed` is shown with its two buttons (section 16 rule 5).

A turn that failed (`turn_completed` `FAILED`) is not a blocked chat: the owner sends the next prompt. A chat in `LIMIT_WAIT` has the buttons of CONTRACTS-6.md 9.2.

**Not in part 5:** the tools panel (part 4), a picker of the mode of OpenCode, slash commands of an ACP agent in the composer, "Open in a terminal" for a chat of the new kinds.

## 19. Versions, the contract suites, and test 11

### 19.1 Pins

| What | Rule |
|---|---|
| The program | `agent_paths.<agent_id>` of `state/settings.json` (3.4). With no line: the first in the `PATH` |
| The tested version | The constants of section 20. They change only in a commit that also holds the output of the suite on the new version, and for Codex the new `schema/` |
| The auto-update | Not turned off by the engine for Codex and OpenCode: the owner uses both in his terminal too, and one program serves both. `doctor` and the agents sheet say when the version is not the tested one |
| `doctor` | The checks `codex` and `opencode`: found, version, tested, and for Codex the login of each account |

### 19.2 Test 11, in the gate (`tests/chat/test11.sh`, card E63)

No real agent, no cost: the engine on a temp root (no sandbox is tested here, so a temp folder is right), with `tests/codex-stream/replay_agent.py` as the program of the agent `codex`. Pass when every line holds:

| Part of test 11 (ARCHITECTURE.md section 16) | What is checked |
|---|---|
| Schema | Every method that `codex/wire.rs` writes is a request or a notification of `schema/ClientRequest.json` or `ClientNotification.json`, and every param key that it writes is a property of that method's params. Every frame of the thirteen recordings gives no `raw` event, except the kinds that 6.1 and 6.2 list as `raw` |
| Thread | `text`: the chat has `session_started` with the thread ID, one `assistant_text` "pong", `turn_completed` `COMPLETED`, and the state `IDLE` |
| Approval | `command-approval`: an approval with the three options; `ALLOW_ONCE` writes `{"decision":"accept"}`; the tool call ends `COMPLETED` with the output `42`. `deny`: `DENY` writes `decline`, the call ends `DECLINED`, and the turn goes on to `COMPLETED`. `file-change`: the approval holds the patch of the item |
| Interrupt | `interrupt`: `interrupt_chat` writes `turn/interrupt` with the native turn; the turn is `INTERRUPTED`; the second prompt answers "pong" on the same process |
| Resume | `hub-resume`: after a restart of the engine, the second process gets `thread/resume` with the thread ID, `excludeTurns` true, `cwd`, `approvalPolicy` and `developerInstructions`, as the recording holds it, and the second turn answers "42 quince-41". The events of the first turn are the same before and after the restart. `resume` (the first recording, which sent only the thread ID) is played too |
| `git commit` in a worktree | `profile-commit`: the arguments that the engine starts the agent with hold the three `permissions` flags of 5.7 for a real linked worktree (every path of the table checked against `git rev-parse` of that worktree, and `refs/bastion` read-only), no `thread/start` and no `turn/start` holds `sandbox` or `sandboxPolicy`, and the turn ends `COMPLETED` with no approval and four tool calls `COMPLETED` (`printf`, `git add`, `git commit`, `git update-ref` of `main`). `commit-in-worktree`: the approval path: the card holds the reason, and `ALLOW_ONCE` ends the turn `COMPLETED`. (The replay agent refuses nothing: that the profile holds is `test_profile.py` and the case `commit` of 19.3) |
| The hub and an MCP question | `hub`: the engine waits for `ready` of `bastion` before `turn/start`; the elicitation is an approval card with the tool name `mcp__bastion__workspace_info`; `ALLOW_ONCE` writes `{"action":"accept","content":{}}`; the tool call ends `COMPLETED` with the text of the hub; `tool_call.source` is `mcp:bastion`. |
| A server that starts against the rule (5.8 rule 5) | `hub-resume`, process 1, **played without `--only-hub`** (the one row that is): the recording holds nine start notifications of the owner's servers one millisecond after the `turn/start`. The engine stops the process at the first of them, the turn that began ends by the note `exit`, the engine starts the process once more, stops it again, and writes the notice with `retry`; no second `turn/start` follows by itself |
| The project's own config (5.10) | With `.codex/config.toml` in the workspace that holds an `[mcp_servers.x]` table: the agent program is not started (the wrapper of the test counts no start), the notice has the action `project_config` and names `x` and its command; `read_project_config` gives the file and a digest; after `allow_project_config` with it the start goes on; after one more byte in the file, and after a new file `.codex/hooks.json`, it is refused again. A plain `config.toml` alone starts with no notice; the same file beside any other file in `.codex/` does not. The same rows for Claude with the replay agent of part 3: `.claude/settings.json` with a `hooks` key, a `permissions.allow` entry, `cleanupPeriodDays`, a `hooks/` folder, an `.mcp.json` with one server, a skill with `allowed-tools` in its frontmatter, a command with a `!` command block (each refused); a `settings.json` with `model` and `permissions.deny` beside `.claude/CLAUDE.md`, `.claude/rules/x.md` and prompt files with none of the five keys (starts with no notice); **and the live process:** a `claude` process is idle, a `hooks` block is written into `.claude/settings.json`, and the next prompt is not delivered: the process is stopped, the prompt stays `ACCEPTED`, the notice has `project_config`; the same when the file is written during a turn of a Codex chat of that workspace: the idle Claude process is stopped at the end of that turn. The same rows for OpenCode with the ACP replay agent: `opencode.json` with a `plugin` key, a file in `.opencode/plugin/`, and a plain `opencode.json` with `.opencode/.gitignore`; in the refused cases the wrapper counts no start of the agent and none of `debug config` |

The same script with `tests/opencode-acp/replay_agent.py` checks the ACP client: `text`, `permission-allow`, `permission-deny` (the call `DECLINED`, the turn `COMPLETED`, no text), `permission-edit` (the error answer to `fs/write_text_file`), `cancel` (the text that came is kept, 8.2), `hub-resume` (`mcpServers` with the hub entry, the hub tool call, then process 2: `session/resume` and a prompt).

Four things that the script must do, because of how the replay agents work. **The hub entry:** the engine waits for `ready` of `bastion` before the first turn (5.2 step 4), and the first ten recordings were made with no hub entry. So the test starts the replay agent with `--hub-ready`: it prints one `ready` frame of `bastion` after the thread answer when the recording holds none before its first turn (`tests/codex-stream/replay_agent.py`; it is the one frame that is not of a recording). Without it each replay would stand still for `HUB_READY_WAIT`. A row of the table may hold only the notices that its recording makes; the info line of 5.8 rule 6 is in every Codex chat. **The owner's servers:** every row but one starts the replay agent with `--only-hub`, which drops the start notifications of servers other than `bastion`: the recordings were made with the owner's servers on (nine notifications in `profile-commit` and in `hub-resume`), and by 5.8 rule 5 the engine would stop those processes. The row of rule 5 is played without the flag. **The side process** of the test (5.8 rule 2) is the replay agent with the recording `config-read-two`, whose names `alpha` and `beta-2` give two more flags; the recording `config-read` (the names `a.b` and `plain`) is for one more row: the start fails with the notice of 5.8 rule 4 for `a.b`. **The second process of a recording:** the program of the test agent is a small wrapper that counts its starts in a file of the temp root and passes `--process <n>` to the replay agent, so the start after the restart of the engine plays process 2. **The model of an ACP chat:** the chat is made with the model of the recording (`opencode/deepseek-v4.1-flash-free`), so the engine sends the `session/set_config_option` that the recording holds; with another model the replay agent would answer the prompt at once with the first recorded answer.

### 19.3 The contract suites, never in the gate (cards E63, lead)

`tests/chat/contract-suite-codex.sh [account]` and `tests/chat/contract-suite-acp.sh [agent_id]`, in the form of `tests/chat/contract-suite.sh`: the real agent, through the engine on a temp root, **with the projects and workspaces of the run in a folder under the home folder, outside `/tmp` and `$TMPDIR`** (5.7 rule 4), removed at the end, with `CASES=` to run a part. They cost usage (the smallest model of each agent). Run on a new version before its constant changes.

| Case | Codex | ACP (OpenCode) |
|---|---|---|
| `schema` | `generate-json-schema` of the installed version equals `tests/fixtures/codex-stream/schema/`; a difference prints the methods that came and went | The answer to `initialize` has `protocolVersion` 1 and the capabilities of the recording |
| `start` | An answer streams (transient deltas), `IDLE` after | The same |
| `allow`, `deny`, `stop` | The three decisions of 9.2 | Each choice that the agent sends, `always` too |
| `interrupt` | 5.4 | 7.4, also with an approval pending |
| `model` | A change of model and effort between two turns | `session/set_config_option`, and the effort list follows the model |
| `picture` | `localImage`: the agent names the color of an uploaded picture | An image block |
| `resume` | After an engine restart | The same |
| `hub` | With the real hub and `readOnlyHint` on `workspace_info`: the agent calls it, and it is recorded if a question still comes. No server of the owner starts | The agent calls it with no question. No server of the owner is in the tools of the session (the agent is asked to list its tools), with an owner config that has one |
| `instruction` | The agent says the branch that the start instruction named | The same |
| `commit` | In a repository outside `/tmp` and `$TMPDIR`. **With no model:** `tests/codex-stream/test_profile.py` (5.7): the profile that the engine builds lets `git add`, `git commit`, `git stash` and `git checkout -b` through, and refuses the nine writes of the pass list (`<common>/hooks/x`, `<common>/config`, `commondir` by write, rename and delete, `gitdir`, `config.worktree`, `<gitdir>/hooks`, `refs/bastion`). **With a model:** the scenario `profile-commit` again | A turn that commits (OpenCode has no sandbox) |
| `probe` | A limit sample with both windows, and no change of a percent | None |
| `usage` | Test 15 on the turns of this run | The same; with a paid model: what `cost` is, and if the usage of a turn with a tool call is the whole turn |

## 20. Limits

The Rust names go to `engine/core/src/limits.rs`, the ones that the app needs to `Limits.swift`. The limits of CONTRACTS-3.md section 12 hold for every kind (`AGENT_INIT_WAIT`, `AGENT_INIT_MAX`, `AGENT_STOP_WAIT`, `AGENT_KILL_WAIT`, `AGENT_INTERRUPT_WAIT`, `AGENT_IDLE_STOP`, `AGENT_PROCESSES_MAX`, `PROBE_MIN_INTERVAL`, `PROBE_BACKOFF_FIRST`, `PROBE_BACKOFF_MAX`, `PROBE_WAIT`, and every size of an event).

| Name | Value | What |
|---|---|---|
| `AGENTS_MAX` | 32 | Entries of the registry |
| `AGENT_ID_MAX` | 32 characters | `agent_id` |
| `AGENT_NAME_MAX` | 60 characters | The name of an agent |
| `AGENT_ARGS_MAX` | 32 | Entries of `command` |
| `AGENT_ARG_MAX_BYTES` | 1,024 | One entry of `command` |
| `AGENT_ENV_MAX` | 32 | Variables of one entry |
| `AGENT_ENV_NAME_MAX` | 128 characters | The name of a variable |
| `AGENT_ENV_VALUE_MAX_BYTES` | 4,096 | The value of a variable |
| `AGENT_ENTRY_MAX_BYTES` | 16,384 | One encoded `Agent`. 32 of them are half of a message frame |
| `AGENT_MODELS_MAX` | 100 | Models of one model provider |
| `AGENT_STATUS_WAIT` | 10 seconds | For `--version`, and for `login status` |
| `AGENT_STATUS_FRESH` | 60 seconds | A status of `check_agent` is kept this long |
| `AGENT_REQUEST_WAIT` | 60 seconds | For the answer to a host request after the handshake (`turn/start`, `turn/interrupt`). Not for `session/prompt` |
| `HUB_READY_WAIT` | 45 seconds | For the start notification of the hub entry of Codex (Codex itself gives a server 30 seconds) |
| `CHECKPOINT_CHECK_WAIT` | 20 seconds | The hashing of the objects of a checkpoint before `restore_checkpoint` (0.5 seconds for 50,502 objects, 25 MB). Over it: `check_needed` |
| `PROJECT_CONFIG_FILE_MAX_BYTES` | 65,536 | A config file of a project above this is not plain |
| `PROJECT_CONFIG_FILES_MAX` | 500 | Entries of the places of 5.10 that a digest covers. Above: no digest |
| `PROJECT_CONFIG_TOTAL_MAX_BYTES` | 4,194,304 (4 MiB) | Bytes of those entries. Above: no digest |
| `PROJECT_CONFIG_SHOW_BYTES` | 8,192 | The start of one file in `read_project_config`; the whole answer is at most `FILE_READ_MAX_BYTES`: the files that do not fit are left out, and `ProjectConfig.cut` is true |
| `MODEL_LIST_MAX` | 2,000 | Models of one `list_models` (OpenCode sent 401) |
| `MODEL_LIST_BYTES` | 524,288 | Encoded models of one `list_models` |
| `MODEL_LIST_FRESH` | 3,600 seconds | A model list of Codex is kept this long for an agent and account |
| `APPROVAL_CHOICES_MAX` | 8 | Choices of one approval. The label and the ID are cut at `EVENT_NAME_MAX_BYTES` |
| `CODEX_TESTED_VERSION` | `0.153.4` | 3.4 |
| `OPENCODE_TESTED_VERSION` | `1.18.28` | 3.4 |
| `ACP_PROTOCOL_VERSION` | 1 | 3.4 |
| `decoder_version(Codex)` | 1 | 4.4 |
| `decoder_version(Acp)` | 1 | 4.4 |
| The built-in entries | `claude`, `codex`, `opencode`, `antigravity` (since 1 Dec 2026) | 3.2 |
| The capability names | `images`, `model_list`, `effort`, `deny_message`, `account`, `limits` | 3.6 |

**Every wait, in one place.** Each has a number, and each end has a rule.

| What the engine waits for | Limit | When it is over |
|---|---|---|
| The answer to one request of a handshake (`initialize`, `thread/start`, `thread/resume`, `session/new`, `session/resume`, `session/load`, `session/set_config_option`) | `AGENT_INIT_WAIT` (60 s) | The start failed (5.2, 7.2) |
| The whole handshake | `AGENT_INIT_MAX` (180 s) | The start failed |
| The hub entry of Codex to be ready | `HUB_READY_WAIT` | The chat goes on with no hub, and a notice with `retry` (5.2) |
| The answer to `turn/start` and to `turn/interrupt` | `AGENT_REQUEST_WAIT` | A notice, and the process is stopped (5.2) |
| `session/set_config_option` outside a handshake | `AGENT_INIT_WAIT` | The row goes back, a notice with `choose_model` (11.3) |
| The end of a turn after `interrupt_chat` | `AGENT_INTERRUPT_WAIT` (15 s), from the command | The process is stopped (5.4, 7.4) |
| `list_models` of an ACP chat that must start a process | `AGENT_INIT_MAX` | `FAILED_PRECONDITION` (11.2) |
| A side process of Codex: a probe, a model list with its pages, the MCP names (`config/read`: 0.03 s measured) | `PROBE_WAIT` (30 s) | The probe failed (the back-off of part 3); `FAILED_PRECONDITION` of `list_models`; a failed start for the MCP names, with its notice (5.8 rule 3) |
| `debug agent` of OpenCode for an agent with a wildcard rule (7.1) | `AGENT_STATUS_WAIT` | The start failed, with `fix_on_host` |
| The check of a checkpoint before a restore | `CHECKPOINT_CHECK_WAIT` | `check_needed`: the owner chooses (section 16 rule 5) |
| `--version` and `login status` of `check_agent` | `AGENT_STATUS_WAIT` | `version` empty; `login` `UNKNOWN` |
| `debug config` of OpenCode before a start (7.1) | `AGENT_STATUS_WAIT` | The start failed, with `retry` |
| A line that the agent does not read | `AGENT_STOP_WAIT` (5 s) | The process is stopped (CONTRACTS-3.md 6.3) |
| The stop of a process | `AGENT_STOP_WAIT`, then `AGENT_KILL_WAIT` (2 s) | `SIGTERM`, then `SIGKILL` (CONTRACTS-3.md 6.2) |
| An idle process | `AGENT_IDLE_STOP` (3,600 s) | The process is stopped |
| **The end of a turn** (`turn/completed`, the answer to `session/prompt`) | **None, on purpose** | A turn runs as long as the agent works; the owner interrupts |
| **The answer of the owner to an approval** | **None, on purpose** | The agent waits; the chat is `REQUIRES_ACTION`, and the app notifies (CONTRACTS-6.md section 8) |

## 21. The store and the paths

Migration `0004_part5.sql`. `SCHEMA_VERSION` becomes 4.

```
agent    agent_id PK, kind (claude | codex | acp), flavor, name, command (JSON list),
         env (JSON list of [name, value]), provider, models (JSON list),
         built_in, position, created_ms
chat     + capabilities TEXT NOT NULL DEFAULT '[]'        (JSON list of names)
workspace + codex_config_ok TEXT, opencode_config_ok TEXT,
            claude_config_ok TEXT                          (the digest of 5.10 rule 6, 64 hex characters, of the project's
                                                           own config of that agent that the owner allowed; NULL: none)
          + nested_reported TEXT NOT NULL DEFAULT '[]'     (JSON list of the relative paths that 5.7 rule 8 reported)
```

1. `provider` empty: no model provider. No column holds an address or a key.
2. `chat.agent` (part 3) holds an `agent_id`. It has no foreign key: `remove_agent` refuses an entry that a chat names, and a store from a backup can hold a chat of an entry that is gone: such a chat opens and reads, and a start of its process fails with "This chat's agent is not in the list of agents."
3. A row of part 3 gets `capabilities` at the first start of the engine after the migration: the list of 3.6 for `claude`.
4. The usage tables keep their columns. `usage_turn.agent` holds the ID of the agent entry, `limit_sample.agent` the kind (12.1). The rows of part 3 hold `claude` in both, which is right for both.

Paths, added to CONTRACTS-3.md section 13:

```
<root>/state/chats/<chat_id>/instruction.md      the start instruction of an OpenCode chat (section 15). Mode 0600
<root>/state/settings.json                        also: "agent_paths": {"<agent_id>": "<absolute path>"}. Optional
<root>/state/probe/                               also the folder of a side process (5.9)
<root>/state/trash/<workspace_id>/<ms>-<name>/    a git repository that the owner removed from a workspace (5.7 rule 8), with `.git` renamed and `origin.txt` beside it. Mode 0700. Never deleted by the engine
```

The journal looks only at the files of the folder of a chat whose name ends with `.seg` (`engine/agent/src/journal.rs`: "every other file is not looked at"), so `instruction.md` beside the segments changes nothing for it. `bastion purge --chat` removes the folder, and the file with it.

## 22. What changes in the older contracts and the architecture

| Where | Change |
|---|---|
| CONTRACTS-3.md section 1 | "Agent process": one process of the agent of the chat, of any kind. "Decoder": one for each kind (3.7). "Turn": ends by the frame of its kind (section 10) |
| CONTRACTS-3.md 2.2 rule 7 | What is not journaled is decided by `journaled(kind, …)` (4.2) |
| CONTRACTS-3.md 3.1 | `Chat.agent` is the ID of an agent entry. `Chat.capabilities` is new. `chat_upserted` is also sent when `capabilities` changes |
| CONTRACTS-3.md 3.2 | The config folder of an account, for each kind (13.1) |
| CONTRACTS-3.md section 4 | The note `approval` gets `choice`; the outcome word `deny_and_stop`; the note `notice` gets `action` and `subject` (18.6) |
| CONTRACTS-3.md 5.1 rule 6 | `DECODER_VERSION` is one number for each kind (4.4). The state of a decoder of part 5 can hold content while a turn is open (4.4 rule 6) |
| CONTRACTS-3.md 5.3, 5.5 | `DeltaChannel.OUTPUT`: a client adds it to the output of a tool call as it adds text, and `item_completed` replaces it |
| CONTRACTS-3.md 6.1 | `IDLE` also after a handshake with no open turn (section 10) |
| CONTRACTS-3.md 6.2, 6.3 | They describe the kind `claude`. Sections 5 and 7 are the same for `codex` and `acp` |
| CONTRACTS-3.md section 8 | `choices`, `choice_id`, `DENY_AND_STOP`; `message` is read only with `deny_message` (section 9) |
| CONTRACTS-3.md 11.1 | `create_chat` gets `agent`; `update_chat` gets `new_session`; a model change of `codex` and `acp` (11.3) |
| CONTRACTS-3.md 16.3 | One hub entry for each kind (section 14) |
| CONTRACTS-3.md 17.3 rule 2 | The key of a probe is the kind and the account (12.3). The probe of `codex` is a side process |
| CONTRACTS-3.md decision 14 | Holds for every kind: the decoders name a hub tool `mcp__bastion__<tool>` |
| CONTRACTS-6.md 9.1, 9.2 | "For `claude`" becomes "for the kind of the chat"; step 2 for Codex (13.2); never for `acp` and for a model provider. **"Its newest sample" of 9.2 is the newest sample of that kind and account** (12.3): a sample of another kind with the same account name never counts |
| CONTRACTS-6.md 10.2, `limit_history` | The filter `account` stays a name, so the answer can hold samples of two kinds; each `LimitSample` has `agent` (the kind), and the app separates them (12.3). No change of the schema |
| CONTRACTS-3.md section 9, `limit_sample.agent`; card E35 | The column holds the kind; `FoldContext` gets `kind` (12.1) |
| CONTRACTS-3.md section 8 rule 5 | The engine also writes the note `approval` for the `cancelled` that it sends to an ACP agent at an interrupt (7.4), by `user` |
| CONTRACTS-3.md section 10 | The commit of a checkpoint comes from its row, never from its ref; the check of the commit; the repair of the refs at the end of a turn; the objects of a checkpoint are hashed again before a restore, with `RestoreCheckpoint.check` and the result `check_needed` (section 16 rule 5) |
| **CONTRACTS-3.md 10.5** | `git add -u` of a checkpoint gets `-- . ':(exclude,literal)<path>'` for each gitlink entry of the temporary index (read with `-z`), and runs without `--literal-pathspecs`; a checkpoint holds a gitlink entry as the owner's index has it, not refreshed; `read-tree --reset -u` of a restore gets `-c submodule.recurse=false` (section 16 rule 6). Card E62, the lead |
| **CONTRACTS-3.md section 10, and every git command of the engine** | `GIT_NO_REPLACE_OBJECTS=1` in the environment of each git process, in one place (section 16 rule 5). The rule of section 16 rule 6 for every git command that reads the work tree |
| **CONTRACTS-6.md 3.2 and 3.5 (card E42), section 4 (card E43), 7.3 (card E45), the `git:` stream** | Every `git status` and `git diff` there has `--ignore-submodules=all`. **These part 6 cards are built now: this is a rule for them today**, not from part 5 on, because a Claude or OpenCode chat (no sandbox) can plant the same repository |
| ARCHITECTURE.md section 19, "no config file of the owner is written"; 5.1 | True for the engine. Codex writes one trust line for each project into `config.toml` of the account (5.1, decision 34) |
| **CONTRACTS-3.md 6.2 and 7.3, the Claude start** | Before each start of a `claude` process of a chat the engine checks `.claude/` and `.mcp.json` of the workspace (5.10). Not plain and not allowed: the process is not started, the prompt stays `ACCEPTED`, and the notice has the action `project_config`. **CONTRACTS-3.md 6.4**: the same check before each prompt that is delivered to a live Claude process, and at the end of every turn of the workspace; a live process whose place fails it is stopped at its turn boundary. A part 3 chat of a project with its own Claude settings asks once for each workspace and each change. Card E66, the lead |
| CONTRACTS-3.md 6.2 and 7.3 | A start of a Codex or OpenCode process can be refused before any program of the agent runs, by the project's own config (5.10) |
| ARCHITECTURE.md section 8, "every chat has his setup" | His own account folders, yes. The setup that a project carries for an agent is used only after he allowed it for that workspace (5.10) |
| CONTRACTS-3.md 16.2 and 16.4, card E40 | `workspace_info` gets `"annotations":{"readOnlyHint":true}` in `tools/list` (section 14) |
| CONTRACTS-6.md 10.2 | Two rows of the standard window table for Codex (12.2) |
| ARCHITECTURE.md 7.2, Codex | The trap is wider than "a linked worktree": `git commit` fails in a main checkout too. The engine gives Codex a permission profile with the git folders that a commit needs (5.7) |
| ARCHITECTURE.md 7.2, `AgentSession` | `setMode`, `compact`, `fork` are not built in part 5 for any new kind |
| ARCHITECTURE.md section 17 | Item 18 is closed for Codex (12.1); its OpenCode half is replaced by the facts of 12.1. Item 22 is closed for Codex and for OpenCode by a recording (section 15) |
| ARCHITECTURE.md section 19, registry | The entry also has `flavor` and `built_in`; "the model address" of an entry is the name of a provider of the agent's own setup and its models, with no address and no key (17.1). "`codex mcp` or config" and "`opencode mcp` or config" become the `-c` flags and `mcpServers` of the wire: no config file of the owner is written |
| ARCHITECTURE.md section 21, the table | Replaced by 12.1 |
| ARCHITECTURE.md section 21, rule 1 | An ACP turn with a tool call has its buckets "not reported" (12.1) |
| ARCHITECTURE.md 7.2, "one pinned path and the auto-updater off" | For Claude only. Codex and OpenCode have a path setting and a tested version, and their auto-update stays on (19.1, decision 23) |
| ARCHITECTURE.md 7.2, "every chat has Open in a terminal" | Not for a chat of kind `codex` or `acp` in part 5 (18.6) |
| ARCHITECTURE.md sections 8 and 19, "every chat has his setup", the tool profile | In a Codex chat the owner's own MCP servers, apps and plugins are off (5.8), and in an OpenCode chat his own MCP servers (7.1) |
| IMPLEMENTATION.md section 13, part 5 | "With types from its schema": the engine does not generate Rust types from the schema (section 24, decision 16). The schema is checked by test 11 and by the case `schema` |

## 23. Where the recordings and ARCHITECTURE.md disagree, and what is not proven

**The recordings against ARCHITECTURE.md.** In each case the recording wins, and the rule of this file is named.

| # | ARCHITECTURE.md says | The recordings show | Rule |
|---|---|---|---|
| 1 | Section 21: a source frame of Codex is `turn.completed.usage` | `turn/completed` of the app-server has no usage. That name is the format of `codex exec --json` | 12.1 |
| 2 | Section 21: `cacheWrite` of Codex is "Not reported" | `cacheWriteInputTokens` is a field of 0.153.4 (always 0) | 12.1 |
| 3 | Section 21: OpenCode reports no tokens ("Not reported" in five rows); "its own session files can hold the token split" | The answer to `session/prompt` holds `inputTokens`, `outputTokens`, `cachedReadTokens`, which do not overlap | 12.1 |
| 4 | Section 21: the Codex windows are named `primary`, `secondary` | True, and the wire does not say which is the 5-hour one: only `windowDurationMins` (300, 10080) does | 12.2 |
| 5 | Section 7.2: "the Codex sandbox makes the git folder of a linked worktree read-only" | Also `.git` of a main checkout, and `git add` fails too | 5.7 |
| 6 | Section 7.2: `AgentSession` has `approve` for every agent, and the research table lets a deny carry a message | Codex: one decision, no message, the input cannot change. ACP: an option ID. OpenCode ends the turn after a reject | Section 9 |
| 7 | Section 7.2: "a pending permission request lives in engine state" with an expiry | True; and Codex has no time limit of its own (158 seconds seen) | 9.1 |
| 8 | Section 19: each agent gets the hub "through its own MCP setting: … `codex mcp` or config, `opencode mcp` or config" | Both take it with no file: `-c` flags, and `mcpServers` of ACP (both recorded with a stand-in server) | Section 14 |
| 9 | Section 19: the model of an ACP agent is implied to be a start setting | Model and effort are config options of the session, the effort list depends on the model, and the list has 401 models | Section 11 |
| 10 | Section 21: usage totals of an agent are for a turn or a session | Codex reports for each model request; an interrupted request reports nothing; ACP reports zeros for a cancelled turn, and for a turn with a tool call probably only its last request | 12.1, and below |
| 11 | Section 16, test 14: "`account/rateLimits/read` returns both Codex windows" | It does, with no model request, in a process with no thread | 12.3 |
| 12 | Section 8: status comes from `codex login status` | True (status 0 and 1, run by the checker). The handshake holds nothing of the account | 3.5 |
| 13 | Sections 8 and 19: a chat has the owner's setup, his MCP servers too | Under Codex a tool of his server runs with no approval, outside the sandbox. Under OpenCode an MCP tool runs with no question. So both are off | 5.8, 7.1, section 14 |
| 17 | Section 19: "no config file of the owner is written"; section 8: his account folders are used as they are | Codex writes a trust line for each new project into `config.toml` of the account, at `thread/start` | 5.1 |
| 18 | Section 19: an agent gets its tools from the engine's one entry | Codex also loads `.codex/config.toml` of the project and starts its servers, with no flag against it | 5.8 |
| 14 | Section 19: the hub tool is used "with no question" (part 3, for Claude) | Codex asks before an MCP tool with no `readOnlyHint`, through `mcpServer/elicitation/request` | 5.8, 9.2 |
| 15 | Section 21, rule 1: the buckets of a turn sum to its total | The answer of an OpenCode turn with a tool call holds its last request only | 12.1 |
| 16 | Section 19: "the model address" of a registry entry | No address and no key is stored in part 5; the entry names a provider of the agent's own setup | Section 17 |

**Proven since the first version** (the second set of recordings, six model turns, and checks with no model): the permission profile in a real turn, with the commit and the refused writes; `developerInstructions`; `instructions` of `OPENCODE_CONFIG_CONTENT`; the `-c mcp_servers.bastion` flags and `mcpServers` of `session/new`; a hub tool call of both agents, its item form and its name; that Codex asks before an MCP tool and how; that an owner MCP tool runs free under Codex; `thread/resume` with `excludeTurns: true`, `cwd`, `model`, `approvalPolicy` and `developerInstructions`; a prompt after `session/resume`; the flags that turn the owner's Codex servers off; `codex login status`.

**Not proven by any recording.** Each has a case in a suite of 19.3, or a first step of a card.

1. That `readOnlyHint` on the hub tool makes Codex call it with no question (seen only for a server of the owner). That `decline` and `cancel` are taken for an MCP question.
2. A second thread on one process (a sub-agent), and that `features.multi_agent=false` stops it. A multi-agent recording is on the list of section 25.
3. Why six commands that the profile refused have no item in `profile-commit` (6.3). Until this is known, a refused command can be missing from the chat.
4. The profile with a shared folder, and for a project of kind `FOLDER` (rules 2 and 3 of 5.7): `test_profile.py` gets both.
5. The decision `cancel`, the option `always`, and the ACP outcome `cancelled` (9.2, 9.3, 7.4).
6. `localImage` of Codex and an image block of ACP (5.3, 7.3).
7. What Codex and OpenCode do with the error `-32601` to one of their requests, most of all OpenCode with `fs/write_text_file` (5.8, 7.6). If OpenCode fails the edit, the fallback is a `null` result for that one method, with the file never written by the engine.
8. A turn that ends `failed`, the `error` notification, and a real usage limit of Codex (6.2, 12.4).
9. The value of `cost` of ACP (a turn or a running total), and a sum of the usage of a turn with several model requests (12.1: until then such a row has no token numbers). `cachedWriteTokens` and `thoughtTokens` are known from the program only.
10. That `cacheWriteInputTokens` is inside `inputTokens` (12.1).
11. A resume with another model, with no model, and under another `CODEX_HOME` with a copied session file (5.6, 13.2).
12. An agent that is not logged in: the error of OpenCode and of Codex, and so the word rule of 7.2 and 17.3. A chat on a model provider (17.2).
13. A turn of OpenCode with the `agent` permission entries of 7.1: the rule order was read with `debug agent`, with no model; the suite case `allow` gets an agent with `allow` in a project `opencode.json`.
14. The text of an interrupted Codex message is lost (6.3). The way to keep it: `thread/items/list` after an interrupt, which needs a recording first.
15. The memory of one `codex app-server` and one `opencode acp` process, and so if `AGENT_PROCESSES_MAX` 20 is right for a mix of kinds.
16. A second ACP agent. Every rule of sections 7 and 8 was seen with OpenCode only.
17. A second page of `model/list` (11.1).
18. That an OpenCode chat with `"enabled":false` for each of the owner's servers and `bastion` in `mcpServers` has only the hub tools: each half is recorded (`gitnexus` off in every recording, the hub entry in `hub-resume`), and the names from `debug config` were read with no model, but no run had an owner config with a server that would have started.
19. The project's own config (5.10): that the two lists of plain keys start nothing (they are from the config keys of the programs). That a project hook or exec policy rule of `.codex/` takes effect was not seen (`hooks/list` answered an empty list in every case of the third checker, and it needs a turn): the engine counts them as if they did. A turn that uses a tool of a server of an allowed file. OpenCode made no `.opencode/` by itself, and in a plain one only `.gitignore` (the fourth checker). No autoload of the runtime either: a `bunfig.toml` preload and a `.env` in the start folder did nothing for `claude` and `opencode`.
20. The trust line (5.1) with a real login, and what else trust of a project changes in the owner's terminal Codex.
21. The check before a restore on a repository of the SHA-256 format, and on a checkpoint of many GB (the limit and the question of section 16 are for that). The forged object inside a pack is found (run for this version and by the third checker).
22. The three shapes of a nested repository that the second list of 5.7 rule 8 does not see (inside an ignored folder, below a new untracked folder, bare-shaped with `core.worktree`), and the owner's own tools in a workspace with a kept repository. `remove_nested_repo` across two disks.
23. That a second start after rule 5 of 5.8 ever meets the server again (the rule is for a race and for a server that no flag turns off).
24. **The places of Claude Code** (5.10): they are from the help of 2.1.322, the docs of its settings and the text of the program, not from a run with a marker in each place, as the places of Codex and OpenCode are. A run with no model turn (a hook of `SessionStart` that makes a marker, in each place, and a start in stream mode that is stopped after `init`) belongs to the first step of card E66, **with one more case: a hook written into the settings while the process is idle, and no marker after the engine's check stopped the process.** Not seen in a run either: that a live process takes new hooks (the reason of the two extra moments of the check), which files Claude Code writes into `.claude/` by itself (and so how often the rule asks), and that the five frontmatter keys and the `!` block are all that a prompt file can run.
27. **Known limit of the Claude check (5.10).** The check runs before a start, before each prompt and at the end of every turn of the workspace. Not covered: a Claude turn that runs while a turn of another chat of the same workspace writes `.claude/` (the Claude process is stopped only at the end of its own turn, and a hook can fire before that); and a hook event that needs no prompt (`ConfigChange`, `FileChanged`) in an idle Claude process, between the write and the end of the writer's turn. Closing it needs the engine to give Claude its own copy of the project settings, which the lead refused because it changes what the owner's Claude chats load.
28. **The agents' own git.** At a start, Codex (`thread/start`) and OpenCode (`acp` with `session/new`) did not walk into a staged gitlink with the plant (the fourth checker: no marker). For Claude only the flags of its git calls were read in the program, and those flags gave no marker by hand. During a turn it is not proven for any of the three: the agent's own git is the agent's, inside its sandbox for Codex.
29. That Codex and OpenCode do not read their project config again while a process lives (the check for them runs at a start only).
31. **An allowed OpenCode place between the first check and session-up** (5.10 rules 7, 9 and 10): `debug config` itself writes into an allowed `.opencode/` (rule 9), so the start does not check an allowed place again before `opencode acp`, and rule 7 takes the digest again once the session is up. A plugin planted in those seconds by a chat with a sandbox that does not guard `.opencode/` is then allowed with the rest (the E61 checker). Closing it needs the re-check to leave out exactly what OpenCode writes there (`package.json`, its lock file, `.gitignore`, `node_modules`).
32. **The places of Claude Code below the workspace that the listing of 5.10 does not see** (the E66c checker, from the text of 2.1.322 and git): a repository inside a git-ignored folder (a worktree in an ignored `.worktrees/`: after a Bash `cd` there Claude asks that repository's git, which does not ignore it); a link deeper than its first level; `<ws>/.git/<x>/.claude/skills`. Each needs a model that reads a file there. What still stands in the way: a skill with `allowed-tools` or `hooks` is invoked by the Skill tool only after a question to the owner (one card that names the skill, not its commands; the research), and its `!` blocks with no `allowed-tools` meet Claude's own permission check. Closing them needs a walk of the ignored folders at each check.
34. **The listing before a prompt of Claude is not bound to the moment of the delivery** (an automated review of E66c, 16 Nov): it runs beside the chat lock, and a picture of the prompt may be read after it; a write by another chat in between is the race of 5.10 rule 10 and item 27.
33. **A hub tool that says it only reads runs with no question in Codex** (the recording `hub-readonly`, 16 Nov): with `annotations.readOnlyHint: true` on a tool of the hub, Codex 0.153.4 called it with no `mcpServer/elicitation/request`, so no approval card of 9.2. The hub's tools are the engine's own; a tool of the hub that writes must never carry the hint (part 4's hub, E417).
30. **`.claude/` folders below the workspace (open, card E66b).** Claude Code 2.1.322 also loads skills from a `.claude/skills/` folder below its starting folder while it works there ("skills are discovered dynamically as the agent works in a subdirectory", the log "New skills discovered in …"; with its Bash sandbox on, only when started there): the E66 checker, from the text of the program. 5.10 checks the workspace folder and the folders above only, so a skill with a command block deeper in a repository is not checked. Card E66b walks them. The research of 16 Nov (`research/2026-11-16-claude-nested-skills.md`, from the text of the program) found also: in a linked worktree Claude Code loads `.claude/skills`, `commands` and `agents` of the main folder of the project when the worktree has none, and no place there is checked (E66b too); a nested skill's `!` blocks still face the Bash permission check, and the Skill tool asks before a skill with `allowed-tools` or `hooks`.
25. An OpenCode turn against an agent with a wildcard rule (7.1 checks the rule order with `debug agent`, no turn).
26. The engine's real checkpoint function with a gitlink in the owner's index (the command sequence was run by hand, for this version and by the third checker; `e62_` runs the function).

**Closed by the third checker, with no model:** the profile with `<gitdir>/info`; that a sandboxed command cannot reach the socket of the engine (so it cannot call `allow_project_config`); that it cannot change `.codex/` once it exists; that a `-c mcp_servers={…}` flag does not replace the owner's table.

**Closed by the second checker, with no model:** the `permission` order of OpenCode (7.1); `config/read` for the names; a quoted key in a `-c` flag ends the process, and so does a flag for a name that the config does not hold; `refs/replace`; the whole table of 5.7 again.

## 24. What was decided here

The owner's open questions are answered by a default and marked "Owner question".

| # | Decision | Why |
|---|---|---|
| 1 | One process for each chat, for every kind, though `codex app-server` can hold many threads | A crash ends one chat. The journal of a chat is the output of one process, with no sorting by thread, and frames with no thread ID (`account/rateLimits/updated`) need no home. The idle stop, the process limit and the account (an environment variable) work as in part 3. The cost, the memory of each process, is not measured (section 23, item 14) |
| 2 | A chat names its agent by the ID of a registry entry; the registry is a table of the host with three built-in entries; `command[0]` is a program name, never a path | ARCHITECTURE.md section 19: an agent is data. Rule 4 of the schema: no host path in a field. The old rows say `claude` already |
| 3 | `turn_id` is the engine's for every kind; the native turn of Codex is only in the state of the decoder and of the conversation | The usage tables, `chat_turn` and the checkpoints are keyed by it, and ACP has no turn ID at all |
| 4 | The partial frames of Codex are not journaled; the chunks of ACP are, and the decoder joins them | ARCHITECTURE.md 4.5 keeps partial frames out, and Codex sends the whole item at its end. ACP sends the text only in chunks |
| 5 | The state of a decoder may hold content while a turn is open, never at a turn start | The patch of a file change is in another frame than its approval, and an ACP message has no last frame. `chat_turn` stores the state only at a turn start, so it stays small |
| 6 | A frame kind with no recording is `raw`, except the few rules marked (schema) | The rule of part 3. The Codex schema is a published contract; a turn that hangs on an unknown request is worse than a rule from the schema |
| 7 | The engine answers every request of an agent that it does not support with an error, at once | An agent that waits for an answer holds its turn for ever. A false "done" (a file "written") would be a lie to the model |
| 8 | Codex: a commit works without an approval, by a named permission profile that lets a sandboxed command write the git folder of the worktree and the objects, refs, logs and `packed-refs` of the project, and nothing else of git: not `commondir`, `gitdir`, `config.worktree`, any `hooks`, `config`, or the refs of the engine. The approval path stays for what leaves the sandbox | The owner must not click for every commit. **Proven in a real turn** (`profile-commit`), so the fallback of the first check (an approval for each commit) is not needed. The first version's writable git folder was a proven way out. **Owner question 5-1:** "should a Codex chat ask before each commit?" Default: no (unchanged) |
| 9 | The engine sends `on-request` and its own permission profile for every Codex chat, whatever the owner's `config.toml` says | An approval must be answerable in the app, and test 11 can pin one policy only. A chat with `never` and a read-only sandbox could neither commit nor ask. **Owner question 5-2:** "use my own Codex approval settings in a chat?" Default: no; full access for an organization is the tool profile of part 4 |
| 10 | OpenCode asks before a command and before an edit (`permission` in `OPENCODE_CONFIG_CONTENT`) | Its default allows everything with no question, on a host where no one watches. The other two agents ask. **Owner question 5-3:** "should OpenCode ask?" Default: yes |
| 11 | **The owner's own MCP servers are off in a Codex chat and in an OpenCode chat** (for Codex his apps and plugins too), with one line in the chat; only `bastion` starts. His `notify` program of Codex is off too. **They stay on in a Claude chat** | The lead's decisions after the real turns. Under Codex a tool of his server ran with no approval, outside the sandbox (`node_repl` ran JavaScript); under OpenCode an MCP tool ran with no question, and OpenCode has no sandbox. In a Claude chat each MCP call goes through the permission prompt. Part 4 brings his servers through the hub, where the engine decides who asks. **Owner question 5-4, changed:** "start my own MCP servers in a chat?" Default: **Claude yes, Codex no, OpenCode no** (the first version said yes for all). Question 5-4b of the second version is closed by this |
| 12 | Codex: allow once, deny, deny and stop, for a command, a file change and an MCP tool. Not "for this session", no amendment, no `persist` | Decision 17 of part 3: no recording holds them, and they write rules that outlive the chat |
| 13 | ACP: the choices are the ones that the agent sends, `always` too | The answer has the same form for every option ID, so nothing new is built. The agent knows its own options. A second ACP agent will have others |
| 14 | The limit probe and the model list of Codex run in a side process, never in the process of a chat | One path with the Claude probe; an account with no chat can be asked; nothing that is not of the chat enters its journal. 2.5 seconds, no thread, no MCP server |
| 15 | A window of Codex is named with its length (`codex:primary:300`) | The wire does not name the kind. Rule 5 of section 21 keeps native names, and the dashboard needs the length to map it |
| 16 | No Rust types are generated from the Codex schema | Rule 4 of AGENTS.md: no new dependency. The engine uses 12 of 190 messages, and the decoder reads JSON values as the Claude decoder does. The schema is a test input (19.2, 19.3). This changes one line of IMPLEMENTATION.md section 13 |
| 17 | A resume that the agent refuses never becomes a new session by itself; the owner presses "Start a new session" | The agent would answer with no memory, and the owner would not know why |
| 18 | The start instruction: `developerInstructions` for Codex, an instructions file named in the environment for OpenCode, a first text block for a plain ACP agent | Each is the agent's own way. ACP has no field. No file of the owner and no file of the workspace is written |
| 19 | **Bastion stores no key and no address in part 5.** The OpenAI-compatible address is a provider of the agent's own setup; an agent entry names the provider and its models. `key_env` and `base_url` of the first version are gone | The lead's decision on the first check. The engine is a LaunchAgent: a key "in its environment" would be a key in a plist, with no check and no button. OpenCode keeps provider keys with `opencode auth login`, Codex in its own config. **Owner question 5-5:** "where do I put the key of a compatible service?" Default: in the agent's own login or config; the blocked state has a button that opens the login terminal |
| 20 | An ACP agent has one account, `a`; no change of account and no limit rule for it | No limit windows exist, and OpenCode keeps one login store for the host user. Its provider is in the model name |
| 21 | `check_agent` reports the login only for Codex with no model provider | `codex login status` is the vendor's command (status 1 when logged out: the checker ran it). For Claude nothing changes in part 5; for ACP the protocol does not say it before a request fails |
| 22 | The mode of OpenCode, slash commands of an ACP agent, fork, rewind and compact are not in part 5 | No screen of the app asks for them (the owner's rule: no redesign), and none is recorded |
| 23 | The engine does not turn off the auto-update of Codex and OpenCode; it shows when a version is not the tested one | One program serves the owner's terminal and the chats. A second pinned copy of each is an install job, not a contract |
| 24 | `list_models` of an ACP chat with no process starts one | ACP gives the models only inside a session. The other way, a list made from `opencode models`, would be a rule for one agent |

| 25 | A frame of another thread or of another turn is `raw`; an approval of another thread is still shown; the engine passes `features.multi_agent=false` | A turn must not end by the end of a sub-agent's turn, and a request must not stay with no answer. The flag is the one that Codex has; it is not proven to be enough |
| 26 | An MCP tool question of Codex is an approval card; the hub marks its read-only tools with `readOnlyHint` | Recording `hub`: Codex asks before a tool with no such mark, and waits for the answer. A card for a tool that reads the name of a branch would be noise (decision 26 of part 3) |
| 27 | An ACP turn with a tool call stores its token buckets as not reported | The lead's decision on the first check: the answer of such a turn is its last request alone (three recordings), and a row that is too low with no mark is worse than no number |
| 28 | Every limit lookup is by kind and account; `limit_sample.agent` holds the kind | Account `a` of two vendors are two accounts; two entries of one kind share theirs |
| 29 | The engine trusts the row of a checkpoint, never its ref; every git of the engine runs with `GIT_NO_REPLACE_OBJECTS=1`; before a restore the checkpoint's own objects are hashed again, for at most 20 seconds, then the owner chooses; the refs are repaired after each turn | An agent can write `refs`, `packed-refs` and `objects` (with a sandbox) or everything (with none). A replace ref gave another commit under the engine's ID; a forged pack gave other bytes with status 0. `git fsck` (the third version) answered for the whole repository, so one junk ref blocked every restore: the check now reads only what the restore reads. The honest claim is in section 16: an agent can destroy a checkpoint, and cannot change one unseen |
| 30 | A sandboxed agent can move any branch of the project; `refs` is not narrowed | Narrowing breaks `git checkout -b`, `git stash` and `git tag`. A Claude chat has no sandbox at all |
| 31 | An approval with no usable choice shows one "Deny", answered with the ACP outcome `cancelled` | No card without a button. It is the one outcome that needs no option ID |
| 32 | `open_agent_login` types the login command of Codex and of OpenCode | The lead's decision: the button must do the thing. For the others no command is known |

| 33 | The project's own config of Codex (`.codex/`) and of OpenCode (`opencode.json`, `opencode.jsonc`, `.opencode/`) that is more than plain model settings stops every start of that agent in the workspace, and the engine's own probe of it, until the owner allows it | It starts programs outside the sandbox with no card (an MCP server, a hook, a plugin), no flag turns it off, and the engine's own `debug config` ran a planted plugin. **Owner question 5-6, for both agents:** "may config of an agent inside a project start programs in a Bastion chat?" Default: **only after I allowed it, with the files shown, and again after each change of them.** The confirmation says plainly what the choice is: the files can name programs of the workspace that the agent can change, so **"Start anyway" trusts the code of this workspace from then on**. "Plain" is a short list of keys that start nothing: the engine has no TOML parser, and a file with any other key asks once |
| 34 | The engine does nothing about the trust line that Codex writes | It is what Codex does when the owner opens a folder himself; no flag stops it; the engine never edits his config. **Owner question 5-7:** "Codex marks each Bastion project as trusted in my `~/.codex/config.toml`. Accept?" Default: **yes**; the engine writes nothing there and removes nothing |
| 35 | No git command of the engine that reads the work tree walks into a gitlink: `--ignore-submodules=all` on status and diff, and an exclude for each gitlink on the checkpoint's `git add -u`; one rule in the git helper, for the part 6 cards too; a repository that a Codex turn made is reported with "Remove it" and "Keep it" | The lead's decisions on B1 of the second and of the third check. The third showed that the checkpoint itself ran the planted program, right after the turn, with no action of the owner. The owner's shell stays exposed, so he is told |
| 36 | A server other than `bastion` that starts stops the process; one restart, then a notice | The second version only warned, and the server stayed in the process with its tools (16 tools 6 seconds after the first prompt, in the checker's run) |
| 37 | The names of the owner's Codex servers are read with `config/read` before each start, and not kept | `mcpServerStatus/list` started every one of his programs at each read. `config/read` took 0.03 seconds and started none, so nothing needs to be kept and nothing is stale |
| 38 | `ask` for `bash` and `edit` is also set for each agent of OpenCode by name | The rules of an agent come last and win |
| 39 | A test never starts a Codex thread with the owner's real `CODEX_HOME`, unless it needs his login | The lead's rule after the runs of this file and of the checkers left 14 trust lines in his config (removed by the lead, with a backup) |
| 40 | **The sandbox of the agent limits accidents and casual escapes; it is not promised as a wall. The engine promises one thing, with no exception: no program that the agent wrote or planted runs because of something that the engine does on its own, unless the owner allowed it once with the commands shown. The owner's own terminal is his** | The lead's decision on the third check. Three checks each found one more way out, and each went through a program that the host runs later. A promise of a perfect sandbox would be false; a promise about the engine's own actions can be tested, and each test of 5.7, 5.10 and section 16 tests exactly it |
| 41 | **The check of 5.10 covers Claude chats too**: `.claude/` and `.mcp.json` of the workspace, with the same digest, notice and "Start anyway"; before each Claude start, before each prompt to a live Claude process, and at the end of every turn of the workspace. Plain is what decision 40 needs and no more: instructions, settings with keys of a safe list, and prompt files with no `hooks`, `allowed-tools`, `shell`, `mcpServers`, `permissionMode` and no `!` command block. The engine passes no setting of its own to Claude for this (`--setting-sources`, `disableSkillShellExecution`) | The lead's answers on the fourth version and on its check. A hook in `.claude/settings.json` that any chat wrote (a sandboxed Codex agent can write it) would run at the engine's next Claude start, or in a Claude process that lives: by decision 40 that needs the owner's yes. A prompt with none of the five keys runs nothing by itself. A setting of the engine would change what the owner's own Claude chats and skills do. Projects with hooks, an `env` block, allowed permissions, an `.mcp.json` server or a skill with `allowed-tools` ask once for each workspace and each change: **that is the price of the rule.** Owner question 5-6 covers the three agents |
| 42 | Every path that the engine gives to git is a name, never a pattern: `--literal-pathspecs`, `:(exclude,literal)`, `-z` on every list | The agent chooses the names of the folders that it makes. A folder named `*` emptied the owner's index through "Remove it", and would have emptied a checkpoint through the exclude |

## 25. The cards

Recordings that exist since the second version: Codex `profile-commit`, `hub-resume`, `hub`; OpenCode `hub-resume`. Since the third: Codex `config-read`; since the fourth: `config-read-two` (both with no model and a scratch `CODEX_HOME`). **A recording or a test that starts a Codex thread uses a scratch `CODEX_HOME`, unless it needs the owner's login** (a model turn does): each thread in a new project writes a trust line into the config of the account (5.1). Recordings that the lead still adds before the card that needs them (each is one or two model turns with the smallest model, with the recorders, in a folder outside `/tmp` and `$TMPDIR`): Codex `picture`, a multi-agent turn, `hub` again with `readOnlyHint` on the stand-in's tool; OpenCode `picture`. A card whose rule is marked (schema) or "not proven" gets its fixture from these, and the rule is fixed in this file before the card is cut.

| ID | Card | Writer | Needs |
|---|---|---|---|
| S5 | The skeleton: the schema change, migration 0004, `decode.rs` (the seam of 3.7), `notes_events.rs` moved out of the Claude decoder, the limits, the signature files, the acceptance tests (failing), the session manager made to hold an `AnyDecoder`; **the golden frames and the fixture data that the app cards need** (a snapshot with the three agents, a notice with `subject`, a `check_needed` result, a `project_config` answer with two files, a Codex chat and an OpenCode chat with their capabilities, an approval with `choices`, one with `DENY_AND_STOP`, one with no usable choice, a notice for each `action`, an `OUTPUT` delta); `new_session` for the kind `claude` (no `--resume`); `kind` in `FoldContext` and the kind in `limit_sample.agent` | Lead | Part 6 merged |
| E50 | `rpc.rs`: `shape`, the four builders, `id_text` (4.3). Tests: every line of both `sent` files is rebuilt and equals the recorded line as parsed JSON, and in the order of its top-level keys | Builder | S5 |
| E51 | The Codex decoder (section 6, 4.4, 9.2, 12.1, 12.2, 12.4). Tests: the thirteen recordings, the numbers of 12.5 | Builder | S5, E50 |
| E52 | The ACP decoder (section 8, 4.4, 9.3, 12.1). Tests: the seven recordings, the numbers of 12.5 | Builder | S5, E50 |
| E53 | `codex/wire.rs`: the arguments of 5.1 and 5.9 (the profile table comes from `sandbox_profile` of E62 as a value), the lines of 5.2 to 5.5, the three answers of 9.2. Tests: **the `sent` files of `profile-commit`, `hub` and `hub-resume`** (the three recordings that hold the params of this contract: no `sandbox`, no `sandboxPolicy`, the six params of `thread/resume`), compared as parsed JSON, with two fields replaced before the comparison: `params.clientInfo` of `initialize` (the recorder named itself `bastion-recorder`, version `0.1`; the engine sends `bastion` and its build) and the paths under the recorded work folder. The ten older `sent` files are not compared: they hold `sandbox` or `sandboxPolicy`, and `resume` a `thread/resume` with the thread ID alone | Builder; the lead reviews every flag and variable as command-line data | E50 |
| E54 | `codex/side.rs`: `parse_rate_limits` (12.3), `parse_models` with its cursor (11.1), `parse_mcp_names` of the answer to `config/read` (5.8), pure, from the recordings `limits` and `config-read`; for 5.10: `codex_config_plain(bytes)` with the exact line patterns, the scan for the server lines of the notice, `project_config_digest(entries)`, pure, with a table of files in their tests (a BOM, CRLF, a space before `=`, a comment after a value, a table, a control character); **the lead reviews these: they are a security gate**; `list_models` of a Codex chat with a model provider (11.1) | Builder | S5 |
| E55 | `acp/wire.rs`: the lines of 7.2 to 7.5, the answers of 9.3 and 7.6, `opencode_config(…)` with the servers to turn off, the `agent` permission entries, `parse_config_names` of the `debug config` output (the keys of `mcp` and of `agent`, and the wildcard keys of each `permission`), `last_rules` of the `debug agent` output (7.1), and `opencode_config_plain(bytes)` (5.10; the lead reviews it), `config_options` to `models` (11.2). Tests: the `sent` files, compared as parsed JSON | Builder; the lead reviews every variable | E50 |
| E56 | The registry: `store/src/agents.rs`, `upsert_agent`, `remove_agent`, the built-in entries, every check of 3.1 and 17.1 | Builder; **the lead reviews the guards** (key names, the names of the engine, no path) | S5 |
| E64 | The two rows of the standard window table for Codex in `limit_history` (12.2, CONTRACTS-6.md 10.2), and the choice of the next account by kind and account (12.3, CONTRACTS-6.md 9.2) | Builder | S5 |
| E66 | The Claude start (5.10): the check of `.claude/` and `.mcp.json` before each start of a `claude` process of a chat, `claude_config_plain(bytes)` and `claude_prompt_plain(bytes)` (the line rule), the check before each prompt and at the end of every turn of the workspace with the stop of a live process, the wiring to `read_project_config` and `allow_project_config`. First step, with no model turn: a marker hook in each place of 5.10 and a start that is stopped after `init`, to see which places the installed version loads, and a hook written while the process is idle. This changes the Claude start of CONTRACTS-3.md 6.2 and its tests | Lead, then a checker | S5 |
| E65 | The hub: `annotations` of `workspace_info` in `tools/list` (section 14), with the changed `e40_` tests | Lead (it changes tests that exist) | S5 |
| E57 | The program of an agent (3.4: `agent_paths` and `claude_path` of `settings.json`, then the `PATH`), and `check_agent` (3.5): found, version, tested, login, the kept status | Builder; the lead reviews the environment of each process | E56 |
| E58 | `open_agent_login` (3.5) with the typed login command, and the `doctor` checks `codex` and `opencode` (19.1) | Builder; the lead reviews the environment of the terminal and the typed line | E57 |
| E59 | The Codex conversation and process: handshake with the wait for the hub, prompt, interrupt, resume, `new_session`, the waits of section 20, the check of 5.10 before any program of the agent runs (the walk of `.codex/`, `read_project_config`, `allow_project_config`), the end-of-turn check of the Claude processes of the workspace (5.10), the names by `config/read`, the stop at a server that starts (5.8), the line in the chat, the list of new repositories at the end of a turn and `remove_nested_repo` (5.7 rule 8), the other requests, the side process, the probe wiring, the action of each failed start | Lead, then a checker | E51, E53, E54 |
| E60 | The ACP conversation and process: the check of 5.10 before any program of the agent runs, `debug config` and `debug agent` only after it, the digest taken again after an allowed start, the owner's servers off and the line in the chat (7.1), handshake, config options with their wait and failure rule (11.3), prompt, cancel, resume, `list_models`, the instruction file, the action of each failed start | Lead, then a checker | E52, E55 |
| E61 | Approvals for three kinds (`choices`, `DENY_AND_STOP`, the MCP question of Codex, the card with one "Deny"), `create_chat` with `agent`, capabilities, the account rules of section 13, the limit rule wiring of 12.4; **the `action` of every notice that the Claude driver of part 3 writes** (18.6) | Lead, then a checker | E59, E60 |
| E62 | The sandbox of 5.7: its first step (`test_profile.py`, no model, outside every temp folder), `sandbox_profile(…)`; section 16 rules 5 and 6 with their test (`e62_`): in the git helper of the engine `GIT_NO_REPLACE_OBJECTS`, `--ignore-submodules=all`, and the excludes of the checkpoint's `git add -u` (a change of CONTRACTS-3.md 10.5); the hashing of a checkpoint's objects before a restore, with `check_needed`; the repair of the refs. `e62_` and `test_profile.py` run the engine's real checkpoint function with a gitlink already in the owner's index, after a control that makes the marker | Lead, then a checker | S5 |
| E63 | `tests/chat/test11.sh`, `tests/chat/test15.sh`, the two contract suites, the recordings above | Lead | E59 to E62 |
| A37 | The agent menu of a new chat, the agent chip, the blocked lines of 18.1 with their buttons; `AgentChoices` in `BastionKit` (pure) | Builder | S5 |
| A38 | Approval cards with choices and "Deny and stop", the reason, the `OUTPUT` channel in a tool card; `ChatStore` rules | Builder | S5 |
| A39 | The model and effort pickers from `list_models`, by capability (18.2) | Builder | S5 |
| A40 | The agents sheet: list, status, add, edit, remove, the model provider | Builder | S5 |
| A41 | The buttons of each `action` under a blocked chat (18.6) with the three new ones (`project_config` with `read_project_config` and its confirmation, `nested_repo`, `fix_on_host`), "Choose another checkpoint" and the two buttons of `check_needed`, the install texts, the login terminal line (18.5); a test that no `error` notice of the fixtures is without a button | Builder | S5 |
| A42 | The wiring of part 5 in the window, the fixture mode with one Codex chat and one OpenCode chat | Lead | A37 to A41 |

A builder card is defined by its section here, its signature file and its recordings: no builder runs a real agent. The lead runs the suites.
