# Recordings of `codex app-server`

Every line in both directions of `codex app-server` on stdio, for ten scenarios. They are the fixtures of part 5 (test 11 of ARCHITECTURE.md section 16), as `tests/fixtures/claude-stream/` is for Claude Code.

- Recorded on 12 Nov 2026 with **codex-cli 0.153.4** on macOS 26.6.2 (arm64), with the owner's ChatGPT login (plan `plus`).
- Command: `codex app-server -c notify=[] -c model="gpt-5.6-luna" -c model_reasoning_effort="low" -c service_tier="default"`. The owner's `~/.codex/config.toml` was not changed. Its other settings applied, so his MCP servers and plugins started in each thread.
- Model: `gpt-5.6-luna` with the effort `low`, the smallest pair in `model/list`. `thread/start` also names the model, and each `turn/start` has `"effort":"low"`.
- Recorder: `tests/codex-stream/record.py` with the scenarios in `tests/codex-stream/scenarios/`. Stand-in for tests: `tests/codex-stream/replay_agent.py`. `tests/codex-stream/test_replay.py` plays every recording back and compares each frame.
- `schema/` is the output of `codex app-server generate-json-schema --out schema` of this version, unchanged. It is the contract of the wire: 99 requests of the host, 10 requests of the agent, 81 notifications of the agent, 1 notification of the host.
- `tests/codex-stream/scrub.py` replaced the home folder, the user name, the email address, the host name and the installation ID. Nothing else changed.

## Files

For each scenario:

- `<name>.frames.jsonl`: one line for each line of the agent, `{t, n, p, json}`. `t` is seconds since the start of the run, `n` counts frames, `p` is the number of the process (from 1).
- `<name>.sent.jsonl`: one line for each line of the host, `{t, step, p, line}`. Step 0 is an automatic answer of the recorder (the `answer` rule of a scenario).
- `<name>.result.json`: what was asked (`asked`), whether every step passed (`ok`), how each process ended, the count of each message kind, the values that the scenario saved (thread ID, turn status), and the output of the shell checks.

## Scenarios

All ten ran to the end at the first try, except `commit-in-worktree`, which ran twice. No scenario ran more than twice.

| Scenario | What the host did | What happened |
|---|---|---|
| `text` | `initialize`, `initialized`, `thread/start` in the temp repository, one `turn/start`: "Reply with the single word pong" | `pong`. The turn ended with `turn/completed`, status `completed`, 4.6 s |
| `command-approval` | Policy `untrusted`. A turn that must run `python3 -c 'print(6*7)'`. Answered the request with `accept` | The agent sent `item/commandExecution/requestApproval`. After `accept` the command ran, exit 0, output `42` |
| `deny` | The same, answered with `decline` | The command item completed with the status `declined` and never ran. The turn went on, and the agent said that the command was rejected |
| `file-change` | Policy `untrusted`. A turn that writes `hello.txt` with apply_patch. Answered with `accept` | The agent sent `item/fileChange/requestApproval`. The file was written. `turn/diff/updated` holds the diff of the turn |
| `interrupt` | A turn that asks for 800 words. `turn/interrupt` 1 s after the first text. Then a second turn | `turn/completed` with the status `interrupted`, 5 ms after the answer to `turn/interrupt`. The second turn on the same thread answered `pong` |
| `resume` | Process 1: a thread, one turn ("Remember this word: marmalade"). Process 2: `thread/resume` with the thread ID, one turn that asks for the word | Process 2 answered `marmalade`. The answer to `thread/resume` holds the whole earlier turn |
| `limits` | No thread: `account/rateLimits/read`, `account/read`, `model/list`, `account/usage/read` | Four answers in 2.5 s, and no model request |
| `git-sandbox` | No model: `command/exec` runs `git add` and `git commit` under the `workspaceWrite` sandbox, in a linked worktree and in the main checkout | Both commits failed with exit 128: `Unable to create '.../index.lock': Operation not permitted`. A plain write of a file in the worktree worked |
| `commit-in-worktree` | Policy `on-request`, sandbox `workspaceWrite`, in a linked `git worktree`. A turn that writes a file and must run `git commit`. Every request for approval answered with `accept` | The agent asked once for approval of `git add ... && git commit ...` with the reason "May I access the linked Git worktree metadata to stage and commit note.txt?". After `accept` the commit exists (`git log` in the result file) |
| `commit-in-worktree-unanswered` | The first run of the scenario above. It did not answer the request for approval, and its sandbox also had no temp folder | The agent tried the commit in the sandbox, got exit 128 (`index.lock`: Operation not permitted), tried three ways around it, and asked for approval after 86 s and 8 model requests. With no answer the turn waited, with the thread status `active` and the flag `waitingOnApproval`, until the recorder closed stdin 158 s later. The process then ended with status 0 and no `turn/completed` |

### Steering (5 Dec 2026, CONTRACTS-3.md section 18)

Recorded with the same command, codex-cli 0.153.4, scenarios in `tests/codex-stream/scenarios/steer-*.json`.

| Scenario | What the host did | What happened |
|---|---|---|
| `steer-tools` | `turn/steer` with `expectedTurnId` right after `item/started` of the first of three commands | The answer `{"turnId":…}` came at once. After that command, `item/started` and `item/completed` of a `userMessage` with the text, then the agent followed it in the same turn ("Done banana") |
| `steer-text` | `turn/steer` while a long answer streams, with no tool | The answer came at once. After the `agentMessage` completed, a `userMessage` with the text, a second `agentMessage`, and one `turn/completed` |
| `steer-late` | `turn/steer` right after `turn/completed` | The error `{"code":-32600,"message":"no active turn to steer"}` |
| `steer-interrupt` | `turn/steer` (answered), then `turn/interrupt` before the agent read it | `turn/completed` `interrupted`, and no `userMessage` for the line: Codex dropped it |

