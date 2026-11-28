# Pitwall: contract of part 10, ideas by voice and agent feedback

Date: 21 Nov 2026, first version, by the lead of part 10. The owner's ask is in `docs/TODO.md` sections 73 (the voice agent, version 1) and 40.1 (agent feedback), his words in `notes/2026-11-21-owner-notes-voice.md`. This file and `proto/pitwall/v1/pitwall.proto` (the block "part 10") are the contracts. They rank as `CONTRACTS.md` to `CONTRACTS-9.md` do, and every rule of those files still holds. Only the lead changes this file.

**What it builds.** The owner walks with music on and the phone locked, talks to a voice agent (ElevenLabs), brainstorms, and the agent saves each idea into the engine's database. He reads the ideas later on the phone and the Mac. Every agent in a chat can send feedback (a missing tool, a bad design, an error) with a new hub tool; the owner reads it on the Mac. No Chief: the voice agent starts no work.

**Cards.** E1001 (engine, section 1 to 4), A1001 (iPhone and the ElevenLabs agent, section 5 and 6), A1002 (Mac, section 7). No two cards change the same file.

**Protocol rules** (as part 9): the arms `Command` 99 to 105 and `CommandResult` 66 to 70, at the end of their `oneof`, protocol 2 only (CONTRACTS-7.md 6.5), with their row in the version table (CONTRACTS-7.md 2.4, `engine/net/src/version.rs`). On a connection of version 1 a host answers `INVALID_ARGUMENT` "This command needs protocol 2."

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/PitwallKit/Sources/PitwallKit/Limits.swift` (both by E1001).

| Name | Value | For |
|---|---|---|
| `IDEA_TITLE_MAX_BYTES` | 300 | `title` of an idea |
| `IDEA_TEXT_MAX_BYTES` | 16384 | `body`, and `summary`, each |
| `IDEA_TRANSCRIPT_MAX_BYTES` | 524288 | `transcript` |
| `IDEA_LIST_MAX` | 1000 | ideas in one `ideas` |
| `IDEA_LIST_BYTES` | 786432 | encoded `ideas` of one `ideas` (below `MAX_MESSAGE_FRAME`) |
| `FEEDBACK_TITLE_MAX_BYTES` | 300 | `title` of a feedback |
| `FEEDBACK_DETAILS_MAX_BYTES` | 16384 | `details` of a feedback |
| `FEEDBACK_PER_HOUR` | 10 | feedback from one chat in the last 60 minutes |
| `FEEDBACK_LIST_MAX` | 500 | feedback in one `feedback_list` |
| `VOICE_START_TIMEOUT` | 10 s | the call to ElevenLabs of `start_voice` |

## 2. The store (E1001)

### 2.1 Migration `engine/migrations/0008_part10.sql`

Appended last to `MIGRATIONS` (its place is its version). No foreign key: a feedback outlives its chat.

```sql
CREATE TABLE idea (
  idea_id     TEXT PRIMARY KEY NOT NULL,
  title       TEXT NOT NULL,
  body        TEXT NOT NULL,
  summary     TEXT NOT NULL,
  transcript  TEXT NOT NULL,
  source      TEXT NOT NULL CHECK (source IN ('voice', 'typed')),
  created_ms  INTEGER NOT NULL,
  device_id   TEXT NOT NULL,
  saved_ms    INTEGER NOT NULL
);
CREATE INDEX idea_by_created ON idea (created_ms DESC);

