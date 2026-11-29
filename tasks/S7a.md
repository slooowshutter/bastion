# S7a The shared change S1, first part: the schema, the limits and the version range in the engine
Status: merged
Part: 7   Wave: 1   Writer: lead (Opus)   Needs: nothing (E701 records the old handshake in its own folder and merges first)

Goal: the engine speaks protocol 2 with the version range of `CONTRACTS-7.md` section 2, every test of today passes (with the changes that the contract names), and nothing else of part 7 exists yet.

This is the first of three parts of the shared change S1 (`CONTRACTS-7.md` 15.2). S7b adds the skeleton files of the engine cards and their failing tests. S7c does the Swift side. You do only what is listed here.

Contract: `CONTRACTS-7.md` sections 2 (all of it: the rule, the handshake, each side, a connection of version 1, what a receiver does with what it does not know), 11.5 (the two tests of the second viewer), 14 (the limits), 15.2 (the list of S1: the lines that this card takes are named below) and 15.3 (what changes in `CONTRACTS.md`). `tasks/C7-proto.patch` is the schema change. `CONTRACTS.md` sections 3, 4 and 5 are what exists.

What you do:
1. Apply `tasks/C7-proto.patch` to `proto/bastion/v1/bastion.proto` (`patch -p1 < tasks/C7-proto.patch`; it must apply cleanly, and `python3 scripts/gen-golden-frames.py --check` must still pass). Do not edit the schema beyond the patch.
2. `PROTOCOL_VERSION` 2 and `PROTOCOL_VERSION_MIN` 1 where the engine keeps them; the limits of section 14 in `engine/core/src/limits.rs` (and their copies in `engine/protocol/src/lib.rs` if limits are copied there today), each with its doc comment and the section of the contract.
3. `ring` 0.17.14 (the version already in `engine/Cargo.lock` through `rustls`) as a dependency of the workspace, of `engine/net/Cargo.toml` and of `engine/work/Cargo.toml`. Nothing uses it yet: one line in a test (`ring::digest`) proves that it builds. The lock changes only in its lists of dependencies. No network exists here: if cargo asks for it, stop and report.
4. `engine/net/src/version.rs`, written in full: the choice of the version (2.2), the `reject` with its range, the `host` stream of a connection of version 1 (2.4: without the pairing offer and its events, numbered again so that a client of version 1 sees no gap), `INVALID_ARGUMENT` for a command that is new in 2 on a connection of version 1, and what the host does with unknown things (2.5).
5. `conn.rs`: the range in place of the build match, then today's device check, unchanged; `welcome.protocol` is the version of the connection; the `host` stream through `version.rs`; each new client arm of the schema (a keyed `hello`, `pair_request`, `key_proof`, `pair_cancel` and the like) answered as the contract says a host answers what it cannot do yet: before `welcome`, `reject` `UPDATE_REQUIRED` is wrong and a panic is wrong: answer `goodbye` `BAD_FRAME` and close, with a comment that S7b replaces that line with the call of its card. After `welcome` they are a bad frame, as 15.2 says.
6. `client.rs` sends the range (`protocol` 2, `protocol_min` 1), keeps `welcome.protocol`, refuses a `welcome` outside its range, and exposes the range of a `reject`.
7. The new arms of `command::Body` in the two exhaustive `match` of `engine/work/src/engine.rs` and anywhere else the compiler names: an `INVALID_ARGUMENT` result with the text "not built yet", in one helper, so S7b finds them.
8. The tests that exist and must change, exactly as 2.2 and 15.2 say: `conf_welcome`, `conf_reject_protocol`, `conf_reject_build` (renamed `conf_build_differs_is_accepted`), `..Default::default()` in the literals that the new fields break, and no other change of an old test. List each changed test in your report with one line of why.
9. New tests, passing: `e702_choose_version`, `e702_reject_range_only_for_v2`, `e702_v1_host_stream_renumbers`, `e702_v1_gets_nothing_new` (in `engine/net/tests/e702_version.rs`), and `e712_two_viewers_get_every_byte`, `e712_resize_reaches_the_other_viewer` (in `engine/net/tests/e712_two_viewers.rs`, as 11.5 says; if 11.5 needs engine behavior that does not exist today, write the test for what the contract says, make the smallest change in the engine for it, and say so).
10. The lines of 15.3 in `CONTRACTS.md` (only those rows: sections 3, 4.1, 4.2, 4.4, 11.2, 13.3; the rows about the terminal size and about `CONTRACTS-6.md` are S7c's and later cards').

You may change:
- proto/bastion/v1/bastion.proto
- engine/
- CONTRACTS.md

Inside `engine/`: only the files that this list names, and a file that the compiler forces (a literal that names every field, an exhaustive `match`). Name every forced file in your report. Not `engine/migrations/`, not a new module beyond `version.rs`, not `keys`, `pairing`, `push` or anything of S7b.

You must not change: everything else. No Swift, no `scripts/`, no `tasks/`, no `tests/fixtures/`.

Done when:
- `cd engine && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings` pass.
- `cargo test -p bastion-protocol`, `cargo test -p bastion-net` and `cargo test -p bastion-cli` pass, and in `bastion-work` at least `cargo test -p bastion-work --test e37_session_stream` and the tests that your changes touch. Do NOT run the whole `scripts/gate.sh`: the lead runs it. If a test of today fails and is not in the list of item 8, do not change it: find why, and report it.
- `python3 scripts/gen-golden-frames.py --check` passes.
- A token device of today connects as before: the conformance suite proves it. A client of protocol 1 with another build gets `welcome` with `protocol` 1.

Not in this card: device keys, pairing, push, the migration, any `not_built` body, the Swift side, the recording of protocol 1 (card E701, which runs now in another folder on the old code: do not touch `tests/fixtures/protocol/`).

Traps:
- The local socket and the tool `bastion` go through the same handshake: the tool is a client of protocol 2 after this card, and its tests must pass.
- The numbering of the `host` stream for a client of version 1 is per connection, not a global count: two clients of different versions on one host each see their own numbers grow by 1. Resume positions that such a client sends back are its own numbers: say in a comment how `version.rs` maps them, and test a resume on version 1.
- `prost` drops unknown fields (CONTRACTS.md 13, decision 3). Do not try to keep them.
- No `unwrap()` or `expect()` on what a client sends.
- Keep the diff small: no rename, no move, no clean-up of code that this card does not need.

Your report: Done, Not done, Not sure, with the commands you ran and their last lines; the list of changed old tests; the list of forced files.

Review: merged in round 2. Builder time of the first round: 3681 seconds. Two rounds (Opus 5.5). The schema additions of part 7, the limits, ring as a direct dependency, and the version range in the engine: a host of protocol 2 serves clients of 1 and 2, another build is accepted, the host stream of a client of version 1 is numbered for itself and holds nothing new. An Opus checker ran its own matrix on both carriers: no blocker; round 2 added the tests that it missed (each put-back fault now fails a test), a version gate before the keyed and pairing branches, and neutral goodbye texts. The writer found and fixed a fault of today on the way: a resize from a second viewer during the redraw pause was undone (engine/term/src/session.rs). Old tests changed, as CONTRACTS-7.md 2.2 orders: conf_welcome, conf_reject_protocol, conf_reject_build (now conf_build_differs_is_accepted), four literals, and the build assert of i2_host_role. Not to main alone: bastion.pb.swift is S7c's, so S7a goes with it.
