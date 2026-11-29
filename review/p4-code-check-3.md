# P4R3: the last check of the part 4 code that no checker read

Read as a stranger at `bbf41b9`, against `CONTRACTS-4.md`. In scope: E419 (the wiring and its guards), F2E (`bf34437`), round 7 of chain CA (`083e663`, notes in `review/p4-chain-notes/fixes-2.md`), E418 (`0dd94f2`), the merge of `engine/cli/src/mcp.rs` with main's #11 (`e975e4a`), the SIGINT restart of `scripts/gate.sh`, and the four known gaps of the card. Findings of `review/p4-code-check-1.md` and `-2.md` are not repeated.

Two sub-agents helped:
- One read E418 (item 3).
- One read the F2E diff (item 2, F2E part).

I checked every finding of theirs that is below again myself, against the code. Two of them I also ran as copies of the code (findings 1 and 9).

**Result.** No blocker and no major finding. The E419 guards hold against every way I tried. There are 13 minor findings, and the four known gaps are answered in their own section.

## Findings

### 1. Minor. The merge with #11: an over-limit line of spaces with a `\r` inside it is skipped as blank
`engine/cli/src/mcp.rs:358` (`read_line_capped`), with `line_of` at `:375`.

- **What is wrong:**
  - `read_line_capped` keeps `LINE_KEEP` bytes of a line. Past that, it sets `cut` only for a dropped byte that is not a space, a tab or a `\r`. So a `\r` in the middle of the dropped part counts as blank.
  - Main's version (`e975e4a`, `Line::pass`) accepted a `\r` only as the last byte before `\n`.
  - Rule 2 skips a line that "holds only spaces and tabs". A `\r` that is not the line end is neither.
- **Case:**
  - Input: `" \t" × 262,146`, then `"\r \n"`, sent as one line.
  - Part 4 skips it and writes nothing. Main wrote `TOO_LARGE`.
  - The same holds when the line has `LINE_KEEP − 1` spaces, then `\r`, then more spaces. The kept `\r` is then stripped as if it were the line end.
  - I ran main's three lost unit tests against a copy of part 4's `read_line_capped`, `line_of` and the decision of `run` (std `BufRead` in place of tokio, same logic; `/tmp/p4r3-mcp/main.rs`):
    - The inputs of `lead_the_limit_counts_the_message_without_its_line_end` match main.
    - So do those of `lead_a_line_past_the_limit_is_not_held_and_the_next_one_is_sent`.
    - So do the blank lines of `lead_a_blank_line_past_the_limit_is_still_skipped`.
    - Its line `"{spaces}\r \n"` gives `blank`. Main gives `too large`.
- **The rest of #11 in this file:**
  - The memory bound is kept, as `LINE_KEEP`.
  - Pings while stdin is idle are kept, as the timer of the one loop. `cli/tests/lead_mcp_bridge.rs` is still there and passes: 2 of 2.
  - Lost: #11's `keep_alive` waited for the pong (2 × `PING_INTERVAL`) and ended when none came. Part 4 drops the pong, as CONTRACTS-4 5.5 rule 6 says. This is a choice of the contract, not a loss to fix.
  - Lost: the three `lead_` unit tests of `mcp.rs`.
  - The doc comment of `run` (`:42`) says lines are "read in a task of its own … because a read of a line is not cancel-safe". The code reads in the `select!` with `read_line_capped`, which keeps its state in `raw`/`cut`.
- **Change:**
  - Keep a third state beside `cut`: "the last byte dropped or kept was a `\r`". When it is true, any later byte of the same line before `\n` sets `cut`. Clear it at the line end.
  - Bring back `lead_a_blank_line_past_the_limit_is_still_skipped`, written against `read_line_capped`.
  - Fix the doc line.

### 2. Minor. E418: `wait_until` runs its store query only once
`tests/p4/lib.sh:81-91`, used at `tests/p4/done-mcp.sh:42-43` and `tests/p4/done-run-agent.sh:36`.

