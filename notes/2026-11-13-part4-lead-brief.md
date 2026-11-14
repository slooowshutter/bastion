# The owner's brief to the lead of part 4, 13 Nov 2026

Word for word, as PLAN.md section 7 asks. A file of its own, so that the leads of parts 5, 4, 8 and 7, who work at the same time, do not write the same notes file.

> This workspace builds: PART 4
>
> You are the lead for one part of the Pitwall build, in your own workspace.
> Other workspaces build other parts at the same time.
>
> Read first: IMPLEMENTATION.md (all of it; sections 15 and 16 say how to start),
> CONTRACTS.md, the contract of your part if it exists (CONTRACTS-<part>.md),
> PLAN.md section 4 for your part, and AGENTS.md. Then run scripts/gate.sh.
>
> Who does what. This replaces the model rules in the repo:
> - You are Claude Fable 5.2 on Claude Code. You decide, plan, check and merge.
>   Stay light: do not write large code or read big files yourself when an OpenCode
>   agent can do it and report. My Claude usage is the scarce thing.
> - Contracts, your own hard cards and every review:
>   OpenCode with openrouter/anthropic/claude-opus-5.5:nitro
> - Builders: OpenCode with openrouter/deepseek/deepseek-v4.1-flash:nitro, in the sandbox.
> - App screens: OpenCode with openrouter/anthropic/claude-sonnet-5.5:nitro, in the sandbox.
> - Always :nitro on OpenRouter. Never a model without it, never another provider.
> - OpenCode refuses a :nitro name that opencode.json does not declare. First thing:
>   add the Opus and Sonnet entries beside the DeepSeek one.
>   Every `opencode run` ends with `< /dev/null`, or it hangs.
> - scripts/start-card.sh has the DeepSeek model fixed. Give it a model option.
> - A report of any agent is a claim. You verify it by running.
>
> Numbers for each part, so that workspaces never collide:
>   part 5: folder ~/pitwall-build/p5, migration 0004, test ports from 46000
>   part 4: folder ~/pitwall-build/p4, migration 0005, test ports from 47000
>   part 8: folder ~/pitwall-build/p8, migration 0006, test ports from 48000
>   part 7: folder ~/pitwall-build/p7, migration 0007, test ports from 49000
>
> Rules for working beside the other workspaces:
> - Keep everything of this part in your folder. Stop only your own processes, by PID.
> - A change to a shared file (proto/, CONTRACTS.md, the limits, the wiring of the app
>   window, a Cargo or Package file) goes to main first, alone, as a small pull request,
>   before the cards that need it.
> - Pull main at the start of each step. At the end of each step open a pull request
>   to main and merge it when the gate passes. A test that fails only under load may
>   be run again alone.
> - Do not deploy to the 14. I say which workspace deploys.
>
> Work as IMPLEMENTATION.md sections 3 to 7 say: the contract, a check of it, the
> skeleton with failing tests, the cards, the reviews, the gate, the pull request.
>
> Unchanged rules: every builder in the sandbox, nothing built under ~/Documents,
> no secret in a card, commit only your own files by path, record my messages in
> notes/ word for word, no redesign of screens that exist (docs/TODO.md section 18),
> build nothing else from docs/TODO.md, never click a system dialog.
>
> Tell me when my Claude account passes 70% of its weekly Fable limit.
>
> Stop when the part meets its "done when" apart from what needs my hands.
> Then tell me what you ran, the results, what did not run, and what you need from me.

## 13 Nov, about 16:10: the OpenRouter key

The lead reported that the OpenRouter key had reached its total limit ($253 of $250) and that every OpenCode run had stopped. The owner's answer:

> all good on % limit now lets go on

## 13 Nov, evening: a question of the owner

> is this ready to be merged or make pr after comit?

## 13 Nov, night: a question of the owner

> what do i have to do ?

## 13 Nov, night: a question of the owner

> ETA?

## 13 Nov, night: the owner on the ETA

> whut? why so long what's going on? the disk is being emptied i think by another worksapce

## 13 Nov, night: the owner on the ETA, again

> what? why do long so much? shouldn't it be much faster?

## 13 Nov, night: the owner approves the faster plan (one folder for the engine chain, a second chain for E407 and E408, screens alongside, one checker at the end)

> great let's do that

## 13 Nov, night: the owner goes to bed soon

> let's do all wave or all stuff to do tbh im soon gonna go to bed anyway

## 14 Nov, after midnight: a question of the owner

> status?is it you deleting the files?

## 14 Nov, night: a question of the owner

> status?

## 14 Nov, afternoon: the owner

> added higher openrouter limits
