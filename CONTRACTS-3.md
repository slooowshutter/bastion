# Pitwall: contracts of part 3

Date: 12 Nov 2026. Part 3 is the chat screen: the engine runs `claude` in stream mode for each chat, and the app shows the chat (IMPLEMENTATION.md section 12, ARCHITECTURE.md sections 7.2, 8, 21, 22.3 and 22.4). This file, `proto/`, `engine/migrations/`, the signature files and the acceptance tests are the contracts of part 3. They rank as `CONTRACTS.md` and `CONTRACTS-2.md` do, and every rule of those two still holds unless a line here says that it changes.

Only the lead changes this file, in a commit of its own. A builder reads the sections that its card names. Every number that code needs is in section 12. Section 14 lists what the lead decided here.

What this file is built on: the frames that `claude` 2.1.322 printed in test D1 (`tests/fixtures/claude-stream/`, seven scenarios) and the result of the limit probe (`tests/fixtures/limit-probe/results.json`). A frame kind that no fixture holds has no rule here: it becomes a `raw` event (section 5.9) until a fixture exists.

This version covers P3.1 to P3.6. The tool hub (P3.7), the upload of attachments (P3.8) and the views of the app (P3.9) get their sections when their step starts. Section 13 says what is reserved for them.

## 1. Words

| Word | Meaning |
|---|---|
| Chat | One conversation with one agent in one workspace. It has a journal and at most one agent process |
| Agent process | One `claude` process in stream mode. It reads lines on stdin and prints lines on stdout |
| Frame | One line of JSON that the agent process printed, or that the engine wrote to it |
| Record | One entry of the journal: a frame, or a note of the engine, with its source and its time |
| Journal | The records of one chat, in segment files. It is the only copy of what the engine knows of a chat |
| Event | What the engine derives from records for the app: `AgentEvent` of the schema |
| Stored event | An event that has a sequence number. It can be derived again from the journal |
| Transient event | An event with `seq` 0: a part of an answer that is still streaming. It is never derived again |
| Decoder | The pure code that turns records into events. One for each agent kind. Part 3 has the one for Claude |
| Turn | From the moment the engine gives one prompt to the agent, to the `result` frame of the agent |
| Prompt | What the owner sends: text and attachments. It has a `prompt_id` that the client makes |
| Approval | A question of the agent that waits for the owner: may it use this tool with this input |
| Checkpoint | A commit that no branch points at, with the files of a workspace at one moment (section 10) |
| Account | A row of `agent_account` (part 2): an alias, for example `a`. It stands for one config folder of the agent |

## 2. The journal (card E33)

### 2.1 Files

```
<root>/state/chats/<chat_id>/        mode 0700
  000001.seg                         mode 0600. The first segment
  000002.seg
```

A segment is a sequence of records with no header. One record:

```
offset  size  field
0       4     length N of the payload, u32 little endian
4       1     source: 1 agent (a line of stdout), 2 sent (a line that the engine wrote to stdin), 3 engine (a note of the engine, section 4)
5       8     time, milliseconds since 1970 on the clock of the host, u64 little endian
13      4     CRC-32 (IEEE 802.3, the one of zlib) of the bytes 4 to 12 and of the payload, u32 little endian
17      N     the payload: one frame with no line end, or one note. UTF-8 JSON
```

`JOURNAL_RECORD_HEAD` is 17. A payload is 1 to `JOURNAL_RECORD_MAX_BYTES` bytes.

### 2.2 Rules

1. A record is written with one `write` call, at the end of the newest segment. Before the write, when the newest segment holds `JOURNAL_SEGMENT_MAX_BYTES` or more, the journal starts the next segment. So a segment can pass the limit by one record, and a record is never split.
2. `append` returns the place of the record: `RecordRef { segment, offset }`. `segment` starts at 1. `offset` is the offset of the record head in its segment.
3. `append` does not call `fsync`. `sync` does, for the newest segment and, when a segment was made since the last `sync`, for the folder. The session manager calls `sync` before it answers `send_prompt` and at each turn end (section 6).
4. **Open.** The journal reads the newest segment from its start. At the first record that is short, has a length of 0 or above the limit, or has a wrong CRC, it cuts the file at the start of that record and logs a warning with the count of bytes that it cut. Older segments are not checked at open. A folder that does not exist is made. A segment file with another name form is `Corrupt`.
5. **Read.** `read(from)` gives every record from `from` to the end, in order, across segments. A wrong record in an older segment ends the read with `Corrupt`, and names the segment and the offset. `read` never changes a file.
6. One process writes a journal. The engine opens a journal one time. A second `open` of the same folder in one process is a fault of the caller and is not detected.
7. What is not journaled: the `stream_event` frames of Claude (the partial parts of an answer). The caller decides that, the journal does not look into a payload.
8. The journal has no delete. `pitwall purge --chat` (not in this version) removes the folder of a chat.

### 2.3 The index

The table `chat_turn` (section 9) holds, for each turn, the place of its first record and the state of the decoder there. It is all that the engine needs to read a chat from a turn on. The journal itself keeps no index: a segment is read from a known offset.

## 3. Data

### 3.1 Chat

The table `chat` (section 9) and the message `Chat` of the schema.

