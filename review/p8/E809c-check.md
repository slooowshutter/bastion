# Check of card E809c (step 6 of move_in_finish: the old copy)

Checked: the builder's commit b5698ee3 (only `engine/work/src/move_old_copy.rs`, +605 −6) and the lead's test fix df1e74fe (`engine/work/tests/e809c_old_copy.rs`, +7). I checked them against `tasks/E809c.md` and its Traps; `CONTRACTS-8.md` 7.8 step 6, 7.9, 7.10, 7.11, 10.2 and 11; `CONTRACTS-6.md` 7.3 to 7.6 and decision 35; and `AGENTS.md`. I also read the code the card calls: `archive.rs` (`own_git_folder`, `drop_worktree`, `lost_of`, `keep_index`, archive step 7), `checkpoint.rs` (`take_after`, `take_all`, `keep_index`), `moves.rs`, `move_build.rs` (steps 8 and 9), `move_chats_in.rs` (step 12) and `move_finish.rs` (step 4).

Commands, in `/Users/marclamy/pitwall-build/p8/E809c/engine`, each run once in the foreground:

- `cargo test -p pitwall-work --test e809c_old_copy`: `test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 5.33s`
- `cargo test -p pitwall-work e809c_`: lib `ok. 5 passed; 0 failed; ... 508 filtered out` (`e809c_old_copy_kept_whole`, `_name_taken_in_old_copy_keeps_both`, `_run_again_after_each_point`, `_worktree_gone_skips_points_2_to_4`, `_foreign_folder_stays`), then the 5 acceptance tests `ok. 5 passed; 0 failed`.

To confirm finding 1, I ran one git experiment (git 2.54.0) in `/tmp/e809c-check.*`, a folder my own command made, and removed it afterwards. I ran no gate and no ssh, and edited nothing in the folder.

