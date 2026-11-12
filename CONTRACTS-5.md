# Pitwall: contracts of part 5

Date: 12 Nov 2026. First version, written by a sub-agent of the lead; no checker has read it yet. Part 5 is "more agents" (PLAN.md part 5, IMPLEMENTATION.md section 13, ARCHITECTURE.md sections 7.2, 8, 16, 17, 19, 21 and 22.3): beside Claude Code, a chat can run Codex through `codex app-server`, and OpenCode or any other ACP agent through one ACP client. This file, `proto/`, `engine/migrations/`, the signature files and the acceptance tests are the contracts of part 5. They rank as `CONTRACTS.md`, `CONTRACTS-2.md`, `CONTRACTS-3.md` and `CONTRACTS-6.md`, and every rule of those still holds unless a line here says that it changes. Section 22 lists every such change.

Only the lead changes this file, in a commit of its own. Every number that code needs is in section 20. Section 24 lists what was decided here, with the owner's open questions answered by a default. Section 23 lists what no recording proves.

**The cards of part 5 start when part 6 is finished.** This file is written against the schema with the change of part 6 applied (`TurnCompleted.limit`, `UpdateChat.account`, `Chat.resets_at_ms`, `Organization.account_change`, the notes `account` and `limit_wait`, `DECODER_VERSION` 3 of Claude, migration 0003).

**What this file is built on.** The recordings of 12 Nov 2026: `tests/fixtures/codex-stream/` (`codex-cli` 0.153.4, ten scenarios, and its JSON schema in `schema/`) and `tests/fixtures/opencode-acp/` (OpenCode 1.18.28, ACP `protocolVersion` 1, six scenarios), each with a `README.md`. The rule of CONTRACTS-3.md holds: **a frame kind that no recording holds has no rule here and becomes a `raw` event**, with one kind of exception. The Codex schema is a published contract of the wire, so a few rules are taken from the schema alone. Each such rule is marked "(schema)", and section 23 lists it. A few names were read in the two installed programs with `strings`, as the recorder did for the ACP methods: the config keys of Codex (`developer_instructions`, `mcp_servers`, `model_providers`, `env_key`, `base_url`, `model_provider`, `notify`) and its text "You've hit your usage limit"; for OpenCode `OPENCODE_CONFIG_CONTENT`, `{env:…}`, `@ai-sdk/openai-compatible`, the usage keys and the stop reasons. A name in a program is not a run: section 23 says what no run proves.

**Done when** (ARCHITECTURE.md section 16, test 11, and PLAN.md): the owner does one real task in a Codex chat and one in an OpenCode chat, from the prompt to a commit, and tests 11 and 15 pass.

## 1. Words

| Word | Meaning |
|---|---|
| Agent | One entry of the registry (section 3): a kind, a command, an environment, a model address. A chat names its agent by the ID of the entry |
| Kind | `claude`, `codex` or `acp`. The kind chooses the driver and the decoder. Nothing else in the engine depends on the agent |
| Wire | What goes over stdin and stdout of an agent process. For `codex` and `acp` it is JSON-RPC, one message for each line |
| Request, notification, answer | The three message forms of JSON-RPC. A request has `id` and `method`. A notification has `method` and no `id`. An answer has `id` and `result` or `error`. Both sides send requests |
| Host request | A request that the engine sent to the agent. Agent request: one that the agent sent to the engine |
| Conversation | The part of a driver that knows the order of the wire: the handshake, a prompt, an interrupt, an answer to an approval. One for each kind, written by the lead |
| Native session | The thread of Codex (`thread.id`) or the session of an ACP agent (`sessionId`). It is `Chat.native_session_id` |
| Native turn | The turn of Codex (`turn.id`). ACP has none. The `turn_id` of every event is the one of the engine's `turn` note, for every kind |
| Side process | A short `codex app-server` process with no thread: it answers a few requests and ends (5.9). It is never the process of a chat |
| Model address | The address of an OpenAI-compatible model service, as a setting of one agent (section 17) |
| Choice | One answer that an ACP agent offers for one approval: an ID, a label and a kind (section 9) |

## 2. Commands of part 5

Every command is a command of the upper engine (CONTRACTS-2.md section 5). The columns are those of CONTRACTS-6.md section 2.

| Command | Result | Stored | Beside | Errors |
|---|---|---|---|---|
| `upsert_agent { agent }` | `agent` | no | no | `INVALID_ARGUMENT` (3.1), `FAILED_PRECONDITION` (a built-in entry: only `name` may differ, 3.2), `LIMIT_EXCEEDED` (`AGENTS_MAX`) |
| `remove_agent { agent_id }` | `done` | no | no | `NOT_FOUND`, `FAILED_PRECONDITION` (a built-in entry; an entry that a chat names) |
| `check_agent { agent_id, account }` | `agent_status` | no | yes | `NOT_FOUND` (the agent; an account that 13.1 does not allow) |
| `open_agent_login { agent_id, account }` | `terminal` | **yes** | no | `NOT_FOUND`, `FAILED_PRECONDITION` (the program is not found) |
| `list_models { chat_id }` | `models` | no | yes | `NOT_FOUND`, `FAILED_PRECONDITION` (a chat of kind `claude`; the agent gave no list: the message says why) |
| `create_chat` | as before | | | gets `agent` (3.3) |
| `update_chat` | as before | | | gets `new_session` (5.5) |
| `answer_approval` | as before | | | gets `choice_id`, and the decision `DENY_AND_STOP` (section 9) |

`upsert_agent` and `remove_agent` are safe to repeat by what they do. A result that fits in no message frame is an error of that command (`INTERNAL`), as before.

## 3. The agents

### 3.1 The entry

The table `agent` (section 21) and the message `Agent` of the schema. The registry is data of the host: `HostSnapshot.agents`, and the events `agent_upserted` and `agent_removed`.

| Field | Rule |
|---|---|
| `agent_id` | 1 to `AGENT_ID_MAX` characters of `a` to `z`, `0` to `9` and `-`, the first a letter. Made by the client. It never changes. It is `Chat.agent`, `usage_turn.agent` and `limit_sample.agent` |
| `kind` | `CLAUDE`, `CODEX` or `ACP`. It never changes |
| `name` | For people: 1 to `AGENT_NAME_MAX` characters, no control character |
| `command` | The program and its first arguments: 1 to `AGENT_ARGS_MAX` entries of at most `AGENT_ARG_MAX_BYTES`. **The first entry is a program name with no `/`** (rule 4 of the schema: no path of the host in a field). The engine finds the program by 3.4. No entry starts a second process: the engine runs the command itself, never through a shell |
| `env` | 0 to `AGENT_ENV_MAX` variables, each a name (`[A-Za-z_][A-Za-z0-9_]*`, at most `AGENT_ENV_NAME_MAX` characters) and a value of at most `AGENT_ENV_VALUE_MAX_BYTES`. **A name that ends with `KEY`, `TOKEN`, `SECRET` or `PASSWORD` (no case) is `INVALID_ARGUMENT`**: no table holds a key (section 17). A name that the engine sets itself (`CLAUDE_CONFIG_DIR`, `CODEX_HOME`, `OPENCODE_CONFIG_CONTENT`, every `PITWALL_*`) is `INVALID_ARGUMENT` |
| `flavor` | Empty, or `opencode` for kind `ACP`: the engine then gives the agent its settings in OpenCode's own way (7.1). Another value: `INVALID_ARGUMENT` |
| `model_address` | Not set, or the address of section 17. Only for kind `CODEX`, and for kind `ACP` with the flavor `opencode`. Else `INVALID_ARGUMENT` |
| `built_in` | Set by the engine. True for the three entries of 3.2 |

### 3.2 The built-in entries

Three entries exist on every host and cannot be removed. The engine makes them at its start when they are missing. `upsert_agent` can change only the `name` of one.

| `agent_id` | Kind | Flavor | `command` | Name |
|---|---|---|---|---|
| `claude` | `CLAUDE` | | `claude` | Claude Code |
| `codex` | `CODEX` | | `codex` | Codex |
| `opencode` | `ACP` | `opencode` | `opencode`, `acp` | OpenCode |

The owner adds an entry for another ACP agent (its command, kind `ACP`), and an entry with a model address (for example `codex-local`, kind `CODEX`, the command `codex`, the address of a local server). Every chat row of part 3 has `agent` = `claude`, which is the ID of the first entry: no row changes.

The driver adds its own arguments after `command`: `app-server` and the `-c` flags of 5.1 for kind `CODEX`, nothing for kind `ACP`, the flags of CONTRACTS-3.md 6.2 for kind `CLAUDE`.

### 3.3 The agent of a chat

`create_chat` gets `agent`: the ID of an entry. Empty: `claude`. An ID that the registry does not hold: `NOT_FOUND`. The agent of a chat never changes ("run another agent" is part 4). `Chat.agent` holds the ID. The engine reads the entry at each start of a process of the chat, so a change of the command counts from the next start. An entry that a chat names cannot be removed.

### 3.4 The program and its versions

The program of an agent is, in this order: the value of `agent_paths.<agent_id>` in `state/settings.json`; for the agent `claude`, `claude_path` of that file (CONTRACTS-3.md 6.2); the first program with the name `command[0]` in the `PATH` of the engine. With none: a start fails as CONTRACTS-3.md 7.3 says, and the notice names the agent by its name, never by a path.

The tested versions are constants of the engine (section 20): `CODEX_TESTED_VERSION`, `OPENCODE_TESTED_VERSION`, `ACP_PROTOCOL_VERSION`. An agent of another version still runs: the frames that the decoder does not know are `raw` events, and `check_agent` says `tested` false. An ACP agent that answers `initialize` with another `protocolVersion` than `ACP_PROTOCOL_VERSION` does not start: the notice says "This agent speaks version <n> of ACP. Pitwall speaks version 1." Section 19 has the suites that test a new version.

### 3.5 `check_agent` and `open_agent_login`

`check_agent { agent_id, account }` gives `agent_status { found, version, tested, login }`. `account` empty: `a`.

| Field | How |
|---|---|
| `found` | The program of 3.4 exists and can run |
| `version` | The first run of digits and dots in the first line that `<program> --version` prints, at most `EVENT_NAME_MAX_BYTES`. Empty when the program printed none in `AGENT_STATUS_WAIT` |
| `tested` | Kind `CODEX`: `version` is `CODEX_TESTED_VERSION`. Flavor `opencode`: `OPENCODE_TESTED_VERSION`. Kind `CLAUDE` and a plain ACP agent: false, and the app does not show the field |
| `login` | Kind `CODEX`: `<program> login status` with the environment of 5.1 for that account, at most `AGENT_STATUS_WAIT`. Status 0: `LOGGED_IN`. Another status: `LOGGED_OUT`. No end in time: `UNKNOWN`. Nothing that the command printed is kept: it can hold the email of the owner. Kinds `CLAUDE` and `ACP`: `UNKNOWN` (section 24, decision 21) |

The engine keeps a status for `AGENT_STATUS_FRESH` for each agent and account, so the app can ask at each open of the picker. It runs no model request.

