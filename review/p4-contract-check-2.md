# P4K2 Second check of the contract of part 4

Checker: Opus 5.5, for the lead. 13 Nov 2026. Read: `CONTRACTS-4.md` (second version), the 30 cards `tasks/E401.md` to `tasks/E420.md`, `E415a`, `E415b` and `tasks/A401.md` to `tasks/A408.md`, the skeleton cards `P4E` and `P4A`, the first check (`review/p4-contract-check-1.md`), and the code that 21.2 and 21.3 name. The lead's answers in `tasks/P4K.md` are taken as given and are not raised again.

Count: 3 blockers, 8 major, 12 minor.

## 1. The 43 findings of the first check

| # | Now | Note |
|---|---|---|
| 1 | Fixed | 21.2 changes the two pins. The reason for leaving the `driver.rs` unit test holds: it sets `spec.allowed_tools` to a literal (`driver.rs:431`) and never calls `allowed_tools()`. |
| 2 | Fixed | No Keychain is left in the contract or the cards (grep). 7.1, 7.3, 15, 17, 22.1 and W17 match the lead's answer 1. |
| 3 | Fixed | `e419_secret_never_leaves` is in E419, which needs E409 to E413. |
| 4 | Fixed in part | The arms are in P4.0 (21.2). The reason for keeping the switch of `hub_call` in E411 holds: the `e40_` tests of `bastion-cli` run `hub_call` through a real `bastiond` (`cli/tests/e40_mcp.rs`), and `tool_memory()` would panic until E420. But E410 and E411 now need each other: see finding 1. |
| 5 | Fixed | `Caller`, `execute_from`, `watch_device`, `connection_closed`, `StreamName::Device` in Rust and Swift. The five test implementations build: they implement only the methods that exist today. See finding 10 for `conn.rs`. |
| 6 | Fixed | Section 2, 15, W18, `e419_cli_cannot_answer_an_engine_question`. Leaving `list_chat_tools` and `read_subagent` open holds. |
| 7 | Fixed in part | `chats.rs` goes E411, E413, E414; `driver.rs` is in E413; `workspaces.rs` is named; `MIGRATIONS` is in P4.0; `ToolMemory` exists. But `ToolMemory` has gaps (finding 6), and E419 still needs `chats.rs` (finding 4). |
| 8 | Fixed | 5.3 "Every call that waits ends", 9 rule 5, 13.2 rule 8, 14.3 rule 6, and the tests. |
| 9 | Fixed in part | Cache, reset, the time check and the dropped connection are in 14.4. One case is left: finding 17. |
| 10 | Fixed | 14.4 rules 5, 7 and 8, `DEVICE_CARD_ARM`, `canBecomeKey` false, the three tests. |
| 11 | Not taken; the reason holds | `Client::next` reads a channel and `send_frame` is public (`net/src/client.rs:210`, `:218`), so a `select!` loop needs no new API. But the card's trap cannot be done: finding 9. |
| 12 | Fixed | `Waits` and `start_with_waits`. The four test files that build `EngineOptions` are `e31_engine.rs`, `e37_chats.rs`, `e46_accounts.rs` and `common/engine_world.rs`. |
| 13 | Fixed | No fixed port is left (grep for `47`). |
| 14 | Fixed | 10.3 and 10.5 rows of `codex`. |
| 15 | Fixed | 131,000 and 6,144. |
| 16 | Fixed in part | `before` keeps a name. One case is left: finding 14. |
| 17 | Fixed | 6.1 first bullet, `upsert_mcp_server(…, reset_always, …)`, the test. |
| 18 | Fixed | `skip_debug` exists in `prost-build` 0.14.5 and matches `bastion.v1.SetMcpSecret` as a suffix path (`src/path.rs`, `suffixes`). No `?command` or `{body:?}` log is in `net`, `work`, `term` or `cli`. |
| 19 | Fixed in part | The hub names are in the digest, but the digest still misses the case of the finding: finding 7. |
| 20 | Fixed | 8.1 rule 5, 8.3 rule 4, `e408_abandoned_login_keeps_the_old_client`. |
| 21 | Fixed | Every limit of section 16 that a card touches has a named test at the limit (I went through the table one row at a time). |
| 22 | Not taken in part; the reason holds | No Codex chat exists before part 5, so `e420_outside_only_for_claude` and `e403_outside_false_not_offered` are the right places. |
| 23 | Fixed | `is_model_name` in E403, called by E412 and E414. No test that exists uses a model with a space or a leading `-`. |
| 24 | Fixed in part | The four fixes are right, but HEAD needs more: finding 2. |
| 25 | Fixed | The four asserts at `store/src/lib.rs:222`, `223`, `326`, `327`. |
| 26 | Fixed | 4.1 rule 2. |
| 27, 28, 29, 30 | Fixed | 8.1 rules 2 and 4, 8.2 rule 3, 8.4 rule 2, 6.2 rule 4. |
| 31 | Fixed | `LIMIT_EXCEEDED`, the organization row, the texts of `DeviceRunResult.error` in 18, the two `INVALID_ARGUMENT`. |
| 32 | Fixed in the text; no owner in the code | 14.2 rules 2, 6 and 7. But the record has nowhere to keep the host ID: finding 8. |
| 33 | Not taken; the reason holds | Tests of the rows, the screenshot for the look. |
| 34 | Fixed | Every step by hand is in E418 or A408. |
| 35 | Fixed | The cards are in `tasks/`. `CallTarget` is gone; `offered_hub_tools` is in 21.2. |
| 36 | Fixed | 10.1. |
| 37 | Not taken as proposed; the login shell `PATH` instead | Fine, but see finding 4 (who runs it) and finding 18 (how it is read). |
| 38, 39 | Fixed | 14.5 rule 3, section 3. |
| 40 | Fixed | E415 split. Not splitting E419 holds now that P4.0 has the arms. |
| 41 | Fixed | 5.3 "Cancel", `HubCalls::register` returns `None`. |
| 42 | Fixed | 6.1 third bullet, 15. One gap: finding 21. |
| 43 | Fixed in the text | The second server needs a public way to give roots: finding 3. |

