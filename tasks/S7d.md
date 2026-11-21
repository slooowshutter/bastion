# S7d The skeleton of push in the engine, with its failing tests
Status: merged
Part: 7   Wave: 4   Writer: lead (Opus)   Needs: the cards of keys and pairing (merged)

Goal: every file of the engine cards E707a, E707b, E717 and E708 exists with its final signatures and doc comments, the engine routes to them, each card has acceptance tests that fail only at its own `not_built`, and everything of today still passes. You write the shape and the proof, not the behavior.

Contract: `CONTRACTS-7.md` section 7 (notifications: 7.1 the rule and the host dot, 7.3 push through Apple with `curl`, 7.4 presence, 7.5 the key of Apple and its two files, 7.6 what the phone does with a push: only as far as the payload goes), 8.1 and 8.2 (the commands `register_push`, `remove_push`, `set_presence`, `set_push_key` and the tool entries `push key` and `push off`), 12.2 (the push rows and migration `0007_part7.sql`), 12.4 (paths), 13 (the security rows about push), 14 (limits), and 15.1 and 15.2 (the cards, and what S1 holds for them). `tests/fixtures/notify/rule.json` is named by 15.2: you write it (the table of the rule as data that the engine and, later, Swift both test against).

What you do:
1. The module lines in `engine/work/src/lib.rs` and `engine/store/src/lib.rs`, and the files `push.rs`, `push_rows.rs`, `push_key.rs`, `apns.rs` in `engine/work/src/` and `push.rs` in `engine/store/src/`: every public type and function that the contract names or that the wiring needs, with a doc comment that says exactly what it does and which section rules it, and a `not_built("<card ID>")` body. A hook on the path of every connection or of every start has a body that does nothing, never `not_built` (15.2 names them: `push::start`, `push_rows::connection_closed`, `push_rows::forget_push_of_revoked`).
2. `engine/migrations/0007_part7.sql`, written in full as 12.2 says, at the end of `MIGRATIONS` in `engine/store/src/lib.rs`; the test of the store that asserts the count of migrations changes with it (name it in your report).
3. In `engine/work/src/engine.rs`: the four commands of the upper engine go to their cards (they answer `INVALID_ARGUMENT` "not built yet" today, through one helper: replace those arms), `Upper::takes` is true for them, and the hooks are called where 15.2 says. The unit test `e702_unit_new_commands_on_version_2_are_not_built_yet` checks the old answer for those four: change it so that it stays true when the cards are built (say how).
4. In `engine/cli/src/bin/pitwall.rs` and `engine/cli/src/pair.rs`: the `clap` entries `push key <file> --team <id>` and `push off` of 8.2 and their functions, with `not_built("E717")` bodies.
5. The acceptance tests of E707a, E707b, E717 and E708, with the names of 15.1 and any more that a rule of the contract needs: `engine/work/tests/e707a_push_rule.rs`, `e707b_push_rows.rs`, `e717_push_key.rs`, `e708_apns.rs`, each test name with its card's prefix, each failing now because it reaches `not_built` of its card and for no other reason. For E708: the fake of Apple (`engine/work/tests/support/fake_apns.rs`, a plain HTTP/1.1 server on `tokio::net::TcpListener` written by hand, in full: it is test support, not a card body) and the rule that tests named `e708_curl_` run the real `/usr/bin/curl` (the gate skips those inside the sandbox).
6. `tests/fixtures/notify/rule.json`, and a test that passes now and checks that the file has a row for every case of 7.1.

You may change:
- engine/work/
- engine/store/
- engine/migrations/0007_part7.sql
- engine/cli/src/bin/pitwall.rs
- engine/cli/src/pair.rs
- engine/cli/tests/e717_tool.rs
- tests/fixtures/notify/

Inside those: the files that this list names and their tests. A file of today may change only where the wiring of point 3 or the compiler forces it: name each.

You must not change: everything else. Not `engine/net`, `proto/`, `CONTRACTS*.md`, `tasks/`, `scripts/`, no Swift, no `Cargo.toml`. The lead adds the lines of `tasks/xfail.txt`.

Done when:
- `cd engine && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings` pass.
- With the tests of the four cards left out (`-- --skip e707a_ --skip e707b_ --skip e717_ --skip e708_`), `cargo test -p pitwall-work`, `-p pitwall-store` and `-p pitwall-cli` pass as they did before this card.
- A store of today (version 6 or whatever `main` has) moves to the new version with its data kept: a test that opens a store made by the migrations of today, adds a chat, and opens it again with yours.
- The engine starts and serves as before; the four new commands reach `not_built` of their cards, which answers that one command with an error and ends nothing else (the guard for commands that exists).
- Do NOT run `scripts/gate.sh`.

Not in this card: any body of a card; the phone app; the Mac's presence (a later card); a new crate (the sender uses `curl`, and `ring` signs).

Traps:
- A signature that a later card must change is a failed skeleton: write the test that uses it first.
- The tests are the specification that four agents build to: assert the exact payload bytes that 7.3 gives, the exact arguments and standard input of `curl` (no secret in the arguments: the token of Apple goes on standard input), each answer of Apple with what the host does (a token that is gone removes its row; an expired provider token is made again once; a refused key stops sending with one log line), each limit at its limit.
- Time through a clock that the test moves, never a sleep: put that seam into the signatures now (the provider token of Apple lives 20 to 60 minutes; the rule has waits).
- The key of Apple is a secret: `apns_key.p8` mode 0600 under the state folder, written only by `set_push_key` from the local socket, never logged, never in an error text, never in an argument of a process.
- Migration 0007 is frozen once it is deployed: no data change beyond what 12.2 says.

Your report: Done, Not done, Not sure; every test with its card and where it stops; every signature that you are not sure of, with the question.

Review: merged in round 2. Builder time of the first round: 4313 seconds. Two rounds (Opus 5.5). The skeleton of push in the engine: push.rs, push_rows.rs, push_key.rs, apns.rs, the store's push rows and migration 0007_part7.sql (written in full; a store of today moves with its data), the four commands and the hooks wired in engine.rs, the tool entries push key and push off, the fake of Apple for tests, tests/fixtures/notify/rule.json, and the failing acceptance tests of E707a, E707b, E717 and E708. An Opus check, rule by rule: no blocker, 5 major (a doc rule under which one failed read of the devices file would have removed every push row; two readers of the key files; no test of the wiring; a doc that was false about a panic under the store lock), 15 minor. Round 2 handled them: one reader of the key files, owned by E717; the store lock taken in one small function for each call. Tried by the lead: curl prints only the host and the port of a failed connection. Run by the lead in the sandbox: fmt, clippy, and the tests of pitwall-work, pitwall-store and pitwall-cli without the four cards. Open: no test proves that push::start is called or that set_push_key makes the sender read the key again (it needs a seam); e708_token_form stops at E717's reader, so E717 merges before E708; the Swift test of rule.json (a31_rule_vectors) is not written.
