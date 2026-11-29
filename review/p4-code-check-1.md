# P4R1: a check of the merged part 4 code

Checker: Opus 5.5, for the lead. Scope: `git diff cb08615 HEAD -- engine apple` (E401 to E409, E416, A401 to A408, A402f), compared with `CONTRACTS-4.md` and the cards. I changed no file except this one. Each experiment ran in `/tmp` (scratch crates `/tmp/p4r1x`, `/tmp/e406scratch`, `/tmp/rev403`, and a standalone `swiftc` build of `OAuthCatcher.swift` in `/tmp/p4r1sw/solo`).

Weights: **blocker** means part 4 cannot meet its done-when, or a boundary of section 15 is broken. **major** means wrong behavior that a normal case or a hostile peer reaches. **minor** means a small bug, a gap in the contract, or hygiene.

## Findings

### 1. Blocker. A408 never wired in the engine question card or the nested chats (11.5, 11.6)
- **Where:** `apple/MacApp/Sources/BastionMacUI/Chat/ChatBlockViews.swift` and `Chat/ChatListView.swift` are unchanged, although card A408 lists them and its goal says "the engine question and the nested chats". `Chat/ChatController.swift:685-689` still sends only `.allowOnce` or `.deny`.
- **What is wrong:** nothing in `MacApp/Sources` uses `NestedRunRowView`, `EngineQuestionButtons`, `NestedRuns.ordered`, `parentChatID` or the `nested_run` event. I checked this with grep: no hit outside `NestedRunViews.swift`.
- **Case:** a Claude chat calls `notion__search`, whose state is `ON`. The card shows the two old buttons, with no server name and no "Always", so `ALLOW_ALWAYS` can never be sent. A `run_agent` call shows no row "<agent> · <model> — <title>". The nested chat is not indented under its parent. "Started by …" is not shown anywhere. Done-when 1 ("Allow once" on the engine card, with the server shown) and done-when 4 ("the nested run shows in the app") cannot be done by hand as section 11 describes them.
- **Change:** a new card (A408b) or a round 2 of A408 is needed:
  - In `ChatBlockViews`, an approval whose `server` is not empty uses `EngineQuestionButtons`, wired to `answerApproval(…, decision:)` with the option.
  - `AgentEvent.nested_run` becomes a `NestedRunRowView` that opens the chat.
  - `ChatListView` orders rows with `NestedRuns.ordered` and indents them by depth.
  - The head of a nested chat says "Started by <parent title>", with a link back.

### 2. Major. The catcher takes a redirect with the wrong `state` when it comes before `redirect(forState:)` (8.5 rule 3)
- **Where:** `apple/BastionKit/Sources/BastionKit/Tools/OAuthCatcher.swift:339-348` (`accept`) and `:169-174` (`waitForRedirect` returns `buffered` without comparing its state).
- **What is wrong:** while `expectedState` is `nil`, `accept` buffers any `GET /callback`, answers `200` and closes the listener. `McpLoginFlow.run` (`AppModel.swift:1123-1132`) calls `catcher.start()`, then `begin_mcp_login`, which runs discovery and registration over the network and takes seconds. Only after that does it call `redirect(forState:)`. During that window any local process, or a web page in the browser that requests `http://127.0.0.1:<port>/callback`, ends the login.
- **Case (run):** in a standalone build of the file, `start()`, then `GET /callback?code=evil&state=not-the-flow` returned **200**. Then `redirect(forState: "the-real-state")` returned `state=not-the-flow code=evil`. The app would send `finish_mcp_login` with the wrong state. The engine refuses it (`INVALID_ARGUMENT`, and the flow stays), but the catcher is already closed, so the owner's real redirect finds no listener. The engine's constant-time state check means this is not an injection, but it does break the contract text "Another `state`: `400` and it keeps waiting".
- **Change:** give the expected state before any request can be accepted. Either:
  - `accept` buffers only when `expectedState` is set and equal (answer 400 while it is nil), and `waitForRedirect` compares `buffered.state` too; or
  - `McpLoginFlow` passes the state as soon as it has it. That still leaves the window before `begin_mcp_login` answers, so the first option is the fix.
- Add a test `a404_redirectBeforeTheStateIsKnownIsNotAccepted`.