| Field | Rule |
|---|---|
| `chat_id` | UUID v4, made by the engine |
| `workspace_id` | The workspace. Never changes |
| `agent` | `claude` in part 3 |
| `account` | The alias of the account, for example `a` |
| `title` | 0 to 120 characters. Empty until the first prompt: then the first line of that prompt, cut at `CHAT_TITLE_MAX` characters. The owner can change it with `update_chat` |
| `model`, `effort` | What the owner chose. Empty: the default of the agent. Sent to the agent at each start of a process |
| `native_session_id` | The session ID of the agent, from its `init` frame. Empty until the first one |
| `state` | `SessionState`, section 6.1 |
| `last_seq` | The sequence number of the newest stored event |
| `pending_approvals` | How many approvals wait |
| `created_ms`, `active_ms` | `active_ms` is the time of the newest record |

The chats are a part of the `host` stream: `HostSnapshot.chats`, and the events `chat_upserted` and `chat_removed`. `chat_upserted` is sent when `state`, `title`, `model`, `effort`, `account` or `pending_approvals` changes, and not for each event of the chat.

### 3.2 The account of a chat

A chat runs under one account at a time. The config folder of an account of the agent `claude` comes from its alias: the alias `a` is the default folder of the agent, and the process then runs with `CLAUDE_CONFIG_DIR` **not set** (test D4: with the variable set to the default path, the process is not logged in). Any other alias `<x>` is `<home>/.claude-<x>`, given in `CLAUDE_CONFIG_DIR`. `create_chat` with no account takes the first account of the organization of the project with the agent `claude`. With no such account it takes the alias `a`. The change of the account at a limit is part 4.

## 4. Notes of the engine

A record with the source 3 holds one JSON object that the engine made. Its key `pitwall` names the kind. The decoder reads these as it reads frames, so that every stored event comes from the journal.

| `pitwall` | Other keys | Written when |
|---|---|---|
| `prompt` | `prompt_id`, `blocks` (section 7.2), `model`, `effort` | `send_prompt` is accepted |
| `turn` | `turn_id`, `prompt_id` | Just before the engine writes the user frame of that prompt to the agent |
| `process` | `pid`, `version`, `resume` (true or false), `account` | An agent process started |
| `exit` | `code` (a number or null), `signal` (a name or null), `reason` | The agent process ended. `reason`: `stopped`, `crashed`, `idle`, `engine_stop` |
| `approval` | `request_id`, `outcome`, `by` | An approval was answered or ended (section 8) |
| `cancel` | `prompt_id` | A prompt left the queue before a turn (section 7.4) |
| `checkpoint` | `n`, `kind`, `turn_id` | A checkpoint was made (section 10) |
| `restore` | `n`, `saved_as` | The files were restored to checkpoint `n` |

## 5. Events and the Claude decoder (card E34)

### 5.1 The decoder

```
Decoder::new() -> Decoder
Decoder::from_state(&str) -> Result<Decoder, DecodeError>     the text that `state` gave
decoder.state() -> String                                     JSON. Small: no content of the chat
decoder.push(source, ts_ms, payload, at: Option<RecordRef>) -> Vec<pb::AgentEvent>
```

1. `push` never fails and never panics, for any bytes. A payload that is not a JSON object gives one `raw` event with the native type `not_json`.
2. It is pure: the same records in the same order give the same events. It reads no clock and no file.
3. The decoder sets every field of an event except `seq`. The caller numbers the stored events: each event with `stored` true gets the next number of the chat, in the order of the returned list.
4. `at` is the place of the record in the journal, or `None` for a frame that is not journaled. It goes into `raw_ref` of each event of that record. An event of a record with no place is transient.
5. `state` and `from_state` round trip: a decoder made from the state behaves as the one that gave it. The state holds: the session ID, the open turn, the totals of the process for the usage difference (5.7), the count of blocks seen for each open message, the open tool calls, the pending approvals. `DECODER_VERSION` is a number in the code of the decoder. It changes when the same records can give other stored events.

### 5.2 Envelope

Every `AgentEvent` has: `seq` (0 for a transient event), `ts_ms` (the time of its record), `turn_id` (empty outside a turn), `item_id` (empty when the event is not about an item), `raw_ref`, and one body.

**Turn.** A `turn` note opens a turn with its `turn_id`. A `result` frame closes it. An agent frame that belongs to a turn while none is open (the agent began by itself) opens a turn with the ID `auto-<uuid of that frame>`, or `auto-<n>` with a count when the frame has no `uuid`.

**Item IDs.** A tool call: the `id` of its `tool_use` block. A text block or a thinking block: `<message id>/<index>`, where the index is the place of the block in its message, from 0. The prompt of the owner: `prompt-<prompt_id>`.

### 5.3 Records to events, in the order of the fixtures

