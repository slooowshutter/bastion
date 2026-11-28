# Check of card E806a (the source of a move: preview, prepare, the way back, the store of `move`)

Work: commit `924cfba6` (builder). The two later commits (`b5caa1aa`, `674cbec3`) are the lead's test fix and its `cargo fmt`. The builder changed two files, `engine/work/src/move_out.rs` (+640) and `engine/store/src/moves.rs` (+358), both in "You may change". No acceptance test changed by the builder. No new dependency (`rustix`, `serde_json` were already deps; `tempfile` is a dev-dep). No `not_built("E806a")` left. No `unwrap`/`expect` outside the tests. The skeleton's signatures, types and constants are unchanged. The doc comments of the store are unchanged. Two doc comments of `move_out.rs` got an added paragraph (finding 8).

Tests:
- `cargo test -p bastion-work --test e806a_move_out` → `test result: ok. 11 passed; 0 failed` (3.96 s).
- `cargo test -p bastion-store e806a_` → 6 passed (`moves::tests::e806a_*`). I ran it twice: the second, cached run was only to filter the output, because the first run's tail showed only the empty test binaries.
- The three unit tests in `move_out.rs` are in the library tests of `bastion-work`, which neither allowed command runs. I checked them by hand: `e806a_disk_at_the_limit`, `e806a_disk_text_rounds_up`, `e806a_shared_folder_follows_no_link`. Their arithmetic matches the code.
- No gate.

Counts: 0 blocker, 1 major, 10 minor.

What holds:
- Prepare takes the archive line for the whole command. The "prepared" answer comes before any refusal and changes nothing.
- The refusals run before step 1.
- Steps 1 to 5 follow 7.3. Step 1 writes the row, `MOVING`, `MOVE_OUT`, `move_id` and `moved_to_host_id` in one store call, then publishes, then `stop_chats_of`. Step 2 closes the terminals. Step 3 is `BEFORE_MOVE` plus `keep_index`, with failures mapped to `CHECKPOINT_FAILED`. Step 4 passes on E806b's texts. Step 5 is the manifest.
- Every failure after the intent goes through `back_in_line`. That function:
  - removes the folder only for a UUID;
  - sets `READY` and clears step, error, `move_id` and `moved_to_host_id`;
  - cancels the row and closes the intents;
  - leaves the chats stopped.
- Nothing writes the owner's worktree, index or branch. Every `status` call uses `--no-optional-locks`, and the checkpoint uses the scratch index (`e806a_flagged_file_in_checkpoint`).
- Walks, `statvfs` and folder removal run in `spawn_blocking`.
- The store matches 10.1. It has the unique index `move_open` (→ `Exists`), the three states, a first end that holds, `Refused` for a manifest on a row that is not open, `Invalid` for times above `i64::MAX`, and the JSON `include_shared` column. All tests the card asks for are there.

## Findings

### 1. major: a prompt queued during the measure gets through the `QUEUED` refusal, so the move carries a queue that the target drops

- File: `engine/work/src/move_out.rs:298-300`, then `:301-319` (measure, disk, arguments), then step 1 at `:387-398`.
- Evidence:
  - `queued_chats_of` is read once, before `free_bytes`, `too_large_bytes` and `measure`. `measure` runs `lost_of` (ls-tree, status, `ls-files --eol` over every untracked file, `changed_by_filters`), a second `git status`, `rev-list --disk-usage` over the history and the chats walk. That takes seconds on a normal repository, and up to `TOOL_TIMEOUT` per command on a large one.
  - During all that time the workspace is `READY`. A `send_prompt` to a chat whose turn runs (the phone, another app, an agent as `cli`) is accepted and queued (CONTRACTS-3.md 7.3: "from then on the engine owns it").
  - Step 1 then stops the chats, and `owner_stop` keeps the queue (`chats.rs:3326ff`).
  - 7.3 promises "their queues are empty (the refusal above)", and 8.6 explains why the refusal exists. On the target, 7.8 step 8 removes the `chat_prompt` rows. The accepted prompt never runs anywhere, and the owner is not told. Its text survives only as a `prompt` note in the journal.
