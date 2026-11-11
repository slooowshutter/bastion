# 02 - Agent integration layer

How the host daemon starts, drives, observes, resumes and stops Claude Code and Codex sessions.

- Date of research: 10 Nov 2026.
- Installed on this machine: Claude Code 2.1.306, Codex CLI 0.153.4 (both checked with `--version`).
- Latest upstream today: Claude Code 2.1.321 (9 Nov 2026) [S26], Codex CLI 0.167.0 stable (6 Nov 2026) [S39].
- Legend: **VERIFIED** = I read the primary source today. **VERIFIED (local)** = I observed it on this machine today. **UNVERIFIED** = not checked against a primary source today.
- `[Sxx]` refers to the source list in section 6.
- No agent session was started and no model usage was spent for this report.

---

## 1. Recommendation in 10 lines

1. Define our own `AgentAdapter` interface and one normalized event model in the daemon. Do not use a vendor protocol as the internal model.
2. Claude adapter: start the official, unmodified `claude` binary from a pinned absolute path, one process for each chat, with `--input-format stream-json --output-format stream-json --verbose --include-partial-messages --permission-prompt-tool stdio`. Speak the control protocol (newline-delimited JSON on stdin and stdout) directly. A Swift or Rust host does not need the Agent SDK library.
3. Codex adapter: use `codex app-server` (JSON-RPC: `thread/*`, `turn/*`, `item/*`, `account/*`). `codex exec --json` cannot answer approvals or steer a turn. `codex mcp-server` is removed upstream.
4. Third adapter: a generic ACP v1 client for all other agents (OpenCode, Gemini CLI, Cursor, Copilot). Do not put ACP between the daemon and Claude or Codex: their ACP adapters are extra layers on the same two native protocols.
5. Accounts: one `CLAUDE_CONFIG_DIR` for each Claude subscription. This is the documented method. The user signs in himself with `claude auth login` in a terminal tab. The daemon reads `claude auth status` (JSON) and stream events only. It never reads a token.
6. Usage limits: watch `rate_limit_event`, `assistant.error == "rate_limit"` and `result.api_error_status == 429`. Read the limit windows with the `/usage` prompt (`usage_report`). Change the account at a turn boundary: stop the process, then start it with the other `CLAUDE_CONFIG_DIR` and `--resume=<session-id>`.
7. An account change has three known costs: a cold prompt cache (the cache is isolated for each organization), dropped thinking blocks on Sonnet 5.5, Haiku 5.5, Fable 5.2 and Mythos 5.2 (they are bound to the account), and model differences between plans.
8. Keep a terminal fallback from day 1: "Open this chat in a terminal" runs `claude --resume <id>` or `codex resume <id>` in a PTY tab. This gives all TUI-only features with no adapter work.
9. Pin binaries for each host. Claude Code ships about 5 releases each week. Use a `current` slot and a `candidate` slot, a contract test suite for each new binary, capability detection, and a tolerant decoder that keeps the raw frames.
10. Largest risk to track: the docs say `--bare` "will become the default for `-p` in a future release", and bare mode never reads the subscription login. Check this at each update.

---

## 2. Findings with evidence

### 2.1 Claude Code: the headless interface (question 1)

#### 2.1.1 How real hosts start it

Conductor starts Claude Code like this (two live processes, read with `ps`). VERIFIED (local).

```text
<app support>/agent-binaries/claude/2.1.321/claude
    --output-format stream-json --verbose --input-format stream-json
    --thinking=adaptive --thinking-display=summarized --effort=xhigh --max-turns=1000
    --model=<model id> --permission-prompt-tool=stdio
    --disallowedTools=AskUserQuestion --setting-sources=user,project,local
    --permission-mode=bypassPermissions --session-mirror
    --plugin-dir=<conductor skill dir> --session-id=<uuid>      (or --resume=<uuid>)
    --chrome --settings {"outputStyle":"Concise"}
```

Facts from this observation:

- Conductor does not pass `-p`. VERIFIED (local). The Python SDK builds the same command without `-p` [S25]. VERIFIED. The stream mode thus starts without `-p` when the process runs on pipes. Which condition selects it (the format flags or a stdout that is not a terminal) is UNVERIFIED. Pass `-p` explicitly in our adapter only if the prototype shows that it is necessary.
- A shell inside such a session inherits `CLAUDE_CODE_ENTRYPOINT=sdk-ts`, `CLAUDE_AGENT_SDK_VERSION=0.3.321`, `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1` and `CLAUDE_CONFIG_DIR`. VERIFIED (local, variable names and these values only). Conductor thus uses the TypeScript Agent SDK with a pinned binary of the same patch number.
- Conductor does not pass `--include-partial-messages`. VERIFIED (local, two processes). Without this flag there are no `stream_event` frames [S4], so it receives complete message blocks and no token deltas.
- Memory: the two live headless processes use 274 MB and 849 MB (RSS). VERIFIED (local). The docs give 230 to 260 MB for an idle spare process [S4]. VERIFIED.

#### 2.1.2 Flags

`claude --help` does not list every flag. The CLI reference says so [S2]. VERIFIED.

| Flag | Behavior | Status |
| :- | :- | :- |
| `-p`, `--print` | Non-interactive run. Exit code 0 on success. No workspace trust dialog. SIGTERM gives exit code 143 and leaves the turn unfinished. SIGINT ends the turn. Rejects `--bg`. | Documented [S1][S2]. VERIFIED |
| `--output-format text\|json\|stream-json` | `stream-json` is newline-delimited JSON, one event for each line. The last line of a turn is a `result` message. Use with `--verbose`. | Documented [S1]. VERIFIED |
| `--input-format text\|stream-json` | `stream-json` keeps stdin open. The host writes user messages and control messages as JSON lines. | One line in [S2]. The message shape is `SDKUserMessage` in [S4]. VERIFIED |
| `--include-partial-messages` | Adds `stream_event` frames (raw API stream events: `content_block_delta` and others). Main session only. | Documented [S1][S4]. VERIFIED |
| `--replay-user-messages` | Echoes user messages from stdin on stdout as an acknowledgment. | Documented [S2]. VERIFIED |
| `--include-hook-events` | Adds `hook_started`, `hook_progress`, `hook_response` frames. `SessionStart` and `Setup` hook events are always included. | Documented [S2]. VERIFIED |
| `--forward-subagent-text` | Sends subagent text and thinking as complete `assistant` and `user` messages with `parent_tool_use_id`. Needs v2.1.211. | Documented [S1][S2]. VERIFIED |
| `--resume <id\|name\|/abs/path.jsonl>` | Resumes by session ID, name, or absolute transcript path. ID lookup covers every project on the machine since v2.1.223. | Documented [S1][S2][S10]. VERIFIED |
| `--continue`, `-c` | Most recent conversation in the current directory. Skips `-p` and SDK sessions unless used with `-p`. | Documented [S2]. VERIFIED |
| `--session-id <uuid>` | The host selects the session ID before the first event. | Documented [S2]. VERIFIED |
| `--fork-session` | With `--resume`: new session ID, copied history. | Documented [S2]. VERIFIED |
| `--permission-mode` | `default` (alias `manual`), `acceptEdits`, `plan`, `auto`, `dontAsk`, `bypassPermissions`. Since v2.1.302 a `-p` run starts in Manual mode when nothing sets a mode. | Documented [S1][S2]. VERIFIED |
| `--permission-prompt-tool <name>` | Documented value: an MCP tool name such as `mcp__server__tool`. The value `stdio` sends permission requests to the host as `can_use_tool` control requests. | `stdio` is not in the CLI reference. The SDKs set it [S25] and Conductor uses it. VERIFIED (source and local) |
| `--permission-prompts host\|none` | `none` denies everything that would prompt. Needs v2.1.259. | Documented [S1]. VERIFIED |
| `--allowedTools`, `--disallowedTools`, `--tools` | Allow rules, deny rules, and the built-in tool set. Rule syntax `Bash(git diff *)`. | Documented [S1][S2]. VERIFIED |
| `--model`, `--fallback-model`, `--effort` | Alias (`sonnet`, `opus`, `haiku`, `fable`) or full model name. Fallback chain is comma-separated. | Documented [S2]. VERIFIED |
| `--append-system-prompt`, `--append-system-prompt-file`, `--system-prompt`, `--system-prompt-file`, `--system-prompt-snapshot on\|off` | The system prompt is recorded on the first request and reused on each resume until the conversation is compacted. | Documented [S2]. VERIFIED |
| `--mcp-config`, `--strict-mcp-config` | MCP servers from JSON files or strings. With `-p`, Claude Code waits up to `MCP_TIMEOUT` (30 s) for pending servers. | Documented [S1][S2]. VERIFIED |
| `--settings <file-or-json>`, `--setting-sources user,project,local` | Extra settings layer for this session. Hooks can be given here. | Documented [S2]. VERIFIED |
| `--add-dir` | More working directories. Not restored on resume: pass it again. | Documented [S2][S10]. VERIFIED |
| `--bare` | Skips hooks, plugins, MCP discovery, auto memory, CLAUDE.md. **Never reads OAuth or the Keychain.** Needs `ANTHROPIC_API_KEY` or `apiKeyHelper`. | Documented [S1][S15]. VERIFIED |
| `--thinking`, `--thinking-display`, `--max-thinking-tokens`, `--session-mirror`, `--resume-session-at`, `--resume-drops-turn`, `--task-budget` | Used by the SDKs and by Conductor. | Not in the CLI reference. Seen in [S25] and local `ps`. VERIFIED that they exist, UNVERIFIED semantics |

Other facts for a host:

- A resumed session does not restore `--mcp-config`, `--settings`, `--plugin-dir`, `--fallback-model` or `--add-dir`. Pass them again [S10]. VERIFIED.
- Slash commands in stream mode: user skills and custom commands work when the prompt starts with `/name`. `/model <x>`, `/effort <x>`, `/compact`, `/clear`, `/context`, `/usage`, `/config key=value`, `/output-style <x>` work. Terminal-only commands such as `/login` are not available [S1]. VERIFIED.
- A `-p` run without `--bare` runs project hooks and connects `.mcp.json` servers with no trust dialog [S1]. VERIFIED. The daemon must treat a new repository as untrusted input.

#### 2.1.3 Input on stdin

All messages are one JSON object for each line.

User message (`SDKUserMessage`) [S4][S5]. VERIFIED.

```json
{"type":"user","uuid":"<uuid>","session_id":"<id>","parent_tool_use_id":null,
 "message":{"role":"user","content":[
     {"type":"text","text":"Review this diagram"},
     {"type":"image","source":{"type":"base64","media_type":"image/png","data":"..."}}]},
 "priority":"next","origin":{"kind":"human"}}
```