| Record | Events |
|---|---|
| note `prompt` | `prompt` with the state `ACCEPTED`, and `item_completed` with a `user_message` item (`prompt-<prompt_id>`, the blocks). Both stored, outside a turn |
| note `turn` | `turn_started` (stored), then `prompt` with the state `DELIVERED` (stored) |
| note `cancel` | `prompt` with the state `CANCELLED` (stored) |
| note `process` | `session_state` `STARTING` (stored). The totals of 5.7 go back to zero |
| sent: a `user` frame, a `control_request`, a `control_response` | None. The notes carry what matters |
| `control_response` to `initialize` | None |
| `control_response`, another one | None for `success`. For `error`: `notice` with the level `error` and the text of the frame (stored) |
| `system` `init` | `session_started` (stored): the session ID, the version, the model, the permission mode, the tools, the slash commands, the capabilities. `cwd` is not set by the decoder: a path of the host never goes into an event, and the session manager sets it to the path relative to the folder of the workspace. Sent for each `init` frame: Claude prints one for each turn, and after a model change it carries the new model |
| `system` `session_state_changed` | `session_state` (stored): `running` is `RUNNING`, `idle` is `IDLE`, `requires_action` is `REQUIRES_ACTION`. Another text: `raw` |
| `system` `status` | None |
| `system` `thinking_tokens` | Transient `item_delta` on the open thinking item, channel `REASONING`, with no text and `estimated_tokens` |
| `system`, another subtype | `raw` |
| `stream_event` `content_block_start` | Transient `item_started`: a `text` block is an `assistant_text` item, `thinking` is `reasoning`, `tool_use` is `tool_call` with the name and the status `PENDING` |
| `stream_event` `content_block_delta` | Transient `item_delta`: `text_delta` on the channel `TEXT`, `thinking_delta` on `REASONING`, `input_json_delta` on `ARGS`. Another delta kind: none |
| `stream_event`, another kind | None |
| `assistant` | For each block of `message.content`: `item_completed` (stored) with the whole item. A `text` block: `assistant_text` with the text and the model. `thinking`: `reasoning` with the text (empty when the frame has none) and `redacted` false; `redacted_thinking`: `reasoning` with `redacted` true. `tool_use`: `tool_call` with the name, the input as JSON text, and the status `RUNNING`. Then `usage_updated` (stored) with the context size of that message (5.7). A message with the model `<synthetic>` gives `notice` with the level `info` and its text, and no item |
| `control_request` `can_use_tool` | `approval_requested` (stored), section 8. The tool call item of its `tool_use_id` gets the status `AWAITING_APPROVAL`: one `item_updated` (stored) |
| `control_request`, another subtype | `raw` |
| `user` with `tool_result` blocks | For each block: `item_completed` (stored) for the tool call of its `tool_use_id`: the status `COMPLETED`, or `FAILED` when `is_error` is true, or `DECLINED` when the approval of that call was denied. `output` is the text of the result (text blocks joined with a line end), cut at `TOOL_OUTPUT_EVENT_MAX_BYTES` with `output_cut` true |
| `user`, another one (an echo of a prompt, a text of the agent to itself) | None when its `uuid` is known from a `turn` note. Else `item_completed` with a `user_message` item and `synthetic` true (stored) |
| `rate_limit_event` | `ratelimit_updated` (stored), 5.8 |
| `result` | `usage_updated` with the amounts of the turn (5.7), then `turn_completed` (both stored). Status: the subtype `success` is `COMPLETED`; `error_during_execution` with the `terminal_reason` `aborted_streaming` or `aborted_tools`, or after an interrupt that the engine sent in this turn, is `INTERRUPTED`; `error_max_turns` is `MAX_TURNS`; any other is `FAILED` with the error text of the frame. Every tool call of the turn that is still open gets `item_completed` with the status `CANCELLED` first |
| note `approval` | `approval_resolved` (stored) |
| note `exit` | Every pending approval: `approval_resolved` with the outcome `EXPIRED`, by `PROCESS_END`. An open turn: `turn_completed` with the status `FAILED` and the error category `process_exit`. Then `session_exited` and `session_state` `EXITED` (all stored) |
| note `checkpoint`, `restore` | `checkpoint` (stored): the number, the kind, and for a restore `restored` true |
| A record of any other form | `raw` (stored when it has a place), with `native_type` = `<type>` or `<type>/<subtype>`. Unknown keys of a known frame are ignored |

A `control_request` with the subtype `interrupt` that the engine sent: the decoder remembers it until the `result`, for the status above.

### 5.4 Items

`Item` of the schema: `item_id`, `kind`, and the fields of its kind.

| Kind | Fields |
|---|---|
| `user_message` | `blocks` (text, attachment), `synthetic` |
| `assistant_text` | `text`, `model` |
| `reasoning` | `text`, `redacted`, `estimated_tokens` |
| `tool_call` | `name`, `tool_kind`, `title`, `input_json`, `status`, `output`, `output_cut`, `parent_item_id` (the tool call of a sub-agent that made it: `parent_tool_use_id` of the frame) |

`tool_kind` for Claude: `Read`, `NotebookRead` are `READ`; `Write`, `Edit`, `MultiEdit`, `NotebookEdit` are `EDIT`; `Glob`, `Grep`, `ToolSearch` are `SEARCH`; `Bash`, `BashOutput`, `KillShell` are `EXECUTE`; `WebFetch`, `WebSearch` are `FETCH`; `Task`, `Agent` are `AGENT`; `AskUserQuestion` is `QUESTION`; `ExitPlanMode` is `PLAN_EXIT`; a name that starts with `mcp__` is `MCP`; every other name is `OTHER`.

`title`: for a tool with a `file_path` in its input, the last part of that path; for `Bash`, the `description` of the input, else the first line of `command` cut at 80 characters; else empty.

### 5.5 Transient and stored: what a client does

A client keeps items by `item_id`. `item_started` adds an item. `item_delta` adds text to it. `item_updated` and `item_completed` replace it. An `item_completed` for an item that the client never saw adds it. So a client that reads only stored events shows the same chat as one that also saw the transient ones.