The temp repository of each run is `/tmp/pw-p5rec/<name>` (`/private/tmp/...` in the frames). The two worktree scenarios pass `sandboxPolicy` with `excludeSlashTmp: true` in `turn/start`, because the default `workspaceWrite` policy makes `/tmp` writable and the temp repository is under `/tmp`. A real workspace is not under `/tmp`, so this is the realistic case.

## Facts for the contract

### The wire

- JSON-RPC, one message for each line, and **no `"jsonrpc":"2.0"` field** in either direction. The agent accepted requests without it.
- The first request must be `initialize` with `clientInfo`. Its answer holds `userAgent`, `codexHome`, `platformFamily` and `platformOs`, and nothing about the account or the models. The recorder then sent the notification `initialized`. A run without it was not tried.
- Every notification of the agent that belongs to a thread has `emittedAtMs` at the top level, beside `method` and `params`. Requests and answers do not.
- The IDs of the agent's own requests start at 0 for each process. They are a different series from the IDs of the host.
- The process ends with status 0 when stdin closes, also in the middle of a turn that waits for an approval.

### Thread and turn

- `thread/start` takes `cwd`, `model`, `approvalPolicy` (`untrusted`, `on-request`, `never`, or a `granular` object) and `sandbox` (`read-only`, `workspace-write`, `danger-full-access`). Its answer holds the thread (`id`, `path` of the session file under `~/.codex/sessions/`, `cwd`, `cliVersion`, `gitInfo`) and the settings in force: `model`, `serviceTier`, `approvalPolicy`, `approvalsReviewer`, `sandbox` (the full policy object), `reasoningEffort`, `instructionSources`. A notification `thread/started` repeats the thread.
- A thread is written to the owner's `~/.codex/sessions/` at once (`ephemeral: false`). `thread/start` has an `ephemeral` field. It was not tried.
- `turn/start` takes `threadId` and `input` (a list: `text`, `image`, `localImage`, and more in the schema). It can change `model`, `effort`, `approvalPolicy`, `sandboxPolicy`, `cwd` and `serviceTier` "for this turn and subsequent turns". Its answer comes at once and holds the turn ID with the status `inProgress`.
- The order of a turn: `thread/status/changed` (`active`), `turn/started`, then for each item `item/started` and `item/completed`, with deltas between them, then `thread/status/changed` (`idle`) and `turn/completed`.
- Item types seen: `userMessage`, `reasoning`, `agentMessage`, `commandExecution`, `fileChange`. The schema has 19 types.
- An `agentMessage` has a `phase`: `commentary` for text before a tool call, `final_answer` for the answer. Its text streams in `item/agentMessage/delta`, and `item/completed` holds the whole text.
- A `reasoning` item was empty in every run (`summary: []`, `content: []`) with the effort `low`. No reasoning delta was seen.
- `turn/completed` holds `turn.status` (`completed`, `interrupted`, `failed`), `turn.error`, `durationMs`, and `items` with only the final answer (`itemsView: "summary"`).
- The start of the owner's MCP servers gives 17 to 27 `mcpServer/startupStatus/updated` notifications for each thread (`starting`, then `ready` or `failed`). Two of his servers failed with `reauthenticationRequired`. This did not stop a turn.

### Approval

- The agent sends a JSON-RPC **request**: `item/commandExecution/requestApproval` or `item/fileChange/requestApproval`, with `threadId`, `turnId` and `itemId`. The `item/started` of the same item comes just before it and holds the command or the patch. For a command the request also holds `command`, `cwd`, `commandActions`, `reason` (only when the agent asks to leave the sandbox), `proposedExecpolicyAmendment` and `availableDecisions`. The request for a file change holds no patch: the host must take it from the `fileChange` item with the same `itemId`.
- While it waits, `thread/status/changed` has `activeFlags: ["waitingOnApproval"]`.
- The host answers with `{"id": <the id of the request>, "result": {"decision": ...}}`. Decisions of the schema: `accept`, `acceptForSession`, `acceptWithExecpolicyAmendment` (commands only), `decline` (the turn goes on) and `cancel` (the turn is interrupted too).
- After the answer the agent sends `serverRequest/resolved` with the `requestId`, and `thread/status/changed` without the flag.
- After `accept` the item completes with the status `completed`. After `decline` it completes with the status `declined`, with no exit code.
- No time limit was seen: an unanswered request waited 158 s until the process was ended.
- `untrusted` asked for the `python3` command and for the patch. `on-request` did not ask for the patch inside the workspace, and asked only for the command that had to leave the sandbox.

### Interrupt

- `turn/interrupt` takes `threadId` and `turnId`. The answer is `{}`, 144 ms later in the recording.
- The turn then ends as every turn: `thread/status/changed` (`idle`) and `turn/completed`, with `turn.status` = `interrupted`, `error: null` and `items: []`.
- The message that was streaming gets **no `item/completed`**. The host must close the open item itself when the turn ends.
- The interrupted turn gets no `thread/tokenUsage/updated`. Its tokens are not reported.
- The thread stays usable in the same process. The next `turn/start` worked.

### Resume

