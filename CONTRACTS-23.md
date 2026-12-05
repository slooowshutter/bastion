# Bastion: contract of part 23, Bastion's own voice agent

**What it builds.** What the owner asked on 27, 28 and 30 Nov 2026 (`docs/TODO.md` 74.8, `notes/2026-11-30-owner-notes-voice-providers.md`): the voice agent of Talk without ElevenLabs's agent, and provider agnostic. The host runs the talk. Three slots each take any provider with a key: the **ears** (speech to text), the **brain**, the **voice** (text to speech). The nine tools of `deploy/voice-agent/agent.json` run on the host as before, whatever the brain. The owner sets the keys in Settings → Vault → Voice providers and the slots in Settings → Voice. The iPhone app does not change.

**Measured on 30 Nov 2026** against charlot, over the tailnet as the phone does it (`e1101_live_host`): a talk, its resume and a saved idea, with Azure ears, Claude Haiku and an Azure voice. On this Mac (`e2305`): an OpenRouter brain with a Google voice, and an Azure deployment as the brain saving an idea.

**Measured on 4 Dec 2026** against warm local CLI brains on Talk's real 8,863-character prompt, 10 tools and 9-turn script (`.context/gpt6/agent_brains_bench.py`, 2 warm sessions each): OpenCode (`openrouter/anthropic/claude-haiku-5.5`, `opencode acp --pure`) scored `18/18` (`1.59 s` median first sentence, `0.70 s` `…`, `1.86 s` tool turn, `1.83 s` handshake), and Codex (`gpt-5.6-luna`, `effort=low`, `codex app-server`) scored `17/18` (`1.69 s` median first sentence, `0.83 s` `…`, `3.06 s` tool turn, `0.67 s` handshake), compared against the 2 Dec Claude Code Haiku 5.5 baseline (`1.03 s` median first sentence, `0.58 s` `…`, `34/36` right). `claude-haiku-5-5` stays the default brain, backed by multi-account rotation and mid-talk failover across configured accounts.

## 1. Settings

### 1.1 The slots

| Slot | Choices | Kept in | Default |
|---|---|---|---|
| Ears | Azure Speech | `state/voice-agent.json` (`ears`) | the first choice |
| Brain | in menu order: Claude Code (`claude-haiku-5-5`, `claude-sonnet-5-5`, `claude-opus-5-5`); Codex (`codex:<model>`, ChatGPT plan); OpenCode (`opencode:<provider/model>`, non-OpenRouter providers before `openrouter/*`); Antigravity (`antigravity:<model>`); OpenRouter (`openrouter:<model>`); Azure (`azure:<deployment>`) | `state/voice-agent.json` (`brain`) | `claude-haiku-5-5` |
| Voice | `azure:<voice>` (MAI-Voice 2.1 Flash and HD, English and French); `openrouter:google/gemini-3.8-flash-lite-tts:<voice>` (30 voices); `elevenlabs:<voice>` | the store, `VoiceSettings.voice_id`, as in part 11 | Iris of Azure, else Kore of OpenRouter |
| Prompt | the owner's own, or the prompt of `agent.json` | `state/voice-agent.json` (`prompt`) | `agent.json` |

- `read_voice_agent` (230) and `set_voice_agent` (231) answer `voice_agent` (150): each slot, its choices (`VoiceChoice`: id, label, provider as `group`, speed as `note`) and `problem`, what is missing for a talk to start. `set_voice_agent` changes the fields that are present, checked against the choices of now. A prompt equal to the default is stored as empty. In the Mac app (`VoicePage.swift`), `VoiceMenu` collapses any provider group with more than 12 choices into a submenu while keeping its order.
- `list_voices` lists the voices of every provider with a key, each with its provider (`group`) and speed (`note`). `preview_voice` (235) answers `voice_preview` (152): a few seconds of the voice, 16 kHz PCM, that the app plays.
- **No language setting.** The ears listen for English and French and find which one he speaks, phrase by phrase; the brain answers in it.
- Bastion's own agent talks when a provider gives it ears; else the agent of ElevenLabs of part 11 still runs.
- A change applies to the next part. A part that runs keeps its setup. Protocol 2, app only.