### 5.6 Sizes

An event of the `session:` stream is at most `SESSION_EVENT_MAX_BYTES` when encoded. The decoder cuts the three texts that can be long: `output` of a tool call (5.3), `input_json` (at `TOOL_INPUT_EVENT_MAX_BYTES`: the JSON is then replaced by the text `{"cut":true}` and `input_cut` is true), and the text of an image block (never sent: an attachment block holds a path, not the picture). The journal keeps everything.

### 5.7 Usage (ARCHITECTURE.md section 21)

- `usage_updated` after an `assistant` frame: `context_used` = `input_tokens` + `cache_read_input_tokens` + `cache_creation_input_tokens` of `message.usage`, and `model`. No turn amounts.
- `usage_updated` after a `result`: for each model of `modelUsage`, one `ModelUsage`: `input_new`, `cache_read`, `cache_write`, `output`, and `cost_reported_usd`. Each is the value of the frame **minus the value of the `result` before it in the same process**: `modelUsage` and `total_cost_usd` are totals of the process (rule 3 of section 21). The first `result` after a `process` note counts from zero. A difference below zero (the agent started its count again) is taken as the value of the frame.
- `reasoning` is never set for Claude: it is inside `output` (the table of section 21). A value that the frame does not hold is not set, never 0 (rule 2).
- `context_window` = `contextWindow` of the model in `modelUsage`.
- `turn_completed` holds `duration_ms` (`duration_ms` of the frame) and `num_turns`.

### 5.8 Limits

`ratelimit_updated` holds one window for each entry of `rate_limit_info.unifiedWindows`: `id` (the native key, for example `seven_day`), `used_percent` (`utilization` times 100), `resets_at_ms`, `status`. With no `unifiedWindows`: one window from `rateLimitType`, `resetsAt` and `status`, and `used_percent` not set. `source` is `event`. An unknown key is kept under its native name (rule 5).

### 5.9 `raw`

`raw` holds `native_type` and the place of the record. The content stays in the journal. The app shows nothing for it. `pitwall chat raw <chat>` (card E37) prints the records of the `raw` events of a chat: that is how a new frame kind is found.

## 6. Sessions (cards E36 and E37)

### 6.1 States

```
(no process)  --send_prompt-->  STARTING  --init-->  IDLE/RUNNING  ...  --exit-->  EXITED
```

`SessionState`: `STARTING` (a process was started and printed no `init` yet), `IDLE`, `RUNNING`, `REQUIRES_ACTION` (an approval waits), `EXITED` (no process). A new chat is `EXITED` with no process: the first prompt starts one. `COMPACTING` and `LIMIT_WAIT` are reserved for part 4.

### 6.2 The agent process (card E36)

The command line, in this order:

```
<claude> --input-format stream-json --output-format stream-json --verbose
         --include-partial-messages --permission-prompt-tool stdio --replay-user-messages
         [--model <model>] [--effort <effort>] --append-system-prompt <start instruction>
         [--resume <native_session_id>]
```

- No `-p`: the fixture `no-print` shows the same frames with a pipe as stdin, and Claude's docs say that `--bare` will become the default of `-p`.
- `<claude>`: the value of `claude_path` in `state/settings.json`, else the first `claude` in the `PATH` of the engine. Not found: `send_prompt` fails with `NOT_FOUND`.
- The folder of the process is the folder of the workspace. Its environment is the environment of a terminal of that workspace (CONTRACTS-2.md 3.4 and 7), plus `CLAUDE_CONFIG_DIR` by section 3.2. stdin and stdout are pipes. stderr is a pipe that the engine reads into its log with the chat ID, at most `AGENT_STDERR_LINE_MAX` bytes of a line.
- The process is the leader of its own process group, and not in a session of a terminal.
- At the start the engine writes `{"type":"control_request","request_id":"<id>","request":{"subtype":"initialize"}}` and waits for its `control_response`, at most `AGENT_INIT_WAIT`. No answer: the process is killed, and the prompt fails as in 7.3.
- A line of stdout longer than `JOURNAL_RECORD_MAX_BYTES` is dropped with a warning in the log, and the read goes on at the next line end.
- **Stop.** The engine closes stdin and waits `AGENT_STOP_WAIT`. Then `SIGTERM` to the process group, `AGENT_KILL_WAIT`, then `SIGKILL`.
- **Idle stop.** A process whose chat is `IDLE`, with no approval pending and no prompt in the queue, for `AGENT_IDLE_STOP`, is stopped with the reason `idle`. The next prompt starts one with `--resume`.
- **Engine stop.** A planned stop of the engine stops every agent process (reason `engine_stop`). Agent processes do not live through an engine restart in part 3: the Keeper holds terminals only. A turn that ran is `FAILED` with `process_exit`, and the owner sends the prompt again. Section 14, decision 6.
- At most `AGENT_PROCESSES_MAX` processes at one time. One more: the engine first stops the idle process that was idle the longest. With none idle, `send_prompt` fails with `LIMIT_EXCEEDED`.

### 6.3 What the engine writes to the agent