- Smallest fix: read `queued_chats_of(&id)` again right before `open_intent` (after the `BAD_TARGET` check) and refuse with `QUEUED`. That keeps the 7.3 order for which error comes first, and shrinks the window to the few synchronous calls before step 1 writes `MOVING` (after which `send_prompt` is refused, 7.12). Reading the queue from the store (`accepted_chat_prompts`, which CONTRACTS-3.md 7.4 calls the queue) would be stricter still. Re-read the workspace at the same place (finding 4).

### 2. minor: a kill between `open_intent` and the row of step 1 leaves an open `move_out` intent that names no move, and a later prepare does not close it

- File: `move_out.rs:327` (intent opened at step 0), `:372` (`step(1)`), `:393-396` (row and workspace). See also `:320-325`.
- Evidence:
  - The intent is opened at step 0, then step 1 is written, then the crash point, then the row and `MOVING`, each in a separate store call. A kill in between leaves a `READY` workspace, an intent `move_out` at step 0 or 1, no `move` row and an empty `Workspace.move_id`.
  - `move_out_back(move_id)` cannot be called for it: there is no ID to find. E806c's `intent_at_start` says "A failure ... leaves the intent open".
  - The next prepare cancels only a stale open row (`:322`), not a stale intent. The workspace then has two open `move_out` intents. Anything that finds "the" intent by kind and subject (as `open_intent_of` in `archive.rs` does, oldest first) acts on the stale one: a finish that sets step 6 on it, or a start that sends the stale step 1 to `move_out_back` with the new prepared `move_id`.
  - `archive_now` writes `open_intent` and step 1 in one store call.
- Smallest fix: after the refusals, close every open `move_out` intent of the (`READY`) workspace before opening the new one, alongside the stale-row cleanup at `:320-325`. Alternatively, open the intent and set step 1 in one store call, and tell E806c (the lead) that a step-1 intent with no row and a `READY` workspace is simply closed at a start.

### 3. minor: step 5 writes the intent step before the manifest, as two autocommit statements; a kill between them strands a `MOVING` workspace that "Go on" cannot continue

- File: `move_out.rs:434-438`.
- Evidence:
  - `set_intent_step(intent, 5)` and `set_move_manifest` are two separate statements. `Engine::store` takes no transaction, and the store exposes none to this crate.
  - After a kill between them, 7.10 / E806c "at step 5: stays prepared" keeps `MOVING`. But the row has no manifest, so:
    - `prepared_manifest` answers `None`, and a resend of prepare is refused with `this workspace is moving`;
    - `move_read` and `move_out_finish` answer `NOT_PREPARED`.
  - Only `move_cancel` frees it. The window is microseconds, so it is minor.
- Smallest fix: store the manifest first, then write step 5. A kill between them then leaves step 4 with a manifest, which a start sends back to `READY` (safe: no answer was ever given).

### 4. minor: step 1 writes a workspace read before the measure, which can revert a change made meanwhile

- File: `move_out.rs:296` (snapshot from `archivable`), `:387-396` (`update_workspace`).
- Evidence: `update_workspace` writes `name`, `branch`, `port_base` and `setup_terminal_id` from that snapshot (`store/src/workspaces.rs:222-245`). Only archive, restore, delete and move take the archive line. A change by another command during the measure (seconds, finding 1), such as a setup terminal or a port block, is overwritten. The archive has the same pattern with a shorter window.
- Smallest fix: `let mut workspace = self.workspace(&id)?;` right before step 1, together with the queue re-check of finding 1, and refuse if it is no longer `READY`.

### 5. minor: when the package folder cannot be removed, the way back stops before `READY` and leaves `MOVING` with no error