CREATE TABLE feedback (
  feedback_id  TEXT PRIMARY KEY NOT NULL,
  kind         TEXT NOT NULL CHECK (kind IN ('missing_tool', 'bad_design', 'error')),
  title        TEXT NOT NULL,
  details      TEXT NOT NULL,
  state        TEXT NOT NULL CHECK (state IN ('new', 'accepted', 'dropped')),
  chat_id      TEXT NOT NULL,
  workspace_id TEXT NOT NULL,
  project_id   TEXT NOT NULL,
  agent        TEXT NOT NULL,
  model        TEXT NOT NULL,
  created_ms   INTEGER NOT NULL
);
CREATE INDEX feedback_by_chat ON feedback (chat_id, created_ms);
CREATE INDEX feedback_by_created ON feedback (created_ms DESC);
```

### 2.2 The commands

Any paired app device may send them. The device `cli` cannot: an agent on the host can run the `pitwall` tool and speak as `cli` (the rule of `Engine::guard`), and these are the owner's ideas, feedback and voice. From `cli`, every command of this table is refused with `FAILED_PRECONDITION` "Use the app.", except `set_voice_key` while no voice key is stored (the first setup with `pitwall voice key`, section 4). None is stored as a command result for replay beyond the usual rules; none is refused for a workspace state.

| Command | Result | Rules |
|---|---|---|
| `save_idea` (99) | `idea` (66) | `idea_id`: a UUID in lower case, else `INVALID_ARGUMENT`. `title` trimmed, not empty, at most `IDEA_TITLE_MAX_BYTES`. `body`, `summary` at most `IDEA_TEXT_MAX_BYTES`; `transcript` at most `IDEA_TRANSCRIPT_MAX_BYTES`. `source` is `voice` or `typed`. `created_ms` above 0. `device_id` is the caller's device; `saved_ms` the engine's clock. An `idea_id` that is stored already: nothing changes and the answer is the stored idea (a retry after a lost answer). |
| `list_ideas` (100) | `ideas` (67) | Newest first by `created_ms`, then `idea_id`. Each with `transcript` empty. At most `IDEA_LIST_MAX`, and the engine stops adding at the first idea that would take the encoded list above `IDEA_LIST_BYTES`. |
| `read_idea` (105) | `idea` (66) | The whole idea. Unknown: `NOT_FOUND`. |
| `list_feedback` (101) | `feedback_list` (68) | Newest first, at most `FEEDBACK_LIST_MAX`. |
| `update_feedback` (102) | `feedback` (69) | `state` not `UNSPECIFIED` (`INVALID_ARGUMENT`); unknown ID `NOT_FOUND`. Any state can go to any state. |
| `set_voice_key` (103) | `done` | Section 4. |
| `start_voice` (104) | `voice_session` (70) | Section 4. |

## 3. The hub tool `send_feedback` (E1001)

Added to the engine tools of every chat (CONTRACTS-3.md 16.4, `engine/agent/src/hub.rs`), beside `workspace_info`, and allowed with no approval wherever `workspace_info` is (for example the `--allowedTools` of a Claude chat).

- Description: `Send feedback to the owner of Pitwall: a tool you needed and did not have, a screen, tool or flow that got in your way, or an error. Write what you tried, what happened and what you expected. Never paste a secret, a token or a password.`
- `inputSchema`: `{"type":"object","properties":{"kind":{"type":"string","enum":["missing_tool","bad_design","error"]},"title":{"type":"string","description":"One line."},"details":{"type":"string"}},"required":["kind","title","details"]}`
- Rules: `title` trimmed, 1 to `FEEDBACK_TITLE_MAX_BYTES`; `details` at most `FEEDBACK_DETAILS_MAX_BYTES`; a bad argument is a tool error (`isError` true) with the reason. When the chat already sent `FEEDBACK_PER_HOUR` in the last 60 minutes: `isError` true, `Too much feedback from this chat. Try again in an hour.`, nothing stored.
- Stored with `state` `new`, a new UUID, and the chat's `chat_id`, `workspace_id` (empty when none), `project_id`, `agent`, and `model` (the chat's, empty when none).
- Answer: `Feedback saved. The owner reads it on the Feedback page.`
- Listed in `hub_call` right after `workspace_info`, not in `tools::offered_hub_tools`: it is not in the tools panel, cannot be turned off, and is outside `HUB_TOOLS_MAX`. It carries `readOnlyHint`, an exception to CONTRACTS-4.md W2 decided by the lead: it is the only way a Codex chat runs it with no approval card, and it writes only a rate-limited row for the owner.

## 4. The voice key and `start_voice` (E1001)

- **Where.** `state/voice.json`, mode 0600, written atomically: `{"api_key": "...", "agent_id": "..."}`. A path of its own in `engine/core/src/paths.rs` (`voice_file`). The key is never logged, never in a reply, an error or a test fixture that looks real.
- **`set_voice_key { api_key, agent_id }`.** From `cli`, only while no key is stored; when one is, it is refused with `FAILED_PRECONDITION` "A voice key is set. Change it from the app, or delete state/voice.json on the host." (an agent speaking as `cli` must not point the phone at another agent). Both trimmed. `api_key` empty: the file is removed (voice off; `agent_id` ignored). Else both must be non-empty printable ASCII with no space, else `INVALID_ARGUMENT`.
- **`start_voice`.** No file: `NOT_FOUND` "Voice is off on this host. Run: pitwall voice key". Else one HTTPS `GET https://api.elevenlabs.io/v1/convai/conversation/get-signed-url?agent_id=<agent_id>` with the header `xi-api-key: <api_key>`, through the engine's existing HTTPS client (the one of part 4's outside MCP servers), within `VOICE_START_TIMEOUT`. A 200 with a JSON body whose `signed_url` starts with `wss://`: answer it. Anything else: `TOOL_FAILED` "ElevenLabs refused the voice key (HTTP <status>)." or "ElevenLabs could not be reached." (the body goes to the engine log only, never the key).
- **CLI.** `pitwall voice key --agent <agent_id>` reads the API key from stdin (never from the command line, which other users can see), sends `set_voice_key`. `pitwall voice off` sends it with an empty key.

## 5. The iPhone app (A1001)

