# S7b The shared change S1, second part: the skeleton of the engine cards of keys and pairing, with their failing tests
Status: merged
Part: 7   Wave: 1   Writer: lead (Opus)   Needs: S7a

Goal: every file of the engine cards E703, E704, E714, E716, E705, E715 and E706 exists with its final signatures and doc comments, the engine routes to them, each card has acceptance tests that fail only at its own `not_built`, and everything of today still passes.

You write no behavior of those cards. You write their shape and their proof: the next seven agents each fill one file and must not need to ask anything.

Contract: `CONTRACTS-7.md` sections 3 (device keys and the keyed handshake), 4 (pairing), 8 (the commands and the tool), 12.1 and 12.3 (where things live), 13 (security), 14 (limits), and 15.1 and 15.2 (the cards, and what S1 holds: this card takes the lines named below). `tests/fixtures/protocol/v1/` and card E701 are not yours.

What you do, from the list "S1 holds" of 15.2:
1. `conn::serve_from(rx, tx, PeerInfo, via, host)` beside `conn::serve`; `PeerIdentity::machine_name` with a default body that answers ""; in `ws.rs` the call of `serve_from`, `PairBook::set_addresses` from `serve` and from each loopback listener, and `listen_on_loopback_port_for_tests(identity, host, port)`; in `devices.rs` the two private `Arc` fields, `host_key_slot` and `pair_book` (3.1), and the methods of 12.1 with `not_built` bodies.
2. The module lines in `engine/net/src/lib.rs` and `engine/cli/src/lib.rs`, and the files `keys.rs` (with the type `HostKey`), `pairing.rs`, `pair_answer.rs`, `keyed.rs`, `pair_wire.rs` in `engine/net/src/`, and `engine/cli/src/pair.rs`: every public type and function that the contract names or that the wiring needs, with a doc comment that says exactly what it does and which section rules it, and a `not_built("<card ID>")` body. A hook on the path of every connection or of every start has a body that does nothing, never `not_built` (15.2 names them: `keys::load_at_start`, `PairBook::set_addresses`).
3. In `conn.rs`: a keyed `hello` goes to `keyed.rs`, a `pair_request` to `pair_wire.rs`, and `begin_pairing`, `end_pairing` and `answer_pair` to `pair_answer.rs` with `&host.devices` and `&host.registry`, before the upper engine. They replace the lines that S7a marked "S7b replaces this line". `bastiond.rs` calls `keys::load_at_start`. In `engine/cli/src/bin/bastion.rs`: the `clap` entries of 8.2 for `pair` and `token list` and their arms, each calling its function of `pair.rs`.
4. The acceptance tests of E703, E704, E714, E716, E705, E715 and E706, with the names of 15.1 and any more that a rule of the contract needs: one test for each rule, each limit at its limit, each row of the state table of the host (4.x), each failure with its exact answer. Each test file is `engine/<crate>/tests/<id>_*.rs` (`e703_keys.rs` and so on), its test names start with the card's prefix (`e703_`), and it fails now because it reaches `not_built` of its card and for no other reason: say in your report, for each test, that you ran it and where it stopped.
5. `tests/fixtures/keys/vectors.json` and `tests/fixtures/keys/make_vectors.py` as 3.3 says, made by running the recipe: the vectors are made with `openssl` and Python, never by the Rust code that they will test.
6. The doctor check `host-key` as a stub of E706 in `engine/cli/src/doctor.rs`, in the way that file adds a check today.

You may change:
- engine/net/
- engine/cli/
- tests/fixtures/keys/

Inside those folders: the files that this list names and their tests. Not `version.rs`, not the `e702_`, `e712_` or `e08_` tests (but for a literal that the compiler forces: name it).

You must not change: everything else. Not `engine/work/`, `engine/store/`, `engine/migrations/` (push and the store are card S7d), not `proto/`, `CONTRACTS*.md`, `tasks/`, `scripts/`, no Swift. The lead adds the lines of `tasks/xfail.txt`.

Done when:
- `cd engine && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings` pass.
- With the tests of the seven cards left out (`-- --skip e703_ --skip e704_ --skip e705_ --skip e706_ --skip e714_ --skip e715_ --skip e716_`), `cargo test -p bastion-net` and `cargo test -p bastion-cli` pass as they did before this card (some tests of part 4 stop at a `not_built` of their own cards, which are in `tasks/xfail.txt`: those are not yours).
- A token device connects as before; `bastiond` starts; a `pair_request` or a keyed `hello` reaches `not_built` of its card, which ends that one connection and nothing else (write one test that shows that the host goes on serving others after it; it passes).
- Do NOT run `scripts/gate.sh`.

Not in this card: any body of a card; push, the migration, `engine/work` (S7d); Swift (S7c); the tool entries `push key` and `push off` (S7d).

Traps:
- A signature that a later card must change is a failed skeleton. Before you fix a signature, write the test that uses it and the line of `conn.rs` that calls it.
- The tests are the specification that seven agents build to. A test that passes on a wrong card is worse than none: assert the exact bytes, the exact answer and the exact state, with the vectors of 3.3 where bytes are signed. Tests of time use a clock that the test moves, never a sleep: put that seam into the signatures now (`PairBook` gets its clock from outside).
- No test may need the network, Tailscale or a second machine: `machine_name` and the addresses come through the seams that the contract names.
- The methods of `PairBook` that publish take `&Registry` (3.1). Do not hold a lock across an await.
- No `unwrap()` or `expect()` on what a client sends, also in the code that you write in full.

Your report: Done, Not done, Not sure; the list of every test with its card and where it stops; every signature that you are not sure of, with the question.

Review: merged in round 2. Builder time of the first round: 6132 seconds. Two rounds (Opus 5.5). The skeleton of the engine cards of keys and pairing: keys.rs, pairing.rs, pair_answer.rs, keyed.rs, pair_wire.rs, the methods of devices.rs, the tool entries, the routing in conn.rs and ws.rs, the test vectors (made with openssl and Python) and a shared file of names, and the failing acceptance tests of E703, E704, E705, E706, E714, E715 and E716. An Opus check read it together with the Swift skeleton: 3 blockers (a revoked or keyed device counted as an approver; three e702 tests that would break when the cards are built; a link with an IPv6 address in brackets that the phone reads wrongly), 7 major. Round 2 handled all, with the lead's decisions in CONTRACTS-7.md (the name rule as a written list, a bare address in the link). Run by the lead in the sandbox: fmt, clippy, and the tests of bastion-net and bastion-cli without the seven cards. Known: E715 needs E714 merged first, and E716 needs E705; two tests wait on the real timers of a connection (10 s and 25 s).
