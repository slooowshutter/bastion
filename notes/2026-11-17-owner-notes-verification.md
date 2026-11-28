# Owner notes, verification (the Claude Code team's article), from 17 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered vf-1, vf-2, so that they do not collide with the notes of other workspaces.

## vf-1, 17 Nov 2026: how the Claude Code team thinks about verification (idea only, no build)

> https://claude.dev/blog/how-the-claude-code-team-thinks-about-verification/ asdd this to the todo.md

Answer: `docs/TODO.md` section 52 (it was 46 in the first draft; sections 46 to 51 reached `main` first). The article (Addy Osmani, 16 Nov) says that agents can run many at once only when they check their own work and bring back proof, and lists how the Claude Code team does it: a `verify` skill that runs the app before each commit, end-to-end, property and differential tests, three rounds then a person, a checklist triggered by the diff, one tuned reviewer with a `REVIEW.md` read from the main branch, a stamp of how each commit was checked, a commit gate with an "observe" mode, a score for the reviewer, misses turned into rules, and no retries for flaky tests. Section 52 compares each point with this repository, and links to sections 47 (Bombadil) and 49 ("All Code Is Slop") instead of repeating them. The sandbox already keeps builders away from their checks. The gaps: nothing drives the real app and engine together (the owner's first try found what the gate missed), no checklist of past incidents, no stamp on commits, and nothing ties a merge to the diff the lead read. Four decisions were proposed as a list, where silence means agreed.

## vf-2, 20 Nov 2026: the decisions go in the to-do

> add all those desicions in the todo.md

Answer: section 52.6 holds the four decisions. 1: the first step here is the `verify` skill and `REVIEW.md`. 2: the same loop goes into Bastion for every project. 3: the pair review of section 33 is off by default everywhere, until the score of the reviewer shows that the pair finds more; question 4 of section 33 now says so. 4: yes to `proptest`, as a dev-dependency only; sections 47 and 49 no longer wait for the owner's yes. "Still to do for this list" is now section 53.
