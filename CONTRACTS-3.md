# Bastion: contracts of part 3

Date: 12 Nov 2026. Part 3 is the chat screen: the engine runs `claude` in stream mode for each chat, and the app shows the chat (IMPLEMENTATION.md section 12, ARCHITECTURE.md sections 7.2, 8, 21, 22.3 and 22.4). This file, `proto/`, `engine/migrations/`, the signature files and the acceptance tests are the contracts of part 3. They rank as `CONTRACTS.md` and `CONTRACTS-2.md` do, and every rule of those two still holds unless a line here says that it changes.

Only the lead changes this file, in a commit of its own. A builder reads the sections that its card names. Every number that code needs is in section 12. Section 14 lists what the lead decided here.

What this file is built on: the frames that `claude` 2.1.322 printed in test D1 (`tests/fixtures/claude-stream/`, seven scenarios) and the result of the limit probe (`tests/fixtures/limit-probe/results.json`). A frame kind that no fixture holds has no rule here: it becomes a `raw` event (section 5.9) until a fixture exists.

This version covers P3.1 to P3.8. The views of the app (P3.9) are defined by their cards (A18 to A23) and the doc comments of their signature files.

The second version of this file (12 Nov) holds the fixes for the 27 findings of its checker. The third version (12 Nov, lead 3) adds section 15 (the upload of attachments), section 16 (the tool hub) and section 17 (the limit probe), their limits in section 12, and decisions 23 to 31.

## 1. Words

| Word | Meaning |
|---|---|
| Chat | One conversation with one agent in one workspace. It has a journal and at most one agent process |
| Agent process | One `claude` process in stream mode. It reads lines on stdin and prints lines on stdout |
| Frame | One line of JSON that the agent process printed, or that the engine wrote to it |
| Record | One entry of the journal: a frame, or a note of the engine, with its source and its time |
| Journal | The records of one chat, in segment files. It is the only copy of what the engine knows of a chat |
| Event | What the engine derives from records for the app: `AgentEvent` of the schema |
| Stored event | An event with `raw_ref` set. The engine gives it a sequence number. It can be derived again from the journal |
| Transient event | An event with no `raw_ref` and `seq` 0: a part of an answer that is still streaming. It is never derived again |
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

1. A record is written with one `write` call, at the end of the newest segment. Before the write, when the newest segment holds `JOURNAL_SEGMENT_MAX_BYTES` or more, the journal calls `fsync` on that segment and starts the next one. So a segment can pass the limit by one record, and a record is never split. A write that fails can leave a part of its record: the journal cuts the file back to the place before that record, so the next record is at the place that `append` returns. When that cut fails too, the journal is failed: every later `append` and `sync` is an error, until the next start of the engine opens it again and cuts the torn end (rule 4).
2. `append` returns the place of the record: `RecordRef { segment, offset }`. `segment` starts at 1. `offset` is the offset of the record head in its segment.
3. `append` does not call `fsync`. `sync` does, for the newest segment and, when a segment was made since the last `sync`, for the folder. The session manager calls `sync` before it answers `send_prompt` and at each turn end (section 6).
4. **Open.** The journal reads the newest segment from its start. At the first record that is short, has a length of 0 or above the limit, or has a wrong CRC, it cuts the file at the start of that record and logs a warning with the count of bytes that it cut. `cut_at_open()` gives that count (0: nothing was cut): the caller needs it (6.5). Older segments are not checked at open. A folder that does not exist is made. A segment file with another name form is `Corrupt`.
5. **Read.** `read(from)` gives every record from `from` to the end, in order, across segments. A wrong record in an older segment ends the read with `Corrupt`, and names the segment and the offset. `read` never changes a file.
6. One process writes a journal. The engine opens a journal one time. A second `open` of the same folder in one process is a fault of the caller and is not detected.
7. What is not journaled: the `stream_event` frames of Claude (the partial parts of an answer). The caller decides that, the journal does not look into a payload.
8. The journal has no delete. `bastion purge --chat` (not in this version) removes the folder of a chat.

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
| `title` | 0 to `CHAT_TITLE_MAX` characters. Empty until the first prompt: then the first line of that prompt. A longer line ends at the last whole word that fits, then "…", never inside a word (one word longer than the title is cut inside it). The owner can change it with `update_chat` |
| `model`, `effort` | What the owner chose. Empty: the default of the agent. Sent to the agent at each start of a process |
| `native_session_id` | The session ID of the agent, from its `init` frame. Empty until the first one |
| `state` | `SessionState`, section 6.1 |
| `last_seq` | The sequence number of the newest stored event |
| `pending_approvals` | How many approvals wait |
| `queued` | How many accepted prompts wait in the queue |
| `created_ms`, `active_ms` | `active_ms` is the time of the newest record |
| `turn_started_ms` | Protocol 2 only. The positive `ts_ms` of the stored `turn_started` for the current turn. Absent unless the turn is running in a live process, uninterrupted and with no approval pending. |
| `last_turn` | Protocol 2 only. The newest stored `turn_completed` until the next stored `turn_started`. Absent when unknown. |
| `failure_set_aside` | Protocol 2 only. Present for an eligible terminal failure (24). False until the owner sets that failure aside. |
| `retry` | To-do 24: the newest `api_retry` of the model request that the agent retries now, unset when it retries nothing (5.11) |

The `host` stream carries chats in `HostSnapshot.chats` and the events `chat_upserted` and `chat_removed`. The host sends `chat_upserted` when `state`, `title`, `model`, `effort`, `account`, `native_session_id`, `pending_approvals`, `queued`, `retry`, `turn_started_ms`, `last_turn` or `failure_set_aside` changes. It includes the current `last_seq` and `active_ms` without publishing changes to those two fields alone, with one exception. When a later stored event advances `last_seq` for the same failed turn and `failure_set_aside` is present, sync the journal and save the updated chat row before publishing the new boundary. This keeps checked actions current and preserves an existing acknowledgement. Cancelling a queued prompt clears only the start marker for that prompt.

The host keeps the turn start in memory for display only. Elapsed time since that start includes intervening waits and cannot measure CPU time or billed time. Hide the start while the turn waits and clear it when the turn ends, fails, is interrupted or loses its process. A resumed turn keeps its original start. A replacement turn has its own start. Older clients may omit the field from a checked action. A supplied value must match. Every existing identity and sequence check still applies.

The display field `Chat.last_turn` (23) is a `ChatTurnOutcome`. Copy the recorded `TurnStatus status` (1), event `uint64 seq` (2), event time `uint64 completed_ms` (3) and `optional uint64 duration_ms` (4) exactly. Preserve zero versus unknown duration. Do this both live and during the existing journal reread, including a recorded crash. A start clears the outcome. Session exit alone does not. No text, error or prompt is included. This field cannot cause an action or a notification. In checked actions, accept omission by an older client and reject conflicting values. Keep all other checks.

**Setting a failure aside (E4142).** This is an explicit app-only `CheckedChatAction.set_failure_aside` (5, true). It uses the existing checked command's lane, receipt and connection rules. A passive outcome never initiates a command. Require the exact expected Chat with a reported failure and `failure_set_aside` present and false. Reject an absent, false, stale or already handled request. An older client can omit the display flag in the other actions.

On the blocking worker under the chat lock, require an idle or exited primary chat with a final stored FAILED turn, no approval, limit, retry, pending prompt, queue, active turn, stop or restart in progress. Recheck the ready, unmoved non-Chief workspace, chat and newest recorded turn against the store when writing. Keep one `failure_set_aside:<chat ID>` value in the existing engine table for the exact workspace, chat creation, journal cuts, turn ID, completion sequence and time. A mismatch never hides a failure. Reconstruct the same decision at startup, clear the in-memory decision at a new turn and remove the key with permanent chat deletion. This mark belongs to the source Mac.

Success publishes the updated Chat. Keep the actual FAILED outcome, event cursor, active time and history unchanged. Never write a journal event, start work, change read receipts or send an alert. The apps show this as handled and take it out of the failure list only on a matching update. No implicit retry.

### 3.2 The account of a chat

A chat runs under one account at a time. The config folder of an account of the agent `claude` comes from its alias: the alias `a` is the default folder of the agent, and the process then runs with `CLAUDE_CONFIG_DIR` **not set** (test D4: with the variable set to the default path, the process is not logged in). Any other alias `<x>` is `<home>/.claude-<x>`, given in `CLAUDE_CONFIG_DIR`. `create_chat` with no account takes the first account of the organization of the project with the agent `claude`. With no such account it takes the alias `a`. The change of the account at a limit is part 4.

## 4. Notes of the engine

A record with the source 3 holds one JSON object that the engine made. Its key `bastion` names the kind. The decoder reads these as it reads frames, so that every stored event comes from the journal.

| `bastion` | Other keys | Written when |
|---|---|---|
| `prompt` | `prompt_id`, `blocks` (section 7.2) | `send_prompt` is accepted |
| `turn` | `turn_id`, `prompt_id`, `blocks` | Just before the engine writes the user frame of that prompt to the agent |
| `process` | `pid`, `version`, `resume` (true or false), `account` | An agent process started |
| `exit` | `code` (a number or null), `signal` (a name or null), `reason` | The agent process ended. `reason`: `stopped`, `crashed`, `idle`, `engine_stop` |
| `approval` | `request_id`, `outcome`, `by` | Just **before** the engine writes its answer of an approval to the agent (section 8) |
| `cancel` | `prompt_id` | A prompt left the queue before a turn (section 7.4) |
| `checkpoint` | `n`, `kind`, `turn_id` | A checkpoint was made or found (section 10) |
| `restore` | `n`, `saved_as` | The files were restored to checkpoint `n` |
| `notice` | `level` (`info`, `warning`, `error`), `text` | The engine has something to say in the chat: a process that did not start, a checkpoint that failed |
| `hub_approval` | `request_id`, `tool_name`, `title`, `description`, `input`, `server` | Part 4: the engine asks before an outside tool or `run_agent` (CONTRACTS-4.md section 9) |
| `nested_run` | `chat_id`, `agent`, `model`, `title` | Part 4: a `run_agent` call made a nested chat (CONTRACTS-4.md section 13) |
| `steer` | `prompt_id`, `turn_id`, `blocks` | Just before the engine writes the user frame of a steered prompt to the agent, or when Codex accepted its `turn/steer` (section 18) |

In a `blocks` list an attachment is its path and its media type. A note never holds a picture.

The two notes of part 4 make events, so the Claude `DECODER_VERSION` grows by 1 (4 when part 4 merges after part 6 and before part 5).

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
3. `at` is the place of the record in the journal, or `None` for a frame that is not journaled (a `stream_event`). **An event is stored when its `raw_ref` is set, and only then.** The decoder sets `raw_ref` to `at` on every stored event. An event of a record with no place is never stored. The table of 5.3 says which events of a journaled record are transient all the same: those have no `raw_ref`.
4. The decoder sets every field of an event except `seq`. The caller numbers the stored events: each gets the next number of the chat, in the order of the returned list. A transient event keeps `seq` 0.
5. **A record with no place changes nothing that a stored event depends on.** It opens no turn, and it changes no part of the state of rule 6. So the stored events of a chat are the same when the journal is read again, with no `stream_event` in it. On such a reread the caller drops the transient events.
6. `state` and `from_state` round trip: a decoder made from the state behaves as the one that gave it, for every later record with a place. The state holds: the session ID, the open turn, the totals of the process for the usage difference (5.7), the count of `assistant` frames seen for each message of the open turn, the tool calls of the open turn that have no result yet, the pending approvals, an interrupt that the engine sent in this turn. What a decoder knows only from records with no place (the blocks that stream now) is not in the state. `DECODER_VERSION` is a number in the code of the decoder. It changes when the same records can give other stored events.

### 5.2 Envelope