- A new process, `initialize`, then `thread/resume` with only `threadId`. No path of the session file is needed.
- The answer has the same shape as the answer to `thread/start`, and `thread.turns` holds every earlier turn with all its items. The agent also sent `deprecationNotice`: "Full-history hydration is deprecated for paginated threads; use `excludeTurns: true`, then page with `thread/turns/list` and `thread/items/list`." The engine should send `excludeTurns: true`.
- `thread/resume` also sent `thread/goal/cleared`. It did not send `thread/started`.
- Turn IDs of the first process stay valid in the history. The next turn remembered the word.
- The second process had the same `-c` flags and the same folder as the first. What a resume does with another model or folder was not tried.

### Usage

- `thread/tokenUsage/updated` comes after **each model request**, not once for a turn. A turn with one tool call has two. It holds `tokenUsage.last` (this request), `tokenUsage.total` (the sum of the thread since it was loaded) and `modelContextWindow` (258400).
- Fields of each: `inputTokens`, `cachedInputTokens`, `cacheWriteInputTokens`, `outputTokens`, `reasoningOutputTokens`, `totalTokens`.
- **Item 18 of section 17 is confirmed.** `totalTokens` = `inputTokens` + `outputTokens` in every frame. Example of `deny`: input 35620 with 17536 cached, output 174 with 77 reasoning, total 35794. So `cachedInputTokens` is inside `inputTokens`, and `reasoningOutputTokens` is inside `outputTokens`.
- `cacheWriteInputTokens` is a field of this version, always 0 here. The table of section 21 says "Not reported" for `cacheWrite`.
- **`turn/completed` has no usage.** Section 21 names `turn.completed.usage` as a source frame: that is the format of `codex exec --json`, not of the app-server. The usage of a turn is the sum of the `last` values of its `thread/tokenUsage/updated` frames (they carry the `turnId`), or the difference of `total` between the end of two turns.
- After a resume, `total` starts again from 0 for the new process (20463 after the second turn of `resume`, which is that one request alone).
- No cost in any frame.
- A plain "pong" turn used 20425 input tokens: the instructions and the tools of the owner's setup. The second request of a turn read 17536 to 20224 of them from the cache.

### Limits

- `account/rateLimits/read` has no params and makes no model request. Its answer holds `rateLimits` (`limitId: "codex"`, `primary` and `secondary`, each with `usedPercent`, `windowDurationMins` and `resetsAt` in Unix seconds; `credits` with `hasCredits`, `unlimited`, `balance`; `planType`; `rateLimitReachedType`), then `rateLimitsByLimitId` with the same data under each limit ID, and `rateLimitResetCredits`.
- The window kind is not named: `primary` had `windowDurationMins` 300 (5 hours) and `secondary` 10080 (one week).
- `account/rateLimits/updated` comes with every `thread/tokenUsage/updated`, so after each model request. It holds only `rateLimits`, in the same shape. It also came once in the interrupted turn.
- `usedPercent` is a whole number. The eight threads of these recordings did not move it: 0 and 24 before and after.
- `account/read` gives `{"account":{"type":"chatgpt","email":...,"planType":"plus"},"requiresOpenaiAuth":true}`.
- `account/usage/read` gives the token count of each day of the account and a summary for its whole life. It is not in section 21.
- `model/list` gives each model with `supportedReasoningEfforts`, `defaultReasoningEffort`, `inputModalities`, `serviceTiers`, `hidden` and `isDefault`.

### Git and the sandbox

- **The trap of section 7.2 is real, and it is wider than a linked worktree.** Under `workspace-write`, `git commit` fails in a linked worktree (`.../repo/.git/worktrees/wt/index.lock: Operation not permitted`, the git folder is outside the workspace) and also in the main checkout (`.../repo/.git/index.lock: Operation not permitted`, Codex keeps `.git` read-only inside a writable workspace). `git add` fails the same way. Both are in `git-sandbox`, with no model in play.
- So every commit of a Codex chat needs one of: an approval (the agent asks with `item/commandExecution/requestApproval` and a `reason`, as in `commit-in-worktree`), a `sandboxPolicy` with the git folder in `writableRoots`, or `danger-full-access`. `writableRoots` was not tried.
- `command/exec` runs a command under a sandbox policy with no thread and no model. The writable workspace is the folder where the process started, not the `cwd` of the request.
- A plain file write in the workspace works with no approval under `on-request`.

## What differs from Claude Code

| | Claude Code (stream mode) | `codex app-server` |
|---|---|---|
| Wire | Its own line format, `type` on each line | JSON-RPC with no `jsonrpc` field. Requests in both directions |
| One process | One chat | Many threads. A thread ID is in every frame |
| History | `--resume` on the command line | `thread/resume` in the protocol. The history comes back in the answer |
| A prompt | A `user` line, no answer | `turn/start`, answered at once with a turn ID |
| End of a turn | `result` with usage and cost | `turn/completed` with a status, no usage, no cost |
| Approval | `control_request` `can_use_tool` with the tool input; the answer can change the input | A request for each item kind. The answer is one decision. The input cannot be changed |
| Deny | `deny` with a message for the model | `decline` (go on) or `cancel` (stop the turn). No message |
| Interrupt | `control_request` `interrupt`, then `result` `error_during_execution` | `turn/interrupt` with the turn ID, then `turn/completed` `interrupted` |
| Usage | Totals of the session in `result` | For each model request, with `last` and `total` |
| Limits | `rate_limit_event` on each request, `/usage` for all windows | `account/rateLimits/updated` on each request, `account/rateLimits/read` for all windows, with no model request |
| Model change | `control_request` `set_model` | `model` and `effort` in `turn/start` |
| Account in the handshake | Email, organization, plan | Nothing. `account/read` gives email and plan |
| Sandbox | None by default | On by default. `git commit` needs an approval |

