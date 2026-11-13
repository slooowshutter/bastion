# P4K Check of the contract of part 4

Checker: Opus 5.5, for the lead. 13 Nov 2026. Read: `CONTRACTS-4.md` (first version), the part 4 diff of `proto/`, `engine/migrations/0005_part4.sql`, the 27 cards, against `ARCHITECTURE.md` 11 and 19, `PLAN.md` 4, `CONTRACTS.md`, `CONTRACTS-3.md`, `CONTRACTS-5.md`, `CONTRACTS-6.md`, and the real code. The lead's answers to section 24 are taken as given and not raised again.

Count: 5 blockers, 18 major, 20 minor.

## Blockers

### 1. The new `--allowedTools` value breaks three tests that exist (blocker)

**Where.** 5.4 row `claude`, 22.5 row 6.2, 22.7 third bullet; card E413.

**What.** 22.7 says "no `e40_` test pins its value" for `allowed_tools()`. That is wrong. Three tests that exist pin the old value:
- `engine/agent/tests/e40_hub.rs:288` `e40_allowed_tools_names_the_tool_as_the_agent_does`: `assert_eq!(allowed_tools(), "mcp__pitwall__workspace_info")`.
- `engine/work/tests/e37_chats.rs:719-723`: `argv.len() == 14` and `argv[12..14] == ["--allowedTools", "mcp__pitwall__workspace_info"]`. Card E413 says that every `e37_` test must pass.
- The unit test in `engine/agent/src/claude/driver.rs:430-436`, which checks the whole line.

**Why it matters.** E413 cannot pass its gate without changing a test that exists, and AGENTS.md rule 3 forbids that. A builder or the lead gets stuck, or changes a test without a decision.

**Change.** In 22.7, name the three tests and the reason. Make it a change of the lead in P4.0, as the `SCHEMA_VERSION` count is: `e40_allowed_tools…` expects `mcp__pitwall`, and `e37_…` expects `argv[12..14] == ["--allowedTools", "mcp__pitwall"]` (still 14 arguments with no tool off and no sub-agent). Also add `engine/agent/src/claude/driver.rs` to E413 (see 7): the flags are built there, in `arguments(&Spec)`, not in `start.rs`.

### 2. The protected store is still the Keychain in many places (blocker)

**Where.** Section 1 ("Protected store"), 7.1, 7.3, 7.4 rule 4, 15 (the agent row), 17, 19 (W17, W18), 21 (E409 row), 22.1, 23, 24 question 1; cards E409, E418 (`keychain.sh`), E419 (`e419_secrets_file_from_settings`).

**What.** The lead decided that the store is a file on every host (answer 1). The text still has: the Keychain table and `host_id` accounts (7.1), `SecretBackend { Keychain, File }` and `SecretError::Keychain` (7.3), `"secrets": "file"` in `settings.json` (7.1, 17), the doctor check with a Keychain item (17), W17 and W18, `security-framework` as a direct dependency of `work` (22.1, three lines), "On Linux it can read `secrets.json`" (15), E409's done-when "`pitwall doctor` on the 14 passes … with the Keychain", E409's trap "Each Keychain call runs in `spawn_blocking`", `tests/p4/keychain.sh` (E418), and `e419_secrets_file_from_settings` (E419).

**Why it matters.** A builder reads the card and the contract as instructions. With this text E409 builds a Keychain backend that the lead has dropped, and E419 tests a setting that must not exist.

**Change.**
- 7.1: one row. The file is `<root>/state/secrets/secrets.json`, mode 0600, in a folder `state/secrets/` of mode 0700. It is written to a new file with mode 0600, synced, then renamed. The key is `<server_id>/<slot>`: there is no `host_id`, because the stable and the test engines have their own roots. Say plainly that the file is not a boundary against an agent of the same user, and that the Keychain comes when the engine has a stable signing identity.
- 7.3: `SecretStore::open(paths: &Paths)`, with no backend. Remove `SecretBackend` and `SecretError::Keychain`. File I/O runs with `tokio::fs` or `spawn_blocking`.
- 15: "on every host" in place of "On Linux".
- 17: the doctor check `secrets` passes when the folder has mode 0700 and the file mode 0600 (or the file is missing).
- Remove W17, W18, `settings.json` `"secrets"`, `keychain.sh` and `e419_secrets_file_from_settings`.
- 22.1: remove the line `security-framework = "3"` and the block `[target.'cfg(target_os = "macos")'.dependencies]` of `work`. Keep the license row (`rustls-native-certs` still brings the crate). `base64` in `work` then has no user: remove it, or say what uses it.
- 23 and 24: remove the Keychain items.

### 3. `e409_secret_never_leaves` cannot pass in card E409 (blocker)

**Where.** 7.4 rule 4; card E409 (Needs P4.1).

**What.** The test connects a stdio server and an HTTP server through commands, calls one tool of each through the hub, runs `list_chat_tools`, and subscribes to the `host` and `session:` streams. That needs E410 (servers and secrets commands), E404 (`step`), E411 (the engine question, which must be answered or set to `ALWAYS` before the call runs), E412 (`list_chat_tools`) and E419 (the commands in `engine.rs`, `hub_call` beside the later commands, the hub dispatcher). E409 needs only P4.1.

**Why it matters.** The card can never reach `GATE PASSED`, and the most important proof of "never back" has no owner who can run it.

