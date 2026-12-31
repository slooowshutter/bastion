# Inside Tilly

[Full Conductor teardown](CONDUCTOR.md) · [Bastion findings](BASTION.md) · [Offline prompt and tool explorer](evidence/explorer.html)

**A Conductor is a persistent chat that manages other chats.** On this Mac, Tilly runs Codex with `gpt-6.3-astra` and `xhigh` effort. The app gives that chat a role, changes which tools it can call, records who owns each worker, and delivers results back into the chat. The model decides what to do next. The app keeps track of work between model turns.

This covers Conductor for Mac **0.107.0**, examined December 19, 2026. The [launch announcement](https://www.conductor.build/changelog/0.107.0-introducing-conductors) describes the user experience. The details below come from the installed release, Tilly's local configuration, and a read-only check of session metadata and Conductor's injected text. Timings are from one run. No new manager or worker was launched for this investigation.

## What happens when you send a message

Suppose you ask Tilly why search is slow, then ask for a fix. These are illustrative requests.

1. **Tilly receives your message.** Its prompt tells it to call `UpdateUser` first. A call with just `status` can make the sidebar say “Tilly is investigating search” without adding a chat bubble.
2. **For the investigation**, Tilly looks up repository paths with `ListRepositories`, then calls `CreateSession`. The worker gets a fresh context window in Tilly's plain folder and a task brief written by Tilly. It needs paths, constraints and a definition of success because it does not automatically inherit Tilly's conversation. Its read-only role forbids changes to repositories. It can still produce evidence in `.context`.
3. **For code changes**, the prompt directs Tilly to `CreateWorkspace` with a repository ID and first session. The app returns an initializing workspace, prepares a Git worktree and branch, runs setup, then delivers the message. The editing role has different Git and reporting duties. A change in scope from reading to editing calls for a writable workspace. An ordinary follow-up about an existing task can go to its worker with `SendSessionMessage`, which steers by default or queues with `mode: "queue"`. See [Conductor's workspace model](https://www.conductor.build/docs/concepts/parallel-agents).
4. **The worker reports to Tilly.** The worker calls `ReportToConductor` once at the end of a working turn. The report is a self-contained Markdown message, optionally with screenshots or artifacts, ending in a Git state. A worker's ordinary final text does not automatically become Tilly's answer.
5. **Tilly decides what to surface.** It can message the worker again, launch dependent work, raise an `AskDecision` card, or answer with `UpdateUser`. The Conductor view shows selected output. The underlying event history contains more than the visible conversation.

The prompt calls for one worker per primary request. It asks the manager to start independent work on its own, delay dependent work until prerequisites finish, and keep working while a decision is open. Those are model instructions. There is no evidence here of a fixed task graph that the app executes for every request.

## The actual prompts

The extracted local files are [manager](evidence/tilly/manager.txt), [read-only worker](evidence/tilly/worker-read.txt) and [editing worker](evidence/tilly/worker-edit.txt). The [extractor](extract.py) reconstructs them from the installed app. They contain Conductor's role instructions. The agent provider's private internals and the rest of the conversation are outside that scope.

| Role | Characters | Evidence |
|---|---:|---|
| Manager | 5,695 | Exact match to the static portion of Tilly's initial role block |
| Read-only worker | 1,316 | Exact match to each of two recorded worker role blocks |
| Editing worker | 2,015 | Reconstructed from the runtime and checked against its string constants. No editing run tested |

The manager text opens with “You are a Conductor. You run each of the user's requests as a worker, a chat you start on this Mac, and own it to the end.” It explicitly tells the manager to leave commands and code edits to workers.

**Where the text goes.** In [Tilly’s first Conductor input](evidence/tilly/tilly-first-input.txt) (home path and ID redacted), the app put three `<system_instruction>` blocks in a **user-role message**. The first described the workspace, the second covered artifacts, and the third contained the manager instructions plus a generated `# CONDUCTORS.md` section. The tag name alone does not establish provider-level system-message priority. Later input can carry ordinary requests, reports and automatic signals. The runtime contains refresh text for compaction, a changed guideline and a worker released from management.

**What makes Tilly personal.** The renderer randomly suggests names from a list that includes Tilly. The app stores the name, avatar, manager session ID, optional guideline and worker model selection separately. Tilly had no custom guideline. Its generated roster entry looked like this with the identifier removed.

```xml
<conductor name="Tilly" appUrl="conductor://conductor?id={id}" you="true">
No guideline.
</conductor>
```

The roster tells the manager to put the built-in role first, its own guideline next, and treat peers' guidelines as descriptions. The data comes from app records. I found no physical `CONDUCTORS.md` in Tilly's folder. With a default greeting, an onboarding signal prescribes two message-only calls, “Hi, I'm Tilly!” and “What should we work on?” The app also has a guideline-based greeting and a no-greeting path.

**Models are separate choices.** Tilly's worker list held one entry, `{"type":"default"}`. Both observed workers used Codex with the same model and effort as Tilly. The runtime allows up to three worker model entries and includes instructions for picking among them. Three is a configuration limit on model choices. It says nothing about the maximum number of concurrent chats.

## A real handoff

Selected completed `conductor_app` calls for Tilly and its first observed worker, relative to the worker's creation. Times are rounded from local event receipt times. The task, messages, tool outputs and identifiers are omitted.

| Elapsed | Caller | Observed event |
|---:|---|---|
| 0 s | Tilly | `CreateSession` with session ID, message ID, title and message |
| 3 s | Tilly | `UpdateUser` with message, status and worker IDs |
| 30 s | Tilly | `ListSessionMessages` targeting that worker |
| 51 s | Tilly | `SendSessionMessage` to the same worker |
| 285 s | Worker | `PublishArtifact` |
| 309 s | Worker | `ReportToConductor` ending in `Git: read-only, no changes` |
| 316 s | Tilly | `UpdateUser` with priority P1 and worker IDs |

**The most revealing discrepancy** is the 30-second call. The prompt says “Never poll a worker or read its chat with ListSessionMessages.” The tool was available and Tilly successfully called it repeatedly on this worker. The app does remove `WaitForSessions` from the observed manager tool list. These are two different levels of control. An instruction can discourage an action while the tool server still permits it.

## Which tools exist

The [manager snapshot](evidence/tilly/manager-tools.json) lists **58** tools. The [worker snapshot](evidence/tilly/worker-tools.json) lists **50**. They share **48**. These snapshots cover the built-in `conductor_app` MCP server only. The app abbreviates long descriptions. Other servers and the harness's own tools are separate. [Conductor's MCP documentation](https://www.conductor.build/docs/reference/mcp) describes discovery and the status view.

| Available on the manager only in this comparison | Main inputs and effect |
|---|---|
| `UpdateUser` | Optional `message`, `status`, `priority`, `sessionIds`, `userMessageIndex`, `replyTo`. Sets or clears status and can add a visible message. |
| `TagMessages` | `target` is `latestUserMessage` or an index object. Assign or remove `sessionIds` to correct message grouping. |
| `SetGuideline` | `guideline` replaces the whole saved Markdown guideline. The advertised size is 2,000 characters. |
| `AskDecision` | `askId`, `key`, `question`, 2–6 options with IDs and labels. Can add context, media, recommendation, priority, worker IDs, free text and multiple choice. Returns immediately. |
| `ListDecisions` | Filter by state and optionally include other Conductors' decisions. Defaults to open and supports pagination. |
| `WithdrawDecision` | Close an obsolete question by `id` with a `reason`. Ownership is checked. |
| `SuggestAction` | `action` shows UI for adding a folder, cloning, connecting GitHub or MCP, creating a Conductor or changing the manager model. |
| `CreateConductor` | `conductorId`, `name`, optional `guideline` and `brief`. Starts a peer with its own chat when requested. |
| `AdoptWorkspace` | `workspaceId` transfers eligible chats. The most recently active newly adopted chat is asked for a briefing. Nested chats may be excluded. |
| `GetSystemStatus` | Reports CPU load, memory pressure, free disk space and running sessions by repository. Advisory. |

The worker-only pair in this comparison is `ReportToConductor({messageId, report})` and `WaitForSessions({ids, …})`. The first delivers a result. The second waits for sessions to settle. It is also available to ordinary workspace chats.

Shared tools include `WhoAmI`, `ListRepositories`, `ListModels`, `CreateSession`, `CreateWorkspace`, `SendSessionMessage`, `ListSessionMessages`, `GetSessionHealth`, `ResumeSession`, `CancelSessions`, `SetWorkspaceStatus` and artifact controls. The renderer defines special manager descriptions for the two creation tools, with guidance for associating the new worker with the user's request.

The [static registry](evidence/tilly/tools.json) has **67 method/name pairs**. It includes 13 browser and simulator entries absent from both live lists. Six live tools for diffs, comments, terminal output and repository settings are outside this registry. That leaves 54 overlapping names and 60 distinct live names. The static list alone would give a misleading picture of what Tilly can call.

## Messages, decisions and state

**What you see.** `UpdateUser` priorities are P2 for a short ordinary reply (default, 200 characters), P1 for requested findings (600), and P0 for a blocker needing attention (200, notification and sound). These are advertised message budgets. The code normalizes links and excludes embedded images and artifacts when counting. The status field has a separate 60-character budget. The chat-state reducer tracks pending tool calls and matches tool results by ID before setting an urgent message. The UI can rebuild this state from the event log.

**Who owns what.** The manager runs in a plain folder at `~/conductor/conductors/<id>/`. A worker may share that folder or have a separate worktree. Ownership is recorded separately from the creator, so an existing workspace can be adopted. Associating a worker with one of your messages is also separate from messaging that worker. If there are several unassigned requests in a turn, the app can require a specific `userMessageIndex`. A follow-up sent with `SendSessionMessage` alone does not file the user's message.

**What wakes the manager.** A report arrives as a message identifying the worker, with content wrapped in `<worker_report>`. The runtime also records the worker's end-of-turn key as already delivered. A later ordinary end event with that key cannot create a second missing-report alert. If a cross-chat worker turn ends without reporting and has no undelivered requests, the app can instead wake Tilly with instructions to ask for a report. This is an explicit fallback for a model that forgets a tool call.

| Event | Behavior in this build |
|---|---|
| Worker fails, needs permission, user input or plan approval, or hits a usage limit | Can generate a waking signal for work sent from another chat |
| User answers or dismisses a decision | The app records the resolution and can deliver a waking signal. Identical retries are deduplicated. A changed question under the same open key supersedes the old one. |
| Linked code review opens, checks pass or fail, a review changes, or the change merges or closes | Records a non-waking signal. It can travel with a later batch. The editing worker is told to stay on pending checks and report if the wait would exceed about 30 minutes. |
| Idle worker with undelivered mail, cancellation stalled, workspace initializing, working without new events | The “Shepherd” check uses 3, 2, 10 and 30 minutes respectively. It can send advice to Tilly. The same condition gets a new key after another hour. These are thresholds, not promises of exact delivery time. |
| Context compaction while working | Special steering path refreshes instructions. The app can also flag interrupted work on restart or after Mac sleep. |

The signal table has a unique `(conductor_id, key)` pair. The batcher reuses an in-flight message ID or assigns one to pending rows, groups their text under an automatic-signal heading, and marks delivery. An eligible idle or waiting manager can receive a queued batch when its inbox is clear and unpaused. If a waking signal has waited ten minutes, eligible sessions can be steered. A manager can therefore be idle between turns. The database and host do the waiting.

**Git is part of the protocol.** The editing worker is told to check Git, set workspace status and report once. It identifies the least-shipped state, such as uncommitted changes even if a review already exists. A linked code review drives derived status. Otherwise the worker leaves the workspace in progress and Tilly decides when it is done, deliberately deferred or canceled. The manager prompt defaults to asking workers to commit, push and open a pull request unless uncommitted changes were requested. The worker prompt permits merging only when instructed. These are instructions in the examined build, not a guarantee of execution.

### SQLite records behind the feature

Database location on this Mac is `~/Library/Application Support/com.conductor.app/conductor.db`. The following is a map of the relevant fields, not a complete schema.

| Record | Purpose |
|---|---|
| `local_conductors` | Identity, manager `session_id`, avatar, guideline, worker loadout, onboarding flag |
| `local_conductor_worker_loadouts` and `local_conductor_worker_loadout_models` | Ordered worker model configuration |
| `sessions` | Worker `conductor_id`, creator session/turn/message IDs, workspace, model, status and manager `conductor_chat_state` |
| `workspaces` | Folder or checkout, parent workspace, lifecycle and status |
| `local_conductor_message_workers` | Links manager messages to workers with source and removal timestamp |
| `local_conductor_decisions`, `local_conductor_decision_options`, `local_conductor_decision_workers` | Open cards, answer choices, resolutions, media and affected workers |
| `local_conductor_signals` | Event key, optional text, wake flag, worker, message ID and delivery time |
| `session_events`, `session_messages_inbox`, `session_message_inbox_state`, `session_state` | Event history, pending deliveries, paused queues and live metadata including MCP tools |

## How to build the smallest equivalent

This is a design sketch, separate from the recovered prompts. Use one persistent manager conversation, independent worker conversations, a way to start a checkout, a tool dispatcher, and a durable event queue. A minimal implementation can expose six tools first.

```text
on user request:
    resume manager with its role, saved guideline and the request
    manager calls UpdateUser(status)
    manager calls CreateSession(brief) or CreateWorkspace(repo, brief)
    save worker.owner, creator and request link
    manager calls UpdateUser(message, worker IDs)
    allow manager turn to end

on worker ReportToConductor(message ID, report):
    deliver a report message to the owner, deduplicated by message ID
    record the worker turn as reported
    resume manager with the report
    manager calls SendSessionMessage for follow-up,
        AskDecision for a user choice, or UpdateUser for the answer

on decision answer or missing report:
    insert signal with a unique event key
    deliver pending signals to the manager when eligible
```

Give creation and delivery calls stable IDs across retries. Persist both the worker relationship and the message it answers. Keep the user-visible feed separate from raw model output. For any rule that must always hold, enforce it at tool dispatch or in the execution environment. The observed transcript reads show why relying on the prompt alone is insufficient.

## Reproducing the findings

Run from the extracted [original archive](archives/conductor-bastion.zip) on the examined Mac with Python 3.9 or newer.

```sh
python3 extract.py
python3 extract.py --live Tilly --out .context/tmp/live-check
```

The first command only reads the installed bundle and writes the three role files and registry under `.context/tilly`. It parses literal strings without executing application code. The second also queries the named manager and its most recent worker with available MCP metadata, using SQLite read-only mode. It exports only built-in tool names and abbreviated descriptions. It needs both catalogs to be present. The app can clear them when sessions stop. Neither command reads conversation text. The one-time comparison with recorded role blocks and event timings is separate.

**Source locations** below are byte offsets in `/Applications/Conductor.app/Contents/Resources/bin/.internal/conductor-runtime` on this installation. Offsets and bundled variable names can change with releases.

| Offset | Landmark |
|---:|---|
| 174,746,053 | Prompt constants, followed by `pme`, `Sme`, `_me` |
| 175,165,665 | Chat-state reduction for `UpdateUser` |
| 175,281,472 | Worker turn keys, outcomes and wake modes |
| 175,290,724 | `localConductors.recordWorkerReport` |
| 175,291,779 | `localConductors.claimSignalBatches` |
| 175,301,705 | Conductor, worker or ordinary session classification |
| 175,306,097 | `localConductors.create` registration |
| 175,307,436 | `conductorMcp.readSession` |
| 175,464,608 | `localConductors.writeMessageWorkers` |
| 175,477,386 | `localConductors.askDecision` |
| 175,504,069 | `localConductors.check` and nearby watchdog thresholds |
| 175,517,519 | `localConductors.moveWorkspaceToConductor` |

The frontend chunk `frontend/assets/renderApp-nY1kYv4b.js` in `Resources/app.asar` contains the name picker, tool registry, input shapes and descriptions. The `ProviderModelsAPI` chunk contains the local creation, update, message assignment, workspace move and decision routes. The extraction targets this build. Other hosts, settings and releases may change the tool lists or how prompts are delivered.
