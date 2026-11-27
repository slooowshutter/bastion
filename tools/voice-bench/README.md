# Voice bench

One page to try the voice agent with different ears (speech to text), brains and voices (text to speech), and compare how long each step takes. Research for `docs/TODO.md` 74.8. It is not part of the app.

```
node tools/voice-bench/server.mjs
```

Then open http://127.0.0.1:7788 in Chrome. Add `?mute` to the address to run without sound; the timings stay the same.

## What it needs

| Part | From | If it is missing |
|---|---|---|
| Claude Code brains | `claude` on this Mac, signed in to the plan | Those brains fail with the error of `claude` |
| Azure ears, Azure voices, Azure brains | `az login` to the company subscription; the key of `blendai-east-us-2` is read with `az` at start | Greyed out |
| OpenRouter brains and Gemini voices | `OPENROUTER_API_KEY` | Greyed out |
| ElevenLabs voice | `~/.elevenlabs-key` with text-to-speech access | Greyed out, with the reason |

Keys stay in the server process. The page gets only a 10-minute Azure Speech token.

## How a turn works

1. Ears give the final text after a pause (Azure: the "Pause that counts" slider).
2. In "When I'm done", the brain gets the words with the length of the pause. It replies `…` to keep listening, or answers.
3. Each sentence goes to the voice as soon as it is written. The sound streams as raw PCM and plays as it comes.
4. If you speak while it answers, the voice stops. While it speaks, only a clear voice that lasts 0.3 s cuts in, and words that began during its voice without a cut-in are taken as its own echo and ignored. The brain is told what you heard. If you speak before it decided, it still decides in silence, so "Too early" counts its mistakes.

## What the columns mean

- **First sound**: the end of your words to the first sound of the answer. What you feel.
- **Ears**: the end of your words until the text is final. It includes the pause it waits for.
- **Brain**: from sending the words to its first sentence.
- **Voice**: from that sentence to its first sound.
- **Waits**, **Too early**, **Cut in**, **Wrong**: how the turn-taking went. Mark a turn "✗ moment" when it answered too early or kept listening when you were done.

## Test clip

"Test clip" plays the same recording into each setup, so the comparison is fair. Record one in the page, or load a file. Chrome's own ears take only the microphone.