### 3. Major. A refresh that waited for another refresh sends the refresh token that is already spent (8.4 rules 2 and 3)
- **Where:** `engine/net/src/oauth.rs:675-710` (`refresh`, its lock at `:686-688`).
- **What is wrong:** the lock makes the two refreshes run one after the other, but the second one still posts the `refresh_token` of the `token` that its caller read before the lock. With a server that rotates refresh tokens (the usual case, and the case that `e408_refresh_rotates_the_refresh_token` models), the second refresh gets `400`, so `LoginAgain`. 8.4 rule 4 then removes `oauth` and sets `NEEDS_LOGIN`.
- **Case (run):** two concurrent `refresh(&d, &c, &t, …)` calls with one token, against a loopback token endpoint that accepts each refresh token once. Result: `a: Ok(..)`, `b: Err(LoginAgain)`. In production, two tool calls at once with an expired token log the owner out. `e408_one_refresh_at_a_time` accepts this because it allows 1 or 2 POSTs and its server accepts any token.
- **Change:** inside the lock, when the `refresh_token` that was passed in equals the one the last refresh of this resource spent, return that refresh's result (keep `(spent refresh_token, new Token)` beside the lock, compared in constant time) and do not post. Otherwise E410 has to re-read the stored token after the lock, which the signature does not allow. Strengthen the test: a server that accepts each refresh token once, and both refreshes `Ok`.

### 4. Major. An SSE answer has no byte limit until an event is complete (6.3 rule 2)
- **Where:** `engine/net/src/mcp_http.rs:330-343` (`SseReader::push`) and `:575-598` (`read_sse`, whose only size check is at `:592`, on a whole event).
- **What is wrong:** bytes with no line end stay in `buffer`, and `data:` lines with no empty line pile up in `data`, with no limit. "A body above `MCP_MESSAGE_MAX_BYTES` fails the call" is checked only after the event ends.
- **Case (run):** 64 × 1 MiB pushed into `SseReader` with no `\n`: no event and no error. All 64 MiB are held. A remote HTTP server can hold engine memory without bound by sending `data: xxxx…` with no line end.
- **Change:** in `read_sse`, count the bytes read for this answer and fail with `TooLarge` above `MCP_MESSAGE_MAX_BYTES`. Or give `SseReader` a private cap: when `buffer.len()` plus the joined `data` length passes the limit, report it (for example through a private flag that `read_sse` reads after each `push`).

### 5. Major. A `put` that was cancelled lets a second write run beside it (7.1: "One write at a time")
- **Where:** `engine/work/src/secrets.rs:140-155` (`change`). The `tokio::sync::Mutex` guard `_one_write` drops with the future, but the `spawn_blocking` write keeps running.
- **What is wrong:** if the future of `put` is dropped (a command whose connection goes, a `select!`), the next write starts while the old one is still in `write_file`. Both use the one `secrets.json.new`:
  - the second removes the first's file;
  - the first then renames the second's half-written file over `secrets.json`;
  - the second's rename fails with `ENOENT`.
- **Case (run, release build, 1,500 slots of 16 KB):** in 60 rounds of "spawn a `put`, abort it after 0.5 to 18 ms, then `put` again", the second `put` failed in 41 to 56 rounds with `Io(Os { code: 2, kind: NotFound })`. That write landed in the file, but its caller got `INTERNAL`. For a moment `secrets.json` was a file that was neither whole nor synced. A crash at that moment leaves a store that does not parse, which 7.3 then locks against every write.
- **Change:** hold the lock inside the blocking work. Move an `Arc<std::sync::Mutex<()>>` guard into the `spawn_blocking` closure, around `remove`, `create_new`, `write`, `sync`, `rename` and the folder sync. Or run the whole `change` in a `tokio::spawn` and await its handle, so a drop cannot split it. Update the memory from that same task.

### 6. Major. On the device, requests are keyed by `request_id` alone, across hosts (14.4 rules 2 and 11; 15, "A device … cannot answer a request of another device")
- **Where:**
  - `apple/BastionKit/Sources/BastionKit/Tools/DeviceRequests.swift:116` (`running`), `:118` (`timers`), `:379-384` (`findCard` takes the first host that has the ID, in dictionary order) and `:265` (`answer(requestID:decision:)`).
  - `apple/MacApp/Sources/BastionMacUI/AppModel.swift:1079`, `:1635`, `:1638` (`deviceHosts[requestID] = hostID`, last writer wins), `:1672-1686` (`devicePanels[requestID]`) and `:1712`.