## Usage and cost of these recordings

| Scenario | Model requests | Input tokens | Of them cached | Output tokens | Of them reasoning |
|---|---|---|---|---|---|
| `text` | 1 | 20425 | 0 | 5 | 0 |
| `command-approval` | 2 | 39557 | 19584 | 85 | 0 |
| `deny` | 2 | 35620 | 17536 | 174 | 77 |
| `file-change` | 2 | 39545 | 32384 | 98 | 17 |
| `interrupt` | 1 reported, 1 interrupted and not reported | 20521 | 20224 | 5 | 0 |
| `resume` | 2, one in each process | 40886 | 20224 | 12 | 0 |
| `commit-in-worktree` | 5 | 104071 | 82176 | 541 | 131 |
| `commit-in-worktree-unanswered` | 8 | 181775 | 153088 | 1238 | 409 |
| `limits`, `git-sandbox` | 0 | 0 | 0 | 0 | 0 |

In total 482400 input tokens (345216 of them from the cache) and 2158 output tokens of `gpt-5.6-luna` with the effort `low`, on the ChatGPT login. No money was charged: the credit balance and both limit percents (0 and 24) were the same before and after.

## Surprises

1. `turn/completed` has no usage (see Usage).
2. `git commit` fails under the sandbox in the main checkout too, not only in a linked worktree.
3. `availableDecisions` of a command request was `["accept", {"acceptWithExecpolicyAmendment": ...}, "cancel"]`. `decline` is not in that list, and the agent accepted it and went on with the turn.
4. An interrupted message gets no `item/completed`, and the interrupted request reports no tokens.
5. No `jsonrpc` field on the wire.
6. `thread/resume` returns the whole history by default and calls that deprecated in the same breath.
7. A thread is labelled `"source":"vscode"` whatever the client names itself.
8. The owner's `notify` program and MCP servers are part of every app-server thread. The recorder turned `notify` off with `-c notify=[]`. The MCP servers started (17 to 27 notifications for each thread), and one of them is his computer-use server.
9. `service_tier="default"` was accepted as a `-c` value, and the thread reports `serviceTier: "default"`. The owner's config has `priority`.
10. With the temp folder out of the sandbox (`excludeTmpdirEnvVar: true`, first run of `commit-in-worktree`), every `git` call took about 10 s and printed `xcodebuild` errors, because the `git` of Xcode could not write its cache. The second run kept the temp folder writable, and git was fast.

## Not run, not checked

- `thread/fork`, `thread/rollback`, `thread/revert`, `thread/compact/start`, `turn/steer`, images, `acceptForSession`, `cancel` as a decision, `item/tool/requestUserInput`, `item/permissions/requestApproval`.
- The start instruction: `thread/start` has `baseInstructions` and `developerInstructions`. Neither was tried (item 22 of section 17).
- A turn that ends with `failed`, and a rate limit that is reached.
- A second version of Codex.
- A run without the `initialized` notification.

## What these runs left on the Mac

Eight threads in `~/.codex/sessions/2026/11/12/`, each with a folder under `/private/tmp/pw-p5rec/` as its `cwd`. Their IDs are the `saved.thread` values of the result files. They show in the owner's Codex thread list until he deletes them.

## Message kinds

Every kind that is in the recordings, with its count over all scenarios and one example (cut at 330 characters). "host" is the recorder, "agent" is `codex app-server`.

### Requests of the host

- `account/rateLimits/read` (1): `{"id":2,"method":"account/rateLimits/read"}`
- `account/read` (1): `{"id":3,"method":"account/read","params":{}}`
- `account/usage/read` (1): `{"id":5,"method":"account/usage/read"}`
- `command/exec` (3): `{"id":2,"method":"command/exec","params":{"command":["/bin/sh","-c","echo probe > probe.txt && git add probe.txt && git commit -m probe"],"cwd":"/private/tmp/pw-p5rec/git-sandbox/wt","sandboxPolicy":{"type":"workspaceWrite","writableRoots":[],"networkAccess":false,"excludeSlashTmp":true,"excludeTmpdirEnvVar":false},"timeoutMs":3 …`
- `initialize` (12): `{"id":1,"method":"initialize","params":{"clientInfo":{"name":"bastion-recorder","title":"Bastion recorder","version":"0.1"}}}`
- `model/list` (1): `{"id":4,"method":"model/list","params":{"includeHidden":true}}`
- `thread/resume` (1): `{"id":2,"method":"thread/resume","params":{"threadId":"01a1d055-86c4-7cd2-a79a-39085b279759"}}`
- `thread/start` (8): `{"id":2,"method":"thread/start","params":{"cwd":"/private/tmp/pw-p5rec/command-approval","model":"gpt-5.6-luna","approvalPolicy":"untrusted","sandbox":"workspace-write"}}`
- `turn/interrupt` (1): `{"id":4,"method":"turn/interrupt","params":{"threadId":"01a1d055-374a-76b3-b2fb-ae36f39e015e","turnId":"01a1d055-418c-7b93-a076-a5e7360f49be"}}`
- `turn/start` (10): `{"id":3,"method":"turn/start","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","input":[{"type":"text","text":"Run this exact shell command and tell me its output in one short line: python3 -c 'print(6*7)'"}],"effort":"low"}}`

### Answers of the host

- `answer to item/commandExecution/requestApproval` (3): `{"id":0,"result":{"decision":"accept"}}`
- `answer to item/fileChange/requestApproval` (1): `{"id":0,"result":{"decision":"accept"}}`