| What | Line |
|---|---|
| A prompt | `{"type":"user","message":{"role":"user","content":[<blocks>]}}`. A text block: `{"type":"text","text":…}`. An image attachment: `{"type":"image","source":{"type":"base64","media_type":…,"data":…}}`, and a text block with its path |
| An interrupt | `{"type":"control_request","request_id":"<id>","request":{"subtype":"interrupt"}}` |
| A model change | `{"type":"control_request","request_id":"<id>","request":{"subtype":"set_model","model":"<model>"}}` |
| An answer to `can_use_tool` | Section 8 |

Every line that the engine writes is journaled as a `sent` record first, then written. The base64 data of an image is replaced in the `sent` record by `"data":"<n> bytes, in <path>"`: the picture is in `.context/attachments/`, and the journal must not hold it a second time.

### 6.4 The order of one turn

1. The engine takes the next prompt of the queue (7.4). With no process, it starts one (6.2).
2. It makes a checkpoint of the kind `BEFORE_PROMPT` (section 10). A checkpoint that fails is logged and written as a `notice` event: the prompt goes on.
3. It writes the note `turn`, then the user frame.
4. It reads frames until `result`. Each frame: journal (not `stream_event`), decoder, number the stored events, store what the tables need (section 9), send to the subscribers.
5. At `result`: a checkpoint of the kind `TURN_END`, `sync` of the journal, the rows of the usage tables, then the next prompt of the queue.

### 6.5 Restart of the engine

At its start the engine reads, for each chat, the newest row of `chat_turn`, makes the decoder from its state, and reads the journal from that place to the end. A journal that ends with no `exit` note after a `process` note (the engine was killed): the engine writes the note `exit` with the reason `crashed` now. Every chat is then `EXITED`.

## 7. Prompts

### 7.1 The two states

A prompt is `ACCEPTED` when the engine has it in the journal and `sync` returned: from then on the engine owns it, and the client can forget its copy. It is `DELIVERED` when the engine wrote it to the agent process: the turn started. `send_prompt` answers after `ACCEPTED`. The app shows an accepted prompt in the queue, and a delivered one in the chat.

### 7.2 Blocks

`PromptBlock`: `text`, or `attachment` with the relative path `.context/attachments/<id>/<name>` and a media type. The engine refuses a path of another form, and one that does not exist in the workspace, with `INVALID_ARGUMENT`. A prompt has 1 to `PROMPT_BLOCKS_MAX` blocks and at most `PROMPT_TEXT_MAX_BYTES` of text in total.

### 7.3 `send_prompt`

1. `prompt_id` is a UUID v4 that the client makes. A second `send_prompt` with a `prompt_id` that the journal of the chat knows changes nothing and answers with the state of that prompt. So a client can send again after a cut.
2. The engine writes the note `prompt`, calls `sync`, and puts the prompt at the end of the queue of the chat.
3. A process that cannot start (6.2) after the accept: the engine writes `notice` with the level `error`, and the prompt stays `ACCEPTED` at the head of the queue. The next `send_prompt`, or `retry_chat`, tries again. Nothing is lost.

### 7.4 The queue

One queue for each chat, in the order of acceptance, at most `PROMPT_QUEUE_MAX` prompts. One more: `LIMIT_EXCEEDED`. While a turn runs, prompts wait. `cancel_prompt` takes an accepted prompt out (note `cancel`); a delivered one: `FAILED_PRECONDITION`. The queue lives in the journal: at a start of the engine, the prompts with a `prompt` note and no `turn` and no `cancel` note are the queue, in their order.

### 7.5 `interrupt_chat`

Writes the interrupt line (6.3) when a turn runs, else it does nothing and answers `done`. With `cancel_queued` true it also cancels every prompt of the queue. The turn ends by the `result` of the agent. With no `result` in `AGENT_INTERRUPT_WAIT`, the engine stops the process (6.2), and the turn ends by the note `exit`.

## 8. Approvals

1. `control_request` `can_use_tool` gives `approval_requested`: `request_id` (of the frame), `tool_name`, `title` (`display_name`, else the tool name), `description`, `input_json` (cut as in 5.6), `item_id` (the `tool_use_id`), and the options that the engine offers: `ALLOW_ONCE`, `ALLOW_SESSION` when the frame has `permission_suggestions`, and `DENY`.
2. `answer_approval { chat_id, request_id, decision, message }`. The engine writes to the agent:
   - `ALLOW_ONCE`: `{"type":"control_response","response":{"subtype":"success","request_id":…,"response":{"behavior":"allow","updatedInput":<the input of the request>}}}`
   - `ALLOW_SESSION`: the same, with `"updatedPermissions":<permission_suggestions of the request>`
   - `DENY`: `…"response":{"behavior":"deny","message":<message, or "The user denied this tool use.">}}}`
   Then the note `approval` with the outcome and by `USER`.
3. An answer for a request that is not pending answers `done` and changes nothing: an answer is idempotent, and two devices can press at the same moment.
4. A pending approval ends with `EXPIRED` when the process ends, and with `CANCELLED` (by `AGENT`) when the agent sends `control_cancel_request` for it or the turn ends with the request still open.
5. The pending approvals of a chat are in the state of the decoder, so they live through a restart of the engine only as `EXPIRED`: the process is gone (6.5).
6. The engine never answers an approval by itself. No setting allows a tool for every chat in part 3: the owner's own Claude settings (`permissions` in his `settings.json`) already do that inside the agent.

## 9. The store

Migration `0002_part3.sql`. `SCHEMA_VERSION` becomes 2.