## 2. Blockers

### 1. E410 and E411 need each other, so the gate of E411 cannot pass in wave 3 (blocker)

**Where.** 21.1 (Needs and waves of E410, E411, E412), cards E410 and E411.

**What.** Every test of `e411_hub_approval.rs` needs "an outside tool of a stdio test server; through `execute_from`" (card E411). An outside tool exists only after `upsert_mcp_server`, and runs only through `call_outside_tool`: both are E410, wave 4. `run_agent`, the only other tool that asks, is E414, wave 5. `e411_always_state_asks_nothing` also needs `set_tool_state` (E412), which is in the same wave and not in E411's Needs. The other way round, E410's `e410_call_on_a_server_that_is_not_ready` and `e410_call_time_limit` reach `call_outside_tool` only through `hub_call`, so they need E411's switch, `hub_approval::ask` (or `ALWAYS` through E412) and `CallGuard::ended` (E411). E410 does not list E411 or E412 in Needs.

**Why it matters.** E411 is wave 3 and fails its gate whatever it writes; moving it after E410 makes E410's two call tests fail. A lead card waits on a cycle.

**Change.** Break the cycle in one of two ways, and write the Needs to match:
- (a) E410 before E411. Move `e410_call_on_a_server_that_is_not_ready` and `e410_call_time_limit` to E411 (as `e411_…`). Write `HubCalls` and `CallGuard` as real code in P4.0 (they are small and E410 needs only the type and `ended`), or keep them in E411 and accept that E410 never reaches `ended` in its own tests. E411 then Needs E410 and E412; E413 and E415b move one wave later.
- (b) Keep the order and give E411 a test seam: a `#[doc(hidden)] pub` way to put a fake outside tool into `ToolMemory` and to answer `call_outside_tool` from a closure. This adds code that only tests use; (a) is simpler.

### 2. HEAD needs more than the four fixes, and two tests that exist no longer compile (blocker)

**Where.** 21.2 "The four fixes of HEAD", 22.7 ("Every change of P4.0 to code and tests that exist is in 21.2 and 21.3"); cards P4E and P4A ("No test changed … except the ones that section 22.7 and 21 name").

**What.** I copied `engine/`, `proto/` and `tests/` to `$TMPDIR`, applied the four fixes of 21.2 and ran `cargo build --workspace --all-targets`. It still fails, one crate at a time:
- `work/src/chats.rs:583`: `missing field parent_chat_id in initializer of pb::Chat` (`State::chat`).
- `cli/src/tool.rs:364`: `event_line` has no arm for `Event::NestedRun`.
- `agent/tests/e34_decoder.rs:330`: the test helper `kind` matches every `Body`, and `NestedRun` is not covered. A test that exists.
- `work/tests/e37_chats.rs:469`: the same in the event helper of `e37_`. A test that exists.

After these four more edits, `cargo build --workspace --all-targets` and `cargo clippy --workspace --all-targets -- -D warnings` are clean, `cargo test -p bastion-cli e40_` passes 6 and `cargo test -p bastion-work e37_` passes 34.

