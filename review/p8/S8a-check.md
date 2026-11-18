# S8a check: `git diff 99da5e0d 65b7f571` (CONTRACTS-8.md 15.1 without the skeleton bullet)

Read-only review. Nothing built or run (the gate was running in the folder).

Counts: 0 blocker, 0 major, 3 minor.

## Findings

1. **minor**: the comments point the cards at engine.rs, but no card may change engine.rs.
   - Where: `engine/work/src/engine.rs:1051` (the eight arms) and `engine/work/src/engine.rs:1936-1948` (`move_intent_at_start`, `go_on_move`).
   - Evidence: the arm comment says "Each card of 15.2 puts its function here". The start stub says "The rules are those of the cards E806c (`move_out`) and E809a (`move_in`)". In 15.2, the "May change" lists of E806a/c, E808a/b and E809a/b give only their own files (`move_out.rs`, `move_out_end.rs`, `move_in.rs`, `move_finish.rs`, and so on), never `engine.rs`. 7.10 says the dispatch calls the skeletons `intent_at_start` of `move_out_end.rs` and `move_finish.rs`. So the arms (`move_not_built()`) and the one shared stub must be rewired by the skeleton change (S8b). If they are not, no card can reach its arm or its start rule without breaking its scope. The stubs are fine for S8a because no move can start yet.
   - Smallest fix: change the two comments to say that the skeleton change wires each arm to its card's skeleton function, and the dispatch to the two `intent_at_start` functions by kind. Make sure S8b's checklist includes that.

2. **minor**: existing unit tests changed outside the brief's list.
   - Where: `engine/store/src/lib.rs` `mod tests`, hunks at lines 269-270, 303, 374, 462-463 and 504.
   - Evidence: five pinned values went from 6 to 7, including `StoreError::Newer { found: 99, known: 7 }`. 15.1 allows this ("`SCHEMA_VERSION` 7 and the store tests that pin 6"), but the brief's list of tests that may change names only `s5e_store.rs` for the store. No assertion was weakened: only the number changed. One test name still says "moves to 6" and now asserts 7.
   - Smallest fix: none in code. List these lib.rs tests in the pull request's "changes of tests that exist" next to `s5e_store.rs`.

3. **minor**: the new start behaviour has no test.
   - Where: `engine/work/src/engine.rs:410-420` (dispatch) and `engine/work/src/chats/start.rs:576-586` (the skip of 7.11 step 1).
   - Evidence: before S8, a start closed every intent that was not an archive intent. Now `move_out` and `move_in` intents stay open, and `load_chats` skips the chats of a workspace with an open `move_in` intent at step 6 or later. No `s8_` test, and no test anywhere, covers either one (grep for `MOVE_IN`, `is_move_intent`, `move_intent_at_start` finds only the code). The card tests that will cover them (`e806c_crash_when_prepared_stays`, `e809c_crash_between_old_copy_and_rows`) come much later. Until then a regression back to "close every move intent" (row 11 of section 18) would pass the gate.
   - Smallest fix: one test in `part8_tests`. Open a `move_in` intent at step 6 and a `move_out` intent at step 2 on a workspace that has a chat row, then start the engine. Assert that both intents are still open and the chat is not loaded (a command on it answers "no chat").

## Checked, no finding

- **Guard of 3.2.** `execute_command` reads `is_approver` with `spawn_blocking` (`engine.rs:1500`). It does this before the guard, and the guard runs before the stored results and the running-ID wait, so a stored result of the Mac never reaches a caller that is refused now.
  - `cli` gets "Use the app." It is matched before the approver test, so being a token device does not let it through.
  - Every other non-approver gets "Move a workspace from a Mac.": a keyed phone or Mac (`public_key` set), a revoked device, an unknown device, the empty device ID of `Upper::execute`, a `devices.json` that does not parse, and a join error.
  - A missing `devices.json` is an empty store, so no device is an approver.
  - `preview_move` is open to every device.
  - The token is checked on the local socket too (`token_check`), so a local agent cannot claim the Mac's ID without its token. `cli` is refused on the tailnet.
  - No other path reaches `run`: `execute_from` is the only caller. The hub and `fwd.rs` run no commands.
- **Protocol 1.**
  - `check_command` refuses arms 90-97 with the fixed text.
  - `HostNumbers::start` rewrites the workspaces of each snapshot, including the one after a lag.
  - `rewrite_host_event` covers `workspace_upserted`, the only host event that carries a `Workspace`.
  - `send_result` rewrites at all four call sites, on the owned copy, after the stored or shared result. It covers `workspace`, `checkpoint`, `checkpoints` and `events`.
  - `session_stream` rewrites stored, open and live events.
  - In the schema, `Workspace`, `CheckpointKind` and `CheckpointEvent` appear nowhere else (`SessionReset.pending_approvals` holds approvals only).
  - The four fields are cleared. `MOVED` is kept. `move` is only in a welcome of version 2, and `welcome()` is the only place a welcome is built.
  - The target values (`ARCHIVING`, `ARCHIVE`, `BEFORE_ARCHIVE`) are in the frozen v1 schema.
- **Store.**
  - `0006_part8.sql` is seventh in `MIGRATIONS`, so `SCHEMA_VERSION` is `MIGRATIONS.len()` = 7. A store of version 6 gets the `.v6.bak` backup and one transaction.
  - The new test opens a real version-6 store, reads the defaults, writes and reads back all four columns through both `insert_workspace` and `update_workspace`, and checks the unique open-move index.
  - `WORKSPACE_COLUMNS`, `workspace_of`, `insert_workspace` and `update_workspace` (placeholders ?12-?15 and ?14-?17 match their params) are the only places that read or write a whole workspace. Other SQL on `workspace` touches single columns.
  - The port query still leaves out `ARCHIVED` and `MOVED` only, so `MOVING` holds its block.
- **Scope.** All 16 files are inside 15.1.
  - Changed tests: `e08_conformance.rs` (the welcome is v2; no other Rust test pins `features`), `test_proto_compat.py` (the blob of the frozen v1 file is `4bc9092`, the base of `C7-proto.patch`), `s5e_store.rs`, `A712CompatTests.swift` (its only exhaustive switch on these enums), and finding 2.
  - `limits.rs`: a doc fix only. All 18 names of section 12 are present, and the two "client too" names are in `Limits.swift`.
  - The required parts are present: the 7.12 texts are in `not_archived` (archive, preview_archive and restore are refused in both states; `read_events`, `list_checkpoints` and `session:` do not call it). The checkpoint change covers both places. The helpers are `pub(crate)`. `load_one_chat` is there. All six `s8_` tests are present.
- **AGENTS.md.** No `unwrap` or `expect` outside tests, no blocking call added to an async function, errors are logged or returned with their cause, and no new dependency or `Cargo.toml` change. The `#[allow(dead_code)]` on `load_one_chat` has its reason (E807b).
