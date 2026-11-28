# Check of card E809d (remove the old copy, remove the half-made copy)

Checked: the builder's commit 1ed38c49 (only `engine/work/src/archive.rs`, +1147 −12). I checked it against `tasks/E809d.md` and its Traps; `CONTRACTS-8.md` 7.4, 7.9, 7.10, 7.11 and 7.12; `CONTRACTS-6.md` 7.1, 7.6 and decision 35; and `AGENTS.md`. I also read the code the card calls or depends on: `archive.rs` (`own_git_folder`, `drop_worktree`, `lost_of`, `restore_now`, `archive_now`, `delete_from`, `intent_at_start`), `lost.rs`, `shared.rs`, `move_package.rs` (`lost_records`), `store/src/moves.rs` and `store/src/workspaces.rs` (`IntentRow`, `finished_move_of`), `engine.rs` (the start dispatch), `move_finish.rs` (`intent_at_start`, `go_on`), `move_in.rs` and `move_out.rs` (their intent lookups), and `tests/e809_world`.

Commands, in `/Users/marclamy/bastion-build/p8/E809d/engine`, each run once in the foreground:

- `cargo test -p bastion-work --test e809d_delete_moved`: `test result: ok. 7 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 3.70s`
- `cargo test -p bastion-work e809d_`: the 7 acceptance tests `ok. 7 passed; 0 failed`, and every later binary ended `ok`. My `tail` cut the lines of the lib binary, which holds the builder's 11 `e809d_` unit tests. Cargo runs that binary first and stops at the first binary that fails. The later binaries ran, so the lib binary passed.

I did not run the `e45_` tests or `lead_archive_*` (not among my two commands), and no gate. I ran no ssh and edited nothing in the folder.

Counts: 1 blocker, 1 major (a gap in the contract), 6 minors.

What holds:
- Only `archive.rs` changed. The edits stay inside `delete_now`, the `(DELETE, …)` arm, private helpers below `delete_from`, and test modules at the end. There is no new dependency, and no `unwrap`/`expect` outside tests.
- The check comes before anything is removed. The intent is opened only after the check passes (or with `even_if_changed`). A refusal leaves no intent (`e809d_change_count_of_several_files`, `e809d_moved_without_its_move_refused`).
- The comparison uses `checkpoint::worktree_tree_all` against `<commit of row checkpoint_n>^{tree}`. Lost entries are compared with `lost.json` by path, bytes and modification time. Both sides take `symlink_metadata` of `Lost::relative()` (`move_package.rs:620-640` and `archive.rs:1557-1568`). A record that is gone counts. A path is counted once. The text is `the old copy changed after the move: <n> files`.
- The archive line is held for the whole delete, including at a start (`delete_at_start`, `archive.rs:1359`). The project line is taken inside it, in the same order as the archive.
- A `.git` that does not point back, a link, or a file at `<root>/w/<id>` is refused with `FOLDER_THERE`, even with `even_if_changed`, and nothing is removed (`e809d_foreign_git_folder_refused`).
- Only `<root>/w/<id>` is removed. A half-made copy loses its worktree only when git lists one at that place. The old copy removes only `refs/bastion/cp/<id>/` and the folder of its newest finished `out` move; the branch stays. The half-made copy keeps its checkpoint refs, its branch, `old-copy/` and `kept-shared/`. The `move` row is cancelled only when it is side `in` of this workspace. Session files are limited to the chats of the manifest and to sessions that no other workspace has.
- The archive delete of CONTRACTS-6.md 7.6 behaves as before. Its intent is still at step 0. The only differences concern intents that code before E809d never wrote (step ≠ 0 on an `ARCHIVED` row), and the start path now takes the line.

## Findings

### 1. blocker: an open intent `delete` outlives the copy it was confirmed for, and a start removes a later copy (or an archive) with no check and no typed name

`engine/work/src/archive.rs:1259-1266` (`delete_now`), `:1807-1812` (the `(DELETE, …)` arm) and `:1990-1995` (`DeleteKind::step`).

The builder's open case is real, and it is wider than the builder says. An intent is matched to the workspace only by `kind.step() == intent.step`, and `Archived` and `OldCopy` share step 0. A delete that fails after its check leaves its intent open, as 7.6 wants. Nothing then ends that intent when the workspace changes state:
- No move command looks at an open `delete` intent. `move_in.rs:632`, `move_finish.rs:509` and `move_out.rs:554` look only for their own kinds.
- `archive_now` (`archive.rs:440-478`) does not look either.
- Only `restore_now` refuses while one is open (`archive.rs:940-945`).
- Only a start ends a stale intent, through the catch-all arm while the row is `READY` or `MOVING`.

