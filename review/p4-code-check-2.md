# P4R2: a check of the part 4 code of chain CA

Cards: E420, E412, E415a, E410, E411, E413, E415b, E414. Contract: `CONTRACTS-4.md`. Read as a stranger, at `a7ce4fd`. Four sub-agents read E410, E413, E414 and E420/E412/notes beside me. I read E411 and E415a/b myself. Every finding below was checked again by me against the code, unless it says otherwise. Code check 1 (`review/p4-code-check-1.md`) is not repeated, and nothing that E419's card says it will add is reported.

No blocker. 8 major, 15 minor.

## Findings

### 1. Major. E411: an engine question asked while no turn is open can still run the tool after the turn ended
`engine/work/src/chats/hub_approval.rs:94-109` (`ask` writes the note whatever the state of the turn), `engine/agent/src/claude/decode.rs:477-479`, `engine/work/src/chats.rs:1731` and `:2043` (`end_chat` ends only calls that are registered).

- **What is wrong:** `end_chat` ends the calls that are registered at that moment. A `hub_call` that is still in steps 1 to 4 of `hub_call_steps` (the chat lock, `chat_facts`, `tool_memory`, `step`) registers after it, so its guard never ends. When the agent's `result` is decoded first, `ask` then writes `hub_approval` with no turn open:
  - The decoder sends `approval_requested` and `REQUIRES_ACTION`, but it does not put the request into `turn.approvals`, because `self.state.turn` is `None`.
  - `st.pending` gets the card (`chats.rs:973`).
- **Concrete case:**
  1. Claude sends `tools/call` for `notion__create_page`. The owner presses Stop at once.
  2. `interrupt_chat` calls `end_chat`, but the call is not registered yet.
  3. The `result` comes, and the turn ends.
  4. The call registers, and `ask` writes the question.
  5. The card shows on an idle chat. "Allow once" passes `st.pending`, the waiter takes it, and `create_page` runs after the owner stopped the turn.
  - That is exactly what 5.3 ("Reason: … could run an outside tool after the owner stopped the turn") forbids.
  - The chat also stays in `REQUIRES_ACTION`. No `RUNNING` follows, because `take_approval` finds nothing. A process end gives no `EXPIRED`.
- **Change:** in `ask`, take the chat lock and check `st.turn.is_some()` before you record the note. With no open turn, write nothing and return `Asked::Ended`. Make the check and the record under the same lock: `write_note` already holds it. Also, in `part4_note`, send no `REQUIRES_ACTION` when no turn is open.

### 2. Major. E415b: an answer of the device that comes at the time limit is dropped, and the agent gets no reply
`engine/work/src/device_tool.rs:485-489`

```rust
() = tokio::time::sleep(wait) => {
    // An answer that came at the same moment wins.
    if !self.inner.devices.cancel(&request_id) {
        return None;
    }
```

- **What is wrong:** when `cancel` returns false, `answer_device_run` has already taken the entry and sent `Answer::Decided` on the oneshot. The comment says that answer wins, but the code returns `None`. `None` means "the call ended" (5.3), so `hub_call_steps` writes an empty reply.
- **Concrete case:**
  1. `device_run` with `timeout` 120. The owner presses Run late, and the command runs for its full time.
  2. The answer reaches the host within a few milliseconds of `expires_ms`, while the `device_run` task is not polled yet. Both select branches are then ready, and tokio picks one at random.
  3. The command ran on the other Mac, but its result is lost. The agent's `tools/call` gets no reply and waits for `MCP_TOOL_TIMEOUT` (`HUB_CALL_MAX`, 2,715 s).
- **Change:** `if !self.inner.devices.cancel(&request_id) { return match answered.await { … same match as below … } }`, which is what `ask` does at `hub_approval.rs:130-131`. Or put the `match` on `outcome` in a helper and call it from both places.

### 3. Major. E410: the text that a server gives in an error goes to the engine log, secret included
`engine/work/src/mcp_servers.rs:1195`, `:1258`, `:1108`. Where it comes from: `engine/agent/src/mcp_client.rs:332`, `:360`.