### 1.2 The providers

`list_voice_providers` (232), `set_voice_provider` (233) and `remove_voice_provider` (234) answer `voice_providers` (151). The keys are in `state/voice-providers.json`, mode 0600. An answer gives a key masked as the Vault masks one (part 18). Setting and removing a key is the approver's, as for the Vault.

| Provider | The owner gives | The host checks, and finds |
|---|---|---|
| Microsoft Azure | the endpoint of an AI services or Speech resource, and a key | its token service at the endpoint takes the key; the token's `region`; the chat models deployed on the resource (`openai.azure.com/openai/deployments`) |
| OpenRouter | a key | `GET /api/v1/key` takes it |
| ElevenLabs | nothing here: its row of the Vault | whether the key may speak (an empty text gives 400, not 401) |
| Claude Code | nothing | whether `claude` is installed, and account count when more than 1 |
| Codex | nothing | whether `codex` is installed, and account count when more than 1 |
| OpenCode | nothing | whether `opencode` is installed (`opencode acp --pure` model list) |
| Antigravity | nothing | whether `agy` is installed (`agy acp` model list) |

A key that the provider refuses is `INVALID_ARGUMENT` with the reason, and nothing is stored. `set_voice_provider` refuses keys for built-in CLI providers (`claude`, `codex`, `opencode`, `antigravity`). The owner's Vault key named "Azure Speech" of the first version (`<region>:<key>`) is read while no Azure provider is set.

## 2. A part of a talk

`talk.rs` runs a part as in part 11. With Bastion's agent, `voice_local.rs` gives it the messages of ElevenLabs' socket (`Received`, `FromAgent`) and takes `ToAgent`. The lines, the tools, the yes of a to-do, the cut-ins, the resume and the end are those of part 11. The conversation ID starts with `bastion-`.

At the start: the ears open, the brain starts, and the agent says its first line. Warm CLI brains share the host's local `ToolServer` (`voice_tools.rs`) in an isolated folder of mode 0700 under `state/tmp` (`VOICE_BRAIN_START_WAIT`):
- **Claude Code** runs headless (`-p`, stream-json in and out, partial messages), effort low, no built-in tool, no setting, hook or session of the owner's; the prompt and MCP config are files of mode 0600 in that folder, never on the command line.
- **Codex** (`codex app-server`) runs an ephemeral thread with `baseInstructions`, `approvalPolicy: "on-request"` accepting only `bastion_voice` MCP elicitations, built-in tools and owner MCP servers disabled, `CODEX_HOME` for non-default accounts, and bearer token via `BASTION_VOICE_MCP_TOKEN`.
- **ACP** (`opencode acp --pure --cwd <folder>` with `OPENCODE_CONFIG_CONTENT` denying built-in tools and owner MCP servers and lowest `thought_level`; `agy acp` prepending instructions on first turn) runs with `bastion_voice` HTTP MCP and rejects non-`bastion_voice` permission requests.

**Multi-account rotation and mid-talk failover.** For Claude Code and Codex, Bastion picks the first non-limited account from configured accounts (`host_account_choices`, skipping missing config folders, falling back to `"a"`). Usage/5-hour limit hits are persisted into SQLite `limit_sample` (`record_voice_limit`). When a warm brain hits a limit mid-talk (`BrainEvent::Limited`), `voice_local::Core` advances to the next configured account, restarts the warm brain seeded with recent talk history (`TALK_RESUME_CONTEXT_BYTES`), and replays the interrupted turn; if all accounts are limited, the talk ends cleanly with a clear error.

## 3. The turn