So, with no engine start in between:

- (a) The old copy moves away twice. The delete of old copy 1 fails at, say, `checkpoint::remove_refs` (the e45 test makes that happen with a 0555 refs folder), so its intent (step 0) stays open. The workspace comes back here (7.11), reaches `READY`, and moves to a third host, so it is `MOVED` again. At the next start, `OldCopy` (step 0) matches and `delete_old_copy` runs with no 7.12 check. That removes the `stays` of the second move (`IGNORED` and `NESTED_REPO` entries, which never travel), every edit made after it, and its `modules/`.
- (b) The same first two steps, then the owner archives the workspace. At the next start, `(DELETE, Archived)` matches step 0, and `delete_from` removes the checkpoint refs, `state/archive/<id>/` and the rows. The whole archive is gone. Before that start, a restore of it answers `a delete of this workspace did not finish: send the delete again`, which invites the owner to delete it by hand.
- (c) A half-made delete of move M1 fails, so its intent (step 1) stays open. The owner's resend of `move_in_finish` makes the row `READY`. The workspace then leaves and is sent back (M2), and M2 stops with an error at step 5 or 6. At the start, `HalfMade` matches step 1. `delete_at_start` never calls `check_half_made`, so `delete_half_made` removes `<root>/w/<id>`, which is still the old copy, with no 7.12 check.

In (b), restoring the archive afterwards is impossible, and (a) and (c) remove copies that hold work found nowhere else. The tests do not cover this. Every test of the intent opens it on the same copy.

The brief's suggestion (record the `move_id` or `moved_ms` in the intent) does not fit. `IntentRow` has only `kind`, `subject_id`, `step: u32` and `created_ms`. Also, the acceptance test `e809d_delete_crash_goes_on` opens its intent with `open_intent("delete", id, 5_000)` and step 0, before `moved_ms`, so comparing with `moved_ms` or the `out` move would fail that test.

Smallest fix, in this card. An intent holds only when its step matches and no move into this host finished after it was opened. Every way a row leaves `MOVED`, or a half-made copy leaves `MOVING`, goes through such a move. `ARCHIVED` cannot leave while the intent is open (the restore refusal; `move_in_begin` lacks `WORKSPACE`).

```rust
fn delete_intent_holds(&self, intent: &IntentRow, kind: DeleteKind) -> Result<bool, EngineError> {
    let came_back = self
        .store(|s| s.finished_move_of(&intent.subject_id, bastion_store::MoveSide::In))?
        .and_then(|row| row.done_ms)
        .is_some_and(|done| done >= intent.created_ms);
    Ok(intent.step == kind.step() && !came_back)
}
```

Use it:
- in `delete_now`, in place of `Some(intent) if intent.step == kind.step()`. Otherwise the intent is closed and the delete is checked as a new one, so `began` is false and the step-6 refusal and the comparison run.
- in the guard of the `(DELETE, _)` arm. Otherwise the catch-all closes the intent and nothing is removed.

This passes every existing test: no source there has an `in` move, and the half-made worlds open their delete intent after their `in` row. Add one unit test: a `MOVED` row, a `delete` intent at T, and a finished `in` move with `done_ms` after T. After a restart, the worktree and the row stay and the intent is closed. A resend then compares again.

For the lead, the cleaner fix lies outside this card. `move_in_begin` (as a lack) and `move_in_finish` would refuse while a `delete` intent of the workspace is open, as `restore_now` does, so the state never changes under an open delete.

### 2. major (a gap in the contract): a change in `.context/` after the move is never counted, so the old copy goes without the second confirmation

`engine/work/src/archive.rs:1512-1570` (`old_copy_changes`). The cause is in `shared.rs:163-167` and `lost.rs:200`.

`.context/` is in the exclude file (`shared.rs:167` adds `.context/`), so `worktree_tree_all` leaves it out. `lost::entries` also skips it by name (`lost.rs:200`, `bare == b".context"`), and `lost.json` holds no entry for it. 7.12 compares only those two. A file the owner adds, edits or removes under the old copy's `.context/` after the move is therefore lost with no refusal. `.context/` travels whole in `worktree.pack`, but edits made after step 4 of prepare do not. No test edits `.context/` after the move, although the builder's `work()` world writes `.context/plan.md`.