- **What is wrong:** the contract does not fix the form of a device `request_id` (14.3 rule 4 says only "gets a `request_id`"; E415b is not merged). Two hosts can therefore send the same ID: two engines with a counter, or a taken-over host that reuses an ID.
- **Case:** host A sends `r1` = `ls` and host B sends `r1` = another command.
  - `deviceHosts["r1"]` becomes B, so A's output goes to host B.
  - `showCard` closes A's panel and shows B's.
  - "Run once" on a card runs whichever card `findCard` finds first.
  - In this one case, a host can cause a run that the owner approved on another host's card.
- **Change:** key every map (`running`, `timers`, `deviceHosts`, `devicePanels`) by `(hostRecord, requestID)`. Have `answer` take the card's host record: the panel holds `card.hostRecord`. If the signature of 21.3 must stay, `receive` should answer `FAILED` to a request whose ID is already in use for another host record. Also ask the lead to fix the device `request_id` as a UUID v4 in 14.3.

### 7. Major. E406: a call can wait with no limit before its wait starts, and the reader cannot read while it writes (6.5 rule 3)
Found by a sub-agent, whose run I relied on.
- **Where:** `engine/agent/src/mcp_client.rs:404-407`. `outgoing.send(..).await` has no time limit; only the `receiver` has one. Also `:469-475` and `:516-527`: the reader awaits `transport.send` inside a `select!` arm, so it does not read during a write.
- **Case (run in `/tmp/e406scratch`):** a transport whose `send` never returns. Calls 0 to 32 time out after about 52 ms, but call 33 was still waiting after 3 s with `wait` = 50 ms, because the 64-slot queue is full. With stdio, a 200 KB `arguments` line can block forever, since the server blocks writing its own large result that nobody reads.
- **Change:** put both the send and the receive under one `timeout(wait, …)`. In `StdioTransport`, a private writer task owns `ChildStdin`, so `send` only hands the message over (as the trait doc says) and reading never waits for writing.

### 8. Major. E403: the panel and the hub disagree about "Too many tools", and a server has no `server:` row to switch it off (10.4 rule 3, 11.1)
Found by a sub-agent, which ran both cases.
- **Where:** `engine/agent/src/tools.rs:812-820` with `:416`, and `:411-414`.
- **Case A:** server `a` is `CONNECTING` with 50 tools, and `b` is `READY` with 51. The hub refuses `b__t048` to `b__t050` with "Too many tools". The panel shows those three as offered, because the tools of a server that is not `READY` use no budget in the panel but do use it in the hub. 10.4 rule 3 allows only one difference between the two lists: the connection.
- **Case B:** a new server with no `tool_state` row gets no `server:` entry. `ToolsDrawerView.swift:98` takes the switch for the whole server from that entry, so the drawer has no such switch (11.1), and 6.1's "the owner turns it off" has nothing to click.
- **Change:**
  - Build the panel's offered/why from `offered_hub_tools`, then lay the connection text over it.
  - Always emit a `server:<name>` row for each server, with `scope` `DEFAULT` when there is no row. 10.4 rule 1 does not place `server:` rows: the lead should write where they go.

### 9. Major. A408: the "Tools" tab of the organization shows one workspace's state and writes the wrong scope (11.2)
Found by a sub-agent; I did not run it.
- **Where:** `AppModel.swift:1485`. The tab reuses the `list_chat_tools` of one chat, so a row whose `scope` is `WORKSPACE` shows that workspace's state, and its "Use the setting of the organization" sends `set_tool_state(O, "", key, INHERIT)`.
- **Case:** workspace W has `builtin:claude:WebSearch` `OFF`. The organization tab shows `OFF`. Inherit removes the organization row, not W's row, so nothing changes. A switch writes an organization `ON` that W's row still hides. With no chat read yet, the tab is empty: it has no server rows, so the owner cannot use 6.1's way out in a new organization.
- **Change:** build the tab's own model. Rows with `WORKSPACE` scope are shown without the workspace state, with no inherit item. The model falls back to the known servers and the hub rows, and calls `list_chat_tools` on a chat of that organization when the sheet opens.

