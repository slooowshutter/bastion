# S8b The skeleton of part 8 (CONTRACTS-8.md 15.1, the skeleton bullet, and 15.2)
Status: merged (into the lead branch, 17 Nov 2026)
Part: 8   Writer: Opus (lead step)   Needs: S8a

Done: the skeleton files of every card with `not_built` bodies; the eight arms and the start dispatch of `engine.rs` wired to them; `deploy/machine.sh` (4.3); the clap entries of `pitwall machine`; 28 cards in `tasks/` (E801a to E810, A801 to A808, I801, I802); their failing acceptance tests; `tasks/xfail.txt`.

Gate: every step passed with the 25 new cards left out (1,281 s), but "migration files only add", which needs a `main` branch the clone lacked; run by the lead against main (`19f36171`): exit 0.

Lead decisions from its report: `e808a_new_move_replaces_stale_open` is E808b's; a source in `MOVING` names its target (CONTRACTS-8.md 7.3 step 1, c8c70211); a thin bundle can lack the branch ref (7.8 step 4, cc62520c, test `e809a_branch_from_head_commit`); no field for `kept-shared/` (the sheet says it in words); the disk limits are tested through the stored manifest. Cards over about 400 lines (E805, E806a, E806b, E809b) stay whole: an Opus builder takes each.
