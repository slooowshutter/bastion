# Pitwall: contract of part 14, the agent of a chat changes in the middle

Date: 23 Nov 2026, first version, by the lead of part 14. The owner's ask is `docs/TODO.md` section 85, his words in `notes/2026-11-23-owner-notes-agent-swap.md` (swap-1 to swap-5). No answer came on the five questions of 85.7, so their proposed answers hold. This file and `proto/pitwall/v1/pitwall.proto` (the block "part 14") are the contract. They rank as `CONTRACTS.md` to `CONTRACTS-13.md` do, and every rule of those files still holds, except the rules that section 0 names. Only the lead changes this file. The visible texts say Bastion; the code, the paths and the wire keep the name Pitwall.

**What it builds.** In a chat, the owner picks another agent in the model menu of the composer. From the next turn the chat runs on that agent, in the same folder, with the same journal, checkpoints, queue and tool hub. An agent that is new to the chat gets a text of the chat that the engine writes from the journal, with no model call. An agent that was in the chat before continues its own native session and gets only the turns that it missed. Claude Code, Codex, OpenCode, Codex, Claude Code in one chat: the second Codex and the last Claude Code each pick up where they left. Only text crosses between vendors: no frame, thinking block or tool call of one agent ever goes into the session of another (`docs/TODO.md` 85.5).

**Order.** Part 14 is built after part 12 (workspace yellowknife) merges into develop. Part 12 changes the same seams of the engine (`engine/work/src/chats.rs`: `State`, `begin_start`, `deliver`, `on_exit`; `engine/agent/src/notes.rs`, `notes_events.rs`, `claude/decode.rs`) and of the Mac app (the start row of a chat). The skeleton of part 14 is written on develop after that merge.

**Cards.** S14 (lead: the skeleton), E1401 (engine, pure: sections 3 and 4), E1402 (lead: sections 2, 5 and 6), E1403 (lead: section 9), A1401 (PitwallKit: section 7.1), A1402 (Mac: section 7.2), A1403 (iPhone: section 8). No two cards change the same file. Section 10 lists the files of each card.

**Protocol rules** (as parts 9 to 13). Part 14 adds no arm. It adds two fields and one value of a text field:

- `UpdateChat.agent` (`optional string`, 7).
- `Chat.next_agent` (`string`, 18).
- `Notice.action` `agent_changed`, with `subject` the path of the handoff file or empty.

A client of protocol 1 never sends `agent`, ignores `next_agent`, and shows the notice as a line of text with no button (`NoticeActions.buttons` gives no button for an action that it does not know). Nothing is rewritten for protocol 1.

## 0. What changes in older contracts

| Rule | Now |
|---|---|
| CONTRACTS-5.md 3.3: "The agent of a chat never changes" | It changes by section 2 |
| CONTRACTS-5.md 3.3: "An entry that a chat names cannot be removed" | An entry that a chat has used cannot be removed: its `agent`, its `first_agent`, or a row of `chat_session` (section 1). `remove_agent` refuses it as today ("used by <n> chats", `engine/store/src/agents.rs`), and `<n>` counts every chat that used it |
| CONTRACTS-5.md 4.4: `chat_turn.decoder_version` and the epoch take "the number of the kind of the chat" | Section 3.3 and 3.4 |
| CONTRACTS-3.md 6.5 step 2: the newest row of `chat_turn` is checked | Every row is checked, against the version of its own kind (3.3) |
| CONTRACTS-5.md 18.1: the chip of the agent is a label | There is no chip since card A912. The menu of section 7.2 changes the agent |
| CONTRACTS-3.md section 9 rule 3: `usage_turn.agent` | The agent of the turn (`chat_turn.agent`), at the fold and in `pitwall chat rebuild-usage`. Today both take the agent of the chat row (`fold_context`, `rebuild_usage`) |

## 1. Limits and the store (S14)

Written once in `engine/core/src/limits.rs` and once in `apple/PitwallKit/Sources/PitwallKit/Limits.swift`, by the lead.

