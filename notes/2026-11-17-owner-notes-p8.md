# Owner notes, part 8 (other hosts), from 17 Nov 2026

Each message of the owner to the lead of part 8, word for word.

## p8-1, 17 Nov 2026: the brief of part 8

> This workspace builds: PART 8, other hosts.
>
> Roles: you are the lead (Claude Fable 5.2) and stay thin. Builders and checks are Claude Code sub-agents: Sonnet for plain cards and screens, Opus for hard or security cards and for the one check round per card. No OpenRouter. One builder and one gate at a time. A second check round only for a security card or a blocker.
>
> Your numbers: build folder ~/pitwall-build/p8, migration 0006, ports from 48000. Never build or clone under ~/Documents. The code keeps the name Pitwall.
>
> Step 1, then stop for my word: read PLAN.md, ARCHITECTURE.md (section 22.10 for move and take offline) and IMPLEMENTATION.md. Then give me the scope of part 8 as a numbered list with your recommendation for each: the SSH connector, the install on a new machine, move, take offline, a VM that the app creates, a relay, our own provider. Say what can be built and tested now with my two Macs, and what should wait.
>
> After my word: write CONTRACTS-8.md, get one Opus check of it, write the cards with their failing tests, then build them.
>
> Rules
> - A change to a shared file (proto/, CONTRACTS.md, limits, scripts/, migrations) goes to main first in its own small PR.
> - Pull main before each step. Commit explicit paths only. Push after each merged card. Open a PR and merge when the full gate passes.
> - Run every gate in the foreground. Keep the Progress table and card statuses current, so "continue" is enough after a stop.
> - No deploy to the 14, no change to data on either Mac, and never click or work around a system dialog. Ask me.
> - Never a secret in a card. Run the official claude binary unchanged with my own login.
> - Tell me when my Claude account passes 70% of its week.

Answer (step 1, the scope), waiting for the owner's word:

1. SSH connector: build now. "Add a machine" by SSH name; SSH only for the checks and the install, the traffic stays on Tailscale with the device keys of part 7. A host with no Tailscale (an SSH carrier) waits.
2. Install on a new machine: build now. `deploy/deploy-host.sh` does a Mac already; add Linux (an x86_64 build beside arm64, systemd user services for the engine and the Keeper), run from the app. Logins stay the vendor's own flow in an engine terminal. Tested in a Linux VM on the 16.
3. Move: build now. Archive on the source plus restore on the target (E45 has most of it). The target engine pulls a one-time package from the source engine over the tailnet, never through the laptop. First card: an experiment, does a Claude chat resume on the other machine (ARCHITECTURE.md 17, item 3).
4. Take offline and Send back: build now, with 3. A move to the Local engine, plus the button and the offline state.
5. A VM that the app creates: wait. A provider account, an API key and money; a VM made by hand already works through 1 and 2.
6. A relay: wait. A public server, TLS and a security design; every device of the owner has Tailscale.
7. Our own provider: wait. The vendor agreements and a lawyer first (PLAN.md section 6).

Asked: a throwaway engine on the 14 for the drill (port 48000, under `/tmp`, removed after), one short Claude turn on each Mac for the resume test, and the usage of account b (80% of its week).

## p8-2, 17 Nov 2026: the word

> Yes to 1 to 4; 5, 6 and 7 wait. a: yes. b: yes. c: run the Linux VM on the 14.

## p8-3, 17 Nov 2026: status questions

> status?

> wdym

> what about now? status?

Answer: the chat now runs on account a (18% of its week); part 8 goes on with S8b.

## p8-4, 18 Nov 2026: two builders, no stops, merge to main step by step

> Until I say otherwise: run two builders at a time, one engine card and one app screen (A801 to A808), since they don't touch the same files. Still one gate at a time. Don't stop for questions: take the safe default, note it, and continue. Skip what needs me. Merge to main step by step when the full gate passes; your branch is 128 commits ahead.

## p8-5, 19 Nov 2026: the gates, then the move, one builder

> Continue: the disk has 62 GB free. Run the six waiting gates one at a time, merge, and open the PR to main.
>
> Then finish "move" before anything else: A805, A806, then the drill I802. One builder at a time from now on, because account b has about 11% of its week left. The machine cards come after; Linux (E804, I801) waits for my word.
>
> Before each gate, check that 40 GB is free. If not, run the sweep and wait; don't stop. Don't stop for questions either: take the safe default and note it. At 97% of the week, stop cleanly with Progress up to date so "continue" is enough on Sunday.

## p8-6, 19 Nov 2026: delete merged card folders

> From now on, when a card is merged, delete its whole folder under ~/pitwall-build/p8, not only its build output. Keep a folder only if it has uncommitted files or a commit that isn't on your branch.

## p8-7, 19 Nov 2026: one gate for up to three cards

> To save time: merge up to three checked cards into your branch, then run one full gate for the batch instead of one per card. If it fails, test the cards one at a time to find which one.