Smallest fix, in this card (it needs the lead's yes, because 7.12 names only the tree and the lost list):
- in `old_copy_changes`, walk `.context/` on a blocking thread, links not followed.
- count each entry (folders included, so a removal shows through its parent's time) whose modification time is after the `created_ms` of the finished `out` move (step 1 of prepare; everything was stopped from there on).

Or the lead puts a `.context/` record into `lost.json` (`move_package.rs`, card E805) and the delete compares it as a lost entry.

### 3. minor (a gap in the contract): a folder entry of the lost list hides a same-size change made deep inside it

`engine/work/src/archive.rs:1557-1562`, with `move_package.rs:620-640`.

An `IGNORED` top folder or a `NESTED_REPO` is one entry, with its total bytes and the modification time of the folder itself. A file rewritten in place deep inside does not change the folder's time, and it keeps the total when its size is kept. A SQLite file in an ignored `data/` often does both. The builder compares exactly what 7.12 names.

Fix for the lead: for a folder entry, use the newest modification time under it, both when `lost.json` is written and when the delete compares.

### 4. minor (a gap in the contract): the half-made copy of a send back whose step 6 did not end is refused (`OLD_COPY_NOT_KEPT`)

`engine/work/src/archive.rs:1398-1407`, and the text at `:1953`.

The reasoning is right. Before step 6 ends, `<root>/w/<id>`, the chats and their journals are the old copy's. 7.9 as written would remove them with no 7.12 check. `moved_ms != 0` is the same mark that `move_finish.rs:608` and `:964` use.

The refusal is not in the contract, though. From step 5 on, a cancel is refused too, so the owner is stuck while step 6 cannot succeed (a checkpoint that fails, a disk error).

For the lead, add a line to 7.9. Either keep this refusal, or, in that case, run the 7.12 check against the finished `out` move and ask for `even_if_changed`. Keep the code as it is until then.

### 5. minor: session files are kept when step 12 stopped in the middle

`engine/work/src/archive.rs:1704-1711`.

7.9 says the agent files that step 12 wrote go. The builder keeps all of them when the intent `move_in` is at step 12. That is safe on a send back, where those paths can still be the old copy's. For a move with `moved_ms == 0`, though, files named by the manifest's sessions in the projects folder of this new worktree can only come from step 12, and they are left behind as orphans in the account folder. Nothing is lost.

Fix (optional): also remove them at step 12 when `workspace.moved_ms == 0`.

### 6. minor: two errors dropped without a log, and a blocking stat in async code

`engine/work/src/archive.rs:1462-1465` and `:1758` (rule 6), and `:1455` (rule 9).

- `tokio::fs::canonicalize(self.paths().workspaces()).await.ok()` (1462-1465) drops its error. A worktree that git lists under its real path (`/private/var/…`) then looks `Unlisted`, so it is not removed (the safe direction), with no log line.
- `let (Some(folder), Ok(real)) = (folder, std::fs::canonicalize(&workspaces)) else { continue; }` (1758) skips the Claude session files silently.
- `main.is_dir()` (1455) is a blocking stat in an `async fn`. The same pattern already exists at `delete_from:1314`.

Fix: log each error with its cause, and use `tokio::fs::metadata(main).await.is_ok_and(|m| m.is_dir())`.

### 7. minor: what a half-made delete leaves (the builder's notes)

`engine/work/src/archive.rs:1630-1689` and `:2042-2062`.

These are accepted, and nothing is lost:
- `unpacked/` and the package files are removed, and `old-copy/` and `kept-shared/` are kept, as 7.9 says (the source still holds the prepared move).
- Claude's `memory/` stays. Step 12 merged it beside this host's own files.
- `refs/bastion/move/<move_id>/head` stays when the finish stopped before step 7.

Optional fix: remove that ref, as `move_cancel` does on the target (7.9). Its commit stays reachable as the first parent of the checkpoint commit, whose ref stays.

### 8. minor (a gap in the contract): "Remove the old copy" also removes the git folders of its submodules, its reflog and its own refs, uncounted

`engine/work/src/archive.rs:1611-1619`, through `drop_worktree`.

7.4 says `modules/` never travels: it "stays in the old copy". 7.12 then removes the old copy with `git worktree remove --force` and `git worktree prune`. That removes `<common>/worktrees/<name>/modules`, `logs` and `refs`, where unpushed submodule commits and a detached `HEAD`'s reflog live. The archive keeps exactly these (decision 35). `preview_move.stays` does not list them, and the 7.12 count cannot see them. The builder follows the contract.

Fix for the lead: list them in `stays` and in the app's confirmation (A805), or keep them in a folder that only the owner removes, as `old-copy/` is kept.

## Round 2

Checked: the lead's contract change ab6040ed (CONTRACTS-8.md 7.12, the paragraph "After the check of E809d", (a) and (b)), and the fixes, commit 7bb1397b (`git diff ab6040ed..7bb1397b`, only `engine/work/src/archive.rs`, +198 −24). I read the code only: as asked, I ran no cargo command and edited nothing in the folder.

**Finding 1 (blocker): fixed.** `delete_intent_holds` (`archive.rs:1422-1428`) holds an open `delete` intent only when its step is the step of the kind now and no move of the workspace into this host finished at or after the intent opened (`finished_move_of(.., In).done_ms >= created_ms`). It is used at both places: `delete_now` (`:1260`; otherwise the intent is closed and the delete is checked as a new one, so `began` is false and the step-6 refusal and the comparison run) and the guard of the `(DELETE, _)` arm (`:1848-1855`; otherwise the catch-all closes the intent and nothing is removed). I went through each way a row leaves the state it was confirmed in:
- `MOVED` leaves only through step 5 of a move into this host. That move then finishes (caught), stops half-made (a step mismatch), or the half-made copy is deleted (the old intent is closed first).
- A half-made copy leaves only when its own move finishes (caught). A cancel is refused from step 5 on.
- `ARCHIVED` cannot be left while the intent is open: the restore refuses, `move_in_begin` lacks `WORKSPACE`, and an archive needs `READY`.

So the three paths of round 1 (two old copies, an archive after a round trip, a second half-made copy) now end the intent and remove nothing. The legitimate cases still hold:
- `e809d_delete_crash_goes_on`: the source has no `in` move.
- A half-made copy's own intent: it opens after its `in` row, which is open, not finished.

The archive delete of 7.6 behaves the same, since an `ARCHIVED` row never has a later `in` move. The new test `e809d_intent_of_an_earlier_copy_removes_nothing_at_start` runs the real chain: a delete that stops, a send back, a second move, then a start. It asserts that no command ended the intent and that the start keeps the new old copy. A store error in the guard closes the intent and removes nothing: the safe direction.

**Finding 2 (major): fixed, as the lead's (a) words it.** `old_copy_changes` (`:1587-1599`) adds `context_changes` (`:2118-2155`) for a whole worktree. It runs on a blocking thread and counts:
- each non-folder entry under `.context/` whose modification time is at or after `moved_ms`, or whose time cannot be read;
- a folder of such a time in which nothing counted, which shows a removal, or a file copied in with an old time.

It follows no link: `DirEntry::metadata` does not follow one, and a link at `.context` counts only by its own time. A read error refuses through `LOOK_FAILED`, and `even_if_changed` still skips the whole comparison, so the owner keeps a way out. A missing `.context/` counts nothing. That loses nothing, because what moved is on the target. The engine writes nothing into `.context/` of a `MOVED` row: attachments come only with prompts, and those are refused. So there is no false count. The new test `e809d_context_changed_after_the_move_counts` covers a removal and an addition, each counted as 1.

The other fixes bring nothing new that matters:
- Session files now go at step 12 when `moved_ms == 0` (`:1740`). On a first move, those paths are this workspace's only. A stale file of an earlier stay of the same chat holds a prefix of what the source still has.
- The two dropped errors are now logged.
- `main.is_dir()` became `tokio::fs::metadata`.

New blockers or majors: none.

New or remaining minors:

### 9. minor: `.context/` edits between the package and `moved_ms` are neither moved nor counted

`archive.rs:1590`.

`.context/` is packed at step 4 of `move_out_prepare`. `moved_ms` is written only at `move_out_finish`, after the bytes were carried and the target finished. That can be hours later. A hand edit of the old copy's `.context/` in that window is in neither the package nor the count. The tree compare catches the same kind of edit for tracked and untracked files, because it compares with the checkpoint of step 3. The code follows the lead's (a) word for word.

Fix for the lead: use `created_ms` of the finished `out` move (step 1 of prepare; `record` is at hand there) in place of `moved_ms`, and say so in 7.12 (a).

### 10. minor: before a start, a stale intent still blocks a restore, and its text asks the owner to delete the archive

`archive.rs:940-945` (`restore_now`, outside this card).

Take round 1 path (b) with no start yet: an old-copy delete fails, the workspace comes back, and it is archived. A restore is then refused with `a delete of this workspace did not finish: send the delete again`. Nothing is deleted without the typed name, but the text leads the owner to delete the archive they want back.

Fix for the lead: `restore_now` checks `delete_intent_holds`. It closes a stale intent and goes on.

### 11. minor: a stale intent of a `READY` row is logged as an error at each start

`archive.rs:1849-1854`.

`DeleteKind::of` returns `Err` for any state that cannot be deleted, so the normal case of a stale intent writes `tracing::error!` "could not be matched to its workspace". It is noise only: the intent is still closed and nothing is removed.

Fix: log only an error from `delete_intent_holds`, and treat a failed `DeleteKind::of` as false with no log.

Findings 3, 4 and 8 (gaps in the contract) are still open, for the lead. Findings 5 to 7 are fixed or accepted.