| Name | Value | For |
|---|---|---|
| `HANDOFF_PROMPT_MAX_BYTES` | 65536 | The handoff text in the first prompt of an agent (4.4) |
| `HANDOFF_FILE_MAX_BYTES` | 16777216 | The handoff file (4.3) |

Migration `engine/migrations/0014_part14.sql`, appended last to `MIGRATIONS` (its place is its version; part 12 holds 0010 to 0013, part 13 none):

```sql
-- One row for each agent that left a chat: what it needs to come back.
CREATE TABLE chat_session (
  chat_id            TEXT NOT NULL,
  agent              TEXT NOT NULL,
  account            TEXT NOT NULL,
  model              TEXT NOT NULL,
  effort             TEXT NOT NULL,
  native_session_id  TEXT NOT NULL,
  -- The newest turn of the chat when this agent left it. '' when the chat had none.
  last_turn_id       TEXT NOT NULL,
  left_ms            INTEGER NOT NULL,
  PRIMARY KEY (chat_id, agent)
);

ALTER TABLE chat ADD COLUMN first_agent TEXT NOT NULL DEFAULT '';
UPDATE chat SET first_agent = agent;
ALTER TABLE chat ADD COLUMN next_agent TEXT NOT NULL DEFAULT '';
-- The handoff text that the next turn sends first (4.4). '' when none waits.
ALTER TABLE chat ADD COLUMN handoff_prompt TEXT NOT NULL DEFAULT '';

ALTER TABLE chat_turn ADD COLUMN agent TEXT NOT NULL DEFAULT '';
UPDATE chat_turn SET agent = (SELECT c.agent FROM chat c WHERE c.chat_id = chat_turn.chat_id);
```

`create_chat` sets `first_agent` to the agent of the chat. The row of `chat_session` of the agent of now is not kept up to date: the `chat` row is the truth until that agent leaves (2.2 step 2).

## 2. The command (E1402)

### 2.1 `update_chat` with `agent`

In this order:

1. The chat does not exist: `NOT_FOUND`.
2. `agent` is not an entry of the registry: `NOT_FOUND` "No agent <agent>.".
3. A nested chat (`parent_chat_id` not empty): `FAILED_PRECONDITION` "A nested chat keeps its agent.".
4. The same command also sets `model`, `effort`, `account` or `new_session`: `INVALID_ARGUMENT` "Change the agent alone. Choose its model after.". `title` may come with it.
5. `agent` is `Chat.agent`: `next_agent` becomes empty (a change that waited is called off). Nothing else changes.
6. No turn runs (the state is `EXITED`, `IDLE` or `LIMIT_WAIT`): the change of 2.2 now. A turn runs (`STARTING`, `RUNNING`, `REQUIRES_ACTION`, `COMPACTING`): `Chat.next_agent` = `agent`, stored, sent as `chat_upserted`, and the change of 2.2 runs at the end of that turn, after its `TURN_END` checkpoint and its usage rows, before the next prompt of the queue. A second command before then replaces `next_agent`.

It answers the `Chat` as it is after the command. The seam is the one of the account (`st.next_account`, `apply_account`): an idle process is stopped with the reason `stopped`, a running one at the end of its turn, and `on_exit` applies the change.

### 2.2 The change

1. The process of the old agent is stopped, when one lives (reason `stopped`).
2. The row of `chat_session` of the old agent is written (inserted or replaced): its `account`, `model`, `effort` and `native_session_id` from the `chat` row, `last_turn_id` the newest turn of the chat, `left_ms` now.
3. The new agent's values. From its row of `chat_session` when it has one: `account`, `model`, `effort`, `native_session_id`. Else: `account` by CONTRACTS-5.md 13.1 (the first account of the organization for its kind); `model` and `effort` those of the newest other chat of the same workspace with this agent (by `active_ms`), else empty; `native_session_id` empty.
4. The handoff of section 4: its turns, its text, its file.
5. The note `agent` (section 3.1) is written.
6. The `chat` row: `agent`, `account`, `model`, `effort`, `native_session_id` from step 3; `capabilities` the column "from the start" of the new kind (CONTRACTS-5.md 3.6); `next_agent` empty; `handoff_prompt` from step 4. One `chat_upserted`.
7. The queue goes on as CONTRACTS-3.md 7.4 says. A chat in `LIMIT_WAIT` stays there: the app sends `retry_chat` (7.2), which starts the turn as CONTRACTS-6.md 9.2 says, on the new agent.