```
chat          chat_id PK, workspace_id FK, agent, account, title, model, effort,
              native_session_id, last_seq, created_ms, active_ms
chat_turn     chat_id FK, turn_no (from 1), turn_id, first_seq, segment, offset,
              decoder_version, decoder_state, PK (chat_id, turn_no)
usage_turn    chat_id, turn_id, model, ts_ms, organization_id, workspace_id, agent,
              agent_version, account, subagent_of, input_new, cache_read, cache_write,
              output, reasoning, cost_reported_usd, duration_ms, status, segment, offset,
              PK (chat_id, turn_id, model)
tool_call     chat_id, turn_id, item_id, ts_ms, tool, source, duration_ms, status,
              approval, input_bytes, output_bytes, PK (chat_id, item_id)
limit_sample  ts_ms, account, agent, window, used_percent, resets_at_ms, status, source,
              trigger, chat_id, turn_id, PK (account, agent, window, ts_ms, source)
checkpoint    workspace_id FK, n (from 1), commit_id, head_id, branch, kind, turn_id,
              created_ms, skipped (JSON), PK (workspace_id, n)
```

1. `chat_turn` gets its row when a turn starts: the place of the `turn` note, the first sequence number of the turn, and the state of the decoder **before** that note. Reading a chat from turn N: make the decoder from that state, read the journal from that place, number from `first_seq`.
2. The three usage tables hold no content (section 21). `usage_turn`: one row for each model of the `usage_updated` of a `result`. A token column is NULL when the event does not set it. `status` is the status of the turn. `tool_call`: one row at the `item_completed` of a tool call. `source` is `builtin`, or `mcp:<server>` for a tool name `mcp__<server>__<tool>`. `approval` is NULL, `allow_once`, `allow_session`, `deny`, `expired` or `cancelled`. `duration_ms` is the time from the `assistant` frame of the call to its result. `limit_sample`: one row for each window of each `ratelimit_updated`, with the trigger `event`.
3. The usage tables are derived: `pitwall chat rebuild-usage` (card E37) empties the rows of a chat and folds its journal again. The fold is one pure function (card E35): `fold(context, events) -> rows`.
4. A chat row is removed only with its workspace (part 6). `ON DELETE` of `chat` to `workspace` is `RESTRICT`.

## 10. Checkpoints (card E38)

ARCHITECTURE.md section 22.4 holds the method. What it leaves open:

1. The ref: `refs/pitwall/cp/<workspace_id>/<n>`, in the git folder of the project, `n` from 1. The store row is written after the ref. A ref with no row (the engine stopped between the two) is found at the next checkpoint of that workspace: `n` is one more than the highest of the refs and the rows.
2. Kinds: `BEFORE_PROMPT`, `TURN_END`, `BEFORE_RESTORE`.
3. The commit: the tree of the temporary index, the parents `HEAD` and (when it exists) the checkpoint before, the author and committer `Pitwall <pitwall@localhost>` with the time of the host, the message `pitwall checkpoint <n> <kind>\n\nbranch: <branch>\nturn: <turn_id>\nskipped: <JSON list>`. `git commit-tree` runs with `GIT_CONFIG_GLOBAL` of the organization and the four `GIT_AUTHOR_*` / `GIT_COMMITTER_*` variables, so no identity of the owner is needed and no signing happens (`-c commit.gpgsign=false`).
4. A checkpoint whose tree and `HEAD` equal those of the checkpoint before is not made: the answer is the one before. So an idle turn costs no ref.
5. What is added to the temporary index: `git add -u` for tracked files, then the untracked files that git does not ignore (`git ls-files --others --exclude-standard -z`), without `.context/`, without the paths of the shared folders, and without a file above `CHECKPOINT_FILE_MAX_BYTES`: those are the `skipped` list (path and size). At most `CHECKPOINT_SKIPPED_MAX` entries are recorded, then one entry `…` with the count of the rest.
6. One checkpoint or restore of a workspace at a time. The temporary index is `<git dir of the worktree>/pitwall-index-<random>` and is removed in every case.
7. `restore_checkpoint { workspace_id, n }`: refused with `FAILED_PRECONDITION` while a turn of a chat of that workspace runs. It makes a `BEFORE_RESTORE` checkpoint, then `git reset --soft <head of n>` only when the branch is the branch that the checkpoint recorded (else `FAILED_PRECONDITION`: the owner changed the branch), then `git read-tree --reset -u <tree of n>` followed by `git reset -q <head of n>` (the index becomes the one of that `HEAD`, the files stay those of the checkpoint). A file that the present state tracks or that the `BEFORE_RESTORE` checkpoint holds, and that N does not hold, is removed. Ignored files and skipped files are not touched.
8. The chat gets the note `restore` and so one `checkpoint` event with `restored` true. Part 3 cuts no chat back: the capability `rewind` is not reported (ARCHITECTURE.md section 17).
9. `list_checkpoints { workspace_id }` gives the rows, newest first, at most `CHECKPOINT_LIST_MAX`. `diff_checkpoints` is part 6 (review).

## 11. Commands and the `session:` stream

### 11.1 Commands

