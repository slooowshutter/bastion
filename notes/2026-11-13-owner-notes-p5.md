# Notes of the owner to the lead of part 5, 13 Nov 2026

Word for word, as PLAN.md section 7 asks. In a file of its own, because four workspaces write notes at the same time.

## Note p5-1: the brief of the part 5 workspace

> This workspace builds: PART 5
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

Answer: the shared change went to main alone first (PR #2: Opus and Sonnet on `:nitro` in `opencode.json`, `--model` for `start-card.sh`, `PITWALL_BUILD` for the card scripts). The lead of this chat runs on Claude Opus 5.5 in Claude Code (the model it reports), not Fable 5.2.

## Note p5-2: the OpenRouter limit (after the lead's report that the key reached $250)

> done go on

Answer: the lead resumes the cards that the limit cut (S5c, E62, F1) and the reviews (S5a, E62), then the builder cards.

## Note p5-3: the review of the part 5 branch, then its fixes (14 Nov)

> Please review the changes in this workspace .context/attachments/qCMktP/Review request.md

Answer: seven reviewers, one for each part of the branch, read it against CONTRACTS-5.md, and the lead checked each finding again (three by running git 2.54, OpenCode 1.18.28 and Codex 0.153.4). 23 were kept and posted as comments on the diff; the others were rejected, or are what a card asks for.

> let's fix it all then?

Answer: all 23 are fixed, each with a test that fails on the old code. The lead decisions are in CONTRACTS-5.md (5.7 rule 2, 5.10 rule 2, section 16 rules 3 and 5).

## Note p5-4: main into the branch, and the push (14 Nov)

> Merge the remote branch (main) into your branch and resolve conflicts. Then, commit and push your changes.

Answer: main merged (part 7 steps 1 and 2, E701, #22 to #25); the one conflict was the Progress table, where both sides added rows (all kept, in the order of their times). The full gate ran on the merge before the push.

## Note p5-5: main into the branch again (15 Nov)

> Merge the remote branch (main) into your branch and resolve conflicts. Then, commit and push your changes.

Answer: main merged (part 4 to main but E417; part 7 S1 to S7c, E709, E710; the gate's SIGINT fix). Eight files conflicted; part 5's code and part 4's were kept side by side. Two fixes that the merge needed: the Codex and ACP decoders implement part 4's `add_approval`, and the guard of the device `cli` also refuses `upsert_agent`, `remove_agent` and `allow_project_config` (lead decision). The full gate ran on the merge before the push.

## Note p5-6: build the eight open cards before main (15 Nov)

> Stop merging main for now. Build the eight open cards first (E57, E58, E59, E60, E61, E63, E66, A42), then merge main once, pass the gate and merge PR #13.

Answer: no merge of main until the eight cards are merged. E57 (DeepSeek), E59, the first round of E60 and A42 (Opus) start at once; E58 after E57; the second round of E60 and E66 after E59; E61 after E59 and E60; E63 last. Then one merge of main, the full gate, and the merge of PR #13.

## Note p5-7: one lead, and the rules of the evening (15 Nov, relayed)

Relayed by the planning chat (workspace caracas-v1) at about 20:25, from the owner's request of 20:20 ("clean and prompt everything"). These are the planning chat's words of the owner's wishes, not the owner's own words.

1. This chat (account a, started 19:45) is the only lead of part 5. The older lead chat (account b, stopped by its weekly limit at about 19:40) is ended by a timer at 22:50; the jobs it started end with it.
2. The slow start of new programs is fixed: the owner restarted `syspolicyd` at 20:00 (a new script now starts in 0.2 to 0.4 s, 20 to 26 s before). A gate or test run that overlapped the fault is not a verdict: run it again.
3. One full gate at a time on this Mac (load 53 with seven test runs at once). Part 4's lead adds a lock and a lighter card gate to main.
4. One check round per card; a second only for a security card or a blocker.
5. Builders are Sonnet sub-agents for plain cards and app screens; Opus only for hard or security cards and for the check round. Keep Progress and the card statuses current, so that a plain "continue" is enough after a limit stop.

Still the order of p5-6: build E58, E60, E61, E63, E66, then merge main once, pass the gate, merge PR #13.

Answer: the lead stopped the old chat's E58 gate (it overlapped the fault), told the three running builders (E58, E60 round 2, E66, resumed at 19:50 on Opus because each was near its end) that results from before 20:00 do not count, and gave part 5 one gate at a time (`mkdir /tmp/p5-gate.lock` around each card gate). E60 and E66 get one Opus check round each; E61 is a hard card (Opus); E63's scripts go to Sonnet.

## Note p5-8: after the crash of the Mac (16 Nov, 01:10)

> The Mac ran out of memory at 21:30 and Conductor was force-quit: every builder and gate died. You are the lead again, now on account b. First check your card folders: unfinished builder work is still on disk, uncommitted. Keep it and finish from it. Then continue your queue. To avoid another crash: one builder and one gate at a time in this workspace, Sonnet for plain cards, one check round per card. Push your branch after each merged card.

Answer: the three folders held the work of E58, E60 round 2 and E66, each past its build (the account-a lead and its three Opus builders had stopped on the 5-hour limit between 21:08 and 21:18, before the crash; the load was near 900). Kept and committed in each folder by the lead; E58 to its gate and the lead's review of the typed line (its card asks no checker), E66 and E60 to their one Opus check round, one at a time, beside one gate.

Answer to p5-6 and p5-8 (16 Nov, 18:46): the eight cards and the three that came of their checks (E66b, E66c; E63's suites and recordings) are merged, main was merged once (six conflicts, one merge fix), the full gate ran on it (every step passed but `PhoneApp test`, fixed by the rename of part 5's `ApprovalButtons`; then the Swift half passed but one timing test of part 4 that passes alone), and PR #13 is merged into main (b568108f). One builder and one gate at a time all day; the branch was pushed after each merged card.