**Change.** Move `e409_secret_never_leaves` to E419 (or E418), with Needs E409 to E412. The test sets `hub:<name>__<tool>` to `ALWAYS` first, so that no card is needed. E409 keeps the unit tests of the store.

### 4. Engine tests reach the commands through `engine.rs`, which only E419 changes, in the last wave (blocker)

**Where.** Section 21, the cards E410 to E416 and E419.

**What.** The tests of `engine/work` run commands through `Engine::execute` (`engine/work/tests/e37_chats.rs:199`). The `match` that sends each `Body` to its function is in `engine/work/src/engine.rs` (lines 700 to 770). E410, E411, E412, E414, E415 and E416 cannot change that file ("`engine.rs` (card E419 joins the commands)"), and E419 needs all of them. The `hub_call` path (`chats/hub_upload.rs`) calls `hub::handle` and belongs to E419 too. So `e411_allow_once_runs_the_call`, `e414_*` and `e415_request_reaches_the_device` have no way to reach their card's code.

**Why it matters.** Wave 2 and 3 cards fail their gates whatever they write. Or each card edits `engine.rs`, and five open cards then change the same file.

**Change.** Say in section 21 that P4.0 puts every new `Body` into the `match` of `engine.rs` and points it at the function of its card (whose body is `not_built`). P4.0 also puts the order of `hub_call` into `hub_upload.rs` (`step`, then `Call` to `hub_approval::ask`, then the run of the call). E419 then keeps only the `device` stream, the snapshot, `pitwalld` and the checks of each listener. Say for each card's tests whether they go through `execute` or call the module.

### 5. No card can know which device sent a command (blocker)

**Where.** Section 2 ("Where"), 14.2, 14.3 rule 6, 14.5 rule 1; cards E415, E416, E419.

**What.** `register_device` must know the `device_id` of the connection. `answer_device_run` must match the request to that device ("nothing of the answer can name another device", E415). `run_device_command` must refuse the device `cli`, and the `device` stream must know its device. But the engine above the registry gets only `execute(command, local: bool)` (`engine/term/src/registry.rs:96-102`, trait `Upper`). It gets no device ID and has no `watch_device`. There is also no `device` stream name: `StreamName` (`engine/protocol/src/ids.rs:27`) has only `Host`, `Terminal`, `Git` and `Session`. No card lists `engine/term/src/registry.rs` or `engine/protocol/src/ids.rs`. Changing the signature of `execute` would break the five test implementations of `Upper` in `engine/net/tests/` (e08, e37 twice, e48, lead_slow_command), which rule 3 forbids.

**Why it matters.** The safety rule of the device tool ("a device answers only its own requests") cannot be built. A builder would either drop it or change tests that exist.

**Change.** In 22.7, add to `Upper` two methods with default bodies, so the five test implementations still build: `execute_from(command, caller: &Caller)`, where `Caller { device_id, local }` and the default calls `execute`; and `watch_device(device_id)`, whose default answers `NOT_FOUND`. Add `StreamName::Device` ("device") to `ids.rs`, and add the stream to CONTRACTS.md section 6 in 22.4. Do this in P4.0, so E415 and E416 can test against it. Do the same for the Swift `StreamName` if PitwallKit has one.

## Major

### 6. The engine question is not a boundary against an agent on the host, and section 15 says it is (major)

**Where.** Section 15, the row "An agent on the host"; section 9.

**What.** Section 15 says an agent cannot "run an outside tool or `run_agent` with no card, unless the owner chose 'Always'". The code says otherwise. `pitwall chat allow <chat> <request>` exists (`engine/cli/src/bin/pitwall.rs:826`). It speaks as the device `cli`, and its token is `state/cli.token`, which any process of the user can read (CONTRACTS.md 9.1). No agent setting denies reads of `state/`: CONTRACTS.md decision 12 and ARCHITECTURE.md 11 ask for one, and `start.rs` and `driver.rs` have none. A prompt-injected agent runs `pitwall chat read` to get the `hub-…` ID, then `pitwall chat allow`, and approves its own call in two commands. It can also send `set_tool_state … ALWAYS`, or change the URL of a server.

**Why it matters.** The text promises the owner a card that an agent can skip. ARCHITECTURE.md 11 accepts "full control" for a process of the same user, but it asks that the one-command path be closed.

**Change.**
- In 15, say plainly, as for the secrets file: an agent that runs shell commands on the host can answer the engine's question and change the profile. Only the device card is a boundary.
- Close the one-command path. `answer_approval` of a `hub-` request, `set_tool_state`, the six server commands, the three sub-agent commands and `begin_mcp_login`/`finish_mcp_login` are refused for the device `cli` with `FAILED_PRECONDITION` ("Use the app."). This needs item 5.
- Add the test `e419_cli_cannot_answer_an_engine_question`.

### 7. Files that the cards need and do not list, and files that two cards change (major)

**Where.** Section 21 and the cards.

