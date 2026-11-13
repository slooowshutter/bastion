# S5e The engine seam of part 5: migration 0004, the decoder seam, the notes events, new_session, the kind in the fold
Status: merged
Part: 5   Wave: 0   Writer: lead (OpenCode, Claude Opus 5.5)   Needs: S5p

Goal: the engine holds the seam of part 5 in full (not stubs): the store at version 4, `AnyDecoder` in the session manager, the note rows of the Claude decoder in their own file, `new_session` for a Claude chat, the kind in the usage fold. Every older test passes and a Claude chat behaves as before.

Contract: `CONTRACTS-5.md` (read all of it once; your sections are 3.3, 3.6, 3.7, 4.1, 4.2, 4.4, 5.5, 12.1, 12.3, 21, 22 and the S5 row of 25). `CONTRACTS-3.md` sections 2.2, 5.1, 5.3, 5.6, 6.2, 9, 11. The code you build on: `engine/agent/src/claude/decode.rs`, `engine/agent/src/notes.rs`, `engine/agent/src/usage.rs`, `engine/agent/src/lib.rs`, `engine/store/src/lib.rs`, `engine/store/src/chats.rs`, `engine/store/src/workspaces.rs`, `engine/store/src/usage.rs`, `engine/work/src/chats.rs` and `engine/work/src/chats/`, and how `engine/migrations/0003_part6.sql` was added.

You may change:
- engine/migrations/0004_part5.sql
- engine/agent/src/
- engine/store/src/
- engine/work/src/
- engine/agent/tests/s5e_seam.rs
- engine/store/tests/s5e_store.rs
- engine/work/tests/s5e_new_session.rs

You must not change: a test that exists (if one must change because a type changed, stop and say which and why), `proto/`, `CONTRACTS*.md`, `tasks/`, `scripts/`, a `Cargo.toml`, a lock file, `apple/`.

What to write (real code, not stubs; this is lead code):
1. `engine/migrations/0004_part5.sql` exactly as section 21 (the table `agent`; `chat.capabilities`; `workspace.codex_config_ok`, `opencode_config_ok`, `claude_config_ok`, `nested_reported`), `SCHEMA_VERSION` 4, the row types and their reads and writes in the store for the new columns, and rule 3 of section 21 (a chat row of part 3 gets the capabilities of 3.6 for `claude` at the first start of the engine after the migration). Do not write the registry (`agents.rs`, `upsert_agent`, `remove_agent`, the built-in entries): that is card E56. Test in `s5e_store.rs`: a store at version 3 with a chat moves to 4, keeps the chat, and the chat has the Claude capabilities after the start.
2. `engine/agent/src/decode.rs`, the seam of 3.7: `AgentKind { Claude, Codex, Acp }` (with its text form `claude`, `codex`, `acp`), `decoder_version(kind)` (3, 1, 1), `journaled(kind, source, payload)` (4.2; for `claude` exactly what part 3 does today), `AnyDecoder` with `new`, `from_state`, `state`, `push`. For `Codex` and `Acp`, add the modules `engine/agent/src/codex/` and `engine/agent/src/acp/` with a `decode.rs` each whose `Decoder` has the signatures of CONTRACTS-3.md 5.1 and bodies that call `not_built("E51")` and `not_built("E52")` (the stub helper the repository already uses). `journaled` for those two kinds is also a stub of E51 and E52 only if section 4.2 cannot be written in a few lines; otherwise write it.
3. `engine/agent/src/notes_events.rs`: move the code of the note rows (CONTRACTS-3.md 5.3, CONTRACTS-6.md 9: `prompt`, `turn`, `cancel`, `process`, `notice`, `approval`, `exit`, `checkpoint`, `restore`, `account`, `limit_wait`) out of the Claude decoder, with no change of an event. The Claude decoder calls it. Every `e34_` test stays green and unchanged.
4. The session manager holds an `AnyDecoder` built from the kind of the chat's agent (today every chat is `claude`; an agent ID that is not `claude` gives `AgentKind` by the registry later: until E56, the text `claude` maps to Claude and anything else is a start error with the notice of section 21 rule 2). `chat_turn.decoder_version` and the epoch of the `session:` stream use `decoder_version(kind)`.
5. `update_chat` with `new_session` for a Claude chat (5.5): `native_session_id` becomes empty, a live process is stopped at the end of its turn, the note `notice` with level `info` and the exact text of 5.5, and the next start has no `--resume`. Test in `s5e_new_session.rs` with the stand-in agent that the `e37_` tests use.
6. `FoldContext` gets `kind`; `limit_sample.agent` holds the kind, `usage_turn.agent` the agent ID (12.1, 21 rule 4). Tests that exist stay green.

Tests that exist and must pass: all of them (`e33_` to `e49_`, and every other).
Tests that you add: `s5e_seam.rs` (decoder versions; `journaled` for Claude equals the part 3 rule on the D1 fixtures; an `AnyDecoder` of Claude gives the same events as the Claude decoder on every D1 fixture; `from_state(state())` round trips), `s5e_store.rs`, `s5e_new_session.rs`.

Done when: `scripts/gate.sh S5e --rust` ends with `GATE PASSED`, and `cargo test -p pitwall-agent e34_` passes with the same count as before your change (say both counts).

Not in this card: the registry, any wire, any conversation, any Codex or ACP behavior beyond the stubs, `create_chat` with `agent` (card E61), the app.

Traps:
- The Claude decoder's events must not change by one byte: a stored chat is read again only when its decoder version changes, and Claude stays at 3.
- Migration 0003 and older are frozen. Never edit them.
- Another part uses migration 0005 to 0007 at the same time. Yours is 0004 only.
- A gate step can fail under load on an old timing test that has nothing to do with this card (`e03_`, `e10_`, `e30_`, `e31_`, `e36_`, `e37_` waits). Run that one test alone; if it passes alone, say so in the report and go on.
- In your report, list every public name you added, with its file.

Review: merged in round 1. Builder time of the first round: 2614 seconds. Lead code by Opus 5.5 via OpenCode: migration 0004, decode.rs seam (AnyDecoder, journaled, decoder_version), notes_events.rs moved out of the Claude decoder with identical state JSON on the D1 fixtures, new_session for Claude, FoldContext.kind. e34_ 59 before and 59 after. Forced test edits: e35_fold.rs (FoldContext.kind), store unit tests (schema 3 -> 4). Checker review runs after the merge.

Checker (Opus 5.5, OpenCode, in the sandbox): 4 minor findings, no blocker. (1) `create_chat` writes the row and its capabilities in two statements, not one transaction (`chats.rs` 1718): handed to E61, which rewrites `create_chat` with `agent`. (2) `usage.rs` unit `context()` also gained `kind` (forced, accepted). (3) `s5e_seam.rs` `part3_journaled` is weaker than the part 3 `Head` rule; the checker proved byte identity by experiment instead (old vs new decoder on the 7 D1 fixtures cut at every record with an adversarial tail: 96,621,059-byte dumps identical; 27 malformed frames agree). Accepted. (4) `AgentKind::from_name` is public and unused: kept for E56 and E61. Its experiments: a v3 store with two chats, a turn and two prompts moved to v4 cleanly; `new_session` while starting, mid-turn across a restart, and with no process: all right.
