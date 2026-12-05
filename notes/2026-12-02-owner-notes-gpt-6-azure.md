# Owner notes, GPT-6 on Azure: prices, limits, speed, and GPT-6.2 for the voice brain, from 28 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered g6-1, so that they do not collide with the notes of other workspaces. The raw measures are in `.context/gpt6/` of the workspace algiers-v1.

## g6-1, 28 Nov 2026: every GPT-6 model of Azure, its price, our limits, its speed per tier

> Hey, can you use the Azure CLI and then tell me about all the GPT-6 models there are on Azure, and then tell me the price, token per minute we have in terms of rate limits, and then tell me how much token per second there is on inference for each of them and each mode in priority (flex/standard/fast/ultra fast). Thank you.

Answer: seven models (gpt-6-astra, gpt-6.2-astra, gpt-6-sol, gpt-6.1-sol, gpt-6.2-sol, gpt-6.1-terra, gpt-6-luna). 15M tokens a minute of Global Standard per model; astra and luna use all of it. Azure has no fast or ultra fast tier: `fast` is served as standard, `ultra_fast` is refused. Priority exists only on gpt-6-sol.

## g6-2, 1 Dec 2026: the speed test again

> can you do a test again?

Answer: same picture. gpt-6.2-sol on flex was the fastest, 143 tokens a second (162 on 28 Nov), first token in about 1.0 s.

## g6-3, 2 Dec 2026: use GPT-6.2, a plan first, pull first

> Okay, so I'm not sure what the number in parentheses are, but I think using GPT-6.2 . speedwise amazing let's use this implement anythgin ut befor eplace a plan and even before tha tpull the code cause you're behind a lot of commits

## g6-4, 2 Dec 2026: the fastest option

> gpt 6.2 the fastest option sorry

Answer to g6-3 and g6-4, after the plan was agreed (standard tier, Talk's brain only, gpt-6-sol on priority timed beside it): measured with Talk's real prompt and its ten tools, gpt-6.2-sol is the slowest brain to the first sentence (2.08 s median), it needs the Responses API (Azure refuses its tools with any effort on chat completions), and it saved ideas when it should have answered (28 of 36 right). Haiku 5.5 through Claude Code, Talk's brain today, is the fastest (1.03 s, 34 of 36). Nothing was changed in the code.

## g6-5, 2 Dec 2026: reserved

> what i s reseved standard?

Answer: Azure's reserved capacity is Provisioned Throughput: GPUs rented by the hour for us alone. For gpt-6.2-sol, at least 15 units at $1 an hour each, about $10,950 a month, or $3,900 a month with a one-month reservation. Too much for one person's voice agent.

## g6-6, 4 Dec 2026: keep Haiku 5.5, add multi-account failover and Codex / OpenCode / Antigravity voice brains

> qhen is it gonna be ready and working?
> we can also just use haiku no? what do you think?
> with claude subscription. i. mean the goal is also that we can change to opencode codex whatever
> let's continue here pls
> let's use haiku pls build it all then ow im going to sleep you have all night to build this

Built and verified:
- Kept `claude-haiku-5-5` as Talk's default brain (`CONTRACTS-23.md`).
- Added Bastion multi-account rotation & mid-talk failover across configured accounts for Claude Code (`voice_local`, `local_summary`, `web_search`) and Codex (`CODEX_HOME`), persisting limit hits into SQLite `limit_sample`.
- Added warm CLI voice brains for Codex (`codex app-server`, ephemeral threads with `approvalPolicy: "on-request"` allowing only `bastion_voice`), OpenCode (`opencode acp --pure`), and Antigravity (`agy acp`), selectable in Settings → Voice (with provider groups > 12 collapsed into submenus in `VoiceMenu`) and listed as built-in CLI providers in Settings → Vault → Voice providers.
- Live Talk benchmark on Talk's 8,863-char prompt, 10 tools and 9 turns (2 warm sessions per CLI, `.context/gpt6/agent_brains_bench_2026-12-04.json`):
  - **Claude Haiku 5.5 (`claude -p`, 2 Dec baseline):** `1.03 s` median first sentence, `0.58 s` `…`, `34/36` right. (Live single-account probe on 4 Dec hit the 5-hour limit resetting 12:40 AM CET.)
  - **OpenCode (`opencode acp --pure`, `openrouter/anthropic/claude-haiku-5.5`):** `18/18` right, `1.59 s` median first sentence (`1585.1 ms`), `0.70 s` `…` (`698.8 ms`), `1.86 s` tool turn (`1863.4 ms`), `1.83 s` handshake (`1826.4 ms`), 0 errors.
  - **Codex (`codex app-server`, `gpt-5.6-luna`, `effort=low`):** `17/18` right, `1.69 s` median first sentence (`1688.8 ms`), `0.83 s` `…` (`825.5 ms`), `3.06 s` tool turn (`3055.1 ms`), `0.67 s` handshake (`673.0 ms`), 0 errors.
  - **OpenCode other models tested:** `opencode/deepseek-v4.1-flash-free` timed out after 20 s per turn on Talk's full prompt (`0/4`); `openai/gpt-5.4-mini` returned `Token refresh failed: 401` and `opencode/big-pickle` hit its free usage limit on this Mac.
- Idle `gpt-6.2-sol` Azure deployment on `blendai-east-us` was left in place.