- **What is wrong:** `McpClientError::NotMcp` holds `"initialize answered with error {code}: {message}"`, with the server's own `message`. `tracing::warn!(%error, …)` logs it as it is.
- **Concrete case:** a stdio server started with `GITHUB_TOKEN=ghp_…` answers `initialize` with `{"error":{"code":-32000,"message":"bad credentials for token ghp_…"}}`. The token is then in the engine log.
  - 7.4 rule 2 says a secret is never in "the log of the engine".
  - Section 18 says server text goes to the log "without secrets".
  - The state text is fixed (`client_error_text` gives `NOT_MCP`), so only the log is hit.
- **Change:** log only the kind of the error (`Timeout`, `NotMcp`, …), never `NotMcp`'s text. Or pass that text through `redact` with the server's values (its `env:` secrets, its header value or token) before it is logged.

### 4. Major. E410: `finish_mcp_login` writes a token of the old site for a server whose URL changed in the meantime
`engine/work/src/mcp_servers.rs:671-712`, and `:462-546` (`upsert_mcp_server` leaves the open flow).

- **What is wrong:** a flow is keyed by `server_id` only. `upsert_mcp_server` removes `oauth`/`oauth-client` when the origin changes (`lost_trust`), but it leaves the flow open. `finish_mcp_login` never compares the row's `url`/`auth` with the flow's discovery. It then exchanges the code at the old site's token endpoint, writes the token into `oauth` (line 706), and launches the server at its new URL.
- **Concrete case:**
  1. `begin_mcp_login` runs for `https://mcp.a.com/mcp`.
  2. The owner corrects the URL to `https://mcp.b.com/mcp`.
  3. The browser of step 1 finishes. a.com's access token goes as `Authorization: Bearer` to b.com in the first request.
  - 6.1 says "a token and a header value are for one site … his token must not go there in the first request".
- **Change:** after `take`, refuse (`FAILED_PRECONDITION`, or the `FlowNotFound` text) unless `row.transport == "http" && row.auth == "oauth"` and the row URL matches the flow's resource (the same compare as `oauth::comparable`). Dropping the flow in `upsert_mcp_server` when trust is lost is a second guard. It needs a `Flows` method.
- **Not checked by a run:** a sub-agent also points out that `OAuthTokens` (`:1657-1665`) reads the current `oauth` slot on every request and is not bound to the URL of its connection. So a POST task of an old connection that still lives (a long SSE answer) could send a new site's token to the old URL. I did not follow the transport far enough to confirm that such a task outlives `Link::close`.

### 5. Major. E410: `remove_mcp_server` and `stop_mcp_servers` can wait forever for a runner that does not stop
`engine/work/src/mcp_servers.rs:1099` (the re-list runs inside the `select!` arm, so it does not see the stop), `:877-882` (`Link::close` awaits `client.close()` before it stops the process), `:554-558` and `:754-760` (`task.await` with no limit).

- **(a)** After `notifications/tools/list_changed`, `keep` awaits `link.client.list_tools(…)` in the arm body.
  - `list_tools` loops while there is a `nextCursor` and fewer than `MCP_SERVER_TOOLS_MAX` tools were kept (`mcp_client.rs:345-377`).
  - **Case:** a server answers every page with `{"tools":[],"nextCursor":"x"}`, each page on time. That loop never ends, and `stopped(stop)` is never polled. Then:
    - `remove_mcp_server` never answers;
    - `stop_mcp_servers` (the stop of the engine, through E419) never returns;
    - every later `launch` of that server waits on `previous.await`.
- **(b)** `client.close()` is `outgoing.send(Close).await` on a bounded queue. If the reader task of a stdio client is blocked writing to a server that stopped reading stdin, that send waits, and `process.stop()` (which ends in `SIGKILL`) is never reached. The cause of the blocked send is E406's (code check 1, finding 7). The missing time limit here is E410's.
- **Change:**
  - Race the re-list with the stop: `select! { biased; _ = stopped(stop) => return false, r = link.client.list_tools(..) => r }`.
  - In `Link::close`, bound `client.close()` with `AGENT_STOP_WAIT`, then always stop the process.
  - Bound `task.await` in `remove_mcp_server` and `stop_mcp_servers` (`AGENT_STOP_WAIT + AGENT_KILL_WAIT` plus a margin), then `abort()`. `Process` kills its group on drop.

### 6. Major. E413: a hook task can apply an old digest last, so it clears a restart that is needed
`engine/work/src/chats/start.rs:427-458`