- `priority`: `next` (default, read in the same turn after running tools finish), `later` (new turn), `now` (interrupt or move work to the background, v2.1.286) [S4]. VERIFIED.
- `shouldQuery: false` appends context without a model call. `isSynthetic: true` marks text that the user did not write. `client_composed: true` stops `@path` and `/command` expansion. `pasted_content` and `inline_pastes` mark pasted text [S4]. VERIFIED.
- If you set `uuid`, results echo it in `user_message_uuid`. This is the correlation key for the UI [S4]. VERIFIED.

Control messages. The envelope is not described in a protocol document. It is visible in the MIT-licensed Python SDK source [S25]. VERIFIED (source).

```json
{"type":"control_request","request_id":"req_1_a1b2c3d4","request":{"subtype":"initialize","hooks":null}}
{"type":"control_request","request_id":"req_2_...","request":{"subtype":"interrupt"}}
{"type":"control_request","request_id":"req_3_...","request":{"subtype":"set_model","model":"sonnet"}}
{"type":"control_request","request_id":"req_4_...","request":{"subtype":"set_permission_mode","mode":"plan"}}
{"type":"control_request","request_id":"req_5_...","request":{"subtype":"stop_task","task_id":"<id>"}}
```

Host-to-CLI subtypes confirmed in the Python SDK: `initialize`, `interrupt`, `set_permission_mode`, `set_model`, `mcp_status`, `get_context_usage`, `rewind_files`, `mcp_reconnect`, `mcp_toggle`, `stop_task` [S25]. VERIFIED. The TypeScript `Query` object has more methods (`applyFlagSettings`, `accountInfo`, `supportedModels`, `supportedCommands`, `getContextUsage`, `readFile`, `reloadPlugins`, `reloadSkills`, `setMcpServers`, `backgroundTasks`, `reinitialize`, `rewindFiles`, `streamInput`, `close`) [S4]. VERIFIED as SDK methods. Their wire subtype names are UNVERIFIED.

CLI-to-host requests that the host must answer [S25]. VERIFIED (source).

```json
{"type":"control_request","request_id":"<id>","request":{"subtype":"can_use_tool","tool_name":"Bash",
 "input":{"command":"npm test"},"tool_use_id":"toolu_...","permission_suggestions":[...],
 "blocked_path":null,"decision_reason":"...","title":"...","description":"...","agent_id":"..."}}
```

Answer:

```json
{"type":"control_response","response":{"subtype":"success","request_id":"<id>",
 "response":{"behavior":"allow","updatedInput":{"command":"npm test"},"updatedPermissions":[...]}}}
{"type":"control_response","response":{"subtype":"success","request_id":"<id>",
 "response":{"behavior":"deny","message":"User declined","interrupt":true}}}
```

- Other CLI-to-host subtypes: `hook_callback` (hooks registered in `initialize`) and `mcp_message` (in-process SDK MCP servers). The CLI can send `control_cancel_request` to withdraw a request [S25]. VERIFIED (source).
- `AskUserQuestion` and plan approval (`ExitPlanMode`, edits in plan mode) arrive as `can_use_tool` requests. Answers go back in `updatedInput` (`questions`, `answers`, optional `response`) [S8][S9]. VERIFIED.
- Permission prompts do not time out. A request with no answer blocks the tool call forever [S4]. VERIFIED.
- The `initialize` response carries `commands`, `agents`, `models`, `account` (`email`, `organization`, `subscriptionType`), `output_style`, `claude_code_version`, and a `pending_permission_requests` array on the response wrapper (v2.1.268). A repeated `initialize` after a transport gap redelivers pending permission requests and a snapshot of live background tasks [S4]. VERIFIED. This is the hook for "daemon reconnects to a live agent".
- `interrupt` returns a receipt (`still_queued`, `cancelled`) when `system/init.capabilities` contains `interrupt_receipt_v1`. The field `cancel_queued: true` on the request needs `interrupt_cancel_queued_v1` (v2.1.219) [S4]. VERIFIED.
- Closing stdin ends the input. The Python SDK waits 5 s for a clean exit, then sends SIGTERM, then SIGKILL, because the process must flush the session file [S25]. VERIFIED (source).

#### 2.1.4 Events on stdout

`tool_use` and `tool_result` are not top-level events. They are content blocks inside `assistant` and `user` messages.

| `type` / `subtype` | Content | Source |
| :- | :- | :- |
| `system` / `init` | `session_id`, `claude_code_version`, `cwd`, `model`, `permissionMode`, `tools`, `mcp_servers`, `slash_commands`, `skills`, `plugins`, `apiKeySource`, `capabilities[]`, `fast_mode_state` | [S1][S4] VERIFIED |
| `assistant` | `message` (API message: `content` blocks `text`, `thinking`, `tool_use`; `usage`; `model`; `stop_reason`), `parent_tool_use_id`, `agent_id`, `error`, `aborted`, `usage_report`, `context_usage` | [S4] VERIFIED |
| `user` | Tool results (`tool_result` blocks plus structured `tool_use_result`), replays (`isReplay`), injected turns (`origin`) | [S4] VERIFIED |
| `stream_event` | Raw API stream event in `event` (`message_start`, `content_block_start`, `content_block_delta`, `content_block_stop`, `message_delta`, `message_stop`, `ping`). `ttft_ms` on `message_start` | [S1][S4] VERIFIED |
| `result` | `subtype`: `success`, `error_max_turns`, `error_during_execution`, `error_max_budget_usd`, `error_max_structured_output_retries`. Fields: `is_error`, `api_error_status`, `num_turns`, `duration_ms`, `usage`, `modelUsage`, `total_cost_usd`, `permission_denials`, `terminal_reason`, `stop_reason`, `queued_turn_count`, `result_index`, `origin` | [S4] VERIFIED |
| `rate_limit_event` | `rate_limit_info`: `status` (`allowed`, `allowed_warning`, `rejected`), `resetsAt`, `utilization`, `errorCode: "credits_required"` | [S4] VERIFIED |
| `system` / `api_retry` | `attempt`, `max_retries`, `retry_delay_ms`, `error_status`, `error` (`rate_limit`, `overloaded`, `authentication_failed`, `billing_error`, `model_not_found`, `server_error`, and others) | [S1] VERIFIED |
| `system` / `status` | `status: "compacting" \| null`, `permissionMode` | [S4] VERIFIED |
| `system` / `compact_boundary` | `compact_metadata.trigger` (`manual`, `auto`), `pre_tokens` | [S4] VERIFIED |
| `system` / `session_state_changed` | `state`: `idle`, `running`, `requires_action`. Needs `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1` | [S4][S16] VERIFIED |
| `system` / `task_started`, `task_progress`, `task_updated`, `task_notification`, `background_tasks_changed` | Subagents, background shell commands, monitors. `task_id`, `run_id`, `parent_task_id`, `task_type`, `is_backgrounded`, `status`, `summary`. `background_tasks_changed` carries the full live set | [S4] VERIFIED |
| `tool_progress` | `tool_use_id`, `tool_name`, `elapsed_time_seconds`, `heartbeat` (each 30 s), `subagent_retry` | [S4] VERIFIED |
| `system` / `permission_denied` | Denial without a prompt: `tool_name`, `tool_use_id`, `decision_reason_type`, `message` | [S4] VERIFIED |
| `system` / `informational` | Warnings and hook feedback: `content`, `level` | [S4] VERIFIED |
| `system` / `hook_started`, `hook_progress`, `hook_response` | Hook lifecycle | [S4] VERIFIED |
| `system` / `thinking_tokens` | `estimated_tokens`, `estimated_tokens_delta` during a thinking block | [S4] VERIFIED |
| `system` / `commands_changed` | Full new slash command list | [S4] VERIFIED |
| `system` / `model_refusal_fallback`, `model_refusal_no_fallback` | `original_model`, `fallback_model` | [S4] VERIFIED |
| `system` / `plugin_install`, `files_persisted`, `worker_shutting_down`, `control_request_progress` | Startup, checkpoints, teardown, long control requests | [S4] VERIFIED |
| `auth_status` | `isAuthenticating`, `output[]`, `error` | [S4] VERIFIED |
| `conversation_reset` | After `/clear`: `new_conversation_id`, `trigger` | [S4] VERIFIED |
| `prompt_suggestion`, `tool_use_summary` | Optional UI helpers | [S4] VERIFIED |
| `control_request`, `control_response`, `control_cancel_request` | See 2.1.3 | [S25] VERIFIED (source) |
| `transcript_mirror` | With `--session-mirror`: `filePath` and `entries` (the same objects that go to the local JSONL). The SDK uses this for its `SessionStore` feature | [S25][S7] VERIFIED (source) |

Compaction in the stream: `system/status` with `status: "compacting"`, then `system/compact_boundary`. The host can start it with the `/compact` prompt [S1][S4]. VERIFIED.

#### 2.1.5 Hooks in headless mode