- File: `move_out.rs:493-500` (removal with `?`), then `:501-518`.
- Evidence:
  - `back_in_line` removes the folder first and returns on an I/O error. The workspace stays `MOVING`/`MOVE_OUT` with `error` empty, the row stays open and the intent stays open.
  - `move_out_prepare` only logs this (`:331-333`) and answers the original error. The app sees a `MOVING` workspace with nothing to explain it. A resend of prepare answers `this workspace is moving`.
  - Only `move_cancel` or a restart retries, and both hit the same disk error.
  - A leftover folder with a cancelled row is harmless: doctor fails only for a folder with no row (7.10), and the next prepare uses a new `move_id`.
- Smallest fix: on a removal error, log it with its cause and go on to `READY`, the row and the intents. Answer the error afterwards. Or at least set `workspace.error` when staying in `MOVING`.

### 6. minor (contract question): the `DISK` check of prepare does not count `full_bundle` or `include_shared`

- File: `move_out.rs:307-309`.
- Evidence:
  - `thin` is `!origin_url.is_empty()` and ignores `ask.full_bundle`. E806b's bundle is thin only when `&& !request.full_bundle` (`move_package.rs:314`).
  - The shared folders of `include_shared` are not added. Both can make the package GB larger than the number checked, up to `MOVE_PACKAGE_MAX_BYTES`.
  - This is the letter of 7.3 ("the `bytes` of a preview made now", and a preview has neither). A package that fills the disk fails at step 4 and goes back to `READY`. Nothing is lost.
- Smallest fix (if the lead agrees): `thin && !ask.full_bundle` in prepare, and add the bytes of `shared_folder()` for each entry of `include_shared`. Otherwise, leave it and note it in 7.3.

### 7. minor: the early disk check counts files that the lost list leaves out, so it can refuse where the contract would not

- File: `move_out.rs:555-573` (`too_large_bytes`), used at `:306`.
- Evidence:
  - It sums every untracked, not-ignored file above `CHECKPOINT_FILE_MAX_BYTES`, including files under `REBUILD_FOLDERS` / `rebuildable` (a `node_modules/` or `target/` that is not ignored). The lost list leaves those out at any depth (CONTRACTS-6.md 7.3), so `measure` does not count them.
  - The doc comment's "at most what `measure` counts" is false there, and the result can be a `DISK` refusal that "the bytes of a preview made now" would not give.
- Smallest fix: skip a record when `rebuilt(path, &project.settings)` is true (the same filter `worktree_files` uses).

### 8. minor: the doc comments now contradict themselves or the code

- File: `move_out.rs:258-267` together with `:286-288`; and `:37`.
- Evidence:
  - The `move_out_prepare` comment still lists the refusals as QUEUED, BAD_TARGET, NOT_SHARED, DISK. A new paragraph below it says the contract order wins.
  - The comment on `DISK` says the number is "`bytes / 10^9`, rounded up". The code (rightly, see note 2 below) rounds `(bytes + MOVE_DISK_SPARE_BYTES) / 10^9` up.
- Smallest fix: rewrite the list in the 7.3 order and drop the added paragraph. Change the `DISK` comment to "(`bytes` + `MOVE_DISK_SPARE_BYTES`) / 10^9, rounded up". This is the builder's own file, so this is allowed. Or the lead does it at merge.

### 9. minor: no test proves the parts of "back to `READY`" that matter most, or the `moved_to_host_id` trap