- **What is wrong:** `restart_for_tools` copies the row under the chat lock, computes the digest with no lock, then takes the lock again and sets `run.stale = run.digest != digest`. Two hook tasks of two changes can apply in reverse order. The task that computed from the older memory then overwrites `stale`.
- **Concrete case:** chat 2 is in a running turn. Its lock is busy in `on_frame`, so both tasks wait at line 446.
  1. The owner answers "Always" in chat 1. This is E411's hook: the offered names do not change, so its task computes D0, the digest of the process.
  2. At the same moment the owner turns `builtin:claude:Bash` off. That task computes D1 and sets `stale = true`, with the notice "The tools changed…".
  3. The first task then takes the lock and sets `stale = (D0 != D0) = false`.
  4. At the end of the turn the process is not stopped. Claude keeps `Bash`, which the owner turned off, until some later change.
  - The reverse order gives a needless restart. A run restarted between the two sections (a new `Run` with a newer digest) can also be stopped by an old task, because `run.generation` is not checked.
- **Change:** compute the digest inside the second locked section. It is a tokio mutex, and `tool_start_of` only awaits `tool_memory()` and the store. Then the task that takes the lock last reads the newest memory. At the least, never set `stale` back to false from a task, and skip the chat when `run.generation` changed.

### 7. Major. E414: a first turn that does not complete releases the workspace lock while the nested chat goes on
`engine/work/src/chats/run_agent.rs:214-223` and `:275-279`

- **What is wrong:** on `FirstTurn::Other`, and on the "error notice before any turn" path, `run_agent` returns. `_lock` drops, but the nested chat is neither interrupted nor its queue cancelled.
- **Concrete cases:**
  - **Account limit.** The nested turn ends at an account limit while automatic accounts are on. `at_limit` sets `st.again` and `want_start`, so the engine runs the prompt again on the next account. Meanwhile the calling agent has its error text and the lock is free, so a second `run_agent` can start another agent in the same worktree. 13.2 rule 4 says "One nested run at a time for a workspace".
  - **Failed start.** "The agent did not start: … The prompt waits in the queue." The prompt stays queued in the nested chat and runs at a later start, with no caller and no lock.
- **Change:** call `self.interrupt_nested(&nested.chat_id).await` before returning on `FirstTurn::Other` and on `Err`. `cancel_queued: true` clears the queue and `again`.

### 8. Major. Several cards: global state, the static map of engine questions
`engine/work/src/chats/hub_approval.rs:66-71`

```rust
static WAITING: OnceLock<Mutex<HashMap<String, Waiter>>> = OnceLock::new();
```

- **What is wrong:** this is process-wide state, which the card's check list forbids. The writer chose it because `engine.rs` was not his to change.
- **Effects:**
  - The map outlives each engine. When `ask` is dropped (its hub-call task is aborted at an engine stop, or its connection task ends), its waiter is never removed.
  - A later `answer_engine_question` still finds that waiter. If the replayed chat still shows the question as pending, it then writes "Always" (finding 15) and a note `approval`, for a call that no longer exists.
- **Change:** a field of `Inner` (or of `HubCalls`) holding the map, and a drop guard in `ask` that removes its entry. This needs `engine.rs`, so it is the lead's.

### 9. Minor. E411: "Always" is written before the answer is known to count
`engine/work/src/chats/hub_approval.rs:196-214`

- **What is wrong:** `write_always` runs at line 206. The checks that the question is still pending and that this answer takes the waiter come after it, at lines 209-214.
- **Case:** the owner presses "Always" while the time limit fires, or while a turn end comes. `write_always` awaits `tool_memory()` and the store, so the timer or the end takes the waiter meanwhile. The row `always` is then written, and the tool did not run. 9 rule 5 says "an answer that comes after any of these changes nothing".
- **Change:** under the chat lock, check `pending` and take the waiter first. Then write "Always", record the note, and hand the answer over.

### 10. Minor. E411: an answer whose note cannot be written leaves the agent's call with no reply
`engine/work/src/chats/hub_approval.rs:148-149` and `:212-220`

- **What is wrong:** `answer_engine_question` removes the waiter, then `engine.record(..)?` fails (the journal is full or its disk failed). The sender drops, and `ask` gets `outcome_of(None)`, which is `Asked::Ended`. No reply is written, while the guard did not end. The agent waits `HUB_CALL_MAX`.
- **Change:** `None => Asked::Reply(<"Bastion could not ask the owner. The tool did not run.">)`. `Ended` is only for `guard.ended()`.

