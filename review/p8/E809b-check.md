# Check of card E809b (move_in_finish steps 6 to 14 on the target)

Checked: commit 3ef69c9c (the builder; only `engine/work/src/move_build.rs`, +1055 −7), against `tasks/E809b.md` and its Traps, `CONTRACTS-8.md` 7.8 steps 6 to 14, 7.10, 7.11, 8.1 to 8.5 and 11 of the folder, and `AGENTS.md`.

Commands, in `/Users/marclamy/bastion-build/p8/E809b/engine`, each once, in the foreground:

- `cargo test -p bastion-work --test e809b_move_build`: `test result: ok. 9 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 4.51s`
- `cargo test -p bastion-work e809b_`: the lib unit tests `ok. 11 passed; 0 failed; ... 488 filtered out`, then the 9 above `ok. 9 passed; 0 failed`.

No gate, no ssh, nothing edited. The E809a tests were not run (not in my allowance).

Counts: 0 blockers, 0 majors, 7 minors.

## Findings

### 1. minor: step 14 writes `READY` and finishes the move row in two statements; a stop between them can later delete `kept-shared/` and `old-copy/`

`engine/work/src/move_build.rs:346-349` (`step_end`).

Evidence: `update_workspace` (READY) and `end_move` (finished) run in one store call but not in one transaction. If `end_move` fails, or the engine stops between the two, the row is `READY`, the `move` row stays `open`, and the intent is at 14. Then:
- a resend: `finish_open` finds no `MOVING` row, runs steps 1 to 5, stops on the lack `WORKSPACE`, and closes the intent;
- a start: `intent_at_start` gets `Ok(Some(None))` and closes the intent.

The move row then stays `open` for good. A later `move_cancel` of that ID, or the stale-move cancel of 7.7 step 4 at the next move of this workspace into this host, runs `drop_move`. That removes all of `state/moves/<move_id>/` (`move_in_write.rs:281-288`), with `kept-shared/` and `old-copy/`, which "only the owner removes". The window is one SQLite statement, so this is rare.

Smallest fix: the lead adds a store call that writes both in one transaction. Until then, in this file: when `end_move` fails, write the row back to `MOVING` with the error, so a resend goes on from step 14.

### 2. minor: a shared folder that was chosen for the main folder is not checked again before it goes in

`engine/work/src/move_build.rs:515-528` (`place_shared`).

Evidence: the first loop checks `free_in_main` and renames the entry into `unpacked/to-main/`. That choice stays across runs. The second loop moves `to-main/<entry>` into `<main>/<entry>` with `Conflict::Beside` and does not look again. Suppose the move into main stops between the rename and the move (a kill, or an error such as a full disk on a copy across volumes), and the resend comes later. By then other workspaces may have filled `<main>/<entry>` through their links. The package's files are then merged into a folder that other workspaces use, which 7.8 step 11 and the Trap forbid. Nothing is written over, because of `Beside`.

Smallest fix: in the second loop, call `free_in_main(main, entry)` again. When it fails, move `to-main/<entry>` into `kept/<entry>` instead.

### 3. minor (not sure, a question for the contract): step 10 can move the branch away from the head that step 7 set

`engine/work/src/move_build.rs:286-298` (`step_checkout`); `checkpoint.rs:404-415`; `move_package.rs:300`.

Evidence: step 7 puts the branch at `manifest.head_commit`, the tip of `refs/heads/<branch>` on the source. `checkpoint::checkout` then runs `git reset -q <checkpoint>^1` in a worktree attached to that branch, so the branch moves to the HEAD that the source worktree had at prepare. When the owner, or an agent, had another branch or a detached HEAD there, the moved branch ends somewhere else. If that commit does not contain `head_commit`, the branch's own commits are held by no ref on the target, because step 7 deleted the move ref. The source still has them. A restore guards the same case (CONTRACTS-6.md 7.5 step 1: `merge-base --is-ancestor <branch> <head of the checkpoint>`). For a move, no step checks it.

Smallest fix, if the lead agrees: in `step_checkout`, before the checkout, refuse with `FAILED_PRECONDITION` unless `git merge-base --is-ancestor <f.head> <checkpoint_commit>^1` passes. A better place is earlier, at the source's prepare or at E809a's step 4: the lead decides.

### 4. minor: the tests of "a stop after each step" do not reach steps 12 and 13, and they are starts, not resends

`engine/work/src/move_build.rs:1001-1066` (`killed_after`), and `:630-670`.

Evidence: the moved workspace in `killed_after` has no chat, no `setupCommand` and no copy-list file in main. So the kills after 12 and 13 prove nothing about a chat placed or loaded twice, a notice written twice, or a second Setup terminal. They test the same things as the kill after 11. All seven are a crash then a start. The card asks for "a resend from each step 7 to 13". The code path is close, since both reach `finish_again`, but on a resend the chats are already in the engine. In `e809b_branch_made_or_moved`, the refusal comes from `merge-base --is-ancestor`. The `<old>` guard of `update-ref` (a branch that moves between the read and the write) is never reached.

Smallest fix: in `killed_after`, give the workspace one `claude` chat with a journal and a `setupCommand`. After the restart, assert that the chat is in the engine once, with the row's `last_seq` and `cuts`, and that there is one Setup terminal. Add a resend variant (a step made to fail, then `move_in_finish` again) for 12 and 13.

### 5. minor: a package checkpoint row that differs from a row here is dropped, and its ref no longer matches

`engine/work/src/move_build.rs:470-479` (`write_checkpoint`).

