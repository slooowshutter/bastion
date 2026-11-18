# S8a The shared change of part 8 (CONTRACTS-8.md 15.1, without the skeletons)
Status: merged (PR #65, 17 Nov 2026)
Part: 8   Writer: Opus (lead card)   Needs: C8

Goal: everything of 15.1 that must be on main before any card: the schema, migration 0006, the limits, the protocol 1 rewrites, the eight arms ("not built"), the guard of 3.2, the texts of 7.12, the start dispatch of the move intents, `MoveCommands.swift`, the six `s8_` tests.

Review: full gate passed (1,134 s, nothing left out; two earlier gates failed on one unrelated test each, `e61_…` then `e410_…`, each passed alone). Opus check: 0 blockers, 0 major, 3 minor (`review/p8/S8a-check.md`). Lead decisions: the feature `move` with `e08_conformance.rs` expecting `["terminals", "move"]`; `test_proto_compat.py` applies the C7 patch to the frozen v1 schema.

Left to S8b (from the check): the comments in `engine.rs` tell cards to add their functions there, but no card may change `engine.rs`: S8b wires the eight arms and the start dispatch to the card modules. A test of the start rule (move intents stay open; chats of an open `move_in` at step 6 or later are skipped) goes into card E806c.
