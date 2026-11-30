# E807a check (builder commit 67ce9728, base b4139023)

Scope seen: `git diff b4139023..HEAD` touches only `engine/work/src/move_chats_out.rs` (allowed). The acceptance tests are unchanged. No `not_built("E807a")` is left. No `unwrap` and no `expect` outside the tests. No dependency was added (`tracing` and `tempfile` were already in `engine/work/Cargo.toml`). Nothing is async. `cargo fmt --check` is clean.

Test run (once): `cargo test -p bastion-work e807a_` ran 12 tests: the 7 acceptance tests in `tests/e807a_chats_out.rs` and the 5 unit tests in `move_chats_out::tests`. None failed. Cargo went on to the last test binary (`s5e_new_session`, `test result: ok`) and printed no `error: test failed`.

What I checked and found sound: a session ID becomes part of a path only after `session_id_ok`; `session_id_ok` is pure. The Claude folder comes from `config_folder` plus `encoded_folder` of the canonicalized worktree, and is computed only when a Claude chat needs it. A top-level transcript, side folder, Codex file or journal segment that is a link is left out with a log line (`kept`, `symlink_metadata`). A side folder or `memory/` without a transcript does not travel (8.3 rule 6). The entries follow the order of the chats, with the journal first for each chat. A missing journal folder is `INTERNAL`. Codex uses `codex_folder` and `find_codex_session` and adds no second copy of either rule. The account names reaching `config_folder` cannot contain `/` (`check_name` of `update_organization`, `engine.rs:219`; `check_manifest` of `needs` on a move in), so `.claude-<x>` cannot climb out of `<home>`. The 5 unit tests are the ones the card asks for, and each would fail without its rule.

## Findings

1. **Doubt 1 confirmed: a `provider:<x>` account gets no Codex folder. Minor today (it cannot be reached), major once finding 2 is fixed.**
   - **Where:** `engine/work/src/move_chats_out.rs:183` calls `codex_folder`, and `engine/work/src/chats/accounts.rs:277-282` returns `None` for `provider:` (through `account_folder`, `:263-264`).
   - **What the contract says:** CONTRACTS-5.md:781 (13.1) says a Codex chat with a model provider runs "As alias `a`", that is `<home>/.codex`. `agent_check.rs:146-152` matches this: it sets no `CODEX_HOME` for `provider:`. So that chat's rollout file is in `<home>/.codex/sessions/...`, and 8.4 says it travels.
   - **Why it cannot happen today:** a `provider:` account exists only on a Codex entry that has a model provider (`chats.rs:2785-2794`). The built-in `codex` entry cannot get a provider, because `upsert_agent` changes only the name of a built-in (CONTRACTS-5.md 3.2). So the chat's `agent` is never `"codex"`, and `session_id_ok` already returns false for it (finding 2).
   - **Smallest fix (the lead, `accounts.rs` is outside this card):** in `codex_folder`, add `p if p.starts_with("provider:") => Some(home.join(".codex"))`. This is safe for the account change at `chats.rs:3600`, because a provider chat never changes account (`chats.rs:2833`). It also fixes the same gap on the target side (E807b uses `codex_folder`). Do not fix it with a second copy of the rule in `move_chats_out.rs`.

