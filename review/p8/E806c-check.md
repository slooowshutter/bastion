# Check of card E806c (the source of a move, the end: move_read, move_out_finish, move_cancel on the source, the start rules of move_out)

## What I checked

**The commits**
- The builder's work is commit `32f6d71d`. It changed one file, `engine/work/src/move_out_end.rs` (+499/-13), which is in "You may change".
- `168a591d` is the lead's change to one assertion of `e806c_start_keeps_move_intents_and_skips_moving_in_chats`.

**Rules of the card**
- No `not_built("E806c")` is left.
- No `Cargo.toml` or lock file changed, and there is no new dependency.
- No signature, type or existing doc comment changed. The builder only added a paragraph to the module doc (lines 5-9).
- No `unwrap` on input. No `expect` outside the tests.
- No dropped error: each failure at a start or in `go_on` is logged with its cause.
- Every `std::fs` call runs in `spawn_blocking`.
- The std store lock is never held across an await. The only lock held across an await is the async `archive_line`.

**Tests**
- `cargo test -p pitwall-work --test e806c_move_out_end` ended with `test result: ok. 11 passed; 0 failed` (4.07 s).
- `cargo test -p pitwall-work e806c_` ran the 6 unit tests in `move_out_end::tests`, all `ok` (3.27 s).
- I did not run the gate.

**Counts:** 0 blocker, 0 major, 7 minor.

## What holds

**Locks**
- There is no deadlock. `move_read` and `move_out_finish` take the workspace's line only around their own steps and call nothing that takes it again.
- `move_cancel_out` and `intent_at_start` call `move_out_back` without holding the line.
- No caller holds the line around `move_read`, `move_out_finish` or `move_out_back`. I checked every `archive_line(` and every caller.
- A cancel and a finish of one move run one after the other:
  - The finish writes intent step 6 under the line, before `MOVED`.
  - `back_in_line` refuses `FINISHED` for step 6 or more, or for a finished row.
  - So once the finish began, two live copies cannot happen.
  - A cancel that runs first leaves the row `cancelled`, and the finish then answers `NOT_PREPARED`.

**`move_read`**
- The move ID must pass `is_valid_id` before any path is built.
- The file name is compared as text with the stored manifest. Only the manifest's name is joined to the path, so `lost.json`, `../x` and `""` all answer `NOT_FOUND`.
- A row of the side `in`, an open row with an empty manifest, and a cancelled or finished row answer `NOT_PREPARED`.
- An `offset` at or past the end, including `u64::MAX`, gives empty data before any seek.
- The log line names the move, file, offset and size, never the data.

**`move_out_finish`**
- It re-reads the row under the line.
- The order is: step 6, then `MOVED` with `moved_to_host_id` set to the row's target, `moved_ms` set, and `move_id`, step and error cleared, then publish, then the folder emptied except `lost.json`, then the row `finished` (manifest kept), then the intent closed.
- Each step can run again, and a crash at any point is picked up by `go_on` or by a resend.
- The worktree is not touched.
- A link in the folder is removed as a link (`DirEntry::file_type`, then std `remove_dir_all`, which follows no link).

**Start rules (7.10)**
- Steps 0 to 4 call `move_out_back` when an open `out` row exists. With no open row (step 1 before the row, or a way back that stopped before it closed the intent) the intent is closed. Since `back_in_line` writes `READY` before it cancels the row, no row means the workspace is not `MOVING`.
- Step 5 answers `None`.
- Step 6 or more answers the intent. `go_on` then runs the finish beside the start and logs a failure, leaving the intent open.
- Nothing else is removed at a start.

**The unit tests** cover each case the card asks for:
- a read of a row of the side `in`;
- a read of an open row with an empty manifest;
- a cancel of a cancelled row;
- the start rule at steps 2 and 3 (plus 5, 6, and 1 with no row);
- a finish whose folder is already gone.

## Findings

### 1. minor: `move_read` can read past the manifest's size, and follows a link at the file name

- **File:** `engine/work/src/move_out_end.rs:73-87`, `:145-147`
- **Evidence:**
  - `read_chunk` limits the read by `file.metadata()?.len()`, the length on disk, not by `file.bytes` of the stored manifest.
  - `File::open` follows a link at the last part of the path.
  - The engine writes the package itself into a 0700 folder, so this needs something else to write there. If a package file were longer than its manifest entry, the source would send bytes beyond it. The target refuses them (`INVALID_ARGUMENT`, 7.6), and the app is stuck until a cancel. If `repo.bundle` were a link, the read would leave the package.
  - No source work is lost.