Every `AgentEvent` has: `seq`, `ts_ms` (the time of its record), `turn_id` (empty outside a turn), `item_id` (empty when the event is not about an item), `raw_ref`, and one body.

**Turn.** A `turn` note opens a turn with its `turn_id`. A `result` frame closes it. An `assistant` frame or a `result` frame that comes while no turn is open (the agent began by itself) first opens a turn with the ID `auto-<uuid of that frame>`: one `turn_started` with an empty `prompt_id`. No other record opens a turn.

**Item IDs.** A tool call: the `id` of its `tool_use` block. A text block or a thinking block: `<message id>/<index>`. Claude prints one `assistant` frame for each block, and each holds one block: the index of a stored item is the count of `assistant` frames of that message ID that came before it in the turn, from 0. For a transient event it is `index` of the `stream_event`, with the message ID of the `message_start` of that stream. The two are the same number (fixture `image`: thinking is 0, text is 1). The prompt of the owner: `prompt-<prompt_id>`.

### 5.3 Records to events

| Record | Events (stored unless the row says transient) |
|---|---|
| note `prompt` | `prompt` with the state `ACCEPTED` and a preview of the blocks: each text cut at `PROMPT_PREVIEW_MAX_BYTES`, with `cut` true when one was cut |
| note `turn` | `turn_started`, then `prompt` with the state `DELIVERED` (no blocks), then `item_completed` with the `user_message` item `prompt-<prompt_id>` and all the blocks, then `session_state` `RUNNING` |
| note `cancel` | `prompt` with the state `CANCELLED` |
| note `steer` | `prompt` with the state `DELIVERED` (no blocks), then `item_completed` with the `user_message` item `prompt-<prompt_id>` and all the blocks (section 18.5) |
| note `process` | `session_state` `STARTING`. The totals of 5.7 go back to zero |
| note `notice` | `notice` |
| sent: a `user` frame, a `control_response` | None. The notes carry what matters |
| sent: `control_request` `interrupt` | None. The decoder remembers it until the `result` of the turn |
| `control_response` | None for `success`. For `error`: `notice` with the level `error` and the text of the frame |
| `system` `init` | `session_started`: the session ID, the version, the model, the permission mode, the tools, the slash commands, the capabilities. Sent for each `init` frame: Claude prints one for each turn, and after a model change it carries the new model. No path of the frame is taken |
| `system` `session_state_changed`, `system` `status` | None. The state of a chat comes from the notes and the frames of this table (6.1), not from these frames: the agent prints them only with a variable in its environment |
| `system` `thinking_tokens` | Transient: `item_delta` on the reasoning item that streams, channel `REASONING`, with no text and `estimated_tokens`. None when no reasoning item streams |
| `system` `api_retry` | To-do 24: `api_retry` with `attempt`, `max_retries`, `retry_delay_ms`, `error_status` (0 for `null`) and `error`, as they are; `message` empty (5.11) |
| `system`, another subtype | `raw` |
| `stream_event` `message_start` | None. The decoder keeps its message ID for the transient IDs |
| `stream_event` `content_block_start` | Transient `item_started`: a `text` block is an `assistant_text` item, `thinking` is `reasoning`, `tool_use` is `tool_call` with the name and the status `PENDING` |
| `stream_event` `content_block_delta` | Transient `item_delta`: `text_delta` on the channel `TEXT`, `thinking_delta` on `REASONING`, `input_json_delta` on `ARGS`. `offset` is the count of bytes of that channel of that item before this delta. Another delta kind: none |
| `stream_event`, another kind | None |
| `assistant` | For each block of `message.content`: `item_completed` with the whole item. A `text` block: `assistant_text` with the text and the model. `thinking`: `reasoning` with the text (empty when the frame has none) and `redacted` false; `redacted_thinking`: `reasoning` with `redacted` true. `tool_use`: `tool_call` with the name, the input as JSON text, and the status `RUNNING`. Then, for the first frame of a message ID only, `usage_updated` with the context size of that message (5.7). A message with the model `<synthetic>` gives `notice` with the level `info` and its text, and no item |
| `control_request` `can_use_tool` | `approval_requested` (section 8), then `item_updated` for the tool call of its `tool_use_id` with the status `AWAITING_APPROVAL`, then `session_state` `REQUIRES_ACTION` |
| `control_cancel_request` | For a pending approval of its `request_id`: `approval_resolved` with `CANCELLED`, by `AGENT`. Else none. (No fixture holds this frame. It is in the wire format of the SDK, and without the rule a card would wait for ever) |
| `control_request`, another subtype | `raw` |
| note `approval` | `approval_resolved`. With no other approval pending in an open turn: `session_state` `RUNNING`. An `ALLOW` outcome puts the tool call back to `RUNNING`: one `item_updated` |
| `user` with `isReplay` true | None |
| `user` with `tool_result` blocks | For each block: `item_completed` for the tool call of its `tool_use_id`. The status: `DECLINED` when the approval of that call was denied, else `FAILED` when `is_error` is true, else `COMPLETED`. `output`: `content` is a text, or a list of which only the text blocks are taken, joined with a line end. It is cut at `TOOL_OUTPUT_EVENT_MAX_BYTES` with `output_cut` true |
| `user`, another one | `item_completed` with a `user_message` item and `synthetic` true. Its ID is the `uuid` of the frame. `content` is a text or a list of blocks |
| `rate_limit_event` | `ratelimit_updated`, 5.8 |
| `result` | In this order: every tool call of the turn with no result gets `item_completed` with the status `CANCELLED`; every pending approval gets `approval_resolved` with `CANCELLED`, by `AGENT`; `usage_updated` with the amounts of the turn (5.7); `turn_completed`; `session_state` `IDLE`. Status of the turn: the subtype `success` is `COMPLETED`; `error_during_execution` with a `terminal_reason` that starts with `aborted`, or after an interrupt that the engine sent in this turn, is `INTERRUPTED`; `error_max_turns` is `MAX_TURNS`; any other is `FAILED` with the category `agent` and, as the message, the texts of the list `errors` of the frame joined with a line end |
| note `exit` | Every pending approval: `approval_resolved` with `EXPIRED`, by `PROCESS_END`. Every tool call with no result: `item_completed` with `CANCELLED`. An open turn: `turn_completed` with the status `FAILED` and the category `process_exit`. Then `session_exited` and `session_state` `EXITED` |
| note `checkpoint` | `checkpoint`: the number and the kind |
| note `restore` | `checkpoint` with `restored` true, the number and `saved_as` |
| A record of any other form | `raw`, with `native_type` = `<type>` or `<type>/<subtype>`. Unknown keys of a known frame are ignored |

### 5.4 Items

`Item` of the schema: `item_id`, `kind`, and the fields of its kind.

| Kind | Fields |
|---|---|
| `user_message` | `blocks` (text, attachment), `synthetic` |
| `assistant_text` | `text`, `model` |
| `reasoning` | `text`, `redacted`, `estimated_tokens` |
| `tool_call` | `name`, `tool_kind`, `title`, `input_json`, `status`, `output`, `output_cut`, `parent_item_id` (the tool call of a sub-agent that made it: `parent_tool_use_id` of the frame) |

`tool_kind` for Claude: `Read`, `NotebookRead` are `READ`; `Write`, `Edit`, `MultiEdit`, `NotebookEdit` are `EDIT`; `Glob`, `Grep`, `ToolSearch` are `SEARCH`; `Bash`, `BashOutput`, `KillShell` are `EXECUTE`; `WebFetch`, `WebSearch` are `FETCH`; `Task`, `Agent` are `AGENT`; `AskUserQuestion` is `QUESTION`; `ExitPlanMode` is `PLAN_EXIT`; a name that starts with `mcp__` is `MCP`; every other name is `OTHER`.

`title`: for a tool with a `file_path` in its input, the last part of that path; for `Bash`, the `description` of the input, else the first line of `command`; else empty. Cut at `TOOL_TITLE_MAX` characters.

### 5.5 Transient and stored: what a client does

A client keeps items by `item_id`. `item_started` adds an item. `item_delta` adds text to it when `offset` is the length that the client holds for that channel; a delta with another offset is dropped, and the item waits for its `item_completed`. `item_updated` and `item_completed` replace the item. An `item_completed` for an item that the client never saw adds it. At `turn_completed` the client drops every item that it knows only from transient events (the agent can leave a block: `abandoned_blocks` in the fixture `interrupt`). So a client that reads only stored events shows the same chat as one that also saw the transient ones.

### 5.6 Sizes and paths

An encoded `SessionEvent` is at most `SESSION_EVENT_MAX_BYTES`, which is below the limit of a message frame (CONTRACTS.md section 5). This holds for every frame, also for one of an agent with a fault: **the decoder gives every field of an event that a frame or a note fills a limit, and every list a count.** It does so as its last step for each event, so the live chat and the chat that is read again are the same. The start of a text is kept, and the first entries of a list. The journal keeps everything.

| What | Limit |
|---|---|
| `output` of a tool call (5.3) | `TOOL_OUTPUT_EVENT_MAX_BYTES`, and `output_cut` is true |
| `input_json` of a tool call and of an approval | `TOOL_INPUT_EVENT_MAX_BYTES`: the JSON is then replaced by the text `{"cut":true}`, and `input_cut` is true |
| The text of an `assistant_text` or `reasoning` item, of one text block of a `user_message`, and of one `item_delta` | `ITEM_TEXT_EVENT_MAX_BYTES`, and `text_cut` of the item is true. A delta that was cut has no mark: the deltas after it have an offset that does not fit, and the item waits for its `item_completed` (5.5) |
| The blocks of one message, all together (their texts, and the paths and media types of their attachments), in an item and in a `prompt` event | `ITEM_BLOCKS_EVENT_MAX_BYTES` and `EVENT_LIST_MAX` blocks. The block that passes the total is cut, the blocks after it are left out, and `text_cut` (or `cut` of the `prompt` event) is true. A prompt that the engine accepted (7.2) is below both |
| The text of a `notice`, `description` of an approval, `error_message` of `turn_completed` | `EVENT_TEXT_MAX_BYTES` |
| `title` of a tool call and of an approval | `TOOL_TITLE_MAX` characters |
| Every other text: `turn_id`, `item_id`, an ID, a tool name, a model, a version, a permission mode, a status, the ID of a limit window, `native_type` of a `raw` event, the path and the media type of an attachment, a signal, a reason | `EVENT_NAME_MAX_BYTES` |
| The lists: `tools`, `commands` and `capabilities` of `session_started`, the windows of `ratelimit_updated`, the models of `usage_updated` | `EVENT_LIST_MAX` entries each |

An image is never in an event: an attachment block holds a path. `DECODER_VERSION` is 2 since these limits.

**Paths of the host.** The rule of CONTRACTS-2.md 5.3 holds for every field that the engine fills: `Attachment.path` (relative), `SkippedFile.path` (relative), `branch`, a notice of the engine, an error message. The content of the agent is not under that rule, as the bytes of a terminal are not: `Item.text`, `input_json`, `output`, `title`, `ApprovalRequested.description` and `input_json`, a notice that comes from a frame, `TurnCompleted.error_message`. An agent names the files that it works on. The leak test of part 3 checks every other field. The decoder takes no path from `init` (`cwd`, `memory_paths`, `messaging_socket_path`) and nothing from the account of the `initialize` answer.

### 5.7 Usage (ARCHITECTURE.md section 21)

