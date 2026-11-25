# Pitwall: contract of part 14, the agent of a chat changes in the middle

Date: 24 Nov 2026. **Fifth version**: on develop of 24 Nov. PR #120 put the models of the other agents into the model menu of a chat, under "New <agent> chat" (Mac and iPhone); part 14 makes those rows change the agent of this chat (8.2, section 9), and `update_chat` takes the model of the new agent with it (2.1). Part 15 took migration 0014, so part 14's is 0015. Before that, the fourth version: the fixes for the 4 findings of the third check (no blocker, 4 major), after those of the second (10 findings, 1 blocker) and the first (21 findings, 4 blockers); section 13 lists all three. By the lead of part 14. The owner's ask is `docs/TODO.md` section 85, his words in `notes/2026-11-23-owner-notes-agent-swap.md` (swap-1 to swap-5). No answer came on the five questions of 85.7, so their proposed answers hold. This file and `proto/pitwall/v1/pitwall.proto` (the block "part 14") are the contract. They rank as `CONTRACTS.md` to `CONTRACTS-13.md` do, and every rule of those files still holds, except the rules that section 0 names. Only the lead changes this file. The visible texts say Bastion; the code, the paths and the wire keep the name Pitwall.

**What it builds.** In a chat, the owner picks another agent in the model menu of the composer. From the next turn the chat runs on that agent, in the same folder, with the same journal, checkpoints, queue and tool hub. An agent that is new to the chat gets a text of the chat that the engine writes from the journal, with no model call. An agent that was in the chat before continues its own native session and gets only the turns that it missed. Claude Code, Codex, OpenCode, Codex, Claude Code in one chat: the second Codex and the last Claude Code each pick up where they left. Only text crosses between vendors: no frame, thinking block or tool call of one agent ever goes into the session of another (`docs/TODO.md` 85.5).