- **What is wrong:** `wait_until "…" "$wait_s" test "$(q "…")" = 1`. The `$(q …)` is expanded once, before `wait_until` starts. The loop then runs `test` again on the same text.
- **Case:** `done-run-agent.sh:36`. The nested chat row is written a few milliseconds after `approval_resolved`, so the query can run before it exists. The script then sleeps `WAIT_S` (300 s) and fails "did not happen in time" while the row is in the store.
- This gives false fails only, never a false pass. The sub-agent showed it with a copy of `wait_until`; I read it.
- **Change:** put each query in a function that the loop calls, e.g. `nested_made() { test -n "$(q "select chat_id from chat where parent_chat_id = '$chat' limit 1")"; }`, then `wait_until "…" "$wait_s" nested_made`. The same for the tool count at `done-mcp.sh:42-43`.

### 3. Minor. E418: `done-device.sh` passes with no card on the 16
`tests/p4/done-device.sh:34-39`

- **Case:**
  - The 16 has `hostname` (with the home folder) in its allow list for this host, and "Always" is on (14.4 rule 6).
  - The request is answered `ALLOWED_BY_LIST` with no card. The result text of 14.7 is the same `exit code 0 …`.
  - Every check passes, and item 5 of section 20 ("after the approval card on the 16") is reported done with no card.
- **Change:** after the turn, check the host log line of `device_tool.rs:537` for this chat:
  ```
  grep 'device_run: the device answered' "$engine_log" | grep "$chat" | tail -1 | grep -q 'decision=RunOnce'
  ```
  Or ask the owner "Did a card show, and did you click Run once? (y/n)".

### 4. Minor. E418: `done-mcp.sh` says PASSED when step 3 was skipped
`tests/p4/done-mcp.sh:79-85`, `tests/p4/lib.sh:158-161`

- **Case:** without `PART5=1`, the Codex and OpenCode half of item 1 does not run. The last line is still `DONE_MCP PASSED: …`, and only an earlier `skip` line says otherwise.
- **Change:** keep a `skipped` list, and have `finish` print `PASSED, except: step 3 (skipped)`.

### 5. Minor. E418: a race in the `hub-outside` case of the contract suite
`tests/chat/contract-suite.sh:219-220`

- **What is wrong:**
  - `listed 1` is true as soon as `echo_mcp.py` has logged the `tools/list` request. It logs before it answers (`tests/p4/echo_mcp.py:81`).
  - The engine writes the `mcp_tool` rows only after the reply.
- **Case:** the `sqlite3` read on the next line comes first, and the suite fails "the store has no echo__say" with nothing wrong. This is a false fail, not a false pass.
- **Change:** poll it, e.g. `stored() { [ "$(sqlite3 "$db" "select hub_name from mcp_tool where tool = 'say'")" = echo__say ]; }; wait_for "echo__say in the store" 30 stored`.

### 6. Minor. F2E (check 2, finding 13): a full queue now turns the device tool off until the app connects again
`engine/work/src/device_tool.rs:56-64` (`deliver` kicks), `engine/net/src/conn.rs:743` (the stream ends with "The device tool is off for this device."), `apple/BastionKit/Sources/BastionKit/Connection/Connection.swift:1221-1226` and `:976-1012`.

- **What is wrong:**
  - F2E ends a subscription whose queue is full. Its comment says that "the device subscribes again and gets the truth in its reset".
  - The app does not subscribe again. On the `stream_error` it sets `deviceHandle = nil` but keeps `deviceHave == .on(name)`, so `syncDeviceSteps` sees nothing to do.
  - Only a new connection (`deviceHave = nil` at `:756`/`:795`) subscribes again.
- **Case:**
  1. The outbox of the device's connection is slow, so 8 events wait unread (4 requests and their `cancelled`).
  2. A 9th event comes, and the host ends the stream. The device shows "not connected".
  3. Until that connection drops, every `device_run` gets "<name> is not connected now. It must be awake, with Bastion open.". The app shows the notice "the device tool stopped (…): The device tool is off for this device.", which is not true.
  - Before F2E, one request was lost. Now the tool is off for every request until the app connects again.
- **The test:** `e415b_a_full_queue_ends_the_subscription` passes only because it subscribes again by hand.
- **Change (one of):**
  - In `conn.rs` `device_stream`, when `recv()` gives `None` and the device still has its row, call `upper.watch_device(&caller)` again and send a new `resume_reset`.
  - In Swift, on a device `stream_error` while `deviceWant` is `.on`, set `deviceHave = nil` and call `syncDevice()` once per connection.