- `usage_updated` after the first `assistant` frame of a message: `context_used` = `input_tokens` + `cache_read_input_tokens` + `cache_creation_input_tokens` of `message.usage`, and `model`. No turn amounts.
- `usage_updated` after a `result`: for each model of `modelUsage`, one `ModelUsage`: `input_new` (`inputTokens`), `cache_read`, `cache_write`, `output`, and `cost_reported_usd` (`costUSD`). Each is the value of the frame **minus the value of the `result` before it in the same process**: `modelUsage` and `total_cost_usd` are totals of the process (rule 3 of section 21; the fixtures `interrupt` and `model-change` show it). The first `result` after a `process` note counts from zero. A difference below zero (the agent started its count again) is taken as the value of the frame. A model whose difference is zero in every column gets no entry.
- The frame also holds `model_usage_since_last_result`. In the fixtures it equals the difference. The decoder does not read it: a test compares the two.
- The tokens of a request that was interrupted are in no `result` (fixture `interrupt`). They are not counted. This is accepted.
- `reasoning` is never set for Claude: it is inside `output` (the table of section 21). A value that the frame does not hold is not set, never 0 (rule 2).
- `context_window` = `contextWindow` of the model in `modelUsage`.
- `turn_completed` holds `duration_ms` (`duration_ms` of the frame) and `num_turns`.

### 5.8 Limits

`ratelimit_updated` holds one window for each entry of `rate_limit_info.unifiedWindows`: `id` (the native key, for example `seven_day`), `used_percent` (`utilization` times 100), `resets_at_ms` (`resetsAt` is in seconds: times 1,000), `status`. With no `unifiedWindows`: one window from `rateLimitType`, `resetsAt` and `status`, and `used_percent` not set. `source` is `event`. A window keeps its native name (rule 5): the dashboard of part 6 maps names. In the fixtures the agent printed one such frame for each start of a process, not for each request.

### 5.9 `raw`

`raw` holds `native_type` and the place of the record. The content stays in the journal. The app shows nothing for it. `bastion chat raw <chat>` (card E37) prints the records of the `raw` events of a chat: that is how a new frame kind is found.

### 5.10 Details that the acceptance tests pin

The skeleton of the cards found these open points. The tests and the doc comments of the signature files hold them, and they are part of the contract:

1. The state of the decoder holds no content, so an `item_updated` and the last `item_completed` of a tool call have an empty `input_json`: the name, the kind, the title and the parent are there. **A client keeps the `input_json` that it holds when the new item has none.**
2. A sent `control_request` of any subtype gives no event.
3. At an `approval` note the order is: `approval_resolved`, `item_updated` (for an allow), `session_state`. A note for a request that is not pending gives `approval_resolved` only.
4. Every event has the `turn_id` of the open turn, also a prompt that is accepted while a turn runs, and every event of the record that opens or closes a turn.
5. An auto turn for a frame with no `uuid` has the ID `auto-<ts_ms of the record>`.
6. Usage: when one count of a model went back, all values of that model are those of the frame. The models are in the order of their names. A `result` with no `modelUsage` gives a `usage_updated` with no entry.
7. `raw` native types: `control_request/<subtype>`, `bastion/<kind>` for a note of an unknown kind, `unknown` for an object with no text `type`.
8. A `turn` note while a turn is open: the new turn replaces the old one, with no `turn_completed`. The engine never writes that.
9. The journal: a record with a right CRC and an unknown source byte is a wrong record. `read` ends with no error before a short or wrong record of the newest segment (the torn end), and `Corrupt` is for older segments.
10. The words of the notes are in `engine/agent/src/notes.rs`: `allow_once`, `deny`, `expired`, `cancelled`; `user`, `agent`, `process_end`; `before_prompt`, `turn_end`, `before_restore`; a block is `{"type":"text","text":…}` or `{"type":"attachment","path":…,"media_type":…}`.
11. The store: `usage_turn.duration_ms`, `tool_call.duration_ms`, `limit_sample.used_percent`, `resets_at_ms`, `chat_id`, `turn_id` and `subagent_of` can be NULL. `chat_turn` and `chat_prompt` go with their chat, `checkpoint` goes with its workspace. `insert_usage` ignores a row that is there. `tool_call.ts_ms` is the time of the end of the call. Two chats of one account with a limit frame in the same millisecond share one `limit_sample` row.

12. From the builder of the decoder: the text of a `control_response` with `error` is the key `response.error` of the frame (no fixture has one). A model whose `modelUsage` leaves a key out keeps its last known total for that key as the base of the next difference.

### 5.11 Retries (to-do 24, cards E1901 and A1901)

The agent retries a model request that failed for a short-lived reason by itself, and says so for each try. The engine shows it and adds no retry loop of its own: a loop over the agent's loop multiplies the tries.

1. **The event.** `api_retry` (`ApiRetry`, arm 29 of `AgentEvent`) is stored: PLAN.md section 4 keeps each retry. `attempt` is the try that comes next and `max_retries` the tries in all, 0 when the agent gave no count. `retry_delay_ms` is the wait before that try, 0 when not known. `error_status` is the HTTP status of the request that failed, 0 when the connection broke before an answer. `error` is the error as the agent gave it, for the detail of the line. `message` holds the agent's own words for the line, when it has some. `error` and `message` are cut at `EVENT_TEXT_MAX_BYTES`.
2. **Claude.** One `api_retry` for each `system` `api_retry` frame (the row of 5.3). `error` is Claude's kind of error (`overloaded`, `rate_limit`, `authentication_failed`). Part 12 still makes each such frame a child of the step `first_reply` of a start (CONTRACTS-12.md 2.2).
3. **Codex.** An `error` notification with `willRetry` true gives its `notice` (CONTRACTS-5.md 6.2), then an `api_retry`: `attempt` and `max_retries` from the first `<n>/<m>` of its text ("Reconnecting... 2/5"), else 0 and 0; `error_status` from `httpStatusCode` of its `codexErrorInfo`, else 0; `retry_delay_ms` 0; `error` its `additionalDetails`, else its text; `message` its text.
4. **The end.** The next frame of the model ends the retry: an item event (also a transient one: the first text that streams), `turn_completed` or `session_exited`. No timer, in the engine or in the app. A turn that dies after the last try ends with an error, and the chat offers Retry, as before (7.4).
5. **`Chat.retry`.** The newest stored `api_retry` of the chat, until the end of rule 4. The engine sends `chat_upserted` when it changes, also when a transient event ends it. It is never stored: after a restart of the engine it is unset.
6. **`CLAUDE_CODE_MAX_RETRIES`.** A Claude process starts with `CLAUDE_CODE_MAX_RETRIES` = `CLAUDE_MAX_RETRIES` (15, the most that Claude Code takes), so a short outage costs no turn. When the engine's own environment sets it, that value is passed on: the owner chose it. It is the one `CLAUDE_CODE_*` variable of the engine that 6.2 does not remove.
7. **The app.** The chat shows one line under its last message, in the color of a warning, while the newest try has `retry_delay_ms` at least `RETRY_SHOW_DELAY` or `attempt` at least `RETRY_SHOW_ATTEMPT`, so a retry that works in a second does not flash. "Retrying (3/10) · Anthropic is overloaded · next try in 8 s": the count when the agent gave one; the words of `message`, else of `error_status` (529 "Anthropic is overloaded", 429 "Too many requests", 500 to 599 "Anthropic's server error", 0 "Connection lost"); the seconds count down from `ts_ms` + `retry_delay_ms`. A click shows `error` and the time of each try. The chat keeps its `working` dot, with a small "retrying" mark. With `RETRY_BANNER_CHATS` or more chats retrying at once, one line at the top of the window: "Anthropic is having trouble · N chats are retrying", with a link to status.anthropic.com. No notification for a retry, and nothing in "needs you".
8. **Protocol 1.** A connection of version 1 gets an `api_retry` as the `raw` event `system/api_retry` that it got before, with the same number.

| Name | Value | For |
|---|---|---|
| `CLAUDE_MAX_RETRIES` | 15 | `CLAUDE_CODE_MAX_RETRIES` of a Claude process (rule 6). Engine only |
| `RETRY_SHOW_DELAY` | 3 s | The app shows the line for a try with at least this wait (rule 7) |
| `RETRY_SHOW_ATTEMPT` | 2 | The app shows the line from this try on, whatever the wait |
| `RETRY_BANNER_CHATS` | 2 | Chats retrying at once from which the window shows its top line |
| `CHAT_RETRY_TEXT_MAX_BYTES` | 512 | `error` and `message` of `Chat.retry` are cut to this, on a character boundary. The stored `api_retry` event keeps the whole text. Engine only |
| `retryTickSlack` | 0.01 s | Client only: the countdown's timer fires this late, so the second it shows is the new one |

`DECODER_VERSION` is 6 for Claude and 3 for Codex since this section.

## 6. Sessions (cards E36 and E37)

### 6.1 States

`SessionState` of a chat comes from the decoder (5.3), so it is the same live and after a reread: `STARTING` after a `process` note, `RUNNING` from a `turn` note, `REQUIRES_ACTION` while an approval waits, `IDLE` after a `result`, `EXITED` after an `exit` note. A new chat is `EXITED` with no process: the first prompt starts one. `COMPACTING` and `LIMIT_WAIT` are reserved for part 4.

### 6.2 The agent process (card E36)

The command line, in this order:

```
<claude> --input-format stream-json --output-format stream-json --verbose
         --include-partial-messages --permission-prompt-tool stdio
         [--model <model>] [--effort <effort>] --append-system-prompt <start instruction>
         --mcp-config <the hub entry> --allowedTools mcp__bastion
         [--disallowedTools <names>] [--agents <json>]
         [--resume <native_session_id>]
```

Part 4: `--allowedTools mcp__bastion`, then `[--disallowedTools <names>]`, then `[--agents <json>]`, before `[--resume …]`; the environment gets `MCP_TOOL_TIMEOUT` (CONTRACTS-4.md 5.4, 10.5, 12.3).

The two hub flags are those of section 16.3 (third version).

