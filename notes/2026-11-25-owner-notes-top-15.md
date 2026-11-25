# Owner notes, the top 15 to-dos to build now, from 25 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered tf-1, so that they do not collide with the notes of other workspaces.

## tf-1, 25 Nov 2026

> what do you think should be the top 15 features from the todo we should build now [screenshot of the "In progress" workspaces] exclude what those workspaces are doing

The screenshot lists: App Code Review, Twitter clone build, App Readiness Features, GitHub Conductor PR Management, Top 10 Impact Effort, RGPD Algos False Positive, JEV Router Model Auto, Swap models mid-convo.

Answer (proposal): excluded what those workspaces build (18, 20, 23, 30, 34, 35, 63, 86, bugs 3, 5, 7 and 8, the PR button and GitHub state), what overlaps them (8, 26, 33, 44, 56, 82), what is built (73, 81, 96, part 10, part 15), and what the owner dropped (auto-archive, the Conductor import). The 15, in order: 24, 13, 79, 2, 83, 101, 49 with 52, 5 with 68, 37 with 36, 67 and 84, 105, 100, 51, 41, 88, 103. Outside the list: the read-only console of part 13 on develop runs `COMMIT; DELETE …` (`engine/work/src/data/postgres.rs:574`), found by the Top 10 workspace, to fix first.

## tf-2, 25 Nov 2026

> smal reliability? wdym

Answer: items 1 to 4 add no new screen. They stop the app from hanging, breaking or losing work, and each is a small job: retries shown, migrations that can be undone, charlot back after a cut, Conductor's settings.

## tf-3, 25 Nov 2026

> fuck yeah let's build all that

Answer: building items 1 to 4 (to-dos 24, 13, 79 and 2) as one part, with its contract, cards and builders.

## tf-4, 25 Nov 2026

> continue

Answer: the builders stopped at account a's 5-hour limit and were resumed. Part 19 holds to-dos 24 (E1901, A1901), 13 (E1902) and 79 (E1903, A1903), with two code reviews and their fixes. To-do 2 (wave 2) waits: account b reached 97% of its week.

## tf-5, 26 Nov 2026

> what's teh state of everything?

Answer: PR #141 open, mergeable, its one failing check is GitGuardian on the words "no password:" in a doc comment of `engine/work/src/machine.rs` (a false positive). To-do 2 waits for usage. Open PRs of other workspaces: #140 (part 17), #138 (A28c, E44c), #110 (part 14).