Evidence: a row here with the same number and other content is kept, with only a `warn`. Step 4 fetched `+refs/bastion/cp/<id>/*:refs/bastion/cp/<id>/*` with force, so the ref of that number now holds the package's commit, and the row names a commit that no ref holds (`git gc` may drop it). Only a broken package can cause this: checkpoint rows are never deleted (the only `DELETE FROM checkpoint`-like path is the whole workspace), a `MOVED` old copy makes none, and 7.11 step 2 puts step 6's number above `checkpoint_max`.

Smallest fix: keep the row when it is the `BEFORE_MOVE_IN` of step 6. Refuse any other differing row with `damaged(...)`. The unit test `e809b_step_8_replaces_chat_rows_and_drops_turns` still passes, because its row 3 here is `BEFORE_MOVE_IN`.

### 6. minor: the doc of `move_build` still says step 8 is one transaction

`engine/work/src/move_build.rs:88` against `:117-123` and `:209-242`.

Evidence: line 88 says "8. the rows, in one transaction". The paragraph the builder added, and the code, say "one call of the store". The card's Trap also says "Step 8 is one transaction".

Smallest fix: line 88 says "in one call of the store, each write safe to run again". The lead amends the Trap and 7.8 step 8, or adds a store call with a transaction (see note 1 below).

### 7. minor: step 7 does not refuse a branch that is checked out in a worktree

`engine/work/src/move_build.rs:369-392` (`move_branch`).

Evidence: the lack `BRANCH` ("checked out in another folder") is checked only before step 5 (E809a steps 1 and 4). Before step 8, the moved name is not in `used_name`, and before step 7 a new branch does not exist. So a `create_workspace` here, between a failed step 7 and its resend, can pick the same `<prefix><name>`. Its branch starts at the base, which is an ancestor of the head. On the resend, `git update-ref` (plumbing, which refuses no checked-out branch) moves that workspace's branch under its worktree, and only then does step 9 fail with `CHECKED_OUT`. This is rare: one city in 250, and only after a failed step 7.

Smallest fix: in `move_branch`, before `update-ref`, refuse with `CHECKED_OUT` when `git worktree list --porcelain` has `branch refs/heads/<branch>`.

## The builder's notes

1. **Step 8 is one store call under the lock, not one transaction, and every write is safe to run again.** Accepted. The builder could not do better within "You may change". `Store::conn()` is `pub(crate)`, and `insert_checkpoint` and `insert_chat_with` open their own transactions, so an outer transaction needs a new store function. I checked that each write can run again: `update_workspace`; `use_name` (`INSERT OR IGNORE`); `set_config_ok(None)`; for a chat, update when it exists, else `insert_chat_with`, and `set_parent_chat_id` with the same value is `Ok`; `delete_chat_turns` and `delete_chat_prompts_from(…, 0, 0)`; a checkpoint already there is skipped. `load_chats` skips these chats while the intent is at 6 or later, and the intent runs step 8 again. On a rerun, `moved_name` keeps the name it chose (`candidate == workspace.name`). The lead should amend the Trap and 7.8, or add the store call (finding 6).
2. **A checkpoint row here with the number of one in the package is kept, nothing is removed.** Accepted. Rows are never deleted and an old copy is read-only, so every row here except step 6's is also in `rows.json` with the same content. "Keep" and "replace" then give the same rows for any sound package, and step 6's row is never overwritten. One nit for a broken package: finding 5.
3. **`created_ms` is not written at step 8.** Accepted, but report it to the lead as a deviation. `update_workspace` leaves out `created_ms` on purpose, and no store call sets it. Step 5 writes `rows.json`'s value for a new row. A `MOVED` row keeps its own value, which is the same creation time that every move carries. `e809b_first_move_ready_on_branch` asserts the value.

## Checked and right

- Name, branch and `start_ref` come from the manifest, not from `rows.json`: lines 212-214, 198, 271.
- Step 7 makes the branch with `update-ref <ref> <head> ""` and moves it with `<old>`. A tip that is not an ancestor of the head is refused with E809a's text and never written over. Then the move ref goes, and a missing ref is no error on a rerun.
- Allowances are NULL for `CLAUDE`, `CODEX` and `ACP` (lines 223-225).
- The setup goes through `Engine::setup`. It presses Return only when `approved_setup` of this host equals the command (`create.rs:334-337`). The test shows that an approval on the source is not used.
- Port block: `take_port_block_from` keeps a block the row has, and `MOVING` counts in the unique index, so there is no collision.
- Chats: `place_chats` runs at step 12. The `else` branch loads them for a start from 13 or 14. `load_one_chat` skips a chat it holds already (`chats/start.rs:612`), so a resend never loads one twice.
- Step 9 uses the git command and the two texts of a restore. Step 10 uses `checkpoint::checkout`. `worktree.pack` goes in with `Replace` after the checkout, and `copy_step(…, false)` then skips a file that is there (`copy.rs:131-136`).
- Step 14 keeps `old-copy/` and `kept-shared/`. It clears `moved_to_host_id` (the lead's rule of 17 Nov) and sets `moved_ms` to 0 (proto: "MOVED: when it moved. 0: it did not").
- No `unwrap` or `expect` outside tests. No error dropped. Disk work runs on `spawn_blocking`. No store lock is held across an `await`. No new dependency. No file changed outside `move_build.rs`.

## Other notes for the lead

- Size: production code grew from 87 to 579 lines (about 430 lines that are not comments or blank). Tests add about 520. The Trap said to stop after step 10 if the diff grew past the expected size. The builder did not split the card. It reads as one piece, and it passes.
- Outside this card: E809a's step 5 keeps the `moved_to_host_id` of a `MOVED` row, which is the source host, while the row is `MOVING` here. Another app reads it as the target of the move ("Go on", 7.1). Step 14 clears it correctly.