A step that fails: the chat keeps its old agent (the rows of steps 2 and 6 are written in one transaction, after the note), `next_agent` becomes empty, and the engine writes a note `notice` with the level `error`, "Bastion could not change the agent: <cause>.", with the action `retry`. A handoff file that cannot be written is not a failure: the text still goes into the prompt, and the notice is `warning`, "The handoff file could not be written: <cause>.".

## 3. The journal and the decoders (E1401)

### 3.1 The note `agent`

`{"pitwall":"agent","from":<agent ID>,"to":<agent ID>,"kind":"claude"|"codex"|"acp","name":<the name of the entry of to>,"model":<model or "">,"resume":<bool>,"turns":<n>,"handoff":<path or "">}`

`kind` is the kind of `to`, so a decoder needs no registry. `resume` is true when the new agent has a native session (2.2 step 3). `turns` and `handoff` are those of section 4: the count of turns in the handoff, and the path of its file relative to the folder of the workspace, or empty when there is no handoff (4.1).

It gives one event `notice` with the level `info`, the action `agent_changed`, the subject `handoff`, and the text of section 6. It does not change `SessionState`. The writer is `notes::agent(...)` in `engine/agent/src/notes.rs`, and the event comes from the common note code (`notes_events.rs`), as every note.

### 3.2 A decoder that changes kind

`AnyDecoder` keeps, beside its decoder, the ID of the agent whose records it reads. The signatures become:

```
AnyDecoder::new(agent: &str, kind: AgentKind) -> AnyDecoder
AnyDecoder::from_state(agent: &str, kind: AgentKind, state: &str) -> Result<AnyDecoder, DecodeError>
AnyDecoder::agent(&self) -> &str
```

1. `push` of a record of the source 3 whose `pitwall` is `agent` and whose `kind` is one of the three: the events of the note come out first, from the decoder of now. Then the decoder becomes a new decoder of `kind`, and `agent()` becomes `to`. A note with another `kind` gives its notice and changes nothing.
2. **The count of `process` notes goes on.** Each of the three decoders gives `fn processes(&self) -> u32` and has `fn after(processes: u32) -> Self`, a new decoder whose count starts there. The Claude decoder keeps this count too (a new key of its state, 0 when a stored state has none), so that a count passes through a Claude stretch. So the request ID of an approval, `<n>:<id>` (CONTRACTS-5.md 4.4 rule 4), stays unique in a chat that returns to Codex or to an ACP agent. Nothing else of the state passes: the note comes after the end of a process, so no turn, approval, request or tool call is open.
3. The ID of the agent is not in the state that `state()` gives. `chat_turn.agent` holds it (3.3).
4. Nothing else of a decoder changes. No `DECODER_VERSION` grows: no journal holds a note `agent` before part 14, so no stored event changes.

### 3.3 `chat_turn` and the read of a journal

1. A row of `chat_turn` is written with `agent` = `AnyDecoder::agent()` at its `turn` note.
2. The read of a journal from its start (CONTRACTS-3.md 6.5) begins with `AnyDecoder::new(first_agent, <kind of first_agent>)`. The read from a row begins with `from_state(row.agent, <kind of row.agent>, row.decoder_state)`. The kind of an agent ID comes from the registry; section 0 keeps every entry that a chat used.
3. At the start of the engine, step 2 of CONTRACTS-3.md 6.5 checks **every** row of `chat_turn` of the chat: a row whose `decoder_version` is not `decoder_version(<kind of its agent>)` makes every row of the chat go, and the journal is read from its start.
4. `pitwall chat rebuild-usage` and the fold at the end of a turn take the agent of each turn from `chat_turn.agent` (section 0).

### 3.4 The epoch of a `session:` stream

