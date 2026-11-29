# Recordings of `opencode acp`

Every line in both directions of `opencode acp` (the Agent Client Protocol on stdio), for six scenarios. They are the fixtures of the ACP client of part 5.

- Recorded on 12 Nov 2026 with **OpenCode 1.18.28** on macOS 26.6.2 (arm64). The agent answers `initialize` with `protocolVersion: 1`.
- Command: `opencode acp`, with one environment variable: `OPENCODE_CONFIG_CONTENT={"permission":{"bash":"ask","edit":"ask"},"mcp":{"gitnexus":{"enabled":false}}}`. The owner's config files were not changed. The variable adds to them for one process: it makes OpenCode ask before a command and before an edit (its default is to allow both), and it keeps the owner's one MCP server from starting (`npx -y gitnexus@latest`, a download at each start).
- Model: `opencode/deepseek-v4.1-flash-free`, set in the protocol with `session/set_config_option`. It is a free model of OpenCode's own provider. The model of a new session was `opencode/big-pickle`.
- Recorder: `tests/opencode-acp/record.py` (the recorder of `tests/codex-stream/`) with the scenarios in `tests/opencode-acp/scenarios/`. The runs used `--work /tmp/pw-p5rec/acp-<name>`. Stand-in for tests: `tests/opencode-acp/replay_agent.py`. `tests/opencode-acp/test_acp_replay.py` plays every recording back and compares each frame.
- The methods come from the names inside the installed program (`strings` of `~/.opencode/bin/opencode`) and from the answers of the agent. The package holds no document of the protocol, and nothing was fetched from the internet.
- `tests/codex-stream/scrub.py` replaced the home folder, the user name and the host name, and **cut two lists**: `availableCommands` keeps 3 of the owner's 72 skills, and the `options` of the config option `model` keep 15 of 401 models (every `opencode/` model and the first 3 others). Each of the two lists comes again in almost every answer, 25 KB and 35 KB each time. Nothing else changed.

## Files

The same three files for each scenario as in `tests/fixtures/codex-stream/README.md`: `<name>.frames.jsonl` (`{t, n, p, json}`), `<name>.sent.jsonl` (`{t, step, p, line}`) and `<name>.result.json`.

## Scenarios

All six ran to the end at the first try. Each ran once.

| Scenario | What the host did | What happened |
|---|---|---|
| `text` | `initialize`, `session/new` in the temp repository, `session/set_config_option` for the model, one `session/prompt`: "Reply with the single word pong" | One `agent_message_chunk` with `pong`, one `usage_update`, then the answer to `session/prompt` with `stopReason: "end_turn"` |
| `permission-allow` | A prompt that must run `python3 -c 'print(6*7)'`. Answered `session/request_permission` with the option `once` | The command ran, output `42`, and the agent answered `42` |
| `permission-deny` | The same, answered with the option `reject` | The tool call got the status `failed` with "The user rejected permission to use this specific tool call." The turn ended at once with `end_turn` and **no text of the agent** |
| `permission-edit` | A prompt that writes `hello.txt`. Answered with `once` | The file was written. The agent also sent the request `fs/write_text_file` to the host (see Surprises) |
| `cancel` | A prompt that asks for 800 words. The notification `session/cancel` 1 s after the first text. Then a second prompt | The answer to the first `session/prompt` came 0.4 s later with `stopReason: "cancelled"`. The second prompt on the same session answered `pong` |
| `load` | Process 1: a session, one prompt ("Remember this word: marmalade"). Process 2: `session/load` with the session ID, one prompt that asks for the word. Process 3: `session/resume` and `session/list` | Process 2 got the history again as notifications and answered `marmalade`. Process 3 got the session with no history, and the list of the sessions of the folder |

## Facts for the contract

### The wire

