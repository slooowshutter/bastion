# S5c The engine builder cards of part 5: E50 to E58 and E64, their signature files, their failing tests, their card texts
Status: merged
Part: 5   Wave: 0   Writer: lead (OpenCode, Claude Opus 5.5)   Needs: S5p, S5e

Goal: ten engine builder cards (E50, E51, E52, E53, E54, E55, E56, E57, E58, E64) are ready to start: each has its card text, its signature file with final signatures, doc comments and stub bodies, and its acceptance tests that fail now. A builder (a fast model that follows exact text and fills gaps badly) then writes each body: every rule must be in a doc comment, a test or the card.

Contract: `CONTRACTS-5.md` (read all of it once; each card's sections are in its row of section 25). `AGENTS.md`. The seam that S5e wrote: `engine/agent/src/decode.rs`, `engine/agent/src/notes_events.rs`, the stubs `engine/agent/src/codex/decode.rs` and `engine/agent/src/acp/decode.rs`, migration `0004_part5.sql`. The pattern of an engine card of part 6, which you follow: `tasks/E42.md` with `engine/work/src/files.rs` and `engine/work/tests/e42_*.rs`; `tasks/E47.md`. The recordings: `tests/fixtures/codex-stream/` and `tests/fixtures/opencode-acp/` with their `README.md` (each scenario has the lines the agent sent and the lines the engine sent).

You may change:
- engine/agent/src/
- engine/agent/tests/
- engine/store/src/
- engine/store/tests/
- engine/work/src/
- engine/work/tests/
- engine/cli/src/
- engine/cli/tests/
- p5-out/

You must not change: a test that exists, the bodies that S5e wrote (except to add a `mod` line or a call to a new stub), `proto/`, `engine/migrations/`, `CONTRACTS*.md`, `tasks/`, `scripts/`, a `Cargo.toml`, a lock file, `apple/`.

What to write, for each card (its row of section 25 says what it holds):
1. **The signature file(s)** at the path the contract names (`engine/agent/src/rpc.rs`; `engine/agent/src/codex/decode.rs` already exists as a stub: fill its doc comments, keep `not_built("E51")`; `engine/agent/src/codex/wire.rs`; `engine/agent/src/codex/side.rs`; `engine/agent/src/acp/decode.rs`; `engine/agent/src/acp/wire.rs`; `engine/store/src/agents.rs`; the files of E57, E58, E64 where they fit the code of part 6). Every public item has its final signature, a doc comment that states the exact rule with its section number, and a body that calls `not_built("<ID>")`. A pure function stays pure: no I/O in its signature.
2. **The acceptance tests**, named `e50_…` and so on, in `engine/<crate>/tests/e50_<name>.rs`, that fail now at `not_built`. They read the recordings from `tests/fixtures/` (never a real agent). They hold the exact numbers of the contract (for E51 and E52 the numbers of 12.5; for E50, E53 and E55 every `sent` line that the row names, compared as parsed JSON; for E54 and E55 the table of files that section 5.10 lists: a BOM, CRLF, a space before `=`, a comment after a value, a table, a control character). Each limit of section 20 that a card touches has a test at the limit and one past it.
3. **The wiring that a builder cannot do** because it is outside its card: the dispatch in `engine/work/src/engine.rs` of **every** command of section 2 (`upsert_agent`, `remove_agent`, `check_agent`, `open_agent_login`, `read_project_config`, `allow_project_config`, `remove_nested_repo`, `list_models`), each to one function with its final signature in the module of the card that owns it (`read_project_config`, `allow_project_config` and `remove_nested_repo` belong to lead cards E66 and E59: put them in `engine/work/src/chats/project_config.rs` and `engine/work/src/chats/nested.rs` with `not_built("E66")` and `not_built("E59")`; `list_models` in `engine/work/src/chats/models.rs` with `not_built("E60")`), with the right `beside` and stored flags of section 2; the `doctor` check names of E58; and the `mod` lines. Write these yourself, small. After this card no later card needs to change `engine.rs` for a command of section 2.
4. **The ten card texts**, in the template of IMPLEMENTATION.md section 4 (copy the form of `tasks/E42.md`), written to `p5-out/tasks/E50.md` … (the sandbox keeps `tasks/` read-only for you; the lead moves them), and `p5-out/tasks/xfail-add.txt` with the ten IDs. Each card: Goal; Contract (exact files and sections); You may change (exact paths, and no path of two cards may overlap: say in your report how you kept them apart); Tests that exist and must pass; Tests that you add; Done when (`scripts/gate.sh <ID> --rust`); Not in this card; Traps; Needs (as section 25). Where the row of section 25 says "the lead reviews", write it in the card's Traps so the builder knows that those lines are read one by one.

Tests that exist and must pass: all of them.
Tests that you add: the acceptance tests of the ten cards (each fails now at `not_built` and for no other reason).

Done when: `cd engine && cargo build --workspace --all-targets` and `cargo clippy --workspace --all-targets -- -D warnings` pass; `cargo test --workspace -- --skip e50_ --skip e51_ --skip e52_ --skip e53_ --skip e54_ --skip e55_ --skip e56_ --skip e57_ --skip e58_ --skip e64_` passes (say the count); each card's tests run once and fail at `not_built` (say the count of each).

Not in this card: any body of the ten cards, the lead cards (E59 to E63, E65, E66), the app.

Traps:
- Where the contract marks a rule "(schema)" or "not proven", the card says so, and the test uses only what a recording holds.
- No secret, no path of the owner's home and no account ID in a test or a card: the recordings already have the account ID replaced by zeros.
- Two cards must never change the same file. If a shared file needs a line for two cards, write that line yourself now.
- A gate step can fail under load on an old timing test that has nothing to do with this card. Run that one test alone; if it passes alone, say so and go on.
- In your report, list every file you made, with its card.

Review: merged in round 3. Builder time of the first round: 19486 seconds. Writer Opus 5.5 via OpenCode, three rounds. Review (Opus 5.5): 1 blocker (an e58 test that depended on codex being on this Mac's PATH), 2 major (the login terminal's environment; no test of the Codex limit_turn), 10 minor; all handled. Lead decisions written into CONTRACTS-5 3.1 (env names that move a config, XDG_), 3.5 (the typed login line: the found program, quoted; env -u of what a chat of that kind drops), 5.10 rule 2 (a tab). Each card's tests stop at its own not_built (164 tests); 1026 other tests pass.