### 11. Minor. E411 and E410: the selects that run a tool are not `biased` towards the end of the call
`engine/work/src/mcp_servers.rs:790-796`, and the `Asked::Run` path of `hub_approval.rs:130-131`.

- **Case:**
  1. `interrupt_chat` calls `end_chat`.
  2. Before the `ask` task wakes, `answer_engine_question` takes the waiter (the card was still pending).
  3. `ask` falls through to `answer.await` and returns `Run`.
  4. In `call_outside_tool`, both branches can be polled. If `client.call` is polled first, it queues `tools/call` to the server, and a cancel follows.
  - So the server can start a tool after an end that came first. The window is microseconds.
- **Change:** `biased;` with `guard.ended()` first, in `call_outside_tool`, `device_run` and `run_agent`. Also, after `Asked::Run` in `hub_call_steps`, check that the guard did not end.

### 12. Minor. E415b: the device name is matched with Unicode case folding, and the store's uniqueness folds only ASCII
`engine/work/src/device_tool.rs:428-429`. The table is `device_tool … name UNIQUE NOCASE` (4.1): SQLite `NOCASE` folds only A-Z.

- **Case:** two Macs register as `Émile` and `émile`. The store takes both. `device_run {"device":"émile"}` lowercases both names, `find` takes the first in order, and the request can go to `Émile`, the device the agent did not name.
- **Change:** prefer an exact match, then a no-case match only when exactly one row matches. Or refuse such a pair at `register_device` with the same folding as the lookup.

### 13. Minor. E415a/b: a request event that does not fit the queue is lost until the next subscribe
`engine/work/src/device_tool.rs:38`, `:110`, `:476`

- **What is wrong:** each subscription has a queue of `DEVICE_PENDING_MAX * 2` (8), filled with `try_send`. When the reader of the stream is slow (a slow network), the expired requests' `cancelled` events can fill it. A new `Request` is then logged and dropped. The device never sees it while that subscription lives, and the agent gets "did not answer" after `expires_ms`.
- **Change:** no new limit is needed. On a failed `try_send` of a `Request`, drop that subscriber, which ends its stream. The app subscribes again and gets the request in its `DeviceReset`. That is the reset path that 14.3 rule 5 already relies on.

### 14. Minor. E413: a hook stop of an idle process can leave the head prompt stuck
`engine/work/src/chats/start.rs:456-458`

- **What is wrong:** a process can be ready, with no turn, while `st.loading` is true (the head prompt waits for its pictures). `begin_stop` sets no `want_start`. When the pictures are ready, `start_head(.., false)` hits `(None, _) if !asked => {}` at `chats.rs:1522`, and the prompt waits until the owner retries.
- **Change:** as in the account path (`chats.rs:1871-1874`): `st.want_start |= st.loading && (st.again.is_some() || !st.queue.is_empty());` after `begin_stop`.
- I read this; I did not run it.

### 15. Minor. E413 and E412: a `builtin:claude:mcp__bastion__…` key reaches `--disallowedTools`
`engine/work/src/chats/start.rs:85-92`, `engine/work/src/tool_profile.rs:73-83`

- **What is wrong:** `parse_key` takes `builtin:claude:mcp__bastion__workspace_info`, because the name has only allowed characters, and `key_locked` looks only at `hub:workspace_info`. The key set to `OFF` then becomes `--disallowedTools mcp__bastion__workspace_info`. So a locked tool is off for Claude (10.2 rule 4), and the panel hides that row (10.3), so the owner cannot set it back.
- **Change:** filter `mcp__bastion__` names out in `disallowed`. Better: refuse such a key in `set_tool_state`.

### 16. Minor. E412: `ALWAYS` is taken for any `hub:` name that is not an engine tool
`engine/work/src/tool_profile.rs:237`

- **What is wrong:** `name == "run_agent" || (name != "workspace_info" && name != "device_run")` accepts `hub:foo` and `hub:run_agnt`. 10.2 rule 3 allows `ALWAYS` only for an outside tool, whose hub name always holds `__` (5.1 rule 2), and for `hub:run_agent`.
- **Change:** `name == "run_agent" || name.contains("__")`.

### 17. Minor. E410: the refresh does not check that the token endpoint is still the issuer of the login
`engine/work/src/mcp_servers.rs:1718-1738`