- Hook handler types: `command`, `http`, `mcp_tool`, `prompt`, `agent`. An `http` hook POSTs the event JSON to a URL and reads the decision from the response body [S13]. VERIFIED.
- Events include `SessionStart`, `SessionEnd`, `UserPromptSubmit`, `PreToolUse`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`, `Notification`, `Stop`, `StopFailure`, `SubagentStart`, `SubagentStop`, `PreCompact`, `PostCompact`, `PreModelSwitch`, `PostModelSwitch`, `MessageDisplay`, `TaskCreated`, `TaskCompleted`, `WorktreeCreate`, `WorktreeRemove`, `CwdChanged`, `FileChanged` [S13]. VERIFIED.
- Common input: `session_id`, `transcript_path`, `cwd`, `permission_mode`, `hook_event_name`, `prompt_id` [S13]. VERIFIED.
- `StopFailure` gives `error` (`rate_limit`, `authentication_failed`, `billing_error`, `model_not_found`, and others). `Stop` gives `last_assistant_message` and `background_tasks` [S13]. VERIFIED.
- In stream mode the host does not need hooks for observation. The stream has more data. Hooks stay useful for policy (for example a `PreToolUse` guard) and for TUI sessions in terminal tabs.

#### 2.1.6 What is stable and what is not

| Surface | Status |
| :- | :- |
| CLI flags in the CLI reference, exit codes, SIGTERM and SIGINT behavior | Documented [S1][S2]. VERIFIED |
| Output message types and fields | Documented in detail in the TypeScript SDK reference, with a minimum version for each field [S4]. VERIFIED |
| `system/init.capabilities` for feature detection | Documented. The docs tell hosts to use it and not to compare version strings [S1][S4]. VERIFIED |
| Control protocol envelopes (`control_request`, `control_response`) | No protocol document. The TS reference mentions clients that "parse the wire protocol yourself" and "a client that drives the CLI's control protocol directly" [S4]. The Python SDK (MIT) is a readable reference implementation [S25]. VERIFIED. Treat as semi-documented |
| `--permission-prompt-tool stdio`, `--session-mirror`, `--thinking*` | Not in the CLI reference. Used by the SDKs. Treat as undocumented |
| Transcript JSONL entry format | "The entry format is internal to Claude Code and changes between versions" [S10]. VERIFIED. Do not parse it for the product |
| `~/.claude/jobs/<id>/state.json` | "Not a stable interface" [S11]. VERIFIED |
| `claude agents --json`, `claude auth status` JSON, status line JSON, hook JSON | Documented interfaces [S2][S11][S13][S14]. VERIFIED |

The stream changes often but mostly by addition. The reference shows a version requirement on almost every new field, for example v2.1.203, v2.1.219, v2.1.268, v2.1.286, v2.1.296 [S4]. VERIFIED.

### 2.2 Agent SDK or direct CLI (question 2)

- The Agent SDK is "a library that runs the Claude Code binary" [S3]. VERIFIED. The Python SDK starts the CLI with `--output-format stream-json --verbose ... --input-format stream-json` and sets `CLAUDE_CODE_ENTRYPOINT=sdk-py` and `CLAUDE_AGENT_SDK_VERSION` [S25]. VERIFIED (source).
- Versions today: TypeScript SDK 0.3.321 bundles Claude Code 2.1.321 [S4][S27]. Python SDK 0.2.180 bundles CLI 2.1.321, minimum CLI 2.0.0 [S25]. VERIFIED.
- Licenses: the Python SDK repository is MIT [S25]. The TypeScript SDK repository shows no license on GitHub, and the docs put the SDK under Anthropic's Commercial Terms [S3][S27]. VERIFIED.

What the SDK adds on top of the CLI:

1. Process start and stop, including the grace period on stdin close.
2. The `initialize` handshake and request and response matching.
3. Typed methods: `interrupt()`, `setModel()`, `setPermissionMode()`, `applyFlagSettings()`, `rewindFiles()`, `stopTask()`, `accountInfo()`, `getContextUsage()`.
4. The `canUseTool` callback (it sets `--permission-prompt-tool stdio`).
5. In-process MCP servers and hook callbacks in the host language.
6. Session helpers that read the transcript files: `listSessions()`, `getSessionMessages()`, `forkSession()`, `renameSession()`.
7. `SessionStore` mirroring to external storage for resume on another host [S7].
8. Pre-warmed processes: `startup()` and `prewarm()` (alpha) [S4].
9. A bundled binary of the matching version.

All items are VERIFIED in [S4], [S7] and [S25].

Does a Swift or Rust host need it? No. Items 1 to 4 are about 15 message shapes of newline-delimited JSON. Items 5 to 9 are optional for this product. The docs themselves say: "To drive the same agent loop from a language other than Python or TypeScript, run the CLI as a subprocess" [S3]. VERIFIED. If the daemon is written in TypeScript, use the SDK, as Conductor and Paseo do (Paseo: `providers/claude/query.ts` imports the SDK [S62]. VERIFIED).

What the documentation says about auth:

- "Unless previously approved, Anthropic does not allow third party developers to offer claude.ai login or rate limits for their products, including agents built on the Claude Agent SDK. Use the API key authentication methods" [S3]. VERIFIED.
- "Developers building products or services ... including those using the Agent SDK, should use API key authentication." Also: "Nor does it prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription, including where a platform hosts Claude Code" [S18]. VERIFIED.
- "The Claude Code binary must not be modified ... customers may not remove, disable, or restrict any authentication method built into it" [S18]. VERIFIED.

Technical choices that these terms force (the legal agent has the details):

1. Run the published binary unchanged. Verify it (section 2.9). Do not patch or wrap its auth.
2. Sign-in must complete in Anthropic's own flow. The product opens a terminal tab with `claude auth login`. It does not build its own login screen.
3. Do not set `CLAUDE_CODE_OAUTH_TOKEN` from product code and do not read `.credentials.json` or the Keychain.
4. Driving the user's own binary directly is the closest fit to the "platform hosts Claude Code" sentence. Building the product on the SDK package with subscription login is the case the note in [S3] restricts.

### 2.3 Other Claude Code surfaces (question 3)

**Remote Control.** `claude remote-control` (server mode) or `claude --remote-control`. The local process makes outbound HTTPS only, registers with the Anthropic API and polls for work. The clients are claude.ai/code and the Claude mobile apps. Subscription only, no API keys. While connected, the transcript is stored on Anthropic servers [S12]. VERIFIED. There is no documented way for a third-party client to speak this protocol. It cannot be our client transport. The owner can still use it next to our IDE.

**Background sessions and the supervisor.** `claude --bg "<prompt>"` starts a background session. `claude agents --json [--all] [--cwd <path>]` lists sessions with `cwd`, `kind`, `startedAt`, `id`, `state` (`working`, `blocked`, `done`, `failed`, `stopped`), `pid`, `status` (`busy`, `waiting`, `idle`), `waitingFor`, `sessionId`, `name`. `claude attach <id>`, `claude logs <id>`, `claude stop <id>`, `claude respawn <id>`, `claude rm <id>`, `claude daemon status|run|stop|logs` manage them. The supervisor stops idle processes after about one hour and restarts them from the transcript on the next message. It restarts itself after an auto-update. Each `CLAUDE_CONFIG_DIR` has its own supervisor instance. The feature is a research preview [S2][S11]. VERIFIED. `--bg` cannot be combined with `-p` [S1][S2]. VERIFIED. A background session is a TUI session: `attach` opens the terminal UI. It gives no structured event stream. It is prior art for our daemon (idle reaping, restart from transcript, version move while idle), not a building block.

**IDE integration protocol.** The VS Code extension runs a local MCP server named `ide`. Transport: `ws://127.0.0.1:<random port 10000 to 65535>`. A lock file `~/.claude/ide/<port>.lock` (or `$CLAUDE_CONFIG_DIR/ide/`) holds a fresh auth token. The CLI sends it in the header `X-Claude-Code-Ide-Authorization`. The server has about a dozen tools. Two are visible to the model: `mcp__ide__getDiagnostics` and `mcp__ide__executeCode`. The others are internal RPC for diffs, selection and saving [S17]. VERIFIED. The internal tool names (`openDiff`, `openFile`, `getCurrentSelection`, `getLatestSelection`, `getOpenEditors`, `getWorkspaceFolders`, `checkDocumentDirty`, `saveDocument`, `close_tab`, `closeAllDiffTabs`), the lock file fields (`pid`, `workspaceFolders`, `ideName`, `transport`, `authToken`), the notifications (`selection_changed`, `at_mentioned`) and the variables `CLAUDE_CODE_SSE_PORT` and `ENABLE_IDE_INTEGRATION` come from a third-party description, last checked by its authors against Claude Code 2.1.312 [S28]. VERIFIED that the description says this. UNVERIFIED against Anthropic sources. We need this protocol only for TUI sessions in terminal tabs (native diff view and selection context for a `claude` that runs in our terminal). In stream mode we render diffs from tool inputs and put the selection in the user message.

**Status line JSON.** A status line command receives JSON on stdin with `model`, `context_window.used_percentage`, cost fields, `transcript_path`, and `rate_limits.five_hour.used_percentage`, `rate_limits.five_hour.resets_at`, `rate_limits.seven_day.*`. `rate_limits` appears only for Pro, Max and Ultra subscribers, after the first API response [S14]. VERIFIED. The status line exists in the TUI only. It is a good usage feed for terminal-tab sessions.

**How a host learns usage and limit state without tokens.**

1. `rate_limit_event` frames in the stream [S4]. VERIFIED.
2. The `/usage` prompt in stream mode. The answer is an `assistant` message with `usage_report.rate_limits.limits[]`: `kind` (`session`, `weekly_all`, `weekly_scoped`), `percent`, `resets_at`, `severity`, `is_active`, and `extra_usage`. It needs a normal claude.ai login. A `claude setup-token` token does not qualify. The type is marked experimental [S4]. VERIFIED.
3. `claude auth status` prints JSON and exits 0 or 1. Keys seen here: `loggedIn`, `authMethod`, `apiProvider`, `email`, `orgId`, `orgName`, `subscriptionType`, `configDirectory`, `projectsDirectory`. VERIFIED (local). `authMethod` values: `none`, `claude.ai`, `oauth_token`, `api_key`, `api_key_helper`, `third_party` [S2]. VERIFIED.
4. `accountInfo()` and the `initialize` response (`email`, `organization`, `subscriptionType`) [S4]. VERIFIED.
5. For TUI sessions: status line `rate_limits`, the `StopFailure` hook, and the `Notification` hook types `quota_auto_resume_fired`, `quota_auto_resume_stale`, `quota_auto_resume_disabled` [S13][S14]. VERIFIED.

### 2.4 Codex CLI (question 4)

**`codex exec --json`.** One process for each turn. JSONL events: `thread.started` (`thread_id`), `turn.started`, `turn.completed` (`usage`: `input_tokens`, `cached_input_tokens`, `output_tokens`, `reasoning_output_tokens`), `turn.failed`, `item.*` (for example `item.started`, `item.completed`), `error`. Item types: agent messages, reasoning, command executions, file changes, MCP tool calls, web searches, plan updates. Continue with `codex exec resume <SESSION_ID>` or `--last` [S32]. VERIFIED. The TypeScript SDK `@openai/codex-sdk` wraps exactly this: it starts `codex exec --experimental-json` and adds `resume <threadId>` [S39]. VERIFIED (source). There is no channel to answer an approval, steer or change the model during a turn. Good for CI, not for a chat UI.

**`codex mcp-server`.** "The `codex mcp-server` command and the standalone `codex-mcp-server` binary have been removed. Integrations that launch either command must migrate before upgrading Codex" [S33]. VERIFIED. The crate `codex-rs/mcp-server` exists at tag `rust-v0.153.4` and is absent at `rust-v0.160.0` and later [S39]. VERIFIED. The installed 0.153.4 still lists the command. Do not build on it.

**`codex app-server`.** This is the embedding path. "Codex app-server is the interface Codex uses to power rich clients (for example, the Codex VS Code extension)" [S30]. VERIFIED.