### 7. Minor. F2E (check 2, finding 4): `finish_mcp_login` checks the row before the token exchange, not before the write
`engine/work/src/mcp_servers.rs:694-739`

- **What is wrong:**
  - The check of transport, auth and `flow.discovery.resource` against `row.url` (`:710-714`) uses the row read at `:694`.
  - Then `oauth::exchange` runs, a network call of up to the OAuth waits. No row is read again before `set_oauth_client` (`:726`), `secrets.put(.., "oauth", ..)` (`:735`) and `launch` (`:738`).
- **Case:**
  1. The browser of a login for `https://mcp.a.com/mcp` comes back, and `finish_mcp_login` starts its exchange.
  2. Meanwhile `upsert_mcp_server` from another connection changes the URL to `https://mcp.b.com/mcp`. It runs beside, so nothing waits.
  3. `lost_trust` removes `oauth`, which is empty anyway.
  4. The exchange ends. a.com's token is written to `oauth`, and the server is launched at b.com. `OAuthTokens::stored` compares the row URL with the URL of its connection, b.com on both sides, so a.com's token goes to b.com in the first request.
  - 6.1 says "a token and a header value are for one site".
- **Change:** after `exchange`, read the row again and repeat the same three-part check before `set_oauth_client` and the two `put`s. Dropping the flow in `upsert_mcp_server` (the known gap) does not close this: the flow was already taken.

### 8. Minor. F2E (check 2, finding 21): `upsert_mcp_server` removes the lost secrets before the check that can refuse the write
`engine/work/src/mcp_servers.rs:520-533`

- **Case:**
  1. Connection A edits server X: a new URL (so `oauth` is lost) and the new name "Y".
  2. At the same moment, connection B adds a server named "Y".
  3. A's first check passes. The loop at `:523` removes X's `oauth`. The check again in the closure (`:531`) then refuses A with `ALREADY_EXISTS`.
  4. X keeps its old URL and is launched again (`:543-550`), but its login is gone: `NEEDS_LOGIN`.
  - Before F2E, the removal came after a successful write.
- **Change:** run `checked(&s.mcp_servers()?)` again, read-only, just before the removal loop, and keep the check in the closure. Or remove the slots after the closure, before `launch`. The runner was told to stop at `:516-518`, so nothing reads them in between.

### 9. Minor. E410 (found while checking F2E's fix of finding 20): a cut secret reaches `stderr.log`
`engine/work/src/mcp_servers.rs:1683` (`keep`), `:1721-1729` (`emit`), `:1743` (`redact`)

- **What is wrong:**
  - `copy_stderr` keeps `AGENT_STDERR_LINE_MAX + SECRET_MAX_BYTES` = 20,480 raw bytes of a line.
  - `redact` turns each whole match into the 8 bytes `<secret>`. Only then is the text cut at 4,096.
  - The shrink pulls bytes from past raw position 4,096 into what is written. Among them is a secret that was cut at 20,480, so it never matched.
- **Case:**
  - A 41-byte token is printed 600 times on one stderr line.
  - The kept bytes are 499 whole copies and the first 21 bytes of the 500th.
  - The written line is `<secret>` × 499 (3,992 bytes), then `s3cr3t-0123456789-abc`, which is 21 bytes of the token in clear.
  - I ran this on a copy of the three functions (`/tmp/p4r3-stderr/main.rs`).
  - 7.4 rule 2 says a secret is never in `stderr.log`. For a 1,000-byte secret, 17 copies on one line are enough.
- **Change:** write out only raw positions below `AGENT_STDERR_LINE_MAX`, with a match that starts there giving `<secret>`. Each such match is whole, because `keep − AGENT_STDERR_LINE_MAX = SECRET_MAX_BYTES`.

### 10. Minor. E419: the start changes `secrets_set` in the snapshot with no event
`engine/work/src/engine.rs:441-460`

- **What is wrong:**
  - `publish_everything` builds `mcp_servers` before the protected store is open, so every `secrets_set` is empty.
  - The start task then writes the real slots into the snapshot with `None`, so no event goes out.
  - Section 2 says `mcp_server_upserted` is sent "when its … `secrets_set` changes".