`open_agent_login { agent_id, account }` opens a terminal of no workspace in the home folder of the host user, named `<name of the agent> login`, with the environment that a chat of that agent and account would have (the config folder of the account, the `env` of the entry). The engine types nothing: the app shows the owner the command to run (18.5). This is the way of `create_git_login` (CONTRACTS-2.md). The result is the `TerminalInfo`.

### 3.6 Capabilities

`Chat.capabilities` is a list of names that the engine defines. **The app shows a control only when the chat has the capability** (ARCHITECTURE.md 7.2). The list is set at `create_chat` from the column "from the start", and after each handshake from the answer of the agent. A change is sent as `chat_upserted`. The list of a chat is stored (section 21), so it is there after a restart.

| Capability | The control | `claude` | `codex` | `acp`: from the start | `acp`: after a handshake |
|---|---|---|---|---|---|
| `images` | A picture goes to the agent as a picture, not only as its path | yes | yes | no | `agentCapabilities.promptCapabilities.image` is true |
| `model_list` | The picker asks `list_models` | no (the app has its own list, part 3) | yes | yes | the session has a config option of the category `model` |
| `effort` | The effort picker | yes | yes | no | the session has a config option of the category `thought_level` now. It can come and go with the model |
| `deny_message` | A deny can carry a text for the model | yes | no | no | no |
| `account` | The account chip can change the account (CONTRACTS-6.md 9) | yes | yes, unless the entry has a model address | no | no |
| `limits` | The account has limit windows (section 12) | yes | yes, unless the entry has a model address | no | no |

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

What the session manager needs of a frame it takes from the events (`session_started`: the handshake is done; `approval_requested`; `turn_completed`) and from the answers to its own requests, which the conversation matches by their `id` (4.3).

**One process for each chat, for every kind** (section 24, decision 1). A `codex app-server` can hold many threads; the engine gives it one.

## 4. The journal and JSON-RPC

### 4.1 Records

The journal of CONTRACTS-3.md section 2 is unchanged: a record is one line, with the source 1 (the agent printed it), 2 (the engine wrote it) or 3 (a note). For `codex` and `acp`, **every line in both directions is a record**: the requests, the notifications and the answers of both sides, except the lines of 4.2. Every line that the engine writes is journaled first, then written (CONTRACTS-3.md 6.3). The base64 data of a picture in a sent line is replaced in the record as CONTRACTS-3.md 6.3 says.

### 4.2 What is not journaled

`journaled(kind, source, payload)` is false for these lines of the agent, and true for every other line. They are the partial parts of an item, as the `stream_event` frames of Claude are: the frame that ends the item holds all of it.

| Kind | Not journaled: a notification with this method |
|---|---|
| `codex` | `item/agentMessage/delta`, `item/commandExecution/outputDelta`, and (schema) `item/reasoning/summaryTextDelta`, `item/reasoning/summaryPartAdded`, `item/reasoning/textDelta`, `item/plan/delta`, `item/fileChange/outputDelta`, `item/mcpToolCall/progress` |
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
2. The lines of `request`, `notification`, `result` and `error` have their keys in the order of the recordings (`jsonrpc`, `id`, `method`, `params`; `jsonrpc`, `id`, `result`), with no space and no line end. `params` not set: the key is left out.
3. **The IDs of host requests** are numbers from 1, one series for each process, made by the conversation. **The IDs of agent requests** start at 0 for each process and are another series: an answer of the agent is matched only against host requests, and an answer of the host only against agent requests. An `id` is kept as the JSON value that came (a number or a text) and is sent back as that value.

### 4.4 The decoders and their versions

`DECODER_VERSION` is one number for each kind: `decoder_version(Claude)` is 3 (after part 6), `decoder_version(Codex)` is 1, `decoder_version(Acp)` is 1. `chat_turn.decoder_version` and the epoch of a `session:` stream (CONTRACTS-3.md 11.2 rule 1) use the number of the kind of the chat. A fix of one decoder makes only the chats of that kind read again. Derived events are made again from the journal exactly as in part 3 (6.5 of CONTRACTS-3.md, and `pitwall chat rebuild-usage`): nothing of that is new.

What every decoder of part 5 does:

1. It never fails and never panics, for any bytes. A payload that is not a JSON object gives `raw` with the native type `not_json`.
2. **`raw`.** A request or a notification with a method that its table does not name: `raw` with `native_type` = the method. An answer whose `id` matches no open host request: `raw` with `response`. An object of another form: `raw` with `unknown`. A note of an unknown kind: `pitwall/<kind>`. A `raw` event of a record with a place is stored. Unknown keys of a known message are ignored.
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
          -c mcp_servers.pitwall.command=<"tool">
          -c mcp_servers.pitwall.args=<["--root","<root>","mcp","--chat","<chat_id>"]>
          [the four flags of a model address, 17.2]
```

- Each value is TOML. A text and a list of texts are written with `serde_json` (a JSON string of `serde_json` is a TOML basic string). The flags are arguments of the process, never a shell line. **The engine never writes into a config file of the owner**, and never runs `codex mcp add`.
- `notify=[]` turns the owner's `notify` program off for this process: the app notifies by itself (CONTRACTS-6.md section 8), and his program would notify a second time for every turn.
- The two `mcp_servers.pitwall` flags are the entry of the hub (section 14). The owner's own MCP servers and plugins stay: they start in every thread.
- No model and no effort on the command line: they go in the protocol (5.6).
- The folder of the process is the folder of the workspace. The environment is the one of CONTRACTS-3.md 6.2 (the engine, plus the workspace), then the `env` of the entry, with these changes: every variable of the engine whose name starts with `CODEX_` is removed (an engine that a developer started inside Codex must not pass its settings on); `CODEX_HOME` is set by the account (13.1) or stays removed.
- Pipes, the process group, the stderr lines in the log, the line limit, the stop sequence, the idle stop, the engine stop and `AGENT_PROCESSES_MAX` are those of CONTRACTS-3.md 6.2. The process ends with status 0 when stdin closes, also in a turn.

### 5.2 The handshake

After the note `process`, the engine writes, in this order:

1. `{"id":1,"method":"initialize","params":{"clientInfo":{"name":"pitwall","title":"Pitwall","version":"<build of the engine>"}}}`, and waits for its answer.
2. `{"method":"initialized"}`.
3. For a chat with no native session: `thread/start` with `cwd` (the folder of the workspace), `model` (only when `Chat.model` is not empty), `approvalPolicy` `"on-request"`, `sandbox` `"workspace-write"` and `developerInstructions` (the start instruction, section 15). For a chat with one: `thread/resume` (5.5).

The answer to step 3 gives `session_started` (6.2): the process is ready, and the head of the queue is delivered. A step with no answer in `AGENT_INIT_WAIT`, an answer that is an error, or no `session_started` in `AGENT_INIT_MAX` from the start: the start failed (CONTRACTS-3.md 7.3: a notice with the cause, the process is stopped, the prompt stays `ACCEPTED`). The hook rule of CONTRACTS-3.md 6.2 is for Claude only.

The thread is written to the session files of the account (`ephemeral` is not set): the owner sees the chats of the engine in his own Codex thread list. This is the same as for Claude, whose transcripts are in his session folder.

### 5.3 A prompt

The order of one turn is the one of CONTRACTS-3.md 6.4. Step 3 writes the note `turn`, the row, then:

```
{"id":<n>,"method":"turn/start","params":{"threadId":…,"input":[…],"model":…,"effort":…,"sandboxPolicy":{…}}}
```

- `input`: a text block is `{"type":"text","text":…}`. A picture (CONTRACTS-3.md 6.3: the four media types, at most `ATTACHMENT_IMAGE_MAX_BYTES`) is `{"type":"localImage","path":"<absolute path of the file>"}` followed by a text block with its relative path; any other attachment is a text block with its relative path. `localImage` is in the schema and in no recording (section 23).
- `model` and `effort`: only when the field of the chat is not empty. So a change of the model or of the effort counts from the next turn, with no other line (5.6).
- `sandboxPolicy`: always, the policy of 5.7, built again for each turn.
- The answer comes at once and holds the native turn (`turn.id`). An answer that is an error ends the turn (6.3).

Nothing is sent into a turn that runs: `turn/steer` is not used, and a prompt waits in the queue (CONTRACTS-3.md decision 5).

### 5.4 Interrupt

`interrupt_chat` with a turn that runs writes `{"id":<n>,"method":"turn/interrupt","params":{"threadId":…,"turnId":<native turn>}}`. When the answer to `turn/start` did not come yet, the engine writes the interrupt as soon as that answer comes. The turn ends by `turn/completed` with the status `interrupted`. With no `turn/completed` in `AGENT_INTERRUPT_WAIT`, the engine stops the process, and the turn ends by the note `exit` (CONTRACTS-3.md 7.5). The thread stays usable in the same process: the next prompt of the queue starts as after any turn, when the owner did not cancel the queue.

### 5.5 Resume, a new session, no fork

After an idle stop, a stop by the owner, a crash, or a restart of the engine, the next process of a chat with a native session sends, as step 3 of 5.2:

```
{"id":<n>,"method":"thread/resume","params":{"threadId":<native_session_id>,"excludeTurns":true,"cwd":…,"model":…,"approvalPolicy":"on-request","sandbox":"workspace-write","developerInstructions":…}}
```

`excludeTurns` true: the engine has the history in its journal, and Codex calls the answer with the whole history deprecated. `model` as in 5.2. The engine reads no history of the agent, for any kind: the chat that the app shows is the journal.

**A resume that the agent refuses** (an error answer: the session file is gone, or the account has none): the start failed. The notice is "<name of the agent> could not find the session of this chat." The engine never starts a new session by itself: the agent would answer with no memory of the chat, and the owner would not know why. The app shows the button "Start a new session" (18.6), which sends `update_chat` with `new_session` true: `native_session_id` becomes empty, a process that lives is stopped (at the end of a turn that runs), the engine writes a note `notice` with the level `info` and the text "A new session of the agent starts here. The agent does not remember the turns above.", and the next process starts with `thread/start`. `new_session` works for every kind (for Claude: no `--resume`). The journal and the events of the chat stay.

**No fork** in part 5: `thread/fork` and `session/fork` are in no recording, and no screen asks for one.

### 5.6 The model and the effort

`update_chat` with `model` or `effort` changes the row. For `codex` there is no line to write: the next `turn/start` holds both. A model that is set back to empty: Codex has no way to say "the default again" in `turn/start`, so the engine stops the idle process (or stops it at the end of the turn), and the next process sends no `model` in `thread/resume` and none in `turn/start`. Which model the agent then takes is its own choice (section 23).

### 5.7 The sandbox, and the git trap (card E62, lead)

**The trap** (recording `git-sandbox`, no model): under `workspace-write`, `git add` and `git commit` fail with `index.lock: Operation not permitted` in a linked worktree (its git folder is outside the workspace) and in a main checkout too (Codex keeps `.git` read-only inside a writable folder). Every workspace of a git project is a linked worktree.

**The policy that the engine asks for**, in every `turn/start`:

```
{"type":"workspaceWrite",
 "writableRoots":[<git folder of the worktree>, <common>/objects, <common>/refs, <common>/logs, <the real folder of each shared folder>],
 "networkAccess":false,"excludeSlashTmp":false,"excludeTmpdirEnvVar":false}