- JSON-RPC 2.0, one message for each line, with `"jsonrpc":"2.0"` in every message of the agent.
- `initialize` takes `protocolVersion: 1`, `clientCapabilities` (`fs.readTextFile`, `fs.writeTextFile`, `terminal`; all `false` here) and `clientInfo`. The answer:
  `{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"mcpCapabilities":{"http":true,"sse":true},"promptCapabilities":{"embeddedContext":true,"image":true},"sessionCapabilities":{"close":{},"fork":{},"list":{},"resume":{}}},"authMethods":[{"id":"opencode-login",...}],"agentInfo":{"name":"OpenCode","version":"1.18.28"}}`
- No `authenticate` call was needed: the owner's stored login was used.
- Methods that the program names: `initialize`, `authenticate`, `session/new`, `session/load`, `session/resume`, `session/list`, `session/fork`, `session/close`, `session/prompt`, `session/cancel`, `session/set_mode`, `session/set_model`, `session/set_config_option`, and to the host `session/update`, `session/request_permission`, `fs/read_text_file`, `fs/write_text_file`, `terminal/create`, `terminal/output`, `terminal/wait_for_exit`, `terminal/kill`, `terminal/release`.
- The process ends with status 0 when stdin closes. With a request of its own still open it first prints "error: ACP connection closed" on stderr.
- Start is slow next to Codex: `initialize` took 1.2 to 1.6 s and `session/new` 1.2 to 1.7 s on a quiet machine, and 7 to 16 s each while another agent started at the same time.

### Session and prompt

- `session/new` takes `cwd` and `mcpServers` (a list, empty here). The answer holds `sessionId` and `configOptions`. There are **no `models` and no `modes` fields**: the model and the mode are two config options, `{"id":"model","category":"model","type":"select","currentValue":...,"options":[{"value","name"}]}` and `{"id":"mode",...}` with the values `build` and `plan`. A third option depends on the model: after the change to the DeepSeek model the list also had `{"id":"effort","category":"thought_level","currentValue":"low","options":[low, high, max]}`. So the picker of the app must read the options again after each change.
- `session/set_config_option` takes `sessionId`, `configId` and `value`. The answer is the whole `configOptions` list again. The model is kept with the session: after `session/load` in a new process, `currentValue` was still the model that was set.
- Right after `session/new` (and `session/load`, `session/resume`) comes one `session/update` `available_commands_update` with the owner's skills as slash commands.
- `session/prompt` takes `sessionId` and `prompt` (a list of content blocks, `{"type":"text","text":...}` here). **Its answer comes only when the turn ends**, and holds `stopReason` (`end_turn`, `cancelled`) and `usage`. Between the request and its answer come the `session/update` notifications. There is no turn ID and no "turn started" message.
- Kinds of `session/update` seen: `agent_message_chunk`, `agent_thought_chunk`, `user_message_chunk` (only in a load), `tool_call`, `tool_call_update`, `usage_update`, `available_commands_update`.
- Text chunks have a `messageId`. The thought and the text of one answer share it. A chunk can be one letter or a whole paragraph.
- A tool call: `tool_call` with `toolCallId`, `title`, `kind` (`execute`, `edit`), `status: "pending"`, then `tool_call_update` lines with the status `in_progress` and at the end `completed` or `failed`. `rawInput` holds the input of the tool, `content` and `rawOutput` the output. An edit carries `{"type":"diff","path","oldText","newText"}` in the permission request.

### Permission

- The agent sends the JSON-RPC **request** `session/request_permission` with `sessionId`, `toolCall` (`toolCallId`, `title`, `kind`, `rawInput`, and for an edit `content` with the diff) and `options`. The options were the same three each time: `{"optionId":"once","kind":"allow_once"}`, `{"optionId":"always","kind":"allow_always"}`, `{"optionId":"reject","kind":"reject_once"}`.
- The host answers `{"jsonrpc":"2.0","id":<the id of the request>,"result":{"outcome":{"outcome":"selected","optionId":"once"}}}`. The ACP outcome for "the prompt was cancelled" is `{"outcome":"cancelled"}`. It was not tried.
- The request comes after a `tool_call_update` with `in_progress`, so the status of the tool call does not say that it waits. Only the request says it.
- After `reject` the tool call is `failed`, and OpenCode **stops the turn**: no further model request, no text, `stopReason: "end_turn"`. Codex and Claude Code let the model go on after a deny.
- OpenCode asks only for what its config sets to `ask`. With the owner's config alone, no command and no edit would ask. The engine must give the permission settings at start (`OPENCODE_CONFIG_CONTENT`, or `OPENCODE_PERMISSION`, which the program also names and which was not tried).