| Command | Result | Errors |
|---|---|---|
| `create_chat { workspace_id, account, model, effort }` | `chat` | `NOT_FOUND`, `FAILED_PRECONDITION` (the workspace is not `READY`), `LIMIT_EXCEEDED` (`CHATS_MAX` for one workspace) |
| `update_chat { chat_id, title, model, effort }` | `chat`. A model change with a live process sends `set_model` (6.3) at the next turn boundary. `effort` counts from the next start of a process | `NOT_FOUND`, `INVALID_ARGUMENT` |
| `send_prompt { chat_id, prompt_id, blocks }` | `prompt` (`PromptStatus`: the ID and the state) | Section 7 |
| `cancel_prompt { chat_id, prompt_id }` | `done` | `NOT_FOUND`, `FAILED_PRECONDITION` |
| `interrupt_chat { chat_id, cancel_queued }` | `done` | `NOT_FOUND` |
| `answer_approval { chat_id, request_id, decision, message }` | `done` | `NOT_FOUND` (the chat) |
| `stop_chat { chat_id }` | `done`. Stops the process (6.2). The queue stays | `NOT_FOUND` |
| `retry_chat { chat_id }` | `done`. Starts the head of the queue again (7.3) | `NOT_FOUND` |
| `read_events { chat_id, before_turn, turns }` | `events`: the stored events of up to `turns` turns that end before turn number `before_turn`, oldest first, and `first_turn` (the number of the oldest turn in the answer). At most `READ_EVENTS_TURNS_MAX` turns and `READ_EVENTS_MAX_BYTES`: the engine gives fewer turns, and at least one | `NOT_FOUND` |
| `list_checkpoints`, `restore_checkpoint` | Section 10 | |

All are commands of the upper engine (CONTRACTS-2.md section 5), with the same rule for a repeated `command_id`. `send_prompt`, `answer_approval`, `interrupt_chat` and `cancel_prompt` are also safe to repeat with a new `command_id`.

### 11.2 The stream `session:<chat_id>`

1. `Subscribe.position` is `{ epoch, at }`: `at` is the last `seq` that the client holds. The epoch of a session stream is `DECODER_VERSION`.
2. The engine answers `resume_reset` with a `SessionReset` when the client has no position, another epoch, or an `at` above `last_seq`. `SessionReset` holds the `Chat`, the queue (the accepted prompts, with their blocks), the pending approvals, `first_turn` and `seq` (the number before the first event that follows). Then the engine sends the stored events of the newest `SESSION_REPLAY_TURNS` turns and of everything after them, then goes live. The client asks for older turns with `read_events`.
3. Else it answers `resume_current`, and sends every stored event with `seq` above `at`, then goes live. The reason of a reset is `FIRST`, `NEW_EPOCH` or `AHEAD`.
4. Live: each stored event as one `session_event` with its `seq`, in order, with no gap. Transient events come between them with `seq` 0.
5. A subscriber that comes while an item streams gets, right after the stored events, one transient `item_started` for each open item and one `item_delta` with the text so far. The engine keeps that text in memory, at most `OPEN_ITEM_TEXT_MAX_BYTES` for an item: above that the delta holds the end, and `cut` is true.
6. A slow subscriber: the rule of CONTRACTS.md section 12 for a stream that is not a terminal. Transient events are dropped first: a dropped delta is followed by the `item_completed` anyway.
7. Errors of the subscribe: `NOT_FOUND`.

## 12. Limits

The Rust names are in `engine/core/src/limits.rs`. All come from the lead (section 14), except where the last column names ARCHITECTURE.md.

| Name | Value | What | From |
|---|---|---|---|
| `JOURNAL_RECORD_HEAD` | 17 bytes | The head of a record | L |
| `JOURNAL_RECORD_MAX_BYTES` | 67,108,864 (64 MiB) | The payload of one record: one frame | L |
| `JOURNAL_SEGMENT_MAX_BYTES` | 67,108,864 (64 MiB) | A segment at which the next one starts | L |
| `SESSION_EVENT_MAX_BYTES` | 1,048,576 (1 MiB) | One encoded event of a `session:` stream | L |
| `TOOL_OUTPUT_EVENT_MAX_BYTES` | 262,144 | The output of a tool call in an event. The start is kept | L |
| `TOOL_INPUT_EVENT_MAX_BYTES` | 262,144 | The input of a tool call in an event | L |
| `OPEN_ITEM_TEXT_MAX_BYTES` | 1,048,576 | The text of a streaming item that the engine keeps for a late subscriber | L |
| `CHAT_TITLE_MAX` | 80 characters | The title that the engine makes from a prompt | L |
| `CHATS_MAX` | 200 | Chats of one workspace | L |
| `PROMPT_BLOCKS_MAX` | 50 | Blocks of one prompt | L |
| `PROMPT_TEXT_MAX_BYTES` | 1,048,576 | The text of one prompt | L |
| `PROMPT_QUEUE_MAX` | 20 | Accepted prompts of one chat that wait | L |
| `AGENT_PROCESSES_MAX` | 20 | Agent processes at one time (test 13 runs 20) | A 16 |
| `AGENT_INIT_WAIT` | 30 seconds | For the answer to `initialize` | L |
| `AGENT_STOP_WAIT` | 5 seconds | After stdin closed, before `SIGTERM` | L |
| `AGENT_KILL_WAIT` | 2 seconds | After `SIGTERM`, before `SIGKILL` | L |
| `AGENT_INTERRUPT_WAIT` | 15 seconds | For the `result` after an interrupt | L |
| `AGENT_IDLE_STOP` | 3,600 seconds | An idle process is stopped | A 7.2 |
| `AGENT_STDERR_LINE_MAX` | 4,096 bytes | Of one stderr line in the log of the engine | L |
| `SESSION_REPLAY_TURNS` | 20 | Turns that a reset of a `session:` stream sends | L |
| `READ_EVENTS_TURNS_MAX` | 50 | Turns of one `read_events` | L |
| `READ_EVENTS_MAX_BYTES` | 4,194,304 | Encoded events of one `read_events` | L |
| `CHECKPOINT_FILE_MAX_BYTES` | 10,485,760 (10 MiB) | An untracked file above this is skipped | A 22.4 |
| `CHECKPOINT_SKIPPED_MAX` | 200 | Skipped files that one checkpoint records | L |
| `CHECKPOINT_LIST_MAX` | 500 | Rows of one `list_checkpoints` | L |