Two more come from 21.2 itself. `Spec` gets two fields, and `work/src/chats.rs:963` builds a `Spec` with every field (production code, not a test), so it breaks too. 21.2 says only "No test builds a `Spec` with every field". On the Swift side, adding `DrawerKind.tools` breaks `MacApp/Tests/BastionMacUITests/A35WiringTests.swift:56`, a `switch kind` with no `default`. That is also a test that exists.

**Why it matters.** The skeleton writers may change only the tests that 21 and 22.7 name. They stop at the first two Rust test files and at `A35WiringTests.swift`, or they change tests with no decision.

**Change.** In 21.2 "The four fixes", add: `parent_chat_id: String::new()` in `State::chat` (E414 fills it, finding 4); an arm `Some(Event::NestedRun(run)) => ("nested_run", …)` in `cli/src/tool.rs` `event_line`; `disallowed_tools: Vec::new(), agents_json: String::new()` in `chats.rs` `start_spec` (or `..Spec::default()`). In "The three test changes", add: `Body::NestedRun(_) => "nested_run"` in `e34_decoder.rs` `kind`, the same arm in `e37_chats.rs`, and `case .tools: break` in `A35WiringTests.swift`. Say in 22.7 that they are the lead's changes, as finding 1 of the first check was.

### 3. Tests in `tests/` cannot reach `pub(crate)` modules or a private constructor (blocker)

**Where.** 21.2 (`tool_memory.rs`, `mcp_servers.rs`, `secrets.rs`), cards E420, E410, E409, E407.

**What.** An integration test in `engine/work/tests/` sees only the `pub` items of the crate.
- `engine/work/tests/e420_tool_memory.rs` uses `ToolMemory` (card E420: "a store in memory"), but 21.2 declares `pub(crate) mod tool_memory;`. No E420 test can compile.
- `e410_retry_doubles_up_to_max` uses `Retry::new` (16.1, card E410), but `mcp_servers` is `pub(crate) mod`.
- `engine/work/tests/e409_secrets.rs` uses `SecretStore`; 21.2 does not say how `secrets` is declared. `work/src/lib.rs` has no such line yet.
- E407: `e407_https_with_untrusted_certificate_fails` connects a second server "with a certificate in a test root set", and the card says "a private constructor for tests is fine". The test is in `engine/net/tests/e407_mcp_http.rs`, so a private constructor cannot be called. Setting `SSL_CERT_FILE` (which `rustls-native-certs` 0.8.5 reads) is not a way out: it is set for the whole process, and the first case of the same test file must not have it.

**Why it matters.** The skeleton writer cannot write these tests against the signatures, and E420 and E407 are builder cards that "a fast model" must finish from their tests.

**Change.** In 21.2: `pub mod tool_memory;`, `pub mod secrets;`, and `pub mod mcp_servers;` with `Servers` and the `impl Engine` items still `pub(crate)` (or move `Retry` to a `pub` module). For E407, add to the signature `#[doc(hidden)] pub fn HttpTransport::with_roots(url, login, version, waits, roots: rustls::RootCertStore) -> Result<HttpTransport, HttpError>`, and a matching `allow_roots` argument or twin of `request` if E408's tests need TLS. Change E407's trap to say so.

## 3. Major

### 4. Four things that earlier cards' tests need are in E419, the last card (major)

**Where.** 21.4, 21.1 (waves), cards E410, E414, E415a, E419.

**What.**
- `ToolMemory::set_agents` is called only in the start of E419 (21.4). Before it, `input_for` has no agents, so `run_agent` lists none and finds no `claude` (13.2 rule 3: "No agent claude. Agents: ."). E414 (wave 5, does not need E419) tests `run_agent` with the agent `claude`.
- The `PATH` of the login shell (6.2 rule 8) runs "at its start", which is E419. E410 (wave 4) has `e410_path_of_the_login_shell`.
- `forget_revoked_devices` runs at the start (21.4). E415a (wave 3) has `e415a_revoked_device_is_forgotten`, and 14.2 rule 4 gives no other trigger that the work engine sees.
- `e419_chat_has_parent_chat_id`: `pb::Chat` is made in `work/src/chats.rs` (`State::chat`, line 583, and line 784), which E419 may not change, and which E414 changes in the same wave 5.

**Why it matters.** E410, E414 and E415a fail their gates. E419 would need a file that another card of its wave changes.