### Cancel

- `session/cancel` is a **notification** (no `id`, no answer) with `sessionId`.
- The turn ends through the answer to the open `session/prompt`: `{"stopReason":"cancelled","usage":{"inputTokens":0,"outputTokens":0,"totalTokens":0}}`, 0.4 s later. Just before it came a `usage_update` with `used: 0`.
- The usage of a cancelled turn is all zeros. Its real tokens are not reported.
- The session stays usable in the same process. The next prompt worked.

### Load and resume

- `agentCapabilities.loadSession` is `true`, and `sessionCapabilities` has `resume`, `list`, `fork` and `close`.
- `session/load` takes `sessionId`, `cwd` and `mcpServers`. Before its answer, the agent sends the whole history as `session/update` notifications (`user_message_chunk`, `agent_message_chunk`, with the old `messageId` values). The answer holds `configOptions`.
- `session/resume` takes the same params and sends **no history**. Its answer holds `configOptions`. For a chat whose history the engine already has, this is the right call.
- Both were slow: `session/load` took 12 s and `session/resume` 17 s, against 1.2 to 1.7 s for `session/new`. The cause was not looked for.
- `session/list` with `cwd` gives `{"sessions":[{"sessionId","cwd","title","updatedAt"}]}`. The title was made by OpenCode ("Remembering word marmalade").
- Sessions are stored in the owner's OpenCode database (`~/.local/share/opencode/opencode.db`), shared with his terminal use of OpenCode.

### Usage

- **The table of section 21 is out of date for OpenCode: tokens are reported.** The answer to `session/prompt` holds `usage` with `inputTokens`, `outputTokens`, `totalTokens` and, when the cache was read, `cachedReadTokens`.
- The buckets do not overlap: `totalTokens` = `inputTokens` + `outputTokens` + `cachedReadTokens` (`text`: 15112 + 4 + 1792 = 16908). So `inputTokens` is `inputNew`, and `cachedReadTokens` is `cacheRead`. No cache write and no reasoning count were seen.
- The `usage` of a turn with a tool call looks like the **last model request only**, not the sum of the turn: `permission-allow` made two requests and reports `inputTokens: 222, cachedReadTokens: 16768`, which is the second one. This needs a check with a paid model before the ledger trusts it.
- `session/update` `usage_update` comes once at the end of each turn, just before the answer: `{"used":16904,"size":200000,"cost":{"amount":0,"currency":"USD"}}`. `used` is the size of the context in tokens, `size` the context window, `cost` the cost. The cost was 0 in every run, because the model is free, so these recordings do not show if `cost` is the turn or a running total of the session.
- No limit windows exist in the protocol.

## What differs from Claude Code and Codex

| | Claude Code | `codex app-server` | `opencode acp` |
|---|---|---|---|
| Wire | Own line format | JSON-RPC, no `jsonrpc` field | JSON-RPC 2.0 |
| A prompt | A line, no answer | `turn/start`, answered at once | `session/prompt`, answered at the end of the turn |
| End of a turn | `result` | `turn/completed` notification | The answer to `session/prompt` |
| Turn ID | None | Yes | None |
| Interrupt | A request | A request with the turn ID | A notification with the session ID |
| Approval | A request with the tool input | A request with one decision | A request with a list of options; the host picks an option ID |
| After a deny | The model goes on | The model goes on (`decline`) | The turn ends |
| Who decides to ask | `--permission-prompt-tool` and the modes | `approvalPolicy` and the sandbox | The `permission` config of OpenCode |
| Resume | `--resume` flag | `thread/resume`, history in the answer | `session/resume` (no history) or `session/load` (history as notifications) |
| Model change | A control request | A field of `turn/start` | `session/set_config_option` |
| Usage | Session totals in `result` | For each model request | In the answer to the prompt, and `usage_update` |
| Cost | Yes | No | Yes (`usage_update.cost`) |
| Limits | Yes | Yes | No |
| Sandbox | No | Yes | No |