## 13. Paths, the start instruction, and what is reserved

Added to the paths of CONTRACTS-2.md section 11:

```
<root>/state/chats/<chat_id>/<n>.seg     the journal of a chat (section 2)
<root>/state/settings.json               also: "claude_path": "<absolute path>". Optional
```

**The start instruction** (ARCHITECTURE.md 22.3), one text, built by `start_instruction(project, workspace)`:

```
You work in a git worktree of the project "<project name>", on the branch <branch>, made from <start_ref>.
The folder .context/ is for notes, plans and files that must not be committed. Git ignores it. Files that the user attached are in .context/attachments/.
<when the project has shared folders:> These paths are links to folders that every workspace of this project shares. A change there is a change for all of them: <paths, joined with ", ">.
<when the workspace has a port:> A dev server must listen on the port in $PITWALL_PORT (<port>). The <PORT_BLOCK> ports from it are free for this workspace.
```

A line whose condition is false is left out. For a project of kind `FOLDER` the first line is `You work in the folder of the project "<project name>". It is not a git repository.`

**Reserved.** `PromptBlock.attachment` exists in the schema, and the engine checks its path (7.2), but no command uploads a file yet (P3.8). The tool hub (P3.7) adds `--mcp-config` to the command line of 6.2. The limit probe (P3.6, lead) adds samples with the triggers `turn_start` and `turn_end`. `doctor` gets the checks `claude` (found, version) and `chats` (every journal opens) with card E37.

## 14. What the lead decided in P3.0

| # | Decision | Why |
|---|---|---|
| 1 | Every stored event comes from the journal: the engine writes its own notes (section 4) into it. The partial frames are not journaled, and their events are transient with `seq` 0 | ARCHITECTURE.md 4.5 keeps partial frames out. With notes in the journal, one code path makes the live chat and the reread chat, and a decoder fix can derive everything again |
| 2 | The epoch of a `session:` stream is `DECODER_VERSION`. A decoder fix that changes events makes every client read the chat again | Sequence numbers are positions in the derived list. They are only stable for one decoder |
| 3 | The state of the decoder is saved at each turn start (`chat_turn`). A chat is read from a turn on, never from the middle of one | A long chat opens fast with no second copy of its content |
| 4 | `DELIVERED` means written to the stdin of the agent. The echo of `--replay-user-messages` is not waited for | No D1 fixture holds an echo. The flag stays on the command line as ARCHITECTURE.md has it, and an echo is ignored |
| 5 | A prompt that comes while a turn runs waits in the queue of the engine until the turn ends. Nothing is sent into a running turn | The agent can take a message in a running turn ("steer"), and no fixture shows what it then does. The queue is the Must of the owner's data |
| 6 | Agent processes end with the engine. A deploy of the engine during a turn fails that turn | The Keeper passes PTY descriptors. An agent process talks on pipes, and to keep it alive the Keeper would have to hold both pipes and the engine would have to read on from the right byte. That is a design of its own. Until then: deploy when no chat runs, and `pitwall chat list` shows which run |
| 7 | No `-p` on the command line | The fixture `no-print` shows the same frames, and `-p` is about to mean `--bare` |
| 8 | The config folder of an account comes from its alias: `a` is the default folder with `CLAUDE_CONFIG_DIR` not set, `<x>` is `~/.claude-<x>` | The owner's layout, and the finding of test D4 for account a. No new setting |
| 9 | The pinned binary is one setting, `claude_path`. `pitwall agents update` and the 14-day notice wait for P3.10 (the contract suite) | The suite must exist before a command can run it |
| 10 | A checkpoint that would equal the one before is not made | "Before each prompt and at the end of each turn" would make two refs for each turn that changes nothing |
| 11 | A restore is refused while a turn of that workspace runs, and when the branch is not the one of the checkpoint | The agent would write into files that change under it. A reset of another branch would move the wrong branch |
| 12 | Part 3 never cuts the chat back at a restore | ARCHITECTURE.md section 17: the rewind commands of the agents are not tested |
| 13 | The engine never answers an approval by itself | The owner's own Claude settings already allow what he wants allowed |
| 14 | `tool_call.source` is `mcp:<server>` for an MCP tool, not `hub:<server>` | The hub does not exist yet. When it does, its tools are the MCP tools of one known server name |
| 15 | The usage of a turn is the difference of two `result` frames of one process, by model. Sub-agents get no row of their own (`subagent_of` stays NULL) | No fixture holds a sub-agent. `modelUsage` already counts its tokens under its model |