- No `-p`: the fixture `no-print` shows the same frames with a pipe as stdin, and Claude's docs say that `--bare` will become the default of `-p`.
- No `--replay-user-messages` (section 14, decision 4).
- `--append-system-prompt`, `--effort` and `--resume` are documented flags that no fixture recorded. The first run of the real agent by the engine (`tests/chat/smoke-real.sh`, 12 Nov, `claude` 2.1.322 with the owner's own settings) passed with `--append-system-prompt`, `--model` and `--resume`: an answer, a tool question that the owner allowed, and the same session after a restart of the engine. `--effort` did not run yet. That run also showed three frame kinds that no fixture holds, from the owner's hooks and plugins: `system` `hook_started`, `hook_response` and `commands_changed`. They are `raw` events, as the last row of 5.3 says. The contract suite of P3.10 keeps checking.
- `<claude>`: the value of `claude_path` in `state/settings.json`, else the first `claude` in the `PATH` of the engine.
- The folder of the process is the folder of the workspace. Its environment is the environment of the engine plus the variables of the workspace (CONTRACTS-2.md 3.4 and 7), with two changes. Every variable of the engine whose name is `CLAUDECODE` or starts with `CLAUDE_CODE_` is removed: an engine that a developer started inside another agent must not pass that agent's settings on. `CLAUDE_CODE_MAX_RETRIES` is set by 5.11 rule 6. `CLAUDE_CONFIG_DIR` is set or removed by section 3.2. stdin and stdout are pipes. stderr is a pipe that the engine reads into its log with the chat ID, at most `AGENT_STDERR_LINE_MAX` bytes of a line.
- The process is the leader of its own process group.
- At the start the engine writes `{"type":"control_request","request_id":"<id>","request":{"subtype":"initialize"}}` and waits for its `control_response`. The owner's `SessionStart` hooks run before that answer (the agent prints `system` `hook_started` and `hook_response` frames), and one can take long (test 13 on the 14, 12 Nov: more than 30 seconds under 20 starts). So the start fails when the agent was silent for `AGENT_INIT_WAIT` while no hook runs (a `hook_started` with no `hook_response` of the same `hook_id`), and in any case at `AGENT_INIT_MAX`. An answer with the subtype `error` fails it at once. A start that failed: the process is stopped (7.3).
- A line of stdout longer than `JOURNAL_RECORD_MAX_BYTES` is dropped with a warning in the log, and the read goes on at the next line end.
- **Stop.** The engine closes stdin and waits `AGENT_STOP_WAIT`. Then `SIGTERM` to the process group, `AGENT_KILL_WAIT`, then `SIGKILL`. A process that ended by itself after stdin closed can leave background commands in its group: the group then gets `SIGTERM` all the same, and `SIGKILL` after `AGENT_KILL_WAIT` when a member is still there.
- **The end of a process.** The engine waits for the process and reads its stdout at the same time. After the process ended, it reads stdout for at most `TOOL_DRAIN` more (CONTRACTS-2.md), then it writes the note `exit`: a process outside the group that holds the pipe open does not hold the chat.
- **Idle stop.** A process whose chat is `IDLE`, with no prompt in the queue, for `AGENT_IDLE_STOP`, is stopped with the reason `idle`. The next prompt starts one with `--resume`. (Section 14, decision 16, for background tasks.)
- **Engine stop.** A planned stop of the engine stops every agent process (reason `engine_stop`). It waits for them at most `AGENTS_STOP_MAX`: then it logs the chats whose process did not stop, and goes on. Agent processes do not live through an engine restart in part 3: the Keeper holds terminals only. A turn that ran is `FAILED` with `process_exit`, and the owner sends the prompt again. Section 14, decision 6.
- At most `AGENT_PROCESSES_MAX` processes at one time. One more: the engine first stops the idle process that was idle the longest. With none idle, the start failed (7.3).

### 6.3 What the engine writes to the agent

| What | Line |
|---|---|
| A prompt | `{"type":"user","message":{"role":"user","content":[<blocks>]}}`. A text block: `{"type":"text","text":…}`. An image attachment: `{"type":"image","source":{"type":"base64","media_type":…,"data":…}}`, and a text block with its path |
| An interrupt | `{"type":"control_request","request_id":"<id>","request":{"subtype":"interrupt"}}` |
| A model change | `{"type":"control_request","request_id":"<id>","request":{"subtype":"set_model","model":"<model>"}}` |
| An answer to `can_use_tool` | Section 8 |

A picture is an attachment with the media type `image/png`, `image/jpeg`, `image/gif` or `image/webp`, of at most `ATTACHMENT_IMAGE_MAX_BYTES`. A picture above that limit, and one that cannot be read, is not sent as a picture: only the text block with its path is sent, as for a file that is not a picture. The engine reads and encodes the pictures of a prompt before it takes the lock of the chat for the turn, so a big picture holds no command of the chat.

Every line that the engine writes is journaled as a `sent` record first, then written. One writer task for each process writes the lines, in order: no command of a chat waits for the pipe. A line that is not written within `AGENT_STOP_WAIT` means that the agent does not read: the engine writes a note `notice` with the level `error` and stops the process (6.2, reason `stopped`). The base64 data of an image is replaced in the `sent` record by `"data":"<n> bytes, in <path>"`: the picture is in `.context/attachments/`, and the journal must not hold it a second time.

### 6.4 The order of one turn

1. The engine takes the next prompt of the queue (7.4). With no process, it starts one (6.2).
2. It makes a checkpoint of the kind `BEFORE_PROMPT` (section 10) and writes the note `checkpoint`. A checkpoint that fails is logged and written as a note `notice` with the level `warning`: the prompt goes on.
3. It writes the note `turn`, the row of `chat_turn` (section 9), then the `sent` record and the user frame.
4. It reads frames until `result`. Each frame: journal (not `stream_event`), decoder, number the stored events, send to the subscribers. A frame that the journal does not take is lost, and it could be the `result`: the engine then writes a note `notice` with the level `error` (when the journal takes it) and stops the process (reason `stopped`). The end of a process ends its turn in memory also when the note `exit` cannot be written: the chat is `EXITED`, and the next start of the engine writes that note (6.5).
5. At `result`: a checkpoint of the kind `TURN_END` with its note, `sync` of the journal, `chat.last_seq`, the rows of the usage tables, then the next prompt of the queue.

A kill of the engine between any two of these steps loses no accepted prompt: 6.5 says how each case is read at the next start.

### 6.5 Restart of the engine

At its start the engine does this for each chat:

1. It opens the journal. **The journal lost its end** when `cut_at_open()` is not 0, and also when the store is ahead of the journal (a crash of the host before a `sync` can take whole records, and then no record is torn): a row of `chat_turn` or `chat_prompt` has its place at or after the end of the journal, or the read of step 3 gives fewer stored events than `chat.last_seq`. In each of these cases `chat.cuts` grows by 1 (the epoch of the stream changes, 11.2), every row of `chat_turn` and `chat_prompt` whose place is at or after the end of the journal is removed, and the journal is read from its start: every row of `chat_turn` is made again, and the state of each row of `chat_prompt` is the one that the notes give.
2. A newest row of `chat_turn` whose `decoder_version` is not `DECODER_VERSION`: every row of `chat_turn` of the chat is removed.
3. It makes the decoder from the state of the newest row of `chat_turn` (a new decoder when there is none) and reads the journal from that place (from the start when there is none) to the end. A `turn` note that has no row gets its row now. `chat.last_seq` becomes the number of the last stored event.
4. A journal that ends inside a process (a `process` note with no `exit` note after it: the engine was killed): the engine writes the note `exit` with the reason `crashed`. Every chat is then `EXITED`.
5. A `prompt` note that it read with no row in `chat_prompt` gets its row (the engine was killed between the note and the row). The usage rows of a chat whose journal was cut, or whose `chat_turn` rows were removed, are built again (section 9 rule 3).

The queue does not go on by itself after a start: 7.4.

## 7. Prompts

### 7.1 The two states

A prompt is `ACCEPTED` when the engine has it in the journal and `sync` returned: from then on the engine owns it, and the client can forget its copy. It is `DELIVERED` when the engine wrote the note `turn` for it: the turn started, and the user frame goes to the agent. `send_prompt` answers after `ACCEPTED`. The app shows an accepted prompt in the queue, and a delivered one in the chat.

### 7.2 Blocks

`PromptBlock`: `text`, or `attachment` with the relative path `.context/attachments/<id>/<name>` and a media type. The engine refuses a path of another form, and one that does not exist in the workspace, with `INVALID_ARGUMENT`. A prompt has 1 to `PROMPT_BLOCKS_MAX` blocks and at most `PROMPT_TEXT_MAX_BYTES` of text in total.

### 7.3 `send_prompt`

1. `prompt_id` is a UUID v4 that the client makes. A second `send_prompt` with a `prompt_id` that `chat_prompt` holds for that chat changes nothing and answers with the state of that prompt. So a client can send again after a cut.
2. The engine writes the note `prompt`, calls `sync`, writes the row of `chat_prompt` (section 9), and puts the prompt at the end of the queue of the chat. It answers `ACCEPTED`, always: what happens after is not an error of this command.
3. Then, when no turn runs, the engine starts the head of the queue (6.4). A start that failed (the program is not found, no answer to `initialize`, no room for one more process): the engine writes a note `notice` with the level `error` and the cause, and the prompt stays `ACCEPTED` at the head of the queue. Nothing is lost.

### 7.4 The queue

One queue for each chat, in the order of acceptance, at most `PROMPT_QUEUE_MAX` prompts. One more: `LIMIT_EXCEEDED`. While a turn runs, prompts wait. `cancel_prompt` takes an accepted prompt out (the note `cancel`, the state of its row); a delivered one: `FAILED_PRECONDITION`.

The queue is the rows of `chat_prompt` with the state `ACCEPTED`, in the order of their places. The engine reads the blocks of a prompt from its `prompt` note when it needs them.

**When the queue goes on.** The head of the queue starts at three moments only: after a `result` of a turn whose process lives and is not being stopped, after a `send_prompt`, and at `retry_chat`. It does not start by itself after a start of the engine, after a crash of the process, after `stop_chat`, after an interrupt that ended by a stop of the process, or after an idle stop: the owner looks first. A `result` that the agent prints while its process is being stopped ends its turn, and the queue waits.

### 7.5 `interrupt_chat`

Writes the interrupt line (6.3) when a turn runs, else it does nothing and answers `done`. With `cancel_queued` true it also cancels every prompt of the queue. The turn ends by the `result` of the agent. With no `result` in `AGENT_INTERRUPT_WAIT`, the engine stops the process (6.2), and the turn ends by the note `exit`.

## 8. Approvals

1. `control_request` `can_use_tool` gives `approval_requested`: `request_id` (of the frame), `tool_name`, `title` (`display_name`, else the tool name), `description`, `input_json` (all cut as in 5.6), `item_id` (the `tool_use_id`), and the options `ALLOW_ONCE` and `DENY`.
2. `answer_approval { chat_id, request_id, decision, message }`. For a pending request the engine writes the note `approval` (the outcome, by `USER`) first, then the line to the agent:
   - `ALLOW_ONCE`: `{"type":"control_response","response":{"subtype":"success","request_id":…,"response":{"behavior":"allow","updatedInput":<the input of the request>}}}`
   - `DENY`: `…"response":{"behavior":"deny","message":<message, or "The user denied this tool use.">}}}`
   Both lines are the ones of the fixtures `allow` and `deny`. A kill of the engine between the note and the line: the process is gone too, and the turn fails by 6.5.
3. A decision that is not `ALLOW_ONCE` or `DENY`: `INVALID_ARGUMENT`. `ALLOW_SESSION` is in the schema and not offered (section 14, decision 17).
4. An answer for a request that is not pending answers `done` and changes nothing: an answer is idempotent, and two devices can press at the same moment. The first one counts.
5. A pending approval ends with `EXPIRED` when the process ends, and with `CANCELLED` (by `AGENT`) when the agent takes it back or the turn ends with the request still open (5.3). The decoder makes these events from the frames: the engine writes the note `approval` only for an answer of the owner.
6. The pending approvals of a chat are in the state of the decoder. After a restart of the engine they are all `EXPIRED`: the process is gone (6.5).
7. The engine never answers an approval by itself. No setting allows a tool for every chat in part 3: the owner's own Claude settings (`permissions` in his `settings.json`) already do that inside the agent.
8. An approval can also be a question of the engine (CONTRACTS-4.md section 9): its `request_id` starts with `hub-`, `server` is set, and its options are `ALLOW_ONCE`, `ALLOW_ALWAYS` and `DENY`. Its answer writes no line to the agent. `ALLOW_ALWAYS` on a question of the agent, and `choice_id` on a question of the engine, are `INVALID_ARGUMENT`. The device `cli` may not answer a question of the engine (`FAILED_PRECONDITION`).

## 9. The store

Migration `0002_part3.sql`. `SCHEMA_VERSION` becomes 2.

```
chat          chat_id PK, workspace_id FK, agent, account, title, model, effort,
              native_session_id, last_seq, cuts, created_ms, active_ms,
              parent_chat_id (part 4, migration 0005)
chat_turn     chat_id FK, turn_no (from 1), turn_id, first_seq, segment, offset,
              decoder_version, decoder_state, PK (chat_id, turn_no)
chat_prompt   chat_id FK, prompt_id, state (accepted | delivered | cancelled),
              segment, offset, accepted_ms, PK (chat_id, prompt_id)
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

1. `chat_turn` gets its row when a turn starts: the place of the `turn` note, the sequence number that the first event of that note gets, and the state of the decoder **before** that note. **The events of turn N** are those with a number from `first_seq(N)` to `first_seq(N+1) - 1`, and to `last_seq` for the newest turn. The events before `first_seq(1)` (accepted prompts, a first process start) belong to no turn: a read of them starts at the start of the journal with a new decoder. Reading from turn N: make the decoder from the state of its row, read the journal from its place, number from its `first_seq`.
2. `chat_prompt`: the place is the one of the `prompt` note. `segment`/`offset` let the engine read the blocks again.
3. The three usage tables hold no content (section 21). `usage_turn`: one row for each `ModelUsage` of the `usage_updated` of a `result`. A token column is NULL when the event does not set it. `status` is the status of the turn. A turn with no `ModelUsage` (an interrupt before any answer) gets no row. `tool_call`: one row at the last `item_completed` of a tool call. `source` is `builtin`, or `mcp:<server>` for a tool name `mcp__<server>__<tool>`. `approval` is NULL, `allow_once`, `deny`, `expired` or `cancelled`. `duration_ms` is the time from the `item_completed` with `RUNNING` (the `assistant` frame of the call) to the one with its result. `limit_sample`: one row for each window of each `ratelimit_updated`, with the trigger `event`.
4. The usage tables are derived: `bastion chat rebuild-usage` (card E37) removes the rows of a chat and folds its journal again. The fold is one pure function (card E35): `fold(context, events) -> rows`.
5. A chat row is removed only with its workspace (part 6): `chat_removed` is never sent in part 3. `ON DELETE` of `chat` to `workspace` is `RESTRICT`.
6. `workspace.checkpoint_seq` (part 2) is the highest checkpoint number of the workspace. The engine sets it with each row of `checkpoint`.

## 10. Checkpoints (card E38)

ARCHITECTURE.md section 22.4 holds the method. What it leaves open:

1. The ref: `refs/bastion/cp/<workspace_id>/<n>`, in the git folder of the project, `n` from 1. The store row is written after the ref. A ref with no row (the engine stopped between the two) is found at the next checkpoint of that workspace: `n` is one more than the highest of the refs and the rows.
2. Kinds: `BEFORE_PROMPT`, `TURN_END`, `BEFORE_RESTORE`.
3. The commit: the tree of the temporary index, the parents `HEAD` and (when it exists) the checkpoint before, the author and committer `Bastion <bastion@localhost>` with the time of the host, the message `bastion checkpoint <n> <kind>\n\nbranch: <branch>\nturn: <turn_id>\nskipped: <JSON list>`. `git commit-tree` runs with `GIT_CONFIG_GLOBAL` of the organization and the four `GIT_AUTHOR_*` / `GIT_COMMITTER_*` variables, so no identity of the owner is needed and no signing happens (`-c commit.gpgsign=false`).
4. A checkpoint whose tree and `HEAD` equal those of the checkpoint before is not made: the answer is the one before. So an idle turn costs no ref.
5. Every command of this rule runs with `GIT_INDEX_FILE` set to the temporary index. The temporary index starts as a hard link to the owner's index of the worktree (third version, test 17: git then reads only the files whose size or time changed; git replaces an index by a rename, never in place, so the owner's index never changes; a copy is not used, because a new file time would make git trust a file changed in the same second). With no index, or where a link cannot be made: `git read-tree HEAD`. Then `git add -u` for the files that the index tracks, then the list of the files that git does not track and does not ignore (`git ls-files --others --exclude-standard -z`). So a file that the owner staged is in the checkpoint, also above `CHECKPOINT_FILE_MAX_BYTES` (git holds its bytes already). Two cases are not in it, and that is accepted: an ignored file that the owner took out of the index (`git rm --cached`), and the edit of a file that the owner marked `--assume-unchanged` or `--skip-worktree`. `.context/` and the shared folders are never in the list: the exclude file of the project ignores them (CONTRACTS-2.md 6.3). A file above `CHECKPOINT_FILE_MAX_BYTES` goes to the `skipped` list (path and size) and not into the index. At most `CHECKPOINT_SKIPPED_MAX` entries are recorded, then one entry `…` whose size is the count of the rest. The others are added with `git --literal-pathspecs add --pathspec-from-file=<file> --pathspec-file-nul`. A folder in the list that is a git repository of its own becomes a link entry with no content: its files are not inside. Such a folder with no commit yet (`git init`) cannot be a link entry, and `git add` would refuse the whole list: it is left out of the list and goes to `skipped`, with its path as git printed it (`sub/`) and the size 0. A file name is taken as its bytes: a name that is not UTF-8 is inside as every other one (in `skipped` and in a message it is shown with replacement characters).
6. One checkpoint or restore of a workspace at a time. The temporary index is `<git dir of the worktree>/bastion-index-<random>`, with the two lists `bastion-list-<random>` and `bastion-keep-<random>` beside it. They are removed in every case. A kill of the engine can leave them: each checkpoint first removes every file of the git folder of the worktree whose name starts with `bastion-index-`, `bastion-list-` or `bastion-keep-` (the caller holds the line of the workspace, so none is in use).
7. `restore_checkpoint { workspace_id, n, chat_id }`: refused with `FAILED_PRECONDITION` while a turn of a chat of that workspace runs, and when `HEAD` does not name the branch that the checkpoint recorded (the owner changed the branch: a reset would move the wrong one). It makes a `BEFORE_RESTORE` checkpoint, then runs three commands with the real index: `git read-tree <tree of BEFORE_RESTORE>` (the index now knows every file of the present state, the untracked ones too), `git read-tree --reset -u <tree of N>` (the files become those of N, and a file that the present state holds and N does not is removed), `git reset -q <head of N>` (the branch and the index go to the `HEAD` of then, the files stay). Ignored files and skipped files are not touched. Before the three commands, the restore is refused with `FAILED_PRECONDITION` when a path that the `BEFORE_RESTORE` checkpoint left out (a file above `CHECKPOINT_FILE_MAX_BYTES`, a repository with no commit) is in the tree of N: the files of N would replace it, and no checkpoint keeps a copy. The message names the file by its relative path, and no file changed. When the second or the third command fails, the engine runs `git read-tree HEAD` (the index is then not left with every file staged) and answers with the first error. An error of git is answered as `TOOL_FAILED` with a fixed text: what git printed can hold a path of the host, and stays in the log. The command runs beside later commands and its result is stored (11.1).
8. The notes. A checkpoint of 6.4 writes the note `checkpoint` into the chat of that turn, with the number that was made or found (rule 4), so that every turn knows its two checkpoints. `restore_checkpoint` writes the note `restore` into the chat that `chat_id` names (the chat where the owner pressed "Restore to here"). An empty `chat_id`: no note. Part 3 cuts no chat back: the capability `rewind` is not reported (ARCHITECTURE.md section 17). A workspace of a project of kind `FOLDER` has no checkpoints: 6.4 skips both steps and writes no note, and `restore_checkpoint` answers `FAILED_PRECONDITION`.
9. `list_checkpoints { workspace_id }` gives the rows, newest first, at most `CHECKPOINT_LIST_MAX`. `diff_checkpoints` is part 6 (review).

## 11. Commands and the `session:` stream

### 11.1 Commands

| Command | Result | Errors |
|---|---|---|
| `create_chat { workspace_id, account, model, effort }` | `chat` | `NOT_FOUND` (the workspace; an account that is not `a` and not an account of the organization), `FAILED_PRECONDITION` (the workspace is not `READY`), `LIMIT_EXCEEDED` (`CHATS_MAX` for one workspace) |
| `update_chat { chat_id, title?, model?, effort? }` | `chat`. Only a field that is set changes. A model change with a live process sends `set_model` (6.3) before the next prompt. A model that is set back to empty has no such line: the engine stops the idle process (reason `stopped`), or stops it at the end of the turn that runs, and the next process starts with no `--model`. A prompt that waits then starts that process. `effort` counts from the next start of a process | `NOT_FOUND`, `INVALID_ARGUMENT` (a title above `CHAT_TITLE_MAX` characters or with a control character) |
| `send_prompt { chat_id, prompt_id, blocks }` | `prompt` (`PromptStatus`: the ID and the state) | `NOT_FOUND`, `INVALID_ARGUMENT`, `LIMIT_EXCEEDED` (section 7) |
| `send_prompt { …, steer }`, `steer_prompt { chat_id, prompt_id }` | `prompt` | Section 18.4 |
| `cancel_prompt { chat_id, prompt_id }` | `done` | `NOT_FOUND`, `FAILED_PRECONDITION` |
| `interrupt_chat { chat_id, cancel_queued }` | `done` | `NOT_FOUND` |
| `answer_approval { chat_id, request_id, decision, message }` | `done` | `NOT_FOUND` (the chat), `INVALID_ARGUMENT` |
| `stop_chat { chat_id }` | `done`. Stops the process (6.2). The queue stays | `NOT_FOUND` |
| `retry_chat { chat_id }` | `done`. Starts the head of the queue (7.4) when no turn runs | `NOT_FOUND` |
| `read_events { chat_id, before_seq }` | `events`: stored events with a number below `before_seq`, oldest first, with no gap, ending at `before_seq - 1`. As many as fit in `READ_EVENTS_MAX_BYTES` when encoded, and at least one. `first_seq` is the number of the first one. The client asks again with `before_seq = first_seq` until `first_seq` is 1 | `NOT_FOUND`, `INVALID_ARGUMENT` (`before_seq` below 2 or above `last_seq + 1`) |
| `list_checkpoints`, `restore_checkpoint` | Section 10 | |

All are commands of the upper engine (CONTRACTS-2.md section 5). A result that fits in no message frame is answered as an error of that command (`INTERNAL`), never with silence. The result of `create_chat` and of `restore_checkpoint` is stored for a repeated `command_id`. The others are not stored and are safe to repeat: `send_prompt` by its `prompt_id`, `answer_approval` by rule 4 of section 8, the rest by what they do. `restore_checkpoint` and `stop_chat` run beside the later commands of their connection: a process that does not listen takes `AGENT_STOP_WAIT` and `AGENT_KILL_WAIT` to stop.

Part 4: `hub_call` runs beside the later commands of its connection. `model` of `create_chat` and `update_chat` is empty or a model name (CONTRACTS-4.md 13.2 rule 3: no space, no control character, not starting with `-`, at most `SUBAGENT_MODEL_MAX_BYTES`), else `INVALID_ARGUMENT` "Not a model name: <model>."

### 11.2 The stream `session:<chat_id>`

1. `Subscribe.position` is `{ epoch, at }`: `at` is the last `seq` that the client holds. The epoch of a session stream is `DECODER_VERSION * 65536 + (chat.cuts mod 65536)`. So it changes with a decoder that gives other events, and with a journal that lost its end (6.5): in both cases the numbers that a client holds can mean other events. This is the rule of CONTRACTS.md 6.1 rule 3 for this stream: a start of the engine with no cut changes no number, so it needs no new epoch.
2. The engine answers `resume_reset` with a `SessionReset` when the client has no position (`FIRST`), another epoch (`NEW_EPOCH`), an `at` above `last_seq` (`AHEAD`), or an `at` below the first number of the turn that is `SESSION_REPLAY_TURNS` turns before the newest (`TOO_FAR_BEHIND`). `SessionReset` holds the `Chat`, the queue (each accepted prompt with the preview of 5.3), the pending approvals, and `seq`: the number before the first event that follows. An encoded `SessionReset` is at most `SESSION_RESET_MAX_BYTES`, so it fits in one message frame, and nothing is left out for that: the inputs of the pending approvals get half of that size, in their order, and an approval after it is sent with `input_cut` true and the input `{"cut":true}`; then the previews of the queue share what is left, each text is cut further, and `cut` of its prompt is true. Then the engine sends the stored events from the first one of the turn that is `SESSION_REPLAY_TURNS - 1` turns before the newest (from number 1 for a chat with fewer turns, and for a chat with no turn), then goes live. The client asks for older events with `read_events`.
3. Else it answers `resume_current`, and sends every stored event with `seq` above `at`, then goes live.
4. Live: each stored event as one `session_event` with its `seq`, in order, with no gap. Transient events come between them with `seq` 0.
5. A subscriber that comes while an item streams gets, right after the stored events, one transient `item_started` for each item that streams and one `item_delta` for each of its channels with the text so far and `offset` 0. The engine keeps that text in memory, at most `OPEN_ITEM_TEXT_MAX_BYTES` for an item: above that the delta holds the end, `cut` is true, and `offset` is the count of bytes that are not sent.
6. A slow subscriber. Each subscriber has a queue of `SESSION_SUBSCRIBER_QUEUE` events. A subscriber whose queue is full loses its place: the engine sends it a `resume_reset` again (reason `TOO_FAR_BEHIND`) and goes on as in rule 2. Nothing is dropped in silence, and the agent never waits for a client.
7. Errors of the subscribe: `NOT_FOUND`.
8. A message of this stream that fits in no message frame all the same (a fault of the engine) is not dropped in silence: the engine logs it and ends the stream with a `stream_error` (`ended` true, `INTERNAL`). The client subscribes again.

## 12. Limits

The Rust names are in `engine/core/src/limits.rs`. All come from the lead (section 14), except where the last column names ARCHITECTURE.md.

| Name | Value | What | From |
|---|---|---|---|
| `JOURNAL_RECORD_HEAD` | 17 bytes | The head of a record | L |
| `JOURNAL_RECORD_MAX_BYTES` | 67,108,864 (64 MiB) | The payload of one record: one frame | L |
| `JOURNAL_SEGMENT_MAX_BYTES` | 67,108,864 (64 MiB) | A segment at which the next one starts | L |
| `SESSION_EVENT_MAX_BYTES` | 917,504 | One encoded `SessionEvent`. Below `MAX_MESSAGE_FRAME` (1,048,576) | L |
| `ITEM_TEXT_EVENT_MAX_BYTES` | 524,288 | The text of a text or reasoning item, or of one text block of a prompt, in an event | L |
| `ITEM_BLOCKS_EVENT_MAX_BYTES` | 786,432 | The blocks of one message in an event, all together | L |
| `EVENT_TEXT_MAX_BYTES` | 65,536 | A notice, the description of an approval, or the error message of a turn, in an event | L |
| `EVENT_NAME_MAX_BYTES` | 512 | An ID, a name, a model, a version, a status or a path that an event takes from a frame or a note | L |
| `EVENT_LIST_MAX` | 512 | Entries of one list of an event (tools, commands, capabilities, limit windows, models, blocks) | L |
| `PROMPT_PREVIEW_MAX_BYTES` | 4,096 | The text of one block of an accepted prompt in its event and in a reset | L |
| `TOOL_OUTPUT_EVENT_MAX_BYTES` | 262,144 | The output of a tool call in an event. The start is kept | L |
| `TOOL_INPUT_EVENT_MAX_BYTES` | 262,144 | The input of a tool call in an event | L |
| `OPEN_ITEM_TEXT_MAX_BYTES` | 524,288 | The text of a streaming item that the engine keeps for a late subscriber | L |
| `CHAT_TITLE_MAX` | 80 characters | The title of a chat: the one that the engine makes from a prompt, and the one that the owner sets | L |
| `TOOL_TITLE_MAX` | 80 characters | The title of a tool call | L |
| `CHATS_MAX` | 200 | Chats of one workspace | L |
| `PROMPT_BLOCKS_MAX` | 50 | Blocks of one prompt | L |
| `PROMPT_TEXT_MAX_BYTES` | 524,288 | The text of one prompt, all blocks together | L |
| `ATTACHMENT_IMAGE_MAX_BYTES` | 5,242,880 (5 MiB) | An attached picture above this goes to the agent as its path, not as a picture | L |
| `PROMPT_QUEUE_MAX` | 20 | Accepted prompts of one chat that wait | L |
| `AGENT_PROCESSES_MAX` | 20 | Agent processes at one time (test 13 runs 20) | A 16 |
| `AGENT_INIT_WAIT` | 60 seconds | For the answer to `initialize`: silence of the agent while no hook runs (30 failed 2 starts of 20 on the loaded 14, test 13) | L |
| `AGENT_INIT_MAX` | 180 seconds | For the answer to `initialize`, hooks or not | L |
| `AGENT_STOP_WAIT` | 5 seconds | After stdin closed, before `SIGTERM` | L |
| `AGENT_KILL_WAIT` | 2 seconds | After `SIGTERM`, before `SIGKILL` | L |
| `AGENTS_STOP_MAX` | 12 seconds | A planned stop of the engine waits this long for the agent processes: `AGENT_STOP_WAIT` and `AGENT_KILL_WAIT`, and a margin of 5 seconds | L |
| `AGENT_INTERRUPT_WAIT` | 15 seconds | For the `result` after an interrupt | L |
| `AGENT_IDLE_STOP` | 3,600 seconds | An idle process is stopped | A 7.2 |
| `AGENT_STDERR_LINE_MAX` | 4,096 bytes | Of one stderr line in the log of the engine | L |
| `SESSION_REPLAY_TURNS` | 20 | Turns that a reset of a `session:` stream sends | L |
| `SESSION_RESET_MAX_BYTES` | 786,432 | One encoded `SessionReset`. Below `MAX_MESSAGE_FRAME` | L |
| `READ_EVENTS_MAX_BYTES` | 786,432 | Encoded events of one `read_events`. One event alone can be above it, and still fits in a frame | L |
| `SESSION_SUBSCRIBER_QUEUE` | 2,048 | Events that wait for one subscriber | L |
| `CHECKPOINT_FILE_MAX_BYTES` | 10,485,760 (10 MiB) | An untracked file above this is skipped | A 22.4 |
| `CHECKPOINT_SKIPPED_MAX` | 200 | Skipped files that one checkpoint records | L |
| `CHECKPOINT_LIST_MAX` | 500 | Rows of one `list_checkpoints` | L |
| `UPLOAD_CHUNK_MAX_BYTES` | 524,288 | The data of one `upload_attachment` | L |
| `ATTACHMENT_MAX_BYTES` | 33,554,432 (32 MiB) | One attached file | L |
| `UPLOAD_PART_MAX_AGE` | 86,400 seconds | An upload that did not end is removed at an engine start after this | L |
| `HUB_MESSAGE_MAX_BYTES` | 262,144 | One JSON-RPC message between the agent and the hub, both ways | L |
| `PROBE_MIN_INTERVAL` | 30 seconds | At most one limit probe for an account in this time | A 21 |
| `PROBE_BACKOFF_FIRST` | 300 seconds | The wait after a probe that gave no window | L |
| `PROBE_BACKOFF_MAX` | 3,600 seconds | The longest wait between two probes that give no window | L |
| `PROBE_WAIT` | 30 seconds | For the answer of a probe process | L |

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
<when the workspace has a port:> A dev server must listen on the port in $BASTION_PORT (<port>). The <PORT_BLOCK> ports from it are free for this workspace.
```

A line whose condition is false is left out. For a project of kind `FOLDER` the first line is `You work in the folder of the project "<project name>". It is not a git repository.`

**Since the third version.** The upload of attachments is section 15, the tool hub section 16, the limit probe section 17. `doctor` has the checks `claude` (found, version) and `chats` (every journal opens), from card E37.

## 14. What the lead decided in P3.0

| # | Decision | Why |
|---|---|---|
| 1 | Every stored event comes from the journal: the engine writes its own notes (section 4) into it. The partial frames are not journaled, and their events are transient with `seq` 0 | ARCHITECTURE.md 4.5 keeps partial frames out. With notes in the journal, one code path makes the live chat and the reread chat, and a decoder fix can derive everything again |
| 2 | The epoch of a `session:` stream is made of `DECODER_VERSION` and the count of cuts of the journal of that chat (11.2). A decoder fix that changes events makes every client read the chat again | Sequence numbers are positions in the derived list. They are only stable for one decoder |
| 3 | The state of the decoder is saved at each turn start (`chat_turn`). A chat is read from a turn on, never from the middle of one | A long chat opens fast with no second copy of its content |
| 4 | `DELIVERED` means that the engine wrote the note `turn`. The flag `--replay-user-messages` of ARCHITECTURE.md 7.2 is **not** on the command line | The engine knows what it wrote: it needs no echo. An echo of a prompt with a picture would put the picture into the journal a second time, as a frame of the agent. A `user` frame with `isReplay` (the fixture `model-change` has one, for the answer of a model change) gives no event |
| 5 | A prompt that comes while a turn runs waits in the queue of the engine until the turn ends, unless the client asks to steer it into the running turn (section 18, 5 Dec 2026) | The agent can take a message in a running turn ("steer"), and no fixture shows what it then does. The queue is the Must of the owner's data |
| 6 | Agent processes end with the engine. A deploy of the engine during a turn fails that turn | The Keeper passes PTY descriptors. An agent process talks on pipes, and to keep it alive the Keeper would have to hold both pipes and the engine would have to read on from the right byte. That is a design of its own. Until then: deploy when no chat runs, and `bastion chat list` shows which run |
| 7 | No `-p` on the command line | The fixture `no-print` shows the same frames, and `-p` is about to mean `--bare` |
| 8 | The config folder of an account comes from its alias: `a` is the default folder with `CLAUDE_CONFIG_DIR` not set, `<x>` is `~/.claude-<x>` | The owner's layout, and the finding of test D4 for account a. No new setting |
| 9 | The pinned binary is one setting, `claude_path`. `bastion agents update` and the 14-day notice wait for P3.10 (the contract suite) | The suite must exist before a command can run it |
| 10 | A checkpoint that would equal the one before is not made | "Before each prompt and at the end of each turn" would make two refs for each turn that changes nothing |
| 11 | A restore is refused while a turn of that workspace runs, and when the branch is not the one of the checkpoint | The agent would write into files that change under it. A reset of another branch would move the wrong branch |
| 12 | Part 3 never cuts the chat back at a restore | ARCHITECTURE.md section 17: the rewind commands of the agents are not tested |
| 13 | The engine never answers an approval by itself | The owner's own Claude settings already allow what he wants allowed |
| 14 | `tool_call.source` is `mcp:<server>` for an MCP tool, not `hub:<server>` | The hub does not exist yet. When it does, its tools are the MCP tools of one known server name |
| 15 | The usage of a turn is the difference of two `result` frames of one process, by model. Sub-agents get no row of their own (`subagent_of` stays NULL) | No fixture holds a sub-agent. `modelUsage` already counts its tokens under its model |
| 16 | The idle stop looks only at the chat: `IDLE` and an empty queue for one hour. The two other conditions of ARCHITECTURE.md 7.2 (no background task runs, no scheduled task is pending) are not checked | No fixture holds a frame of a background task or of a scheduled task, so the decoder cannot know. The cost: a background command of the agent that runs more than an hour after the last turn ends with the process |
| 17 | The owner can allow once or deny. "Allow for this session" is not offered | The only suggestion in the fixtures is `setMode acceptEdits`, which allows every edit of the session and not this tool. No fixture recorded the answer with `updatedPermissions`, and a suggestion with another destination would write into the owner's settings files. It needs one recorded scenario first |
| 18 | The state of a chat comes from the notes and from `can_use_tool` and `result`, not from the `session_state_changed` frames | Those frames come only with a variable in the environment of the agent (research/02), and the recorder probably had it from the tool that started it. The engine removes such variables (6.2) |
| 19 | `read_events` pages by sequence number, not by turn. A reset of a stream sends the newest `SESSION_REPLAY_TURNS` turns | One turn can be larger than a message frame |
| 20 | Every message of part 3 fits in one message frame: texts in events are cut (5.6), a reset holds previews of the queue, and the text of a prompt is at most 512 KiB | CONTRACTS.md section 5 |
| 21 | A lost end of a journal (a crash of the host before a `sync`) changes the epoch of that chat's stream | The numbers that a client holds can then mean other events |
| 22 | The content of the agent (tool inputs and outputs, texts) can hold paths of the host and is not under the leak rule. Every field that the engine fills is | An agent names the files that it works on. A terminal shows paths too |
| 23 | An attachment goes to the host by the command `upload_attachment`, in parts of at most 512 KiB, and a part that came already is answered with the count that the host holds | One path for Local and for a host. A message frame is 1 MiB. A cut connection goes on from where it stopped, with no error |
| 24 | An attachment is at most 32 MiB. A picture above 5 MiB is sent to the agent as its path (rule of 6.3) | A larger file is a file of the project, not an attachment |
| 25 | The hub is in the engine. The agent reaches it through `bastion mcp`, a program that only carries lines between its stdin and stdout and the engine | Part 4 adds the outside MCP servers and their logins to the engine: the hub must be where those live. A stdio server is the one form that every agent takes |
| 26 | The hub of part 3 has one tool, `workspace_info`. It is read-only, so the engine passes it to `--allowedTools` and the agent uses it with no question | It proves the path for every agent. A question for a tool that reads the name of a branch would be noise. The engine still never answers a question (decision 13): the agent does not ask one |
| 27 | The limit probe is a one-shot `claude -p` process with `/usage`, for each account, never in the process of a chat | Test 14. A probe in a chat process puts its text in that chat. One-shot: 2 to 3 seconds, and no process to keep alive |
| 28 | A probe runs at a `send_prompt` that the engine accepted (trigger `turn_start`) and at each `result` (trigger `turn_end`), at most one for an account in 30 seconds, and less often after a probe with no window (5 minutes, then twice as long each time, at most 1 hour) | On 12 Nov the usage service of account a answered no window for about 1.5 hours ("rate limited"). The owner's own tool `claude-lb` asks the same service |
| 29 | A probe sample is stored with the trigger of the first chat that asked for it. Two turns that share a probe share its row. The mark `shared` of ARCHITECTURE.md section 21 is not stored: the dashboard of part 6 derives it from turns of the same account that overlap | The table holds what was measured, once |
| 30 | The window of a probe sample keeps the name that `/usage` prints, for example `Current week (all models)` | Rule 5 of section 21: native names. The dashboard of part 6 maps names |
| 31 | The probe samples go to the store and to `bastion limits`. The app does not show them in part 3 | The dashboard of part 6 reads them. No view of part 3 has a place for them |

## 15. Attachments (card E39, and card A24 in the app)

### 15.1 The command

`upload_attachment { workspace_id, upload_id, name, media_type, total_bytes, offset, data, last }` gives `upload { path, received, complete }`.

1. `upload_id` is a UUID v4 that the client makes, one for each file. `name` is the name of the file as the owner had it. `media_type` is what the client knows, for example `image/png`; the engine does not look into the bytes.
2. The engine writes the parts into `<workspace>/.context/attachments/<upload_id>/.part` (folders mode 0700, file mode 0600). The folder `.context` of the workspace exists (CONTRACTS-2.md section 6); the engine makes `attachments/` and the folder of the upload when they are missing.
3. **Order.** `offset` must be the count of bytes that the engine holds for that upload (`received`). A part with another offset changes nothing and is answered with `received` and `complete` false: the client then sends from `received`. So a part that is sent again after a cut is no error, and nothing is written twice.
4. `data` is 0 to `UPLOAD_CHUNK_MAX_BYTES` bytes. `total_bytes` is the size of the whole file, the same in every part, at most `ATTACHMENT_MAX_BYTES`. A part that would pass `total_bytes`: `INVALID_ARGUMENT`.
5. **The end.** A part with `last` true, when `received` then equals `total_bytes`: the engine calls `fsync` on the file, renames `.part` to the clean name (15.2) in the same folder, and answers `complete` true and `path` `.context/attachments/<upload_id>/<clean name>`. `last` true with fewer bytes: `INVALID_ARGUMENT`. A `last` part for an upload that is complete answers the same again.
6. Errors: `NOT_FOUND` (the workspace), `FAILED_PRECONDITION` (the workspace is not `READY`), `INVALID_ARGUMENT` (an `upload_id` that is not a UUID v4, a `media_type` that is not `<type>/<subtype>` of at most 100 printable ASCII characters with no space, the sizes of rule 4 and 5), `TOOL_FAILED` with a fixed text for a write that failed (the text of the system error can hold a path, and stays in the log).
7. The result is not stored for a repeated `command_id`: the command is safe to repeat by rule 3.
8. **Old parts.** At its start the engine removes every `.part` file under `.context/attachments/` of each workspace that is older than `UPLOAD_PART_MAX_AGE`, and the folder of that upload when it is then empty. A complete attachment is never removed by the engine.

### 15.2 The clean name

From `name`: the part after the last `/` or `\`; every control character (below 0x20, and 0x7F) becomes `_`; spaces at both ends are removed; cut to at most 200 bytes of UTF-8 at a character boundary (the extension is kept when the name has one of at most 16 bytes: the cut is made before it). A name that is then empty, `.` or `..`, or that starts with `.`: `attachment` plus the extension when there is one. So the path always has the form of 7.2, and `send_prompt` takes it.

### 15.3 In the app (card A24)

The owner pastes or drops a picture or a file, or picks one with the paperclip. The app reads the bytes (a picture from the pasteboard is written as PNG), makes an `upload_id`, and sends the parts in order. The chip of the attachment shows the share sent. At a cut it asks again from `received`. When `complete` comes, the chip is ready, and a send puts the attachment block (`path`, `media_type`) after the text block of the prompt. Removing a chip does not remove the file on the host.

## 16. The tool hub (cards E40 and the lead's wiring)

### 16.1 The parts

```
claude ──stdio── bastion mcp --chat <chat_id> ──local socket── engine (the hub)
```

`bastion mcp` is a sub-command of the tool. It connects to the engine as the tool does (the local socket and its token), reads one JSON-RPC message for each line of its stdin, sends each as the command `hub_call { chat_id, message }`, and writes the `reply` of the answer as one line to its stdout when it is not empty. It writes nothing else to stdout: its errors go to stderr. It ends at the end of its stdin, and when the engine closes the connection (exit status 1 then). It keeps the order of the messages: one call at a time. Part 4: this becomes the rule of CONTRACTS-4.md 5.5 (calls side by side).

### 16.2 The hub

The engine answers `hub_call` with `hub_reply { reply }`: a JSON-RPC message, or empty for a notification. `chat_id` must name a chat of the engine (`NOT_FOUND`). A `message` of more than `HUB_MESSAGE_MAX_BYTES` is `INVALID_ARGUMENT`. Every other fault is a JSON-RPC error in `reply`, never an error of the command, so the agent sees it.

The methods (MCP, the version that the agent names):

| Method | Reply |
|---|---|
| `initialize` | `protocolVersion`: the one of the request when it is one of `2025-11-25`, `2025-06-18`, `2025-03-26`, `2024-11-05`, else `2025-06-18`. `capabilities`: `{"tools":{}}`. `serverInfo`: `{"name":"bastion","version":<the build of the engine>}` |
| `notifications/initialized`, any notification (no `id`) | Empty |
| `ping` | `{}` as the result |
| `tools/list` | The tools of 16.4, with `name`, `description` and `inputSchema`. No paging: `nextCursor` is not set |
| `tools/call` | The result of the tool: `{"content":[{"type":"text","text":…}],"isError":false}`. A tool that is not known: the JSON-RPC error -32602 with the message `unknown tool <name>`. A tool that fails: `isError` true and the text of the fault |
| Any other method | The JSON-RPC error -32601 `method not found` |
| A line that is not a JSON object, or has no `method` | The JSON-RPC error -32700 or -32600, with `id` null |

The hub is a pure function of the message and of what the engine knows of the chat (its workspace, project, organization, host): `hub::handle(message, &HubContext) -> Option<String>`. The engine fills `HubContext` for each call.

Part 4: the engine answers with `hub::step` (CONTRACTS-4.md 5.2, 5.3); `handle` stays for the tests of part 3.

### 16.3 The entry of the agent

The engine adds to the command line of 6.2, at each start of a process:

```
--mcp-config {"mcpServers":{"bastion":{"type":"stdio","command":"<tool>","args":["--root","<root>","mcp","--chat","<chat_id>"]}}}
--allowedTools mcp__bastion
```

Part 4: `--allowedTools mcp__bastion`, the whole hub (CONTRACTS-4.md 5.4).

`<tool>` is the program `bastion` in the folder of the running `bastiond` (the two always ship together: `/opt/bastion/bin`, the `Helpers` of the app bundle, the folder of the Local service). The owner's own MCP servers stay: the engine never passes `--strict-mcp-config` to a chat. The name of the server is `bastion`, so the tools are `mcp__bastion__<tool>` for the agent, and `tool_call.source` is `mcp:bastion` (decision 14).

### 16.4 The tools of part 3

Part 4 adds the tools `run_agent` and `device_run`, and the tools of the outside servers (CONTRACTS-4.md sections 5, 13 and 14).

`workspace_info`, with no argument (`inputSchema` `{"type":"object","properties":{}}`). A line with an empty value is left out (a plain folder has no branch). Description: `Where this chat works: the project, the branch and its base, the port block, the shared folders and the host.` The text, one fact on each line:

```
project: <name>
host: <name of the host>
folder: <the folder of the workspace>
branch: <branch>, made from <start_ref>
ports: <port> to <port + PORT_BLOCK - 1>   (the line is left out with no port)
shared folders: <paths joined with ", ">  (left out with none)
attachments: .context/attachments/
```

The folder is a path of the host: this is content for the agent, as in a terminal (decision 22), and it never goes into a field that the engine sends to the app.

## 17. The limit probe (P3.6, the lead; card E41 reads the text)

### 17.1 The process

```
<claude> -p --input-format stream-json --output-format stream-json --verbose --strict-mcp-config --setting-sources ""
```

In the folder `<root>/state/probe/` (made when missing, empty), with the environment of the engine, the variables of 6.2 removed, and `CLAUDE_CONFIG_DIR` by the rule of section 3.2 for the account. stdin gets one line, `{"type":"user","message":{"role":"user","content":[{"type":"text","text":"/usage"}]}}`, and is closed. The engine reads stdout up to the `result` frame, at most `PROBE_WAIT`, then stops the process as in 6.2 with no wait for its input. Nothing of a probe goes into a journal.

### 17.2 The text

`result` of the frame holds the text that `/usage` prints (fixtures `tests/fixtures/limit-probe/usage-b.txt`, and `usage-a-no-windows.txt` for an account whose usage service did not answer). `usage_text::parse_usage(text, now_ms, zone_file) -> Vec<ProbeWindow>` (card E41, `engine/agent/src/claude/usage_text.rs`):

1. A window is a line of the form `<name>: <percent>% used` with an optional ` · resets <when>` after it. `<name>` has no `:`, `<percent>` is a number with an optional fraction. Every other line is ignored. No such line: no window.
2. `<when>` is `[<Mon> <day>[, <year>] at ]<hour>[:<minute>](am|pm) (<zone>)`. `<Mon>` is the English short month. With no date: today in that zone, or tomorrow when that time has passed. With no year: the year that puts the date closest to now. `<zone>` is an IANA name that does not start with `/`; its offset at that local time comes from the zone file `/usr/share/zoneinfo/<zone>` (TZif, versions 1 to 4): `zone_file(<zone>)` gives its bytes (the engine reads the file; a test passes its own). A name with a character other than letters, digits, `_`, `+`, `-` and `/`, or with `..`: no time. A `<when>` that does not fit, or a zone that cannot be read: `resets_at_ms` is not set; the percent is still kept.
3. The status of a window is `allowed` below 100 percent, `limited` at 100 or more.

### 17.3 When a probe runs

1. At a `send_prompt` that the engine accepted (not a repeat), trigger `turn_start`, and at each `result` of a turn, trigger `turn_end`, for the account of that chat. The probe runs beside the chat: no command and no turn waits for it.
2. One probe at a time for an account. A request while a probe of that account runs, or within `PROBE_MIN_INTERVAL` of the start of the last one, makes no new probe.
3. A probe that gives no window, or fails (the program is not found, no `result` in time, an exit with no frame): the next probe of that account waits `PROBE_BACKOFF_FIRST`, then twice as long after each such probe, at most `PROBE_BACKOFF_MAX`. A probe with a window ends the back-off. The engine logs each failure with its cause, once for each change between "works" and "fails".
4. The engine runs no probe for an account with no chat that sends.

### 17.4 The rows

Each window of a probe is one row of `limit_sample`: `ts_ms` the time of the start of the probe, `account`, `agent` `claude`, `window` the name, `used_percent`, `resets_at_ms`, `status`, `source` `probe`, `trigger` and `chat_id` and `turn_id` of the request that started the probe (`turn_id` empty for `turn_start`: the turn has no ID before its note; the prompt is known by the time). `bastion limits` prints the newest sample of each window of each account: account, window, percent, reset time, age.

## 18. Steering: a prompt into the turn that runs (5 Dec 2026)

The owner, 28 Nov 2026: "I want steering. I love when I can steer my AIs rather than queue the messages." Decision 5 changes: a prompt that comes while a turn runs still waits in the queue, **unless the client asks to steer it**. Every rule of sections 6 and 7 holds for a prompt that is not steered.

### 18.1 Words

**Steer**: give an accepted prompt to the agent while a turn of its chat runs. The agent reads it at its next step (after the tool call that runs, or after the message that it writes), in the same turn or in a turn that it starts by itself right after. A steered prompt is `DELIVERED` (7.1) from its note `steer` (18.5).

### 18.2 What the recordings show

`tests/fixtures/claude-stream/steer-*` (5 Dec 2026, `claude` 2.1.335, the command of the manifest with `--permission-mode acceptEdits`, the environment of 6.2 with `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1`) and `tests/fixtures/codex-stream/steer-*` (`codex-cli` 0.153.4, the command of its README).

| Recording | What the host did | What happened |
|---|---|---|
| Claude `steer-tools` | A `user` line right after the first of three tool calls | The agent followed it in the same turn: one `result`, whose answer obeys the line. No frame says when it read it |
| Claude `steer-text` | A `user` line while a long answer streams, with no tool | The turn ended with its `result`. Then the agent began a second turn by itself for the line: `system` `init` with no `idle` before it, an answer, a second `result`, then `idle` |
| Claude `steer-two` | Two lines while the answer streams | One second turn reads both: "first\nsecond" |
| Claude `steer-interrupt` | A line, then `interrupt` before the agent read it | The turn ended as `INTERRUPTED` (5.3), then the agent began a turn by itself for the line |
| Claude `steer-replay` | `steer-tools` with `--replay-user-messages` | The line came back with `isReplay` at the moment the agent read it, after a tool result. Not used: decision 4 stands |
| Every Claude recording | | `system` `session_state_changed` `running` at the start, and `idle` only after the last `result`, once the agent holds no line |
| Codex `steer-tools` | `turn/steer` while a command runs | Answer `{"turnId":…}` at once. After the command, `item/started` and `item/completed` of a `userMessage` with the text, then the agent followed it, in the same turn |
| Codex `steer-text` | `turn/steer` while the answer streams | The same turn went on after that message: the `userMessage`, a second `agentMessage`, one `turn/completed` |
| Codex `steer-late` | `turn/steer` right after `turn/completed` | The error `{"code":-32600,"message":"no active turn to steer"}` |
| Codex `steer-interrupt` | `turn/steer` (answered), then `turn/interrupt` before the agent read it | `turn/completed` `interrupted`. The line never came as a `userMessage`: Codex dropped it |

### 18.3 Which chats

The capability `steer` (CONTRACTS-5.md 3.6): `claude` and `codex`, never `acp` (ACP has no message into a prompt that runs). It belongs to the kind: every chat of `claude` and `codex` has it, also a chat made before this section, and a handshake never takes it out.

A prompt **can be steered** when all of these hold: the chat has `steer`; a turn is open; its process lives and is not being stopped; the owner did not interrupt that turn; for Codex, the answer to its `turn/start` came (the native turn is known, CONTRACTS-5.md 5.3).

### 18.4 The commands

1. `send_prompt { chat_id, prompt_id, blocks, steer }`. Rules 1 and 2 of 7.3 as before: a repeat changes nothing, also with `steer`. Then, with `steer` true and a prompt that can be steered (18.3), the engine steers it (18.5) before it answers. The answer: `DELIVERED` with the open turn's ID when the note `steer` is written (Claude), else `ACCEPTED`: a Codex steer waits for its answer (18.5 rule 2), and a prompt that cannot be steered waits in the queue as with `steer` false. Rule 3 of 7.3 as before. A steer that fails after the prompt was accepted is not an error of this command: the prompt stays in the queue, the cause goes to the log.
2. `steer_prompt { chat_id, prompt_id }` (protocol 2, `Command` arm 271): steers an accepted prompt of the queue, at any place in it. The answer is `prompt`, as for `send_prompt`. Errors: `NOT_FOUND` (the chat; a prompt that the chat does not hold); `FAILED_PRECONDITION` "This prompt was given to the agent." (delivered), "This prompt was cancelled.", "<name of the agent> takes no message while it works." (no `steer`), "No turn runs that can take it: it waits in the queue." (18.3 does not hold), "This prompt is being given to the agent." (a Codex steer of it waits for its answer).
3. The tool: `bastion chat send <chat> <text> --steer` sends `steer` true.
4. `cancel_prompt` of a prompt whose Codex steer waits for its answer: `FAILED_PRECONDITION` "This prompt is being given to the agent." Every other rule of 7.4 holds. A steered prompt is `DELIVERED`: `cancel_prompt` refuses it, and `interrupt_chat` with `cancel_queued` does not take it back.

### 18.5 How the engine steers

Under the lock of the chat, for a prompt that can be steered:

1. **Claude.** The pictures of the prompt are read before the lock is taken, as in 6.3. The engine writes the note `steer`, sets the row of the prompt to `DELIVERED`, takes it out of the queue, then writes the user line of 6.3 (journaled as `sent` first, the picture data replaced, as for a turn). The process now **holds steered lines** (18.6).
2. **Codex.** The engine writes `{"id":<n>,"method":"turn/steer","params":{"threadId":…,"expectedTurnId":<native turn>,"input":[…]}}`, with the `input` of `turn/start` (CONTRACTS-5.md 5.3). The prompt stays at its place in the queue, **in flight**, until the answer. A result: the note `steer`, the row `DELIVERED`, out of the queue. An error: it stays in the queue, no longer in flight, and the error goes to the log (no notice: nothing is lost, it runs after the turn). No answer in `AGENT_REQUEST_WAIT`: as every request (CONTRACTS-5.md 5.2). The end of the process ends every flight: the prompt stays in the queue. The `userMessage` item that Codex prints for it gives no event, as every `userMessage`: the note made the item.
3. **The note `steer`** holds `prompt_id`, `turn_id` (the open turn) and `blocks` (as `turn`, section 4). It gives, in this order: `prompt` with the state `DELIVERED` and no blocks, then `item_completed` with the `user_message` item `prompt-<prompt_id>` and all the blocks, both with the `turn_id` of the turn that is open when the note comes (5.2). So a steered prompt shows in the chat where the owner sent it, as the owner's message, and a client folds it as any delivered prompt: it leaves the queue. The Claude `DECODER_VERSION` becomes 7 and the Codex one 4.
4. **Restart (6.5).** A `steer` note sets a row that is still `ACCEPTED` to `DELIVERED`, as a `turn` note does. `PromptStatus.turn_id` of a repeat of `send_prompt` for a steered prompt is empty: the row of a turn holds the prompt that started it.

### 18.6 When the queue goes on after a steer

The agent may read a steered line after the `result` of its turn, in a turn that it starts by itself (18.2). A prompt of the queue given to it then would be read with that line, and its checkpoint `BEFORE_PROMPT` would be taken while the agent writes. So:

1. **Claude.** Every Claude process starts with `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1`, a second `CLAUDE_CODE_*` variable that 6.2 sets (beside `CLAUDE_CODE_MAX_RETRIES`, 5.11); the engine's own value is not passed on. While the process holds steered lines, the head of the queue does not start (none of the three moments of 7.4 starts it). The process holds none any more at its next `system` `session_state_changed` with the state `idle`: then, with no turn open, the queue goes on as after a `result` (7.4). A turn that Claude begins by itself before that `idle` is an `auto-` turn (5.2); prompts can be steered into it as into any turn. This holds only for a process that printed a `session_state_changed` frame before its steered line: with a process that prints none, the queue goes on at the `result`, as before. The end of the process ends the hold. The decoder gives no event for these frames (5.3 is unchanged), and decision 18 stands: the state of a chat still comes from the notes, `can_use_tool` and `result`.
2. **Codex.** While a `turn/steer` waits for its answer, the head of the queue does not start. Its answer, or the end of the process, starts it as after a `result` when no turn is open.

### 18.7 Interrupt

A steered line that the agent had not read when the owner interrupts:

- Claude reads it after the interrupted turn, in a turn that it begins by itself (`steer-interrupt`).
- Codex drops it (`steer-interrupt` of Codex): the chat shows the owner's message, and the agent did not read it.

The engine adds nothing to either: an interrupt stops the work that runs, and what the agent does with a line it holds is its own. A prompt that the owner wants to be sure of after a stop is sent again.

### 18.8 In the apps

1. **Mac, Settings → Chat, group "New messages".** A segmented row after "Send with": id `chat.whileWorking`, label "While the agent works", description "Steer: the agent reads your message at its next step. Queue: it waits until the agent is done.", keywords "steer queue running working busy follow-up", choices "Steer" (value `steer`, the initial one) and "Queue" (value `queue`). The web's rows of `testing-ui/app/variants/v11-settings.ts` get the same row.
2. **Mac, the send key.** "A turn runs" in the apps is the state of the stop button: `STARTING`, `RUNNING` or `COMPACTING`; while an approval waits, a message waits in the queue as before. The key of "Send with" (Return, or ⌘ Return) and the send button, while a turn runs and the chat has `steer`: `send_prompt` with `steer` true for "Steer", false for "Queue". With ⌥ held, the key does the other one. While no turn runs, or with no `steer`: as before, and ⌥ changes nothing. The placeholder of the empty box, while a turn runs and the chat has `steer`: "Steer the agent: it reads this at its next step" for "Steer", "Queue a message for when the agent is done" for "Queue". The Keyboard shortcuts page lists "Steer or queue, the other way: ⌥ and the send key".
3. **Mac, the queue.** A row of the queue that is not `sending` has a "Steer" button (an arrow up into a line, left of the cancel button, the identifier `composer.steerQueued.<id>`, the tooltip "Send into the turn that runs") while a turn runs and the chat has `steer`. It sends `steer_prompt`. An error shows as the errors of the composer do.
4. **iPhone.** While a turn runs and the chat has `steer`, Send shows in place of Stop once the box holds text, and steers (`steer` true); Stop shows while the box is empty. The placeholder reads "Steer the agent". No setting: a chat that cannot steer keeps Stop and no Send while it runs, as before.
5. A steered prompt shows in the chat as every message of the owner, at the place where it was sent.

No new limit.