`DECODER_VERSION` in CONTRACTS-3.md 11.2 rule 1 becomes the sum of `decoder_version(k)` over the distinct kinds of the agents that the chat has used: `first_agent`, `agent` and the rows of `chat_session`. A chat of one kind keeps the epoch that it has today. A chat's first change to a new kind changes its epoch once, so a client that comes back gets one `resume_reset` with `NEW_EPOCH`. That is accepted: the numbers did not change, but a later fix of any decoder that the chat used must change the epoch, and the sum does (versions only grow).

## 4. The handoff (E1401 writes the text, E1402 the rest)

### 4.1 Which turns

- An agent with no native session in this chat (2.2 step 3): every turn of the chat.
- An agent that comes back with its native session: the turns after its `last_turn_id`.
- No turn in that range: no handoff. `turns` is 0, `handoff` is empty, no file is written, and `handoff_prompt` stays empty.

The engine reads the stored events of the chat from the `chat_turn` row of the first turn of the range, as the stream does (CONTRACTS-3.md 11.2), and gives them to the pure function of 4.2.

### 4.2 The pure function

In `engine/agent/src/handoff.rs`:

```
pub struct HandoffInput<'a> {
    pub events: &'a [pb::AgentEvent],          the stored events of the range, in order
    pub agent_names: &'a HashMap<String, String>,  turn_id -> the name of the agent of that turn
    pub returning: bool,                       the agent comes back with its own session
    pub file: &'a str,                         the path of the file, relative to the folder of the workspace
}
pub struct Handoff { pub file_text: String, pub prompt_text: String, pub turns: u32 }
pub fn handoff(input: &HandoffInput) -> Handoff
```

It never fails and never panics. `turns` counts the `turn_started` events of the range. `file_text` is at most `HANDOFF_FILE_MAX_BYTES`, `prompt_text` at most `HANDOFF_PROMPT_MAX_BYTES`; both are valid UTF-8, and every cut is at a character boundary.

### 4.3 The text

Markdown. The head, for an agent new to the chat:

```
# The chat so far

You continue a chat that the user had with other coding agents in Bastion. Below is what was said and done, oldest first. Thinking and the output of tools are left out. The files in this folder are as the last turn left them: run `git status` and `git diff` to see the changes. The whole text is in <file>.
```

For an agent that comes back, the first line after the title is "You were away from this chat for <n> turns, and other coding agents worked in it. Below is what was said and done meanwhile, oldest first." and the rest of the head is the same.

Then, for each turn, in order:

```
## Turn <i>: the user
<the text blocks of the prompt, each in full, a blank line between them>
Attached: <path>, <path>

## Turn <i>: <name of the agent of the turn> (<model>)
<each assistant text, in full, a blank line between them, in the order of the events>
- <a line for each tool call, at its place between the texts>
(<a line for each note of the turn>)
```

`<i>` counts from 1 in the whole chat. The prompt is the `user_message` item that is not `synthetic`. "Attached:" only when the prompt has attachments. `<model>` is the `model` of the first `assistant_text` of the turn; with none, the parenthesis is left out. A turn that started by itself (an empty `prompt_id`, CONTRACTS-5.md 6.1) has no user part.

| Event | Line |
|---|---|
| A tool call (`tool_call` item, completed), not of a sub-agent (`parent_item_id` empty) | `- <verb>: <title>`, then ` (failed)` or ` (declined)` by its status. Verbs by `ToolKind`: `READ` Read, `EDIT` Edited, `SEARCH` Searched, `EXECUTE` Ran, `FETCH` Fetched, `AGENT` Asked a sub-agent, `QUESTION` Asked the user, `PLAN_EXIT` Proposed a plan, `MCP` Called, `OTHER` and none Used |
| `approval_resolved` that the user denied | `- The user denied: <title of its approval_requested>` |
| `nested_run` | `- Ran another agent: <agent> (<model>): <title>` |
| `turn_completed` `INTERRUPTED` | `(The user stopped this turn.)` |
| `turn_completed` `FAILED` | `(This turn failed: <error_message>.)`, or `(This turn stopped at a usage limit.)` when `limit` |
| `notice` with the action `agent_changed` | `(<the text of the notice>)`, before the turn that follows it |
| A `checkpoint` event of a restore | `(The files were restored to checkpoint <n>.)` |
| Every other notice of the level `info` or `warning` from a note `account` | `(<its text>)` |