### Notifications of the host

- `initialized` (12): `{"method":"initialized"}`

### Requests of the agent

- `item/commandExecution/requestApproval` (4): `{"method":"item/commandExecution/requestApproval","id":0,"params":{"kind":"command","threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turnId":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","itemId":"exec-08e11278-3858-4e12-9799-c5461d3b04b4","startedAtMs":1794496566867,"environmentId":"local","command":"/bin/zsh -lc \"python3 -c 'print …`
- `item/fileChange/requestApproval` (1): `{"method":"item/fileChange/requestApproval","id":0,"params":{"threadId":"01a1d055-0afe-7b73-a546-043c4d7cb47f","turnId":"01a1d055-1015-7353-9fbb-7bb76f91cca0","itemId":"exec-4334f472-e1e7-47bc-b252-b6c05725dd54","startedAtMs":1794496603869,"reason":null,"grantRoot":null}}`

### Answers of the agent

- `answer to account/rateLimits/read` (1): `{"id":2,"result":{"rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1794514529},"secondary":{"usedPercent":24,"windowDurationMins":10080,"resetsAt":1794690394},"credits":{"hasCredits":true,"unlimited":false,"balance":"49238.1237510000"},"individualLimit":null,"spendCo …`
- `answer to account/read` (1): `{"id":3,"result":{"account":{"type":"chatgpt","email":"owner@example.com","planType":"plus"},"requiresOpenaiAuth":true}}`
- `answer to account/usage/read` (1): `{"id":5,"result":{"summary":{"lifetimeTokens":17750037073,"peakDailyTokens":997319598,"longestRunningTurnSec":61058,"currentStreakDays":11,"longestStreakDays":59},"dailyUsageBuckets":[{"startDate":"2026-03-21","tokens":1168980},{"startDate":"2026-03-22","tokens":773008},{"startDate":"2026-04-01","tokens":3785083},{"startDate":"2 …`
- `answer to command/exec` (3): `{"id":2,"result":{"exitCode":128,"stdout":"","stderr":"fatal: Unable to create '/private/tmp/pw-p5rec/git-sandbox/repo/.git/worktrees/wt/index.lock': Operation not permitted\n"}}`
- `answer to initialize` (12): `{"id":1,"result":{"userAgent":"bastion-recorder/0.153.4 (Mac OS 26.6.2; arm64) unknown (bastion-recorder; 0.1)","codexHome":"/Users/owner/.codex","platformFamily":"unix","platformOs":"macos"}}`
- `answer to model/list` (1): `{"id":4,"result":{"data":[{"id":"gpt-6-astra","model":"gpt-6-astra","upgrade":null,"upgradeInfo":null,"availabilityNux":null,"displayName":"GPT-6-Astra","description":"Frontier intelligence for the most demanding work.","modelSpecialty":null,"hidden":false,"supportedReasoningEfforts":[{"reasoningEffort":"low","description":"Fast …`
- `answer to thread/resume` (1): `{"id":2,"result":{"thread":{"id":"01a1d055-86c4-7cd2-a79a-39085b279759","extra":null,"sessionId":"01a1d055-86c4-7cd2-a79a-39085b279759","forkedFromId":null,"parentThreadId":null,"preview":"Remember this word: marmalade. Reply with only: ok","ephemeral":false,"section":null,"sectionEnteredAt":null,"projectId":null,"historyMode":" …`
- `answer to thread/start` (8): `{"id":2,"result":{"thread":{"id":"01a1d054-773c-71d2-9fad-17054dae17a3","extra":null,"sessionId":"01a1d054-773c-71d2-9fad-17054dae17a3","forkedFromId":null,"parentThreadId":null,"preview":"","ephemeral":false,"section":null,"sectionEnteredAt":null,"projectId":null,"historyMode":"paginated","modelProvider":"openai","model":"gpt-5 …`
- `answer to turn/interrupt` (1): `{"id":4,"result":{}}`
- `answer to turn/start` (10): `{"id":3,"result":{"turn":{"id":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","items":[],"itemsView":"notLoaded","status":"inProgress","error":null,"startedAt":null,"completedAt":null,"durationMs":null}}}`

### Notifications of the agent

