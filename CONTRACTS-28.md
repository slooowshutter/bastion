# Bastion: contract of part 28, the mic of every chat

**What it builds.** What the owner asked on 2 Dec 2026: "a button with mic on for every single chat text area so I can just talk", with the transcription model of the voice agent, "with music and lock screen on iPhone like the other voice agent", and "a setting to change the model we use for dictation". The owner taps the mic of a composer and speaks. The host turns his words into text with the speech to text that he chose, and the words go into the composer. He sends them himself.

**Measured on 2 Dec 2026** (`e2805`, 9 s of `say` in three phrases, two in English and one in French, sent at the speed of speech): Azure Speech wrote the words as they were said and the last ones 0.18 s after done, but heard "Merci, c'est parfait" as "Mercy say parfait". Every OpenRouter model below wrote all three right; from done to the words: MAI-Transcribe 2 0.7 s, Scribe v2 0.9 s, GPT-4o mini Transcribe 0.9 s, GPT Transcribe 1.1 s, Voxtral Small Transcribe 3 1.2 s, Whisper Large v3 Turbo 1.5 s. Deepgram Nova-3 gave nothing for French, so it is not offered; Gemini 3.5 Transcribe took 2.5 s for 4 s.

## 1. The setting

A fourth slot of `read_voice_agent` and `set_voice_agent` (CONTRACTS-23.md 1.1): **dictation**, kept in `state/dictation.json` (`dictation`), mode 0600. `VoiceAgent.dictation` is the choice, `VoiceAgent.dictation_choices` the menu, `SetVoiceAgent.dictation` the change, checked against the choices of now. An empty or unknown choice is the first of the menu.

| Choice | `id` | Group | Note | How |
|---|---|---|---|---|
| Azure Speech | `azure` | Microsoft Azure | words as you speak, English and French, about $1 an hour | live (3.1) |
| MAI-Transcribe 2 | `openrouter:microsoft/mai-transcribe-2` | OpenRouter | words when you stop, in about 0.7 s, $0.10 an hour | when done (3.2) |
| GPT Transcribe | `openrouter:openai/gpt-transcribe` | OpenRouter | in about 1.1 s, $0.27 an hour | when done |
| Voxtral Small Transcribe 3 | `openrouter:mistralai/voxtral-small-transcribe-3-0` | OpenRouter | in about 1.2 s, $0.24 an hour | when done |
| Scribe v2 | `openrouter:elevenlabs/scribe-v2` | OpenRouter | in about 0.9 s, $0.22 an hour | when done |
| GPT-4o mini Transcribe | `openrouter:openai/gpt-4o-mini-transcribe` | OpenRouter | in about 0.9 s, $0.11 an hour | when done |
| Whisper Large v3 Turbo | `openrouter:openai/whisper-large-v3-turbo` | OpenRouter | in about 1.5 s, $0.05 an hour | when done |

- Azure Speech is offered when Azure is set in Settings → Vault → Voice providers, the OpenRouter rows when OpenRouter is. Azure comes first, so the default is the voice agent's own ears.
- Every choice finds the language by itself. There is no language setting (as in part 23).
- The Mac app sets it in Settings → Voice ("Dictation", on each server Mac). The iPhone app sets it in its voice settings, on the ideas host.

## 2. The stream

`dictate:<id>`, `<id>` a UUID in lower case of any version, made by the app. Protocol 2, an app device only, as `talk:` (CONTRACTS-11.md 3.1). It uses the messages of a talk:

1. The app subscribes and sends the mic at once: `talk_audio` on the handle, PCM 16 kHz 16 bit mono, 100 ms a piece. The host keeps `TALK_AUDIO_QUEUE` pieces while it opens the provider, so the first words are not lost.
2. The host answers `resume_reset` with `TalkReset { talk_id: <id>, conversation_id: <the choice's id>, part: 1 }` once it listens. A setup that fails is `stream_error` with the line for the owner: "Add Microsoft Azure or OpenRouter in Settings, Vault, Voice providers to dictate."
3. The words come as `talk_event.line`: `TalkLine { seq, who, text, at_ms, part: 1 }`. `seq` counts from 1. `who` is `partial` for words that may still change, and the next line of the same `seq` replaces them; it is `owner` for words that stay.
4. **Done**: an empty `talk_audio`. The host sends the last words, then `talk_event.ended` with `STOPPED`. Its `message` is empty, or says why the host ended by itself ("Dictation stops after 10 minutes.").
5. `ended` with `FAILED` and a line when the provider fails; `PHONE_LOST` after `TALK_NO_AUDIO_END` with no audio.
6. **Cancel**: `unsubscribe`. The host drops everything at once and sends nothing more.

Nothing of a dictation is stored, and nothing of it goes to the log: no audio, no word, no key. The log says that one started and ended, its choice, and the cause of an error.