- Protocol: JSON-RPC 2.0 in both directions, with the `"jsonrpc":"2.0"` field omitted on the wire [S30]. VERIFIED.
- Transports: `stdio://` (default, JSONL), `unix://` or `unix://PATH` (WebSocket over a Unix socket), `ws://IP:PORT` ("experimental and unsupported"), `off` [S30]. VERIFIED. Local help for 0.153.4 shows the same `--listen` values. VERIFIED (local).
- Handshake: `initialize` with `clientInfo {name, title, version}` and optional `capabilities {experimentalApi, optOutNotificationMethods}`, then the `initialized` notification [S30]. VERIFIED.
- Schema for the exact version: `codex app-server generate-json-schema --out DIR` and `codex app-server generate-ts --out DIR` [S30]. VERIFIED. Both commands exist in 0.153.4. VERIFIED (local).
- Primitives: Thread (conversation), Turn (one user request and the work that follows), Item (unit of input or output) [S30]. VERIFIED.
- Thread methods: `thread/start`, `thread/resume`, `thread/fork`, `thread/read`, `thread/list`, `thread/turns/list`, `thread/items/list`, `thread/loaded/list`, `thread/archive`, `thread/delete`, `thread/compact/start`, `thread/revert`, `thread/inject_items`, `thread/shellCommand`, `thread/unsubscribe` [S30]. VERIFIED.
- Turn methods: `turn/start` (input items `text`, `image` with URL, `localImage` with path, `skill`. Overrides for each turn: `model`, `effort`, `cwd`, `sandboxPolicy`, `approvalPolicy`, `summary`, `outputSchema`), `turn/steer` (needs `expectedTurnId`), `turn/interrupt` [S30]. VERIFIED.
- Notifications: `thread/started`, `thread/status/changed`, `thread/closed`, `turn/started`, `turn/completed` (`status`: `completed`, `interrupted`, `failed`, with `error {message, codexErrorInfo}`), `turn/diff/updated` (aggregated unified diff of the turn), `turn/plan/updated`, `thread/tokenUsage/updated`, `model/rerouted`, `item/started`, `item/completed`, `item/agentMessage/delta`, `item/plan/delta`, `item/reasoning/summaryTextDelta`, `item/reasoning/textDelta`, `item/commandExecution/outputDelta`, `serverRequest/resolved`, `error` (with `willRetry`), `warning` [S30]. VERIFIED.
- Item types: `userMessage`, `agentMessage` (`phase`: `commentary`, `partial_answer`, `final_answer`), `plan`, `reasoning`, `commandExecution`, `fileChange` (`changes[{path, kind, diff}]`), `mcpToolCall`, `dynamicToolCall`, `collabToolCall` (subagents), `webSearch`, `imageView`, `enteredReviewMode`, `exitedReviewMode`, `contextCompaction`, `functionCallOutput` [S30]. VERIFIED.
- Approvals are server-to-client requests: `item/commandExecution/requestApproval`, `item/fileChange/requestApproval`, `item/permissions/requestApproval`, `item/tool/requestUserInput`, `mcpServer/elicitation/request`. Command decisions: `accept`, `acceptForSession`, `decline`, `cancel`, or `acceptWithExecpolicyAmendment` [S30]. VERIFIED. The app-server README at `rust-v0.167.0` refers to a "normal approval replay flow when a capable client reconnects" [S39]. VERIFIED. The exact replay behavior on 0.153.4 is UNVERIFIED.
- Errors: `codexErrorInfo` values include `contextWindowExceeded`, `usageLimitExceeded`, `badRequest`, `unauthorized`, `sandboxError` [S30]. VERIFIED.
- Account and limits: `account/read`, `account/login/start` (`apiKey`, `chatgpt`, `chatgptDeviceCode`), `account/logout`, `account/rateLimits/read` and the `account/rateLimits/updated` notification (`primary` and `secondary` windows with `usedPercent`, `windowDurationMins`, `resetsAt`, and `rateLimitReachedType`), `account/usage/read` [S30]. VERIFIED.
- The core methods above exist in the protocol source at tag `rust-v0.153.4` (`thread/start`, `thread/resume`, `thread/fork`, `turn/start`, `turn/steer`, `turn/interrupt`, `item/*`, `account/rateLimits/read`) [S39]. VERIFIED.
- One app-server process can hold many threads (`thread/loaded/list`). Codex also has a managed daemon: `codex app-server daemon start|restart|stop|version|bootstrap`, `codex app-server proxy` (stdio to the daemon socket), `codex agents`, `codex --remote unix://`. VERIFIED (local help). `bootstrap` is described as "Install durable local app-server management for SSH-driven use". VERIFIED (local help).
- Status: the CLI marks the command `[experimental]`. VERIFIED (local help). The docs say "The app-server command is experimental and isn't supported for production workloads" [S33]. VERIFIED. The Python SDK `openai-codex` is a stable release and drives the app-server over JSON-RPC [S31]. VERIFIED.

**Sandbox and approvals.** Sandbox modes: `read-only`, `workspace-write`, `danger-full-access`. Approval policy in 0.153.4: `on-request` and `never`. VERIFIED (local help). The `untrusted` policy is retired [S37]. VERIFIED. In `workspace-write`, `<writable_root>/.git` is read-only, and when `.git` is a pointer file (`gitdir: ...`) the resolved Git directory is read-only too [S37]. VERIFIED. Our workspaces are linked worktrees, so `git commit` from Codex needs an approval or a wider permission profile. Test this early.

**Session files.** `$CODEX_HOME/sessions/YYYY/MM/DD/rollout-<timestamp>-<uuid>.jsonl`, plus `archived_sessions/` and SQLite state files. VERIFIED (local). Record types seen in rollout files: `session_meta`, `turn_context`, `response_item`, `event_msg`, `compacted`, `token_usage_record`, `world_state`. VERIFIED (local, type names only). `CODEX_HOME` moves config, auth, logs and sessions. `CODEX_SQLITE_HOME` moves the SQLite state [S38]. VERIFIED. `codex migrate-rollouts` moves old sessions to "paginated thread history". VERIFIED (local help). Do not parse rollout files. Use `thread/turns/list` and `thread/items/list`.

**Auth.** Codex stores the login in `~/.codex/auth.json` or the OS credential store (`cli_auth_credentials_store = file|keyring|auto|ephemeral`). `codex login --device-auth` is the headless path. Copying `auth.json` to a headless machine is a documented fallback [S36]. VERIFIED. `codex login status` prints the method. VERIFIED (local).

**"Sign in with ChatGPT" for third-party apps.** It is a partner program with OAuth. Listed apps with ChatGPT plan usage: Amp Code, Conductor, Dactyl, Devin, Hermes Agent, Hyperagent, Kilo Code, Lovable (coming soon), Notion, Vercel, Vorflux, Warp. Open-source integrations: OpenClaw, OpenCode, Pi, T3. Users set a weekly limit for each app in ChatGPT settings [S34]. VERIFIED. Secondary sources date the announcement to 29 Sep 2026 with a rollout in October. UNVERIFIED (search summary only).

For developers [S35], VERIFIED:

- Open-source and locally hosted apps use dynamic client registration, PKCE, a loopback callback and a stable `ext_agent_host_id` for each host. Paid or remotely hosted apps must use an interest form.
- With the app-server, the app passes the OAuth access token in the child environment (`ACCESS_TOKEN`) and starts `codex app-server` with a custom provider (`model_providers.<id>.env_key="ACCESS_TOKEN"`, `wire_api="responses"`, `requires_openai_auth=false`). The app refreshes the token, restarts the app-server and calls `thread/resume`.
- For a VM host: complete OAuth on the laptop, then transfer the credential file over SSH. The VM has its own host ID.

The app-server docs add: "If you've built a local or open-source application using Codex app-server authentication, you can continue using it, though we recommend migrating to Sign in with ChatGPT ... App-server authentication has never been permitted for commercial or hosted services" [S30]. VERIFIED.

Technical choice for v1: the user runs `codex login` himself on the host, and the daemon drives `codex app-server` with that login. The daemon holds no OpenAI token. If the product later serves other people or runs as a hosted service, the Sign in with ChatGPT flow becomes necessary, and then the product does hold tokens. That is a different compliance model from the Claude side. Decide it with the legal agent.

**Recommended embedding path.** One `codex app-server` over stdio for each chat in v1 (crash isolation, simple lifecycle). Generate the JSON Schema for the pinned version and derive the Swift or Rust types from it. Keep `experimentalApi` off unless a feature needs it. The docs do not mark `turn/steer`, `turn/interrupt` or `thread/resume` as experimental [S30]. VERIFIED. Evaluate one shared app-server over `unix://` later: it survives a daemon restart and the Codex TUI can attach to the same threads with `codex --remote unix://`.

### 2.5 Agent Client Protocol (question 5)

- Current versions: protocol v1 is stable. Release `v1.16.0` and `schema-v1.30.0` on 9 Nov 2026. v2 is a draft: `schema-v2.0.0-alpha.14` on 9 Nov 2026, first draft published 20 Jul 2026 [S51][S52]. VERIFIED. License Apache-2.0 [S52]. VERIFIED.
- `protocolVersion` is an integer that changes only for breaking changes. Other changes use capabilities [S50]. VERIFIED.
- Transport: JSON-RPC 2.0, agent as a subprocess over stdio. HTTP and WebSocket transport is an RFD [S50]. VERIFIED.

What v1 covers [S50], VERIFIED:

- Agent methods: `initialize`, `authenticate`, `logout`, `session/new`, `session/load`, `session/resume`, `session/list`, `session/delete`, `session/close`, `session/prompt`, `session/cancel`, `session/set_mode`, `session/set_config_option`.
- Client methods: `session/request_permission`, `fs/read_text_file`, `fs/write_text_file`, `terminal/create`, `terminal/output`, `terminal/wait_for_exit`, `terminal/kill`, `terminal/release`, `elicitation/create`.
- `session/update` variants: `user_message_chunk`, `agent_message_chunk`, `agent_thought_chunk`, `tool_call`, `tool_call_update`, `plan`, `available_commands_update`, `current_mode_update`, `config_option_update`, `session_info_update`, `usage_update` (context size and cost), `notice`, `compaction_update`, `compaction_summary_chunk`.
- Tool kinds: `read`, `edit`, `delete`, `move`, `search`, `execute`, `think`, `fetch`, `switch_mode`, `other`. Stop reasons: `end_turn`, `max_tokens`, `max_turn_requests`, `refusal`, `cancelled`.
- Content blocks: text, image, audio, resource link, embedded resource. Diffs as `oldText` and `newText`. Client-provided system prompt (stabilized 6 Nov 2026) [S56].

What v1 misses for this product:

- No rate limit or plan usage windows. `usage_update` is context size and cost only [S50]. VERIFIED.
- No account concept and no account change.
- Turn-bound prompt model: `session/prompt` returns at the end of the turn. Queueing, steering and background updates are a v2 theme [S51]. VERIFIED. The Codex adapter needs a private `_session/steering` extension today [S54]. VERIFIED.
- Subagents, background work, session status, archive, set title and token usage at end of turn are RFDs or drafts [S50][S56]. VERIFIED.
- No interrupt receipt, no message priority, no rewind or checkpoint, no hook events. None of these is in the v1 schema method list [S50]. VERIFIED.
- Both official adapters carry many JetBrains "AIR" extensions under `_meta` (permission presentation, session failure, goals, async tasks, diff patches) [S53][S54]. VERIFIED. A client that wants full fidelity must implement these private extensions.

Who speaks it:

- Native ACP agents include Gemini CLI, OpenCode (`opencode acp`), Cursor, GitHub Copilot (public preview), Goose, Kiro CLI, Junie, Cline, Augment, Qwen Code, Mistral Vibe and about 40 more [S55]. VERIFIED.
- Claude: adapter `@agentclientprotocol/claude-agent-acp` v0.102.0 (9 Nov 2026), Apache-2.0. It depends on `@anthropic-ai/claude-agent-sdk` 0.3.321. So the chain is ACP adapter, then SDK, then CLI. Standalone executables bundle a Claude CLI. `CLAUDE_CODE_EXECUTABLE` selects your own [S53]. VERIFIED.
- Codex: adapter `@agentclientprotocol/codex-acp` v2.6.0 (8 Nov 2026). "It starts the Codex App Server, translates ACP requests into Codex operations" [S54]. VERIFIED. License not classified by GitHub. UNVERIFIED.
- Clients: 163 top-level entries in the client list, including Zed, JetBrains, Neovim, Emacs [S55]. VERIFIED. Community Swift libraries exist: `swift-acp`, `aptove/swift-sdk`, `rebornix/acp-swift-sdk` [S55]. VERIFIED that they are listed. UNVERIFIED quality.
- Conductor has an environment variable `CONDUCTOR_ACP_PROVIDERS_DIR`. VERIFIED (local). It appears to use ACP for other providers. UNVERIFIED.

Answer to "ACP, own interface, or both": both, with a clear order.

1. Own `AgentAdapter` interface and event model as the core.
2. Native adapters for Claude and Codex. They give rate limit events, account data, steering, interrupt receipts, subagent task events and model change, which ACP v1 does not carry.
3. One ACP v1 client adapter for every other agent. It is the cheapest way to add OpenCode, Gemini CLI, Cursor and Copilot.
4. Shape our internal items like ACP v2 (stable IDs, started, delta, patch, completed). Then the ACP mapping is thin, and the daemon can later expose itself as an ACP agent to Zed or JetBrains.

### 2.6 PTY-wrapped TUI or structured stream (question 6)

| Topic | PTY-wrapped TUI | Structured stream (stream-json, app-server) |
| :- | :- | :- |
| Chat rendering | Terminal cells only. A native chat needs screen scraping or side channels (`MessageDisplay` hook gives line batches, no thinking, IDs that do not match the transcript [S13]). Not "every pixel under control". | Full data: text deltas, thinking, tool inputs and results, diffs, usage. Native rendering. |
| Permission prompts | TUI dialogs. A `PermissionRequest` HTTP hook can answer them from the daemon [S13]. Dialog options are not fully described by `permission_suggestions`. | First-class requests with IDs (`can_use_tool`, `item/*/requestApproval`). Replayed after reconnect. No timeout on the Claude side. |
| Attachments (images) | Paste into the terminal or give a file path. Fragile from a remote client. | Base64 image blocks (Claude) or `localImage` and `image` items (Codex). |
| Slash commands | All commands, with pickers. | Text-form commands work (`/model x`, `/compact`, `/usage`, skills). Terminal-only commands (`/login`, `/plugin`, `/resume` picker) do not [S1][S12]. |
| Plan mode | Native UI. | `--permission-mode plan` and `set_permission_mode`. Plan approval and questions arrive as `can_use_tool` [S8][S9]. Codex: `turn/plan/updated`, `plan` item. |
| Sub-agents | Rendered by the TUI. | `task_*` events, `agent_id`, `parent_tool_use_id`, `--forward-subagent-text`. Token deltas for the main session only [S4]. Codex: `collabToolCall`. |
| Background tasks | Rendered by the TUI. `Ctrl+B`. | `background_tasks_changed` gives the full live set. `stop_task`, `backgroundTasks()` [S4]. |
| Usage limit | The TUI waits and continues at the reset by itself (v2.1.234) [S22]. Status line has `rate_limits` [S14]. | The wait is not offered in `-p` runs [S22]. The daemon must act. This is what we want for account change. |
| Feature lag | None. New TUI features work on the day of release. | New features need new event handling. Mitigation: tolerant decoder, raw frame display for unknown types, terminal fallback. |
| Reconnect and catch-up | The daemon must keep a terminal emulator state or a byte log for each session. | The daemon replays normalized events by sequence number. Exact. |
| Many sessions | One PTY and one renderer for each session. | One pipe pair for each session. Cheap to observe 30 sessions and show a status list. |
| Compliance | Unmodified binary, user login. | Same binary and login. |

Conclusion: the structured stream is the product path. The PTY is the fallback and the place for login. A hybrid (PTY plus HTTP hooks plus status line) can show state for terminal-tab sessions in the sidebar. It is not a base for the chat view.

### 2.7 Session continuity (question 7)

**Where Claude sessions are stored.** `~/.claude/projects/<project>/<session-id>.jsonl`. `<project>` is the working directory path with each non-alphanumeric character replaced by `-` (truncated to 200 characters plus a hash for long paths). `CLAUDE_CONFIG_DIR` moves the root. `CLAUDE_CODE_PROJECT_DIR_NAME` (with `CLAUDE_CONFIG_DIR`) fixes the directory name for hosts that embed Claude Code. Subagent transcripts are under `<session-id>/subagents/` [S6][S7][S10]. VERIFIED. On this machine the account directories are separate, and `projects/`, `settings.json`, `plugins/`, `skills/` and others are symlinks to one shared copy. VERIFIED (local).

**Retention.** Transcripts are removed after 30 days by default. `cleanupPeriodDays` in `settings.json` changes this [S10]. VERIFIED. Set it high on the host, or old chats will stop being resumable. The daemon's own event journal is the durable history in any case.

**Resume after a daemon restart.**

1. The daemon selects the session ID itself with `--session-id <uuid>` at the first start and stores it with the chat.
2. After a restart: start `claude ... --resume=<uuid>` in the same working directory with the same `--mcp-config`, `--add-dir` and `--settings`.
3. The resume restores history (from the last compaction), the model, the agent, and scheduled tasks. A tool that was running is not run again. Background shells and monitors are not restored [S10]. VERIFIED.
4. `CLAUDE_CODE_RESUME_INTERRUPTED_TURN=1` makes the CLI continue an interrupted turn without a new prompt. Frames then carry `resume_reason` [S1][S4][S16]. VERIFIED.
5. Totals in `result.total_cost_usd` and `modelUsage` include earlier runs of the session [S1][S4]. VERIFIED.

A stronger option: a small holder process for each session owns the pipes and a Unix socket. The daemon can then restart without stopping agents. After reconnect it sends `initialize` again and receives `pending_permission_requests` and the live task set (2.1.3). The protocol supports this. The behavior over a holder is UNVERIFIED. Prototype it.

**Same chat on another account.**

- Officially supported pieces: one `CLAUDE_CONFIG_DIR` for each account, each with its own login and Keychain entry [S15]. VERIFIED. `--resume` accepts a session ID or the absolute path of a `.jsonl` transcript [S1][S10]. VERIFIED. The interactive docs name "you switch accounts with `/login`" as a normal event in a conversation [S22]. VERIFIED.
- Method A (the owner's current one): share `projects/` between config directories with symlinks, then `CLAUDE_CONFIG_DIR=<other> claude --resume=<id>`. It worked in one small test (owner's report). UNVERIFIED by me.
- Method B: no symlinks. Start the other account with `--resume /abs/path/<id>.jsonl`. Where the continued transcript is written is UNVERIFIED.
- Transcripts contain a `session-owner` record with `accountUuid` and `organizationUuid`. VERIFIED (local, field names only). What the CLI does when the resuming account differs is UNVERIFIED. A search of the changelog for `session-owner`, `another account`, `different account` and `switch accounts` found no entry about resume [S26]. VERIFIED (search only).

**What breaks on an account change.**

1. **Prompt cache.** "Caches are isolated between organizations. Different organizations never share caches" [S24]. VERIFIED. Each subscription is a different organization: the two account directories on this machine report different `orgId` values in `claude auth status`. VERIFIED (local, compared without printing). The first request on the new account reads the whole conversation with no cache hit. On a long chat this is slow and uses a large part of the new account's 5-hour window at once.
2. **Thinking blocks.** "Thinking blocks that Claude Sonnet 5.5, Claude Haiku 5.5, Claude Fable 5.2, or Claude Mythos 5.2 produces work only in the account that produced them or in an account linked to it. When another account sends one of these blocks, the API drops the block before the model sees it, and the request succeeds" [S23]. VERIFIED. The model continues without its earlier reasoning. Blocks from other models (for example Opus 5.5) are not affected by this rule [S23]. VERIFIED. The drop is silent unless a beta header is sent [S23]. VERIFIED. Whether Claude Code reports it is UNVERIFIED.
3. **Corrupt or refused thinking.** Claude Code has one recovery path: on `Invalid data in redacted_thinking block` it leaves earlier thinking out and retries once (v2.1.282) [S21]. VERIFIED.
4. **Model availability for each plan.** A model can be missing on the other account (`model_not_found`: "the selected model doesn't exist or isn't available to your account") [S4]. VERIFIED. The 1M context window can need usage credits [S21]. VERIFIED. A resumed session keeps its model [S10], so pass `--model` explicitly at each resume and keep a fallback list for each account.
5. **Limits are by family too.** Session and weekly limits cover all models. Opus and Sonnet limits cover one family, and a model change can be sufficient with no account change [S21]. VERIFIED.
6. **Process state.** Pending permission prompts, background shells and monitors end with the old process [S10]. VERIFIED.
7. **Per-account settings.** Auto mode eligibility, organization policy, claude.ai connectors and Remote Control belong to the account [S10][S12]. VERIFIED.
8. **Cost attribution.** Restored totals mix accounts. The daemon must attribute usage to accounts from its own journal.

**How to detect a usage limit in the stream.**

