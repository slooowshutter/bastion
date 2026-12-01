# Bastion: contract of part 11, the voice agent version 2: the host does everything

Date: 22 Nov 2026, first version, by the lead of part 11. Not built yet: the owner reads it first. The owner's ask is in `notes/2026-11-22-owner-notes-voice-v2.md`. This file and `proto/bastion/v1/bastion.proto` (the block "part 11") are the contracts. They rank as `CONTRACTS.md` to `CONTRACTS-10.md` do, and every rule of those files still holds, except where a section below says that it replaces one. Only the lead changes this file.

**What it builds.** In version 1 (CONTRACTS-10.md) the phone opened the socket to ElevenLabs, answered the agent's tools and kept the transcript; the host only gave a signed address. In version 2 the host does all of it. The phone is a mic, a speaker and a screen: it streams the owner's voice to the host on the connection it already has, and plays what comes back. The host opens the ElevenLabs Agents WebSocket, relays the audio both ways, runs `save_idea`, `find_ideas` and `workspaces_status` in its own database, stores every line of every talk as it is said, and keeps the voice settings (the music step and the agent's voice). The owner sees every past talk on the phone and the Mac, and resumes any of them from the phone. The API key and the signed address never leave the host.

```
 iPhone (mic, speaker, screen)
   │  talk_audio: 100 ms of PCM 16 kHz, binary protobuf
   ▼  the engine connection it already has (WebSocket over Tailscale)
 charlot, the host engine
   │  the tools, run here: save_idea, find_ideas, workspaces_status
   │  every line stored at once: talk, talk_line; idea.talk_id → talk
   │  the settings: voice_settings
   ▼  wss + JSON (base64 audio), opened with a signed address
 ElevenLabs Agents (us-central1)
```

**The delay it adds, measured on 22 Nov.** The phone on 4G reaches charlot directly over Tailscale (IPv6, no relay). With a ping every 100 ms, as during a talk: median 40 ms, 90 % under 103 ms, best 20 ms. charlot to ElevenLabs' door (Google, Paris): median about 7 ms. Both ways then pay the same trip to ElevenLabs' servers in us-central1 (about 110 ms) and the same work there: from the end of the owner's sentence to the agent's first sound, 1.3 to 2.3 s in a real talk of 22 Nov (the model takes 0.5 to 1.7 s of it). The phone's own way to ElevenLabs on 4G could not be measured from a Mac; taken as the 4G leg alone, about 30 ms, the relay adds about 15 ms to a turn, about 60 ms at the worst moments: 1 % of a turn. If Tailscale ever falls back to its Paris relay, add about 20 ms.

**What it replaces in CONTRACTS-10.md.** 5.3 (the phone's socket) and 5.6 (the client tools on the phone) are replaced by sections 3, 4 and 7 here. `start_voice` (section 4 there) stays, unchanged, for phones that run a build of version 1; nothing of version 2 calls it. The rule of 5.2 (a typed idea is kept on the phone until the host has it) stays.

**Cards.** E1101 (engine: sections 1 to 6), A1101 (iPhone and `BastionKit`: section 7), A1102 (Mac: section 8). The lead writes the proto block, the generated Swift (`bastion.pb.swift`), the two limit files and `deploy/voice-agent/agent.json` (section 6) in the commit of this contract. No two cards change the same file.

**Protocol rules** (as part 10): the arms `ClientMessage` 13, `HostMessage` 23, `ResumeReset.state` 9, `Command` 106 to 110 and `CommandResult` 71 to 74, at the end of their `oneof`, protocol 2 only (CONTRACTS-7.md 6.5), with their row in the version table (`engine/net/src/version.rs`). On a connection of version 1 a host answers `INVALID_ARGUMENT` "This command needs protocol 2."; a `talk:` subscribe there ends with the same error. As every command of part 10, none of part 11 is open to the device `cli` (CONTRACTS-10.md 2.2): `FAILED_PRECONDITION` "Use the app.", and a `talk:` subscribe from `cli` ends with that error.

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/BastionKit/Sources/BastionKit/Limits.swift`.

| Name | Value | For |
|---|---|---|
| `TALK_AUDIO_MAX_BYTES` | 16000 | `pcm` of one `talk_audio` (0.5 s). The phone sends 100 ms (3200 bytes) |
| `TALK_AUDIO_QUEUE` | 64 | pieces of the agent's audio that wait for the phone; more are dropped (3.4) |
| `TALK_NO_AUDIO_END` | 30 s | no `talk_audio` for this long: the phone is gone, the talk ends |
| `TALK_LINE_MAX_BYTES` | 16384 | `text` of one line, cut at a character boundary |
| `TALK_LINES_MAX` | 4000 | lines of one talk; later lines are not stored (one `warn`) |
| `TALK_FIRST_LINE_MAX_BYTES` | 200 | `first_line` of a talk in a list |
| `TALK_LIST_MAX` | 500 | talks in one `talks` |
| `TALK_LIST_BYTES` | 786432 | encoded `talks` of one `talks`, as `IDEA_LIST_BYTES` |
| `TALK_RESUME_CONTEXT_BYTES` | 65536 | the earlier lines that a resume gives the agent: the newest whole lines that fit (3.7) |
| `TALK_SUMMARY_WAITS` | 30 s, 2 min, 10 min | after a talk ends, when the host asks ElevenLabs for its title and summary (3.6) |
| `VOICE_NAME_MAX_BYTES` | 100 | `voice_name` |
| `VOICES_MAX` | 100 | voices in one `voices` (one page of ElevenLabs) |
| `VOICE_DEFAULT_ID` | `56bWURjYFHyYyVf490Dp` | the voice when none is stored (Emma, as `agent.json`) |
| `VOICE_DEFAULT_NAME` | `Emma` | |
| `VOICE_DEFAULT_MUSIC` | `more` | as `MusicDuck.standard` of version 1 |
| `VOICE_CREDITS_LOW` | 1000 | credits left below which a close 3000 is said to be credits that ran out (3.2): about one minute of talk (399 credits for 25 s, 22 Nov) |

`VOICE_START_TIMEOUT` (10 s, part 10) now bounds the whole start of a talk: the signed address, the socket, and `conversation_initiation_metadata`.

## 2. The store (E1101)

### 2.1 Migration `engine/migrations/0009_part11.sql`

Appended last to `MIGRATIONS`. The owner asked for keys between the tables: an idea said in a talk points to it (`idea.talk_id`), and each line points to its talk. Foreign keys are on in the store (`PRAGMA foreign_keys = ON`). No talk is ever deleted in part 11.

```sql
CREATE TABLE talk (
  talk_id     TEXT PRIMARY KEY NOT NULL,
  device_id   TEXT NOT NULL,
  started_ms  INTEGER NOT NULL,
  title       TEXT NOT NULL
);
CREATE INDEX talk_by_started ON talk (started_ms DESC);

CREATE TABLE talk_part (
  talk_id          TEXT NOT NULL REFERENCES talk (talk_id),
  part             INTEGER NOT NULL,
  conversation_id  TEXT NOT NULL,
  device_id        TEXT NOT NULL,
  started_ms       INTEGER NOT NULL,
  ended_ms         INTEGER NOT NULL,
  end_reason       TEXT NOT NULL CHECK (end_reason IN
                     ('', 'stopped', 'agent', 'phone_lost', 'elevenlabs_lost', 'replaced', 'engine_stopped', 'failed')),
  summary          TEXT NOT NULL,
  PRIMARY KEY (talk_id, part)
);

CREATE TABLE talk_line (
  talk_id  TEXT NOT NULL REFERENCES talk (talk_id),
  seq      INTEGER NOT NULL,
  part     INTEGER NOT NULL,
  who      TEXT NOT NULL CHECK (who IN ('owner', 'agent')),
  text     TEXT NOT NULL,
  at_ms    INTEGER NOT NULL,
  PRIMARY KEY (talk_id, seq),
  FOREIGN KEY (talk_id, part) REFERENCES talk_part (talk_id, part)
);

ALTER TABLE idea ADD COLUMN talk_id TEXT REFERENCES talk (talk_id);
CREATE INDEX idea_by_talk ON idea (talk_id);

CREATE TABLE voice_settings (
  one         INTEGER PRIMARY KEY CHECK (one = 1),
  music       TEXT NOT NULL CHECK (music IN ('keep', 'little', 'more', 'most')),
  voice_id    TEXT NOT NULL,
  voice_name  TEXT NOT NULL,
  updated_ms  INTEGER NOT NULL
);
```

- **A talk has parts.** Its first part starts with it; each resume (3.7) adds the next part, with a new ElevenLabs conversation. `seq` goes on across the parts, so the lines of a talk read as one text.
- A part that runs has `ended_ms` 0 and `end_reason` ''. At most one part runs on the host. `conversation_id` is '' until ElevenLabs gives it. `talk.title` (ElevenLabs' title of the first part) and `talk_part.summary` are '' until 3.6 fills them.
- `idea.talk_id` is NULL for a typed idea and for every idea of version 1 (they keep their `transcript`). An idea saved in a talk has `transcript` '' and its talk: the talk is stored once.
- **A start of the engine** ends every part that still runs: `ended_ms` = the `at_ms` of its last line (else its `started_ms`), `end_reason` `engine_stopped`.

### 2.2 What changes for the ideas of part 10

- `Idea` gets `talk_id` (field 9): the talk it was said in, or empty.
- `read_idea` of an idea with a talk fills `transcript` from the talk's lines, one `Owner: …` or `Agent: …` line for each, in `seq` order. So the Mac page of part 10 and the phones of version 1 show the whole talk with no change. `list_ideas` keeps `transcript` empty, as before.
- `save_idea` from the app is unchanged: it never sets `talk_id`.

## 3. The talk (E1101)

### 3.1 The stream `talk:<talk_id>`

A talk is a subscription, as the `device` stream is (CONTRACTS-4.md section 2): the phone subscribes to `talk:<talk_id>` with no position. A new `talk_id` (a UUID in lower case) starts a new talk; the `talk_id` of a past talk resumes it (3.7). The subscription is one part of the talk: it starts the part, the events come on its handle, `unsubscribe` is Stop, and the end of the connection ends the part. A `talk:` stream has no position, and the phone never puts it in `hello.resume`: a resume is always the owner's tap.

The messages (proto block "part 11"):

```proto
// ClientMessage, arm 13. The mic: PCM 16 kHz, 16 bit little endian, mono.
message TalkAudio {
  uint32 handle = 1;
  bytes pcm = 2;
}

// ResumeReset.state, arm 9. The talk runs.
message TalkReset {
  string talk_id = 1;
  string conversation_id = 2;
  // 1 for a new talk, then 2, 3… for each resume.
  uint32 part = 3;
}

// HostMessage, arm 23.
message TalkEvent {
  uint32 handle = 1;
  oneof event {
    // The agent's speech, PCM 16 kHz, 16 bit little endian, mono.
    bytes audio = 2;
    // A new line, or a line that ElevenLabs corrected (the same seq).
    TalkLine line = 3;
    // The owner spoke over the agent: stop playing at once.
    TalkInterruption interruption = 4;
    // The agent saved an idea (no transcript).
    Idea idea_saved = 5;
    // The last event of the talk.
    TalkEnded ended = 6;
  }
}
message TalkInterruption {}
message TalkLine {
  uint32 seq = 1;
  // "owner" or "agent".
  string who = 2;
  string text = 3;
  int64 at_ms = 4;
  uint32 part = 5;
}
enum TalkEndReason {
  TALK_END_REASON_UNSPECIFIED = 0;  // the talk runs
  TALK_END_REASON_STOPPED = 1;      // Stop on the phone (unsubscribe)
  TALK_END_REASON_AGENT = 2;        // the agent ended it (end_call, its silence or time limit)
  TALK_END_REASON_PHONE_LOST = 3;   // the connection ended, or no audio for TALK_NO_AUDIO_END
  TALK_END_REASON_ELEVENLABS_LOST = 4;
  TALK_END_REASON_REPLACED = 5;     // another talk started or resumed on this host
  TALK_END_REASON_ENGINE_STOPPED = 6;
  TALK_END_REASON_FAILED = 7;
}
message TalkEnded {
  TalkEndReason reason = 1;
  // One line for the owner when reason is FAILED or ELEVENLABS_LOST.
  string message = 2;
}
```

### 3.2 The start

On a `talk:` subscribe, in this order:

1. The checks: an app device, protocol 2, a `talk_id` that is a UUID in lower case.
2. **One talk at a time on the host.** A part that runs (from any device, also of this talk) ends with `REPLACED`. One talk billed at a time, and a phone that lost its connection cannot leave a talk running.
3. A new `talk_id`: the row `talk` and its part 1. A known one: its next part (3.7). Each with `started_ms` now and the caller's `device_id`.
4. The signed address, as `start_voice` gets it (CONTRACTS-10.md section 4; ElevenLabs documents only this way in for a private agent), then the socket, with `tokio-tungstenite` over the TLS of `bastion_net::mcp_http` (rustls and the roots of the system). No new dependency.
5. The first message: `{"type":"conversation_initiation_client_data","conversation_config_override":{"tts":{"voice_id":<voice_id>}}}` with the stored voice (section 5).
6. ElevenLabs answers `conversation_initiation_metadata`. Both audio formats must be `pcm_16000`, else the talk ends `FAILED` "The voice agent must use pcm_16000. Run deploy/voice-agent/apply.sh.". Its `conversation_id` is stored.
7. The host sends `resume_reset` with `TalkReset`. From then on the part runs.

Steps 4 to 6 fit in `VOICE_START_TIMEOUT`. A failure before step 7 ends the stream with `stream_error` (`ended` true): `NOT_FOUND` "Voice is off on this host. Run: bastion voice key", or `TOOL_FAILED` "ElevenLabs could not be reached." or "ElevenLabs refused the voice key (HTTP <status>).", and the part gets `failed`.

**A talk that ElevenLabs refuses says why** (the owner, 23 Nov: "The AI agent you are trying to reach is not available" told him nothing; on 22 Nov it was the credits that ran out). When ElevenLabs closes the socket with a code other than 1000 before step 7, the `TOOL_FAILED` text is:

| Close | Credits (`GET /v1/user/subscription`, `character_limit` minus `character_count`) | Text |
|---|---|---|
| 3000 | below `VOICE_CREDITS_LOW` | `ElevenLabs credits ran out: <left> of <limit> left this month. Add credits in ElevenLabs.` |
| 3000 | `VOICE_CREDITS_LOW` or more | `ElevenLabs refused the talk: <reason> Credits are not the cause (<left> of <limit> left).` |
| 3000 | not given (a key with no "User, Read": a 401) | `ElevenLabs refused the talk. Its credits most likely ran out: check them in ElevenLabs.` |
| any other | not asked | `ElevenLabs refused the talk: <reason>` (or `(code <code>).` with no reason) |

Numbers with a comma every three digits. The look at the credits comes after the wait of the start, within its own `VOICE_START_TIMEOUT`. A close 3000 while the part runs ends it `ELEVENLABS_LOST` with the same text; any other close while it runs keeps "The connection to the voice agent was lost."

### 3.3 While it runs

| From | Message | What the host does |
|---|---|---|
| phone | `talk_audio` | Sends `{"user_audio_chunk":"<base64>"}`. A `pcm` that is empty, over `TALK_AUDIO_MAX_BYTES` or of odd length is dropped with one `warn` per talk. An unknown handle is dropped |
| ElevenLabs | `audio` | Decodes it, drops it when its `event_id` is not above the last interruption, else sends `TalkEvent.audio` (3.4) |
| ElevenLabs | `interruption` | Keeps its `event_id`, sends `TalkEvent.interruption` |
| ElevenLabs | `user_transcript`, `agent_response` | A new line (`owner`, `agent`), trimmed, cut to `TALK_LINE_MAX_BYTES`, empty ones skipped: stored first, then sent as `TalkEvent.line` |
| ElevenLabs | `agent_response_correction` | The last `agent` line whose text is the original, trimmed, gets the corrected text: stored, then sent with its `seq` |
| ElevenLabs | `ping` | `pong` with its `event_id`, at once |
| ElevenLabs | `client_tool_call` | Section 4, then `client_tool_result` with its `tool_call_id` |
| ElevenLabs | any other type | Ignored |

Nothing of a talk goes to the engine log: no audio, no line, no tool argument, no signed address, no key. The log says that a talk started and ended, its `talk_id`, its reason, and the causes of errors.

### 3.4 The audio to the phone

The agent's audio waits for the phone in a queue of `TALK_AUDIO_QUEUE` pieces. When it is full, the new piece is dropped (one `warn` per talk): late speech is worse than a gap, and the reader of ElevenLabs never waits, so its `ping`s are always answered. Lines, interruptions, saved ideas and the end are never dropped.

### 3.5 The end

| Cause | `end_reason` |
|---|---|
| `unsubscribe` | `stopped` |
| ElevenLabs closes the socket with a normal close (1000), also after `end_call` | `agent` |
| The connection of the phone ends, or no `talk_audio` for `TALK_NO_AUDIO_END` | `phone_lost` |
| The socket of ElevenLabs ends any other way, or a frame that is not JSON | `elevenlabs_lost` ("The connection to the voice agent was lost.") |
| Another talk starts or resumes on this host | `replaced` |
| The engine stops | `engine_stopped` |

On every end, in this order: the socket of ElevenLabs closes (a normal close), the part gets `ended_ms` and `end_reason`, and the phone gets `TalkEvent.ended` when its connection is still there, except after its own `unsubscribe` (Stop is final on the phone; decided after the check of E1101, 22 Nov). Nothing more comes on that handle.

### 3.6 The title and summary of a talk

ElevenLabs writes a title and a summary of each conversation after it ends (`GET /v1/convai/conversations/<conversation_id>`, `analysis.call_summary_title` and `analysis.transcript_summary`, when `status` is `done`; checked on 22 Nov: the owner's talk of that day got "Voice agent architecture"). After each end of a part with a `conversation_id`, the host asks at each wait of `TALK_SUMMARY_WAITS`, from the end, until it has them. The summary goes in the part's `summary`; the title goes in `talk.title` when that is still empty, so a talk keeps the title of its first part. Each is trimmed and cut at `IDEA_TITLE_MAX_BYTES` and `IDEA_TEXT_MAX_BYTES`. A failure is one `warn` and the next wait; after the last wait they stay empty, and the apps show the first line in place of the title. A start of the engine asks again, once, for every part of the last 24 hours with an empty summary.

### 3.7 Resume

The owner asked to resume a past talk (22 Nov). A resume is a new part of the same talk, with a new ElevenLabs conversation that knows what was said. ElevenLabs has no way to reopen a conversation and no memory feature (its docs, 22 Nov), so the host gives the earlier talk to the new one:

1. A `talk:` subscribe with the `talk_id` of a stored talk adds part n+1 (3.2 step 3), then steps 4 to 7 as for a new talk, with one change:
2. The agent opens with its usual first line. (Checked on 22 Nov: ElevenLabs closes the conversation with 1008 "Override for field 'first_message' is not allowed by config." although the agent allows it; the voice override works.)
3. Right after `conversation_initiation_metadata`, the host sends one `{"type":"contextual_update","text":…}`: `This talk resumes an earlier one. What was said:` then the earlier lines (`Owner: …`, `Agent: …`), the newest whole lines that fit in `TALK_RESUME_CONTEXT_BYTES`, then `Ideas already saved in this talk:` and their titles (or `none`). ElevenLabs gives it to the model as context and does not answer it. Checked on 22 Nov with 64,470 bytes: accepted, and the agent's next answer carried on from the earlier lines.
4. The new lines take the next `seq` numbers and the new part's number. A tool call of the new part saves its ideas in the same talk.

`contextual_update` rather than a variable in the prompt: ElevenLabs refuses a conversation whose prompt names a variable that the client does not send, and the phones of version 1 send none. The prompt gets one paragraph for it (section 6).

## 4. The tools, run on the host (E1101)

The three tools of `agent.json` keep their names, arguments and answers, so the agent and its prompt do not change. They run in the engine, in its database; the answer goes back as `client_tool_result` (`is_error` true for an error). An argument that is missing, or not a string, is an error with the reason.

- **`save_idea { title, body, summary }`**: the checks of `save_idea` (CONTRACTS-10.md 2.2) on the three texts; a new `idea_id`; `source` `voice`; `transcript` ''; `talk_id` this talk; `created_ms` now; `device_id` the talk's device. Answer `Saved.`; the phone gets `TalkEvent.idea_saved`. A check that fails: the error, for example "An idea needs a title.". A store that fails: "The idea was not saved." and the cause in the log.
- **`find_ideas { query }`**: as CONTRACTS-10.md 5.6, now in SQL over every idea of the host: the query trimmed; empty gives the newest 10; else the ideas whose title, body or summary holds it, ignoring case (`lower()`, so ASCII letters only), newest first, at most 10. One line each, `<date>: <title>. <summary, else body, its first 200 characters>`. `<date>` in the host's own time zone (SQLite `localtime`): `Today at 14:05`, `Yesterday at 09:30`, else `Monday 17 November 2026`. None: `No idea matches.`
- **`workspaces_status {}`**: the lines that version 1 gave for one host (`VoiceTools.status` and `doing`), from the engine's own workspaces and the host dot of each chat (CONTRACTS-7.md 7.1). Every workspace that is not `ARCHIVED` or `RESTORING`, one line each: `<name>, project <project>: <what>.`, where `<what>` is `moving` or `moved`, `being set up (<step>)`, `its setup failed` (`: <message>` when there is one), `no chat yet`, or the counts in this order: `1 chat waiting for the owner, 2 chats working, 1 chat failed, 3 chats done`. No workspace: `No workspaces.`. It now speaks only of this host, which is the one that the phone talks to.

## 5. The commands (E1101)

| Command | Result | Rules |
|---|---|---|
| `list_talks` (106) | `talks` (71) | Newest first by the start of its last part (a resumed talk comes to the top), then `talk_id`. Each with `lines` and `ideas` empty and `parts` holding its last part only, `first_line` (the first `owner` line, cut to `TALK_FIRST_LINE_MAX_BYTES`), `idea_count` and `length_ms`. Within `TALK_LIST_MAX` and `TALK_LIST_BYTES`, as `list_ideas` |
| `read_talk` (107) | `talk` (72) | The whole talk: its parts in order, its lines in `seq` order, and its ideas oldest first, each with `transcript` empty. Unknown: `NOT_FOUND` |
| `read_voice_settings` (108) | `voice_settings` (73) | The stored settings with `stored` true, else the defaults of section 1 with `stored` false |
| `set_voice_settings` (109) | `voice_settings` (73) | Replaces all three. `music` is `keep`, `little`, `more` or `most`; `voice_id` non-empty printable ASCII with no space; `voice_name` trimmed, 1 to `VOICE_NAME_MAX_BYTES`. Else `INVALID_ARGUMENT`. The last write wins. A talk that runs keeps its voice; the next talk takes the new one |
| `list_voices` (110) | `voices` (74) | `GET https://api.elevenlabs.io/v2/voices?page_size=100` with the key, within `VOICE_START_TIMEOUT`: each voice's `voice_id`, `name`, `description` (else its labels joined with ", ") and `preview_url`, in ElevenLabs' order. No key: `NOT_FOUND` as `start_voice`. A refusal: `TOOL_FAILED` "ElevenLabs refused to list the voices (HTTP <status>)." |

```proto
message ListTalks {}
message ReadTalk { string talk_id = 1; }
message Talk {
  string talk_id = 1;
  string device_id = 2;
  int64 started_ms = 3;
  // ElevenLabs' title of the first part; empty until then.
  string title = 4;
  string first_line = 5;
  uint32 idea_count = 6;
  // The time talked: the sum of the lengths of the parts (a part that runs
  // counts until now).
  int64 length_ms = 7;
  // read_talk: every part. list_talks: the last part only.
  repeated TalkPart parts = 8;
  // read_talk only.
  repeated TalkLine lines = 9;
  repeated Idea ideas = 10;
}
message TalkPart {
  uint32 part = 1;
  string conversation_id = 2;
  string device_id = 3;
  int64 started_ms = 4;
  // 0 while it runs.
  int64 ended_ms = 5;
  TalkEndReason end_reason = 6;
  // From ElevenLabs after the end; empty until then.
  string summary = 7;
}
message TalkList { repeated Talk talks = 1; }
message ReadVoiceSettings {}
message SetVoiceSettings {
  string music = 1;
  string voice_id = 2;
  string voice_name = 3;
}
message VoiceSettings {
  string music = 1;
  string voice_id = 2;
  string voice_name = 3;
  // False: nothing stored yet, these are the defaults.
  bool stored = 4;
}
message ListVoices {}
message Voice {
  string voice_id = 1;
  string name = 2;
  string description = 3;
  string preview_url = 4;
}
message VoiceList { repeated Voice voices = 1; }
```

**Checked on 22 Nov.** The key (the same on this Mac and on charlot) has Voices, Read since the owner turned it on: `GET /v2/voices` gives 22 voices, Emma among them, in one page. Each `preview_url` is a public MP3 on `storage.googleapis.com` that plays with no key.

## 6. The ElevenLabs agent (lead)

`deploy/voice-agent/agent.json`, applied with `apply.sh --agent <id>` before the engine of part 11 is deployed (an override that the agent does not allow is refused by ElevenLabs):

- `platform_settings.overrides.conversation_config_override.tts.voice_id`: true.
- One paragraph more in the prompt, after "When he is quiet": `# A resumed talk` / `When you get context that says this talk resumes an earlier one, carry on from where it stopped: your next answer picks up the last open point. Do not recap it unless he asks, and never save again an idea that the context lists as saved.`
- The model stays `eleven_v4_turbo` (the owner, 22 Nov). It has no speed control ("Speed control is not available for Eleven v3, Eleven v4, or Eleven v4 Turbo models"), so there is no speed setting, and the `speed` 1.2 of `agent.json` is removed: it does nothing.
- The three tools stay `"type": "client"`: the client is now the host. Their descriptions say "on his Mac" already.

The agent works with phones of version 1 and 2 alike: version 1 sends no override and no context.

## 7. The iPhone app (A1101)

1. **The talk** subscribes to `talk:<new talk_id>` (Talk) or `talk:<its talk_id>` (Resume, rule 7) on the connection of the ideas host (`IdeasStore.host`). On `TalkReset` the sound starts (`VoiceAudio`, as version 1: 16 kHz in and out, the same audio session, the same music step): each 100 ms of the mic is one `talk_audio` on that handle; each `audio` is played as it comes; `interruption` empties the playback at once; each `line` adds or replaces (by `seq`) a line of the transcript under the button; `idea_saved` puts the idea at the top of the list; `ended` ends the talk with its line (below). Stop unsubscribes. `VoiceSocket`, `VoiceProtocol.swift` and `VoiceTools.swift` are removed: the phone no longer speaks to ElevenLabs. The lead removes the tests of `A1001VoiceTests.swift` that test them, in the commit of the cards; their checks move to `e1101_` tests.
2. **The lines under the button** when a talk ends, each followed by a Resume button that resumes that talk, until another talk starts: `AGENT` "The voice agent ended the talk."; `PHONE_LOST`, or the connection of the phone leaves `ready` during the talk, "Lost charlot. Everything said until then is saved."; `ELEVENLABS_LOST` and `FAILED` their `message`; `REPLACED` "Another talk started."; `ENGINE_STOPPED` "charlot restarted. Everything said until then is saved."; a call "A call ended the talk. Everything said until then is saved." (`<host>` in place of "charlot": the name of the ideas host.)
3. **When charlot cannot be reached** (the connection of the ideas host is not `ready`): the Talk button is dimmed and does nothing, and one line under it says "Talk needs charlot. <the reason line that the Workspaces tab shows for that host>". The rest of the tab works from what it holds: a typed idea is kept on the phone and sent later (CONTRACTS-10.md 5.2); the lists of ideas and talks show the last ones read, with "Not up to date" in the head. The Voice sheet shows the last settings read, dimmed, with "Changes need charlot." The button comes back by itself when the connection is `ready`.
4. **The phone locked.** A talk keeps the app and its connection alive: while a talk runs, a trip to the background (CONTRACTS-7.md section 10) does not stop the connections; the wait of `PHONE_BACKGROUND_KEEP` starts when the talk ends. All that holds during `PHONE_BACKGROUND_KEEP` holds during the talk (the presence, local notifications). An audio interruption (a call) ends the talk, as in version 1.
5. **The settings come from the host.** On each `ready` of the ideas host the phone sends `read_voice_settings` and keeps the answer in memory; each change sends `set_voice_settings` with all three. The music step applies to the phone's sound at once, also during a talk (version 1); the voice applies at the next talk. **Once:** when the answer has `stored` false and the phone still has the music step of version 1 in `UserDefaults`, it sends that step with the defaults for the rest, then removes the key. Nothing else of the voice is kept on the phone.
6. **The Voice sheet**, opened from the row under the Talk button that shows the music today ("Your music: lower it more"; it becomes "Voice: Emma · music lower it more"): two groups. *Your music while talking*: the four steps of version 1. *Voice*: the voices of `list_voices`, the chosen one with a check mark; a tap chooses it and plays its `preview_url` (a public address, no key; when it does not play, nothing is shown).
7. **Past talks.** Under the Talk panel, a switch of two: Ideas, Talks. A row of Talks: the title (else the first line), then "12 min · 3 ideas" (`length_ms`) and the relative date; a talk that runs says "Now". A tap opens the talk (`read_talk`): its title, date and length, then each part: a divider "Resumed <relative date>" before parts 2 and up, the part's summary, its lines as in the live view, and each idea of the talk as a small card at its place in time (by `created_ms` among the `at_ms` of the lines); a tap on a card opens the idea. **Resume**, at the bottom of the talk screen, goes back to the Ideas tab and resumes that talk there, as Talk does (the Talk panel shows the talk's title while it runs); the lines that come are added to the same talk. The screen of an idea with a `talk_id` gets the line "From the talk of <date>", which opens the talk. The lists refresh each time the tab comes forward and after each talk.
8. Tests with the prefix `a1101_`: the events of a talk from a recorded run (reset, audio, a line and its correction, an interruption that empties the playback, an idea saved, each end and its line and its Resume), a resume that subscribes with the talk's own ID and shows its parts, the stop on unsubscribe, the connection kept in the background while a talk runs and stopped `PHONE_BACKGROUND_KEEP` after it ends, the dimmed Talk when not `ready`, the settings read on `ready` and sent on change, the one-time move of the old music step, the merge of ideas and lines by time.

## 8. The Mac app (A1102)

1. **Talks**, a Dashboard page after Ideas, in the look of the Ideas page (`DashboardTwoPanes`): the list (`list_talks`), newest first: the title or first line, the date, the length, the number of ideas. The selected talk on the right (`read_talk`): title, then each part (its divider, summary and lines, as on the phone), and its ideas, each of which opens on the Ideas page. No Resume on the Mac: talks are on the phone. A Refresh button, and a refresh each time the page comes forward.
2. **Ideas:** an idea with a `talk_id` shows "From the talk of <date>", which opens it on the Talks page. Its transcript is already the whole talk (2.2).
3. Tests with the prefix `a1102_`: the rows (title, else the first line; length; count), the parts and their dividers, the merge of lines and ideas, and the link between the two pages.

## 9. The engine's tests (E1101)

Prefix `e1101_`. ElevenLabs is a WebSocket server of the test on the loopback (the `loopback` way of `start_voice_at`), which plays recorded frames and records what it gets: the start (the override with the stored settings, `pcm_16000` checked), audio both ways, the drop of audio older than an interruption, a full queue that drops audio but no line, the three tools against the store (a saved idea has its `talk_id`; `find_ideas` dates, with `TZ` set by the test), a correction, every end of 3.5 and its part, one talk at a time, a resume (part 2 with the next `seq`, no override of the first line, the `contextual_update` with the newest lines that fit and the saved titles), `TALK_NO_AUDIO_END`, the start of the engine that ends open talks, `read_idea` that fills the transcript from the talk, the settings and their checks, `list_voices` from a recorded answer, the title and summary of 3.6, and that the log of a talk holds no line of it.

## 10. Not in part 11

Chief, orders and PRs by voice (TODO 70.3); the choice between `/opt/bastion` and `~/.bastion`; a part that goes on after the phone's connection ends (it ends at once, and Resume continues the talk; Tailscale keeps the connection through a change from Wi-Fi to 4G, so this is rare); talks on the Mac's own mic; live updates of the lists between devices; deleting a talk; a search of talks by voice ("what did I say on Monday?" reads ideas only, as version 1).