Reasoning, the output of tools, pictures, `raw` events and every other event are left out.

**The file** is the whole text. When it passes `HANDOFF_FILE_MAX_BYTES`, the oldest whole turns are left out, and one line after the head says "(<k> older turns are left out.)".

**The prompt** is the whole text when it fits in `HANDOFF_PROMPT_MAX_BYTES`. Else, in this order: the head; the user part of the first turn of the range, cut to a quarter of the limit; the line "(<k> turns are left out here. They are in <file>.)"; then the newest turns that fit whole, oldest first. When not even the newest turn fits: its user part, then the end of its agent part, cut at the start of a line, after the line "(The start of this turn is cut. It is in <file>.)".

### 4.4 Where it goes

1. **The file**: `<folder of the workspace>/.context/handoff/<chat_id>-<n>.md`, where `<n>` is the count of `agent` notes of the chat with this one (1 for the first change). The folder is made when it is missing. Mode 0600, written to a new file and renamed over (CONTRACTS-6.md 9.1 step 2 does the same). Every agent learns about `.context` at its start (CONTRACTS-3.md 13). Bastion never deletes these files; the owner may.
2. **The prompt**: `chat.handoff_prompt` holds `prompt_text` until the next turn of the chat. That turn's line to the agent begins with one text block that holds it, then the blocks of the prompt: for kind `CLAUDE` the first block of `content` of the user frame (CONTRACTS-3.md 6.3), for `CODEX` the first item of `input` of `turn/start`, for `ACP` the first block of `prompt` of `session/prompt` (after the start instruction that a plain ACP agent gets in its first prompt, CONTRACTS-5.md 7.3). `handoff_prompt` becomes empty when the `turn` note of that turn is written.
3. **What the chat shows.** The `turn` note holds the blocks of the owner only, so the chat shows his message as he wrote it. The handoff is only in the `sent` record of that line. No decoder makes an event of a sent user line (Claude: a `sent` `user` frame gives none; Codex and ACP: a sent request gives none), and that stays so.
4. A second change before any turn: the handoff of the agent that leaves is dropped (`handoff_prompt` is replaced). The new agent gets its own, by 4.1.

## 5. An agent that comes back (E1402)

1. Its process starts with its native session and the resume of its kind: `--resume` (CONTRACTS-3.md 6.2), `thread/resume` (CONTRACTS-5.md 5.5), `session/resume` or `session/load` (CONTRACTS-5.md 7.5), on the account of its row of `chat_session`. A change of account after that is the change of CONTRACTS-6.md 9.1 and CONTRACTS-5.md 13.2, with its copy of the session file.
2. **A resume that the agent refuses**, in a chat that has a note `agent`: the engine does not write the notice with the action `new_session`. It empties `native_session_id`, builds the handoff of every turn of the chat (4.1, as for an agent new to the chat), writes a note `notice` with the level `warning`, "<name> could not find its session of this chat. It starts a new one, with the whole chat as text.", and starts the turn again with a new session and that handoff. The rule "never a new session by itself" of CONTRACTS-5.md 5.5 is there because the agent would not know the chat; here it does. A chat with no note `agent` keeps the rule of 5.5.
3. The check of the project's config of the new agent (CONTRACTS-5.md 5.10) runs at its start, as at every start.

## 6. Texts

| Where | Text |
|---|---|
| The notice of the note `agent`, an agent new to the chat | "<name> · <model> from here. It has this chat as text (<turns> turns)." Without a model: "<name> from here. It has this chat as text (<turns> turns)." With 0 turns: "<name> from here." |
| The same, an agent that comes back | "<name> from here. It continues its own session, with the <turns> turns since it left." With 0 turns: "<name> from here. It continues its own session." |
| The button of the action `agent_changed`, when `subject` is not empty | "Show what it got" |
| The model menu, while `next_agent` is set | "<name of next_agent> after this turn" |
| The limit card | "Continue on <name>" |
| Errors | Section 2.1 and 2.2 |