- **Case:**
  - The app starts its Local engine and subscribes to `host` in the moment between `set_upper` and the task's `publish`.
  - For a server that is off (no state change follows), the edit sheet shows its secure fields as not "Set" until some later event of that server.
  - An enabled server is corrected by its first `mcp_server_upserted` (`CONNECTING` → `READY`).
  - The writer of E419 named this under "Not sure". I read it; I did not catch the moment in a run.
- **Change:** in the task, one `publish` for each server whose slots are not empty, returning `Event::McpServerUpserted(server.clone())`. Or open `secrets()` before `publish_everything`, which is one small file read.

### 11. Minor. 4.2 rule 3: the tool rows of a workspace removed by `remove_project` stay
`engine/work/src/engine.rs:1150` (`remove_project` of a plain folder removes its one workspace with `Store::remove_workspace`), and `engine/work/src/create.rs:368`.

- **What is wrong:** only `delete_workspace_rows` (E419) removes `tool_state` rows and calls `ToolMemory::remove_workspace`.
- **Case:**
  1. The owner turns `WebSearch` off in the tools panel of a chat of a plain folder. The row is `(O, W, builtin:claude:WebSearch)`.
  2. He removes the project.
  3. The row stays in the store and in `ToolMemory` until the organization goes.
  - No chat can reach it, because workspace IDs are never reused, so the effect is rows that nothing uses.
  - The contract names only `delete_workspace`.
- **Change:** add `DELETE FROM tool_state WHERE workspace_id = ?1` to `Store::remove_workspace`, and call `memory.remove_workspace` beside it in both callers. Or say in 4.2 rule 3 that only a delete removes them.

### 12. Minor. E406 (found while checking the logs of `oauth.rs`): the origin and path of a server URL reach the engine log at debug level
`engine/net/src/mcp_http.rs:971`: `tracing::debug!(at = %at, "the answer of the DELETE at the stop took too long")`.

- **Case:**
  - `BASTION_LOG=debug`, and a server that is slow to answer the `DELETE` at a stop.
  - The log line holds `https://host/path…` of `McpServer.url`. Some services put their key in the path.
  - Section 15 says the URL is never in the log of the engine; it names a server by its name. The default level is `info` (`bastiond.rs:405`), so a default engine is not hit.
- **The logs of `oauth.rs` itself:** every log of round 7 there uses `%error` (the fixed texts of section 18). The `TokenFailed`/`RegistrationFailed` causes are fixed texts, and no other log there holds a URL.
- **Change:** drop `at` from that line.

### 13. Minor. Small points
- **`scripts/gate.sh:23`:** the restart runs `bash` from the `PATH`, not the `#!/bin/bash` of the file.
  - In the builder sandbox, `PATH` starts with `lead-bin:/opt/homebrew/bin` (`scripts/sandboxed.sh:38`). A Mac with Homebrew's bash would run the gate under bash 5 after the restart and bash 3.2 before it.
  - This Mac has only `/bin/bash`, so nothing differs today.
  - Change: `-- "$BASH" "$0" "$@"`.
- **Stale comments:**
  - `engine/work/src/chats.rs:772` ("P4.0: the body does nothing. Card E413 writes it.").
  - `engine/work/src/engine.rs:427-429` ("Card E415a writes it; until then it does nothing").
  - The `mcp.rs` doc of finding 1.

## The four known gaps (item 6)

1. **An open OAuth login is not cancelled when its server changes (F2E, finding 4).**
   - **It matters little now.** F2E's check after `take` (`mcp_servers.rs:710-714`) refuses a flow whose server is no longer HTTP with OAuth at the flow's resource. The flow left behind only waits out `OAUTH_LOGIN_WAIT`.
     - It blocks nothing: a new `begin_mcp_login` of the same server removes it (`oauth.rs:198`).
     - Its finish is refused with "The login took too long, or the engine restarted. Log in again.", which is safe but says the wrong reason.
   - **The hole that is left** is finding 7, the window of the exchange. Cancelling the flow at the upsert would not close it.
   - **Smallest fix:** finding 7's check again after `exchange`. Removing the flow in `upsert_mcp_server` when `lost_trust` is true (a `Flows::forget(server_id)`) only gives a better text.
