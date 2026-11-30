# Owner notes, what to build before daily use, from 25 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered du-1, so that they do not collide with the notes of other workspaces.

## du-1, 25 Nov 2026

> Hey, what do you think are the features that, like, the thing that we really need to build before actually, like, having the app ready so we can actually use it daily and, like, continue improving it and everything? Because many things are done right now, right?

Answer (proposal, read from the docs and git, not from a live run): parts 1 to 8 are merged, so the gap is the reliability and UX of the daily loop, not features. Part 6's "done when" (a week without Conductor) never ran. Five things first:

1. No silent stall: a time limit and a reason on the engine's git calls (bug 7), a "Log in" button on an expired Claude login (bug 8), "needs an update" on Settings > Machines (bug 3).
2. Every wait shows its steps: clone (bug 5) and a new workspace's setup in its Setup terminal (to-do 34).
3. The first-run UX pass of to-do 18: one default organization, the Mac's GitHub login, one sheet to add a project.
4. Limits: continue by itself at the reset (to-do 23) and the "Retrying (3/10)" line (to-do 24).
5. Merge E49, `bastion import conductor`: written on 13 Nov on branch `lead/E49`, never merged.

Then a dogfood week: every new workspace in Bastion for 7 days, each friction into `docs/BUGS.md` the same day, one fix train a day. Parked until it passes: Chief, voice v2, notebooks, the database browser, ideas, new testing-ui pages, profiles.

## du-2, 25 Nov 2026

> daily loop? wdym? 
>
> 1/2/3 yeah 4 i think another branch is working on that. 5? wdym conductor import? agreed on the stage for each owrkspace and what's left before merge though who decides what is left before merge? 
> needs you yes. auto archive no pls i wanna archive myself. why do we need deploy train for this?

Answer: the daily loop is new workspace, chat, diff, PR, archive. Agreed: 1, 2, 3, the stage and "left before merge" (35), "Needs you" (30). Dropped: 4 (another branch), auto-archive (the owner archives by hand). 5 (E49) explained, default skip: open Conductor workspaces are finished in Conductor. "Left before merge" is decided by the engine from facts (35.4), with two rows from the agent and three from the owner. No train: one session, one PR each; the only deploy is the new engine on charlot, since the fixes of 1 live in the engine.

## du-3, 25 Nov 2026

> So the daily loop is just, it's not something that is automatic. It's just my workflow when I work, right? So new workspace, chat, read the diff, open the PR, archive. That's pretty much me that controls it. So one, two, three agreed. Four dropped. Five, the conductor import. I think we don't need to do any conductor import. That's fine. Plain code in the engine decides from fact with no agent and no token. What? Road, I don't apply our hidden. What is this? And I need you yes to archive dropped and then train no need. Yeah, here this is just one session, so we'll just do everything together and then we'll do it. Okay, so we agree, right? I think only the fourth. I don't know what was all that stuff, but I think that's fine, whatever. Oh yeah, usage limit, we're not going to do that because I think there's another branch who does it. Okay, cool. Well, let's make a plan and then we'll start working afterwards. are you gonna use contracts and cards?

Answer: the daily loop is the owner's own workflow, nothing automatic. The import is dropped. A row of "left before merge" that cannot happen in a repository is not shown (no CI, no preview deploy, no review required). The plan: step 0 rebase on develop (part 12 fixed bug 8); A, nothing stuck in silence (bugs 3 and 7); B, every wait shows its steps (bug 5, to-do 34); C, the first run (to-do 18); D, Part 17, the stage, "left before merge" and "Needs you" (35 and 30, engine only, no Chief), after the PR button of athens-v1 merges. Contracts and cards for D only; A to C are fixes of existing code, each with a failing test first, and a short addition to the contract they touch.

## du-4, 25 Nov 2026

> wdym use existing gh login? 
> i like he names 
> tested by you yes 
> order yes

Answer: the stage names, "Tested by you" after the PR, and the order A, B, C, D are settled. The GitHub login is explained: the Mac's own `gh` login (`~/.config/gh`) is offered and picked by itself in place of "No login"; a separate login stays possible for a second identity. Waiting for the owner's word on it.

## du-5, 25 Nov 2026

> sounds good let's use it. youre good let's build everythign now pls

Answer: the GitHub login of each machine is used by itself (CONTRACTS-17.md 4.1). Building Part 17: wave 1 (sections 2 to 4 of CONTRACTS-17.md, cards E1701 to E1703 and A1701 to A1704), then wave 2 (the stage, "left before merge" and "Needs you").