```

with `approvalPolicy` `on-request` from the handshake.

1. `<git folder of the worktree>` is `git rev-parse --absolute-git-dir` in the workspace (`<main>/.git/worktrees/<name>`: the index, `HEAD`, the lock files). `<common>` is `git rev-parse --git-common-dir`, made absolute. The three folders of it are what a commit writes: the objects, the branch, the log of the branch. **The rest of the common folder stays read-only: `hooks`, `config`, `info`, `packed-refs` and the git folders of the other worktrees.** A hook or a config line that an agent writes would run later, outside the sandbox, at the owner's next git command. A folder of the list that does not exist is left out.
2. The real folder of each shared folder of the project (CONTRACTS-2.md: a workspace has a link to it): the start instruction tells the agent that it may change them.
3. A project of kind `FOLDER`: `writableRoots` is empty. When the folder is a git repository by itself, a commit there needs an approval (rule 5).
4. The temp folders stay writable (`excludeSlashTmp` and `excludeTmpdirEnvVar` false): with the temp folder out of the sandbox every `git` call took about 10 seconds (surprise 10 of the recordings).
5. **With or without an approval.** With this policy a commit needs no approval. `writableRoots` is in the schema and in no recording, so the second way stays open and is tested: under `on-request` the agent asks to run a command outside the sandbox, with a `reason` (recording `commit-in-worktree`), the owner sees an approval card with that reason, and after `ALLOW_ONCE` the commit exists. Both ways end in a commit. The network is off in the sandbox, so `git push`, `gh` and a package install ask in the same way.
6. The engine sends this policy for every Codex chat, whatever the owner's `config.toml` says about approvals and the sandbox (section 24, decision 9).
7. The first step of card E62, before any other code, with no model and no cost: the scenario `git-sandbox` again, with `command/exec` under the policy of this section in a linked worktree. Pass: `git add` and `git commit` end with status 0, and a write to `<common>/hooks/x` and to `<common>/config` fails. When the commit fails, rule 1 is wrong: the lead changes this section before the cards start, and the approval of rule 5 is the only way.

The checkpoints of the engine (section 16) run in the engine, outside every sandbox.

### 5.8 The other requests of the agent

The schema has ten requests of the agent. Two are approvals (section 9). For each of the eight others (`item/tool/requestUserInput`, `item/permissions/requestApproval`, `mcpServer/elicitation/request`, `item/tool/call`, `account/chatgptAuthTokens/refresh`, `attestation/generate`, `applyPatchApproval`, `execCommandApproval`), and for a request with a method that the schema does not have, the engine answers at once with the error `-32601` and the message `not supported by this host`, so that the agent never waits for ever. The decoder gives `raw` for the request, and a `notice` with the level `warning`: "The agent asked for something that Pitwall does not support yet (<method>)." None of the eight is in a recording (section 23).

### 5.9 The side process

```
<program> <the rest of command> app-server -c notify=[] [the flags of a model address]
```

in the folder `<root>/state/probe/` (CONTRACTS-3.md 17.1), with the environment of 5.1 for one account. The engine writes `initialize`, `initialized`, then the requests of the caller, reads up to the last answer, at most `PROBE_WAIT`, and closes stdin. No thread starts, so no MCP server of the owner starts and no model request is made (recording `limits`: four answers in 2.5 seconds). Nothing of a side process goes into a journal. It has two callers: the limit probe (12.3, `account/rateLimits/read`) and `list_models` (11.1, `model/list`).

## 6. Codex: records to events (card E51)

### 6.1 Turn and item IDs

The `turn` note opens a turn with the `turn_id` of the engine, as for Claude. `turn/completed` closes it, and so does an error answer to `turn/start`, and the note `exit`. A `turn/started` notification that comes while no turn is open (the agent began by itself) opens a turn with the ID `auto-<turn.id>`: one `turn_started` with an empty `prompt_id`, then `session_state` `RUNNING`.

The `item_id` of an item is the `id` of the item of Codex (`msg_…`, `rs_…`, `exec-…`). The prompt of the owner is `prompt-<prompt_id>`.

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
| `thread/started`, `thread/status/changed`, `turn/started` in an open turn, `turn/diff/updated`, `serverRequest/resolved` for a request that is not pending, `remoteControl/status/changed`, `thread/goal/cleared`, `deprecationNotice` | None. The state of a chat comes from the notes, the approvals and the end of a turn (CONTRACTS-3.md decision 18). The diff of the app comes from git (CONTRACTS-6.md section 4) |
| `mcpServer/startupStatus/updated` | None, except `status` `failed` for the server `pitwall`: `notice` with the level `error`, "The tools of Pitwall did not start in this chat." The owner's own servers that fail (two did in every recording) are his setup: no notice |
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
| `item/started`, `item/completed` of an `mcpToolCall` (schema) | As the two rows above, for an MCP call (6.4) |
| `item/started`, `item/completed` of another item type | `raw`, native type `item/<type>` |
| `item/commandExecution/requestApproval`, `item/fileChange/requestApproval` (agent requests) | `approval_requested` (9.2), then `item_updated` for the tool call of `itemId` with the status `AWAITING_APPROVAL`, then `session_state` `REQUIRES_ACTION` |
| `serverRequest/resolved` for a pending approval that no `approval` note answered | `approval_resolved` with `CANCELLED`, by `AGENT`. With no other approval pending in an open turn: `session_state` `RUNNING` |
| another agent request | `raw`, then `notice` (5.8) |
| `thread/tokenUsage/updated` | `usage_updated` with `context_used` = `tokenUsage.last.inputTokens` and the model of the session, no turn amounts. The decoder adds `last` to the sums of the open turn (12.1) |
| `account/rateLimits/updated` | `ratelimit_updated` with the source `event` (12.2) |
| `error` (schema) | `notice` with `error.message`: the level `warning` when `willRetry` is true, else `error`. The decoder keeps `error.codexErrorInfo` of the open turn for the limit rule (12.4) |
| `turn/completed` | The end of a turn (6.3) |
| any other | `raw` (4.4 rule 2) |

### 6.3 The end of a turn

In this order: every tool call of the turn with no result gets `item_completed` with the status `CANCELLED`; every pending approval gets `approval_resolved` with `CANCELLED`, by `AGENT`; `usage_updated` with the amounts of the turn (12.1); `turn_completed`; `session_state` `IDLE`.

`turn_completed`: `turn.status` `completed` is `COMPLETED`, `interrupted` is `INTERRUPTED`, `failed` is `FAILED` with the category `agent` and `turn.error.message`. `duration_ms` = `turn.durationMs`. `num_turns` is not set. `limit` by 12.4.

**An interrupted message gets no `item/completed`** (recording `interrupt`). Its text was in deltas that are not journaled, so the chat does not keep it: at `turn_completed` a client drops every item that it knows only from transient events (CONTRACTS-3.md 5.5). This is what part 3 does for a block that Claude leaves. Section 23 names the way to keep it later.

### 6.4 Tool calls

| | `commandExecution` | `fileChange` | `mcpToolCall` (schema) |
|---|---|---|---|
| `name` | `shell` | `apply_patch` | `mcp__<server>__<tool>`, so that `tool_call.source` is `mcp:<server>` by the rule of part 3 |
| `tool_kind` | `EXECUTE` | `EDIT` | `MCP` |
| `title` | `commandActions[0].command`, else `command`, its first line | The last part of the path of the first change; with more than one change, ` and <n> more` after it | `tool` |
| `input_json` | `{"command":…,"cwd":…}` | `{"changes":[{"path","kind","diff"}…]}`: `kind` is `add`, `delete` or `update` | `arguments` |
| Last status | `completed` is `COMPLETED`, `failed` is `FAILED` (also with an exit code), `declined` is `DECLINED` | The same | `completed` is `COMPLETED`, `failed` is `FAILED` |
| `output` | `aggregatedOutput` | Empty | The text entries of `result.content`, joined with a line end; for `failed`, `error.message` |

All are cut as CONTRACTS-3.md 5.6 says. The `item_completed` with `RUNNING` holds the input; the later events of the call hold an empty `input_json`, and a client keeps the one that it has (CONTRACTS-3.md 5.10 rule 1). The decoder keeps the `changes` of a file change that runs until its last `item_completed`, for its approval (9.2).

## 7. ACP: the process and the conversation (card E60, lead)

### 7.1 The command line and the environment

```
<program> <the rest of command>            for the built-in entry: opencode acp
```

No argument is added. The folder and the environment are those of 5.1, with this in place of the `CODEX_` rule: every variable of the engine whose name starts with `OPENCODE_` is removed (the builders of this project run inside OpenCode). For the flavor `opencode` the engine then sets one variable:

```
OPENCODE_CONFIG_CONTENT={"permission":{"bash":"ask","edit":"ask"},"instructions":["<root>/state/chats/<chat_id>/instruction.md"],"provider":{…}}
```

- `permission`: OpenCode asks only where its config says `ask`, and its default allows every command and every edit. With these two lines the owner gets an approval card for a command and for an edit, as for the other agents. The variable adds to the owner's config files for this process: no file of his changes.
- `instructions`: the start instruction (section 15).
- `provider`: only with a model address (17.2).
- The owner's own MCP servers of OpenCode stay on, as for every agent (section 14).

A plain ACP agent (no flavor) gets no settings of this kind: it asks for what it asks.

### 7.2 The handshake

After the note `process`:

1. `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false},"clientInfo":{"name":"pitwall","title":"Pitwall","version":"<build>"}}}`. The answer must have `protocolVersion` = `ACP_PROTOCOL_VERSION` (3.4). The engine never sends `authenticate`: the agent uses its own stored login (section 13).
2. For a chat with no native session: `session/new` with `cwd` and `mcpServers` (the entry of the hub, section 14). For a chat with one: 7.5.
3. When `Chat.model` is not empty and is not the current value of the config option of the category `model`: `session/set_config_option` with `sessionId`, `configId` (the `id` of that option) and `value`. Then the same for `Chat.effort` and the option of the category `thought_level`, read from the answer to the model change (the effort option depends on the model). **A value that the option does not list**: nothing is sent, and the start failed with the notice "<value> is not a model of this agent." (or "…not an effort of this model."): a prompt never runs on another model than the one that the chat shows.

The timers are those of 5.2 (OpenCode took 12 to 17 seconds for a resume, and 7 to 16 seconds for a step under load: both are inside `AGENT_INIT_WAIT`). The answer to step 2 gives `session_started`. The process is ready after the last answer of step 3.

The engine keeps, in memory, the newest `configOptions` list of each chat that has a process (the answers to `session/new`, `session/resume`, `session/load` and `session/set_config_option` each hold the whole list). `list_models` reads it (11.2).

### 7.3 A prompt

```
{"jsonrpc":"2.0","id":<n>,"method":"session/prompt","params":{"sessionId":…,"prompt":[…]}}
```

A text block is `{"type":"text","text":…}`. A picture, when the chat has the capability `images`: `{"type":"image","mimeType":…,"data":<base64>}` followed by a text block with its relative path (no recording holds an image block, section 23). Without the capability, and for any other attachment: a text block with its relative path. For a plain ACP agent the first prompt of a new native session starts with the block of 15.3.

**The answer comes only when the turn ends.** So a `session/prompt` has no wait of its own: it is open for the whole turn. There is no native turn.

Before a prompt, a model or an effort that changed since the last turn is set as in step 3 of 7.2.

### 7.4 Interrupt

`interrupt_chat` with a turn that runs: first, for each pending approval of the chat, the note `approval` with the outcome `cancelled` by `user`, and the answer `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"cancelled"}}}` (the outcome that ACP has for "the prompt was cancelled"); then the notification `{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":…}}`. The turn ends by the answer to the open `session/prompt`, with `stopReason` `cancelled`. With no answer in `AGENT_INTERRUPT_WAIT`: the process is stopped, as for every kind.

### 7.5 Resume

The next process of a chat with a native session sends, as step 2 of 7.2, the first of these that the answer to `initialize` allows:

1. `agentCapabilities.sessionCapabilities.resume` is there: `session/resume` with `sessionId`, `cwd` and `mcpServers`. It sends no history: the engine has it.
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
| `session/update` `available_commands_update` | `session_started` again with `commands` = the `name` of each entry, at most `EVENT_LIST_MAX`. No description is kept |
| `session/update` `agent_message_chunk`, `agent_thought_chunk` | Transient `item_started` for the first chunk of a part, then transient `item_delta` (channel `TEXT` or `REASONING`). The record has a place; the events have no `raw_ref` (8.2) |
| `session/update` `user_message_chunk` | None |
| `session/update` `tool_call` | `item_completed`: `tool_call` with the status `PENDING` (8.3) |
| `session/update` `tool_call_update` | 8.3 |
| `session/update` `usage_update` | `usage_updated` with `context_used` = `used` and the current model. The decoder keeps `cost.amount` (12.1) |
| `session/update` of another kind | `raw`, native type `session/update/<sessionUpdate>` |
| `session/request_permission` (agent request) | `approval_requested` (9.3), then `item_updated` for the tool call with `AWAITING_APPROVAL`, then `session_state` `REQUIRES_ACTION` |
| `fs/write_text_file`, `fs/read_text_file` (agent requests) | None |
| another agent request | `raw`, then `notice` (7.6) |
| answer to `session/prompt` | The end of a turn (8.4) |
| error answer to `session/prompt` | The end of a turn with the status `FAILED`, the category `agent` and `error.message` |
| any other | `raw` (4.4 rule 2) |

A notification or a request with a `sessionId` that is not the native session of the chat: `raw`.

### 8.2 Message parts

ACP has no frame that holds a whole message: the text comes only in chunks, and a chunk can be one letter or a paragraph. So the chunks are journaled, and the decoder joins them.

1. A **part** is a run of chunks of one kind (`agent_message_chunk` or `agent_thought_chunk`) with one `messageId`, with no other record of the agent between them except `usage_update`. Its `item_id` is `<messageId>/<n>`: `<n>` counts the parts of the turn from 0. (A thought and the text of one answer share a `messageId`: they are two parts.)
2. The decoder keeps the text of an open part (4.4 rule 6). A text above `ITEM_TEXT_EVENT_MAX_BYTES` keeps its start, and `text_cut` is true.
3. **A part closes** at the next record of the agent that is not one of its chunks and not a `usage_update`, at a `turn` note, and at the note `exit`. Closing gives one stored `item_completed`, before the events of the record that closed it and with the place of that record as its `raw_ref`: `assistant_text` (with the current model) or `reasoning`, with the whole text. A part with an empty text gives none.
4. So a turn that the owner cancelled keeps the text that came (the answer to `session/prompt` closes the part), and a chat that is read again shows the same texts as the live one.
5. A chunk whose `content.type` is not `text` adds nothing to the text, and gives `raw` with the native type `session/update/chunk/<type>`.

### 8.3 Tool calls

| Record | Event |
|---|---|
| `tool_call` | `item_completed` with `item_id` = `toolCallId`, `name` = `title` of this frame (OpenCode puts the name of the tool there: `bash`, `write`), `tool_kind` from `kind`, `input_json` = `rawInput`, the status `PENDING`. A name that starts with `pitwall_` is the hub tool `mcp__pitwall__<the rest>`, with the kind `MCP` (section 14) |
| The first `tool_call_update` of the call with the status `in_progress` | `item_completed` with the status `RUNNING`, `title` = `title` of this frame, `input_json` = `rawInput` (now whole). It is the start of the call for the fold |
| A later `tool_call_update` with `in_progress` | None |
| `tool_call_update` with `completed` or `failed` | `item_completed` with the last status: `DECLINED` when the approval of the call was rejected, else `COMPLETED` or `FAILED`. `output`: the `text` of each entry of `content` of the type `content`, joined with a line end |
| `tool_call_update` for a call that the decoder does not know | The item with the `toolCallId`, an empty name and the kind `OTHER` |

`tool_kind` from the ACP `kind`: `read` is `READ`; `edit`, `delete`, `move` are `EDIT`; `search` is `SEARCH`; `execute` is `EXECUTE`; `fetch` is `FETCH`; every other is `OTHER`. The recordings hold `execute` and `edit`.

### 8.4 The end of a turn

In this order: the open parts close (8.2); every tool call with no last status gets `item_completed` with `CANCELLED`; every pending approval gets `approval_resolved` with `CANCELLED`, by `AGENT`; `usage_updated` with the amounts of the turn (12.1); `turn_completed`; `session_state` `IDLE`.

`turn_completed`: `stopReason` `end_turn` is `COMPLETED`; `cancelled` is `INTERRUPTED`; `max_turn_requests` is `MAX_TURNS` (the program names this reason; no recording holds it); any other (`max_tokens`, `refusal`) is `FAILED` with the category `agent` and the reason as the message. `duration_ms` is the time of this record minus the time of the `turn` note (the agent reports none). `limit` is always false (12.4).

**After a rejected approval OpenCode ends the turn at once, with no text** (recording `permission-deny`): the tool call is `DECLINED`, and the turn is `COMPLETED`. Claude and Codex let the model go on. The decoder does nothing for this, and the app says it on the card (18.3).

## 9. Approvals (card E61, lead)

### 9.1 The rules for every kind

1. A pending approval lives in the state of the decoder and in the session manager (CONTRACTS-3.md section 8). The engine never answers one by itself. No time limit: an agent waits as long as the owner (158 seconds with no answer in a recording, and Codex still waited).
2. `answer_approval` for a pending request writes the note `approval` first, then the answer to the agent. An answer for a request that is not pending answers `done` and changes nothing (CONTRACTS-3.md section 8 rule 4).
3. **Expiry.** When the process ends, every pending approval is `EXPIRED` by `PROCESS_END` (the note `exit`). After a restart of the engine they are all expired. When the turn ends with a request still open, or the agent takes it back, it is `CANCELLED` by `AGENT`.
4. **No input edit.** The answer of Codex is one decision, and the answer of ACP is one option ID: neither can change the input of the tool. `message` of `answer_approval` is read only for a chat with the capability `deny_message`, and ignored for the others.
5. `ApprovalRequested.options` lists the kinds of answer, as in part 3. `ApprovalRequested.choices` is new: when it is not empty, the app shows one button for each choice, in its order, and answers with `choice_id` (9.3). The words of the notes get `deny_and_stop`, and the note `approval` gets the key `choice` (the option ID, or empty).

### 9.2 Codex

`approval_requested`: `request_id` by 4.4 rule 4; `item_id` = `itemId`; `options` = `ALLOW_ONCE`, `DENY`, `DENY_AND_STOP`; no `choices`.

| | Command | File change |
|---|---|---|
| `tool_name` | `shell` | `apply_patch` |
| `title` | As the tool call (6.4) | As the tool call |
| `description` | `reason`, or empty. It is set when the agent asks to leave the sandbox ("May I access the linked Git worktree metadata to stage and commit note.txt?") | `reason`, or empty |
| `input_json` | `{"command":…,"cwd":…}` of the request | `{"changes":[…]}` of the `fileChange` item with the same `itemId`: the request holds no patch |

The answer is `{"id":<id>,"result":{"decision":<d>}}`:

| Decision of the owner | `<d>` | Outcome | What Codex does |
|---|---|---|---|
| `ALLOW_ONCE` | `accept` | `ALLOW_ONCE` | Runs it |
| `DENY` | `decline` | `DENY` | The item completes with `declined`, and the turn goes on |
| `DENY_AND_STOP` | `cancel` | `DENY_AND_STOP` | The turn is interrupted too (schema; no recording) |

`availableDecisions` of the request is not read: `decline` was not in that list, and the agent accepted it (surprise 3). `acceptForSession`, `acceptWithExecpolicyAmendment` and `applyNetworkPolicyAmendment` are not offered: no recording holds one, and the amendments write rules that outlive the chat (section 24, decision 12). Another decision: `INVALID_ARGUMENT`.

### 9.3 ACP

`approval_requested`: `request_id` by 4.4 rule 4; `item_id` = `toolCall.toolCallId`; `tool_name` = the name of the tool call (8.3); `title` = `toolCall.title`; `description` empty; `input_json` = `toolCall.rawInput` (for an edit of OpenCode it holds the path and the diff).

`choices`: one for each entry of `options` of the request, in its order, at most `APPROVAL_CHOICES_MAX`: `id` = `optionId`, `label` = `name`, `kind` from the ACP `kind`: `allow_once` is `ALLOW_ONCE`, `allow_always` is `ALLOW_SESSION`, `reject_once` and `reject_always` are `DENY`. An entry with another kind is left out. `options` = the kinds of the choices, each once.

`answer_approval` with `choice_id`: the ID must be one of the choices of the pending request (`INVALID_ARGUMENT` else). The answer is `{"jsonrpc":"2.0","id":<id>,"result":{"outcome":{"outcome":"selected","optionId":<choice_id>}}}`, and the outcome of the note is the kind of the choice. With no `choice_id`, the engine takes the first choice whose kind is the `decision`; with none of that kind: `INVALID_ARGUMENT`. So a client that knows only the three decisions of part 3 still works.

The option `always` of OpenCode is offered because the agent sends it. No recording holds its answer (section 23).

## 10. A turn, for each kind

| | `claude` (part 3) | `codex` | `acp` |
|---|---|---|---|
| The engine writes, after the note `turn` | A `user` line | `turn/start` (5.3) | `session/prompt` (7.3) |
| `DELIVERED` | The note `turn` | The same | The same |
| A prompt while a turn runs | Waits in the queue of the engine | The same (no `turn/steer`) | The same |
| The turn ends by | `result` | `turn/completed`, or an error answer to `turn/start` | The answer to `session/prompt` |
| `COMPLETED` | `success` | `completed` | `end_turn` |
| `INTERRUPTED` | `error_during_execution` after an interrupt | `interrupted` | `cancelled` |
| `MAX_TURNS` | `error_max_turns` | Never | `max_turn_requests` |
| `FAILED`, category `agent` | Any other | `failed`; an error answer to `turn/start` | Any other reason; an error answer |
| `FAILED`, category `process_exit` | The note `exit` in a turn | The same | The same |
| Interrupt | A `control_request` | `turn/interrupt` with the native turn (5.4) | The pending approvals answered `cancelled`, then `session/cancel` (7.4) |
| No end in `AGENT_INTERRUPT_WAIT` | The process is stopped | The same | The same |
| The tokens of an interrupted request | Not reported | Not reported | All zero: taken as not reported (12.1) |
| After a deny | The model goes on | The model goes on | The turn ends |
| When the queue goes on | CONTRACTS-3.md 7.4 and CONTRACTS-6.md 9.2 | The same four moments | The same |

The session states are those of CONTRACTS-3.md 6.1 for every kind. One addition: the answer to the last step of a handshake gives `IDLE` when no turn is open (6.2, 8.1), because a process of part 5 can start with no prompt (`list_models`, 11.2).

## 11. The model and the effort

`list_models { chat_id }` gives `models { models, efforts, cut }`: each model with `id`, `name` and `is_default`; `efforts` are the efforts of the model that the chat has now (of the default model when `Chat.model` is empty). At most `MODEL_LIST_MAX` models and `MODEL_LIST_BYTES`, `cut` when more. A chat of kind `claude`: `FAILED_PRECONDITION` (it has no capability `model_list`).

### 11.1 Codex

From `model/list` with `{"includeHidden":false}` in a side process (5.9) of the account of the chat. A model: `id` = `model`, `name` = `displayName`, `is_default` = `isDefault`. `efforts`: `supportedReasoningEfforts[].reasoningEffort` of the model of the chat. The engine keeps a list for `MODEL_LIST_FRESH` for each agent and account. A side process that fails: `FAILED_PRECONDITION` with a fixed text, and the cause in the log. A chat whose entry has a model address: the models of the address (17.1), and no efforts.

### 11.2 ACP

From the newest `configOptions` of the chat (7.2): the models are the `options` of the option of the category `model` (`id` = `value`, `name` = `name`, `is_default` false), `efforts` the values of the option of the category `thought_level`, or none. **A chat with no process**: `list_models` starts one (the handshake of 7.2, with no prompt) and answers when it is ready; the process then stops by the idle stop like every other. For a chat with no native session this makes the session (an entry in the owner's OpenCode session list, with no prompt). A start that failed: `FAILED_PRECONDITION` with the text of the notice.

### 11.3 A change

`update_chat` with `model` or `effort` changes the row at once and is sent as `chat_upserted`. It reaches the agent at a turn boundary: for `codex` in the next `turn/start`; for `acp`, with a process that is idle, `session/set_config_option` now (and the effort option is read again from its answer: an effort that the new model does not have is set back to empty in the row), and with a turn that runs, before the next prompt. The app asks `list_models` again when the picker opens and after each `chat_upserted` that changed the model: the efforts depend on the model.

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

**Codex.** The `usage_updated` of the end of a turn has one `ModelUsage`: the model of the turn (the `model` of its `turn/start`, else the model of the session), and each bucket is the sum, over the `thread/tokenUsage/updated` frames of the turn, of the formula of the table on `tokenUsage.last`. `context_window` = `modelContextWindow` of the last one. `tokenUsage.total` is not read: it starts again from 0 in each process. A turn with no such frame (an interrupt before the first request ended) has no entry, and so no row. Item 18 of ARCHITECTURE.md section 17 is closed for Codex: `cachedInputTokens` is inside `inputTokens`, and `reasoningOutputTokens` inside `outputTokens`, in every frame of the recordings. That `cacheWriteInputTokens` is inside `inputTokens` too is an assumption (it was always 0).

**ACP.** One `ModelUsage`: the current model, and the buckets of the table from the `usage` of the answer. **A missing key:** OpenCode leaves `cachedReadTokens`, `cachedWriteTokens` and `thoughtTokens` out when they are 0 (the recordings show it for `cachedReadTokens`; the installed program, read with `strings`, builds the three keys that way and adds all five to `totalTokens`). So the rule, for every ACP agent: when `totalTokens` equals the sum of the keys that are there, each missing key of the three is 0 (the total has no room for it); else a missing key is not set (rule 2). **A turn with the stop reason `cancelled` has no entry**: its usage is all zeros, which means "not reported" (recording `cancel`), and a row of zeros would be a false fact. `context_window` = `size` of the last `usage_update`. `cost_reported_usd`: `cost.amount` of the last `usage_update` of the turn minus the one of the last `usage_update` before the turn, in the same native session (the decoder keeps it across processes; the first one counts from 0; a difference below zero is taken as the value of the frame); only when `cost.currency` is `USD`, else not set. The cost was 0 in every recording, so this rule is a guess (section 23).

The fold (CONTRACTS-3.md section 9, card E35) is unchanged: it reads events, and knows no kind. `usage_turn.agent` and `limit_sample.agent` hold the ID of the agent.

### 12.2 Limit samples from the stream (Codex)

`ratelimit_updated` with the source `event`, for each `account/rateLimits/updated`: one window for each of `rateLimits.primary` and `rateLimits.secondary` that is not null. `id` = `<limitId>:<slot>:<windowDurationMins>`, for example `codex:primary:300` and `codex:secondary:10080` (`limitId` null: `codex`; no duration: the last part is left out). The wire does not name the kind of a window, only its length: so the length is a part of the name. `used_percent` = `usedPercent`. `resets_at_ms` = `resetsAt` times 1,000, or 0. `status`: `limited` when `usedPercent` is 100 or more or `rateLimitReachedType` is not null, else `allowed`. The credits are not a window and are not kept. The frame comes after each model request, and each one is a sample (ARCHITECTURE.md section 21, "Passive").

The standard window (CONTRACTS-6.md 10.2) gets two rows: `codex:<slot>:300` is `session`, `codex:<slot>:10080` is `weekly_all`. Any other name stays native.

### 12.3 The limit probe (Codex)

The rules of CONTRACTS-3.md 17.3 and 17.4 hold, with these words changed: the probe of an account of kind `codex` is a side process (5.9) that sends `{"id":2,"method":"account/rateLimits/read"}`. It makes no model request and adds nothing to a thread. For each entry of `rateLimitsByLimitId` of the answer (or `rateLimits` alone when that key is missing), the two windows as in 12.2: `parse_rate_limits(answer) -> Vec<ProbeWindow>` (card E54). Each window is one row of `limit_sample` with the source `probe`.

- The triggers, the back-off and "one probe at a time for an account, at most one in `PROBE_MIN_INTERVAL`" are unchanged. **The key of that rule is the kind and the account together**: account `a` of Claude and account `a` of Codex are two accounts.
- Never on the process of a chat: one code path with the Claude probe, the same rows, and a journal holds only what belongs to its chat.
- No probe, and no sample at all, for a chat whose entry has a model address, and for every chat of kind `acp`: no windows exist (ARCHITECTURE.md section 21).
- `account/usage/read` (the tokens of each day of the account) is not asked: the ledger of the engine is the record.

### 12.4 The limit rule (CONTRACTS-6.md 9.2)

`TurnCompleted.limit` for `codex` is true when the turn ended `FAILED` **and** either `turn.error.codexErrorInfo`, or the `codexErrorInfo` of an `error` notification of this turn with `willRetry` false, is `usageLimitExceeded`, or the error message holds `usage limit` (no case). Never for `contextWindowExceeded` and `rateLimitExceeded` (a full context, and too many requests in a short time, are no usage limit of the account). No recording holds a limit: the names are those of the schema, and the text is in the program ("You've hit your usage limit"). The journal keeps the frames, so a fix reads every chat again.

With `limit` true, CONTRACTS-6.md 9.2 runs as written, with "the accounts of the organization for `claude`" read as "for the kind of the chat" (13.1), and the change of account of 13.2. For `acp`, and for an entry with a model address, `limit` is never true and no account changes.

### 12.5 Test 15

For each recorded turn of each agent, the sum of the standard buckets of its row equals the agent's own total. `tests/chat/test15.sh` plays the recordings through the engine with the replay agents and reads `usage_turn`; the same numbers are unit tests of the two decoders.

- Codex: the sum of the five buckets = the sum of `tokenUsage.last.totalTokens` of the frames of the turn. For example `deny`: `input_new` 18,084, `cache_read` 17,536, `cache_write` 0, `output` 97, `reasoning` 77, sum 35,794. The turns: `text`, `command-approval`, `deny`, `file-change`, the second turn of `interrupt` (the first has no row), both turns of `resume`, `commit-in-worktree`.
- ACP: the sum of the five buckets = `totalTokens` of the answer. For example `text`: `input_new` 15,112, `cache_read` 1,792, `cache_write` 0, `output` 4, `reasoning` 0, sum 16,908. The turns: every answer of the six recordings except the cancelled one, which has no row.

## 13. Accounts

### 13.1 The account of a chat

`AgentAccount.agent` names a **kind**: `claude`, `codex` or `acp` (the comment of the schema since part 2). The accounts of a chat are those of its organization whose `agent` is the kind of its agent, in their order. `create_chat` and `update_chat` take an account by the rule of CONTRACTS-3.md 3.2 and CONTRACTS-6.md 9.1, for that kind.

| Kind | What an account is | The config folder |
|---|---|---|
| `claude` | CONTRACTS-3.md 3.2 | Alias `a`: `CLAUDE_CONFIG_DIR` not set. `<x>`: `<home>/.claude-<x>` |
| `codex` | One `CODEX_HOME` folder, with its own login (`codex login`), config and session files | Alias `a`: `CODEX_HOME` not set (the default, `<home>/.codex`). `<x>`: `<home>/.codex-<x>`, in `CODEX_HOME` |
| `codex` with a model address | The name of the key: `Chat.account` is `key:<key_env>`, or `a` when the address has no key (rule 6 of ARCHITECTURE.md section 21). `create_chat` sets it; `account` in the command must be empty | As alias `a` |
| `acp` | Always `a`: the agent's own stored login of the host user (for OpenCode: its providers, `opencode auth login`). The provider is a part of the model name (`openrouter/…`), so the ledger shows it. Another account: `NOT_FOUND`. Accounts of the kind `acp` in an organization are not used in part 5 | None |

An account of Codex that is not logged in: the start of a chat fails with what the agent says, and `check_agent` says `LOGGED_OUT` before that (the app asks it when the picker opens, 18.1).

### 13.2 A change of account (Codex)

By hand (CONTRACTS-6.md 9.1) and at a limit (12.4). The three steps of 9.1, with step 2 for Codex: the session file of the thread, `<CODEX_HOME of from>/sessions/<yyyy>/<mm>/<dd>/rollout-<time>-<native_session_id>.jsonl` (found by its name ending, under `sessions/`), is copied to the same relative path under the folder of `to`, as a new file and a rename. Step 3: the process starts under the folder of `to` with `thread/resume`. A resume that the agent then refuses: the notice and the button of 5.5. No recording holds a resume under another account (section 23).

## 14. The tool hub

The hub is the one of CONTRACTS-3.md section 16: `pitwall mcp --chat <chat_id>`, a stdio MCP server that carries lines to the engine. **Each kind gets one entry, named `pitwall`, in the agent's own format, on the command line or on the wire, never in a config file of the owner.**

| Kind | The entry | How the agent names the tool |
|---|---|---|
| `claude` | `--mcp-config` and `--allowedTools` (CONTRACTS-3.md 16.3) | `mcp__pitwall__workspace_info` |
| `codex` | The two `-c mcp_servers.pitwall…` flags of 5.1 | An `mcpToolCall` item with `server` `pitwall`: the decoder names it `mcp__pitwall__workspace_info` (6.4) |
| `acp` | `mcpServers` of `session/new`, `session/resume` and `session/load`: `[{"name":"pitwall","command":"<tool>","args":["--root","<root>","mcp","--chat","<chat_id>"],"env":[]}]` (the stdio form of ACP, for every ACP agent) | OpenCode: `pitwall_workspace_info`; the decoder names it `mcp__pitwall__workspace_info` (8.3) |

So `tool_call.source` is `mcp:pitwall` for every kind (CONTRACTS-3.md decision 14), and the usage dashboard needs no rule for an agent.

**The owner's own MCP servers keep starting, for every kind**, as they do for Claude today: the engine passes no flag that turns them off. A chat has the tools that the same agent has in his terminal. The cost is his: 17 to 27 start notifications for each Codex thread (one of his servers is his computer-use server), and for OpenCode a server that downloads at each start.

**The hub tool with no question.** `workspace_info` only reads. For Claude `--allowedTools` says so. For Codex and OpenCode no recording holds a call of an MCP tool, so it is not known if either asks first (section 23). The hub proof of ARCHITECTURE.md section 19 ("the agent lists the hub tools and calls one of them") is the case `hub` of each contract suite (section 19), and the lead records that scenario for each agent before card E51 and E52 close their tool rows.

## 15. The start instruction

The text is the one of CONTRACTS-3.md section 13, from `start_instruction(project, workspace)`, the same for every kind. Item 22 of ARCHITECTURE.md section 17 is answered here by a way for each kind; none of the three ways below is in a recording, and the case `instruction` of each suite proves it.

1. **Codex:** the field `developerInstructions` of `thread/start` and of `thread/resume`. It adds to the instructions of Codex and of the owner (`baseInstructions` would replace them, and is not sent).
2. **OpenCode (flavor `opencode`):** the engine writes the text to `<root>/state/chats/<chat_id>/instruction.md` (mode 0600) before each start of a process, and names that file in `instructions` of `OPENCODE_CONFIG_CONTENT` (7.1). This is OpenCode's own way: a list of files that it reads as instructions. The installed program joins the `instructions` lists of two config layers (each entry once), so the owner's own list stays. The file is in the folder of the journal, never in the workspace.
3. **A plain ACP agent:** the protocol has no field for it. The first `session/prompt` of each new native session starts with one more text block, before the blocks of the owner: `<pitwall>\n<the text>\n</pitwall>`. The `turn` note and the events hold only the blocks of the owner; the sent record holds what was sent.

## 16. Checkpoints

Checkpoints are made by the engine, not by the agent, so they work the same for every kind: steps 2 and 5 of CONTRACTS-3.md 6.4 run for every turn, with the same refs, rows, notes and limits, and "Restore to here" is `restore_checkpoint` as in part 3. What part 5 adds:

1. `restore_checkpoint` is refused while a turn of a chat of that workspace runs, for every kind (CONTRACTS-3.md 10.7). An agent process that is idle keeps running: Codex and OpenCode read the files again at their next turn.
2. A restore cuts no chat back, for any kind: `thread/rollback`, `thread/revert` and `session/fork` are in no recording (item 21 of ARCHITECTURE.md section 17 stays open). The agent still remembers the turns after the checkpoint, and the line "restored" in the chat says what happened to the files.
3. The git commands of a checkpoint run in the engine, outside the sandbox of Codex. The temporary index is in the git folder of the worktree, which 5.7 makes writable for the agent too: the names `pitwall-index-*`, `pitwall-list-*` and `pitwall-keep-*` are the engine's, and rule 6 of CONTRACTS-3.md section 10 already removes what a crash left.
4. Codex has its own snapshots of a turn (`turn/diff/updated`, its `ghost_snapshot` setting). The engine does not use them.

## 17. The OpenAI-compatible address

### 17.1 What it is

**A setting of one agent entry** (ARCHITECTURE.md section 19: "an OpenAI-compatible endpoint is a setting of an agent that supports it"). The app runs no model loop. `Agent.model_address`:

| Field | Rule |
|---|---|
| `base_url` | `http://` or `https://`, at most `AGENT_URL_MAX_BYTES`, with no user, no password and no query (`INVALID_ARGUMENT`): a key in a URL would be a key in a table |
| `key_env` | Empty, or **the name** of the environment variable that holds the key: `[A-Z_][A-Z0-9_]*`, at most `AGENT_ENV_NAME_MAX` characters |
| `models` | 1 to `AGENT_MODELS_MAX` model names of the service, each at most `EVENT_NAME_MAX_BYTES`. The first is the default of a new chat. A compatible service does not always list its models, so the owner names them |

**Where it is stored:** in the row of the agent, in the table `agent` (section 21), and it is sent to the app in `Agent`. **No key value is in any table, any message, any journal note or any log of the engine.** The key is in one of two places: the environment of the engine (the owner sets the variable where he starts the engine; the agent process inherits it, as it inherits `PATH`), or the agent's own login (`opencode auth login` keeps the keys of OpenCode's providers in its own file). When part 4 builds the protected store, `key_env` can name an entry of it; nothing else of this section changes.

### 17.2 How each kind takes it

- **Codex:** four more flags on the command line of 5.1 and 5.9: `-c model_providers.pitwall.name=<"name of the agent">`, `-c model_providers.pitwall.base_url=<"base_url">`, `-c model_providers.pitwall.env_key=<"key_env">` (left out when empty), `-c model_provider="pitwall"`. The model of a chat is one of `models` (`Chat.model` empty: the first), sent in `thread/start` and `turn/start`.
- **OpenCode:** `provider` of `OPENCODE_CONFIG_CONTENT` (7.1): `{"pitwall":{"npm":"@ai-sdk/openai-compatible","name":<name of the agent>,"options":{"baseURL":<base_url>,"apiKey":"{env:<key_env>}"},"models":{<model>:{}…}}}` (`apiKey` left out when `key_env` is empty). The model of a chat is `pitwall/<model>`, set as every model of ACP (7.2).
- **Claude Code** takes a gateway through its own settings, and a plain ACP agent through its own config: no `model_address`.

A chat of an entry with a model address has no limit windows, no probe and no change of account (12.3, 13.1). Its usage rows are as for the kind. Neither form is in a recording (section 23).

## 18. The app

Owner's rule: no redesign of an existing screen. Part 5 adds a control only where this section names one. Every state that is empty or blocked says what to do, and has a button that does it.

### 18.1 The agent of a new chat (card A37)

The button that makes a chat (part 3) gets a menu, opened by its arrow: one line for each agent of `HostSnapshot.agents`, the built-in ones first, with its name. A click on the button itself makes a chat of the agent that this workspace used last (the app remembers it; the first time: `claude`). When the menu opens, the app asks `check_agent` for each agent with the account that a new chat would get, and a line shows what blocks it:

| State | The line | The button |
|---|---|---|
| `found` false | "<name> is not installed on <host>" | "Check again" (`check_agent`) |
| `login` `LOGGED_OUT` | "<name> is not logged in" | "Log in…" (`open_agent_login`, then the terminal opens, 18.5) |
| `tested` false with a version | "<name> <version>, not tested with Pitwall" (the line still makes a chat) | None |

The header of a chat shows the name of its agent as a chip, before the account chip of CONTRACTS-6.md 9. The chip is a label: the agent of a chat does not change.

### 18.2 Controls by capability (cards A37, A39)

| Control | Shown when |
|---|---|
| The model picker with the list of the engine | `model_list`. It asks `list_models` when it opens. While it waits: a spinner in the menu. When the command fails: the text of the error and "Try again". Without the capability: the picker of part 3 |
| The effort picker | `effort`, and for a chat with `model_list` only the efforts of `list_models`. Without the capability it is not shown |
| The account chip as a menu | `account`. Without it the chip is a label (`a` is shown as the name of the agent's own login, "Own login") |
| The limit lines of the usage sheet for the account | `limits` |
| The text field of a deny | `deny_message` |
| The paperclip, paste and drop | Always: without `images` a picture goes as its path, and the chip of the attachment says "sent as a file path" |

### 18.3 Approval cards and tool cards (card A38)

- A card with `choices`: one button for each, with its label, in its order; the kinds `ALLOW_ONCE` and `ALLOW_SESSION` have the style of "Allow", `DENY` the style of "Deny". A card without: the buttons of `options`, as in part 3, and `DENY_AND_STOP` is a third button, "Deny and stop".
- `description`, when not empty, is shown above the input: it is the reason of the agent ("May I access the linked Git worktree metadata…").
- The input cannot be changed for any agent, as in part 3.
- For a chat of kind `acp`, a small line under the deny button: "This agent ends its turn after a deny."
- A tool card shows the text of the channel `OUTPUT` as it comes, in the place of the output, until `item_completed` replaces it.
- A card whose approval is `EXPIRED` or `CANCELLED` goes away, as in part 3.

### 18.4 The agents sheet (card A40)

A sheet "Agents", from the menu of the app and from the last line of the menu of 18.1 ("Manage agents…"). It lists the entries with name, kind, command, and the status of `check_agent` (found, version, tested, login). For an entry that is not built-in: edit and remove (`remove_agent`; when a chat names it, the button is off and says "Used by <n> chats"). "Add an agent": name, kind (`ACP` or `Codex`), command, variables, and for an entry that can have one, the model address (the address, the name of the key variable, the models). The key field takes a **name**, and the text under it says: "Pitwall never stores a key. Set this variable where the engine starts, or log in with the agent's own command." An empty list cannot happen (three entries are built in).

### 18.5 The login terminal

After `open_agent_login` the app shows the terminal, with a line above it: "Run `codex login` here, then close this tab." (`opencode auth login` for the flavor `opencode`; for a plain ACP agent: "Log in with the agent's own command."). When the tab closes, the app asks `check_agent` again.

### 18.6 Blocked chats (card A41)

A notice of the level `error` of a start that failed is shown as in part 3. Three of them get a button under the notice:

| The cause | The button |
|---|---|
| The agent could not find the session (5.5, 7.5) | "Start a new session" (`update_chat` with `new_session`, after a confirmation that says "The agent will not remember this chat."), then `retry_chat` |
| The model or the effort is not one of the agent's (7.2) | "Choose a model" (opens the picker) |
| The program is not found, or the account is not logged in | "Check again" and "Log in…" of 18.1, then `retry_chat` |

The engine marks these three in the note `notice` with the key `action`: `new_session`, `choose_model`, `check_agent`. The event `notice` gets the same field. Every other notice has none.

**Not in part 5:** the tools panel (part 4), a picker of the mode of OpenCode, slash commands of an ACP agent in the composer.

## 19. Versions, the contract suites, and test 11

### 19.1 Pins

| What | Rule |
|---|---|
| The program | `agent_paths.<agent_id>` of `state/settings.json` (3.4). With no line: the first in the `PATH` |
| The tested version | The constants of section 20. They change only in a commit that also holds the output of the suite on the new version, and for Codex the new `schema/` |
| The auto-update | Not turned off by the engine for Codex and OpenCode: the owner uses both in his terminal too, and one program serves both. `doctor` and the agents sheet say when the version is not the tested one |
| `doctor` | The checks `codex` and `opencode`: found, version, tested, and for Codex the login of each account |

### 19.2 Test 11, in the gate (`tests/chat/test11.sh`, card E63)

No real agent, no cost: the engine on a temp root, with `tests/codex-stream/replay_agent.py` as the program of the agent `codex`. Pass when every line holds:

| Part of test 11 (ARCHITECTURE.md section 16) | What is checked |
|---|---|
| Schema | Every method that `codex/wire.rs` writes is a request or a notification of `schema/ClientRequest.json` or `ClientNotification.json`, and every param key that it writes is a property of that method's params. Every frame of the ten recordings gives no `raw` event, except the kinds that 6.2 lists as `raw` |
| Thread | `text`: the chat has `session_started` with the thread ID, one `assistant_text` "pong", `turn_completed` `COMPLETED`, and the state `IDLE` |
| Approval | `command-approval`: an approval with the three options; `ALLOW_ONCE` writes `{"decision":"accept"}`; the tool call ends `COMPLETED` with the output `42`. `deny`: `DENY` writes `decline`, the call ends `DECLINED`, and the turn goes on to `COMPLETED`. `file-change`: the approval holds the patch of the item |
| Interrupt | `interrupt`: `interrupt_chat` writes `turn/interrupt` with the native turn; the turn is `INTERRUPTED`; the second prompt answers "pong" on the same process |
| Resume | `resume`: after a restart of the engine, the second process gets `thread/resume` with the thread ID and `excludeTurns` true, and the second turn answers "marmalade". The events of the first turn are the same before and after the restart |
| `git commit` in a worktree | `commit-in-worktree`: the `turn/start` that the engine writes holds the policy of 5.7 for a real linked worktree of a temp repository (the four git roots, checked against `git rev-parse`); the approval card holds the reason; `ALLOW_ONCE` ends the turn `COMPLETED` |

The same script with `tests/opencode-acp/replay_agent.py` checks the ACP client: `text`, `permission-allow`, `permission-deny` (the call `DECLINED`, the turn `COMPLETED`, no text), `permission-edit` (the error answer to `fs/write_text_file`), `cancel` (the text that came is kept, 8.2), `load` (process 3: `session/resume`).

### 19.3 The contract suites, never in the gate (cards E63, lead)

`tests/chat/contract-suite-codex.sh [account]` and `tests/chat/contract-suite-acp.sh [agent_id]`, in the form of `tests/chat/contract-suite.sh`: the real agent, through the engine on a temp root, with `CASES=` to run a part. They cost usage (the smallest model of each agent). Run on a new version before its constant changes.

| Case | Codex | ACP (OpenCode) |
|---|---|---|
| `schema` | `generate-json-schema` of the installed version equals `tests/fixtures/codex-stream/schema/`; a difference prints the methods that came and went | The answer to `initialize` has `protocolVersion` 1 and the capabilities of the recording |
| `start` | An answer streams (transient deltas), `IDLE` after | The same |
| `allow`, `deny`, `stop` | The three decisions of 9.2 | Each choice that the agent sends, `always` too |
| `interrupt` | 5.4 | 7.4, also with an approval pending |
| `model` | A change of model and effort between two turns | `session/set_config_option`, and the effort list follows the model |
| `picture` | `localImage`: the agent names the color of an uploaded picture | An image block |
| `resume` | After an engine restart | The same |
| `hub` | The agent lists and calls `workspace_info`; it is recorded if the agent asked first | The same |
| `instruction` | The agent says the branch that the start instruction named | The same |
| `commit` | **With no model:** `command/exec` under the policy of 5.7 commits in a linked worktree, and cannot write `hooks` or `config`. **With a model:** a turn that commits, with no approval | A turn that commits (OpenCode has no sandbox) |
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
| `AGENT_ENV_NAME_MAX` | 128 characters | The name of a variable, and `key_env` |
| `AGENT_ENV_VALUE_MAX_BYTES` | 4,096 | The value of a variable |
| `AGENT_URL_MAX_BYTES` | 2,048 | `base_url` |
| `AGENT_MODELS_MAX` | 100 | Models of one model address |
| `AGENT_STATUS_WAIT` | 10 seconds | For `--version`, and for `login status` |
| `AGENT_STATUS_FRESH` | 60 seconds | A status of `check_agent` is kept this long |
| `MODEL_LIST_MAX` | 2,000 | Models of one `list_models` (OpenCode sent 401) |
| `MODEL_LIST_BYTES` | 524,288 | Encoded models of one `list_models` |
| `MODEL_LIST_FRESH` | 3,600 seconds | A model list of Codex is kept this long for an agent and account |
| `APPROVAL_CHOICES_MAX` | 8 | Choices of one approval. The label and the ID are cut at `EVENT_NAME_MAX_BYTES` |
| `CODEX_TESTED_VERSION` | `0.153.4` | 3.4 |
| `OPENCODE_TESTED_VERSION` | `1.18.28` | 3.4 |
| `ACP_PROTOCOL_VERSION` | 1 | 3.4 |
| `decoder_version(Codex)` | 1 | 4.4 |
| `decoder_version(Acp)` | 1 | 4.4 |
| The three built-in entries | `claude`, `codex`, `opencode` | 3.2 |
| The capability names | `images`, `model_list`, `effort`, `deny_message`, `account`, `limits` | 3.6 |

No new time limit exists for a turn or for an approval: a `session/prompt` is open for the whole turn, and an approval waits for the owner.

## 21. The store and the paths

Migration `0004_part5.sql`. `SCHEMA_VERSION` becomes 4.

```
agent    agent_id PK, kind (claude | codex | acp), flavor, name, command (JSON list),
         env (JSON list of [name, value]), base_url, key_env, models (JSON list),
         built_in, position, created_ms
chat     + capabilities TEXT NOT NULL DEFAULT '[]'        (JSON list of names)
```

1. `base_url` empty: no model address. No column holds a key.
2. `chat.agent` (part 3) holds an `agent_id`. It has no foreign key: `remove_agent` refuses an entry that a chat names, and a store from a backup can hold a chat of an entry that is gone: such a chat opens and reads, and a start of its process fails with "This chat's agent is not in the list of agents."
3. A row of part 3 gets `capabilities` at the first start of the engine after the migration: the list of 3.6 for `claude`.
4. The usage tables are unchanged. `limit_sample.agent` and `usage_turn.agent` already exist.

Paths, added to CONTRACTS-3.md section 13:

```
<root>/state/chats/<chat_id>/instruction.md      the start instruction of an OpenCode chat (section 15). Mode 0600
<root>/state/settings.json                        also: "agent_paths": {"<agent_id>": "<absolute path>"}. Optional
<root>/state/probe/                               also the folder of a side process (5.9)
```

The journal looks only at the files of the folder of a chat whose name ends with `.seg` (`engine/agent/src/journal.rs`: "every other file is not looked at"), so `instruction.md` beside the segments changes nothing for it. `pitwall purge --chat` removes the folder, and the file with it.

## 22. What changes in the older contracts and the architecture

| Where | Change |
|---|---|
| CONTRACTS-3.md section 1 | "Agent process": one process of the agent of the chat, of any kind. "Decoder": one for each kind (3.7). "Turn": ends by the frame of its kind (section 10) |
| CONTRACTS-3.md 2.2 rule 7 | What is not journaled is decided by `journaled(kind, …)` (4.2) |
| CONTRACTS-3.md 3.1 | `Chat.agent` is the ID of an agent entry. `Chat.capabilities` is new. `chat_upserted` is also sent when `capabilities` changes |
| CONTRACTS-3.md 3.2 | The config folder of an account, for each kind (13.1) |
| CONTRACTS-3.md section 4 | The note `approval` gets `choice`; the outcome word `deny_and_stop`; the note `notice` gets `action` (18.6) |
| CONTRACTS-3.md 5.1 rule 6 | `DECODER_VERSION` is one number for each kind (4.4). The state of a decoder of part 5 can hold content while a turn is open (4.4 rule 6) |
| CONTRACTS-3.md 5.3, 5.5 | `DeltaChannel.OUTPUT`: a client adds it to the output of a tool call as it adds text, and `item_completed` replaces it |
| CONTRACTS-3.md 6.1 | `IDLE` also after a handshake with no open turn (section 10) |
| CONTRACTS-3.md 6.2, 6.3 | They describe the kind `claude`. Sections 5 and 7 are the same for `codex` and `acp` |
| CONTRACTS-3.md section 8 | `choices`, `choice_id`, `DENY_AND_STOP`; `message` is read only with `deny_message` (section 9) |
| CONTRACTS-3.md 11.1 | `create_chat` gets `agent`; `update_chat` gets `new_session`; a model change of `codex` and `acp` (11.3) |
| CONTRACTS-3.md 16.3 | One hub entry for each kind (section 14) |
| CONTRACTS-3.md 17.3 rule 2 | The key of a probe is the kind and the account (12.3). The probe of `codex` is a side process |
| CONTRACTS-3.md decision 14 | Holds for every kind: the decoders name a hub tool `mcp__pitwall__<tool>` |
| CONTRACTS-6.md 9.1, 9.2 | "For `claude`" becomes "for the kind of the chat"; step 2 for Codex (13.2); never for `acp` and for a model address |
| CONTRACTS-6.md 10.2 | Two rows of the standard window table for Codex (12.2) |
| ARCHITECTURE.md 7.2, Codex | The trap is wider than "a linked worktree": `git commit` fails in a main checkout too. The engine asks for a policy with the git folders (5.7) |
| ARCHITECTURE.md 7.2, `AgentSession` | `setMode`, `compact`, `fork` are not built in part 5 for any new kind |
| ARCHITECTURE.md section 17 | Item 18 is closed for Codex (12.1); its OpenCode half is replaced by the facts of 12.1. Item 22 has a way for each kind, not yet proven (section 15) |
| ARCHITECTURE.md section 19, registry | The entry also has `flavor` and `built_in`; the model address is a structured field (17.1). "`codex mcp` or config" and "`opencode mcp` or config" become the `-c` flags and `mcpServers` of the wire: no config file of the owner is written |
| ARCHITECTURE.md section 21, the table | Replaced by 12.1 |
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
| 8 | Section 19: each agent gets the hub "through its own MCP setting: … `codex mcp` or config, `opencode mcp` or config" | Both take it with no file: `-c` flags, and `mcpServers` of ACP (the second is in the protocol and was sent empty in the recordings) | Section 14 |
| 9 | Section 19: the model of an ACP agent is implied to be a start setting | Model and effort are config options of the session, the effort list depends on the model, and the list has 401 models | Section 11 |
| 10 | Section 21: usage totals of an agent are for a turn or a session | Codex reports for each model request; an interrupted request reports nothing; ACP reports zeros for a cancelled turn, and for a turn with a tool call probably only its last request | 12.1, and below |
| 11 | Section 16, test 14: "`account/rateLimits/read` returns both Codex windows" | It does, with no model request, in a process with no thread | 12.3 |
| 12 | Section 8: status comes from `codex login status` | Not recorded. The handshake holds nothing of the account; `account/read` gives the email and the plan | 3.5 |

**Not proven by any recording.** Each has a case in a suite of 19.3, or a first step of a card.

1. `writableRoots` with the git folders lets a commit through, and keeps `hooks` and `config` read-only (5.7 rule 7: the first step of card E62, with no model).
2. `developerInstructions`; `instructions` of `OPENCODE_CONFIG_CONTENT` (that it adds to the owner's list is read in the program, not seen in a run) (section 15).
3. A call of a hub tool by Codex and by OpenCode: the item form (`mcpToolCall` is from the schema), the name that OpenCode gives the tool, and if either agent asks first (section 14). `mcpServers` of `session/new` with an entry.
4. The decision `cancel`, the option `always`, and the ACP outcome `cancelled` (9.2, 9.3, 7.4).
5. `localImage` of Codex and an image block of ACP (5.3, 7.3).
6. What Codex and OpenCode do with the error `-32601` to one of their requests, most of all OpenCode with `fs/write_text_file` (5.8, 7.6). If OpenCode fails the edit, the fallback is a `null` result for that one method, with the file never written by the engine.
7. A turn that ends `failed`, the `error` notification, and a real usage limit of Codex (6.2, 12.4).
8. The value of `cost` of ACP (a turn or a running total), and if `usage` of a turn with several model requests is the whole turn. `cachedWriteTokens` and `thoughtTokens` are known from the program only. With a free model both were 0 or looked like the last request. Until the case `usage` runs with a paid model, an OpenCode row can be too low, and the dashboard cannot know.
9. That `cacheWriteInputTokens` is inside `inputTokens` (12.1).
10. A resume with another model, with no model, and under another `CODEX_HOME` with a copied session file (5.6, 13.2).
11. `codex login status`: its exit status when logged out (3.5).
12. The two forms of a model address (17.2).
13. The text of an interrupted Codex message is lost (6.3). The way to keep it: `thread/items/list` after an interrupt, which needs a recording first.
14. The memory of one `codex app-server` and one `opencode acp` process, and so if `AGENT_PROCESSES_MAX` 20 is right for a mix of kinds.
15. A second ACP agent. Every rule of sections 7 and 8 was seen with OpenCode only.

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
| 8 | Codex: a commit works without an approval, by a policy that makes four git folders writable and keeps `hooks` and `config` read-only; the approval path stays as the second way | The owner must not click for every commit. A writable `hooks` folder is a way out of the sandbox. **Owner question:** "should a Codex chat ask before each commit?" Default: no |
| 9 | The engine sends `on-request` and its own sandbox policy for every Codex chat, whatever the owner's `config.toml` says | An approval must be answerable in the app, and test 11 can pin one policy only. A chat with `never` and a read-only sandbox could neither commit nor ask. **Owner question:** "use my own Codex approval settings in a chat?" Default: no; full access for an organization is the tool profile of part 4 |
| 10 | OpenCode asks before a command and before an edit (`permission` in `OPENCODE_CONFIG_CONTENT`) | Its default allows everything with no question, on a host where no one watches. The other two agents ask. **Owner question:** "should OpenCode ask?" Default: yes |
| 11 | The owner's own MCP servers, plugins and skills keep starting for every agent; his `notify` program of Codex is turned off in a chat | The rule of part 3 for Claude: a chat has his setup. The app notifies by itself, and his program would notify twice. **Owner question:** "start my own MCP servers in Codex and OpenCode chats?" Default: yes |
| 12 | Codex: allow once, deny, deny and stop. Not "for this session" and no amendment | Decision 17 of part 3: no recording holds them, and an amendment writes a rule that outlives the chat |
| 13 | ACP: the choices are the ones that the agent sends, `always` too | The answer has the same form for every option ID, so nothing new is built. The agent knows its own options. A second ACP agent will have others |
| 14 | The limit probe and the model list of Codex run in a side process, never in the process of a chat | One path with the Claude probe; an account with no chat can be asked; nothing that is not of the chat enters its journal. 2.5 seconds, no thread, no MCP server |
| 15 | A window of Codex is named with its length (`codex:primary:300`) | The wire does not name the kind. Rule 5 of section 21 keeps native names, and the dashboard needs the length to map it |
| 16 | No Rust types are generated from the Codex schema | Rule 4 of AGENTS.md: no new dependency. The engine uses 12 of 190 messages, and the decoder reads JSON values as the Claude decoder does. The schema is a test input (19.2, 19.3). This changes one line of IMPLEMENTATION.md section 13 |
| 17 | A resume that the agent refuses never becomes a new session by itself; the owner presses "Start a new session" | The agent would answer with no memory, and the owner would not know why |
| 18 | The start instruction: `developerInstructions` for Codex, an instructions file named in the environment for OpenCode, a first text block for a plain ACP agent | Each is the agent's own way. ACP has no field. No file of the owner and no file of the workspace is written |
| 19 | The model address is a field of an agent entry. A key is never stored: its variable is named, and its value is in the environment of the engine or in the agent's own login | "No table holds a token or a key value" (section 21, rule 6). The protected store is part 4. **Owner question:** "where do I put the key of a compatible service before part 4?" Default: the environment of the engine |
| 20 | An ACP agent has one account, `a`; no change of account and no limit rule for it | No limit windows exist, and OpenCode keeps one login store for the host user. Its provider is in the model name |
| 21 | `check_agent` reports the login only for Codex | `codex login status` is the vendor's command. For Claude nothing changes in part 5; for ACP the protocol does not say it before a prompt fails |
| 22 | The mode of OpenCode, slash commands of an ACP agent, fork, rewind and compact are not in part 5 | No screen of the app asks for them (the owner's rule: no redesign), and none is recorded |
| 23 | The engine does not turn off the auto-update of Codex and OpenCode; it shows when a version is not the tested one | One program serves the owner's terminal and the chats. A second pinned copy of each is an install job, not a contract |
| 24 | `list_models` of an ACP chat with no process starts one | ACP gives the models only inside a session. The other way, a list made from `opencode models`, would be a rule for one agent |

## 25. The cards

Recordings that the lead adds first, because a card below needs them (each is one or two model turns with the smallest model, with `tests/codex-stream/record.py`): Codex `hub`, `picture`, `instruction`, and `git-sandbox` again with the policy of 5.7 (no model); OpenCode `hub`, `instruction`, `picture`. A card whose rule is marked (schema) or "not proven" gets its fixture from these, and the rule is fixed in this file before the card is cut.

| ID | Card | Writer | Needs |
|---|---|---|---|
| S5 | The skeleton: the schema change, migration 0004, `decode.rs` (the seam of 3.7), `notes_events.rs` moved out of the Claude decoder, the limits, the signature files, the acceptance tests (failing), the session manager made to hold an `AnyDecoder` | Lead | Part 6 merged |
| E50 | `rpc.rs`: `shape`, the four builders, `id_text` (4.3). Tests: every line of both `sent` files is rebuilt byte for byte | Builder | S5 |
| E51 | The Codex decoder (section 6, 4.4, 9.2, 12.1, 12.2, 12.4). Tests: the ten recordings, the numbers of 12.5 | Builder | S5, E50 |
| E52 | The ACP decoder (section 8, 4.4, 9.3, 12.1). Tests: the six recordings, the numbers of 12.5 | Builder | S5, E50 |
| E53 | `codex/wire.rs`: the arguments of 5.1 and 5.9, the lines of 5.2 to 5.5, the answers of 9.2. Not the sandbox policy. Tests: the `sent` files | Builder; the lead reviews every flag and variable | E50 |
| E54 | `codex/side.rs`: `parse_rate_limits` (12.3) and `parse_models` (11.1), pure, from the recording `limits` | Builder | S5 |
| E55 | `acp/wire.rs`: the lines of 7.2 to 7.5, the answers of 9.3 and 7.6, `opencode_config(…)` (7.1, 17.2), `config_options` to `models` (11.2). Tests: the `sent` files | Builder; the lead reviews every variable | E50 |
| E56 | The registry: `store/src/agents.rs`, `upsert_agent`, `remove_agent`, the built-in entries, every check of 3.1 and 17.1 | Builder | S5 |
| E57 | `check_agent` (3.5): found, version, tested, login, the kept status | Builder; the lead reviews the environment of each process | E56 |
| E58 | `open_agent_login` (3.5), and the `doctor` checks `codex` and `opencode` (19.1) | Builder; the lead reviews the environment of the terminal | E57 |
| E59 | The Codex conversation and process: handshake, prompt, interrupt, resume, `new_session`, the other requests, the side process, the probe wiring | Lead, then a checker | E51, E53, E54 |
| E60 | The ACP conversation and process: handshake, config options, prompt, cancel, resume, `list_models`, the instruction file | Lead, then a checker | E52, E55 |
| E61 | Approvals for three kinds (`choices`, `DENY_AND_STOP`), `create_chat` with `agent`, capabilities, the account rules of section 13, the limit rule wiring of 12.4 | Lead, then a checker | E59, E60 |
| E62 | The sandbox policy of 5.7: its first step with no model, `sandbox_policy(…)`, the fallback | Lead | S5 |
| E63 | `tests/chat/test11.sh`, `tests/chat/test15.sh`, the two contract suites, the recordings above | Lead | E59 to E62 |
| A37 | The agent menu of a new chat, the agent chip, the blocked lines of 18.1; `AgentChoices` in `PitwallKit` (pure) | Builder | S5 |
| A38 | Approval cards with choices and "Deny and stop", the reason, the `OUTPUT` channel in a tool card; `ChatStore` rules | Builder | S5 |
| A39 | The model and effort pickers from `list_models`, by capability (18.2) | Builder | S5 |
| A40 | The agents sheet: list, status, add, edit, remove, the model address | Builder | S5 |
| A41 | The three buttons under a blocked chat (18.6), the login terminal line (18.5) | Builder | S5 |
| A42 | The wiring of part 5 in the window, the fixture mode with one Codex chat and one OpenCode chat | Lead | A37 to A41 |

A builder card is defined by its section here, its signature file and its recordings: no builder runs a real agent. The lead runs the suites.