- `account/rateLimits/updated` (24): `{"method":"account/rateLimits/updated","params":{"rateLimits":{"limitId":"codex","limitName":null,"primary":{"usedPercent":0,"windowDurationMins":300,"resetsAt":1794514545},"secondary":{"usedPercent":24,"windowDurationMins":10080,"resetsAt":1794690394},"credits":{"hasCredits":true,"unlimited":false,"balance":"49238.1237510000"}, …`
- `deprecationNotice` (1): `{"method":"deprecationNotice","params":{"summary":"Full-history hydration is deprecated for paginated threads; use 'excludeTurns: true', then page with 'thread/turns/list' and 'thread/items/list'.","details":null},"emittedAtMs":1794496637169}`
- `item/agentMessage/delta` (276): `{"method":"item/agentMessage/delta","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turnId":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","itemId":"msg_0f7988b2c0d5601d016af5d835318487d280f732be7a99af29","delta":"I"},"emittedAtMs":1794496565214}`
- `item/commandExecution/outputDelta` (56): `{"method":"item/commandExecution/outputDelta","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turnId":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","itemId":"exec-08e11278-3858-4e12-9799-c5461d3b04b4","delta":"42\n"},"emittedAtMs":1794496567302}`
- `item/completed (agentMessage)` (16): `{"method":"item/completed","params":{"item":{"type":"agentMessage","id":"msg_0f7988b2c0d5601d016af5d835318487d280f732be7a99af29","text":"I’m running the exact command now.","phase":"commentary","memoryCitation":null,"delivery":null,"questions":null},"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turnId":"01a1d054-7d18-7e50-b …`
- `item/completed (commandExecution)` (10): `{"method":"item/completed","params":{"item":{"type":"commandExecution","id":"exec-08e11278-3858-4e12-9799-c5461d3b04b4","pluginId":null,"scriptPath":null,"command":"/bin/zsh -lc \"python3 -c 'print(6*7)'\"","cwd":"/private/tmp/pw-p5rec/command-approval","processId":"55252","source":"unifiedExecStartup","status":"completed","comm …`
- `item/completed (fileChange)` (4): `{"method":"item/completed","params":{"item":{"type":"fileChange","id":"exec-473d8a98-5887-42c5-b816-160c05104644","changes":[{"path":"/private/tmp/pw-p5rec/commit-in-worktree/wt/note.txt","kind":{"type":"add"},"diff":"worktree commit test\n"}],"status":"completed"},"threadId":"01a1d055-d514-75f0-9dd1-606ed619332a","turnId":"01a1 …`
- `item/completed (reasoning)` (16): `{"method":"item/completed","params":{"item":{"type":"reasoning","id":"rs_0ee12e4d0df4463d016af5d88f578487d2aeeb768bbd9933ba","summary":[],"content":[]},"threadId":"01a1d055-d514-75f0-9dd1-606ed619332a","turnId":"01a1d055-de14-7d91-bb4f-0bea0bba674e","completedAtMs":1794496655345},"emittedAtMs":1794496655409}`
- `item/completed (userMessage)` (10): `{"method":"item/completed","params":{"item":{"type":"userMessage","id":"01a1d054-8bb8-7c82-bc68-313dc237ef27","clientId":null,"content":[{"type":"text","text":"Run this exact shell command and tell me its output in one short line: python3 -c 'print(6*7)'","text_elements":[]}]},"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","t …`
- `item/started (agentMessage)` (17): `{"method":"item/started","params":{"item":{"type":"agentMessage","id":"msg_0f7988b2c0d5601d016af5d835318487d280f732be7a99af29","text":"","phase":"commentary","memoryCitation":null,"delivery":null,"questions":null},"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turnId":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","startedAtMs":1794 …`
- `item/started (commandExecution)` (11): `{"method":"item/started","params":{"item":{"type":"commandExecution","id":"exec-08e11278-3858-4e12-9799-c5461d3b04b4","pluginId":null,"scriptPath":null,"command":"/bin/zsh -lc \"python3 -c 'print(6*7)'\"","cwd":"/private/tmp/pw-p5rec/command-approval","processId":null,"source":"agent","status":"inProgress","commandActions":[{"ty …`
- `item/started (fileChange)` (4): `{"method":"item/started","params":{"item":{"type":"fileChange","id":"exec-473d8a98-5887-42c5-b816-160c05104644","changes":[{"path":"/private/tmp/pw-p5rec/commit-in-worktree/wt/note.txt","kind":{"type":"add"},"diff":"worktree commit test\n"}],"status":"inProgress"},"threadId":"01a1d055-d514-75f0-9dd1-606ed619332a","turnId":"01a1d …`
- `item/started (reasoning)` (16): `{"method":"item/started","params":{"item":{"type":"reasoning","id":"rs_0ee12e4d0df4463d016af5d88f578487d2aeeb768bbd9933ba","summary":[],"content":[]},"threadId":"01a1d055-d514-75f0-9dd1-606ed619332a","turnId":"01a1d055-de14-7d91-bb4f-0bea0bba674e","startedAtMs":1794496655344},"emittedAtMs":1794496655345}`
- `item/started (userMessage)` (10): `{"method":"item/started","params":{"item":{"type":"userMessage","id":"01a1d054-8bb8-7c82-bc68-313dc237ef27","clientId":null,"content":[{"type":"text","text":"Run this exact shell command and tell me its output in one short line: python3 -c 'print(6*7)'","text_elements":[]}]},"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","tur …`
- `mcpServer/startupStatus/updated` (176): `{"method":"mcpServer/startupStatus/updated","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","name":"node_repl","status":"starting","error":null,"failureReason":null},"emittedAtMs":1794496560397}`
- `remoteControl/status/changed` (12): `{"method":"remoteControl/status/changed","params":{"status":"disabled","serverName":"owner-mac.local","installationId":"00000000-0000-0000-0000-000000000000","environmentId":null},"emittedAtMs":1794496558839}`
- `serverRequest/resolved` (4): `{"method":"serverRequest/resolved","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","requestId":0},"emittedAtMs":1794496566888}`
- `thread/goal/cleared` (1): `{"method":"thread/goal/cleared","params":{"threadId":"01a1d055-86c4-7cd2-a79a-39085b279759"},"emittedAtMs":1794496639922}`
- `thread/started` (8): `{"method":"thread/started","params":{"thread":{"id":"01a1d054-773c-71d2-9fad-17054dae17a3","extra":null,"sessionId":"01a1d054-773c-71d2-9fad-17054dae17a3","forkedFromId":null,"parentThreadId":null,"preview":"","ephemeral":false,"section":null,"sectionEnteredAt":null,"projectId":null,"historyMode":"paginated","modelProvider":"ope …`
- `thread/status/changed` (29): `{"method":"thread/status/changed","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","status":{"type":"active","activeFlags":[]}},"emittedAtMs":1794496561094}`
- `thread/tokenUsage/updated` (23): `{"method":"thread/tokenUsage/updated","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turnId":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","tokenUsage":{"total":{"totalTokens":19806,"inputTokens":19726,"cachedInputTokens":0,"cacheWriteInputTokens":0,"outputTokens":80,"reasoningOutputTokens":0},"last":{"totalTokens":19806, …`
- `turn/completed` (9): `{"method":"turn/completed","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turn":{"id":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","items":[{"type":"agentMessage","id":"msg_0f7988b2c0d5601d016af5d838463887d284bf951a6da07c82","text":"42","phase":"final_answer","memoryCitation":null,"delivery":null,"questions":null}],"item …`
- `turn/diff/updated` (19): `{"method":"turn/diff/updated","params":{"threadId":"01a1d055-d514-75f0-9dd1-606ed619332a","turnId":"01a1d055-de14-7d91-bb4f-0bea0bba674e","diff":"diff --git a/note.txt b/note.txt\nnew file mode 100644\nindex 0000000000000000000000000000000000000000..cb0bef4620ce1fdea16af005b507ce5b08507d0e\n--- /dev/null\n+++ b/note.txt\n@@ -0,0 …`
- `turn/started` (10): `{"method":"turn/started","params":{"threadId":"01a1d054-773c-71d2-9fad-17054dae17a3","turn":{"id":"01a1d054-7d18-7e50-ba3a-4a39f95c32aa","items":[],"itemsView":"notLoaded","status":"inProgress","error":null,"startedAt":1794496560,"completedAt":null,"durationMs":null}},"emittedAtMs":1794496561094}`