### 10. Minor. HTTP: the DELETE at the stop can wait `MCP_CALL_MAX`, and an SSE answer has no total time limit (6.3 rules 3 and 8)
- **Where:** `mcp_http.rs:887-889`, where the DELETE uses `shared.waits` (answer = `MCP_CALL_MAX`, 600 s); 6.3 rule 3 says at most `MCP_CONNECT_WAIT`. Also `:579`, where the timeout is per frame, so a server that sends one byte every few seconds keeps the spawned `perform` task and its connection alive after `McpClient::call` timed out.
- **Change:** use `waits.connect` for the DELETE head and body. Put the whole `read_sse` under `waits.answer`.

### 11. Minor. HTTP: `send` spawns each POST, so `notifications/initialized` and `tools/list` race (6.4 rule 1)
- **Where:** `mcp_http.rs:138-146`.
- **What is wrong:** `McpClient::start` sends `notifications/initialized`, then `tools/list`. Each becomes its own task and connection, so the server can get `tools/list` first. A strict server refuses a request before `initialized`. Not run against a strict server.
- **Change:** run the POSTs of notifications in order, before the next message (a small private queue), or await the `202` of a notification inside `send`.

### 12. Minor. OAuth: a remote server can name an `https` endpoint on loopback or the tailnet (8.1)
- **Where:** `oauth.rs:321-323` (`allowed`).
- **What is wrong:** the rule bans `http` on loopback for a remote server, but `https://127.0.0.1:8443/…` or `https://localhost/…` passes, so a remote server can make the engine `POST` the registration body or a token form to a local service. TLS must validate for that name, which limits the harm. The contract states its reason ("a remote server must never make the engine POST to a local service of the host"), but its rule covers only `http`.
- **Change:** for a non-loopback server, refuse every loopback host whatever the scheme. The lead decides whether this belongs in 8.1's rule.

### 13. Minor. The catcher sets `allowLocalEndpointReuse` (8.5 rule 1)
- **Where:** `OAuthCatcher.swift:64`.
- **What is wrong:** with address and port reuse on, another local process may bind the same `127.0.0.1:<port>` and take connections. The code that such a process would steal is useless without the engine's verifier, but nothing needs reuse for a port that the system chooses. Not run.
- **Change:** remove the line.

### 14. Minor. The catcher has no guard for a second `redirect(forState:)`
- **Where:** `OAuthCatcher.swift:190-191`.
- **What is wrong:** a second call overwrites `redirectContinuation`, so the first is never resumed: a leaked continuation, and a task that hangs.
- **Change:** resume the old continuation with `.stopped`, or refuse the second call.