## 3. On the host

`engine/work/src/dictate.rs`. Each dictation runs in a task of its own; several may run at once. A talk does not stop one.

### 3.1 Live: Azure Speech

The ears of the voice agent (`azure_speech::listen`, `en-US` and `fr-FR`, `VOICE_SILENCE_MS`). A hypothesis is a `partial` line of the phrase; a phrase is its `owner` line, then the next `seq`. Ears that are lost open again, at most `VOICE_EARS_REOPENS` times. Done: the end of the audio goes to Azure (an audio message with no body), and the host waits for Azure's `turn.end`, at most `DICTATION_DONE_WAIT`. A `partial` line that Azure never ended is then sent again as `owner`.

### 3.2 When done: OpenRouter

The host keeps the audio. Done: one `POST https://openrouter.ai/api/v1/audio/transcriptions`, multipart: `model`, `file` (a WAV of the audio), `response_format=json`; within `DICTATION_BATCH_WAIT`. Its `text`, trimmed, is one `owner` line, when not empty. A 401 or 403 is "OpenRouter refused its key.", a 402 "OpenRouter has no credits left.", any other status "OpenRouter answered HTTP <status>."

### 3.3 The end

`DICTATION_MAX_BYTES` of audio ends a dictation as done does, with "Dictation stops after 10 minutes."

## 4. In the apps

### 4.1 The mic

Every chat composer has the mic: the composer of the Mac app (`ComposerID.dictate`, which called the dictation of macOS before) and the composer of a chat on the iPhone (`composer.dictate`, between the attach button and Send). It dictates on the host of the chat on screen. It is off while the composer is off.

### 4.2 While it listens

The row of the composer shows, from the left: **✕** (`composer.dictateCancel`), the level of the mic as bars that move, the time since the tap ("0:12"), and at the right **✓** (`composer.dictateDone`) in the place of Send. The words go at the end of the text, after a space when the text does not end with one: `partial` words as a tail that changes, `owner` words that stay. The owner may type meanwhile; a tail that he changed stays as it is.

- ✓ (or Send): the mic stops at once, the app sends done, and the row says "Transcribing…" until `ended`, at most `dictationEndWait`. Then the normal row comes back with the text, which the owner sends.
- ✕ (or Escape on the Mac): unsubscribe, the mic stops, and the text goes back to what it was at the tap. When the owner typed meanwhile, only the tail goes.
- An error ends the dictation, keeps the words, and says why under the text, in `del`.
- Another chat on screen, or the composer gone: done, and the words go to the chat where the tap was.
- `BastionKit/Voice/Dictation.swift` holds what both apps share: the words in the text (`DictationDraft`) and the run of one dictation (`Dictation`).

### 4.3 The iPhone

- The sound of a talk (CONTRACTS-11.md 7.1): `playAndRecord` with `mixWithOthers` and AirPods, voice processing, and the music step of the voice settings. The music of another app keeps playing, and the dictation goes on with the screen locked.
- A dictation keeps the app and its connections alive as a talk does (CONTRACTS-11.md 7.4).
- One mic: the mic of the composer is off while a talk runs, and Talk is off while a dictation runs.
- A call ends it as ✓ does.

### 4.4 The Mac

- The app asks for the microphone once (`NSMicrophoneUsageDescription`, and the entitlement `com.apple.security.device.audio-input` of the hardened runtime).
- The mic of the Mac, 16 kHz mono, as the phone sends it.

## 5. Limits

`engine/core/src/limits.rs`, and `Limits.swift` for the app's.

| Name | Value |
|---|---|
| `DICTATION_MAX_BYTES` | 19,200,000 (10 minutes) |
| `DICTATION_DONE_WAIT` | 5 s |
| `DICTATION_BATCH_WAIT` | 60 s |
| `Limits.dictationEndWait` | 70 s |

## 6. Tests

- Engine: `e2801` (the stream name, the choices, the setting), `e2802` (Azure's end of turn), `e2803` (the request of OpenRouter and its answer), `e2804` (a whole dictation, with a fake Azure and a fake OpenRouter on the loopback).
- Live, by hand: `e2805_live_dictation` (`BASTION_TEST_AZURE_KEY`, `BASTION_TEST_AZURE_REGION`, `BASTION_TEST_OPENROUTER_KEY`, `BASTION_TEST_DICTATION_WAV`).
- Apps: `a2801` (`DictationDraft`, `Dictation`, `Connection.dictate`), `a2802` (the Mac composer and Settings → Voice), `a2803` (the iPhone composer and its settings).

## Left out

- Words where the cursor is: they go at the end of the text.
- Azure deployments of a transcription model (none on the resource on 2 Dec): they come once one is deployed.
- Other text fields than the composers of a chat (Ideas, the notes of Needs you): the keyboard's dictation stays there.