1. **The ears** (`azure_speech.rs`): Azure Speech's WebSocket, as Microsoft's Speech SDK speaks it (`speech.config`, `speech.context` with the continuous language detection of `en-US` and `fr-FR`, then audio messages of a 2-byte header length, the headers and the PCM). A phrase ends after `VOICE_SILENCE_MS` of silence.
2. **The brain** gets the phrase with its pause: `So I've been thinking about, um, [pause 0.7 s]`. It answers `…` alone while the owner has not finished: that answer is never said. The rules are after the prompt (`voice_stack.rs`, `RULES`).
3. Words that come while the brain decides interrupt it. The new message holds all the words since its last answer.
4. **The voice** (`voice_out.rs`): each sentence goes to the voice's provider as soon as it is written: Azure and ElevenLabs give 16 kHz PCM, OpenRouter's Google voices 24 kHz, made 16 kHz. It plays in order, at most `VOICE_AHEAD` ahead of the phone.
5. **A brain behind an API** (`voice_chat.rs`, OpenRouter and Azure): OpenAI's chat completions, streamed, with the tools as functions; a tool call runs in the part as Claude Code's do, and its answer goes back to the model. At most 8 rounds of tool calls, 16 calls in one answer, 64 KiB of words or of arguments.
6. **Cut-in**: a phrase or two words of a hypothesis while the voice plays stop it. The brain is told what the owner heard. Words that are mostly the agent's own last line are its echo, and are dropped.
7. After a `…`, `VOICE_ASK_AGAIN` more of silence asks the brain once more.
8. **`web_search` rotation** (`talk_tools.rs`): `web_search` tries configured Claude Code accounts in `host_account_choices` order and persists usage-limit failures (`!status.success()`) into `limit_sample` before failing over to the next account.

## 4. The tools

`voice_tools.rs`: an MCP server over HTTP on `127.0.0.1`, one for each part, behind a bearer token of its own. It serves the nine tools of `agent.json` and `end_call`. A call becomes a `ToolCall` of part 11 and is answered by the part. `end_call` ends the part once the voice has said the last words.

## 5. Logs

Nothing of a talk is logged. The network libraries never log below `info`, whatever the level of the engine, because their `trace` writes request headers (`bastiond.rs`, `QUIET_LIBRARIES`).

## 6. Title and summary

After a part of Bastion's agent, Claude Code (Haiku) writes its title and summary from its lines, with a JSON schema, the talk on stdin, rotating across configured Claude Code accounts (`host_account_choices`) and recording limit hits (`record_voice_limit`) on usage-limit failure. A part with no word of the owner has none.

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
| `VOICE_PROMPT_MAX_BYTES` | 65,536 |
| `VOICE_BRAIN_START_WAIT` | 15 s |

## 8. Tests

- Unit: `e2301` (Azure's messages), `e2302` (the MCP server), `e2303` (sentences, `…`, tags, echo), `e2304` (tools, prompt, settings), `e2307` (24 to 16 kHz), `e2308` (providers, choices, voice ids), `e2309` (multi-account ordering & limit recording, mid-talk failover, `local_summary` and `web_search` account rotation, Codex & ACP warm brain drivers, provider listing/caching); MacApp: `a23_voiceMenuCollapsesLargeGroupsAndPreservesOrder`.
- Live, by hand: `e2301_azure_says_a_sentence_and_hears_it_back` and `e2301_azure_hears_french_with_no_language_chosen` (`BASTION_TEST_AZURE_KEY`, `BASTION_TEST_AZURE_REGION`); `e2305`, a whole talk on this Mac (`BASTION_TEST_AZURE_KEY`, `BASTION_TEST_TALK_WAV`, and `BASTION_TEST_AZURE_ENDPOINT`, `BASTION_TEST_OPENROUTER_KEY`, `BASTION_TEST_BRAIN`, `BASTION_TEST_VOICE` for other providers); `e2306`, the slots, providers and previews on a real host; `e1101_live_host` against a host.

## Left out

- Limits.swift does not mirror the new limits: the app uses none of them.
- The iPhone app has no settings of part 23: the Mac app sets them on the host.
- OpenAI, Deepgram and Cartesia: each comes once a key can be tried.
- Ears other than Azure.
