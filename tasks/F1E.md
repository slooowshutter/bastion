# F1E Fixes of the first code check of part 4 (engine)
Status: building
Part: 4   Writer: the lead's fixer (Opus 5.5)

Read `review/p4-code-check-1.md`. Fix its findings 3, 4, 5, 7, 8, 10, 11, 12, 15, 16, 17, and the engine lines of 18, each as the checker proposes, or in a better way that the contract allows; where the contract leaves a choice open, take the smaller one and write it in your report. Where a fix needs the contract to change, make the smallest change in `CONTRACTS-4.md` and say so. Ignore rule 10 of AGENTS.md.

You may change: `engine/agent/src/mcp_client.rs` (E406), `engine/net/src/mcp_http.rs` (E407), `engine/net/src/oauth.rs` (E408), `engine/work/src/secrets.rs` and `engine/cli/src/doctor.rs` (E409), `engine/work/src/device_run.rs` (E416), `engine/store/src/tools.rs` (E401), `engine/agent/src/tools.rs` (E403), `engine/agent/src/hub.rs` (E404, new items only), `engine/cli/src/mcp.rs` (E405), and the tests of those cards (add tests; change an existing test only where a finding says the test pinned the fault, and say so), and `CONTRACTS-4.md`. Nothing else: another folder builds E410, E411, `engine/net/src/devices.rs`, `engine/work/src/mcp_servers.rs`, `chats.rs`, `chats/hub_approval.rs`, `device_tool.rs`, `notes.rs` and `claude/decode.rs` at the same time; if a finding needs one of those, write it under "For the lead" and do not change it.

Each fix gets a test that fails on the old code (say which). Done when: `cd engine && cargo fmt --all --check && cargo clippy --workspace --all-targets -- -D warnings`, and `cargo test -p <crate> <prefix>` for every card you touched plus `e37_` and `e40_`. Do not run the full gate; the lead runs it. Do not start sub-agents. Report: for each finding, Fixed / Not fixed and why; then Not sure.
