# Check of card E808b (the target of a move: move_write, move_cancel on the target)

## What I checked

**The commit**
- The builder's work is commit `adf1a574`. It changed one file, `engine/work/src/move_in_write.rs` (+564/-7). That file is the only one in "You may change". HEAD of the folder is `adf1a574`.
- No `not_built("E808b")` is left.
- No signature or public name changed. The only doc comment that changed is `move_cancel_in`'s, which is in this card's own file: two lines were added about `archive_line`.
- No `Cargo.toml` or lock file changed. `rustix` was already a dependency of `pitwall-work`, and `tempfile` was already a dev-dependency.
- There is no `unwrap` or `expect` outside the tests. Poisoned locks are taken with `PoisonError::into_inner`.

**Tests** (one run each, in the foreground)
- `cargo test -p pitwall-work --test e808b_move_in_write` ended with `test result: ok. 8 passed; 0 failed` (0.23 s).
- `cargo test -p pitwall-work e808b_` ran the 7 unit tests in `move_in_write::tests`. It ended with `test result: ok. 7 passed; 0 failed` (0.46 s).
- I did not run the gate, `fmt` or `clippy`.

**Experiments in /tmp** (scratch folders, removed afterwards; nothing in the card folder was touched)
- `git update-ref -d refs/pitwall/move/x/head` in a fresh repository exits 0 (git 2.54). So a ref that is not there does not log a warning on every cancel.
- I made a tree with a folder of mode 0500 that holds a file. Removing it with `unlink`/`rmdir` (Python's `shutil.rmtree`, which works like `remove_dir_all`) fails with `Permission denied`. This is the basis of finding 1.

**Counts:** 0 blocker, 1 major, 6 minor.

## What holds

- **The path of a write.**
  - The file name from the app is compared as text with the names in the stored manifest. Only the manifest's own `file.name` is joined to the folder (`:173-177`, `:188`). E808a step 2 already limits those names to the five package files, each at most once.
  - The folder is built from a `move_id` that passed `is_valid_id` (`:147`).
  - An existing file is opened with `O_APPEND | O_NOFOLLOW` and must be a regular file. A new file is made with `create_new` (`O_EXCL`), `O_NOFOLLOW` and mode 0600. A link, a dangling link or a folder at the name is refused.
  - `create_new` does not make parents, so a write never makes the folder again after a cancel.
  - `e808b_write_unknown_file` checks `../repo.bundle`, `unpacked/x`, `lost.json` and an empty name.
- **The checks, before any byte is written.**
  - The order is: `NOT_FOUND` for no move; `NOT_OPEN` (row not open, side `out`, or an open `move_in` intent of the workspace); `NOT_FOUND` for a file not in the manifest; `INVALID_ARGUMENT` for `data` above `MOVE_CHUNK_BYTES`; then `offset.checked_add(size)` against the size in the manifest.
  - `NOT_OPEN` comes before the file check, which differs from the order listed on the card. The answer is a refusal either way, and this order does not reveal the file names of an `out` row. No change is needed.
  - Writes are bounded by the manifest sizes, and E808a caps their sum at `MOVE_PACKAGE_MAX_BYTES` (`move_in.rs:253-258`).
- **`received`** is the length of the open file on the disk, and there is no counter. If `offset` is not that length, nothing is written and the answer is `written` false.
  - If a write or the `fsync` fails, the file is cut back to `offset`. If the cut also fails, that is logged.
  - A crash in the middle of a chunk leaves a correct prefix of the chunk at the right place.
- **Two writes of one move.**
  - `move_lock` is one `std::sync::Mutex` per move folder. It is taken only on a blocking thread and never across an await. The row, the intent, the length and the append are all done under it.
  - `e808b_writes_at_once_append_once` holds that lock from another thread, starts 8 identical writes, shows that none finishes, then releases the lock and expects exactly one append. This test would fail without the lock.
- **A write and a cancel.**
  - `drop_move` removes the folder and ends the row under the same `move_lock`. A write either finishes before the folder goes, or reads the row as cancelled and answers `NOT_OPEN`.
  - The locks are always taken in one order: the line, then `move_lock`, then the store. Nothing takes the store and then `move_lock`, so there is no deadlock.
- **The cancel.**
  - It takes the workspace line, then reads the row again. `Cancelled` answers done, and `Finished` answers `FINISHED`.
  - An open intent at step 5 or later answers `PAST_CANCEL` before anything is removed, the ref included.
  - Otherwise it removes only `refs/pitwall/move/<valid id>/head` (git with an argument list and `TOOL_TIMEOUT`) and `state/moves/<valid id>/`. `remove_dir_all` removes a link as a link and follows none.
  - The project, the checkpoint refs and the branch stay.
  - It runs as its own task (`move_task`), so a client that goes away does not cut it in half.
  - If the folder is already gone, that is not an error, so a cancel that stopped half-way can run again.
- **Logs and texts.**
  - Log lines name the move, the file (a manifest name), the offset and the size. The data is never logged.
  - Client texts are fixed. An `io::Error` carries no path, and git output only goes to the log.
- **Blocking work.** All disk work in this card runs in `spawn_blocking`. Store calls on the async side are the short synchronous closures that the rest of the engine uses.
- **The intent of a failed finish.** The E809a acceptance test `e809a_damaged_file_sent_again` writes again after a failure at step 1, so E809a must close the intent before step 5. The `NOT_OPEN` check therefore does not trap a resend.

## Findings

### 1. major: a cancel cannot remove a move whose pack had a closed folder, and then no new move of that workspace can open

- **File:** `engine/work/src/move_in_write.rs:125-132` (`remove_folder`), used at `:254`
- **Evidence:**
  - After a successful unpack, the pack reader gives every folder the mode stored in the pack (`move_pack.rs:466-469`, `mode & 0o777`). A pack can therefore leave `unpacked/<pack>/x` at 0500 or 0000. A hostile source can do this on purpose, and an honest worktree can hold a read-only folder.
  - The unpack is step 2 of `move_in_finish`. A failure after it and before step 5 leaves `unpacked/` in place ("leaves the move open and nothing else"). Such failures include `rows.json` refused as damaged, a clone that fails, and `ORIGIN_LACKS` at step 4, whose text tells the owner to cancel.
  - The cancel then calls `remove_dir_all`. It cannot unlink entries inside a folder without write permission, so it fails with `EACCES` (the experiment above).
  - The cancel answers `INTERNAL` and the row stays open. Every retry fails the same way.
  - `move_in_begin`'s stale cancel (`move_in.rs:932-938`) passes that error on. So no new move of that workspace can open on this host either.
  - The only way out is a terminal. `move_pack::discard` opens closed folders for exactly this reason (E805 check, minor 7), but the cancel does not.
- **Smallest fix:**
  - In `remove_folder`, before `remove_dir_all`, walk the tree with `symlink_metadata` (follow no link) and set every real folder to 0700, parents first. Then remove it.
  - Add a unit test: a move folder with `unpacked/worktree.pack/closed` at 0500 and one at 0000, each holding a file. The cancel should remove everything.
  - Make the helper `pub(crate)`. E809a (removing `unpacked/` again on a resend) and E809b (step 14) remove the same tree and need it too.

### 2. minor: the row is ended before the intent is closed, so a half-failed cancel cannot be finished by running it again

- **File:** `engine/work/src/move_in_write.rs:258-264`, with `:223` and `:167`
- **Evidence:**
  - `end_move(Cancelled)` and `close_intent` are two separate statements.
  - If `close_intent` fails, the row is `cancelled` but the intent `move_in` of the workspace (step 1-4) stays open.
  - A second cancel returns at `Cancelled => return Ok(())` and never closes that intent.
  - A new move of that workspace then opens. Every `move_write` to it answers `NOT_OPEN` (`:167`), and `move_in_begin` answers `FINISHING`.
  - The ways out are an engine restart (7.10 closes the intent) or a cancel of the new move.
- **Smallest fix:**
  - In the same closure, close the intent first and end the row last. Then a failure leaves the row open, and the cancel can simply run again.
  - Optionally, have the cancel refuse when any open `move_in` intent of the workspace is at step 5 or later (the highest step), instead of looking only at the first one found.

### 3. minor: a manifest that does not decode stops the cancel, although the ref removal is meant to be best-effort

- **File:** `engine/work/src/move_in_write.rs:275` (`manifest_of(row)?` in `remove_move_ref`)
- **Evidence:**
  - The decode error returns before `drop_move`, so a row with a damaged manifest can never be cancelled.
  - `move_write` and `move_in_begin` also fail on that row. The move is stuck until someone edits the store.
  - Only a damaged store reaches this. But the cancel is the owner's only way out, and the ref is described as best-effort.
- **Smallest fix:** on a decode error, log it and remove the ref only in `row.project_id` and in the workspace's project. Then go on to `drop_move`.

### 4. minor (crosses into E809a): a write and a running finish are not excluded from each other

- **File:** `engine/work/src/move_in_write.rs:164-191`
- **Evidence:**
  - The finish takes the workspace line (E809a trap) but not `move_lock`, which is private to this file.
  - A write that passed the intent check before the finish opened its intent still appends.
  - A complete file accepts no more bytes, and step 1 refuses an incomplete package. So the only remaining window is this: the finish reads the last file as complete and hashes it, then that write's `fsync` fails and `append` cuts the file back (`:115-118`). The finish then reads a short file, typically "the package is damaged".
  - The app does not send the finish before the write has answered, so this needs a disk error as well.
- **Smallest fix:** make `move_lock` `pub(crate)`. Add one line to E809a's traps: after writing step 1 to the intent, take and drop `move_lock(move_folder)` once, before reading the lengths.

### 5. minor: "a file at its size was always synced" is not true after an engine crash

- **File:** `engine/work/src/move_in_write.rs:79-81`, `:102-104`
- **Evidence:**
  - A crash between `write_all` and `sync_all` of the last chunk leaves the file at its full size without an `fsync`.
  - After the restart, `received` equals the size, so the app sends nothing more for that file. An empty write returns before any `fsync`.
  - A power cut before the OS flushes the file can then lose its tail. The hashes of finish step 1 catch this (the file is cut to 0 and sent again), so nothing is lost.
- **Smallest fix:** reword the comment to "a file that this call completes gets `fsync`", or let E809a sync each file before hashing it.

### 6. minor: no test shows that a write waiting for a cancel is refused afterwards

- **File:** `engine/work/src/move_in_write.rs:7-11` (the module doc claims it), tests `:480-603`
- **Evidence:**
  - The lock test covers a write against another write only.
  - Moving the row read out from under `move_lock` would pass every test, but a write could then append to a move that was just cancelled. It would fail on the missing folder rather than writing elsewhere, but it would answer `INTERNAL` instead of `NOT_OPEN`.
- **Smallest fix:** a unit test in the style of `e808b_writes_at_once_append_once`:
  - hold the move's lock;
  - start one write;
  - end the row as `cancelled` in the store;
  - release the lock;
  - expect `NOT_OPEN`, and the file length unchanged.

### 7. minor (for the lead, not in this diff): `delete_workspace` drops the line from the map while it holds it, which splits the line that note 2 depends on

- **File:** `engine/work/src/archive.rs:1264-1266` (in `delete_from`, under the line taken at `:1204`)
- **Evidence:**
  - A finish or a cancel that was waiting on the old `Arc` goes on with it.
  - A later caller gets a new `Arc` from `or_default()`. The two then run at the same time.
  - On a target this needs a "Remove the old copy" of a `MOVED` workspace, a move back into it, and a cancel, all at once.
- **Smallest fix:** a lead decision. Either keep the entry (it is a few bytes for each workspace), or remove it only when `Arc::strong_count` is 2 (the map's copy and the holder's).

## The builder's notes

**Note 1: "the cancel removes the move ref in every project the move could have used, best-effort."** Sound, with two caveats.
- **The set of projects is complete for 7.7.** It holds:
  - the project of the workspace row here (`MOVED`, D7);
  - the chosen `project_id`;
  - every `GIT` project with the same normalized origin, which covers a clone;
  - with no origin, every origin-less `GIT` project, which covers the project made from the bundle.
- **The cancel reads the row again under the line.** So once E809a stores the project ID of step 3 in the row (its trap), `row.project_id` covers that project directly.
- **Deleting elsewhere is harmless.** The ref name holds this move's unique ID, so `update-ref -d` in another project removes nothing else, and a missing ref exits 0.
- **Caveat 1: it differs from the contract.** 7.9 says the ref "is removed". Here a git failure is logged and the cancel still answers done. A ref left behind holds only objects until `git gc`, and no later move reuses its name. I would accept it, but the lead should say so in the contract.
- **Caveat 2: it is not best-effort everywhere.** A manifest that does not decode stops the whole cancel (finding 3).
- **Cost.** Each project is one git call of up to `TOOL_TIMEOUT`, and they run under the line. That is fine at the scale of one host.

**Note 2: "the cancel is safe against a running finish only if E809a takes the same workspace line."** Correct and necessary, and the lead has added it to E809a's traps (`e2ef4f1b`).
- **What goes wrong without it.** The finish could write step 5 between the cancel's look at the step (`:227-230`) and its removal. The cancel would then remove the package and end the row while a `MOVING` row is being built.
- **What E809a must also do for the guard to hold:**
  - Hold the line from before it opens or advances the intent, through the write of step 5.
  - Read the move row again under the line and answer `NOT_OPEN` if a cancel ran first. Otherwise it reaches step 1 on a cancelled move and answers `NOT_COMPLETE`. That is harmless but the wrong text.
  - Take the line in `go_on` at a start as well.
  - Never call `move_cancel_in` while holding the line. The tokio mutex is not reentrant (the new doc comment says so).
- **What the line does not cover:**
  - A write does not take the line, so a write against a finish is guarded only by the intent check (finding 4).
  - `delete_workspace` can split the line (finding 7).
  - With the finish holding the line for its whole run, a cancel, or a new `move_in_begin` that cancels a stale move, waits until that finish ends, up to a clone's `CLONE_TIMEOUT`. The app should expect a slow answer there.