### 15. Minor. E416: a cancelled run leaves the process group alive
- **Where:** `engine/work/src/device_run.rs:68`. `kill_on_drop(true)` sends `SIGKILL` to the shell only.
- **What is wrong:** when the future of `run_device_command` is dropped, for example when the app's local connection ends, the children that the command started keep running.
- **Change:** a small private guard that sends `SIGKILL` to the group on drop, until the process was waited for.
- **Note:** the test `e416_time_limit_stops_the_group` was changed. The lead allowed exactly that change (its card's review note): it no longer checks the exit code or the signal after the time limit.

### 16. Minor. E409: the store and the doctor disagree about a symlink
- **Where:** `secrets.rs:213-214` (`metadata` follows a link) and `doctor.rs` (`symlink_metadata` does not).
- **Case:** `state/secrets` is a symlink to a folder. The engine uses the target and sets it to 0700. The doctor fails with "is not a folder".
- **Change:** refuse a symlink in `make_folder` (an `Err`, so the store does not open), or follow it in the doctor. Refusing is safer. Also note what the lead accepted at merge: after a failed folder sync, `put` returns `Err` although the value is in the file and in memory.

### 17. Minor. E401: an "Always" can move to another tool whose cleaned name is the same (5.1 rule 4, its reason)
Found by a sub-agent; this is a gap in the contract.
- **Where:** `engine/store/src/tools.rs:339-347`.
- **Case:** the old tool `x.y` holds `notion__x_y = always`. The new list drops `x.y` and adds `x_y`, which gets `notion__x_y`. The name did not leave the list, so no reset happens, and the "Always" now covers `x_y`.
- **Change:** reset unless the same `(tool, hub_name)` pair is in the new list. The lead must confirm this in 5.1 first.

### 18. Minor. Other small points that sub-agents found and I read
- `store/src/tools.rs:168`: `now_ms` is thrown away, so `changed_ms` of a reset row keeps its old time. A rename onto an existing key fails with a raw `INTERNAL` (`:213-220`).
- `agent/src/tools.rs:316-331`: OFF names are added for every family (10.3 says Claude), and `builtin:claude:mcp__bastion__…` is not filtered.
- `agent/src/hub.rs:459-460`: `[Bastion cut this result: <n> bytes left out]` counts text only. An image of 300 KB gives `0 bytes left out`.
- `hub.rs`: `step` refuses non-object `arguments` for `workspace_info`, where `handle` answers. 5.3 contradicts itself here.
- `mcp_client.rs:461-465`: one line that is too large fails every waiting call, but 6.2 rule 5 says only the call it answers fails. The unit variant `TooLarge` cannot carry the `id`: a gap in the contract.
- `cli/src/mcp.rs:116`: `read_until` holds a whole stdin line before the size check (inherited from E40).
- `mcp.rs:132-139`: the -32000 line is not in the contract's key order, and a large integer `id` becomes a float.
- `ToolsDrawerView.swift:496-502`: a locked row can still get a menu.
- `AppModel.swift:1251` and `:269`: "Counts from the next prompt." stays after a failed command and moves to another chat's row.

## Checked and found as the contract says
- **E409:**
  - The folder is made 0700, or set to 0700 with a log line.
  - The file is made 0600 at creation (`create_new` with `mode`), then written, synced, renamed, and the folder synced.
  - A stale `.new` is removed first.
  - A file that does not parse opens empty, refuses writes and is never written over.
  - Serde errors log only the line and column.
  - `Secret`'s `Debug` prints only its length.
  - `SecretError` never holds a value.
  - Every file call runs in `spawn_blocking`.
  - The doctor reads no value and names only the count.
- **E407:**
  - The URL is checked again in `new` and `request` (`https`, or `http` only for `127.0.0.1`, `::1` and `localhost`; no `@`, no `#`).
  - `rustls` uses the native roots, with an empty set as an error, the safe default versions, the ring provider and no client auth. The name check is normal (`ServerName` from the host).
  - A `3xx` is `Redirect` and is never followed.
  - `at` is always origin plus path. Header values and tokens appear only in request headers. No `Display` holds a cause.
  - The body is capped while reading for the JSON and `request` paths.
- **E408:**
  - PKCE: 32 random bytes as 43 base64url characters, an S256 challenge that matches the RFC 7636 example, `state` as 64 hex characters compared in constant time, and the flow kept after a mismatch.
  - The `issuer` must equal the issuer used, `resource` is compared without its query, and every endpoint is checked before use.
  - The token form posts `resource` without its query, and the authorize URL holds no query of the server URL.
  - A new client stays in the `Flow`.
  - A token and a code never go into a log or an error. The logs are `?error`, whose fields hold origin and path only.
- **E416:**
  - The login shell comes from the user database (`id -P` or `getent`, run in `spawn_blocking`) with `-l -c`, `HOME` set to `home`, `ZDOTDIR` removed, `TERM=dumb` and stdin `/dev/null`.
  - stdout and stderr share one socket pair, and the process gets its own group.
  - At the time limit: `SIGTERM` to the group, `STOP_STEP_WAIT`, `SIGKILL` to the group.
  - The output is capped and still drained, and the drain is limited by `TOOL_DRAIN` after the end.
  - The log holds only lengths, the exit and the time.
- **A404:** it binds `127.0.0.1` only, enforces the request cap before the end of the head, answers 404 for another path or method, closes itself after the wait, and keeps every field of `CatcherState` under `lock` (checked line by line). `mayOpen` refuses user parts, other schemes, and loopback `http` for a remote server.
- **A406:**
  - The allow list is a file of the app keyed by `HostRecord.id`, compared byte for byte (UTF-8, not Swift `==`), and written to a new 0600 file that is then renamed.
  - "Always" needs `allowAlways`, both on the card and for a run by the list.
  - Rule 10 is checked before every run, including a run by the list.
  - Answers are cached `DEVICE_PENDING_MAX × 4` per host, and nothing runs twice.
  - A reset replaces the cards, and a host gets at most 4 cards.
  - Cc, Cf, Zl and Zp are escaped in the command and in the other host texts.
  - The panel cannot become key or main, has no key equivalent, and arms "Run once" and "Always" after `DEVICE_CARD_ARM` from the panel's own clock (a host cannot shorten it). A card that shows again is made again, which arms it again.
  - `Connection` refuses another `host_id` (no register, no subscribe, a log line and an event), unregisters at each connection when the switch is off, and subscribes only after a register answered.
- **Hygiene:**
  - No `not_built`/`notBuilt` is left for these cards.
  - No `unwrap()` or `expect()` before `#[cfg(test)]` in the changed Rust files.
  - No `try!` or force unwrap in the changed Swift sources. The `fatalError` calls are all `init(coder:)`.
  - No AppKit in BastionKit.
- **Test changes:**
  - `e416_device_run.rs` was changed, and the lead allowed it.
  - `A402ToolsDrawerTests.swift` was changed as card A402f allows.
  - `A403ServersSheetTests.swift` was changed by the lead (`53d2b35`).
  - None of the new tests mocks what it tests.

## Checked by running
- `cargo test -p bastion-work e409_`: 8 acceptance + 4 unit tests ok. `e416_`: 14 + 2 ok.
- `cargo test -p bastion-net e407_`: 15 + 5 ok. `e408_`: 23 + 5 ok.
- `cargo test -p bastion-cli e405_`: 7 ok. `e409_`: 1 ok.
- `cargo test -p bastion-agent e403_`: 25 ok. `e404_`: 14 ok. `e406_`: 12 ok. Sub-agents also ran `e40_` (ok).
- `cargo test -p bastion-store e401_`: 12 ok. `e402_`: 10 ok.
- `cargo test -p bastion-core e409_`: 1 ok.
- Sub-agents ran `clippy -D warnings` and `fmt --check` on the agent, cli and store crates: clean.
- `swift test --package-path apple/BastionKit` with the filters `a401_` (11), `a403_` (9), `a404_` (13), `a406_` (22), `a407_` (6): all passed.
- `swift test --package-path apple/MacApp` with the filters `a402_` (16), `A402` (18), `a403_` (7), `a405_` (15), `a406_` (2), `a407_` (2), `a408_` (4): all passed.
- Experiments, with the results given in findings 2 to 5 and 7 to 8:
  - the catcher with an early wrong state;
  - two refreshes against a rotating token server;
  - 64 MiB into `SseReader`;
  - a cancelled `put` followed by a second `put`;
  - E406 with a stuck transport (sub-agent);
  - E403 budget and `server:` rows (sub-agent).

## Not checked
- The full gate, the whole Swift test suites (only the part 4 filters), and `cargo test --workspace`.
- TLS against a real server and macOS trust settings. The certificate test ran only inside `e407_`.
- Notion, or any real OAuth server. I did not check whether real servers rotate refresh tokens (finding 3 assumes so).
- The app by hand: the panel on screen, focus, Return/Space on a real card, and notifications.
- Findings 6, 9, 11, 13 and 15 were found by reading, not by running. Finding 6 depends on how E415b makes request IDs.
- E405, E406, E401/E402, E403/E404 and the A401 to A408 UI were read in depth by sub-agents. I read their reports and checked two of their claims with grep: blocker 1, and finding 8's `server_entry` condition.

## Done
- Read the part 4 diff against `CONTRACTS-4.md` and the cards, with the most care on E409, E407, E408, E416, A404 and A406.
- Ran each card's acceptance and unit tests (Rust and Swift).
- Ran five experiments that confirm findings 2, 3, 4 and 5, plus 7 and 8 through sub-agents.
- Wrote 18 findings: 1 blocker, 8 major, 9 minor.

## Not done
- No fixes: the card allows only this report.
- No full gate, no whole Swift suites, no test against a real server or TLS.
- No run of the app.

## Not sure
- Finding 6: the risk is real only if two hosts can produce the same `request_id`. With UUIDs from E415b it is only hardening, but the contract does not say UUID.
- Finding 3 assumes the server rotates refresh tokens, as the e408 test models it. Notion was not checked.
- Finding 5 needs a `put` future to be dropped. Whether E410 or the command loop can drop one is not merged yet; the race itself is shown.
- Findings 8B and 17, and parts of 18, are gaps in the contract: the lead should decide the rule before anyone changes the code.