`<turns>` is written "1 turn" for one.

## 7. The Mac app

### 7.1 PitwallKit (A1401)

1. `Connection.updateChat(_:agent:)`: a new function in `Connection/ChatCommands.swift` that sends `update_chat` with `agent` alone (2.1 rule 4) and answers the `PWChat`.
2. `AgentChoices.lines(agents:statuses:hostName:current:next:)`: the lines of 18.1 for a chat, with `AgentMenuLine.isCurrent` (the agent of the chat) and `isNext` (`next_agent`). The line of the agent of now is never blocked. The function for a new chat keeps its signature and its result.
3. `AgentChoices.limitAgents(agents:statuses:current:) -> [AgentMenuLine]`: the agents other than `current` whose status is `found` and whose `login` is not `LOGGED_OUT`, built-in ones first.
4. `NoticeActions.buttons` for `agent_changed`: with a `subject`, one button "Show what it got" that opens the file at `subject`; without one, none.
5. **A chat whose agent changes.** In `ChatStore`, an item event matches only an entry of the same `turn_id`: two agents, or two sessions of one agent, can give the same item ID in one chat (`ChatStore.swift`, today `lastIndex` by `itemID` alone). The keys of the entries do not change.
6. Tests with the prefix `a1401_`.

### 7.2 The Mac app (A1402)

1. **The menu.** The model menu of the composer, whose head today is the name of the agent (`ComposerView.swift`, card A912), gets an "Agent" part at its top: the lines of 7.1 point 2, with a check mark on the agent of now and, when `next_agent` is set, a check mark on it with the text of section 6 under it. The blocked lines keep their buttons (CONTRACTS-5.md 18.1). A choice sends `updateChat(_:agent:)`. The menu asks `check_agent` for each agent when it opens, as the new-chat menu does (`ChatAgents.swift`). A nested chat has no "Agent" part. While the workspace moves, the lines are off, as in the new-chat menu.
2. **The line in the chat.** A notice with the action `agent_changed` is drawn as one line across the list, not as a bubble: its text, and the button of 7.1 point 4, which opens the file as the action `project_config` does ("Open the file").
3. **The limit card** (`LimitWaitView`, CONTRACTS-6.md 9.2) gets one button for each line of 7.1 point 3, after the accounts: "Continue on <name>". A click sends `updateChat(_:agent:)`, then `retry_chat`. The card asks `check_agent` for each agent when it appears.
4. **What a change of agent resets.** Every cache of the app that is keyed by the chat and holds what an agent gave is keyed by the chat and the agent, or dropped when `Chat.agent` changes: the model lists (`part5.modelLists`, `knownModelLists`), the account at a limit (`limitAccounts`), and the tools panel (`toolsAsked`, `chatTools`).
5. Tests with the prefix `a1402_`.

## 8. The iPhone app (A1403)

1. The model menu of the chat (`Model/PhoneChoices.swift`) gets the same "Agent" part as 7.2 point 1, with the lines of 7.1 point 2. A choice sends `updateChat(_:agent:)`.
2. The composer's choices load again when the agent changes (today `chatID|modelID` only, `ChatScreen.swift`).
3. A notice with the action `agent_changed` is drawn as one line across the chat, with its text. The phone has no file viewer: no button.
4. Not on the phone: the limit card (the phone has none today).
5. Tests with the prefix `a1403_`.

## 9. Tests

