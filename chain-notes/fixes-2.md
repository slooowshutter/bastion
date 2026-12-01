# fixes-2 The last fixes of the second code check (round 7, the lead's Opus writer)

## Done

1. **`chats/hub_approval.rs`, findings 1, 8, 9, 10, and its sides of 2 and 11**
   - **8:** the static `WAITING` map is gone. The questions that wait are now in `Inner::questions` (`hub_approval::Questions`, `engine.rs`). `ask` holds a drop guard (`Asking`). If the task of `ask` is dropped while its question still waits, the guard takes the waiter and spawns `close(CANCELLED, AGENT)`, so a late answer finds nothing.
   - **1:** `write_question` takes the chat lock, then checks that a turn is open and not interrupted. Only then does it insert the waiter and record the note, all under that one lock. With no such turn it writes nothing, and `ask` returns `Ended`.
     - The decoder side is in `notes_events::note_hub_approval`: it sends `REQUIRES_ACTION`, and records the approval, only when a turn is open.
   - **9:** `answer_engine_question` now works in this order, all under the chat lock:
     1. Check that the question is still pending, and take the waiter.
     2. Write "Always", if that was the answer.
     3. Record the note and hand the answer over.
   - **10:** if the answer was taken but could not be handed over (`None`), the agent gets the reply "Bastion could not ask the owner. The tool did not run.", and the question is closed if it is still pending. `Ended` now means only a real end of the call.
   - **11:** the `select!` in `ask` is `biased`, and `guard.ended()` comes first. After `Asked::Run`, `hub_call_steps` checks the new `CallGuard::is_ended()`; if the call ended, the tool does not run.
   - **2:** `ask` already waited for the answer when the timer lost the waiter. That is kept.
2. **Placement**
   - `hub_approval` and `nested_run` moved from `claude/decode.rs` into `notes_events.rs`. They come with the new `NoteState::add_approval`, and `input_json_of` moved with them.
   - The Claude version stays 4, and the comment now has its "4:" line.
   - **I did not raise the Codex and ACP `DECODER_VERSION`:** `s5e_seam.rs:151-152` checks that both are 1, and both decoders are still `not_built` stubs.
   - The doc comment of `ToolMemory::remove_server` now says what the code does.
3. **`oauth.rs` and item 23**
   - Every log line of an `OAuthError` or `HttpError` in `oauth.rs` now uses `%error`, which is the fixed text.
   - The `TokenFailed` and `RegistrationFailed` causes from `post_form` and `register_client` are now fixed texts. Before, they held a `{error:?}` or an `at_of` URL.
   - New `Store::insert_chat_with(chat, parent, capabilities)` in `store/src/subagents.rs`, as one transaction. `create_chat` uses it.
4. **E419's open points**
   - `launch` now checks `chats_stopping()` under the lock of the servers' entries. `stop_agents` sets that flag before it halts the servers under the same lock, so a launch that comes after the stop starts nothing.
   - All the `#[allow(dead_code)]` lines that named a part 4 card are gone. Clippy shows none of them was dead. This covers the three E419 lines, plus `engine.rs` and `hub_calls.rs`.
5. **Not asked for, but needed for the gate (please check):** `work/src/secrets.rs`. A write now reads the file first, and refuses with `Corrupt` if the file no longer parses.
   - Why: E419 opens the store at the start (21.4). Because of that, `e410_corrupt_secrets_refuse_writes` (it writes a broken file after the start) failed 4 times out of 5 for me.
   - With this change it passed 4 times out of 4. No test was changed.

## New tests

Each of these fails on the old code; I checked by putting the old code back:
- `e411_no_open_turn_asks_nothing` (finding 1): the old code gave "Nobody answered…".
- `e411_dropped_call_closes_its_question` (finding 8): no resolution came within PATIENCE.
- `e410_no_server_starts_after_the_stop`: the echo log grew after the stop.
- `oauth::tests::e408_refused_endpoints_name_no_url_in_the_cause`: on the old code the cause holds the host. I read this; I did not run it on the old code.
- `subagents::tests::e414_insert_chat_with_is_one_transaction`: a trigger makes the write of the capabilities fail, and the test checks that no chat row is left.
- `e411_note_hub_approval_with_no_turn_does_not_wait`: the old decoder always sent `REQUIRES_ACTION`.

## Not done
- No test for 9, 10 and 11. They are races, or they need a journal write that fails, and I could not hold either one in a test.
- The engine log itself is not captured in any test. There is no `tracing-subscriber` among the dev dependencies, so the URL fix is tested through the error causes only.

## Not sure
- After the start task skips its launches, the snapshot can still show `CONNECTING` for an enabled server, because nothing publishes `OFF`. The engine is stopping at that point.
- A question asked in a turn that the owner interrupted now ends with no card. I took "interrupted" as "the owner stopped the turn" (5.3).

## Gate
`cargo clippy --workspace --all-targets -- -D warnings`: clean. Each prefix from `e401_` to `e420_`, plus `e34_ e35_ e37_ e40_ e46_ s5e_`: 608 passed, 0 failed. `scripts/gate.sh --rust`:
```
ok    cargo fmt                            1s
ok    cargo clippy                         0s
ok    cargo test                         624s
ok    conformance on bastiond             50s
skip  rust licenses: cargo-deny is a tool of the lead
--- gate: 676s, left out: E417 E418 E419
GATE PASSED
```
