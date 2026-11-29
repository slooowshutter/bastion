# P4K Check of the contract of part 4
Status: building
Part: 4   Writer: checker (Opus 5.5), for the lead

You are the checker of `CONTRACTS-4.md`, its messages in `proto/bastion/v1/bastion.proto` (the part 4 diff: `git show HEAD -- proto/`), `engine/migrations/0005_part4.sql` and its 27 cards `tasks/E401.md` to `tasks/E419.md` and `tasks/A401.md` to `tasks/A408.md`. Another model wrote them. You did not, so read them as a stranger: find what is wrong, missing, unsafe, not testable or in conflict with the contracts that are already merged. Ignore rule 10 of AGENTS.md (no gate for this card). You change no file but your report.

## Read

- The sources the contract must agree with: `ARCHITECTURE.md` sections 11 and 19, `PLAN.md` section 4 (part 4 and "A tool that runs a command on the Mac in front of you"), `CONTRACTS.md`, `CONTRACTS-3.md` (sections 4, 6, 8, 9, 11, 16), `CONTRACTS-5.md` (the registry, the hub entry of Codex and OpenCode, decision 11), `CONTRACTS-6.md` (only what part 4 touches: `delete_workspace`, the store).
- The real code where the contract names it: `engine/agent/src/hub.rs` and its `e40_` tests, `engine/cli/src/mcp.rs`, `engine/store/src/lib.rs`, the session manager in `engine/work/src/chats*`, `engine/net/src/conn.rs`, `apple/BastionKit/Sources/BastionKit/Connection/`.

## Look hardest at

1. **Security.** A secret (OAuth token, header value, environment value) must never go back to the app, into a log, a journal, an event or the stderr file unredacted. An agent must not be able to approve its own outside call, change the allow list, read the secrets through a hub tool, or reach `run_device_command`. A host must not be able to run a command on a device without that device's card or its own allow list. The OAuth flow: `state`, PKCE, the redirect catcher, a server that sends metadata pointing at another host, redirects, a URL typed by the owner. The device tool: what a host that is taken over can do to the 16.
2. **Concurrency and order:** `tools/call` side by side in `bastion mcp` while the `e40_` tests pin order; one nested run per worktree; approvals that time out; a server process shared by every chat; restarts of the engine with a pending question.
3. **Agreement** with the merged contracts and code: names, fields, the order of the Claude command line, the decoder version, the store migration rule (4.1: `user_version` counts files), the hub of part 3.
4. **Testability:** every acceptance test named in a card must be deterministic, need no internet and no model turn, use ports 47000 to 47999 only when it must listen on a fixed port, and fail on the stubs. Every limit of section 16 that a card touches has a test at the limit.
5. **Cards:** each one module, one job, about 400 lines; "You may change" lists every file it needs; no two open cards change the same file; the "Needs" order works; builder cards are fully defined by their tests (a fast model does not fill gaps).

Run what you can to check a fact (`protoc`, `sqlite3` on the migrations, `claude --help`, `codex --help`, `opencode --help`, the D1 and part 5 fixtures, `cargo test -p <crate> e40_` in `engine/`). Say for each fact whether you ran it or not. The sandbox has no internet; that is expected.

## The lead's answers to section 24 (do not raise these again)

1. **Protected store: a file, on every host, in part 4.** The engine is signed ad hoc, so each build is a new program for the Keychain: on a host with no one at its screen, a Keychain item made by one build cannot be read by the next one without a click. So E409 is a file of mode 0600 in a folder of mode 0700 in the engine's state folder, written by a new file plus a rename. W17 and W18 go away, and `security-framework` is not a direct dependency. The contract says plainly that the file is not a boundary against an agent of the same user, and that the Keychain comes when the engine has a stable signing identity. Check the rest of the contract against this.
2. **Notion, checked by the lead on 13 Nov:** a POST to `https://mcp.notion.com/mcp` with no token answers 401 with `WWW-Authenticate: Bearer realm="OAuth", resource_metadata="https://mcp.notion.com/.well-known/oauth-protected-resource/mcp", scope="default"`; that document names `resource` `https://mcp.notion.com/mcp` and the authorization server `https://mcp.notion.com`; its metadata has `registration_endpoint` `/register`, `code_challenge_methods_supported` `["S256"]`, `token_endpoint_auth_methods_supported` with `none`, and the grants `authorization_code` and `refresh_token`. A loopback redirect with any port is not checked.
3. `ring`: kept; P4.1 builds the four targets of `deny.toml` before it merges.
4. `readOnlyHint` true: kept; E418 checks it with Codex.
5 to 8: kept as proposed (the restart with its notice; ours is the last layer for OpenCode sub-agents; E410 and E413 split if the skeleton shows more than about 400 lines; the length stays).

## Your report

Write `review-p4/P4K.md`: numbered findings, each with its weight (blocker, major, minor), the place (section or card and line), what is wrong, why it matters (a concrete case), and the change you propose, in the plain style of the contracts. Then a short list "Checked by running" and "Not checked". End your run with: Done, Not done, Not sure.