## Second set (12 Nov 2026, for the second version of CONTRACTS-5.md)

Three more scenarios, four model turns, the same version, model and effort. The repository of each run was under the home folder, outside `/tmp` and `$TMPDIR`, and is removed. `tests/codex-stream/hub_stand_in.py` stands in for `bastion mcp`: a stdio MCP server named `bastion` with the tool `workspace_info` and the replies of the hub. Each scenario ran once and to its end.

| Scenario | What the host did | What happened |
|---|---|---|
| `profile-commit` | A linked worktree. The named permission profile `bastion` as `-c` flags (`permissions.bastion.filesystem=…`, `permissions.bastion.network.enabled=false`, `default_permissions="bastion"`), no `sandbox` and no `sandboxPolicy`, `features.multi_agent=false`, `developerInstructions` in `thread/start`. A turn that commits, then tries seven writes. Every approval would be declined | `git add` and `git commit` ended with exit 0 and **no request for approval came**. The agent reported exit 1 for the writes to `<common>/hooks/x`, `<common>/config`, `<gitdir>/commondir`, `<gitdir>/config.worktree` and `mkdir <gitdir>/hooks`, exit 128 for `git update-ref refs/bastion/cp/ws/1 HEAD` (`<common>/refs/bastion` was read-only in the profile), and exit 0 for `git update-ref refs/heads/main HEAD`. The shell check of the host agrees with each (`shell` in the result file). The agent said the code word of `developerInstructions` |
| `hub-resume` | Process 1: the hub entry as `-c mcp_servers.bastion…` flags; a turn asked for `workspace_info` and for one call of the owner's server `node_repl`. Process 2: `thread/resume` with `excludeTurns: true`, `cwd`, `model`, `approvalPolicy`, `developerInstructions`, then one turn | The stand-in was not ready in time in process 1 ("MCP client for `bastion` timed out after 30 seconds", while nine other servers started): the agent called `list_mcp_resources` on it, which failed. **`node_repl` `js` ran with no approval and no elicitation** (its item has `readOnlyHint: true`). Process 2: the answer to `thread/resume` has `turns: []`, and the turn knew the result of the first turn and the code word |
| `hub` | The owner's servers turned off (`features.apps=false`, `features.plugins=false`, `mcp_servers.<name>.enabled=false` for each of the seven names that `mcpServerStatus/list` gave); the host waited for the start notification `ready` of `bastion`, then one turn | Only `bastion` started. The call is an `mcpToolCall` item (`server` `bastion`, `tool` `workspace_info`, `arguments` `{}`). **Before it ran, the agent sent the request `mcpServer/elicitation/request`** (`mode` `form`, `serverName`, `message` "Allow the bastion MCP server to run tool \"workspace_info\"?", `_meta.codex_approval_kind` `mcp_tool_call`, `_meta.persist` `["session","always"]`, `_meta.tool_params`, no `itemId`). The answer `{"action":"accept","content":{}}` ran it. The item completed with `result.content` |

More facts of these runs:

- The answer to `thread/start` under the profile has `activePermissionProfile: {"id":"bastion","extends":null}`, and its `sandbox` shows the profile as a `workspaceWrite` policy with `excludeSlashTmp: true`.
- `multiAgentMode` of that answer was `explicitRequestOnly` with `features.multi_agent=false` too: the flag does not change the field. No second thread came in any run.
- In `profile-commit` the model made 11 requests, and only four commands have an `item/started` and an `item/completed` (the three that worked, and `update-ref` of `main`). **The six commands that the profile refused have no item at all** in the frames. Why is not known.
- With no model and no cost (`ephemeral: true`, no turn): `mcpServerStatus/list` answers in a process with no thread. With `features.apps=false` and `features.plugins=false` it lists only the servers of `config.toml`. A `-c mcp_servers."name".enabled=false` with a quoted name ends the process; a bare name works. `enabled=false` for a name that has no entry ends the process too.
- Usage: `profile-commit` 243,997 input tokens (219,264 cached) and 1,182 output; `hub-resume` 215,238 (184,320) and 754, then 29,856 (29,568) and 8; `hub` 49,782 (32,640) and 130. The 5-hour percent went from 0 to 1, the weekly one stayed at 24.
- Left on the Mac: three threads in `~/.codex/sessions/2026/11/12/` (the `saved.thread` values), and two ephemeral threads of the checks with no model.