**Change.** Make `set_agents` part of the lazy `tool_memory()` of P4.0 (before part 5: `claude` only). Make the login shell `PATH` a lazy item of `Servers` in `mcp_servers.rs` (E410), computed once at the first start of a stdio server. Give E415a a way that its test can reach: `forget_revoked_devices` is called by the lazy `tool_memory()` load, or the test restarts an engine on the same root after E419. Move the `parent_chat_id` fill and `e419_chat_has_parent_chat_id` to E414 (`e414_chat_has_parent_chat_id`).

### 5. The engine does not know its role, so the guard of `run_device_command` cannot be written (major)

**Where.** Section 2 (the row `run_device_command`: "an engine of the role `host`"), 14.5 rule 1, 21.2 `engine.rs`, card E419 (`e419_run_device_command_only_on_local`).

**What.** `bastion_work::engine` has no role. `bastiond.rs` keeps it (`role: Option<Role>`, line 34) and never passes it to `Engine::start`. `EngineOptions` gets no field (16.1), and `Waits` holds times only. 21.2 gives E419 no channel.

**Why it matters.** E419 must either invent an option (rule 7) or drop the check.

**Change.** In 21.2, give `start_with_waits` the role: for example `#[doc(hidden)] pub async fn start_with(options, waits: Waits, role: EngineRole)`, with `start(options)` taking `EngineRole::Host` or reading it from nowhere (say which), and `bastiond` calling it. Or put `local_role: bool` in a new `#[doc(hidden)] pub struct StartExtras { waits, local_role }`. Name the test's way to start a host engine and a local one.

### 6. `ToolMemory` misses writers and methods, so the hub reads stale states (major)

**Where.** 4.2 rule 8, 21.2 `tool_memory.rs`, cards E410, E411, E419.

**What.**
- E411 writes a `tool_state` row for `ALLOW_ALWAYS` (9 rule 3). 4.2 rule 8 lists the writers as E410, E412, E413 and E415a. E411 is not one, and E411's card does not say to call `ToolMemory::set_tool_state`.
- E410 renames keys (a new server name), removes keys (`remove_mcp_server`) and sets `always` rows back to `on` (6.1). `ToolMemory` has `set_tool_state` for one key, and no method to rename or drop the keys of a server. `remove_server` does not say whether it drops the keys.
- `remove_workspace` has no caller. The delete of a workspace runs in `work/src/archive.rs:1183` (`delete_workspace_rows`), which no card lists.
- The lock: "the store first, then the method of `ToolMemory`, under the lock of the engine's store". The store lock is a `std::sync::Mutex` taken by `Engine::store(|s| …)`, a sync closure. A writer that calls `self.tool_memory().await` inside it cannot (no `.await`), and one that triggers the first lazy load while it holds the lock deadlocks, because the load takes the same lock.

**Why it matters.** The owner clicks "Always" and the next call asks again until the engine restarts. The owner renames `notion` to `work-notion`; the row `hub:notion__delete_page = off` becomes `hub:work-notion__delete_page = off` in the store, but the memory still has the old key, so the tool is offered and runs with only a card.

**Change.** Add E411 to the writers in 4.2 rule 8 and to its card. Give `ToolMemory` one method `set_tool_states(rows: Vec<ToolStateRow>)` that replaces every tool state after a change that touches many keys (a rename, a remove, a reset), read in the same store closure; or document that `set_server` and `remove_server` rename and drop the keys. Add `work/src/archive.rs` (one line after `delete_workspace_rows`) to E419, or let the memory ignore keys of workspaces that are gone and remove `remove_workspace`. Add a trap to E410, E411, E412 and E415a: "get `self.tool_memory().await?` before `self.store(|s| …)`, then call its method inside the closure".

### 7. A process that starts while a server connects never gets its tools (major)

**Where.** 10.4 rule 3 ("a server that is not `READY`" is not offered), 5.2, 6.4 rule 1, 10.6 rule 2, 6.5 rule 2.

**What.** The digest of 10.6 holds the offered hub names, and those depend on the server state. But the check runs only after `tools_changed`, `subagent_upserted` and `subagent_removed`. A server that goes from `CONNECTING` to `READY` with the same list sends no `tools_changed` (6.4 rule 1: "when the list differs"). A server that fails and comes back changes the offered names with no event at all.

**Why it matters.** The engine starts, the owner sends a prompt at once, and `npx` takes 20 seconds for Notion. The Claude process lists no Notion tool, the server becomes `READY` with the list it had before, nothing restarts the process, and the agent has no Notion tool for up to `AGENT_IDLE_STOP` (1 hour), while the panel shows the tools on. This is the case of finding 19 of the first check. The other way: a server that fails and retries every 5 to 300 seconds makes every later, unrelated `tools_changed` restart the live processes of every organization, each with a notice and a cold prompt cache.