- **Smallest fix:**
  - Pass `file.bytes` into `read_chunk` and use `let length = file.metadata()?.len().min(bytes);`.
  - Open with `OpenOptions::new().read(true).custom_flags(rustix::fs::OFlags::NOFOLLOW.bits() as i32)`, as `move_pack.rs:696` does, and refuse a file that is not a regular file.

### 2. minor: `move_read` still serves a move whose finish began

- **File:** `engine/work/src/move_out_end.rs:131-134`
- **Evidence:**
  - `is_prepared` only checks that the row is `Open` and has a manifest.
  - A finish that wrote `MOVED`, then failed to empty the folder, leaves the row open with intent step 6. Reads then still answer: a file that is still there is served, and a removed one gives `INTERNAL`.
  - The doc of `move_read` lists the cases for "not prepared", and a finish that began is arguably one of them.
  - This is harmless, because the target is `READY` already.
- **Smallest fix:** also answer `NOT_PREPARED` unless the workspace is `MOVING` with `move_id == row.move_id`. The finish already reads the workspace this way at `:187`.

### 3. minor: at step 5, a start keeps an intent whose move is no longer open

- **File:** `engine/work/src/move_out_end.rs:248`
- **Evidence:**
  - `back_in_line` cancels the row and then closes the intents, in separate store calls.
  - A crash between the two leaves the workspace `READY`, the row `cancelled`, and the intent open at 5.
  - `PREPARED => None` keeps that intent open at every start, until the next prepare closes it (`move_out.rs:327-330`). Nothing gets stuck, but the start does not clean it up.
- **Smallest fix:** at step 5, when `open_move_of(id, Out)` is `None`, close the intent, as the arm for steps 1 to 4 does at `:263-267`.

### 4. minor: an emptying of the folder that keeps failing leaves `MOVED` with an open row

- **File:** `engine/work/src/move_out_end.rs:207-218`
- **Evidence:**
  - When `empty_but_lost` fails (for example `EACCES` or `EBUSY` on a file of the package), the finish answers `INTERNAL` after `MOVED` was written and published. The row stays `open` and the intent stays at 6.
  - A resend or a start tries again, which is correct.
  - But while the error lasts, `finished_move_of` finds no finished row. "Remove the old copy" (E809d, 7.12) needs that row, so it cannot run.
  - This follows the order of 7.8, where the folder is removed before the row is finished. `back_in_line` does the opposite: it logs and goes on (`move_out.rs:514-523`).
- **Smallest fix:** none needed for this card. If the lead wants it: log the error, finish the row and close the intent anyway, then answer the error, as `back_in_line` does. The leftover files would only count in `doctor`.

### 5. minor (for the lead): two given doc comments disagree on a finish of a finished move

- **File:** `engine/work/src/move_out_end.rs:25` (the doc of `FINISHED`) and `:165` (the doc of `move_out_finish`)
- **Evidence:**
  - The doc of `FINISHED` says it is the text of "a cancel or a finish of a move that finished here".
  - The doc of `move_out_finish` and `e806c_finish_moved_frees_ports` (`again == moved`) say a finished move answers the workspace as it is.
  - The builder followed the test and the method's doc, which is right.
- **Smallest fix:** in the doc of `FINISHED`, change "of a cancel or a finish" to "of a cancel".

### 6. minor (for the lead): stale `dead_code` allow on `move_out_back`

- **File:** `engine/work/src/move_out.rs:483-484`
- **Evidence:** `// Called by the card E806c once it is built.` and `#[allow(dead_code)]` are no longer true. The function is called at `move_out_end.rs:233` and `:252`. `move_out.rs` is not the builder's file.
- **Smallest fix:** remove both lines.

### 7. minor: two refusal paths of the finish have no test

- **File:** `engine/work/src/move_out_end.rs:187-195`
- **Evidence:**
  - No test reaches the `NOT_PREPARED` refusal for a prepared row whose workspace is neither `MOVING` with this move nor `MOVED`.
  - No test reaches the case where the finish opens a fresh intent because none is open.
  - Both are defensive branches, and the code reads correctly.
- **Smallest fix:** in `move_out_end::tests`, add one test that writes the workspace `READY` under a prepared row, then expects `NOT_PREPARED`, intent step 5 unchanged, and the folder untouched.