2. **`McpClient::close` waits on a bounded queue, bounded only from outside (F2E, 5b).**
   - **It does not matter today.** `Link::close` (`mcp_servers.rs:942-949`) is the only caller. It bounds `close()` with `AGENT_STOP_WAIT` and then always runs the stop sequence of the process. `end_runner` aborts a runner at `AGENT_STOP_WAIT × 2 + AGENT_KILL_WAIT` (12 s, `:906-908`), and dropping `Process` kills its group.
   - `close()` sets `closed` before it waits (`mcp_client.rs:398`), so no new request goes out meanwhile.
   - The cost is time only: up to 12 s more at an engine stop, before `stop_agents`' own 12 s. That is within the `ExitTimeOut` of 30 s of `deploy/launchagent.plist.template:31`.
   - **Smallest fix:** `try_send(Outgoing::Close)` in `close()`, since the `closed` flag already stops new requests, so that no future caller can hang. Or one doc line on `close` saying that a caller must bound it.
3. **The organization's Tools tab guesses a `WORKSPACE` row's organization value (F1A, finding 9).**
   - **It matters.** `AppModel.organizationToolsModel` (`apple/MacApp/Sources/BastionMacUI/AppModel.swift:1617-1641`) shows every `WORKSPACE`-scoped row of the sampled chat as `ON`/`DEFAULT`.
   - **Case:**
     - The organization has `hub:notion__create_page` = `always`. The workspace of the chat that the app read has `on` for it, because the owner wanted a card there.
     - The organization tab shows "Ask each time", while in every other workspace the tool runs with no card. A switch also shows `ON` for an organization row that is `OFF`.
     - The owner reads the wrong state at the scope where he makes his choices.
   - **Smallest fix in the app only:** show such a row with no state mark and a note "Set for one workspace. Open the tab from a chat of another workspace to see the organization's." Keep the On/Off/Always items, which write the organization scope. Do not guess.
   - **The real fix:** a field `organization_state` in `ToolEntry`, filled by `chat_tools` from the `(O, '', key)` row. That is a schema change.
4. **The device tool's name of this Mac cannot be changed (A408).**
   - **It matters little.** The name is `Host.current().localizedName`, read once per run of the app (`static let deviceName`, `AppModel.swift:1704-1708`).
   - **Case:**
     - Two devices of one host have the same computer name, as two MacBook Pros of one owner can by default.
     - The second gets `ALREADY_EXISTS`. The app shows "the device tool stopped (…)" and does not try again on that connection (`Connection.swift:1003-1009`).
     - The way out is outside Bastion: rename the Mac in System Settings, then quit and open the app.
   - 14.2 rule 2 says the owner can change the name "in the same menu".
   - **Smallest fix:** a "Name of this Mac…" item in the host menu. It saves the name beside the switches (`DeviceToolSwitches` gains an optional `name`), passes it to `setDeviceTool`, and registers again (safe to repeat; it updates the name).

## Checked and found as the contract says

- **E419, "Use the app."** (`engine.rs:828-857`):
  - The guard runs in `execute_command` before the stored results and before `run`.
  - Every connection reaches the upper engine through `execute_from` with the `Caller` of its `hello` (`conn.rs:226-231`, `:348-352`). The only path with an empty `device_id` is `Upper::execute` of tests.
  - Ways around it that I tried and that fail:
    - `HUB-…`, a leading space, or any other form of a hub ID goes to the agent path, which matches `st.pending` exactly, so it finds nothing.
    - The cli over the tailnet is refused at the handshake (`conn.rs:395-396`).
    - No other command gives an `ALLOW_*` outcome. There are two answer paths only: `chats.rs:2055` and `hub_approval.rs:270`.
    - `set_tool_state`, the server commands and the sub-agent commands are all in the list. `list_chat_tools` and `read_subagent` stay open, as the test wants.
  - **Around it in more than one command** (accepted by section 15, which keeps no promise beyond `bastion chat allow`):
    - `bastion token new x` writes a new device token into the devices file with no engine (`bastion.rs:499-507`).
    - With that token, a small client of its own on the local socket is not the cli, and passes the guard.
    - `bastion pair allow` (part 7, run by the cli) is a second such path.