**Change.** Take the server state out of what an agent is offered: `tools/list` lists the known tools of a server that is on (state `ON` or `ALWAYS`) whatever its connection, and a call while it is not `READY` gets the text of 6.5 rule 2, which already exists. The panel keeps `offered` false with "The server is not connected." for the look. Then the digest changes only with what the owner changed, or a new tool list. Say this in 10.4 rule 3 and 10.6, and add `e413_server_ready_later_needs_no_restart`.

### 8. 21.3 does not give A406 the API that its tests need, and the host ID has no place to live (major)

**Where.** 14.2 rules 2, 6 and 7, 14.4 rules 1, 8 and 10, 21.3 (`DeviceRequests`, `DeviceCardPanel`, `Connection.swift`), card A406.

**What.** `DeviceRequests` takes requests, resets and answers. It has no input for: the switch of a host, the "Allow 'Always'" switch, the state of the connection (14.4 rule 10: "the connection that brought the request is up"), or the result of the host ID check. The change of `Connection.swift` (register at each connect, `unregister_device` when off, the ID check, the clock offset) has no signature at all. `DeviceCardPanel` has no clock, so a test cannot see the arm delay without waiting a real second. And `HostRecord` (`BastionKit/Hosts/HostRecord.swift`) has no field for "the `host_id` that the record saw first"; that file is in no card, and a new non-optional field of a `Codable` struct fails to decode the records that exist. `DeviceAllowList` is a `struct` whose `add` and `remove` are not `mutating`, and `DeviceRequests` holds it by value.

The tests that need what is missing: `a406_requestsOnlyWhenSwitchOn`, `a406_unregisterAtConnectWhenOff`, `a406_otherHostIdIsRefused`, `a406_reRegistersOnConnect`, `a406_noRunWhileDisconnected`, `a406_allowListNeedsAlwaysSwitch`, `a406_buttonsArmAfterOneSecond`.

**Why it matters.** The app skeleton writer invents seven APIs, and the security rules of 14.2 rule 6 and 7 (finding 32 of the first check) have no file that owns them.

**Change.** In 21.3: `DeviceRequests.setHost(hostRecord:enabled:alwaysAllowed:connected:)`, `DeviceCardPanel(card:clock:)`, a `DeviceSettings` value (per host record: `enabled`, `alwaysAllowed`, `firstHostID: String?`) kept in a file of its own that A406 owns, and a function of `Connection` (or a small pure type that `Connection` calls) for "what to send at connect" given the settings and `Welcome`, with its signature. Make `DeviceAllowList` a `final class` or mark its writers `mutating`. Name `HostRecord.swift` if the host ID goes there, with the field optional.

### 9. The trap of E405 cannot be done with the signature of `run` (major)

**Where.** Card E405, Traps ("read stdin in its own task that sends whole lines over a channel"); 5.5 rule 2.

**What.** `run<R: AsyncBufRead + Unpin, W>(client: &mut Client, chat_id: &str, input: R, output: W)` takes a borrowed reader: the `e40_` tests pass `input.as_bytes()`, a `&[u8]` (`cli/tests/e40_mcp.rs`, `carry`). A `tokio::spawn` needs `'static`, so the reader cannot go into its own task. The trap's reason is also wrong for the code that is there: `run` uses `read_until`, and tokio 1.54.1 documents `read_until` as resumable in `select!` ("Any partially read bytes are appended to `buf`, and the method can be called again"); it is `read_line` that loses data.

**Why it matters.** A fast model follows the trap, cannot compile it, and then changes the signature, which breaks every `e40_` test.

**Change.** Replace the trap: "Keep one `Vec<u8>` buffer for stdin across the loop, and use `read_until(b'\n', &mut buf)` as a branch of `select!`: it is resumable when another branch wins. Clear the buffer only after a whole line was taken. Never spawn a task for `input`: it is borrowed."

### 10. `conn.rs` starts the command loop before it knows the caller (major)

**Where.** 21.2 `engine/net/src/conn.rs`.

**What.** `serve` spawns `command_loop` at line 81, before `run` reads the `hello` (line 186). The loop is detached and never awaited. 21.2 says the connection builds the `Caller` "after a good `hello`" and that `command_loop` "takes the `Caller`", and calls `connection_closed` "after the command loop ended".

**Why it matters.** This is real code of P4.0 in the shared connection layer. Written as it reads, the `Caller` does not exist when the loop starts. A writer either passes a placeholder `Caller` (every command then looks like `cli`-less connection 0, and the guards of E419 fail open for a device ID that is empty) or restructures `serve` without a rule.