## Cost of these recordings

0 USD: every `usage_update` has `cost.amount: 0`. By the `usage` of the eight answers: 64241 new input tokens, 54528 tokens read from the cache and 67 output tokens of the free model. The real count can be higher, if a turn with a tool call reports only its last request (see Usage).

## Surprises

1. Token counts are in the answer to `session/prompt`. Section 21 says "Not reported".
2. **`fs/write_text_file` came to the host although the host said `fs.writeTextFile: false`** in `initialize`. OpenCode had already written the file itself: the tool call completed 17 ms later, and the recorder never answered the request. A host must expect this request and answer it (or the agent holds an open request until the end). What OpenCode does when the host does write the file was not tried.
3. After a rejected permission the turn ends with no text.
4. A new session has `configOptions` in place of the `models` and `modes` fields that older ACP agents send. `session/set_model` and `session/set_mode` are still named in the program. They were not tried.
5. `usage_update.used` was 0 after a cancel.
6. The model list has 401 entries and comes again in the answer to `session/new`, `session/load`, `session/resume` and every `session/set_config_option`.
7. The default model of a new session (`opencode/big-pickle`) is not in the owner's config files. OpenCode chose it.
8. The owner's 72 skills come as slash commands in `available_commands_update`, with their full descriptions.

## Not run, not checked

- `session/fork`, `session/close`, `session/set_mode`, `session/set_model`, `authenticate`, images, embedded context, MCP servers given in `session/new`.
- The `fs/*` and `terminal/*` requests with the capabilities set to `true`.
- A paid model: the value of `cost`, and the `usage` of a turn with several requests.
- The option `always`, and the outcome `cancelled`.
- The start instruction (item 22 of section 17): `session/new` has no field for it in what was seen. OpenCode's own way is the `instructions` list or an agent prompt in its config, which `OPENCODE_CONFIG_CONTENT` can carry. Not tried.
- A second ACP agent.

## What these runs left on the Mac

Seven sessions in the owner's OpenCode database, each with a folder under `/private/tmp/pw-p5rec/` as its `cwd` (six scenarios and one first probe with no prompt). Their IDs are the `saved.session` values of the result files.

## Message kinds

Every kind that is in the recordings, with its count over all scenarios and one example (cut at 330 characters). "host" is the recorder, "agent" is `opencode acp`.

### Requests of the host

- `initialize` (8): `{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":1,"clientCapabilities":{"fs":{"readTextFile":false,"writeTextFile":false},"terminal":false},"clientInfo":{"name":"bastion-recorder","title":"Bastion recorder","version":"0.1"}}}`
- `session/list` (1): `{"jsonrpc":"2.0","id":3,"method":"session/list","params":{"cwd":"/private/tmp/pw-p5rec/acp-load"}}`
- `session/load` (1): `{"jsonrpc":"2.0","id":2,"method":"session/load","params":{"sessionId":"ses_e2fa3af45ffeVnf6N7e4NZqpNM","cwd":"/private/tmp/pw-p5rec/acp-load","mcpServers":[]}}`
- `session/new` (6): `{"jsonrpc":"2.0","id":2,"method":"session/new","params":{"cwd":"/private/tmp/pw-p5rec/acp-cancel","mcpServers":[]}}`
- `session/prompt` (8): `{"jsonrpc":"2.0","id":4,"method":"session/prompt","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","prompt":[{"type":"text","text":"Write an essay of about 800 words on the history of tea. Plain text, no tools."}]}}`
- `session/resume` (1): `{"jsonrpc":"2.0","id":2,"method":"session/resume","params":{"sessionId":"ses_e2fa3af45ffeVnf6N7e4NZqpNM","cwd":"/private/tmp/pw-p5rec/acp-load","mcpServers":[]}}`
- `session/set_config_option` (6): `{"jsonrpc":"2.0","id":3,"method":"session/set_config_option","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","configId":"model","value":"opencode/deepseek-v4.1-flash-free"}}`