| Signal | Meaning |
| :- | :- |
| `rate_limit_event` with `status: "allowed_warning"` and `utilization` | Early warning. Plan the account change for the next turn boundary [S4]. VERIFIED |
| `rate_limit_event` with `status: "rejected"` and `resetsAt` | Limit reached [S4]. VERIFIED |
| `assistant` frame with `error: "rate_limit"` | The turn ended on a 429 against the quota. `overloaded` is a 529 and is not a quota event [S4]. VERIFIED |
| `result` with `is_error: true`, `api_error_status: 429` | Final status of the turn [S4]. VERIFIED |
| `system/api_retry` with `error: "rate_limit"` | The CLI retries. Short server throttles ("not your usage limit") are retried automatically since v2.1.199 [S1][S21]. VERIFIED |
| `/usage` prompt and `usage_report` | Poll between turns: `kind`, `percent`, `resets_at` for each window [S4]. VERIFIED |

The transcript record for a real limit on this machine has `error: "rate_limit"`, `apiError: "usage_limit_reached"`, `apiErrorStatus: 429` and `quotaLimits` with `status: "rejected"`, `rateLimitType` (`five_hour` or `seven_day`), `resetsAt`, `overageStatus`, `overageDisabledReason`. VERIFIED (local, 19 records, field names and enum values only). The live stream frames for the same event are UNVERIFIED until a real limit is recorded.

**Codex continuity.** `thread/resume {threadId}` reopens a stored thread. If the model provider differs from the saved one, the call fails with `modelProviderMismatch`, and `thread/fork` starts a new thread from the history [S30]. VERIFIED. A resume with another model adds a one-time model switch instruction [S30]. VERIFIED. Limit detection: `error` with `codexErrorInfo: "usageLimitExceeded"`, `turn/completed` with `status: "failed"`, and `account/rateLimits/updated` [S30]. VERIFIED. A second ChatGPT account would be a second `CODEX_HOME` [S38]. Resume of a thread under another ChatGPT account is UNVERIFIED.

### 2.8 Normalized internal model (question 8)

#### Interface

```swift
protocol AgentAdapter: Sendable {
    var kind: AgentKind { get }                    // .claude, .codex, .acp(name)
    func probe(_ binary: BinaryRef, _ account: AccountRef) async throws -> AgentProbe
    func start(_ spec: SessionSpec) async throws -> AgentSession
    func resume(_ native: NativeSessionRef, _ spec: SessionSpec) async throws -> AgentSession
    func fork(_ native: NativeSessionRef, at: ItemID?, _ spec: SessionSpec) async throws -> AgentSession
}

protocol AgentSession: Sendable {
    var native: NativeSessionRef { get }           // Claude session UUID, Codex thread id, ACP sessionId
    var capabilities: Set<Capability> { get }
    var events: AsyncStream<AgentEvent> { get }
    func send(_ input: UserInput) async throws     // blocks: text, image, fileRef. priority: now, next, later
    func interrupt(cancelQueued: Bool) async throws
    func approve(_ request: RequestID, _ decision: ApprovalDecision) async throws
    func setModel(_ model: ModelID, effort: Effort?) async throws
    func setMode(_ mode: PermissionMode) async throws
    func compact() async throws
    func readUsage() async throws -> UsageSnapshot
    func stopTask(_ task: TaskID) async throws
    func stop(_ how: StopMode) async               // .graceful closes input and waits, .kill
}
```

- `SessionSpec`: `chatID`, `cwd`, `account` (alias plus config directory), `binary` (path and version), `model`, `effort`, `mode`, `extraDirs`, `systemPromptAppend`, `mcpServers`, `env`.
- `AgentProbe`: binary version, login state, plan, model list. Claude: `--version`, `claude auth status`, `initialize` response. Codex: `--version`, `account/read`, `model/list`.
- `Capability` examples: `steer`, `interruptReceipt`, `liveModelChange`, `imageInput`, `planMode`, `fork`, `rewind`, `subagentText`, `backgroundTasks`, `usageWindows`, `compaction`, `sandbox`.
- `ApprovalDecision`: `allowOnce`, `allowForSession`, `allowAlways(rule)`, `deny(message, interrupt)`, `cancel`, `answer(values)`, each with optional `updatedInput`.

#### Envelope

Each event: `seq` (assigned by the daemon, gapless for each chat), `chatId`, `ts`, `agent`, `turnId?`, `itemId?`, `parentItemId?`, `rawRef` (pointer to the stored native frame).

#### Events

| Event | Fields | Claude source | Codex source | ACP v1 source |
| :- | :- | :- | :- | :- |
| `session.started` | `nativeSessionId`, `agentVersion`, `model`, `mode`, `cwd`, `tools[]`, `commands[]`, `mcpServers[]`, `capabilities[]`, `account {alias, plan}` | `system/init`, `initialize` response | `initialize` result, `thread/started` | `initialize`, `session/new` |
| `session.state` | `state`: `starting`, `idle`, `running`, `requires_action`, `compacting`, `limit_wait`, `exited` | `system/session_state_changed`, `system/status` | `thread/status/changed` | derived |
| `session.config` | `model?`, `effort?`, `mode?`, `commands?[]` | `system/status.permissionMode`, `system/commands_changed`, control responses | `thread/settings/updated`, `model/rerouted` | `current_mode_update`, `config_option_update`, `available_commands_update` |
| `turn.started` | `turnId`, `userItemIds[]`, `origin`: `human`, `background_task`, `scheduled`, `auto_continue`, `peer` | first frame with `user_message_uuid`, `origin` | `turn/started` | `session/prompt` sent |
| `item.started` | `item` (see kinds below) | `content_block_start`, complete `assistant` blocks, `task_started` | `item/started` | `tool_call`, first chunk |
| `item.delta` | `itemId`, `channel`: `text`, `reasoning`, `args`, `output`. `text` | `stream_event` deltas, `tool_progress` | `item/agentMessage/delta`, `item/reasoning/*Delta`, `item/commandExecution/outputDelta` | `*_chunk` |
| `item.updated` | `itemId`, `patch` (status, title, locations) | `task_updated`, `task_progress` | item changes | `tool_call_update` |
| `item.completed` | final `item` | `assistant` frame, `user` frame with `tool_result` and `tool_use_result` | `item/completed` | `tool_call_update` with final status |
| `approval.requested` | `requestId`, `kind`: `tool`, `command`, `file_change`, `network`, `permissions`, `question`, `plan`, `elicitation`. `itemId?`, `toolName`, `input`, `title`, `description`, `reason`, `options[] {id, kind, label}`, `questions?[]`, `defaultToNo?` | `control_request` `can_use_tool` | `item/commandExecution/requestApproval`, `item/fileChange/requestApproval`, `item/permissions/requestApproval`, `item/tool/requestUserInput`, `mcpServer/elicitation/request` | `session/request_permission`, `elicitation/create` |
| `approval.resolved` | `requestId`, `outcome`, `by`: `user`, `hook`, `agent`, `turn_end` | our `control_response`, `control_cancel_request` | `serverRequest/resolved` | response sent |
| `tasks.snapshot` | `tasks[] {taskId, runId?, parentTaskId?, type, description, backgrounded, status}` | `background_tasks_changed` | `collabToolCall` items, background terminals | none |
| `usage.updated` | `context {used, window}`, `turn {input, cachedInput, output, reasoning}`, `costEstimateUsd?`, `byModel?` | `assistant.message.usage`, `result.usage`, `result.modelUsage` | `thread/tokenUsage/updated`, `turn.completed.usage` | `usage_update` |
| `ratelimit.updated` | `account`, `windows[] {id, usedPercent?, resetsAt, status}`, `creditsRequired?` | `rate_limit_event`, `usage_report` | `account/rateLimits/updated` | none |
| `retry` | `attempt`, `maxRetries`, `delayMs`, `category`, `httpStatus?` | `system/api_retry` | `error` with `willRetry: true` | none |
| `notice` | `level`, `text`, `tag?` | `system/informational`, `permission_denied`, `model_refusal_*` | `warning`, `configWarning` | `notice` |
| `turn.completed` | `turnId`, `status`: `completed`, `interrupted`, `failed`, `max_turns`, `refused`. `error? {category, httpStatus?, message, resetsAt?}`, `durationMs`, `usage`, `costEstimateUsd`, `denials[]`, `queuedCount?` | `result` | `turn/completed` | `session/prompt` response `stopReason` |
| `account.switched` | `from`, `to`, `reason`, `cacheCold: true`, `thinkingAtRisk: Bool` | daemon | daemon | daemon |
| `session.exited` | `exitCode?`, `signal?`, `reason`: `stopped`, `crashed`, `idle_reaped`, `binary_update`, `account_switch`. `resumable` | process exit | process exit, `thread/closed` | process exit |
| `raw` | `nativeType`, `rawRef` | any unknown `type` or `subtype` | any unknown method | any unknown update |

Error categories for `turn.completed.error.category`: `usage_limit`, `rate_limit`, `overloaded`, `auth`, `billing`, `model_unavailable`, `context_overflow`, `invalid_request`, `sandbox`, `server`, `unknown`.

Item kinds and fields:

| Kind | Fields |
| :- | :- |
| `user_message` | `blocks[]` (text, image ref, file ref), `origin`, `synthetic` |
| `assistant_text` | `text`, `phase?` (`commentary`, `final`), `model` |
| `reasoning` | `summary`, `redacted: Bool`, `estimatedTokens?` |
| `tool_call` | `toolCallId`, `name`, `toolKind` (`read`, `edit`, `delete`, `move`, `search`, `execute`, `fetch`, `think`, `agent`, `mcp`, `question`, `plan_exit`, `other`), `title`, `input`, `status` (`pending`, `awaiting_approval`, `running`, `completed`, `failed`, `declined`, `cancelled`, `backgrounded`), `output?`, `structured?`, `exitCode?`, `durationMs?`, `locations[]`, `server?` |
| `file_change` | `changes[] {path, op (add, modify, delete, move, copy), oldPath?, unifiedDiff?, binary?}` |
| `plan` | `entries[] {text, status (pending, in_progress, completed)}`, `explanation?` |
| `subagent` | `taskId`, `agentType`, `description`, `status`, `summary?`, `usage?` |
| `compaction` | `trigger` (`manual`, `auto`), `preTokens?` |

Rules for the model:

1. The daemon assigns `seq`. Adapters never do.
2. The daemon stores every native frame in an append-only raw journal. Normalized events are derived and can be derived again after a decoder fix.
3. An unknown native type becomes a `raw` event. The decoder never fails on unknown types or unknown fields.
4. IDs come from the agent when they are stable (`uuid`, `tool_use_id`, Codex `item.id`, `turn.id`), with an adapter prefix.
5. Pending approvals live in daemon state. A client that reconnects gets them from the daemon, not from the agent.
6. Approval answers are idempotent for each `requestId`.
7. The UI shows a control only when the session has the capability.