**Change.** Say in 21.2: `run` returns the `Caller` with the end reason (or sends it on a `oneshot`); `serve` spawns `command_loop` with it after the handshake, keeps its `JoinHandle`, and after `run` ends and `commands` is dropped, spawns one task that awaits the handle and then calls `upper.connection_closed(&caller)`. A connection that never got past `hello` calls nothing.

### 11. "Always" does nothing when a workspace row says "on" (major)

**Where.** 9 rule 3 (`ALLOW_ALWAYS` writes the organization row), W11, 10.2 rule 1, 11.2 (a switch in the panel writes the workspace).

**What.** The workspace row wins over the organization row. A workspace row `on` exists as soon as the owner turned a tool off and on again in the panel of that workspace (the switch writes `on`, not `INHERIT`).

**Why it matters.** The owner clicks "Always" on the card of `notion__search`. The organization row becomes `always`, the workspace row `on` still wins, and the next call shows the card again. The panel shows "Ask each time" with the scope `WORKSPACE`, and nothing says why.

**Change.** In 9 rule 3: `ALLOW_ALWAYS` writes `always` at the scope of the row that decided the state (the workspace row when there is one, else the organization). Or it writes the organization row and removes a workspace row `on` of the same key in the same transaction. Add `e411_always_over_a_workspace_on_row`.

## 4. Minor

### 12. `LIKE 'hub:<name>__%'` also matches other servers (minor)

**Where.** 4.2 rule 3, 6.1 (a rename), card E401 (rename, remove, `reset_always`), card E410.

**What.** In SQLite `LIKE`, `_` matches any one character. I ran `select 'hub:ghes__x' LIKE 'hub:gh' || '__%'`: 1. So a rename, a remove or a reset of the server `gh` also touches the keys of the server `ghes`.

**Change.** Add a trap to E401: compare a prefix with `substr(key, 1, length(?1)) = ?1`, or `LIKE … ESCAPE '\'` with `_` escaped. Add `e401_prefix_of_one_server_only` with the servers `gh` and `ghes`.

### 13. The nested run's limit equals the agent's time limit (minor)

**Where.** Section 16, the paragraph under the table; 5.4; `e403_limit_sums`.

**What.** `MCP_TOOL_TIMEOUT` and `tool_timeout_sec` are `RUN_AGENT_MAX + HUB_APPROVAL_WAIT` = 2,700 s, and a nested run can wait exactly `HUB_APPROVAL_WAIT + RUN_AGENT_MAX` = 2,700 s, plus the interrupt and the reply. The text says the limit is "above" each sum, and it is equal.

**Change.** Add a margin to the derived time limit (for example `+ DEVICE_REPLY_MARGIN`, or a new limit), and make `e403_limit_sums` assert strictly greater.

### 14. An "Always" can still move to another tool (minor)

**Where.** 5.1 rule 4.

**What.** `before` holds only the tools of the last list. A server lists `x.y` (hub name `srv__x_y`, "Always"), drops it from one list, and later lists `x_y`, which now takes `srv__x_y` and its row.

**Change.** When a hub name leaves the list of its server, set its `always` row back to `on` in the transaction of `replace_mcp_tools`, or keep the rows of tools that left. Test: `e410_always_does_not_pass_to_a_new_tool`.

### 15. The digest misses a device that registers (minor)

**Where.** 10.6 rule 2, 5.2 (`device_run` only with a device).

**What.** `device_run` enters `offered_names` when the first device registers, but `device_upserted` is not one of the triggers. The live processes learn it at an unrelated change or the idle stop.

**Change.** Add `device_upserted` (a new row) and `device_removed` to the triggers of 10.6, or offer `device_run` always and let it answer "No device named …".

### 16. `run_agent` and `device_run` are offered before their cards (minor)

**Where.** 21.1 waves, `offered_hub_tools` (E403), E411's switch.

**What.** From E411 (wave 3) the hub offers `run_agent` to every Claude chat, and `device_run` from E415a when a device registered. Their bodies are `not_built` until E414 (wave 5) and E415b (wave 4). A call panics in the beside task, the command never gets a result, and `bastion mcp` waits for ever.

**Change.** If main is run by anyone between waves, have `offered_hub_tools` leave out a tool whose card is not merged (a `const` that the card flips), or have P4.0 give those two bodies a text result "Bastion does not run this tool yet." in place of `not_built`. Else say in 21.1 that main is not run between waves 3 and 5.

### 17. A request sent again during its run shows a second card (minor)

**Where.** 14.4 rule 2.