- **What is wrong:** `renew` discovers again from the server URL, and posts the refresh token and the client to whatever issuer it finds now. It never compares that issuer with `mcp_server.oauth_issuer`.
- **Case:** the resource metadata of a server that was taken over names `authorization_servers:["https://other.example"]`. The refresh token and the client secret then go there. 7.4 rule 3 says "the body of a token request to the token endpoint of its login".
- **Change:** when `found.issuer != row.oauth_issuer`, treat it as `LoginFault::Expired` (`NEEDS_LOGIN`).

### 18. Minor. E410: a refused refresh can remove the token that a new login just wrote
`engine/work/src/mcp_servers.rs:1748-1751` (and `:1739`)

- **Case:**
  1. A refresh is in flight.
  2. `finish_mcp_login` writes a new `oauth`.
  3. The refresh comes back `400`, and `secrets.remove(.., "oauth")` deletes the new token. A successful refresh can likewise overwrite it with the old login's token.
- **Change:** read `oauth` again before the remove or the put, and act only when it still holds the refresh token that was sent.

### 19. Minor. E410: URLs reach the engine log through `?error`
`engine/work/src/mcp_servers.rs:650`, `:1242`, `:1723`, `:1757`

- **What is wrong:** the `Debug` of `OAuthError` and `HttpError` prints `at`, which is the origin and path of the server URL or of a URL found in discovery. Section 15 says `McpServer.url` is never in the log of the engine. Some services put their key in the path.
- **Change:** `%error` (the fixed text), plus the `cause` field when there is one.

### 20. Minor. E410: a secret split across a cut line is not caught
`engine/work/src/mcp_servers.rs:1587-1610`

- **What is wrong:** `tail` is taken from the kept bytes of the line, not from the real end of the line.
- **Case:** a line longer than `AGENT_STDERR_LINE_MAX + SECRET_MAX_BYTES` ends with `abc`, the next line starts with `def`, and the secret is `abcdef`. Then `def` is written in clear. 6.2 rule 4 asks for "the last `SECRET_MAX_BYTES` bytes of the line before".
- **Change:** keep a rolling tail over every byte that is read, the dropped ones included.

### 21. Minor. E410 and E412: checks done outside the store closure that writes
`engine/work/src/mcp_servers.rs:465-486` (name and `MCP_SERVERS_MAX`), `:527` (the slots are removed after the new row is written), `engine/work/src/tool_profile.rs:126-174` (sub-agent exists, twin, `SUBAGENTS_MAX`, then the write; then the snapshot list read in another call before `publish`).

- **Cases:**
  - Two app connections upsert at the same time. They pass `MCP_SERVERS_MAX` or `SUBAGENTS_MAX` by one, or a name clash hits the UNIQUE constraint and comes back as `INTERNAL`.
  - In the gap at `:527`, a `reconnect_mcp_server` from another connection reads the new URL with the old `header`.
  - Two sub-agent writes publish their lists in reverse order, and the snapshot misses one until the next change.
- **Change:** do the checks and the write in one `self.store` closure, and build the list there. In `upsert_mcp_server`, remove the lost slots before the row write.
- Not checked: whether `execute_from` already serialises the commands of different connections.

### 22. Minor. E410: a runner that is being replaced can still write tool rows; a runner that finds its row off leaves `CONNECTING`
`engine/work/src/mcp_servers.rs:1085` (`apply_tools` runs before `set_state` checks the generation) and `:1036` (`Ok(_) => return` writes no state).

- **Change:** check the generation, or `*stop.borrow()`, before `apply_tools`. On a row that is off or gone, write `OFF` under the generation.

### 23. Minor. E414: small points
- `run_agent.rs:156-196`: `guard.ended()` is watched only in the last `select!`. An end after the question still makes the nested chat, writes `nested_run` and sends the prompt, then interrupts it. The chat counts against `CHATS_MAX`, and the parent shows a run that never ran. Check the guard before step 5.
- `run_agent.rs:103-113`: `first_turn_of` keeps a non-info notice from before `TurnStarted`. So the 12.3 warning ("The sub-agents are too large…", written at each start) can become the `<detail>` of a failed turn. Collect only after `TurnStarted`.
- `chats.rs:1799-1804`: `insert_chat`, `set_parent_chat_id` and the capabilities are written in one closure, but not in one transaction. If the second write fails, the chat is left with no parent. After a restart it is then an owner's chat and is offered `run_agent` (4.2 rule 7). Fixing this needs a store API, which is outside the card.