Other agents: OpenCode has `opencode acp` and `opencode serve` (HTTP, OpenAPI 3.1, SSE on `/global/event`) [S60]. VERIFIED. Gemini CLI has `--experimental-acp` and `--output-format stream-json` [S61]. VERIFIED. Both fit behind the ACP adapter first. A native adapter is possible later behind the same interface.

### 2.9 Binary management (question 9)

**Claude Code.**

- Release rate: 40 releases from 18 Sep to 9 Nov 2026, about 5 each week [S26]. VERIFIED. Two channels: `latest` (every release) and `stable` (about one week old, skips releases with major regressions) [S20]. VERIFIED. A new model can need a version that is newer than `stable` [S20]. VERIFIED.
- Layout of the native install: `~/.local/bin/claude` is a symlink into `~/.local/share/claude/versions/<version>`. Each version is one executable file of 240 to 273 MB. VERIFIED (local: 2.1.296, 2.1.302, 2.1.306 present). If you replace the launcher with your own script or symlink, the updater leaves it in place and keeps every installed version [S20]. VERIFIED.
- Auto-update is on by default for native installs. Updates download in the background and take effect at the next start [S20]. VERIFIED. A daemon that starts `claude` from `PATH` changes version without notice.
- Pin: start the binary by absolute versioned path. Set `DISABLE_AUTOUPDATER=1` for daemon-started processes. `DISABLE_UPDATES=1` blocks all update paths. `autoUpdatesChannel` and `minimumVersion` are settings [S16][S20]. VERIFIED.
- Install a specific version: `curl -fsSL https://claude.ai/install.sh | bash -s 2.1.306` or `claude install 2.1.306` [S2][S20]. VERIFIED.
- Integrity: each release has `manifest.json` and `manifest.json.sig` at `https://downloads.claude.ai/claude-code-releases/<version>/`, with `platforms.<platform>.checksum` (SHA256). Signing key fingerprint `31DD DE24 DDFA B679 F42D 7BD2 BAA9 29FF 1A7E CACE`. macOS binaries are signed by "Anthropic PBC" and notarized: `codesign --verify --verbose <path>` [S20]. VERIFIED. This check is also our proof that the binary is unmodified.
- Prior art: Conductor keeps `agent-binaries/claude/<version>/claude` in its own directory and matches the SDK patch number. VERIFIED (local).

**Codex.**

- Stable releases: 0.160.0 (1 Oct) to 0.167.0 (6 Nov 2026), 10 stable releases in 5 weeks, with many alpha tags between them [S39]. VERIFIED. The installed 0.153.4 is from 4 Sep 2026 [S39]. VERIFIED.
- Install on this machine: npm global package `@openai/codex` under Homebrew's Node. VERIFIED (local). `codex update` exists. A standalone installer uses `CODEX_INSTALL_DIR` and keeps packages under `CODEX_HOME/packages/standalone` [S38]. VERIFIED.
- The schema is versioned with the binary: `codex app-server generate-json-schema --out DIR`. A schema diff between two versions is a machine-readable list of protocol changes [S30]. VERIFIED.
- `codex app-server daemon version` prints the CLI version and the running app-server version as JSON. VERIFIED (local help).

**Process for each host.**

1. The daemon owns a directory `agent-binaries/<agent>/<version>/` on each host. It never starts an agent from `PATH`.
2. Two slots for each agent: `current` (all new chats) and `candidate`.
3. A new version goes to `candidate`. The daemon verifies the manifest signature and the code signature (Claude) or the release checksum (Codex).
4. The contract suite runs against `candidate` with a low-cost model: init and capabilities, text streaming, one tool call with allow, one with deny, `interrupt`, `set_model`, `set_permission_mode`, image input, `AskUserQuestion`, plan mode, `/compact`, `/usage`, kill and `--resume`, resume of a transcript written by `current`. For Codex: schema diff, `thread/start`, approval round trip, `turn/steer`, `turn/interrupt`, `thread/resume`.
5. Golden replay: recorded raw streams from real sessions run through the decoder in CI. Unknown types are reported, not fatal.
6. Promotion moves `candidate` to `current`. A live session keeps its binary until it is idle. Then the next message resumes it on the new binary. Keep the previous version for rollback.
7. Change signals to watch: `system/init.capabilities` and `claude_code_version`, a diff of `claude --help`, the Claude Code changelog, the two SDK changelogs (they follow the wire protocol), a diff of the Python SDK `types.py` between tags, and the Codex schema diff.

---

## 3. Options compared

### 3.1 Claude Code

| Option | Native chat UI | Approvals | Images | Resume and reattach | Extra layers | Stability | Verdict |
| :- | :- | :- | :- | :- | :- | :- | :- |
| A. Direct CLI, stream-json plus control protocol | Full | `can_use_tool` requests | Base64 blocks | `--resume`, repeated `initialize` | None | Output types documented. Control envelopes semi-documented | **Use this** |
| B. Agent SDK (TypeScript or Python) in a sidecar | Full | `canUseTool` callback | Yes | Same, plus `SessionStore` and `prewarm()` | Node or Python runtime on each host | Maintained by Anthropic. Docs steer SDK products to API keys | Use only if the daemon is TypeScript |
| C. ACP adapter `claude-agent-acp` | Good, needs `_meta` extensions for full detail | `session/request_permission` | Yes | `session/load`, `session/resume` | Adapter, then SDK, then CLI. Node | Three moving versions | No for Claude |
| D. PTY-wrapped TUI plus hooks | No | TUI dialog or `PermissionRequest` hook | Weak | `claude --resume` | Terminal emulator state | TUI changes weekly, hooks documented | Fallback tab only |
| E. Claude background sessions (`--bg`, `claude agents --json`) | No (TUI on attach) | In the TUI | Weak | Supervisor does it | Anthropic supervisor | Research preview | Learn from it, do not build on it |
| F. Remote Control | Anthropic clients only | In Anthropic clients | Yes | Yes | Anthropic cloud relay | Product feature | Not available to a third-party client |

### 3.2 Codex

| Option | Native chat UI | Approvals | Steer and interrupt | Resume | Stability | Verdict |
| :- | :- | :- | :- | :- | :- | :- |
| A. `codex app-server` (stdio or Unix socket) | Full (`item/*` events, `turn/diff/updated`) | Server requests with replay | `turn/steer`, `turn/interrupt` | `thread/resume`, `thread/fork` | Marked experimental. Powers the VS Code extension. Versioned schema | **Use this** |
| B. `codex exec --json` for each turn | Events yes | None | None | `codex exec resume` | Documented for CI | Use for one-shot jobs only |
| C. `codex mcp-server` | Limited | Limited | No | No | Removed upstream | No |
| D. ACP adapter `codex-acp` | Good, needs extensions | Yes | Private `_session/steering` extension | Yes | Adapter over app-server | No for Codex |
| E. PTY TUI (`codex`, `codex --remote unix://`) | No | TUI | TUI | `codex resume` | TUI | Fallback tab only |

### 3.3 Protocol between daemon and agents

| Choice | For | Against |
| :- | :- | :- |
| ACP only | One client implementation. 50+ agents. | Loses rate limit data, account data, steering, interrupt receipts. Adds Node adapters for the two main agents. v2 is a draft with breaking changes. |
| Own adapters only | Full detail for Claude and Codex. | Each further agent is new work. |
| **Own interface, native adapters for Claude and Codex, one ACP adapter for the rest** | Full detail where it matters, wide coverage elsewhere. Internal model close to ACP v2. | Three adapters to maintain. |

---

## 4. Risks and unknowns

| # | Risk or unknown | Evidence | Mitigation |
| :- | :- | :- | :- |
| R1 | `--bare` "will become the default for `-p` in a future release". Bare mode never reads OAuth or the Keychain. A stream-mode host on a subscription would stop working without a new opt-out. | [S1] VERIFIED | Contract test "subscription auth in stream mode" on each candidate. Watch the changelog. The SDK-based Anthropic apps have the same need, so an opt-out is likely. UNVERIFIED |
| R2 | The control protocol has no specification. Field names can change. | [S4][S25] VERIFIED | Capability detection, tolerant decoder, golden replay, Python SDK diff, pinned binaries |
| R3 | Account change loses thinking (four model families) and the prompt cache. Quality drop and a large first request. | [S23][S24] VERIFIED | Change accounts at turn boundaries. Prefer a compaction before the change (smaller re-read). Warn in the UI. Measure in a prototype |
| R4 | `session-owner` record: effect on resume under another account is unknown. Anthropic can enforce it at any time. | VERIFIED (local) that the record exists. Behavior UNVERIFIED | Prototype. Fallback: `--fork-session`, or a new session seeded with a summary |
| R5 | Terms. The SDK note forbids offering claude.ai login in third-party products. OpenAI says app-server auth "has never been permitted for commercial or hosted services". | [S3][S18][S30] VERIFIED | v1 is a personal tool on the user's own logins. Re-check before other people bring their own host. See the legal report |
| R6 | Transcripts are deleted after 30 days by default. | [S10] VERIFIED | Set `cleanupPeriodDays` high on the host. Keep our own journal |
| R7 | Keychain on the host. "When the Keychain rejects the write, such as when it's locked in an SSH session", Claude Code falls back to `.credentials.json`. A daemon started from plain SSH can fail to read the login. | [S15] VERIFIED | Run the daemon as a LaunchAgent in the user's GUI session. Test login and token refresh from daemon-started processes. Linux hosts use the file store |
| R8 | Login expiry stops unattended sessions. | [S15] VERIFIED | Poll `claude auth status` for each config directory. Surface `auth_status` and `authentication_failed` as a blocking state |
| R9 | Memory: 0.25 to 0.85 GB for each live Claude process. | VERIFIED (local), [S4] | Reap idle processes after N minutes and resume on the next message, as Anthropic's supervisor does [S11] |
| R10 | Codex app-server is experimental. WebSocket transport is "experimental and unsupported". | [S30][S33] VERIFIED | stdio or Unix socket only. Pin the version. Schema diff at each update |
| R11 | Codex on this laptop is 14 minor versions behind (0.153.4, latest stable 0.167.0). The version on the home Mac host is not checked. An update removes `codex mcp-server` and changes history storage (paginated threads). | [S33][S39], local. VERIFIED | Check the host version. Update in the candidate slot. Run `codex migrate-rollouts` without `--apply` first (report only) |
| R12 | Codex sandbox protects the Git directory of a linked worktree. Commits can need approval. | [S37] VERIFIED | Test in a worktree. Use a permission profile or approve `git commit` for the session |
| R13 | A `-p` run executes project hooks and `.mcp.json` servers with no trust dialog. | [S1] VERIFIED | The daemon shows its own trust step for a new repository. Option: `--setting-sources user` until trusted |
| R14 | Permission prompts never time out. A lost answer blocks the chat. | [S4] VERIFIED | Daemon-owned approval state, idempotent answers, repeated `initialize` after a gap |
| R15 | Token deltas exist for the main session only. Subagent text arrives as complete messages. | [S4] VERIFIED | Render subagent rows from `task_*` events and complete messages |
| R16 | ACP v2 is a draft and will change. | [S51] VERIFIED | Implement the v1 client now. Keep the internal model close to v2 |
| R17 | Several processes share one `CLAUDE_CONFIG_DIR` and one `.claude.json`. | Conductor runs two at once here. VERIFIED (local). Safe limits UNVERIFIED | Load test with 10 or more sessions on one account directory |
| R18 | A daemon restart ends child processes that share its pipes. | [S25] VERIFIED (stdin close ends the session) | v1: accept it and resume. Later: a holder process for each session |
| R19 | Exact stream frames for a real usage limit are not recorded yet. | UNVERIFIED | Log all raw frames from day 1. Build detection on three independent signals |
| R20 | Codex: resume of a thread under another ChatGPT account. | UNVERIFIED | Not needed in v1 (one Codex subscription) |