## Third set (12 Nov 2026, for the third version of CONTRACTS-5.md)

No model turn. One scenario, `config-read`: a process with a scratch `CODEX_HOME` (a `config.toml` with the two MCP servers `plain` and `a.b`, no login), no thread, and the request `config/read` with `includeLayers: false`. The answer holds `result.config.mcp_servers` with both names as its keys. No program of a server ran (the result file lists the work folder: no marker), and the owner's own `config.toml` did not change (its checksum before and after).

Checked the same way, with no recording kept (a scratch `CODEX_HOME`, an ephemeral thread, a marker file for each planted server):

- **Which project config files Codex reads.** A thread that starts in a linked worktree read `<worktree>/.codex/config.toml` and started its server. It did not read the file of a subfolder, of the main folder of the repository, of the folder above the worktree, or of the folder above that. A thread that starts in a subfolder read both the file of the subfolder and the one of the worktree root.
- A project file with `default_permissions`, `approval_policy` and `notify` did not change the profile or the approval policy that the `-c` flags set (`activePermissionProfile: {"id":"bastion"}`, `on-request`).
- `config/read` with a `cwd` before any thread did not show the servers of the project file (the project is not trusted yet), and `hooks/list` for that folder gave an empty list.
- **`thread/start` writes a trust line**: after one thread, `config.toml` of the scratch home held `[projects."<main folder of the repository>"] trust_level = "trusted"`. A recording that starts a thread with the owner's real config folder leaves such a line in his file: the second set did, and the lead removed them.

`tests/codex-stream/replay_agent.py` has a new flag, `--hub-ready`: it prints one start notification `ready` of the MCP server `bastion` after the thread answer when the recording holds none before its first turn. It is for a host that waits for the hub entry (CONTRACTS-5.md 5.2 step 4), and it is the only frame that is not of a recording.

## Fourth set (12 Nov 2026, for the fourth version of CONTRACTS-5.md)

No model turn. One more scenario with a scratch `CODEX_HOME` and no thread, `config-read-two`: as `config-read`, with two servers whose names a `-c` flag can hold (`alpha`, `beta-2`). It is the side-process answer for the rows of test 11 that do not test a name that cannot be turned off; `config-read` (`a.b`, `plain`) is for the row that does.

`tests/codex-stream/replay_agent.py` has one more flag, `--only-hub`: it drops the start notifications of every MCP server other than `bastion`. The recordings of the first two sets were made with the owner's servers on, and a host that turns them off stops a process that shows one (CONTRACTS-5.md 5.8 rule 5).

Run on the host for this version, with no agent at all (git 2.54.0):

- The command sequence of a checkpoint and of a restore against a nested repository with `core.fsmonitor`, staged as a gitlink in the owner's index and changed after that. A plain `git status` and a plain `git add -u` on a hard link of the index ran the planted program. With `git add -u -- . ':(exclude)sub'`, and for every other command of the sequence, it did not run (the list is in CONTRACTS-5.md section 16 rule 6).
- A rehash of only the objects of one commit (`git rev-list --objects --no-walk`, `git cat-file --batch`, the ID computed again): 50,502 objects and 25 MB in 0.5 seconds; a blob forged inside a pack is found; a junk file under `refs/heads` changes nothing.
- Which project config files OpenCode reads (`opencode debug config` in a scratch worktree, the owner's config unchanged): `opencode.json`, `opencode.jsonc`, `.opencode/opencode.json` and `.opencode/opencode.jsonc` of the start folder and of each folder up to the root of the worktree. Not `.opencode/config.json`, not the main folder of the repository, not a folder above. The command wrote a `.gitignore` into `.opencode/`.

## Fifth set (16 Nov 2026, the recordings of CONTRACTS-5.md section 25, card E63)

Recorded by the lead with `record.py` and the scenarios of the same names, codex 0.153.4 (`gpt-5.6-luna`, effort low) and opencode 1.18.28 (`opencode/deepseek-v4.1-flash-free`), each in a folder under the home folder, removed after; scrubbed with `scrub.py`.
- `picture` (Codex): a `localImage` of a 16x16 red PNG and a text block; the answer "Red". The image path is sent as written.
- `multi-agent` (Codex, `-c features.multi_agent=true`): the turn holds a `collabAgentToolCall` (`spawnAgent`), a second thread whose items (a `commandExecution` that reads `README.md`, an `agentMessage`) come with that thread's ID, then a second `collabAgentToolCall` and the answer. `turn/completed` of the child thread comes before the parent's: a reader must end the turn on the thread of the chat only.
- `hub-readonly` (Codex, the stand-in with `--read-only`: `workspace_info` carries `annotations.readOnlyHint: true`): the `mcpToolCall` ran with **no** `mcpServer/elicitation/request`. Codex asks no question for a tool that says it only reads. Recorded in CONTRACTS-5.md section 23.
- `picture` (OpenCode, in `../opencode-acp/`): `promptCapabilities.image` is `true` in the answer to `initialize`; an `image` block with `mimeType` and base64 `data`; the answer "Red".
- Each run that started a Codex thread with the owner's config wrote a trust line for its folder into `~/.codex/config.toml` (as in the second set).