### Process and placement (for the lead, no code weight)
- **E411 placement:** E411 reads the two new notes in `claude/decode.rs` (`part4_note`, `:449`). 9 rule 9 says that with part 5 merged first they go into the shared `notes_events.rs`, and that "the `decoder_version` of each kind grows by 1". Only Claude went from 3 to 4.
  - The comment at `decode.rs:111-117` still stops at "3:".
  - The doc comment of `ToolMemory::remove_server` (`tool_memory.rs:134`) says the opposite of the code. The code is the one the test wants.
- **Files outside the card lists, flagged by their writers:**
  - E413: `engine/work/tests/support/mod.rs:168` (`"--loop"`) and `engine/agent/tests/s5e_seam.rs:149` (3 → 4). Both are changes of existing tests (rule 3).
  - E411: `engine/net/src/devices.rs` (`DeviceStore::known`).
  - Check that the lead accepted each one.

## Checked and found as the contract says

- **E411:**
  - `answer_approval` routes a `hub-` request before any line is written.
  - `ALLOW_SESSION` and a `choice_id` give `INVALID_ARGUMENT`; `ALLOW_ALWAYS` on an agent question stays `INVALID_ARGUMENT`.
  - The answer checks `waiter.chat_id`.
  - "Always" is written for the waiter's own hub name, at the workspace row when one exists for that key, else the organization; then `ToolMemory` in the same closure, the event, and the hook.
  - A note that cannot be journaled gives an error reply and runs nothing.
  - The time limit comes from `Waits`. `end_turn`, every process end through `on_exit`, and `interrupt_chat` call `end_chat`.
  - `ALWAYS` and `device_run`/`workspace_info` ask nothing (`tool.asks` comes from the state at the call).
  - No line goes to the agent.
- **E415a:**
  - The caller checks: the local socket, `cli`, an empty ID.
  - Name checks by characters, `DEVICES_MAX` for a new row only, clashes through the store.
  - The lock order store → streams → requests, with no inversion. The reset is built under the streams lock, so with a single subscription a request is in the reset or sent as an event, never both and never neither.
  - `seen_ms` at the subscribe and at the end. The watcher holds the engine weakly.
  - `forget_revoked_devices` runs off the async threads. A file that cannot be read removes nothing. A missing file removes every row, which is consistent: no device can connect then.
  - A token revoked while its device is connected keeps its live stream until it drops (the connection layer checks at the handshake only). The contract accepts removal at the next start.
- **E415b:**
  - The host checks only size, NUL and timeout, with no trim.
  - The device comes from the connection only. An answer for another device gives `done`.
  - `DEVICE_PENDING_MAX`. The time limit = `device_approval + timeout + margin`, from `Waits`. Unregister ends the requests with "turned the device tool off".
  - The log has the command length only. The 14.7 texts.
- **E410:**
  - The environment is `env_clear` plus `HOME USER LOGNAME SHELL LANG TMPDIR`, the login-shell `PATH`, and the `env:` secrets; nothing else. The login shell uses `HOME = options.home`, no `ZDOTDIR`, the last marker, `MCP_CONNECT_WAIT`, and falls back to the engine's `PATH`.
  - stderr: bounded memory, cut lines, the move to `.1`, modes 0600/0700, its own process group, the stop sequence ending with `SIGKILL`.
  - After the wait for another refresh, the token is read again from the store, and a replaced refresh token is never sent. A refused refresh removes `oauth`. A network fault keeps it.
  - No `tool_memory()` inside a store closure. Snapshot and event texts are fixed texts with slot names only.
  - `call_outside_tool`: `guard.ended()`, `mcp_call`, the text of 6.5 rule 2.
  - The trust rules of 6.1 (`lost_trust`).
- **E413:**
  - The digest = disallowed, `--agents` JSON, `too_large`, the offered names. Not the prompt, the model, `--resume` or the server connection.
  - The same function is used at the start and in the hook. The hook is sync and spawns its work.
  - The flags are separate arguments in the order of 22.5 row 6.2. `--agents` is built with `serde_json`. `MCP_TOOL_TIMEOUT` comes from `HUB_CALL_MAX`. No secret is in the flags or the environment that E413 adds.
  - The notice texts of 10.6 and 12.3.