Counts: 0 blockers, 3 majors (one of them is a gap in the contract, not the builder's), 9 minors.

What holds, briefly:
- Point 1 runs first.
- Points 2 and 3 run before the mark and before point 4. The step that removes always comes after the step that keeps.
- The checkpoint number is `max(rows.json, here) + 1`. Its row is written before the files move, and step 8 keeps it (`write_checkpoint` never deletes a row that is here, `move_build.rs:542-551`).
- The lost list is complete (`LostList.entries` holds every entry, not the page). Rebuildable folders are left out, `.context/` is kept, and the journals are kept by validated ID.
- Every move uses `Conflict::Beside` on a blocking thread, with no store lock across an await.
- The worktree is removed only at `worktree_folder(id)`, under the project line. The crash points between each part run again cleanly (the unit test kills step 6 at 7 points).

## Findings

### 1. major: a rewritten `.git` in the old copy makes step 6 take another workspace's git parts, and lose its own

`engine/work/src/move_old_copy.rs:120` and `:138-142`, through `Engine::own_git_folder`, `engine/work/src/archive.rs:819-833`.

Evidence: `own_git_folder` runs `git rev-parse --absolute-git-dir` inside the worktree. It accepts the result when the result's parent is `<common>/worktrees`. It never reads `<own>/gitdir` to see whether that folder points back to `<root>/w/<id>/.git`. The worktree's `.git` file can be rewritten by anything running in the workspace.

My experiment: main repository plus worktrees `w/A` and `w/B`, then `echo "gitdir: <common>/worktrees/B" > w/A/.git`. After that, `git -C w/A rev-parse --absolute-git-dir` prints `<common>/worktrees/B`. That passes the parent check. Step 6 then:
- (a) takes the checkpoint and the lost list of A against B's `HEAD` and index. The scratch files are written, and old ones swept, in B's git folder.
- (b) moves B's `modules/`, `logs/` and `refs/` into A's `old-copy/git/`. B's submodules lose their git folders, and B loses its `HEAD` reflog and its own refs.
- (c) `git worktree remove --force w/A` dies with `validation failed, cannot remove working tree: '.../w/A' does not point back to '.git/worktrees/A'`. `drop_worktree` only logs a warning, `remove_dir_all` removes `w/A`, and `git worktree prune` then deletes `<common>/worktrees/A` with A's own `modules/`, `logs/` and `refs/`. I watched A's `refs/worktree/onlyA` go.

This breaks the Trap "Never a folder that another workspace uses", and it loses the old copy's own git parts. It is not a blocker because only code that already runs as the user (which CONTRACTS-8.md 11 grants full control) can write `.git`, or an accident such as a copied folder. The same helper has the same gap in archive step 7 (`archive.rs:753`, `:800`) and in step 9 (`move_build.rs:280`).

Smallest fix, in this file: after `own_git_folder` returns `Some(own)`, read `<own>/gitdir`. Accept `own` only when `canonicalize(trimmed text) == canonicalize(<folder>/.git)`. Otherwise return `FOLDER_THERE` before point 2, and skip the git parts at line 138. The lead should put the same back-pointer check into `own_git_folder` itself, for the archive and for step 9.

### 2. major: a second run never takes the checkpoint again, so edits made between a failed step 6 and its resend are lost

`engine/work/src/move_old_copy.rs:174-179` (`old_copy_checkpoint`).

Evidence: once a `BEFORE_MOVE_IN` row above `package_max` exists, point 2 returns early on every later run. Suppose step 6 fails after that row: a move error in point 3, `lost_of` or `git status` failing, `git worktree prune` failing in point 4. The row stays `MOVING` with `error` until the owner resends, possibly hours later, and an engine start goes on by itself (7.10). In that window, edits to tracked files or to small untracked files of the old copy (still at `<root>/w/<id>`) are in no checkpoint. `lost_of` also leaves them out, because a checkpoint made now would keep them. Point 4 then removes them.

Decision 35 called exactly this a blocker for the archive and made step 7 take its checkpoint again on every run. 7.11 point 4 says "as an archive removes a worktree". The card Trap "not taken twice" is still met by the fix below, because an unchanged tree makes no new checkpoint.

Smallest fix: when a `BEFORE_MOVE_IN` row above `package_max` exists, and the mark is not there yet, call `take_after` again with `last` = that row (number and commit). If nothing changed, `made` is false and nothing is written. If something changed, insert the new row above it (step 8 keeps every row that is here). Add a unit test: a failure after point 2, an edit to `README.md`, then a resend; the edit must be in a checkpoint. The acceptance tests still see one row.

### 3. major (contract, not the builder): the old copy's checkpoint ref is written over after "Remove the half-made copy"

`CONTRACTS-8.md:593` (7.9) and `:608` (7.11 point 2: "nothing overwrites it"); `engine/work/src/move_finish.rs:810` (step 4: `+refs/pitwall/cp/<id>/*:refs/pitwall/cp/<id>/*`).

Evidence: step 6 numbers its checkpoint q = m + 1, where m is the highest number of the package. 7.9 then lets the owner remove a half-made copy. That removes the workspace rows but keeps `refs/pitwall/cp/<id>/q` "to hold the checkpoint of the old copy". The source, cancelled back to `READY`, still has `checkpoint_seq = m`, so its next checkpoint is also m + 1 = q. A later move of the workspace to this host force-fetches all of the source's checkpoint refs at step 4 and writes the source's q over the old copy's q. The old copy's tracked work then has no ref left. The builder followed the contract here.

Smallest fix (the lead; cards E809b and E809d): when the half-made copy is removed, move the step-6 ref to a name that no package uses (for example `refs/pitwall/old-copy/<move_id>`). Or make step 4 refuse to force a number that exists here with another commit.

### 4. minor: a worktree folder that is gone skips the git parts that git still holds; step 9's prune then deletes them

`engine/work/src/move_old_copy.rs:134-148`; `engine/work/src/move_build.rs:286`.

Evidence: when the owner deleted `<root>/w/<id>` by hand, `<common>/worktrees/<name>/` is still there with `modules/` (the object stores of the submodules), `logs/` and `refs/`. `worktree.is_none()` skips everything except the journals. Step 9 runs `git worktree prune` before `worktree add`, which deletes that folder. The card says a worktree that is gone skips points 2 to 4, so this is minor. Nothing in the worktree's own folder is lost; only the git parts are.

Smallest fix: when the folder is gone, look through `<common>/worktrees/*/gitdir` for the one that names `<folder>/.git`, and move its three parts to `old-copy/git/` exactly as at line 140.

### 5. minor: with the `removing` mark present, nothing checks what is at `<root>/w/<id>` before git removes it

`engine/work/src/move_old_copy.rs:114-123`, then `:134-147`.

Evidence: the not-a-directory and not-a-worktree refusal sits inside `look(&removing).is_none()`. On a run after the mark, a symlink at `<root>/w/<id>` that points to another worktree is not refused. `own_git_folder` follows the link and returns that worktree's git folder, and its parts are moved. `git worktree remove --force <link>` matches worktrees by their real path, so it removes the other worktree. Then `remove_dir_all` removes only the link. Reaching this needs a stop after the mark and the folder being swapped for a link before the next run, so it is unlikely. A partial `git worktree remove` always leaves a real folder, never a link.

Smallest fix: refuse `!meta.is_dir()` (a link or a file) on every run, before the mark check.

### 6. minor: before the worktree goes, nothing checks that the commit of the kept checkpoint is still there

`engine/work/src/move_old_copy.rs:134-147`; compare `engine/work/src/archive.rs:771-790`.

Evidence: archive step 7 checks, before it writes its mark, that the checkpoint of the row is there (`checkpoint::head_of`) and that its objects hash again within the tool limit (`check_objects_within`): "it is what keeps the work that git tracks". Step 6 trusts the row, or `last` when `made` is false, on every run, including a resend hours later.

Smallest fix: before `mark(...)`, run `head_of` and `check_objects_within` on the `BEFORE_MOVE_IN` row, or on `last` when none was made. On a failure, return before anything is removed.

### 7. minor: an old copy in the middle of a git operation loses that operation's state, or fails with an unclear error

`engine/work/src/move_old_copy.rs:124-128`, `GIT_PARTS` at `:39`.

Evidence:
- `rebase-merge/`, `rebase-apply/`, `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD` and `BISECT_LOG` in the old copy's own git folder are not among the parts kept, and they go with the worktree. The commits themselves are kept, through the checkpoint's `HEAD` parent.
- An index with a conflict makes `keep_index` fail. That surfaces as a hidden internal error on a `MOVING` row, with no hint of what to do.

The archive refuses both up front (CONTRACTS-6.md 7.2, `archive.rs:67` `OPERATIONS`).

Smallest fix: before point 2, refuse with `FAILED_PRECONDITION` `finish or abort the git operation first` when the own git folder holds one of `OPERATIONS`, or `git ls-files --unmerged` prints anything. Nothing is removed then.

### 8. minor: a git failure is reported as "move it away first"

`engine/work/src/move_old_copy.rs:120-122`; `archive.rs:825-827`.

Evidence: `own_git_folder` returns `None` both when `git rev-parse` fails (a lock, a broken config, `safe.directory`) and when the folder is not a worktree. Both answer `FOLDER_THERE` `the folder of this workspace is there already: move it away first`. An owner who follows that advice for a real old copy takes it out of the engine's keeping: no checkpoint and no `old-copy/` for it.

Smallest fix: when `<folder>/.git` exists and `git rev-parse` fails, return `TOOL_FAILED` and keep `FOLDER_THERE` for a folder that is really foreign.

### 9. minor: a blocking call in an async function (AGENTS.md rule 9)

`engine/work/src/move_old_copy.rs:225`.

Evidence: `moves::stays_inside` calls `std::fs::symlink_metadata` once for each part of the path, on the async thread, for every lost entry. The archive does the same (`archive.rs:656`).

Smallest fix: run the check inside the `spawn_blocking` of `kept`, by passing the folder and the relative path.

### 10. minor (contract): refs moved to `old-copy/git/refs/` no longer protect their commits

`engine/work/src/move_old_copy.rs:138-142`; CONTRACTS-6.md decision 35.

Evidence: the per-worktree refs (`refs/worktree/*`, `refs/bisect/*`, `refs/rewritten/*`) and the `HEAD` reflog are kept as files outside the repository. No ref in the repository names those commits any more, so the owner's next `git gc` prunes them once `gc.pruneExpire` has passed. Decision 35 says these parts "can hold commits that are nowhere else". The archive has the same gap. `modules/` is fine, because it moves whole object stores.

Smallest fix (lead): before the move, write each commit those refs name under `refs/pitwall/old-copy/<move_id>/...` (and under `refs/pitwall/archive/<id>/...` for the archive).

### 11. minor (contract): the old copy's agent session files are not kept, and step 12 writes over them

`engine/work/src/move_chats_in.rs:470`, `:472`, `:481`; CONTRACTS-8.md 7.11 point 3 lists only the journals.

Evidence: the Claude transcript `<session>.jsonl` with its side folder, and the Codex session file, sit at the same paths for the old copy and for the new worktree. Step 12 replaces them. Something is lost only if the session was resumed by hand in the old copy after the move (in `MOVED`, chats are refused). In every other case the package's copy holds everything the old copy had.

Smallest fix (lead): 7.11 point 3 also moves those files to `old-copy/agents/<chat_id>/`. Or step 12 uses `Beside` when an existing file differs.

### 12. minor: the `made == false` path and the run after an edit have no test

`engine/work/src/move_old_copy.rs:194-197`; the tests at `:542-636`.

Evidence: no test makes the old copy equal to the package's newest checkpoint, which is the path where no `BEFORE_MOVE_IN` row is made. No test edits a file between two runs either (see finding 2). Every existing test produces exactly one made row.

Smallest fix: add `e809c_old_copy_equal_to_package_makes_no_row` (no `BEFORE_MOVE_IN` row; step 8 still ends with every row of the package) and the test of finding 2.

## The builder's notes

1. **Journals are moved even when the worktree is gone.** Right, and needed. Step 12 places each journal with `Conflict::Replace` (`move_chats_in.rs:459`), so skipping them would lose them. This follows 7.11 point 3. It contradicts the doc comment and the card Trap ("a worktree that is gone skips 2 to 4"), as the builder said; the lead should fix the wording of the card and the doc comment.
2. **The layout of `old-copy/`** (`files/<path>`, `context/`, `chats/<chat_id>/`, `git/{modules,logs,refs}`). Sound. It mirrors `state/archive/<id>/`, and no lost entry can clash with a part (a lost top folder named `git` would otherwise merge into the git parts). 7.11 fixes only `git/`. The lead should write the rest into 10.2, because E810 (doctor) and any later "show the old copy" will read it.
3. **The `removing` mark** (`state/moves/<move_id>/removing`). Sound and needed. Without it, a run after a partial `git worktree remove` (the `.git` file gone) either fails forever with `FOLDER_THERE`, or, when `made` was false, takes a checkpoint of a half-removed tree. The mark is written with an fsync before the git parts and the removal, and is removed at the end. If a removal is lost to a power cut, the mark is harmless, because step 14 removes the folder. Not in 7.11 or 10.2: the lead should add it, so that doctor does not count it as a stray file. See finding 5 for the one check that should not depend on the mark.
4. **No `BEFORE_MOVE_IN` when the old copy equals the newest checkpoint.** Sound, with nothing lost. `take_all` in archive mode treats a tree as unchanged only when the tree, the `HEAD` and the index all fit (`checkpoint.rs`, `index_fits`). That checkpoint's row is either here or in `rows.json`, and step 8 writes the one and keeps the other. It differs from the letter of 7.11 point 2 ("A checkpoint ... of the kind `BEFORE_MOVE_IN`"), and the lead should add one sentence there. It is not tested (finding 12).

## Round 2

Checked: the lead's change to `CONTRACTS-8.md` 7.11 (8d6a80d4) and the builder's fixes (b8ed9bf4, `git diff 8d6a80d4..b8ed9bf4`). The fixes touch `move_old_copy.rs`, `archive.rs` (`own_git_folder`) and `move_finish.rs` (step 4).

Command, in `engine/`, run once in the foreground: `cargo test -p pitwall-work --test e809c_old_copy` gave `test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 4.88s`. I edited nothing.

Counts this round: 0 blockers, 1 major (new, in `archive.rs`, which is the builder's open question), 2 new minors. All three majors of round 1 are fixed.

### The three majors of round 1

- **Finding 1 (a foreign `.git`): fixed.**
  - `own_git_folder` (`archive.rs:821-853`) now refuses a link at the folder. It reads `<own>/gitdir`, which may be absolute or relative to `own`, and accepts the folder only when the canonical path of that file's content equals the canonical path of `<folder>/.git`. The relative form is the one `worktree.useRelativePaths` writes.
  - Step 6 (`own_worktree`, `move_old_copy.rs:161-176`) answers `FOLDER_THERE` and touches nothing when the folder is a link or a file, or when it has a `.git` that fails that check. It does this on every run, with or without the mark. Only a folder with no `.git` and the mark present (a half-done `git worktree remove`) goes on.
  - The git folder found once at the start is the one whose parts move after the mark, so a `.git` rewritten during points 2 and 3 cannot redirect the move.
  - `e809c_foreign_git_folder_untouched` and `e809c_link_at_worktree_refused_after_mark` cover both cases.
  - Restore step 2 (`archive.rs:1076`) and move step 9 (`move_build.rs:280`) refuse with `FOLDER_THERE` when the check fails, so they are safe. Archive step 7 is not: see R2-1.
- **Finding 2 (taking the checkpoint again): fixed.**
  - `old_copy_checkpoint` (`move_old_copy.rs:187-239`) runs `take_after` on every run before the mark. Its `last` is the newest row here or in `rows.json`; an earlier `BEFORE_MOVE_IN` row of this move counts, since it is above the package. Nothing changed means no new number. A change gives a new row above the old one, which step 8 keeps.
  - Then, as archive step 7 does, it checks `head_of` and `check_objects_within` before anything is removed. That also fixes round-1 finding 6.
  - `e809c_resend_takes_the_checkpoint_again` gives two rows, with the edit in the newer one. `e809c_old_copy_equal_makes_no_checkpoint` covers the case with no new row (round-1 finding 12).
- **Finding 3 (step 4 writing over a ref of the old copy): fixed.**
  - `move_finish.rs:807-832` reads `refs/pitwall/cp/<id>/*` here and `git bundle list-heads`. For each ref of the package whose commit here is a different one, it writes `refs/pitwall/kept/<id>/<n>-<move_id>` before the forced fetch. The `index-<n>` refs are included.
  - It is safe to run again: a second run of step 4 finds the package's commit already there. A stop between the `update-ref` and the fetch writes the same value again.
  - `e809c_step_4_keeps_a_ref_that_the_package_replaces` covers it.

Also fixed from round 1: minor 5 (a link at the folder after the mark) and minor 9 (blocking calls; `own_git_folder` now uses `tokio::fs`, and `stays_inside` runs inside `blocking`). The new 7.11 paragraph now settles round-1 notes 2 and 3 (the layout of `old-copy/` and the mark). Round-1 minors 4, 7, 8, 10 and 11 are still open, and remain minor.

### R2-1. major (new, `archive.rs`; the builder's open question): archive step 7 with a `.git` that fails rule (a) loses the worktree's git parts, and now also skips its last look

`engine/work/src/archive.rs:753`, `:800`, and `drop_worktree` at `:858-896`.

Evidence: `own_git_folder` now returns `None` for a `.git` that names a git folder which does not point back. `last_look_and_removal` reads `None` as "the worktree is gone or half removed", so:
1. Line 753 skips the last look. Lost entries that have appeared since step 5 are not kept, and no `BEFORE_ARCHIVE` is taken again, so edits made since the stored checkpoint are not kept. This part is new: before b8ed9bf4 the last look ran, against the foreign git folder.
2. Line 800 skips `modules/`, `logs/` and `refs/`.
3. `drop_worktree` runs `git worktree remove --force <folder>`. That dies with `validation failed ... does not point back` (round-1 experiment) and is only logged as a warning. Then `remove_dir_all` deletes `<root>/w/<id>` (with the edits and new files above), and `git worktree prune` deletes `<common>/worktrees/<name>/` with the archived worktree's `modules/`, `logs/` and `refs/`.

So the answer to the question is yes. It does not match the new 7.11 (a) either, which says "the archive keeps the same rule ... `git worktree prune` is not run for it". Skipping only the prune would not be enough: once the folder is gone, the next `git worktree prune` deletes the parts. That can be the owner's `git gc` (`gc.worktreePruneExpire`), move step 9, or restore step 2.

The scenario is narrow. `archivable` already refuses a foreign `.git` at step 1 (HEAD names another branch), so the rewrite has to happen while the workspace is `ARCHIVING`, after its processes were stopped. I rate it major because it is the same kind of risk as round-1 finding 1 and adds a loss that was not there before.

Smallest fix: the archive refuses, as step 6 does. At the top of `last_look_and_removal`, on every run, call the rule of `own_worktree`:
- a folder at `<root>/w/<id>` that is a link or a file → `FAILED_PRECONDITION` `FOLDER_THERE`;
- a folder with a `.git` and `own_git_folder` `None` → the same answer;
- a folder with no `.git` → go on only when the mark is there.

In every refused case, nothing is removed and `ARCHIVING` keeps its error. Moving `own_worktree` into `archive.rs` as the shared helper does this in one place. Card E809d ("Remove the old copy", `drop_worktree` of a `MOVED` folder) needs the same check before it removes anything.

### R2-2. minor: a half-done `git worktree remove` that leaves a `.git` file whose git folder is gone is refused for good

`engine/work/src/move_old_copy.rs:171`.

Evidence: git deletes the worktree's files first and then its own git folder, even when deleting the files failed (for example a file that cannot be deleted). The `remove_dir_all` that follows then fails too. On the next run the mark is there, `.git` is still there, and `git rev-parse` fails, so `own` is `None` and the answer is `FOLDER_THERE` on every resend. Nothing is lost, since everything was kept before the mark, but the text sends the owner the wrong way.

Smallest fix: with the mark present, also treat a `.git` whose `gitdir:` target does not exist as half removed, and go on to `drop_worktree`.

### R2-3. minor: the refusal under rule (a) leaves the old copy's git folder to be pruned later

`engine/work/src/move_old_copy.rs:171-174`, `move_build.rs:286`.

Evidence: after `FOLDER_THERE` the owner moves the folder away, as the text asks. The next run sees no worktree, and step 9's `git worktree prune` deletes `<common>/worktrees/<name>/` together with its parts. This is round-1 minor 4 reached by a new road, and the fix there covers it.