2. **Doubt 2 confirmed: the rule goes by agent ID, the contract by kind. Major, for the lead (the card and the doc comment), not a defect in the builder's code.**
   - **Where:** `move_chats_out.rs:40-44` (`match agent { "claude" | "codex" | _ }`) and `:77-85` (`chat.agent == "claude"`, else Codex).
   - **Why it is against 8.3/8.4:** in CONTRACTS-5.md, `Chat.agent` holds the ID of a registry entry, and the entry's kind decides how the chat behaves (3.1 `:58`, 3.3, 13.1: "the accounts of a chat are those ... whose `agent` is the kind of its agent"). The engine follows that: `account_of_new_chat` (`chats.rs:2785`) and `agent_env` (`agent_check.rs:136-152`) go by kind. So a "Claude chat" in 8.3 and a "Codex chat" in 8.4 or 8.5 is a chat whose agent is of that kind.
   - **Who is affected:** the documented `codex-local` entry (kind CODEX, model provider; CONTRACTS-5.md:79), whose chats never carry their rollout file, and any user-added entry of kind CLAUDE, whose transcript never travels. Both carry only their journal and land in `new_session_chats`. This degrades the move but loses no history (8.5).
   - **Why the builder could not follow the contract:** the code matches the card's Trap and the `session_id_ok` doc comment word for word. `chats_out` receives only `ChatRow`s and has no registry, so going by kind needs a signature change.
   - **Smallest fix:** the caller (E806b, and E806a for the preview) resolves the kind of each chat's agent (`kind_of_agent`, `chats.rs:932`) and passes it in, for example `chats: &[(ChatRow, AgentKind)]`, and `session_id_ok` takes the kind. Or the lead writes into 8.3/8.4/7.2 that only the built-in `claude` and `codex` carry agent files. Fix finding 1 together with this one.

3. **Doubt 3 refuted: the journal holds only `*.seg` files. Minor, nothing to fix.**
   - **What the journal holds:** CONTRACTS-3.md 2.1 lists only `NNNNNN.seg` segments, and 2.3 says "The journal itself keeps no index". `engine/agent/src/journal.rs:174-223` (`parse_segment_name`, `scan_names`) looks at no other file.
   - **The one other file in the folder:** `state/chats/<chat_id>/` also holds `instruction.md` for an OpenCode chat (`chats/acp.rs:324`, `:579`). It is rewritten at every start from the project and workspace rows (`acp.rs:407-435`, `start_instruction`), so it must not travel, and it does not (filter at `move_chats_out.rs:132`).
   - **A misnamed segment:** a name like `x.seg` travels. The journal already treats such a name as `Corrupt` on the source, so this is consistent.

4. **The target would refuse any package with an OpenCode chat that ran. Major, cross-card (the lead and E809a), not in this card's code.**
   - **The conflict:** `session_id_ok` is false for every agent other than `claude` and `codex` (the card, the doc comment, and acceptance test `e807a_chats_out.rs:269`). But the E809a doc comment (`engine/work/src/move_finish.rs:76-79`) refuses `rows.json` as `DAMAGED` unless every `native_session_id` "passes `move_chats_out::session_id_ok` or is empty".
   - **Why it bites:** `rows.json` carries the chat columns as they are (7.4; `tests/e806b_package.rs:532`). An OpenCode chat that ran has `ses_…` (see `tests/e807b_chats_in.rs:352`), and a `codex-local` chat has a UUID, so either chat makes the target refuse the whole package as "the package is damaged". The E809a tests use only empty session IDs (`e809a_move_finish.rs:378`), so nothing catches this.
   - **Smallest fix:** in E809a's check (or in 7.8 step 2), apply "its rule (8.3, 8.4)" only to agents of kind claude or codex. Any other non-empty ID passes, and E807b clears it, as 8.5 says.

5. **The source can carry a Codex file whose date folders the target refuses. Minor.**
   - **Where:** `move_chats_out.rs:196-206` takes whatever `find_codex_session` found. That search accepts folder names of any number of digits (`accounts.rs:295-310`).
   - **The conflict:** the target refuses any part under `codex/<chat_id>/` that is not 4, 2 and 2 digits, and the whole package becomes `DAMAGED` (8.4; `move_chats_in.rs:44-47`). 7.5 says "A pack that the writer makes is always one that the reader takes". It only happens with a stray folder such as `sessions/26/11/17/` that holds a file with this session ID.
   - **Smallest fix:** in `codex_entries`, if the three parts are not 4, 2 and 2 digits long, treat the file as not found: return no entries (so the chat starts a new session) and log a line.

Counts: 0 blocker, 2 major (2, 4; both belong to the lead, not to the builder's code), 3 minor (1, 3, 5).