- **E414:**
  - The depth check, from `parent_chat_id` in `State`, reloaded at the start. A nested chat is not offered `run_agent`.
  - `RunLock` is released by `Drop` on every path. The workspace comes from the chat row, never from the arguments. `--agents` comes from the workspace's organization.
  - The parent is written once (the store refuses another value), and it is in every `pb::Chat`.
  - The result is read from the stored events of the first turn and cut at a character border.
- **E420 and E412:**
  - One `RwLock` with poison handled. `input_for` reads memory only. The built-in lists follow 10.3, and `offered_names` is sorted.
  - `set_tool_state` checks before it writes. A workspace of another organization gives `NOT_FOUND`.
  - The sub-agent checks of 12.1, events with no prompt, no change of organization or family.
  - An agent cannot forge a note: journal records carry their source byte.
- **Every card:** no `unwrap()`/`expect()` on input, files, sockets or processes outside tests. The only global state is finding 8. The tests use real stdio and HTTP test servers and the `claude` stand-in; none mocks the code under test.

## Checked by running

In `engine/`, at `a7ce4fd`, with no change:

- `cargo test -p bastion-work --no-fail-fast -- e410_ e411_ e412_ e413_ e414_ e415a_ e415b_ e420_`: all pass.
  - e410: 27; e411: 17; e412: 17; e413: 12; e414: 15; e415a: 11; e415b: 14; e420: 11.
  - The unit tests of the crate with those prefixes: 20.
- `cargo test -p bastion-agent --no-fail-fast -- e411_ e413_ e46_ s5e_`: all pass.
  - Unit tests: 5; e411_notes: 2; e46_limit: 11; s5e_seam: 5.
- `cargo test -p bastion-net --no-fail-fast -- e415a_`: 1 passed (`e415a_known_holds_revoked_devices_too`).
- `cargo test -p bastion-work --no-fail-fast -- e37_ e34_ e35_`: 12 and 34 passed.
- `cargo test --workspace --no-fail-fast e40_`: 4, 14, 3 and 6 passed, with no failure.
- The test files `e410_mcp_servers`, `e411_hub_approval`, `e413_claude_start`, `e414_run_agent` and `e415b_device_run`, 3 times in a row: 15 of 15 results `ok`, with no `FAILED` and no panic.

## Not checked

- No finding was shown by a test run. The races (1, 2, 6, 9, 11, 21) were found by reading. A test of finding 1 needs a `hub_call` delayed past the `result` frame. Finding 2 needs an answer and the timer to be ready in one poll.
- The whole gate (`scripts/gate.sh`), clippy and fmt: not run.
- Whether a POST task of an old HTTP connection can outlive `Link::close` (the second half of finding 4).
- Finding 14 (pictures and the hook stop): read, not run.
- E419's wiring (the start, the snapshot, the guard of `run_device_command`, the call of `stop_mcp_servers`) and the app cards.
- Every hyper/rustls error text, for the header contents.

## Done
- I read the eight cards, their notes, the contract sections they name, and their code. I read E411 and E415a/b line by line myself. Sub-agents read E410, E413, E414 and E420/E412/notes, and I checked their findings against the code; findings that I could not confirm are dropped or marked.
- I ran the acceptance and unit tests of the eight cards (all pass), `e34_`/`e35_`/`e37_` and `e40_`, and three repeats of five test files (all pass).
- I wrote this report: 8 major and 15 minor findings, no blocker. The most important ones are 1 (E411: a tool can run after the turn ended), 2 (E415b: a device result is lost at the limit), 3 to 5 (E410: a secret in the log, a token sent to another site, a stop that never ends), 6 (E413: a restart is lost), and 7 (E414: the lock is released while the nested chat goes on).

## Not done
- No test that proves a finding. I was told to change no file but this report.
- The full gate.

## Not sure
- **Weights:**
  - Finding 2 and finding 6 are rare races. I weighted them major for their effect: the lost result of a command that ran on another Mac, and a built-in tool that the owner turned off staying on.
  - Finding 8 (the static map) is major because the card list forbids global state. Its runtime effect is small.
- **Finding 4:** the case needs a login open across a URL edit, within `OAUTH_LOGIN_WAIT`.
- **Finding 17:** it depends on whether the lead counts a resource server as able to redirect its own login.
- **Restarts are within the contract:** a server whose tool list changes at each `list_changed` restarts every live Claude process of every organization at each turn end (10.6 says a new list counts). That is within the contract, but a flooding server can do it without a limit.