- File: `engine/work/tests/e806a_move_out.rs:560-597` (lead's test); `move_out.rs` tests `:658-715`.
- Evidence:
  - `e806a_failure_back_to_ready` fails at step 3, before E806b makes the folder. Its "the package folder is removed" (`:592`) is therefore vacuous.
  - No test covers:
    - a step-4 failure (folder made, then removed);
    - `move_out_back` itself (a prepared move with a manifest and a folder; a closed intent; a row that is already cancelled; the `FINISHED` refusal);
    - `moved_to_host_id` being set at step 1 and cleared on the way back, which is the card's trap. `grep moved_to_host_id` in the tests finds nothing.
- Smallest fix: add in-crate tests in `move_out.rs`:
  - (a) Make `<main>/data` a link and prepare with `include_shared ["data"]`. E806b's `shared_entries` gives `CannotTravel` after `make_folder`. Assert that the folder is gone, the row is `cancelled`, the intent is closed, the state is `READY`, and `moved_to_host_id` and `move_id` are empty.
  - (b) After a successful prepare, assert the stored `moved_to_host_id == target`. Then call `move_out_back(move_id)`, assert the same as in (a), call it again (no error), and check that a finished row answers `FINISHED`.

### 10. minor (outside the card's sections, for the lead): links left out of `worktree.pack` are not listed in `stays`

- File: `move_out.rs:239-249`.
- Evidence:
  - 7.5 (lead, second review of E805) says a link in `chats.pack` / `worktree.pack` "is left out ... and stays in the old copy (`preview_move` lists it in `stays`)". A link under `.context/` is not a lost entry (`.context/` is left out of `IGNORED`), so the preview never shows it.
  - `LostWhy` has no kind for it, and the card and the doc comment of `preview_move` say `stays` holds `IGNORED` and `NESTED_REPO` only. So the builder followed what it was given.
- Smallest fix: the lead decides the kind (for example `IGNORED` with the link's path), then adds a line in the card or in E806b. Not this builder's to change.

### 11. minor (builder's note 3, for the lead): `lost_of` reads every untracked file whole, so a preview or prepare of a workspace with a very large file answers `LOOK_FAILED` after `TOOL_TIMEOUT`

- File: `archive.rs:327-330` (not in this card); used through `move_out.rs:532`.
- Evidence:
  - `git ls-files --cached --others --eol` reads each untracked file through to its end to compute the `w/` attributes (git's `get_wt_convert_stats_ascii` reads it in 1 KB blocks).
  - A file of hundreds of GB (or a slow volume) runs past `TOOL_TIMEOUT` (120 s). `preview_move` and `preview_archive` then answer "git could not read the workspace". A prepare that passes the early disk check (enough free space) does the same, instead of reaching step 4's `the package is larger than 4 GB`. Nothing is lost.
  - The builder's early `too_large_bytes` check is the right local workaround for `e806a_source_disk_refused`. It reads metadata only.
- Smallest fix (lead, `archive.rs`/`lost.rs`): run `--eol` on `--cached` only, or leave out untracked paths above `CHECKPOINT_FILE_MAX_BYTES` from that command (they are `TOO_LARGE` whatever their line endings).

## The builder's notes

1. **Refusal order (archive, QUEUED, DISK, NOT_SHARED, BAD_TARGET): right.** The card says "the order of the refusals is the contract (7.3)" and "where a doc comment and the contract differ, the contract wins". The code follows 7.3, and the builder reported the difference. Only the doc comment is left inconsistent (finding 8). The cost: an invalid `target_host_id` or `include_shared` is now answered after a full measure, and a measure that times out masks it with `LOOK_FAILED`. That is the contract's choice. The acceptance test does not pin the order between the two `INVALID_ARGUMENT` refusals.
2. **DISK text: right.** `n = ceil((bytes + MOVE_DISK_SPARE_BYTES) / 10^9)` is what "this host needs <n> GB free" means: it is the threshold of the comparison. Rounding up guarantees that freeing n GB is enough. The doc comment's "`bytes / 10^9`" would drop the 1 GB spare and could say "needs 0 GB" (finding 8). The unit tests check both sides of the limit and the rounding.
3. **`lost_of` and `ls-files --eol`: right, and real.** It is not in this card's files (finding 11). The early metadata-only check is a sound local guard, apart from the rebuild-folder over-count (finding 7).
