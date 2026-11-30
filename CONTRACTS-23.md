# Bastion: contract of part 23, Bastion's own voice agent

**What it builds.** What the owner asked on 27 and 28 Nov 2026 (`docs/TODO.md` 74.8): the voice agent of Talk without ElevenLabs. The host runs it: **Azure Speech** hears the owner and speaks, **Claude Code** on the owner's plan thinks, and the nine tools of `deploy/voice-agent/agent.json` run on the host as before. The owner changes the brain, the voice, the language and the prompt in the Mac app, Settings → Voice. The iPhone app does not change: it talks to the host as in part 11.

**Measured on 30 Nov 2026** against charlot, over the tailnet as the phone does it (`e1101_live_host`): a talk, its resume, and a saved idea. The talk waited at both thinking pauses of the test clip and answered when the owner was done.

## 1. Settings

### 1.1 Where they are

| Setting | Kept in | Command |
|---|---|---|
| Which agent talks: `bastion` or `elevenlabs` | `state/voice-agent.json` (`stack`) | `read_voice_agent` (230), `set_voice_agent` (231), both answer `voice_agent` (150) |
| The brain: `claude-haiku-5-5` (default), `claude-sonnet-5-5`, `claude-opus-5-5` | `state/voice-agent.json` (`brain`) | same |
| The language of the ears: `en-US` (default), `fr-FR` | `state/voice-agent.json` (`language`) | same |
| The owner's prompt; empty is the prompt of `agent.json` | `state/voice-agent.json` (`prompt`) | same |
| The voice: an Azure voice name such as `en-US-Iris:MAI-Voice-2.1-Flash` | the store, as in part 11 | `set_voice_settings`, `list_voices` |

- `stack` empty: `bastion` when the Vault has a key named "Azure Speech", else `elevenlabs`.
- `set_voice_agent` changes the fields that are present and keeps the others. A prompt equal to the default is stored as empty. Protocol 2, app only.
- While Bastion's agent talks, `list_voices` lists Azure's MAI-Voice 2.1 Flash and HD voices of the language, the fast ones first, and a voice of ElevenLabs reads as Iris (`VOICE_DEFAULT_AZURE_VOICE`).
- A change applies to the next part. A part that runs keeps its setup.

### 1.2 The key

The owner's key named **"Azure Speech"** in the Vault (part 18): the key, or `<region>:<key>`. With no region, the host finds the region whose token service takes the key and keeps it for the run of the engine.

## 2. A part of a talk

`talk.rs` runs a part as in part 11. With Bastion's agent, `voice_local.rs` gives it the messages of ElevenLabs' socket (`Received`, `FromAgent`) and takes `ToAgent`. The lines, the tools, the yes of a to-do, the cut-ins, the resume and the end are those of part 11. The conversation ID starts with `bastion-`.

At the start: the ears open, the tools are served (section 4), Claude Code starts, and the agent says its first line. Claude Code runs headless (`-p`, stream-json in and out, partial messages), effort low, no built-in tool, no setting, hook or session of the owner's, in an empty folder of mode 0700 under `state/tmp`. The prompt and the MCP config are files of mode 0600 in that folder, never on the command line.

## 3. The turn

1. **The ears** (`azure_speech.rs`): Azure Speech's WebSocket, as Microsoft's Speech SDK speaks it (`speech.config`, `speech.context`, then audio messages of a 2-byte header length, the headers and the PCM). A phrase ends after `VOICE_SILENCE_MS` of silence.
2. **The brain** gets the phrase with its pause: `So I've been thinking about, um, [pause 0.7 s]`. It answers `…` alone while the owner has not finished: that answer is never said. The rules are after the prompt (`voice_stack.rs`, `RULES`).
3. Words that come while the brain decides interrupt it. The new message holds all the words since its last answer.
4. **The voice**: each sentence goes to Azure's text to speech as soon as it is written, as 16 kHz PCM, and is played in order, at most `VOICE_AHEAD` ahead of the phone.
5. **Cut-in**: a phrase or two words of a hypothesis while the voice plays stop it. The brain is told what the owner heard. Words that are mostly the agent's own last line are its echo, and are dropped.
6. After a `…`, `VOICE_ASK_AGAIN` more of silence asks the brain once more.

## 4. The tools

`voice_tools.rs`: an MCP server over HTTP on `127.0.0.1`, one for each part, behind a bearer token of its own. It serves the nine tools of `agent.json` and `end_call`. A call becomes a `ToolCall` of part 11 and is answered by the part. `end_call` ends the part once the voice has said the last words.

## 5. Logs

Nothing of a talk is logged. The network libraries never log below `info`, whatever the level of the engine, because their `trace` writes request headers (`bastiond.rs`, `QUIET_LIBRARIES`).

## 6. Title and summary

After a part of Bastion's agent, Claude Code (Haiku) writes its title and summary from its lines, with a JSON schema, the talk on stdin. A part with no word of the owner has none.

## 7. Limits

In `engine/core/src/limits.rs`.

| Name | Value |
|---|---|
| `VOICE_SILENCE_MS` | 700 |
| `VOICE_ASK_AGAIN` | 6 s |
| `VOICE_AHEAD` | 1 s |
| `VOICE_PIECE_BYTES` | 3,200 (0.1 s) |
| `VOICE_AZURE_WAIT` | 10 s |
| `VOICE_EARS_REOPENS` | 20 |
| `VOICE_DEFAULT_BRAIN` | `claude-haiku-5-5` |
| `VOICE_DEFAULT_AZURE_VOICE` | `en-US-Iris:MAI-Voice-2.1-Flash` |
| `VOICE_DEFAULT_LANGUAGE` | `en-US` |
| `VOICE_PROMPT_MAX_BYTES` | 65,536 |

## 8. Tests

- Unit: `e2301` (Azure's messages), `e2302` (the MCP server), `e2303` (sentences, `…`, tags, echo), `e2304` (tools, prompt, settings).
- Live, by hand: `e2301_azure_says_a_sentence_and_hears_it_back` (`BASTION_TEST_AZURE_KEY`, `BASTION_TEST_AZURE_REGION`), `e2305` (a whole talk on this Mac, `BASTION_TEST_AZURE_KEY`, `BASTION_TEST_TALK_WAV`), `e2306` (the settings on a real host), and `e1101_live_host` against a host.

## Left out

- Limits.swift does not mirror the new limits: the app uses none of them.
- The iPhone app has no settings of part 23: the Mac app sets them on the host.
- Deepgram, Cartesia and other ears and voices (`tools/voice-bench/` compares them).