**What.**
- **E411** must route `answer_approval` (`engine/work/src/chats.rs:1894`): today it refuses everything but `ALLOW_ONCE`/`DENY` and always writes a line to the agent. `chats.rs` belongs to E413, and both are wave 3 lead cards.
- **E413** must change `engine/agent/src/claude/driver.rs` (`Spec` and `arguments`: `--disallowedTools`, `--agents`) as well as `start.rs` and `chats.rs`.
- **E414** must make a chat with a parent and wait for its first turn, which is code in `chats.rs`.
- **E404 and E413** both change `engine/agent/src/hub.rs`. E413 does not need E404.
- **E419** changes "the transaction of `delete_workspace`": that is `Store::delete_workspace_rows` in `engine/store/src/workspaces.rs:438`. Name the file.
- **`MIGRATIONS`** is in P4.0 (section 21) and also in E419 (22.7, E419's list). E401 and E402 need 0005 in the list, so it is P4.0.
- **The memory copy of 4.2 rule 8** has no owner. E410 ("in the same step as the store") and E412 ("under the same lock") each write to it, and neither defines it. The last `SessionStarted.tools` of a chat (10.3) has no owner either: E412 says "the engine gives it in the input".

**Why it matters.** Rule 2 makes a builder stop, and two lead cards edit the same file at once.

**Change.** Add `chats.rs` to E411 and E414, and order them E411, then E413, then E414 (Needs). Add `driver.rs` to E413. E413 Needs E404, or P4.0 adds the new hub items. Write the path `engine/store/src/workspaces.rs` (`delete_workspace_rows`) in E419. Take `MIGRATIONS` out of E419. Define in P4.0 one struct, for example `ToolMemory` in `engine/work/src/tool_profile.rs`, holding servers, `mcp_tool` rows, `tool_state` rows and the last tool list of each chat, with the methods that E410, E412 and E413 call.

### 8. An interrupt or a turn end does not stop a call that waits (major)

**Where.** 5.3 "Cancel", 9 rule 5, 13.2 rule 8, 14.3.

**What.** The only thing that stops a waiting engine question, nested run or device request is `notifications/cancelled` from the agent, and 5.3 says Claude sending it is "MCP behavior, not recorded". CONTRACTS-3.md 8 rule 5 also has the decoder cancel every pending approval when the turn ends. So on an interrupt the card leaves the app, but the engine still waits in memory for up to `HUB_APPROVAL_WAIT`.

**Why it matters.** The owner presses Stop while a card for `notion__delete_page` is up. If Claude does not send the notification, the hub call stays open. If the owner then answers the card (a second device still shows it, or the SessionReset of a reconnect brings it back), the outside tool runs after he stopped the turn. A nested run holds the workspace lock for up to 30 minutes. A device card stays on the 16 for 5 minutes, and "Run once" then runs a command for a turn that is over.

**Change.** Add one rule to 9, 13.2 and 14.3: every call of a chat that waits ends with `CANCELLED` by `AGENT` when the decoder resolves its approval, when the turn ends (`result`), on `interrupt_chat`, and when the `pitwall mcp` connection of the call closes. The nested chat is interrupted, and the device request gets `cancelled`. Add the tests `e411_interrupt_cancels_the_question`, `e414_parent_interrupt_stops_the_nested_run` and `e415_turn_end_cancels_the_request`.

### 9. A device command can run two times (major)

**Where.** 14.3 rules 4 and 5, 14.4, W14; card A406.

**What.** There are three cases.
- (a) The 16 runs a command, and the connection drops before `answer_device_run` arrives. The host sends the request again in `DeviceReset`, the card shows again, and the owner presses Run again.
- (b) The host stops waiting at `expires_ms`, counted from when it made the request. The card's wait is counted from when the card showed. A card that shows late (a reconnect) and a long `timeout` let the run continue after the host gave up. The agent gets "did not answer" and tries again.
- (c) After a restart of the host, `DeviceReset` holds nothing, and 14.4 does not say that the cards go.

**Why it matters.** A command such as `git push --force`, `rm` or a deploy runs twice, or runs for an agent that is gone.

**Change.**
- The app keeps the answers of the last `DEVICE_PENDING_MAX × 4` request IDs of each host. A request that it already answered gets the same answer again, with no card.
- A `DeviceReset` replaces the set of cards of that host: a card whose request is not in it goes.
- The app does not start a run when, by the host clock (the offset from `Welcome.host_time_ms`), less than `timeout_s + DEVICE_REPLY_MARGIN` is left before `expires_ms`. It answers `FAILED` with "The request expired." in that case.
- The app does not run while the connection that brought the request is down.
- Add tests to A406 for each of these.

### 10. The device card on the 16 can be fooled or clicked by mistake (major)

**Where.** 14.4 rules 4 and 7; card A406.

**What.** These are the risks when the host is taken over.
- The card escapes only control characters. U+202E (right-to-left override), U+2066 to U+2069, zero-width characters and U+2028 can make the command on screen differ from the bytes that run.
- The panel shows "above the other windows, also when the app is not in front". If it becomes the key window, a Return typed in another app presses the default button.
- Nothing in the app limits how many cards one host can show. `DEVICE_PENDING_MAX` is checked by the host, which is the party that has been taken over.
- A run by the allow list shows nothing at all.

**Why it matters.** The card is the one boundary of the device tool (PLAN.md: "your cloud logins"). A taken-over host floods the 16 with cards, and one lands under the owner's cursor or keyboard.

**Change.**
- Escape every character of the Unicode classes Cc, Cf, Zl and Zp, and show the byte length and the line count.
- The panel never takes the keyboard: no default button, and Return does nothing. "Run once" and "Always" are disabled for the first second after the card shows.
- The app shows at most `DEVICE_PENDING_MAX` cards for one host and answers `FAILED` with "Too many requests." to more.
- A run by the allow list posts a notification ("<host> ran <first 80 characters>").
- Add tests `a406_bidiCharactersShownEscaped`, `a406_returnDoesNotRun` and `a406_appCapsCardsPerHost`.

### 11. `pitwall mcp` cannot send two commands at once with the client it has (major)

**Where.** 5.5; card E405.

**What.** `Client::command(&mut self, …)` (`engine/net/src/client.rs:123`) sends one command and reads until its own result. It keeps everything else, and pings while it waits. Sending side by side needs either a new client API (`client.rs` is in E405's "must not change") or a hand-made frame loop over `send_frame` and `next` with its own pings, which the card does not describe ("read the existing client API before you share it"). The `e405_` tests also need an engine whose `hub_call` answers late and out of order. The real engine does that only after E419 and E411, so the tests must use a fake engine over `Client::over`, and the card does not say so. There is also a stall: with 8 calls waiting, a 9th `tools/call` blocks the reader, and the `notifications/cancelled` behind it can never pass.

**Why it matters.** E405 is a builder card that "a fast model" must finish from its tests. As written it needs a design decision and a file it may not touch.

**Change.**
- Add to P4.0 a small client API, for example `Client::split()` giving a command sender that returns a future per `command_id`, with pings handled inside. Or list `client.rs` in E405 with the exact new function.
- Say that the `e405_` tests use a fake engine over an in-memory carrier.
- Change 5.5 rule 2: a `tools/call` that comes when `HUB_CALLS_MAX` calls wait gets at once the JSON-RPC error -32000 "too many tool calls at once". The reader never blocks.

### 12. The long limits have no way to be shortened in tests (major)

**Where.** Section 16; tests `e411_time_limit_expires` (900 s), `e414_time_limit_interrupts` (1,800 s), `e415_expiry_cancels` (300 + timeout + 15 s), `e408_expired_flow_is_not_found` (600 s), `e410_retry_doubles_up_to_max` (5 to 300 s), `e406_call_time_limit_sends_cancelled` (600 s), `a406_noAnswerAfterWait` (300 s), `a404_closesAfterTheWait` (600 s).

**What.** The engine has no setting for a wait (`EngineOptions`, `engine/work/src/engine.rs:33`). No engine test pauses time (no `start_paused` in the repository). Rule 8 forbids writing a limit a second time.

**Why it matters.** Each of these tests either takes minutes to hours, or the builder invents a hook. Neither makes a test that is deterministic and fails on the stub.

**Change.** Say for each test how its wait is set. Module functions take the wait as an argument, with the engine passing the limit (`Flows::new(wait)`, `McpClient::call(…, wait)`, `Retry::new(first, max)`). Engine-level tests set the waits through one `#[doc(hidden)] pub struct Waits` in `EngineOptions`, defaulting to `limits.rs`, as `ws.rs` already has a test-only entry. Swift: `DeviceRequests(wait:)` and `OAuthCatcher(wait:)`.

### 13. Fixed test ports are too few and clash between gates (major)

**Where.** Section 21, last paragraph; cards E407, E408, E409, E410, A404.

**What.** E407 has 10 tests on 9 ports (47401 to 47409). E408 has 13 tests on 9 ports. E410 has 15 tests on 9 ports. Cargo runs the tests of one file at the same time. Builders of different cards and the lead's full gate also run at the same time on one Mac, and so bind the same ports. None of these servers needs a fixed port: each test gives its URL to the code.

**Why it matters.** "Address already in use" makes gates fail at random.

**Change.** Every test server listens on `127.0.0.1:0` and passes the port it got. Keep a fixed port only where a test cannot learn it, and then give one port to each test by name.

### 14. Turning "shell" off in Codex leaves `unified_exec` on (major)

**Where.** 10.3 row `codex`, 10.5 row `codex`.

**What.** I ran `codex features list` with a scratch `CODEX_HOME`. `unified_exec` is stable and on, and so are `browser_use`, `browser_use_external`, `computer_use`, `in_app_browser`, `sleep_tool` and `tool_suggest`. `unified_exec` gives the model a command tool besides `shell_tool`. The list `shell, apply_patch, web_search, view_image, image_generation` misses these.

**Why it matters.** The owner switches `shell` off. The panel says off, and Codex still runs commands through `exec_command`. The same goes for computer use and the browser.

**Change.** The row `shell` turns off both `features.shell_tool` and `features.unified_exec`. Add rows for `browser_use` (with `browser_use_external` and `in_app_browser`), `computer_use`, `sleep_tool` and `tool_suggest`, each with its `-c features.<name>=false`. Write the source as the run of `codex features list` (0.153.4). E417 records one turn with `shell` off and checks that no `commandExecution` item comes.

### 15. On Linux, the `--agents` argument can pass the limit of one argument (major)

**Where.** 12.3, 12.4, section 16 (`SUBAGENTS_ARG_MAX_BYTES` 262,144, `SUBAGENT_PROMPT_MAX_BYTES` 12,288).

**What.** Linux refuses one argument or environment string above `MAX_ARG_STRLEN` (32 pages, 131,072 bytes) with `E2BIG`. That is from memory, not run here. 16 sub-agents × 12,288 bytes is 196,608 bytes, and the limit allows 262,144. `OPENCODE_CONFIG_CONTENT` is one environment string with the same limit. Also, the row of 16 says "16 of them stay below `SUBAGENTS_ARG_MAX_BYTES`", but JSON escapes can double a prompt.

**Why it matters.** On a Linux host, every Claude chat of an organization with large sub-agents fails to start ("The program did not start"), and the notice of 12.3 never shows.

**Change.** Set `SUBAGENTS_ARG_MAX_BYTES` to 131,000 (on every host, so that the behavior is the same everywhere), and give the same limit to the sub-agent part of `OPENCODE_CONFIG_CONTENT`. Lower `SUBAGENT_PROMPT_MAX_BYTES` to 6,144 so that 16 sub-agents fit. Mark the Linux limit as from memory.

### 16. An "Always" can move to another tool when a server reorders its list (major)

**Where.** 5.1 rules 4 and 6, 4.2 rule 2, 9 rule 3.

**What.** The clash rule depends on the order of the list, and `replace_tools` deletes and inserts again at each list. Take a server that gives `x.y`, then `x_y`. The first gets `srv__x_y`, the second the hashed form. If the server gives them in the other order next time, `x_y` becomes `srv__x_y`. The row `hub:srv__x_y = always` then belongs to the other tool.

**Why it matters.** The owner said "Always" for a read tool, and a write tool now runs with no card. 5.1 rule 6 promises the opposite ("the name of a tool stays the same while its server keeps it").

**Change.** At each list, seed `taken` with the hub names that the tools keeping their server name had before. Such a tool keeps its old hub name, and only new tools take free names. Add the test `e403_hub_name_stays_when_the_order_changes`.

### 17. A new URL keeps the header secret and the "Always" rows (major)

**Where.** 6.1, the first bullet under the table; 4.2 rule 3.

**What.** A new `url` removes only `oauth` and `oauth-client`. The `header` secret stays and is sent to the new URL. A new `command` keeps the `env:` secrets. The `ALWAYS` rows of `hub:<name>__…` stay for a server that is now another program or another site.

**Why it matters.** The owner fixes a URL with a typo of the domain, or points the server at a test site, and his API token goes there in the first request. A row of "Always" given to the real Notion counts for whatever is now behind the name.

**Change.**
- A change of the origin of `url` removes `header` too.
- A change of `command[0]` removes every `env:` secret.
- Either change sets every `always` row of the server's keys back to `on`, in the same transaction, and sends `tools_changed`.
- Test: `e410_new_origin_removes_header_and_always`.

### 18. The value of `set_mcp_secret` can reach a log through `Debug` (major)

**Where.** 7.3 ("No error, no log line and no `Debug` holds a value"), 7.4.

**What.** The rule covers `Secret` only. The prost message `SetMcpSecret` derives a `Debug` that prints `value`. `engine/work/src/engine.rs:770` already formats any unknown command with `{other:?}` into an `INTERNAL` error, which goes back to the client and into the log. That is exactly the path of `set_mcp_secret` before E419 wires it, or on an engine of the role `local`. Swift's `debugDescription` of `PWSetMcpSecret` prints it too. Error causes of `hyper` and of OAuth can also hold the server URL, which 3 says may hold a token, and 6.5 rule 6 and 18 send causes to the log.

**Why it matters.** "Never back" breaks on a path that already exists.

**Change.**
- In P4.0, give `SetMcpSecret` a `Debug` that prints only the slot and the length. With prost this is `skip_debug` through `type_attribute` in the build script of `pitwall-protocol`, plus a hand-written `impl Debug`. Name that file in 22.
- The fallback of `engine.rs` prints only the name of the variant.
- `HttpError` and `OAuthError` never hold a URL with its query: they hold the origin and the path only.
- Tests: `e419_set_secret_debug_hides_value`, and `e407_errors_have_no_query`.

### 19. A hub tool turned on, or a new tool of a server, does not reach a live agent (major)

**Where.** 10.6 rule 2, 10.4 rule 2 (`next_prompt` is false for hub rows).

**What.** The digest covers only the command line and the environment. A hub change does not change them, so a live process is not stopped. The process keeps the `tools/list` of its start until the idle stop (`AGENT_IDLE_STOP` is 3,600 s) or the next engine start. A tool turned off is refused at once (5.3), but a tool turned on or newly listed is not seen.

**Why it matters.** The owner adds Notion and asks the open chat to use it. The agent says it has no such tool, while the panel shows it on with no "next prompt" line.

**Change.** Put the sorted list of offered hub names into the digest of 10.6, so a change restarts the process like a built-in tool does. Set `next_prompt` true for hub rows when the change turns a tool on.

### 20. An abandoned login breaks a working server (major)

**Where.** 8.1 rule 5, W10.

**What.** The redirect port changes at each login (8.5 rule 1), so `begin_mcp_login` registers again almost every time and writes `oauth-client` and the two columns at once. The `oauth` token that the old client got stays. Its next refresh sends the new `client_id` with the old refresh token: the answer is 400, then `NEEDS_LOGIN` (8.4 rule 4).

**Why it matters.** The owner presses "Log in" on a server that works and closes the tab. An hour later the server needs a login.

**Change.** Keep the new registration in the flow, in memory. Write `oauth-client`, `oauth_issuer` and `oauth_redirect_uri` only at a successful `finish_mcp_login`, together with `oauth`. Test: `e408_abandoned_login_keeps_the_old_client`.

### 21. Limits with no test at the limit (major)

**Where.** Section 16 and the cards.

**What.** No acceptance test is named for: `MCP_SERVERS_MAX`, the whole field table of 6.1 (`MCP_SERVER_NAME_MAX`, `pitwall` refused, the URL schemes, `MCP_URL_MAX_BYTES`, `header_name` and its forbidden list, `MCP_ENV_MAX`, `MCP_COMMAND_ARGS_MAX`, `MCP_COMMAND_ARG_MAX_BYTES`, the `transport` change), `SECRET_MAX_BYTES` and the slot rules of `set_mcp_secret`, `MCP_CONNECT_WAIT`, `MCP_STDERR_LOG_BYTES` (the move to `.1`), `OAUTH_FLOWS_MAX`, `OAUTH_REFRESH_EARLY`, `OAUTH_BODY_MAX_BYTES`, `HUB_DESCRIPTION_MAX_BYTES`, `TOOL_DESCRIPTION_SHOW_BYTES`, `DEVICES_MAX`, `DEVICE_NAME_MAX`, `DEVICE_CWD_MAX_BYTES`, and `DEVICE_RUN_MAX_TIMEOUT` on the host side. `TOOL_KEY_MAX_BYTES` is only in "Tests that you add".

**Why it matters.** The checker's brief asks for a test at each limit that a card touches. A limit with no test is a limit that a builder can get wrong by one.

**Change.** Add `e410_upsert_checks` (one case for each row of 6.1, at the limit and one above it), `e410_servers_max`, `e410_secret_slot_and_size`, `e410_stderr_moves_at_the_limit`, `e410_connect_time_limit`, `e408_flows_max_replaces_the_oldest`, `e408_refresh_before_expiry`, `e408_body_above_max_fails`, `e404_description_cut`, `e403_description_show_cut`, `e415_devices_max_and_name_limit`, and make `e412_key_too_long` an acceptance test.

### 22. Hub tools reach Codex and OpenCode chats before their decoders read the notes (major)

**Where.** 9 rule 9, 21 (E411 and E417), 22.6.

**What.** E419 offers outside tools and `run_agent` to every chat. If part 5 has merged, Codex and OpenCode chats get them through their hub entry, but `hub_approval` gives a card only in the Claude decoder until E417 merges. Also, part 5's skeleton S5 moves the notes out of the Claude decoder into a shared `notes_events.rs` (CONTRACTS-5.md section 21, S5). So if part 5 merges first, E411's file `engine/agent/src/claude/decode.rs` is the wrong place.

**Why it matters.** A Codex chat calls `notion__search`. The note is a `raw` event, there is no card, the call waits 900 s, and the owner sees a hung turn.

**Change.**
- Until E417, offer outside tools and `run_agent` only to chats of the kind `claude`, and test it (`e419_codex_gets_no_outside_tool_before_e417`).
- Write E411 for both orders: before part 5, the notes go in `claude/decode.rs`; after part 5, in the shared notes module, and each kind's `decoder_version` grows then.

### 23. The model that an agent gives to `run_agent` goes onto a command line unchecked (major)

**Where.** 13.2 rule 3 ("`model`: any text").

**What.** For Claude the nested chat starts with `--model <model>`, and that text comes from the calling agent, which may have been injected. A model such as `--dangerously-skip-permissions`, or one with a space, reaches the parser of the other program. I did not run how Claude's parser reads `--model -x`.

**Why it matters.** A prompt injection on one agent can try to start another agent with a flag the owner never set.

**Change.** `model` is empty, or 1 to `SUBAGENT_MODEL_MAX_BYTES` with no space, no control character and not starting with `-`. Otherwise the result is "Not a model name: <model>.". Use the same rule for `create_chat` and `update_chat` (a change of CONTRACTS-3.md 11.1, in 22.5). Test: `e414_model_with_a_dash_is_refused`.

## Minor

### 24. HEAD does not build (minor)

**What.** I ran `cargo build -p pitwall-agent` at HEAD. It fails with 4 errors: `ApprovalRequested` without `server` (`decode.rs:788`), `NestedRun` missing from a match (`decode.rs:1593`), and `ApprovalOutcome::AllowAlways` and `ApprovalBy::TimeLimit` missing from matches (`notes.rs:119` and `notes.rs:143`). So no `e40_` test can run at HEAD.

**Change.** Say in section 21 that P4.0 fixes these four in the same commit as the schema. A card branch made from this commit cannot build.

### 25. Two count tests, not one (minor)

**What.** 22.7 names "the lead's unit test `assert_eq!(SCHEMA_VERSION, 3)`". `engine/store/src/lib.rs` has it at lines 223 and 327.

**Change.** Name both.

### 26. The migration order holds only if no store ran a part branch (minor)

**Where.** 4.1.

**What.** `user_version` 4 means 0005 if part 4 merged first, and 0004 if part 5 did. A store that once ran a build of the other branch (a test engine, a pilot) then skips one file and runs the other again, and fails with "duplicate column".

**Change.** Add a line: no build of a part branch ever runs on a store that main will open. Or the runner checks one table of each file before it trusts `user_version`. That is the lead's choice.

### 27. RFC 8414: the issuer is not checked (minor)

**Where.** 8.1 rule 4.

**What.** The `issuer` member of the metadata must equal the issuer that the engine used to build its URL, and the RFC says not to use metadata where it differs. The text does not check it.

**Change.** Add the check, with the error "The login data of the server does not match its URL.".

### 28. The scope of `WWW-Authenticate` is ignored (minor)

**Where.** 8.1 rule 2.

**What.** The lead's run on Notion shows `scope="default"` in `WWW-Authenticate`. The rule reads the scope only from `scopes_supported`.

**Change.** Use the `scope` of the `401` when present, else `scopes_supported`.

### 29. A token in the URL query reaches the login server, and loopback `http` is allowed too widely (minor)

**Where.** 8.2 rule 3, 8.3, 8.1.

**What.** `resource` is the whole server URL. A query that holds a token (section 3 allows that) then goes to the authorization server and into the browser history. Separately, loopback `http` is allowed for every discovery and token URL. A remote server can then name `http://127.0.0.1:<port>/…` and make the engine `POST` to a local service of the host.

**Change.** `resource` is the URL without its query, or `OAUTH` with a query in the URL is `INVALID_ARGUMENT`. Allow loopback `http` in section 8 only when the server URL itself is loopback.

### 30. Rules of `stderr.log` that are missing (minor)

**Where.** 6.2 rule 4.

**What.** No line limit: a server that prints 1 GB with no line end holds it in memory. A secret printed across two writes, or with a line end inside (an `env:` value can hold one), passes the replacement.

**Change.** Cut a line at `AGENT_STDERR_LINE_MAX`. Replace secrets before the cut, on the line plus the last `SECRET_MAX_BYTES` of the line before. Say that a secret that the server encodes (base64, split) is not caught.

### 31. Small mismatches in the table of commands and the schema (minor)

**What.**
- `register_device` lacks `LIMIT_EXCEEDED` (`DEVICES_MAX`, 14.2 rule 3).
- No command removes an organization, so "for each sub-agent of an organization that is removed" (section 2) and `e402_remove_organization_removes_subagents` describe something that cannot happen.
- `DeviceRunResult.error` says "a fixed text of section 18", but section 18 has no device texts.
- `ALLOW_ALWAYS` on an agent's own question, and `choice_id` (part 5) on an engine question, are not said to be `INVALID_ARGUMENT`.

**Change.** Fix each one.

### 32. The allow list is keyed by `host_id`, and "Always" is on by default (minor)

**Where.** 14.6; ARCHITECTURE.md 19 ("an allow list for exact commands is opt-in for each device").

**What.** `host_id` is what the host says in `Welcome`, and a taken-over host can say another host's ID. "Always" is offered with no opt-in.

**Change.**
- Key the list by the app's own host record ID, and refuse a connection whose `Welcome.host_id` is not the record's.
- "Always" shows only after the owner turns on "Allow 'Always' for <host>" in the device settings.
- When the switch is off, the app sends `unregister_device` at each connect, not only when the owner turns it off.

### 33. Snapshot tests have no reference picture (minor)

**Where.** A402 (`a402_snapshotMatchesReference`), A403 (`a403_sheetSnapshot`), A405 (`a405_snapshot`).

**What.** `design/reference/` has no picture of the tools drawer, the servers sheet or the sub-agents editor.

**Change.** Say what each test compares: the model rows, or a picture that the lead makes in P4.0.

### 34. Done-when steps "by hand" come before the parts they need (minor)

**Where.** E408 (a Notion login), E413 (items 2 and 3), E415 (item 5), E418 Needs.

**What.** These need the app (A408) and the wiring (E419). E418's test also needs E411 and E419.

**Change.** Move every step by hand to E418 and A408, and set E418 Needs to E411, E419 and A408.

### 35. Names in the cards that the contract does not have (minor)

**What.** The cards point at `cards-p4/<ID>.md` (they are in `tasks/`). `CallTarget` (E404) and `offered_hub_tools` (E403) are not in the contract.

**Change.** Use one set of names.

### 36. Built-in tool names can hold a comma or a space (minor)

**Where.** 10.1.

**What.** The `<name>` of `builtin:` keys has no character rule. Claude splits `--disallowedTools` on a comma or a space, so a name with one of these disallows two tools.

**Change.** `<name>` is made of `A-Z`, `a-z`, `0-9`, `_` and `-`.

### 37. `npx` is not found by a host engine started by launchd (minor)

**Where.** 6.2 rule 2.

**What.** The server gets the `PATH` of the engine, and an engine started by launchd has no `/opt/homebrew/bin`.

**Change.** Say that the `PATH` of a stdio server is the one of the login shell (as for a terminal, CONTRACTS.md 8.2), or that the edit sheet asks for an absolute path when the first word has no `/`.

### 38. Rules of `cwd` that are not clear (minor)

**Where.** 14.5 rule 3, 14.3 rule 1.

**What.** Is `~user` the home folder followed by `user`? The host cannot check that a folder of the device exists.

**Change.** Only `~` and `~/…` are expanded. The host checks length, NUL and timeout only.

### 39. The leak test will flag `DeviceRunRequest` (minor)

**Where.** Section 3.

**What.** The home folder has the same path on both Macs of one owner. A device `cwd` such as `/Users/marc/…` therefore looks like a host path to the leak test.

**Change.** List `DeviceRunRequest.cwd` and `command` as content of the agent, which the leak test skips, as `input_json` is.

### 40. Card sizes (minor)

**What.** Section 24 already names E410 and E413. E419 (15 commands, a stream, the snapshot, `pitwalld`) and E415 (registration, stream, expiry, texts) will also pass 400 lines.

**Change.** Split E415 into registration and stream (E415a) and the `device_run` call (E415b).

### 41. A cancel can arrive before its call (minor)

**Where.** 5.3, 5.5.

**What.** `hub_call` runs beside, so `notifications/cancelled` for request X can reach the engine before the task of X is waiting. Request IDs repeat when `pitwall mcp` starts again.

**Change.** Register a call by `(connection, id)` before its task is spawned, and keep a cancelled ID for `HUB_CALLS_MAX` calls.

### 42. Servers are shared by every organization (minor)

**Where.** Section 6, 10.2.

**What.** A new server is on in every organization by default, so a Personal chat that reads web pages gets the work Notion (with a card). The one session of a stateful server is shared by chats of different organizations.

**Change.** At "Add", the app writes `server:<name> = off` for every organization but the one that the owner picks. Note the shared session in section 15.

### 43. The test of an untrusted certificate can pass for the wrong reason (minor)

**Where.** E407 (`e407_https_with_untrusted_certificate_fails`).

**What.** If the sandbox stops `rustls-native-certs` from reading the system roots, the set is empty and every TLS connection fails, so this test passes anyway.

**Change.** Assert the exact text "The certificate of the server is not valid.", and name the fixture (a self-signed certificate and key under `engine/net/tests/fixtures/`, made by the lead).

## Checked by running

- `protoc` 36.2 with `-I proto --descriptor_set_out`: the schema with the part 4 diff compiles.
- `sqlite3`: 0001, 0002, 0003 and 0005 run in that order on an empty file with no error.
- `cargo build -p pitwall-agent` at HEAD: 4 errors (finding 24). So `cargo test -p pitwall-agent e40_` did not run.
- `claude --help` (2.1.6): `--agents <json>`, and `--allowedTools` and `--disallowedTools` as lists separated by a comma or a space, `--tools`, `--strict-mcp-config`.
- `codex features list` (scratch `CODEX_HOME`): `shell_tool`, `unified_exec`, `view_image`, `image_generation`, `browser_use`, `computer_use`, `in_app_browser`, `sleep_tool`, `tool_suggest` and `multi_agent` are stable and on. `codex --version` printed only a warning, so the version is not confirmed.
- `opencode agent create --help` (1.18.28): the list of permissions `bash, read, edit, glob, grep, webfetch, task, todowrite, websearch, lsp, skill`.
- D1 fixture `text.frames.jsonl`: the `init` frame of `claude` 2.1.322 has 29 tools, `mcp_servers` empty, and the agents `claude, Explore, general-purpose, Plan, statusline-setup, web-fetch`.
- Read in the code and confirmed: the pins of finding 1; `Upper::execute(command, local)` and `StreamName` (finding 5); `Client::command(&mut self)` (finding 11); `pitwall chat allow` and no deny of `state/` (finding 6); `engine.rs:770` `{other:?}` (finding 18); `delete_workspace_rows` (finding 7); `EngineOptions` with no waits (finding 12); `scripts/gate.sh` `prefix_of E401` = `e401_` (good); `subtle` is already in `net` (good). By counting part 5's commands, results and fields in `CONTRACTS-5.md`, the free numbers of section 3 fit: 8 commands, 5 results, 2 host events, 1 `Chat` field.

## Not checked

- Whether `--allowedTools mcp__pitwall` allows every tool of the server, `MCP_TOOL_TIMEOUT`, and whether Claude sends `notifications/cancelled` on an interrupt (no model turn).
- How Claude parses `--model -x` (finding 23).
- Linux `MAX_ARG_STRLEN` (from memory, finding 15).
- Codex `tool_timeout_sec`, `web_search="disabled"`, and that `features.unified_exec=false` removes `exec_command` (finding 14).
- OpenCode's `deny`, its sub-agent keys and its MCP wait.
- Notion live (the lead did it on 13 Nov).
- The licenses and versions of the new crates.
- The Swift build with the new schema.
- No `e40_` test ran (HEAD does not build).

---

**Done.** I read the contract, the schema diff, the migration and all 27 cards against the merged contracts and code. I ran `protoc`, `sqlite3`, `cargo build`, and the help of the three agents, and read the D1 fixture. I wrote 43 findings (5 blockers, 18 major, 20 minor) in `review-p4/P4K.md`, the only file I changed.

**Not done.** No `e40_` test ran, because HEAD does not compile with the schema diff. I did not run a Swift build. I did not check each line of 22.1's crate table.

**Not sure.** Finding 15 rests on the Linux argument limit from memory. Finding 23 depends on how Claude's parser treats a value that starts with `-`. Finding 14 assumes that `unified_exec` adds a command tool, which the feature list suggests but no turn shows. Finding 6's fix depends on the lead accepting that the device `cli` may not answer engine questions.
