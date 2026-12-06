# Owner notes, the feed of a workspace, from 5 Dec 2026

Word for word, as PLAN.md section 7 asks. Numbered wf-1, so that they do not collide with the notes of other workspaces.

## wf-1, 5 Dec 2026: a feed for each workspace

> Hey, I wonder if we should have something like the feed of a workspace. For example, who started it, when was the agent, what did it do, what was it about, what happened, what were the checks, like if everything passed, there was some commit when that happened, maybe the usage of it, maybe time at the end of the day, I don't know. Stuff like this, what do you think?

Answer: yes, as the PR feed of `docs/TODO.md` section 8 stretched back to the birth of the workspace: one feed, not two. Most facts are stored already (chats, turns, checkpoint commits, usage, PR checks). Two are new: who started the workspace, and each run of the check command. Proposal only; not yet in `docs/TODO.md`, waiting for the owner's answer.

## wf-2, 5 Dec 2026: the design in testing-ui

> propose new ui on testing ui pls make varaitions and stuff pls /ui-variant-explorer

Answer: a Feed tab beside Checks in the Graphite dock of testing-ui, in six designs picked from the Designs tray ("Feed"): Timeline, Log, Cards, By chat, Report, Lanes. `testing-ui/app/variants/feed/`, described in `testing-ui/README.md`, "The Feed tab".