1. **An Ideas tab** in the phone's tab bar, beside Workspaces. At the top, a large Talk button; under it a one-line field "Type an idea" (Return saves it, `source` `typed`, the title is its first line); then the ideas, newest first (title, the first line of the summary or body, the relative date, "Not sent yet" for one still waiting). A tap opens the idea: title, body, summary, then the transcript (`read_idea`).
2. **Saving never fails.** An idea is written first to a file in the app's Application Support (`ideas-pending.json`), then sent with `save_idea`. It leaves the file only on an answer `idea`. The file is sent again at each connection and at each new save; the same `idea_id` makes a retry harmless.
3. **The talk.** Talk asks `start_voice`, opens the signed address with `URLSessionWebSocketTask`, and speaks ElevenLabs' Agents WebSocket protocol (check every message name and field against ElevenLabs' current docs before writing it): the mic as 16 kHz 16-bit mono PCM in `user_audio_chunk`, the agent's `audio` played as it comes, `interruption` stops the playback at once, `ping` answered with `pong`, `user_transcript` and `agent_response` kept as the transcript lines `Owner: …` and `Agent: …`, `client_tool_call` answered with `client_tool_result`. No new package: Foundation and AVFoundation only. The button shows Talking with a Stop, and the last two lines of the transcript under it. A talk ends on Stop, on the socket's close, or on an error, which is shown in one line.
4. **Music keeps playing.** The audio session: category `playAndRecord`, options `mixWithOthers`, `allowBluetoothHFP`, `defaultToSpeaker`. When voice processing (echo cancelling) is on, its ducking of other audio is set to the minimum (`AVAudioVoiceProcessingOtherAudioDuckingConfiguration`, `enableAdvancedDucking` false, `duckingLevel` `.min`). The app never stops another app's audio.
5. **The phone locked.** `UIBackgroundModes` `audio` and `NSMicrophoneUsageDescription` ("Bastion listens while you talk to your voice agent.") in the app's `project.yml` and `Info.plist`. The talk goes on with the screen off. An audio interruption (a call) ends the talk and keeps what was said.
6. **The client tools** the app answers (their names and arguments are those of section 6):
   - `save_idea { title, body, summary }`: a new idea, `source` `voice`, with the transcript of the talk until now, saved by rule 2. Answer: `Saved.`
   - `find_ideas { query }`: the saved ideas whose title, body or summary holds the query, ignoring case, newest first, at most 10: one line each, `<date>: <title>. <summary or body, first 200 characters>`. None: `No idea matches.`
   - `workspaces_status {}`: from the app's own model, one line for each workspace: its name, its project, and what its chats do (working, waiting for the owner, done, failed). Read only.
7. Tests with the prefix `a1001_`: the pending file (save, send, retry, an answer removes it), the parsing of each server message and the encoding of each client message from recorded samples, the three client tools, the audio session's options.

## 6. The ElevenLabs agent (A1001)

`deploy/voice-agent/agent.json` is the agent: its name `Bastion`, its first message, its prompt, its model (a Claude model that ElevenLabs offers), its voice, and the three client tools of 5.6 (each `"type": "client"`, with its parameters and "wait for response"). `deploy/voice-agent/apply.sh` creates it (no ID given) or updates it (`--agent <id>`) through ElevenLabs' API, reading the API key from stdin, and prints the agent ID. Check the API's paths and fields against ElevenLabs' current docs.

The prompt makes it a brainstorm partner for a busy founder who is walking: short spoken answers (one to three sentences), asks one sharp question at a time, pushes back when an idea is weak, and saves an idea with `save_idea` as soon as it is clear, without being asked, then says only "Saved". It uses `find_ideas` when he asks about earlier ideas, and `workspaces_status` when he asks what is being done. It never says it will start work, open a PR or change code: version 1 cannot.

## 7. The Mac app (A1002)

Two Dashboard pages, in the look of the existing pages and their conventions:

1. **Ideas.** The list, newest first (`list_ideas`): title, first line of summary or body, date, "voice" or "typed". The selected idea on the right: title, body, summary, transcript (`read_idea`). A Refresh button, and a refresh each time the page comes forward.
2. **Feedback.** The list, newest first (`list_feedback`), with a filter by kind (All, Missing tool, Bad design, Error) and by state (New by default). Rows with the same kind and title are one row with a count. The selected one on the right: kind, title, details, the agent, model, project and workspace, its date, and Accept and Drop (`update_feedback`), and "Open chat" when the chat still exists. Refresh as Ideas.
3. Tests with the prefix `a1002_`: grouping, filters, and that Accept sends `update_feedback` for the right ID.

## 8. Not in part 10

Live updates of ideas and feedback between devices (each page refreshes; a host event comes later), the share sheet and states of ideas (TODO 19), Chief, orders and PRs by voice (TODO 74), a Settings page for the voice key (the CLI sets the first one; when the app can set it, `set_voice_key` from `cli` is refused always, which closes the first-use window: until then an agent could set a key before the owner, though ARCHITECTURE.md's threat model already gives a process of the owner's user full control of `state/`), a lock-screen transcript.