**What.** The cache holds answered requests. A connection that drops while a command runs comes back, and the `DeviceReset` holds the request again. It is not answered yet, so a second card shows, and "Run once" runs it a second time.

**Change.** Rule 2: the app keeps the IDs of the requests that run now too, and a request that runs gets no card; its answer goes when the run ends. Add `a406_requestAgainDuringRunIsNotShown`.

### 18. The login shell `PATH` can hold the output of the owner's profile (minor)

**Where.** 6.2 rule 8; tests `e410_path_of_the_login_shell`, `e416_runs_in_the_login_shell`.

**What.** A `.zprofile` that prints something (a greeting, a warning of a tool) puts that text before the `PATH` in stdout. `zsh -l -c` also reads `.zprofile` and `.zshenv`, not `.zshrc`, so an `npx` from `nvm` set up in `.zshrc` is still not found. The tests run the real login shell with the `HOME` of the test process, so they read the owner's own profile, which the sandbox forbids and which differs from Mac to Mac.

**Change.** Print a marker: `printf '\n<marker>%s' "$PATH"`, and take the text after the last marker. Say in 6.2 rule 8 which files are read. Let the tests set `HOME` (and `ZDOTDIR`) of the shell to a temp folder: `device_run::run` and the `PATH` probe take the environment as an argument, or the tests run in a child process with its own `HOME`.

### 19. A tool left out of the hub has no key (minor)

**Where.** 5.1 rule 4 (`hub_name` NULL), 10.4 rule 2 (`key` of a row).

**What.** A row of a tool with no hub name has no `hub:` key. 10.4 does not say what `ToolEntry.key` is then, and A402 draws a switch for each row.

**Change.** Its `key` is empty, `locked` true, `offered` false with its `why`; the drawer shows no switch for an empty key. Add a case to `e403_not_offered_reasons` and `a402_notOfferedShowsWhy`.

### 20. The two limits of 64 are written twice (minor)

**Where.** 6.1 (`env_names` "1 to 64 characters", `header_name` "1 to 64 characters"), cards E410 (`e410_upsert_checks`) and A403 (`McpServerForm.validate`).

**What.** Both the engine and the app check them, with no name in section 16. AGENTS.md rule 8 forbids writing a limit a second time.

**Change.** Add `MCP_ENV_NAME_MAX` and `MCP_HEADER_NAME_MAX` (64 each) to section 16 and to both lists of 22.2.

### 21. An organization made after "Add" gets the server on (minor)

**Where.** 6.1 third bullet.

**What.** The app writes `server:<name> = OFF` for the organizations that exist at "Add". An organization made later has no row, so the server is `ON` there.

**Change.** Say it: the sheet of a new organization lists the servers and asks, or the app writes the `OFF` rows of every server at `create_organization`, or accept it in 15.

### 22. The trigger and the list of a chat for E413 and E412 (minor)

**Where.** 10.6 rule 2, cards E412, E413.

**What.** E413 must stop processes "after `tools_changed`, `subagent_upserted` or `subagent_removed`", but those events are sent from `tool_profile.rs`, `mcp_servers.rs` and `hub_approval.rs`, which E413 may not change; 21.2 names no hook. Separately, `e412_list_for_a_claude_chat` needs a built-in list, which only E413 (later) puts into memory at `session_started`. `ToolMemory` also loses the list of each chat at a restart (10.3 says "the last `session_started` of this chat"), and its map of chats never shrinks.

**Change.** Name the hook in 21.2: for example `Engine::tools_changed(&self, organization_id, workspace_id)` in `chats.rs` with a P4.0 body that does nothing, called by the three writers after their event, and filled by E413. Say that the `e412_` test seeds the row `agent_tools` of `claude` in the store before the engine starts. Say that a restart falls back to the family row until the chat's next start, and give `ToolMemory` a `remove_chat`, or accept the growth.

### 23. Small mismatches (minor)

- Section 3 and E419's trap say "these six fields"; section 3 names five (`McpServer.command`, and `cwd` and `command` of `DeviceRunRequest` and `RunDeviceCommand`).
- E409 lists `e409_doctor_check_secrets` among the tests of `engine/work/tests/e409_secrets.rs`; 21.2 puts the doctor test in `engine/cli/tests/e409_doctor.rs`.
- 21.2's arm of `NestedRun` in `bound` calls `bound_text`, which does not exist; the helper is `bound_title` (`decode.rs:1533`). And `bound` does not cut the new `ApprovalRequested.server`.
- The head of the contract names the first check `review-p4/P4K.md`; it is `review/p4-contract-check-1.md`. Section 21 still says "once the lead moves them from `cards-p4/`".
- 21.3's first bullet tells the app writer to generate `bastion.pb.swift` again, and card P4A says that file is done and must not change. It is done (it has `BNMcpServer`). `protoc-gen-swift` is not on `PATH` here anyway.
- E410 does not list E411 and E412 in Needs, and E411 does not list E412, although their tests need them (finding 1).