### Answers of the host

- `answer to session/request_permission` (3): `{"jsonrpc":"2.0","id":0,"result":{"outcome":{"outcome":"selected","optionId":"once"}}}`

### Notifications of the host

- `session/cancel` (1): `{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb"}}`

### Requests of the agent

- `fs/write_text_file` (1): `{"jsonrpc":"2.0","id":1,"method":"fs/write_text_file","params":{"sessionId":"ses_e2fa45f04ffea1NsEDxqsfytH5","path":"/private/tmp/pw-p5rec/acp-permission-edit/hello.txt","content":"patch test\n"}}`
- `session/request_permission` (3): `{"jsonrpc":"2.0","id":0,"method":"session/request_permission","params":{"sessionId":"ses_e2fa54212ffeHKDre7J8clh4UW","toolCall":{"toolCallId":"call_5a31a2ed044848bc94c9f140","title":"python3 -c 'print(6*7)'","kind":"execute","status":"pending","locations":[],"rawInput":{"command":"python3 -c 'print(6*7)'"}},"options":[{"optionId …`

### Answers of the agent

- `answer to initialize` (8): `{"jsonrpc":"2.0","id":1,"result":{"protocolVersion":1,"agentCapabilities":{"loadSession":true,"mcpCapabilities":{"http":true,"sse":true},"promptCapabilities":{"embeddedContext":true,"image":true},"sessionCapabilities":{"close":{},"fork":{},"list":{},"resume":{}}},"authMethods":[{"description":"Run 'opencode auth login' in the te …`
- `answer to session/list` (1): `{"jsonrpc":"2.0","id":3,"result":{"sessions":[{"sessionId":"ses_e2fa3af45ffeVnf6N7e4NZqpNM","cwd":"/private/tmp/pw-p5rec/acp-load","title":"Remembering word marmalade","updatedAt":"2026-11-12T15:25:29.245Z"}]}}`
- `answer to session/load` (1): `{"jsonrpc":"2.0","id":2,"result":{"configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"opencode/deepseek-v4.1-flash-free","options":[{"value":"openrouter/aion-labs/aion-3.5","name":"OpenRouter/Aion 3.5"},{"value":"openrouter/aion-labs/aion-3.5-mini","name":"OpenRouter/Aion 3.5 Mini"},{ …`
- `answer to session/new` (6): `{"jsonrpc":"2.0","id":2,"result":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"opencode/big-pickle","options":[{"value":"openrouter/aion-labs/aion-3.5","name":"OpenRouter/Aion 3.5"},{"value":"openrouter/aion-labs/aion-3.5-mini","name …`
- `answer to session/prompt` (8): `{"jsonrpc":"2.0","id":4,"result":{"stopReason":"cancelled","usage":{"inputTokens":0,"outputTokens":0,"totalTokens":0},"_meta":{}}}`
- `answer to session/resume` (1): `{"jsonrpc":"2.0","id":2,"result":{"configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"opencode/deepseek-v4.1-flash-free","options":[{"value":"openrouter/aion-labs/aion-3.5","name":"OpenRouter/Aion 3.5"},{"value":"openrouter/aion-labs/aion-3.5-mini","name":"OpenRouter/Aion 3.5 Mini"},{ …`
- `answer to session/set_config_option` (6): `{"jsonrpc":"2.0","id":3,"result":{"configOptions":[{"id":"model","name":"Model","category":"model","type":"select","currentValue":"opencode/deepseek-v4.1-flash-free","options":[{"value":"openrouter/aion-labs/aion-3.5","name":"OpenRouter/Aion 3.5"},{"value":"openrouter/aion-labs/aion-3.5-mini","name":"OpenRouter/Aion 3.5 Mini"},{ …`