- **E419, devices:**
  - `register_device`, `unregister_device` and `answer_device_run` are refused for the local socket and the cli. The `device` stream is refused by `check_caller` (`device_tool.rs:155-162`), which also refuses an empty ID.
  - `answer_device_run` matches the waiting request to `caller.device_id` (`:432-435`).
  - `run_device_command`: a `Host` role refuses it, as do the WebSocket and the cli. `bastiond` maps `--role local` to `EngineRole::Local` and `host`/`keeper` to `Host` (`bastiond.rs:160-163`). A Local engine has no tailnet listener.
- **E419, start and stop:**
  - The secrets, then `start_mcp_servers`, beside the start. A `Corrupt` file starts the engine (`e419_corrupt_secrets_file_still_starts`).
  - `stop_agents` sets `stopping`, then `stop_mcp_servers`, then the agents.
  - `launch` checks `chats_stopping()` under the entries lock. `stop_mcp_servers` collects and halts under the same lock. So no runner starts after the stop, and none is missed.
  - Commands are refused after the stop (`engine.rs:1427`).
- **E419, snapshot:**
  - The servers by name, the sub-agents by organization, family and name, with the prompt not read (`SUBAGENT_LIST_COLUMNS`), and the devices by name with no case.
  - `e419_snapshot_has_part4_lists` checks the lists as the commands keep them, not the start. A test checks the start's servers (`e419_start_connects_enabled_servers`) and devices (`e415a_`), but none checks the start's sub-agents. The code is right by reading.
- **E419, delete:** `delete_workspace_rows` removes the rows in the same transaction. `tool_memory()` is taken before the closure, and `remove_workspace` runs inside it.
- **E419, the leak test:** it covers both servers, the stderr of the stdio one ("token is <marker>"), every client message on the wire, every file under the root but `state/secrets/`, the arguments, and the log (a global capture subscriber).
- **Round 7, `hub_approval.rs`:**
  - `Inner::questions` replaces the static map.
  - The lock order is always chat lock, then the questions lock, with no `.await` under the std lock.
  - The `Asking` drop guard takes the waiter and spawns `close(CANCELLED, AGENT)`. On every normal path the waiter is already gone, so it does nothing.
  - `write_question` checks `turn.is_some() && !interrupted` and records the note under the same chat lock. `interrupt_chat` sets `interrupted` and calls `end_chat` under one lock (`chats.rs:2027-2039`), so a call that registers after the end finds the turn closed or interrupted.
  - `answer_engine_question`: pending, then take, then "Always", then the note, then the hand-over, all under the chat lock. A failed write drops the waiter, and the call replies "Bastion could not ask the owner…".
  - `biased` with the end first. `Asked::Run if guard.is_ended()` runs nothing.
- **Round 7, the rest:**
  - `notes_events::note_hub_approval`: `REQUIRES_ACTION` and `add_approval` only with an open turn.
  - `Store::insert_chat_with` is one transaction; its test uses a failing trigger.
  - `secrets.rs` reads the file before each write under the write lock and refuses `Corrupt` when it does not parse. A missing file is written again from memory. This is in line with 7.3.
  - `oauth.rs` logs fixed texts only (see finding 12).
- **F2E:** the sub-agent checked findings 2, 3, 5 to 7, 11, 12 and 14 to 23 of check 2 at HEAD. I read its points for 2, 5 (the deadline, `Link::close`), 6 and 20 again: they are fixed.
  - The new faults are findings 6 to 8 above.
- **E418:**
  - `e418_hub_outside.rs` uses the real engine and real stdio and HTTP servers. Only `claude` is a stand-in.
  - `journal.py` reads the real record head (`<IBQI`, the CRC over bytes 4 to 12 and the payload, source 1 and 3).
  - The greps match the line formats of `bastion chat read`. `count_events … || true` never makes a false pass, because each `= 0` check sits beside a positive check.
- **`scripts/gate.sh:21-24`:**
  - Run with `&`, a copy of the snippet starts again with `INT`/`QUIT` at `DEFAULT`. Perl shows them `undef`; without the restart they are `IGNORE`.
  - The arguments with spaces and the PID are kept. `"$@"` with no argument works under `set -u` on bash 3.2.
  - The gate itself starts nothing with `&`. With no perl it goes on as before.

## Checked by running

In `engine/`, at `bbf41b9`, no source changed. The machine had a load of about 14 from other sessions.

