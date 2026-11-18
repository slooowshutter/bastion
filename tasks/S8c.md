# S8c Shared change: the limits and helpers that cards of part 8 copied
Status: open
Part: 8   Writer: lead   Needs: the cards of the move merged; before the PR of part 8 to main

Goal: AGENTS.md rule 8 (a number is written once). From the check of E808a (finding 10): add `MOVE_ORIGIN_MAX_BYTES` (2,048, CONTRACTS-8.md 7.7) and the name limit (64) to `engine/core/src/limits.rs` and `Limits.swift` and to CONTRACTS-8.md section 12; make `check_name` (engine.rs), the agent ID and provider rules (`store/src/agents.rs` `check_entry`) and `add_clone::part_ok` `pub(crate)`, and make `move_in.rs` call them instead of its copies (`ORIGIN_MAX_BYTES`, `NAME_MAX_CHARS`, `GB`, `name_ok`, `agent_id_ok`, `provider_ok`, the part rule of `github_name`; and the copy of `host_name` in `move_chats_in.rs`, from E807b; the label suffix maximum 16 of `machine_ssh.rs`, from E801a). `limits.rs` is shared: its own small PR to main (pull main first: the v11 port adds SEARCH_* there).