**Order.** Part 14 is built on develop of 24 Nov, while part 12 (workspace yellowknife, PR #129) is still open: whichever of the two merges second resolves the conflicts. Part 12 changes the same seams (`engine/work/src/chats.rs`: `State`, `begin_start`, `deliver`, `on_exit`; `engine/agent/src/notes.rs`, `notes_events.rs`, `claude/decode.rs`; the start row of a chat in the Mac app) and sets Claude's `DECODER_VERSION` to 5. A change of agent changes nothing in part 12's start rows and start steps: the next start is a start of the new agent like any other, with the steps that part 12 gives its kind. Part 14 owns none of part 12's files (`chats/steps.rs`, `starts.rs`, `store/chat_start.rs` and the others of its diff).

**Cards.** S14 (lead: the skeleton), E1401 (engine, pure: sections 3 and 4.2 to 4.3), E1402 (lead: sections 2, 4.1, 4.4, 5, 6), E1403 (lead: section 10.3), A1401 (PitwallKit: 8.1), A1402 (Mac: 8.2), A1403 (iPhone: section 9). No two cards change the same file. Section 11 lists the files of each card.

**Protocol rules** (as parts 9 to 13). Part 14 adds no arm. It adds two fields and one value of a text field:

- `UpdateChat.agent` (`optional string`, 7).
- `Chat.next_agent` (`string`, 18).
- `Notice.action` `agent_changed`, with `subject` the path of the handoff file or empty.

A client of protocol 1 never sends `agent`, ignores `next_agent`, and shows the notice as a line of text with no button (`NoticeActions.buttons` gives no button for an action that it does not know). Nothing is rewritten for protocol 1.

## 0. What changes in older contracts

| Rule | Now |
|---|---|
| CONTRACTS-5.md 3.3: "The agent of a chat never changes" | It changes by section 2 |
| CONTRACTS-5.md 3.3: "An entry that a chat names cannot be removed" | An entry that a chat has used cannot be removed: its `agent`, its `first_agent`, or a row of `chat_session` (section 1). `Store::remove_agent` refuses it as today ("used by <n> chats"), and `<n>` counts every chat that used it |
| CONTRACTS-5.md 4.4: `chat_turn.decoder_version` and the epoch take "the number of the kind of the chat" | 3.3 and 3.4 |
| CONTRACTS-3.md 6.5 step 2: the newest row of `chat_turn` is checked | Every row is checked, against the version of the kind of its own agent (3.3) |
| CONTRACTS-3.md 6.5 step 3: the reread takes `native_session_id` from every `session_started` | Only from the stretch of the agent of now (3.3 rule 4) |
| CONTRACTS-3.md section 9 rule 3, and `pitwall chat rebuild-usage`: the agent, kind and account of a usage row | Those of the turn (3.5). Today the fold at the end of a turn and the rebuild take them from the chat row |
| CONTRACTS-6.md 9.2: the automatic change of account at a limit | Skipped while a change of agent waits (2.4) |
| CONTRACTS-8.md 7: a move | Its package does not change. The journal travels, and the open on the target finds the agents in it (section 6) |
| CONTRACTS-5.md 18.1: the chip of the agent is a label | There is no chip since card A912. The menu of 8.2 changes the agent |

## 1. Limits and the store (S14)

Written once in `engine/core/src/limits.rs` and once in `apple/PitwallKit/Sources/PitwallKit/Limits.swift`, by the lead.

| Name | Value | For |
|---|---|---|
| `HANDOFF_PROMPT_MAX_BYTES` | 65536 | The handoff text in the first prompt of an agent (4.3) |
| `HANDOFF_FIRST_PROMPT_MAX_BYTES` | 16384 | The first prompt of the range, when the handoff is cut (4.3) |
| `HANDOFF_FILE_MAX_BYTES` | 16777216 | The handoff file, and what the writer of 4.2 keeps in memory |

Migration `engine/migrations/0015_part14.sql`, appended last to `MIGRATIONS` (its place is its version; part 12 holds 0010 to 0013, part 15 holds 0014):

```sql
-- One row for each agent that left a chat: what it needs to come back.
CREATE TABLE chat_session (
  chat_id            TEXT NOT NULL REFERENCES chat (chat_id) ON DELETE CASCADE,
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

ALTER TABLE chat_turn ADD COLUMN agent TEXT NOT NULL DEFAULT '';
ALTER TABLE chat_turn ADD COLUMN agent_kind TEXT NOT NULL DEFAULT '';
UPDATE chat_turn SET agent = (SELECT c.agent FROM chat c WHERE c.chat_id = chat_turn.chat_id);
UPDATE chat_turn SET agent_kind = COALESCE((SELECT a.kind FROM agent a WHERE a.agent_id = chat_turn.agent), 'claude');
```

**`ChatRow` and `ChatTurnRow` keep their fields.** They are written out in full in files and tests that part 14 does not own (`archive.rs`, `move_build.rs`, `move_finish.rs`, `store/subagents.rs`, the tests `e61`, `e806b`, `e807a`, `e807b`, `e809a`, `s5e_*`). The new columns have their own functions in `engine/store/src/chats.rs`, as `chat_capabilities` has:

```
Store::chat_agents(chat_id) -> Result<ChatAgents>            ChatAgents { first_agent, next_agent }
Store::set_first_agent(chat_id, agent) -> Result<()>          by create_chat, and by the open of section 6
Store::set_next_agent(chat_id, agent) -> Result<()>           '' clears it
Store::insert_chat_turn_of(turn: &ChatTurnRow, agent: &str, kind: pb::AgentKind) -> Result<()>
                                                              insert_chat_turn, its agent and its kind, in one transaction
Store::turn_agents(chat_id) -> Result<Vec<TurnAgent>>         TurnAgent { turn_id, agent, kind }, in the order of the turns
Store::chat_sessions(chat_id) -> Result<Vec<ChatSessionRow>>
Store::put_chat_session(row: &ChatSessionRow) -> Result<()>   insert or replace
Store::change_agent(row: &ChatRow, left: &ChatSessionRow, capabilities: &[String]) -> Result<()>
                                                              2.2 step 4 in one transaction: the chat row, the row of
                                                              the agent that leaves, the capabilities, next_agent cleared
```

The kinds are `pb::AgentKind`, as in `store/agents.rs`: the store does not depend on `pitwall-agent`, and the session manager converts, as `kind_of_entry` does. `Store` has no public transaction, so every write that 2.2 and 3.3 need together is one of these functions. An empty `chat_turn.agent` reads as `first_agent`, an empty `agent_kind` as the kind of the first stretch (3.3 rule 2). An empty `first_agent` (a chat that a move brought in) is found at its open (section 6).

## 2. The command (E1402)

### 2.1 `update_chat` with `agent`

In this order:

1. The chat does not exist: `NOT_FOUND`, the text that `update_chat` gives today.
2. `agent` is not an entry of the registry: `NOT_FOUND` "No agent <agent>.".
3. A nested chat (`parent_chat_id` not empty): `FAILED_PRECONDITION` "A nested chat keeps its agent.".
4. The same command also sets `account` or `new_session`: `INVALID_ARGUMENT` "Change the account after the agent changes.". `title` may come with it. **`model` and `effort` may come with it: they are those of the new agent** (the model menu picks an agent and its model in one click, 8.2). They are not checked against the agent's list here: a model that the agent does not have fails its turn as CONTRACTS-5.md 5.6 and 7.2 say, with the action `choose_model`.
5. `agent` is `Chat.agent`: `next_agent` becomes empty (a change that waited is called off). Nothing else changes.
6. Else a change of account that waits (`next_account`) is dropped, and:
   - **No process lives** (`EXITED`, or `LIMIT_WAIT` with no process): a start beside the lock that has not launched its process yet (`State::starting`) is taken back first, as `owner_stop` does. Then the change of 2.2 runs now, before the answer. The answered `Chat` has the new agent and an empty `next_agent`.
   - **A process lives**, idle or in a turn: `Chat.next_agent` = `agent`, stored, sent as `chat_upserted`, and answered. A `model` or `effort` of the command is written into the row of `chat_session` of `agent` (made, with every other value empty, when it has none; its `native_session_id` stays), so it holds across a restart; 2.3 then reads it. An idle process is stopped now (reason `stopped`); a process in a turn at the end of that turn, after its `TURN_END` checkpoint and its usage rows, before the next prompt of the queue. The change of 2.2 runs when the process has ended (`on_exit`, the seam of `apply_account`). `next_agent` stays set until the change is done. A second command before then replaces it.

`update_chat` with `account` while `next_agent` is set: `FAILED_PRECONDITION` "Change the account after the agent changes.".

### 2.2 The change

1. **Read and write nothing of the chat yet.** The values of the new agent (2.3; a `model` and an `effort` of the command take the place of those of 2.3). The range and the text of the handoff (section 4). For a chat in `LIMIT_WAIT` (its decoder's `limit_turn` has a wait), the blocks of the prompt that `retry_chat` would start there (`again_of`: the blocks of the same prompt when the turn made no item of the agent, else `Continue.`, CONTRACTS-6.md 9.2). The handoff file is written now (4.4 rule 1); a file that cannot be written is not a failure.
2. **The note `agent`** (3.1) is written. From here the journal says that the chat is on the new agent, and its state is `EXITED`.
3. **A chat that was in `LIMIT_WAIT`**: the prompt of step 1 is accepted at the head of the queue, with its note `prompt` and its row of `chat_prompt` (CONTRACTS-3.md 7.3). So the wait, which lived in the old decoder, goes on as a queued prompt. A crash between steps 2 and 3 loses it: the chat is then `EXITED` on the new agent, and the owner sends his next prompt. It never runs twice.
4. **One transaction**, `Store::change_agent`: the row of `chat_session` of the old agent (its `account`, `model`, `effort` and `native_session_id` from the `chat` row, `last_turn_id` the newest turn of the chat, `left_ms` now); the `chat` row (`agent`, `account`, `model`, `effort`, `native_session_id` from 2.3; `resets_at_ms` is not a column, it comes from the decoder, which the note made new); `capabilities` the column "from the start" of the new kind (CONTRACTS-5.md 3.6); `next_agent` empty. One `chat_upserted`.
5. **The memory of the chat** (`State` in `chats.rs`). What a kind, a process or the old wait owns starts again as for a new chat of the new agent: `codex` and `acp` (none), `agent_version` (empty until the handshake), `had_process` (false), `model_provider` (that of the new entry), `limited` (false), `came_from` (none), `forget_session` (false), `gone_back` (none), `again` (none: the prompt of step 3 is accepted already, and `deliver` would accept it a second time), `again_id` (the ID of the prompt of step 3, so `again_accepted()` holds and the start of step 6 delivers that head; else none), `want_start` (step 6), `capabilities` (step 4). What the chat owns stays: the queue, the subscribers, the checkpoints, the hub, `parent_chat_id`.
6. **Then.** After step 3, the engine starts that turn at once, on the new agent (a moment of start, as the automatic change of account in CONTRACTS-6.md 9.2). Else the queue goes on as CONTRACTS-3.md 7.4 says.

**A failure before step 2**: the chat keeps its old agent, `next_agent` becomes empty, and the engine writes a note `notice` with the level `warning`, "Bastion could not change the agent: <cause>. Choose it again.", with no action. Nothing was queued.

**A failure at step 3 or 4**: the journal already says the new agent. The engine logs it, writes a note `notice` with the level `error`, "Bastion could not finish the change of agent: <cause>.", with the action `retry`, and the chat is `EXITED`. **Every start of a process of the chat** (`retry_chat`, `send_prompt`, a prompt of the queue) first finishes the change by 2.5 rule 1, so the old agent never runs under the new decoder.

### 2.3 The values of the new agent

- **With a row of `chat_session`** (it was in this chat before, or a pick waited, 2.1 rule 6): its `native_session_id`; its `model` and `effort` when not empty, else those of the next point; its `account` when that is still an account of the organization for its kind, else the account of the next point.
- **Else**: the account of CONTRACTS-5.md 13.1: the first account of the organization for its kind, or, for an entry with a model provider, the account that `create_chat` gives it (`provider:<provider>`, the row of `codex` with a model provider in the table of 13.1); `model` and `effort` those of the newest other chat of the same workspace with this agent (by `active_ms`), else empty, except that an entry with a model provider takes the first model of its entry when this gives empty (CONTRACTS-5.md 17); `native_session_id` empty.

### 2.4 The end of a turn

At the end of a turn, when `next_agent` is set:

1. The automatic change of account of CONTRACTS-6.md 9.2 is skipped: the owner chose another agent. A turn that ended at a limit gets its note `limit_wait`, as with `account_change` `manual`.
2. The process is stopped, and the change of 2.2 runs in `on_exit`, **last**: after `gone_back`, which writes the note `limit_wait`. After a limit, step 3 of 2.2 applies, so the turn continues on the new agent at once.

### 2.5 A restart of the engine

At the open of a chat (CONTRACTS-3.md 6.5), after its step 5:

1. The newest note `agent` of the journal has a `to` that is not `chat.agent` (the engine died between steps 2 and 4 of 2.2, or step 3 or 4 failed): the engine does step 4 from the note (the old agent's values from the `chat` row, which the reread left as they were, 3.3 rule 4; the new agent's by 2.3). It writes no second note and accepts no prompt of step 3.
2. `next_agent` is set: no process lives after a restart, so the change of 2.2 runs now.
3. A prompt that step 3 of 2.2 accepted waits in the queue, as every queue after a start (CONTRACTS-3.md 7.4). After a restart the queue is in the order of the journal, so prompts that the owner queued during the wait come before it. That is accepted: the owner sees the queue and starts it.

## 3. The journal and the decoders (E1401)

### 3.1 The note `agent`

`{"pitwall":"agent","from":<agent ID>,"from_kind":"claude"|"codex"|"acp","to":<agent ID>,"kind":"claude"|"codex"|"acp","name":<the name of the entry of to>,"model":<model or "">,"resume":<bool>,"turns":<n>,"handoff":<path or "">,"processes":<n>}`

- `kind` is the kind of `to`, `from_kind` the kind of `from`, so no read of a journal needs the registry after its first note: a chat moved to a host that lacks one of its agents still reads right (section 6).
- `name` and `model` come from stored rows that their own rules bound (`AGENT_NAME_MAX`; the model limits of CONTRACTS-3.md 5.6).
- `resume` is true when the new agent has a native session (2.3).
- `turns` and `handoff`: the count of turns of the handoff, and the path of its file relative to the folder of the workspace; 0 and empty when there is no handoff or no file (4.1, 4.4).
- `processes`: `AnyDecoder::processes()` of the decoder of now (3.2 rule 2).

It gives one event `notice` with the level `info`, the action `agent_changed`, the subject `handoff`, and the text of section 7, then `session_state` `EXITED`: no process lives at the note (2.2), and a wait of `LIMIT_WAIT` ends there. The writer is `notes::agent(...)` in `engine/agent/src/notes.rs`, and the event comes from the common note code (`notes_events.rs`), as every note.

### 3.2 A decoder that changes kind

`AnyDecoder` and its tests stay as they are. A new type in `decode.rs` wraps it, with the ID of the agent whose records it reads (S14 wrote it, with its delegations; E1401 writes `processes` and the change at the note):

```
ChatDecoder::new(agent: &str, kind: AgentKind) -> ChatDecoder
ChatDecoder::from_state(agent: &str, kind: AgentKind, state: &str) -> Result<ChatDecoder, DecodeError>
ChatDecoder::agent(&self) -> &str
ChatDecoder::kind(&self) -> AgentKind
ChatDecoder::processes(&self) -> u32
ChatDecoder::state(&self) -> String
ChatDecoder::push(&mut self, source, ts_ms, payload, at) -> Vec<pb::AgentEvent>
ChatDecoder::limit_turn(&self) -> Option<LimitTurn>
```

The session manager (E1402) uses `ChatDecoder` everywhere it uses `AnyDecoder` today. The note is written by `notes::agent(&AgentNote)` and read by `notes::agent_of` (S14). In the rest of this file, `AnyDecoder::agent()`, `processes()` and `kind()` mean those of `ChatDecoder`.

1. `push` of a record of the source 3 whose `pitwall` is `agent` and whose `kind` is one of the three: the events of the note come out first, from the decoder of now. Then the decoder becomes a new decoder of `kind` whose count of `process` notes starts at `processes` of the note, and `agent()` becomes `to`. A note with another `kind` gives its notice and changes nothing.
2. **The count of `process` notes.** Each of the three decoders gives `fn processes(&self) -> u32` and has `fn after(processes: u32) -> Self`. The Claude decoder keeps the count too, as a new key of its state (0 when a stored state has none). The new decoder takes its start from the note, never from the decoder before it, so a read from the start and a read from a stored state give the same count after the note, and the request ID of an approval, `<n>:<id>` (CONTRACTS-5.md 4.4 rule 4), stays unique in a chat that returns to Codex or to an ACP agent. Nothing else of the state passes: the note comes after the end of a process, so no turn, approval, request or tool call is open.
3. The ID of the agent is not in the state that `state()` gives. `chat_turn.agent` holds it (3.3).
4. No `DECODER_VERSION` grows in part 14: no journal holds a note `agent` before it, so no stored event changes.

### 3.3 `chat_turn` and the read of a journal

1. A row of `chat_turn` gets `agent` = `AnyDecoder::agent()` and `agent_kind` = `AnyDecoder::kind()` at its `turn` note (`insert_chat_turn_of`: the row, its agent and its kind in one transaction, live and at a reread).
2. **The kind of each stretch comes from the journal.** The read of a journal from its start (CONTRACTS-3.md 6.5) begins with `AnyDecoder::new(first_agent, <kind>)`, where `<kind>` is the `from_kind` of the first note `agent` (a scan of the records of the source 3), else, for a chat with no note, the kind of `first_agent` in the registry. The read from a row begins with `from_state(row.agent, row.agent_kind, row.decoder_state)`. After a note, its `kind` (3.2 rule 1).
3. At the start of the engine, step 2 of CONTRACTS-3.md 6.5 checks **every** row of `chat_turn` of the chat: a row whose `decoder_version` is not `decoder_version(row.agent_kind)` makes every row of the chat go, and the journal is read from its start.
4. **The native session at a reread** (`count`, `chats/start.rs`) takes `native_session_id` and `agent_version` by the newest note `agent` that the read meets:
   - No such note: from every `session_started`, as today.
   - Its `to` is `chat.agent`: from a `session_started` after it only. With none, the `native_session_id` of the row of `chat_session` of `to`, or empty.
   - Its `to` is not `chat.agent` (a change that did not finish, 2.5 rule 1): the read changes neither, so the row keeps the old agent's session for 2.5.

   A read from a row of `chat_turn` that meets no note keeps the rule of the first point for what it reads.

### 3.4 The epoch of a `session:` stream

`DECODER_VERSION` in CONTRACTS-3.md 11.2 rule 1 becomes the sum of `decoder_version(k)` over the distinct kinds of the chat: the `agent_kind` of its rows of `chat_turn`, and the kind of the agent of now. A stretch with no turn is left out: its few events (a start, a session, an end) are not worth a scan. So the sum can go back to an earlier value (A, then B with no turn, then A again); that is harmless, because no number of the stream changed in between. A chat of one kind keeps the epoch that it has today. The first change of a chat to a new kind changes its epoch once, so a client that comes back gets one `resume_reset` with `NEW_EPOCH`; a later fix of any decoder that the chat used changes it again. That is accepted: versions only grow, so the sum changes at every fix that matters.

### 3.5 Usage

The fold at the end of a turn and `pitwall chat rebuild-usage` take, for each turn: the agent and the kind of its row of `chat_turn` (`agent`, `agent_kind`); the account of the newest note `process` before its note `turn` (CONTRACTS-3.md section 4: that note has `account`).

## 4. The handoff

### 4.1 Which turns (E1402)

- An agent with no native session in this chat (2.3): every turn of the chat.
- An agent that comes back with its native session: the turns after its `last_turn_id`, in the order of the journal (a turn that started by itself counts, though it has no row of `chat_turn`).
- No turn in that range: no handoff. `turns` is 0, `handoff` is empty, and no file is written.

The engine reads the stored events of the range from the `chat_turn` row of its first turn, as the stream does (CONTRACTS-3.md 11.2), and pushes them one by one into the writer of 4.2, so the chat's events are never all in memory at once.

### 4.2 The writer (E1401)

In `engine/agent/src/handoff.rs`:

```
pub struct HandoffInput {
    pub returning: bool,                  the agent comes back with its own session
    pub file: String,                     the path of the file, relative to the folder of the workspace
    pub first_turn_no: u32,               the number in the chat of the first turn of the range, from 1
    pub first_name: String,               the name of the agent of the first turn of the range
    pub names: HashMap<String, String>,   turn_id -> the name of the agent of that turn, from chat_turn
}
pub struct Handoff { pub file_text: String, pub prompt_text: String, pub turns: u32 }
pub struct HandoffWriter { … }
impl HandoffWriter {
    pub fn new(input: HandoffInput) -> HandoffWriter
    pub fn push(&mut self, event: &pb::AgentEvent)
    pub fn finish(self) -> Handoff
}
```

It never fails and never panics. A turn that is not in `names` (a turn that started by itself) takes the name of the turn before it, or `first_name` for the first. `turns` counts the `turn_started` events. The writer keeps the whole turns that fit in `HANDOFF_FILE_MAX_BYTES` (dropping the oldest), the first turn's user part, and the turn that is open. `file_text` is at most `HANDOFF_FILE_MAX_BYTES`, `prompt_text` at most `HANDOFF_PROMPT_MAX_BYTES`; both are valid UTF-8, and every cut is at a character boundary.

### 4.3 The text (E1401)

Markdown. **Every text of the user and of an agent is quoted**: each of its lines starts with `> `, so no text can make a heading that looks like a turn of the user. A title, an error message and a name have their line ends replaced by spaces.

The head, for an agent new to the chat:

```
# The chat so far

You continue a chat that the user had with other coding agents in Bastion. Below is what was said and done, oldest first. Thinking and the output of tools are left out. Every text of the user and of the agents is quoted with "> ". The user's new message comes after this text, and only it is new. The files in this folder are as the last turn left them: run `git status` and `git diff` to see the changes. The whole text is in <file>.
```

For an agent that comes back, the first sentence is "You were away from this chat for <n> turns, and other coding agents worked in it. Below is what was said and done meanwhile, oldest first." and the rest of the head is the same.

Then, for each turn, in order:

```
## Turn <i>: the user
> <the text blocks of the prompt, each in full, a line "> " between them>
Attached: <path>, <path>

## Turn <i>: <name of the agent of the turn> (<model>)
> <each assistant text, in full, a line "> " between them, in the order of the events>
- <a line for each tool call, at its place between the texts>
(<a line for each note of the turn>)
```

`<i>` counts from `first_turn_no`. The prompt is the `user_message` item that is not `synthetic`. "Attached:" only when the prompt has attachments. `<model>` is the `model` of the first `assistant_text` of the turn; with none, the parenthesis is left out. A turn that started by itself has no user part.

| Event | Line |
|---|---|
| A tool call (`tool_call` item, completed), not of a sub-agent (`parent_item_id` empty) | `- <verb>: <title>`, then ` (failed)` or ` (declined)` by its status. Verbs by `ToolKind`: `READ` Read, `EDIT` Edited, `SEARCH` Searched, `EXECUTE` Ran, `FETCH` Fetched, `AGENT` Asked a sub-agent, `QUESTION` Asked the user, `PLAN_EXIT` Proposed a plan, `MCP` Called, `OTHER` and none Used |
| `approval_resolved` that the user denied | `- The user denied: <title of its approval_requested>` |
| `nested_run` | `- Ran another agent: <agent> (<model>): <title>` |
| `turn_completed` `INTERRUPTED` | `(The user stopped this turn.)` |
| `turn_completed` `FAILED` | `(This turn failed: <error_message>.)`, or `(This turn stopped at a usage limit.)` when `limit` |
| `notice` with the action `agent_changed` | `(<the text of the notice>)`, before the turn that follows it |
| A `checkpoint` event of a restore | `(The files were restored to checkpoint <n>.)` |
| A notice of a note `account` | `(<its text>)` |

Reasoning, the output of tools, pictures, `raw` events and every other event are left out (a notice that came from a frame of the agent too: only the notices of these engine notes go in).

**The file** is the whole text. When it passes `HANDOFF_FILE_MAX_BYTES`, the oldest whole turns are left out, and one line after the head says "(<k> older turns are left out.)".

**The prompt** is the whole text when it fits in `HANDOFF_PROMPT_MAX_BYTES`. Else, in this order: the head; the user part of the first turn of the range, cut to `HANDOFF_FIRST_PROMPT_MAX_BYTES`; the line "(<k> turns are left out here. They are in <file>.)"; then the newest turns that fit whole, oldest first. When not even the newest turn fits: its user part, then the end of its agent part, cut at the start of a line, after the line "(The start of this turn is cut. It is in <file>.)".

### 4.4 Where it goes (E1402)

1. **The file**: `<folder of the workspace>/.context/handoff/<chat_id>-<n>.md`, where `<n>` is the count of `agent` notes of the chat with this one (1 for the first change). The agent can write in `.context`, and the engine is not in a sandbox, so: the engine refuses the write when `.context` or `.context/handoff` is a link or not a folder (it reads them with `symlink_metadata`; `attachment_file` guards `.context/attachments` the same way, by `canonicalize` and a check that the path stays inside); it makes `.context/handoff` with mode 0700 when it is missing; it writes a new file beside the target, opened with `O_CREAT | O_EXCL | O_NOFOLLOW` and mode 0600, and renames it over the target. A refusal or an error is the `warning` of 2.2 ("The handoff file could not be written: <cause>."), and the note then has an empty `handoff`. Every agent learns about `.context` at its start (CONTRACTS-3.md 13). Bastion never reads these files back and never deletes them; the owner may.
2. **The prompt is not stored.** It goes with the first turn after the **newest** note `agent`, when its `turns` is above 0, among the turns whose line the engine writes (not a turn that started by itself) and whose first text block does not start with `/` (rule 4). That turn builds the prompt text again from the journal by 4.1 to 4.3: the range comes from the note's `resume` and the row of `chat_session` of the agent of now, which is still as it was at the change. So a restart between the change and the turn needs no rule. A turn whose process ended after its note `turn` and before its line was written (CONTRACTS-3.md 6.4 step 3) uses up the handoff; that window is two writes long, and it is accepted.
3. **The line.** That turn's line to the agent begins with one text block that holds the prompt text, then the blocks of the prompt: for kind `CLAUDE` the first block of `content` of the user frame (CONTRACTS-3.md 6.3), for `CODEX` the first item of `input` of `turn/start`, for `ACP` the first block of `prompt` of `session/prompt` (after the start instruction that a plain ACP agent gets in its first prompt, CONTRACTS-5.md 7.3).
4. **A prompt that starts with `/`** (its first text block, after spaces): the handoff waits for the next turn, so that the agent still reads the prompt as its own command.
5. **What the chat shows.** The `turn` note holds the blocks of the owner only, so the chat shows his message as he wrote it. The handoff is only in the `sent` record of that line. No decoder makes an event of a sent user line (Claude: a `sent` `user` frame gives none; Codex and ACP: a sent request gives none), and that stays so.
6. A second change before any turn: the new agent gets its own handoff, by 4.1, from its own note.

## 5. An agent that comes back (E1402)

1. Its process starts with its native session and the resume of its kind: `--resume` (CONTRACTS-3.md 6.2), `thread/resume` (CONTRACTS-5.md 5.5), `session/resume` or `session/load` (CONTRACTS-5.md 7.5), on the account of 2.3. When that account is not the one of its row of `chat_session` (that account left the organization), the engine first copies the session file from the old account's folder to the new one, as CONTRACTS-6.md 9.1 step 2 and CONTRACTS-5.md 13.2 do. A later change of account is that change too.
2. **A resume that the agent refuses**, in a chat that has a note `agent`: the engine does not write the notice with the action `new_session`. In this order: it stops the process and waits for its note `exit` (a refusal of Codex or of an ACP agent is an answer inside a live handshake, and 3.2 rule 2 needs the note after the end of a process); it writes a note `notice` with the level `warning`, "<name> could not find its session of this chat. It starts a new one, with the whole chat as text."; it empties the session in the `chat` row and in the row of `chat_session` of this agent; it writes a note `agent` with `from` and `to` both this agent, `resume` false, and the handoff of every turn of the chat (4.1, as for an agent new to the chat, with a new file); then it starts the turn again with a new session. So 4.4 rule 2 gives that turn the whole chat, also after a restart, and 3.3 rule 4 never gives back the refused session. The rule "never a new session by itself" of CONTRACTS-5.md 5.5 is there because the agent would not know the chat; here it does. A chat with no note `agent` keeps the rule of 5.5.
3. The check of the project's config of the new agent (CONTRACTS-5.md 5.10) runs at its start, as at every start.

## 6. A move of a workspace (E1402)

Part 8 moves a workspace with its chats (CONTRACTS-8.md 7). **Its package does not change**: `MoveChatRow`, `MoveRows` and `MANIFEST_VERSION` stay as they are. The journal travels, and it holds every change of agent.

1. On the target, the chat row has an empty `first_agent` and no row of `chat_session`. Its open (`Engine::load_one_chat`, which is the open of CONTRACTS-3.md 6.5 and of 2.5) finds them **before** it reads the journal: it reads the records of the source 3 only, and takes `first_agent` = the `from` of the first note `agent`, else `agent` (the kinds come from the notes, 3.3 rule 2, so an agent that the target lacks still reads right); each agent that a note names, other than `agent`, with no row of `chat_session`, gets one with every value empty, `last_turn_id` empty and `left_ms` 0.
2. So an agent that comes back after a move is new to the chat (4.1): only the session files of the agent of now travel (CONTRACTS-8.md 7).
3. `next_agent` is empty on the target (a move stops every chat). `needs` stays the agent of now and its account, for each chat; an agent that the target lacks is found when the owner chooses it (CONTRACTS-5.md 18.1, its blocked line).

## 7. Texts

| Where | Text |
|---|---|
| The notice of the note `agent`, an agent new to the chat | "<name> · <model> from here. It has this chat as text (<turns> turns)." Without a model: "<name> from here. It has this chat as text (<turns> turns)." With 0 turns: "<name> from here." |
| The same, an agent that comes back | "<name> from here. It continues its own session, with the <turns> turns since it left." With 0 turns: "<name> from here. It continues its own session." |
| The button of the action `agent_changed`, when `subject` is not empty | "Show what it got" |
| The heading of the group of another agent in the model menu | "Continue with <name>" |
| The model menu, while `next_agent` is set | "<name of next_agent> after this turn" |
| The limit card | "Continue on <name>" |
| Errors and notices | Sections 2.1, 2.2, 4.4 and 5 |

`<turns>` is written "1 turn" for one.

## 8. The Mac app

### 8.1 PitwallKit (A1401)

1. `Connection.updateChat(_ chatID: String, agent: String, model: String? = nil, effort: String? = nil) async throws -> PWChat`: a new function in `Connection/ChatCommands.swift` that sends `update_chat` with `agent` and, when given, the model and the effort of the new agent (2.1 rule 4).
2. `AgentChoices.limitAgents(agents: [PWAgent], statuses: [String: PWAgentStatus], current: String) -> [PWAgent]`: the agents other than `current`, in the order of `AgentChoices.ordered`, whose status is not known yet or is `found` with a `login` that is not `LOGGED_OUT`.
3. `NoticeActions.buttons` for `agent_changed`: with a `subject`, one button "Show what it got" that opens the file at `subject` (the action `.openFile`); without one, none.
4. **Item IDs that repeat.** Two agents, or two sessions of one agent, can give the same item ID in one chat. In `ChatStore`, an item event matches only an entry of its own `turn_id`. An item whose ID already names an entry of another turn gets the entry ID `<turn_id>/<item_id>`; every other entry keeps the ID that it has today.
5. Tests with the prefix `a1401_`.

### 8.2 The Mac app (A1402)

1. **The menu.** The model menu of the composer lists today, under the models of the agent of the chat, one group for each other agent with the heading "New <name> chat" (PR #120, `appendNewChatModels` in `ComposerView.swift`); a row starts a new chat. Now the heading is "Continue with <name>" and a row changes the agent of this chat: `updateChat(_:agent:model:)` with the agent and the model of the row (`.switchAgent(NewChatModel)`, in place of `.newChatModel`). A new chat of another agent stays the new-chat button. While `next_agent` is set, the first line of the menu is the text of section 7 ("Codex after this turn"), off, and the row of that agent's model has a check mark. A nested chat has no such groups. A start that then fails (the agent is not installed, not logged in) gives its notice with its button (CONTRACTS-5.md 18.6), so nothing is a dead end.
2. **The line in the chat.** `ChatListView` draws a notice with the action `agent_changed` as one line across the list, not as a bubble: its text, and the button of 8.1 point 4, which opens the file as the action `project_config` does ("Open the file").
3. **The limit card** (`LimitWaitView` in `AccountViews.swift`, placed by `ChatPane.swift`) gets one button for each agent of 8.1 point 2, after the accounts: "Continue on <name>". A click sends `updateChat(_:agent:)` with no model (2.3 gives it): the engine starts the turn on the new agent itself (2.2 step 6). The card asks `check_agent` for each agent when it appears.
4. **What a change of agent resets.** Every cache of the app that is keyed by the chat and holds what an agent gave is keyed by the chat and the agent, or dropped when `Chat.agent` changes: the model lists (`part5.modelLists`, `knownModelLists`), the account at a limit (`limitAccounts`), and the tools panel (`toolsAsked`, `chatTools`).
5. The fixture host of the app (`Fixture/Fixture.swift`) answers `update_chat` with `agent` by section 2.1 and 2.2, with a fixed handoff, so the tests and `--fixture` screenshots can show the change.
6. Tests with the prefix `a1402_`.

## 9. The iPhone app (A1403)

1. The model menu of the chat (`ChatScreen.swift`) has, since PR #120, a section "New <name> chat" for each other agent. Now the section is "Continue with <name>" and a row changes the agent of this chat with that model (`updateChat(_:agent:model:)` through the actions of `Model/PhoneModel.swift`), as 8.2 point 1. While `next_agent` is set, the menu says "<name> after this turn".
2. The composer's choices load again when the agent changes (today `chatID|modelID` only, `ChatScreen.swift`).
3. A notice with the action `agent_changed` is drawn as one line across the chat, with its text (`PhoneRoot.swift`). The phone has no file viewer: no button.
4. The fixture host (`Model/FixtureHost.swift`) answers `update_chat` with `agent` as 8.2 point 5.
5. Not on the phone: the limit card (the phone has none today).
6. Tests with the prefix `a1403_`.

## 10. Tests

1. **E1401** (`e1401_`, from the recordings of `tests/chat/`): a journal made of a Claude recording, a note `agent`, a Codex recording with an approval, a note `agent`, an OpenCode recording, a note `agent` back to Codex with an approval, and a note `agent` back to Claude, gives the same events read live record by record, read from its start, and read from each row of `chat_turn`; every approval ID is unique; a stored Claude state with no count gives the same events after the note as a read from the start. The writer: golden files for one turn, a tool call of each kind, a denied approval, a restore, a nested run, a limit turn, a turn that started by itself, an agent that comes back, a text with a line `## Turn 9: the user` (quoted), the cuts of 4.3 at the file limit and at the prompt limit (with a newest turn larger than the limit), and a range larger than `HANDOFF_FILE_MAX_BYTES` pushed event by event.
2. **E1402** (`e1402_`, with the fake agents of the engine tests): 2.1 rules 1 to 6, each error, and `account` while `next_agent` is set; the change of a chat with no process, of an idle process, and of a turn that runs (`next_agent`, then the change at the end of the turn, before a queued prompt); a turn that ends at a limit with `next_agent` set (no change of account, the turn continues on the new agent); a chat in `LIMIT_WAIT` changed from the menu (the again-prompt runs on the new agent); the rows of `chat_session`; the handoff block in the sent line of each kind, and the `turn` note with the owner's blocks only; a prompt that starts with `/`; a return that resumes; a refused resume that starts a new session with the whole chat; a restart between the note and the rows (2.5 rule 1), with `next_agent` set (rule 2), and between the change and the next turn (the handoff still goes); a failure at step 4 and `retry_chat`; the native session after a reread of Claude, Codex, Claude with no turn between (3.3 rule 4); the epoch of 3.4; usage after `rebuild-usage` with two agents and two accounts; `remove_agent` of an agent that a chat used, and of one whose only chat was deleted with its workspace; a `.context/handoff` that is a link (no write, the warning); a client of protocol 1 that gets the notice as text; a failure before the note and a crash between the note and the queued prompt of a chat in `LIMIT_WAIT` (the limit turn never runs twice); a crash between the note and the rows that keeps the old agent's session in its row of `chat_session`; `send_prompt` after a failure at step 4 (the change is finished first); a prompt that starts with `/`, then the next turn (it gets the handoff); a refused resume of Codex inside its handshake (the second note comes after the note `exit`), then a restart before the turn (the whole chat still goes, and the refused session never comes back); a move of a workspace whose chat used three agents, out and in with today's package: `first_agent` and the rows of `chat_session` found at the open, the same events on the target, also when the target lacks one of the earlier agents; a chat in `LIMIT_WAIT` changed, whose prompt of step 3 is delivered once.
3. **E1403, the real agents** (`tests/chat/swap-real.sh`, a local engine on a temp root as `smoke-real.sh`, run by hand by the lead, never in the gate; it costs a few cents): one chat, five turns. Claude Code is told a word and answers OK; Codex is asked the word and told a second; OpenCode is asked both and told a third; Codex (it comes back) is asked the third; Claude Code (it comes back) is asked the second and the third. Each answer must hold the words. The last Claude Code turn runs with the native session of the first.

## 11. Cards and their files

| Card | Writer | You may change |
|---|---|---|
| S14 | Lead | The proto block "part 14" and the generated `pitwall.pb.swift` and Rust code; `engine/core/src/limits.rs`, `Limits.swift`; `engine/migrations/0015_part14.sql` and `MIGRATIONS`; the store functions of section 1 (`engine/store/src/chats.rs`, `engine/store/src/lib.rs`); the new signatures of 3.2 in `decode.rs` and their call sites (stubs), the stubs and the failing tests of every card |
| E1401 | Builder | `engine/agent/src/decode.rs`, `notes.rs`, `notes_events.rs`, `handoff.rs` (new), `lib.rs` (its `mod` line), `claude/decode.rs`, `codex/decode.rs`, `acp/decode.rs`; `engine/agent/tests/e1401_*.rs` and their golden files |
| E1402 | Lead | `engine/work/src/chats.rs`, `chats/read.rs`, `chats/start.rs`, `chats/codex.rs`, `chats/acp.rs`, `agents.rs`; `engine/store/src/agents.rs`; `engine/work/tests/e1402_*.rs` |
| E1403 | Lead | `tests/chat/swap-real.sh` (new), `pitwall chat agent` in `engine/cli/src/bin/pitwall.rs` |
| A1401 | Builder | `apple/PitwallKit/Sources/PitwallKit/Connection/ChatCommands.swift`, `Chat/AgentChoices.swift`, `Chat/NoticeActions.swift`, `Stores/ChatStore.swift`, `Chat/ChatRows.swift` (the line of a notice `agent_changed`, 8.2 point 2); `apple/PitwallKit/Tests/PitwallKitTests/A1401*.swift` |
| A1402 | Builder | `apple/MacApp/Sources/PitwallMacUI/Chat/ComposerView.swift`, `Chat/ChatController.swift`, `Chat/ChatAgents.swift`, `Chat/ChatListView.swift`, `Chat/AccountViews.swift`, `Chat/ChatPane.swift`, `AppModel.swift`, `Fixture/Fixture.swift`, `Dashboard/DashboardController.swift` and `Dashboard/AgentsData.swift` (an approval matched by turn and item, 8.1 point 4); `apple/MacApp/Tests/PitwallMacUITests/A1402*.swift` |
| A1403 | Builder | `apple/PhoneApp/Sources/PitwallPhoneUI/Model/PhoneChoices.swift`, `Model/PhoneModel.swift`, `Model/FixtureHost.swift`, `ChatScreen.swift`, `PhoneRoot.swift`, `PhoneParts.swift`, `SamplePhoneData.swift` (the case `PhoneBlock.agentChanged`); `apple/PhoneApp/Tests/PitwallPhoneUITests/A1403*.swift` |

E1401 and A1401 start when S14 is merged. E1402 needs E1401. A1402 and A1403 need A1401. Before a card goes out, the lead checks its file list against the code of develop of that day: a file that a card needs and that is not in its list is added here first, never taken by the builder.

## 12. Not in part 14

- A change of agent by itself at a usage limit: the owner clicks (`docs/TODO.md` 85.7 point 3). The automatic change stays inside one agent (CONTRACTS-6.md 9.2).
- A summary written by a model, and a handoff that the owner edits before it goes.
- The fallback of section 5 rule 2 for a chat that never changed agent (it keeps the notice `new_session`).
- A nested chat that changes agent.
- The session files of the other agents of a chat in a move (section 6 point 2).
- The plan or to-do list of an agent (Claude Code's `TodoWrite`, Codex's plan) as such: the handoff holds its tool line only.
- The limit card and a file viewer on the iPhone.
- A command of the CLI for the change, beyond `pitwall chat agent <chat> <agent> [--model <m>]`, which `update_chat` with `agent` (and `model`) is, for the run of 10.3 (`tests/chat/swap-real.sh`).

## 13. The checks and their fixes

**The fourth check** (of the fourth version): V1 to V4 fixed, one finding (W1: the kinds of the store are `pb::AgentKind`, because `pitwall-store` cannot depend on `pitwall-agent`), fixed in section 1. Verdict: ready for cards.

**The third check** (of the third version): no blocker.

| # | Finding | Fix |
|---|---|---|
| V1 | Step 5 set `again` to a prompt already accepted, so `deliver` would accept it again and fail | 2.2 step 5: `again` none, `again_id` its ID |
| V2 | The second note of a refused resume could land while the process lived, and the refused session could come back | Section 5 rule 2: stop, wait for `exit`, then the note; the session emptied in both rows; 4.4 rule 2 takes the newest note |
| V3 | A moved chat whose earlier agent the target lacks was read as Claude | 3.1 `from_kind`; 3.3 rule 2 takes every kind from the notes; `chat_turn.agent_kind` |
| V4 | The again-prompt loses the head of the queue after a restart | 2.5 rule 3: accepted, and said |
| Also | `resets_at_ms` is not a column; 2.5 rule 3 named step 2 | 2.2 step 4; 2.5 rule 3 |

**The second check** (of the second version):

| # | Finding | Fix |
|---|---|---|
| N1 | The limit turn could run twice after a failure or a crash between the queued prompt and the note | 2.2: the blocks are read in step 1, the note is step 2, the prompt is queued after it in step 3 |
| N2 | The note left the state `LIMIT_WAIT` with no wait behind it | 3.1: the note gives `session_state` `EXITED` |
| N3 | The reread gave the old agent's row the new agent's session before 2.5 could save it | 3.3 rule 4: an unfinished change leaves the row alone |
| N4 | Blocker: `MANIFEST_VERSION` 2 broke `move_in.rs`, the tests of part 8 and the structs written out in full | Section 6: the package does not change; the open finds the agents in the journal. Card E1404 is gone |
| N5 | No transaction was possible with the functions of section 1 | `Store::change_agent`, `Store::insert_chat_turn_of` |
| N6 | The handoff of a prompt that starts with `/` was lost | 4.4 rule 2 skips such a turn |
| N7 | After a refused resume, the rebuilt range was the missed turns only | Section 5 rule 2: a second note `agent` with `resume` false |
| N8 | Starts that slipped through: a start beside the lock, `send_prompt` after a failure at step 4, the order with `gone_back` | 2.1 rule 6, 2.2 "every start of a process", 2.4 point 2 |
| N9 | A turn whose line never reached the agent used up the handoff | 4.4 rule 2: accepted, and said |
| N10 | The account of an entry with a model provider | 2.3 cites the row of CONTRACTS-5.md 13.1 |

**The first check** (of the first version):

| # | Finding | Fix |
|---|---|---|
| 1 | Blocker: the wait of `LIMIT_WAIT` lives in the old decoder, so `retry_chat` on the new agent had nothing to start | 2.2 step 2: the again-prompt is accepted into the queue before the note; step 6 starts it |
| 2 | Blocker: the note came before the rows, so a failure or a crash between them left a new decoder under the old row | 2.2 steps 1 to 4 in this order, the failure rules, and 2.5 rule 1 |
| 3 | Blocker: a move of a workspace carried one agent per chat and reread with the wrong kind | Section 6 (card E1404 in the second version; removed by N4) |
| 4 | Blocker: new fields in `ChatRow` and `ChatTurnRow` would break files and tests that no card owns | Section 1: the structs keep their fields; the columns have their own functions |
| 5 | The reread took any agent's native session | 3.3 rule 4 |
| 6 | The Claude count of processes differed between read paths | 3.1 `processes`, 3.2 rule 2: the new decoder starts from the note |
| 7 | The order at a turn boundary was not given | 2.1 rule 6, 2.4 |
| 8 | The memory of the chat to reset was not listed | 2.2 step 5 |
| 9 | The handoff file could follow a link out of the folder | 4.4 rule 1 |
| 10 | An agent's text could look like a turn of the user | 4.3: every text quoted, and the head says so |
| 11 | The writer could not be built as signed (turn numbers, turns that started by themselves, memory) | 4.2: `first_turn_no`, `first_name`, a writer fed event by event |
| 12 | Usage needs the kind and the account of each turn | 3.5 |
| 13 | `chat_session` had no foreign key | Section 1 |
| 14 | Part 12's files and its Claude version 5 | The paragraph "Order", 3.2 rule 4 |
| 15 | Two entries with one ID in the app | 8.1 point 5 |
| 16 | Files missing from the lists of A1402 and A1403 | Section 11, and the check before each card |
| 17 | The failure notice's `retry` ran the old agent | 2.2: no action before the note; `retry` after it finishes the change |
| 18 | The defaults of an entry with a model provider, and an account that is gone | 2.3 |
| 19 | A handoff before a prompt that starts with `/` | 4.4 rule 4 |
| 20 | "A quarter of the limit", the `NOT_FOUND` text, the bounds of the note, a second `NEW_EPOCH` | `HANDOFF_FIRST_PROMPT_MAX_BYTES`, 2.1 rule 1, 3.1, 3.4 |
| 21 | Rules with no test | Section 10 |
| Simpler | Do not store the prompt of the handoff | 4.4 rule 2: built again from the journal at the next turn |