- `cargo test -p bastion-work --test e419_wiring`: 11 of 11 pass.
- `cargo test -p bastion-work --test e411_hub_approval`: 19 of 19 pass. These include `e411_no_open_turn_asks_nothing` and `e411_dropped_call_closes_its_question`.
- `--test e410_mcp_servers`: 35 of 35 pass. The two tests with the prefixes `e410_no_server_starts_after_the_stop` and `e410_corrupt`, run alone first, pass.
- `--test e415b_device_run`: 15 of 15 pass.
- `--test e418_hub_outside`: 3 of 3 pass.
- `--lib`: 176 of 176 pass.
- `cargo test -p bastion-agent --test e411_notes`: 3 of 3 pass.
- `cargo test -p bastion-store --lib e414_`: 1 of 1 passes.
- `cargo test -p bastion-net --lib e408_`: 7 of 7 pass.
- `cargo test -p bastion-cli --test lead_mcp_bridge`: 2 of 2 pass (main's #11 tests on part 4's `mcp.rs`).
- `--test e40_mcp --test e405_mcp_calls`: 8 and 6 pass.
- `--lib mcp::`: 9 of 9 pass.
- `bash -n` on `scripts/gate.sh`, `tests/p4/*.sh` and `tests/chat/contract-suite.sh`: all ok.
- **Copies of the code, built with `rustc` in `/tmp`:**
  - Finding 1: `/tmp/p4r3-mcp/main.rs`. Main's inputs match except the `\r` line.
  - Finding 9: `/tmp/p4r3-stderr/main.rs`. 21 bytes of a 41-byte secret are written.
- The SIGINT restart: a copy of the snippet in `/tmp/p4r3-sig.sh`, run with `&`, with and without the restart.
- **Hung, not a finding of this check:** the part 7 test binaries `e708_apns` and `e708_logs` hung with 0 CPU under a filter that left them no test. I stopped them. A run of `cargo test -p bastion-work -- <prefixes>` over every binary therefore did not finish.

## Not checked

- No finding was shown by a test of the engine itself; I changed no file.
  - Findings 6, 7, 8, 10 and 11 are races or paths found by reading.
  - Findings 1 and 9 were run on copies of the code.
- The runs by hand of E418: real Claude, Notion, the 14 and the 16. The `hub-outside` case was not run, because it needs the real `claude` and costs usage.
- The Swift side: no `swift test` was run. Findings 6 and the gaps 3 and 4 are from reading `Connection.swift` and `AppModel.swift`.
- The full gate.
- The F2E tests were not run on the old code.

## Done
- I read the card, E419's notes, fixes-2, the contract sections they name, the diffs of E419, round 7 and E418, and the history of `mcp.rs` with #11.
- I read the code of the guards, the start and stop, the snapshot, the delete, `hub_approval.rs`, `hub_calls.rs`, `notes_events.rs`, `oauth.rs`, `secrets.rs`, `insert_chat_with`, `finish_mcp_login`, `upsert_mcp_server`, the stderr copy, the device stream (Rust and Swift), the organization Tools tab and the device name.
- Two sub-agents read E418 and F2E. I checked the findings of theirs that are kept above again.
- I ran the tests listed above, and the copies for findings 1 and 9.

## Not done
- No test was written into the tree (the card allows no change but this report). The copies in `/tmp` stand in for them.
- The gate.

## Not sure
- **`done-subagent.sh:46-47`:**
  - The proof of item 3 is a `usage_turn` row of the turn whose model holds "haiku", which is what 12.3 names.
  - If Claude Code calls haiku for its own small work in a sonnet turn, the check passes even when `--agents` lost the `model`. No fixture shows sub-agent frames, so I could not tell.
  - A stronger check: the `message.model` of `assistant` frames whose `parent_tool_use_id` is set. That frame shape is not checked here.
- **The `DECODER_VERSION` of Claude:**
  - Round 7 changed the events of one record shape: a `hub_approval` with no open turn no longer gives `REQUIRES_ACTION`. The version stayed 4.
  - Only a journal written by a part 4 build from before round 7 can hold such a record. Whether a pilot engine kept one, I do not know.
- **Weights:** I gave finding 9 minor because it needs a very long stderr line full of one secret, and finding 6 minor because it needs a device connection whose reads stall for minutes.