1. **E1401** (`e1401_`, from the recordings of `tests/chat/`): a journal made of a Claude recording, a note `agent`, a Codex recording, a note `agent`, an OpenCode recording, a note `agent` back to Codex, and a note `agent` back to Claude, gives the same events read live record by record, read from its start, and read from each row of `chat_turn`. Every approval ID is unique. The handoff text: golden files for one turn, a tool call of each kind, a denied approval, a restore, a nested run, a limit turn, a turn that started by itself, an agent that comes back, and the cuts of 4.3 at the file limit and at the prompt limit (with a newest turn larger than the limit).
2. **E1402** (`e1402_`, with the fake agents of the engine tests): 2.1 rules 1 to 6, each error; the change of an idle chat, of a running chat (`next_agent`, then the change at the end of the turn, before a queued prompt), and of a chat in `LIMIT_WAIT` then `retry_chat`; the rows of `chat_session`; the handoff block in the sent line of each kind, and the `turn` note with the owner's blocks only; a return that resumes; a refused resume that starts a new session with the whole chat; the epoch of 3.4; `rebuild_usage` with two agents; `remove_agent` of an agent that a chat used; a restart of the engine between the note and the next turn (the handoff still goes).
3. **E1403, test 11 on the real agents** (`tests/chat/test11.sh`, run on charlot as the other runs of test 11): one chat, five turns. Claude Code is told a word and answers OK; Codex is asked the word and told a second; OpenCode is asked both and told a third; Codex (it comes back) is asked the third; Claude Code (it comes back) is asked the second and the third. Each answer must hold the words. The last Claude Code turn runs with the native session of the first.

## 10. Cards and their files

| Card | Writer | You may change |
|---|---|---|
| S14 | Lead | The proto block "part 14" and the generated `pitwall.pb.swift` and Rust code; `engine/core/src/limits.rs`, `Limits.swift`; `engine/migrations/0014_part14.sql` and `MIGRATIONS`; the stubs and the failing tests of every card |
| E1401 | Builder | `engine/agent/src/decode.rs`, `notes.rs`, `notes_events.rs`, `handoff.rs` (new), `lib.rs` (its `mod` line), `claude/decode.rs`, `codex/decode.rs`, `acp/decode.rs`; `engine/agent/tests/e1401_*.rs` and their golden files |
| E1402 | Lead | `engine/work/src/chats.rs`, `chats/read.rs`, `chats/start.rs`, `chats/codex.rs`, `chats/acp.rs`, `agents.rs`; `engine/store/src/chats.rs`, `engine/store/src/agents.rs`, `engine/store/src/lib.rs`; `engine/work/tests/e1402_*.rs` |
| E1403 | Lead | `tests/chat/test11.sh` |
| A1401 | Builder | `apple/PitwallKit/Sources/PitwallKit/Connection/ChatCommands.swift`, `Chat/AgentChoices.swift`, `Chat/NoticeActions.swift`, `Stores/ChatStore.swift`; `apple/PitwallKit/Tests/PitwallKitTests/A1401*.swift` |
| A1402 | Builder | `apple/MacApp/Sources/PitwallMacUI/Chat/ComposerView.swift`, `Chat/ChatController.swift`, `Chat/ChatAgents.swift`, `Chat/ChatListView.swift`, `Chat/AccountViews.swift`, `AppModel.swift`; `apple/MacApp/Tests/PitwallMacUITests/A1402*.swift` |
| A1403 | Builder | `apple/PhoneApp/Sources/PitwallPhoneUI/Model/PhoneChoices.swift`, `ChatScreen.swift`, `PhoneRoot.swift`; `apple/PhoneApp/Tests/PitwallPhoneUITests/A1403*.swift` |

E1401 and A1401 can start as soon as S14 is merged. E1402 needs E1401. A1402 and A1403 need A1401.

## 11. Not in part 14

- A change of agent by itself at a usage limit: the owner clicks (`docs/TODO.md` 85.7 point 3). The automatic change stays inside one agent (CONTRACTS-6.md 9.2).
- A summary written by a model, and a handoff that the owner edits before it goes.
- The fallback of 5.2 for a chat that never changed agent (it keeps the notice `new_session`).
- A nested chat that changes agent, and `run_agent` that names a model of another agent's session.
- The plan or to-do list of an agent (Claude Code's `TodoWrite`, Codex's plan) as such: the handoff holds its tool line only.
- The limit card on the iPhone, and a file viewer on the iPhone.
- A command of the CLI for the change.
