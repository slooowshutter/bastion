# Notes of the owner, 12 Nov 2026

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-11-owner-notes.md` (note 38 is the last there).

## Note 39: the rest of part 3, then part 6 (build order, third lead)

> You are the lead for the Pitwall build. The state is in the repo.
>
> If you are a new conversation, read first: IMPLEMENTATION.md (all of it; sections 15
> and 16 say how to start and where the last one stopped), then
> ~/pitwall-build/logs/lead-2.report.md, CONTRACTS-3.md, and the top section of
> notes/2026-11-11-home-mac-by-hand.md. Then run scripts/gate.sh to see the real state.
>
> News from me:
> - I logged in to Claude Code on the 14 this morning, both accounts, in Terminal on
>   its desktop: account a in ~/.claude and account b in ~/.claude-b. Check both first:
>   start one chat on each account on the 14 through the engine and read the answer.
>   Over SSH the Keychain is locked, so `claude auth status` there proves nothing.
> - The 16 reaches the 14 from outside my home, over Tailscale.
> - I have not paired the app or tried part 2 yet. I do that today.
>
> Work through this list without waiting for me, and never sit idle.
> For an open decision, take the default, write it down, and go on.
>
> 1. The rest of part 3, in this order:
>    a. The chat screen in the app, in design 15 "Focus": the message list (version A
>       of test D2), the blocks (text, code, tool card, approval card, reasoning), the
>       composer (draft, queue, model and effort picker), chat tabs, the state dots of
>       the rail, and "Restore to here".
>    b. Attachments: a pasted image or file goes to .context/attachments/.
>    c. The tool hub.
>    d. The usage limit check, and a limit sample at each send and each turn end.
>    e. The long tests of P3.10. Start the 24-hour one early, in the background.
> 2. For every new view of the app: save a screenshot to ~/pitwall-build/shots/ and
>    compare it with design/reference/. I judge the look from those pictures.
> 3. When the code of part 3 is merged and its tests pass, do not stop. Start part 6
>    (IMPLEMENTATION.md section 13): contracts first, then a checker, then the cards.
> 4. Keep ONE list of what needs my hands, most blocking first, in the by-hand file.
>
> Rules:
> - Builders: OpenCode with openrouter/deepseek/deepseek-v4.1-flash:nitro, one per card,
>   started with scripts/start-card.sh, always in the sandbox. They write the code.
>   You write the contracts, the hard parts and the reviews.
> - Checkers and sub-agents run on Claude Fable 5.2 only. If you are not Claude,
>   start them with: claude -p --model claude-fable-5-2
> - Never build or clone under ~/Documents. Use ~/pitwall-build or /tmp.
> - Verify every claim by running it. In each report say what you ran,
>   what the result was, and what you did not run.
> - Commit only files you changed. Do not push. Do not run test D3 without asking me.
> - Build nothing from docs/TODO.md unless I say so.
> - Never click or work around a system dialog. No restart of the 14, no lid drill.
> - Record every message I send about the project in notes/, word for word.
> - Update the Progress table and commit at the end of each step.
>
> Stop only when everything left needs me. Then give me the list, most blocking first.

Outcome: see the Progress table of `IMPLEMENTATION.md`.