### Notifications of the agent

- session/update `agent_message_chunk` (23): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","update":{"sessionUpdate":"agent_message_chunk","messageId":"msg_1d05bd7ce001IrmFG8xxMc57nD","content":{"type":"text","text":"The history of tea begins, according to Chinese legend, in 2737 BCE, when the Emperor Shen Nong was boilin …`
- session/update `agent_thought_chunk` (6): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","update":{"sessionUpdate":"agent_thought_chunk","messageId":"msg_1d05bd7ce001IrmFG8xxMc57nD","content":{"type":"text","text":"The"}}}}`
- session/update `available_commands_update` (8): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","update":{"sessionUpdate":"available_commands_update","availableCommands":[{"name":"agent-desktop","description":"Operate desktop applications on macOS, Windows and Linux through native accessibility trees, using the agent-desktop C …`
- session/update `tool_call_update` (8): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa54212ffeHKDre7J8clh4UW","update":{"sessionUpdate":"tool_call_update","toolCallId":"call_5a31a2ed044848bc94c9f140","status":"in_progress","kind":"execute","title":"python3 -c 'print(6*7)'","locations":[{"path":"/private/tmp/pw-p5rec/acp-permission-allow"}], …`
- session/update `tool_call` (3): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa54212ffeHKDre7J8clh4UW","update":{"sessionUpdate":"tool_call","toolCallId":"call_5a31a2ed044848bc94c9f140","title":"bash","kind":"execute","status":"pending","locations":[{"path":"/private/tmp/pw-p5rec/acp-permission-allow"}],"rawInput":{"cwd":"/private/tm …`
- session/update `usage_update` (8): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa429efffefx52F0eA1DGqNb","update":{"sessionUpdate":"usage_update","used":0,"size":200000,"cost":{"amount":0,"currency":"USD"}}}}`
- session/update `user_message_chunk` (1): `{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"ses_e2fa3af45ffeVnf6N7e4NZqpNM","update":{"sessionUpdate":"user_message_chunk","messageId":"msg_1d05c5238001gfT4t2Zu6k4fAm","content":{"type":"text","text":"Remember this word: marmalade. Reply with only: ok"}}}}`

## Second set (12 Nov 2026, for the second version of CONTRACTS-5.md)

One more scenario, two model turns, the same version and the same free model. The repository was under the home folder, outside `/tmp` and `$TMPDIR`, and is removed. It ran once and to its end.

| Scenario | What the host did | What happened |
|---|---|---|
| `hub-resume` | `OPENCODE_CONFIG_CONTENT` with `permission` (`bash` and `edit` on `ask`), `instructions` (one file outside the workspace) and the owner's `gitnexus` off. `session/new` with `mcpServers: [{"name":"bastion","command":"python3","args":[…],"env":[]}]` (the stand-in `tests/codex-stream/hub_stand_in.py`). Process 1: a prompt that calls `workspace_info` and says the code word of the instruction file. Process 2: `session/resume` with the same `mcpServers`, then a prompt | The tool call has the title `bastion_workspace_info` and the kind `other`, `rawInput` `{}`, and its output in `content` and `rawOutput.output`. **No `session/request_permission` came: an MCP tool runs with no question.** The agent said the code word, so `instructions` of the variable reached it. Process 2 answered with both words of the first turn: a prompt after `session/resume` works, and the session kept its model |

Usage of the two answers: `{"inputTokens":127,"outputTokens":17,"totalTokens":17168,"cachedReadTokens":17024}` (a turn with a tool call: again only its last request) and `{"inputTokens":14789,"outputTokens":10,"totalTokens":17231,"cachedReadTokens":2432}`. Cost 0. One more session is in the owner's OpenCode database.