## Checked by running

- `cargo build --workspace` in `engine/` at HEAD: the same 4 errors as the first check (`decode.rs:788`, `decode.rs:1593`, `notes.rs:119`, `notes.rs:143`).
- In a copy under `$TMPDIR` (the repository untouched): with the four fixes of 21.2, `cargo build --workspace --all-targets` failed at `chats.rs:583`, `tool.rs:364`, `e34_decoder.rs:330`, `e37_chats.rs:469` (finding 2). With those fixed too: the build passed, `cargo clippy --workspace --all-targets -- -D warnings` passed, `cargo test -p bastion-agent e40_` passed (14 in `e40_hub.rs`), `cargo test -p bastion-cli e40_` passed (6), `cargo test -p bastion-work e37_` passed (34). `protoc` ran through the build script of `bastion-protocol` and took the schema.
- `sqlite3`: 0001, 0002, 0003 and 0005 run in that order on an empty file. Two rows of one server with `hub_name` NULL are accepted under `UNIQUE (server_id, hub_name)`. `'hub:ghes__x' LIKE 'hub:gh' || '__%'` is 1 (finding 12).
- `swift build --package-path apple/BastionKit` in a copy: fails at the `switch` statements of `HostStore.swift:163` and `Connection.swift:820` and `:832`, as 21.3 expects for a new schema.
- Read in the local crate cache: `prost-build` 0.14.5 has `skip_debug` with suffix paths; tokio 1.54.1 documents `read_until` as resumable in `select!` and `read_line` as not; `rustls-native-certs` 0.8.5 reads `SSL_CERT_FILE` and `SSL_CERT_DIR`.
- Read in the code: the crate graph (`agent` depends on `core`, `protocol`, `store`; `net` on `core`, `protocol`, `term`; `work` on `agent`, `term`; `net`'s only dev-dependency of the workspace is `store`), so the two new edges make no cycle; `Upper` and its five test implementations; `conn.rs` (the loop spawned before `hello`); `Client::next`, `send_frame`, `over`, `local::split`; `EngineOptions` with no role; `Engine::store` on a `std::sync::Mutex`; `Spec` built with every field at `chats.rs:963`; `delete_workspace_rows` called from `archive.rs:1183`; the `mod` lines of `work/src/lib.rs`; `HostRecord` with no host ID; `CommandLine` in `MacApp/Sources/BastionApp/main.swift`; `DrawerKind` and `A35WiringTests.swift:56`; the proto names that 21.2 uses (`Outcome::McpServer`, `Body::UpsertSubagent`, `pb::device_event::Event`, `Welcome.host_time_ms`).

## Not checked

- `swift test` of either package, and the MacApp build.
- Whether the `a02_` tests pass with five drawers.
- `cargo deny` and the four targets of `deny.toml`.
- Everything of section 23 that needs a model turn or the internet (Claude's and Codex's time limits, Codex's `-c` flags, OpenCode's `deny`, Claude's `--agents` keys, `notifications/cancelled` at an interrupt).
- `cargo test --workspace` in full: I ran only the prefixes above.
- Whether `e412_list_for_a_claude_chat` can be written without E413 (finding 22 gives one way).

---

**Done.** I checked the 43 findings of the first check against the second version and the cards (section 1 of this report), the new crate edges, `Caller` and `execute_from`, `start_with_waits`, the switch of `hub_call`, `ToolMemory`, `CommandSplit` and the nullable `hub_name`, and 21.2 and 21.3 as a skeleton writer would read them. I built and tested the engine in a copy with the fixes of 21.2 applied, ran the migrations in `sqlite3`, and built BastionKit in a copy. I wrote 23 findings (3 blockers, 8 major, 12 minor) in `review-p4/P4K2.md`, the only file I changed.

**Not done.** No Swift test ran. I did not run `cargo test --workspace` in full, or `cargo deny`. I did not write the tests that the findings propose.

**Not sure.** Finding 16 matters only if main is run between waves; I do not know if it is. Finding 7's change (offer the tools of a server that is not connected) is my proposal, and the lead may prefer an extra trigger. Finding 10's failure mode depends on how a writer reads "after a good `hello`". For finding 1, I chose order (a) as the simpler one, but did not count how many waves it adds against the split of E410 and E413 that 21.1 already allows.