---

## 5. What to prototype first

Order by information gained for each day of work.

1. **Claude wire harness (1 to 2 days).** A small Swift or Rust program. Start the pinned binary with the flags in recommendation 2 plus `--replay-user-messages --session-id <uuid>` and `CLAUDE_CODE_EMIT_SESSION_STATE_EVENTS=1`. Send `initialize`. Send a user message with one image. Print text deltas from `stream_event`. Answer one `can_use_tool` with allow, one with deny, one with a saved rule. Send `interrupt`, `set_model`, `set_permission_mode`. Save every raw line as golden files. Pass criteria: all 10 steps work on 2.1.306 and on 2.1.321 with one decoder.
2. **Stop and resume (half a day).** Kill the process in the middle of a tool call. Start again with `--resume=<uuid>` and `CLAUDE_CODE_RESUME_INTERRUPTED_TURN=1`. Record the start time to first event, memory, and what the transcript shows for the interrupted tool. Then test a holder process: keep the agent alive while the client side reconnects and sends `initialize` again. Check `pending_permission_requests`.
3. **Account change experiment (1 day).** Two config directories. One chat with at least 100k tokens of context. Change the account between turns with method A (shared `projects/`) and method B (`--resume /abs/path.jsonl`). Record for the first request on the new account: success or error, `cache_read_input_tokens`, time to first token, any notice about thinking, and the `/usage` percent before and after. Repeat on Opus 5.5 and on Sonnet 5.5 or Fable 5.2. This answers R3 and R4.
4. **Codex app-server harness (1 day).** Generate the JSON Schema for the pinned version. `initialize`, `thread/start` in a linked worktree, `turn/start` with a `localImage`, one command approval, `turn/steer`, `turn/interrupt`, process restart, `thread/resume`, `account/rateLimits/read`. Try `git commit` under `workspace-write` (R12). Compare one process for each chat with one shared process over `unix://`.
5. **Normalizer and journal (2 days).** Map both golden streams to the events in 2.8. Store raw frames and normalized events with `seq`. Check that a replay from the journal gives the same UI state as the live run. This is the base of "a reconnecting client must catch up exactly".
6. **Host conditions (half a day).** Run the harness from a LaunchAgent on the home Mac. Check Keychain access, token refresh after a day, `claude auth status` for each account directory, and 10 parallel sessions on one account directory (R7, R17).
7. **ACP smoke test (half a day).** A minimal ACP v1 client against `opencode acp` or `gemini --experimental-acp`: `initialize`, `session/new`, `session/prompt`, one permission request, `session/cancel`. Map the updates to the same normalized events.
8. **Version canary script (half a day).** Install a candidate version to its own directory, verify the signature, run steps 1 and 2 as a contract suite, print a diff of `claude --help` and of the Codex schema.

---

## 6. Sources

All read on 10 Nov 2026 unless marked.

Claude Code and Agent SDK

- [S1] Run Claude Code programmatically (headless): https://code.claude.com/docs/en/headless
- [S2] CLI reference: https://code.claude.com/docs/en/cli-reference
- [S3] Agent SDK overview: https://code.claude.com/docs/en/agent-sdk/overview
- [S4] Agent SDK reference, TypeScript: https://code.claude.com/docs/en/agent-sdk/typescript
- [S5] Streaming input: https://code.claude.com/docs/en/agent-sdk/streaming-vs-single-mode
- [S6] Work with sessions (SDK): https://code.claude.com/docs/en/agent-sdk/sessions
- [S7] Persist sessions to external storage: https://code.claude.com/docs/en/agent-sdk/session-storage
- [S8] Handle approvals and user input: https://code.claude.com/docs/en/agent-sdk/user-input
- [S9] SDK permissions: https://code.claude.com/docs/en/agent-sdk/permissions
- [S10] Manage sessions: https://code.claude.com/docs/en/sessions
- [S11] Agent view and the supervisor: https://code.claude.com/docs/en/agent-view
- [S12] Remote Control: https://code.claude.com/docs/en/remote-control
- [S13] Hooks reference: https://code.claude.com/docs/en/hooks
- [S14] Status line: https://code.claude.com/docs/en/statusline
- [S15] Authentication: https://code.claude.com/docs/en/authentication
- [S16] Environment variables: https://code.claude.com/docs/en/env-vars
- [S17] VS Code, built-in IDE MCP server: https://code.claude.com/docs/en/vs-code
- [S18] Legal and compliance: https://code.claude.com/docs/en/legal-and-compliance
- [S19] Prompt caching in Claude Code: https://code.claude.com/docs/en/prompt-caching
- [S20] Advanced setup (versions, channels, signatures): https://code.claude.com/docs/en/setup
- [S21] Error reference: https://code.claude.com/docs/en/errors
- [S22] Interactive mode, wait for a usage limit to reset: https://code.claude.com/docs/en/interactive-mode
- [S23] Preserved thinking (account-bound thinking blocks): https://platform.claude.com/docs/en/build-with-claude/preserved-thinking
- [S24] Prompt caching (organization isolation): https://platform.claude.com/docs/en/build-with-claude/prompt-caching
- [S25] Python Agent SDK, MIT, v0.2.180. Files `src/claude_agent_sdk/_internal/query.py`, `_internal/transport/subprocess_cli.py`, `types.py`, `_cli_version.py`: https://github.com/anthropics/claude-agent-sdk-python
- [S26] Claude Code releases (v2.1.321 on 9 Nov 2026) and changelog: https://github.com/anthropics/claude-code/releases and https://code.claude.com/docs/en/changelog
- [S27] TypeScript Agent SDK (v0.3.321): https://github.com/anthropics/claude-agent-sdk-typescript
- [S28] Third-party description of the IDE protocol (MIT): https://github.com/coder/claudecode.nvim/blob/main/PROTOCOL.md

Codex

- [S30] Codex App Server: https://learn.chatgpt.com/docs/app-server (redirect target of https://developers.openai.com/codex/app-server)
- [S31] Codex SDK: https://learn.chatgpt.com/docs/codex-sdk
- [S32] Non-interactive mode (`codex exec`): https://learn.chatgpt.com/docs/non-interactive-mode
- [S33] Codex MCP server removal: https://learn.chatgpt.com/docs/mcp-server
- [S34] Sign in with ChatGPT (users, partner list): https://learn.chatgpt.com/docs/sign-in-with-chatgpt
- [S35] Sign in with ChatGPT (developers): https://developers.openai.com/siwc , https://developers.openai.com/siwc/token-sharing-open-source , https://developers.openai.com/siwc/token-sharing-open-source/codex-app-server , https://developers.openai.com/siwc/token-sharing-open-source/self-hosted-vms , https://developers.openai.com/siwc/token-sharing-open-source/preview-limitations
- [S36] Codex authentication: https://learn.chatgpt.com/docs/auth
- [S37] Agent approvals and security: https://learn.chatgpt.com/docs/agent-approvals-security
- [S38] Codex environment variables: https://learn.chatgpt.com/docs/config-file/environment-variables
- [S39] Codex repository, Apache-2.0. Releases, `codex-rs/app-server-protocol/src/protocol/common.rs` at `rust-v0.153.4`, `sdk/typescript/src/exec.ts` at `rust-v0.167.0`: https://github.com/openai/codex
- [S40] Remote connections: https://learn.chatgpt.com/docs/remote-connections

Agent Client Protocol

- [S50] Documentation index, v1 overview and v1 schema: https://agentclientprotocol.com/llms.txt , https://agentclientprotocol.com/protocol/v1/overview , https://agentclientprotocol.com/protocol/v1/schema
- [S51] ACP v2 draft announcement (20 Jul 2026): https://agentclientprotocol.com/announcements/acp-v2-draft
- [S52] Protocol repository and releases (v1.16.0, schema-v1.30.0, schema-v2.0.0-alpha.14): https://github.com/agentclientprotocol/agent-client-protocol/releases
- [S53] Claude adapter (v0.102.0, Apache-2.0): https://github.com/agentclientprotocol/claude-agent-acp
- [S54] Codex adapter (v2.6.0): https://github.com/agentclientprotocol/codex-acp
- [S55] Agents, clients, community libraries: https://agentclientprotocol.com/get-started/agents , https://agentclientprotocol.com/get-started/clients , https://agentclientprotocol.com/libraries/community
- [S56] RFD updates: https://agentclientprotocol.com/rfds/updates

Other agents and prior art

- [S60] OpenCode (MIT), `opencode serve` and `opencode acp` docs in the repository: https://github.com/anomalyco/opencode
- [S61] Gemini CLI (Apache-2.0), `docs/cli/cli-reference.md`: https://github.com/google-gemini/gemini-cli
- [S62] Paseo, `packages/server/src/server/agent/providers/`: https://github.com/getpaseo/paseo

Local observations (10 Nov 2026, this machine, read-only)

- `claude --help` and subcommand help (2.1.306). `codex --help` and subcommand help (0.153.4). `codex features list`.
- `ps` output of two live Claude Code 2.1.321 processes started by Conductor: arguments and memory.
- Names of agent-related environment variables in a Conductor-started session.
- Layout of `~/.claude`, the second account directory, `~/.local/share/claude/versions` and `~/.codex`.
- Record types and field names of Claude transcript files and Codex rollout files. No content was copied.
- Key names of `claude auth status` output. Output of `codex login status` (method only).
