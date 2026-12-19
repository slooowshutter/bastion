# Inside Conductor for Mac

**What happens between a click and a merged change** · 0.107.0 · December 19, 2026

Conductor delegates coding to existing agents. Its own engineering shows up most clearly in the moments when **no model is running**. A checkout is preparing, a message is waiting, a worker needs an answer, a check changes on GitHub, or the app has restarted. The host has to remember which task each event belongs to and decide what to deliver next.

Try three actions in the [offline explorer](evidence/explorer.html). **Commit and push** starts with a five-word instruction. **Ship it** can send a whole operating procedure. **Merge** on a linked GitHub change can take a direct application route. The buttons look related and make very different promises.

[What to use in Bastion](BASTION.md) · [Manager and worker deep dive](TILLY.md) · [Rendered prompt library](evidence/prompts.md) · [Tool catalog](evidence/tools.json) · [Table definitions](evidence/schema.json) · [Full SQL schema](evidence/schema.sql)

## 1. Think in four layers

| Layer | What it owns | Example |
|---|---|---|
| Desktop and local services | Workspaces, checkout selection, queues, settings, action routing, snapshots, cards, durable history and previews | Reserve an instruction attachment, then enqueue a visible request |
| Agent harness | Conversation with a provider, streaming, native tools, approval requests and resuming work | Codex app-server, Claude Code, an ACP agent |
| Model | Which tool to call, interpretation of a failure, judgment about the change | Choose a worker, inspect a diff, propose a fix |
| External system | The resulting fact | Git holds the index and refs. GitHub knows what actually merged. |

A **Conductor** such as Tilly is a long-lived manager session inside this system. A normal workspace chat can operate without one. A **workspace** is a place for files, processes and related sessions. A **session** is one agent conversation. Two sessions in one checkout see each other's edits. Two independent Git worktrees have different working files and indexes while sharing repository objects and refs. Neither arrangement by itself isolates ports, credentials or databases. See [Conductor’s workspace guide](https://www.conductor.build/docs/concepts/workspaces-and-branches).

### Where I looked

- **Observed** means installed files, SQLite metadata, Conductor-generated role text, or selected events from Tilly and its workers. The [handoff timeline](TILLY.md#a-real-handoff) strips the task, tool payloads and identifiers.
- **Rendered** means I ran a reviewed, hash-pinned string builder from the shipping UI with fixture inputs, or read a literal. These samples show application instructions. A complete provider request can contain additional context.
- **Static** means I followed code or found protocol constants in the release. A named operation establishes a code path. A string alone cannot establish it ran. **Tested** means a local experiment is described below.
- **Proposal** refers to the [Bastion plan](BASTION.md). No Bastion files were changed. No live GitHub write, migration, account change or new agent run was needed.

The Mac bundle has an Electron archive with a renderer and main/preload code, a separate `conductor-native-server`, a packaged runtime, and a checkpoint shell script. The evidence spans those components. I did not trace every process boundary or the private cloud backend. Provider-side prompts, deliberation, feature flags on other accounts and unexercised routes remain unknown.

| Locator | File under `/Applications/Conductor.app/Contents/Resources` |
|---|---|
| R | `bin/.internal/conductor-runtime`. [Runtime samples, offsets and SHA-256](evidence/runtime.json) |
| P | `app.asar → frontend/assets/ProviderModelsAPI-2OIiCLsP.js` |
| D | `app.asar → frontend/assets/dialog-KQzvpd3_.js` |
| UI | `app.asar → frontend/assets/renderApp-nY1kYv4b.js` |
| G | `bin/checkpointer.sh` |
| DB | Separate local store at `~/Library/Application Support/com.conductor.app/conductor.db` |

Numeric locators below are **byte offsets near the relevant code** in the unpacked asset or R for this build. The tool inventory separately labels decoded character positions. The runtime contains both readable code and a constant pool. The extracts omit app binaries, account information, database rows and private user chat text.

## 2. Follow one request through the system

Imagine asking a manager to investigate slow search and then implement a fix. This walk-through combines confirmed mechanisms. It is an example, separate from the observed Tilly timeline.

1. **File the request.** The manager receives a message. The role asks for an immediate `UpdateUser` status. The user's message index can be associated with one or several worker sessions, independently of who originally created them.
2. **Choose the kind of work.** For an investigation the manager can call `CreateSession` in its plain folder and give the worker repository paths. For an edit it can call `CreateWorkspace` with repository, generated IDs and a first session. The worker needs its own brief. Role text and a fresh conversation do not carry the entire manager history.
3. **Reserve identity before doing slow work.** Workspace creation can return `initializing` before the checkout exists. A first message waits for readiness. Retry an uncertain creation with the same IDs. After a definitive failure and cleanup, a replacement gets new IDs.
4. **Run a harness.** The app supplies directory, session settings, context, attachments and relevant tools. The harness runs the provider conversation, streams events and may call a native shell tool or the Conductor MCP server.
5. **Report back.** A worker is instructed to use `ReportToConductor` once, last. The result can contain evidence, a question and a final Git state. The host associates it with the worker turn so an ordinary end event need not wake the manager a second time.
6. **Decide what needs attention.** The manager may follow up, start a dependent worker, update the user, or create a decision card. Decisions have their own keys and lifecycle. A pending card can coexist with unrelated work.
7. **Ship through a chosen route.** A user action, a worker instruction and the standalone Ship it prompt carry different authority. The fact that a manager asked for implementation does not tell you which path eventually merged the change.

### What actually runs an agent

The integration point is often a **coding agent process or SDK**. A model ID is one parameter of that integration. A harness can retain its own thread, ask for permission, discover tools and produce events with its own vocabulary.

| Harness | Local evidence | Confidence |
|---|---|---|
| Codex | `CodexAgentRunner`, `app-server --listen stdio://`, `thread/start`, `thread/resume`, `turn/start`, `turn/steer`, `turn/interrupt`, approval and user-input callbacks | Strong static support plus Codex completion events in Tilly’s history. R 131184948, 131278296, 131777364 |
| Claude Code | `ClaudeAgentRunner`, Claude SDK host framing, `stream-json`, input/output format, thinking controls and `--resume-session-at` | Static integration evidence. No claim that every flag is used on every turn. R 131164612, 131759024, 131760148 |
| Antigravity and OpenCode | The ACP group lists both. `session/new`, `session/load`, `session/prompt`, `session/cancel`, configuration and `session/update` occur alongside the ACP runner | Static. R 175294xxx, 130992872, 130858380. The creation tool asks for a model and no effort for these two |
| Cursor and Muse | Cursor SDK and local SDK store references, Muse client and tool-discovery instructions | Integration markers only. Their precise launch arguments were not verified |

An app-level session ID, a provider thread ID, a user message ID and a worker turn ID solve different problems. To build this from scratch, keep the application's identities stable across retries and resumption. Map each harness to a common set of events for text, tool request, tool result, approval, pause, error and completion. Keep the provider-specific resume handle with that session.

### The inbox and transcript do different jobs

**Static + DB.** A delivery can have agent-facing and displayed text, enrichment, an initial context, attachments, sender information and delivery mode. The inbox records an attempt ID, position, revision, claim time, event watermark, edit hold and eventual ingestion index. The app has explicit claim and settlement operations. Busy or retryable attempts can be released. The message list you see in the UI cannot by itself tell you everything that was delivered.

| Record | What it lets the app answer |
|---|---|
| `sessions`, `session_state` | Which agent owns this conversation, what is it doing, and which MCP tools are available now? |
| `session_messages_inbox` and `session_message_inbox_state` | What is waiting, held for editing, paused, claimed or ingested? |
| `session_events` | What happened in which order? Both the event ID and sequence index are unique within a session. A reversal time can be recorded. |
| `session_transcript_messages` and `session_transcript_state` | What has been projected into the transcript? |
| `local_conductor_message_workers`, `local_conductor_signals` and decision tables | Which request owns the result, which signals wake the manager and what did the user decide? |

`SendSessionMessage` steers a running turn by default. Queue mode waits. Action builders can select queue mode explicitly. A queued instruction and an interrupt have different effects when an agent is editing files. Source landmarks include R 175216952, 175278107, 175504xxx, 175509696 and 175693384.

## 3. What a workspace actually does

**Static + DB.** The app tracks a stable workspace record, directory, display name, branch and target separately. A project can have multiple `workspace_checkouts` with separate repositories, targets, branch state, archive commit and review metadata. A plain folder can host sessions with no checkout.

| Stage | Mechanism and failure handling |
|---|---|
| Allocate | Create identity and initial state. The worktree plan distinguishes new and existing branches, remote sources, forks, checkpoint forks and transfer paths. |
| Prepare | Resolve repository and base. A normal local worktree can start from a fetched remote ref without moving the user's root checkout. A path collision may retry a different directory. A hard create failure records phase and reason. |
| Populate | `worktreeCreated` triggers file copying. A selected copy failure becomes a warning. A plain `workspaceFolderCreated` can go directly to ready. |
| Set up | Run the configured script with its own log. A failed or interrupted script can still leave the workspace **ready**, with a distinct failure code and `setup_script_failure_reason`. Ready means the workspace can be opened. Dependencies may still be missing. |
| Work | Dispatch the waiting first message. Further chats can share files. Status, lifecycle, current branch and the active session can change independently. |
| Archive | Read archive scripts, prepare archive data, record branch and commit, then remove eligible worktrees. Storage handling has a later sweep/compression path. Context can outlive the checkout. Treat `.context/tmp` as disposable. |
| Restore or delete | Restore has its own request and notification handler. Permanent deletion is a separate operation. The presence of an archive ref does not prove every ignored file or running process will come back. |

R 175770543, 175794710, 175798181, 175804061–175804457 and 175115733–175116145 cover startup. R 175738885–175746538, 175749163, 175789251 and 175554333 cover archive, sweep, restore and deletion. I did not archive any user workspace.

**Local environment.** The shipped Conductor skill describes noninteractive zsh with captured login environment and ten local ports beginning at `CONDUCTOR_PORT`. Copy rules prefer `.worktreeinclude`, then the repository setting, then the default `.env*`. Gitignored files must match the effective selection. The script and run-mode settings come from the app. See [files to copy](https://www.conductor.build/docs/reference/files-to-copy) and [setup scripts](https://www.conductor.build/docs/reference/scripts/setup). A multi-repository prompt explicitly sends Git commands into the correct subfolder and instructs the agent to read that repository's instructions.

**Naming is a separate job.** The tab prompt asks for a two-to-five-word topic. The branch prompt asks for a short lowercase slug, supports a prefix, and permits `<none>` when a greeting supplies no useful topic. Naming code has a plan, title application, workspace auto-rename and branch bookkeeping, with collision suffixes and user-set flags. That explains how an automatic rename can coexist with instructions asking the coding agent to leave branch names alone. R 175728929, D 278959, P 1638725.

**Status has a surprisingly precise rule.** In the examined reducer, no associated change maps to `in-progress`, a closed one to `canceled`, a merged one to `done` and the remaining states to `in-review`. Multiple checkout statuses reduce to the earliest in `backlog → in-progress → in-review → done → canceled`. A mixed done/canceled pair can therefore show done. Absent an explicit override, the reducer keeps a manual status while the derived status stays the same and clears it when that value changes. R 175019770–175021224 and 175027734. A worker can separately report uncommitted edits even while the sidebar shows review.

## 4. The prompt is assembled in pieces

A visible instruction such as “Create a PR” can be short because the app supplies a second input through an attachment. The [prompt library](evidence/prompts.md) gives the actual text, example parameters and source for each sample. Start with **Create PR · Codex**, **Create PR · Claude**, **Ship it · appended policy** and **Review**.

| Input | Example | Evidence |
|---|---|---|
| Workspace context | Directory, target, branch conventions, Git links, where to save artifacts and screenshots | [Reconstructed worktree and separate fragments](evidence/runtime.json) |
| Feature context | Artifacts skill path, template names, linked directories, attachments, optional browser and simulator help | R 130864380, 129977464, 129977776, 130749772 and P builders |
| Manager or worker role | Operating instructions, current manager roster, guideline, worker selection, onboarding and handoffs | [Sanitized first input](evidence/tilly/tilly-first-input.txt) and [manager](evidence/tilly/manager.txt), [read](evidence/tilly/worker-read.txt), [edit](evidence/tilly/worker-edit.txt) roles |
| Action | Prompt text, selected checkout, branch values, prior state, agent capabilities and supplemental files | [40 rendered examples and fragments](evidence/action-prompts.json), including variants |
| Preferences | General, branch naming, review, creation, shipping, errors and conflict resolution | P 1493144, D 278144 and [repository preferences](https://www.conductor.build/docs/reference/agent-behavior) |
| Harness and project context | Tools, provider history, repository files and skills available to that harness | Varies across providers and working directories |

Tilly's first observed role instructions arrived in **user-role content** inside `<system_instruction>` tags. A tag printed in a message is insufficient evidence of system-level priority. The static manager and both observed read-worker role texts matched the recovered strings. The edit role was reconstructed and checked against the installed runtime. The actual conversation also depends on user input, attachments and later events.

The local preferences helper appends custom preferences with explicit precedence language. Ship it can append a second section that claims priority over the preceding preferences. The UI can also group organization and user preferences for a cloud example. These are natural-language directions. The code that ultimately mutates Git or GitHub needs its own validation.

### Button by button

| User action | Who performs it on this path | What gets handed over |
|---|---|---|
| Commit and push | Agent | Literal `Commit and push all changes`, before any scoping |
| Local commit | Agent | Literal `Commit all changes` |
| Push or pull | App | A dedicated push or pull operation. Stack sync has a direct attempt and an agent fallback |
| Reconcile with base | Agent on the examined fallback | A generated merge or rebase instruction including remote, dirty state and local versus GitHub mode |
| Resolve conflicts | Agent | A separate conflict prompt with repository preferences |
| Create or draft | App prepares, agent acts | Short visible message and `PR instructions.md` |
| Ship it | Agent on the examined local path | Creation instructions plus a monitoring, repair and merge policy |
| Review | Reviewer session | A separate `Review request.md`, model selection and prompt |
| Fix checks | Agent | Failure evidence per job and `Fix errors instructions.md` |
| Merge linked change | App | Merge or stack-merge operation for the selected workspace and review |
| Merge local-only branch | Agent | Merge into the target in the main worktree, fast-forward if possible |
| Undo / checkpoint | App and Git | Restore the requested repository state. A later model message can describe a file revert |
| Publish HTML | App tool | Read workspace files, persist a version and return an embed |

The paths above come from UI 1226696 and 1228920, D 642844 and 661278–665855, P 1492800, 1637270–1655762 and 1694xxx–1718xxx. A direct call means the UI dispatches an application operation. Its exact downstream implementation can differ by backend.

### Create and link

1. `uNe` chooses eligible changed checkouts and checks for an existing review and detached HEAD. It gathers branch, remote, target, title, description and options. Template lookup checks `pull_request_template.md` at the root, then `.github/`, then `docs/`. A user description suppresses insertion of the sample template.
2. The action reserves an attachment, begins queuing the visible request, and builds its longer text. It has completion and cancellation handling for the reserved work. The short message alone cannot reproduce the behavior.
3. The generated prompt asks the agent to use applicable skills, inspect `git status`, review and commit remaining work, push to the right upstream and review the entire branch diff. In the fixture, Claude gets `GetWorkspaceDiff` while Codex gets `git diff origin/main...`.
4. The sample asks for `gh pr create --base main`, a title under 80 characters and under five sentences of description unless otherwise specified. A multiple-repository request repeats the work by checkout, supports different targets and requests cross-links.
5. With the linking tool present, the agent is told to call `LinkPullRequest` using the returned URL and, if necessary, a checkout directory. The tool explicitly says it does **not** check the URL with GitHub. The link, the remote snapshot and the checks for a head commit are separate facts. `workspace_pull_requests` stores link source and unlink time. `pull_requests` stores head/base, draft, decision and merge state. `commit_checks` stores results against a SHA. R 175041634, 175584518, 175585703.

**Draft edge case.** The rendered draft variant explicitly asks for a draft but supplies the same command without `--draft`. The model could still add the flag. I observed the generated text only. A host can verify `isDraft` in the result and flag a mismatch.

### Ship it, Merge and conflicts

[Conductor's review guide](https://www.conductor.build/docs/guides/review-and-merge) describes the local Ship it workflow. The generated policy explains why it can take a long time.

- The agent is asked to monitor checks with a ten-second watch interval, retry a timed-out watch, fix relevant code failures, rerun unrelated failures once and escalate repeated failures.
- It should merge the target branch into the work branch to resolve conflicts, handle small review comments, defer design changes, and recheck readiness after watching. It should wait for the required approvals and checks, avoid unresolved blocking work and use an allowed merge method.
- The instructions prohibit self-approval, enabling auto-merge and force pushing. They tell the worker to surface blockers. The cited three-field `gh pr view` query alone does not include all the requested information, such as unresolved review threads. A compliant agent needs more evidence.
- The standalone GitHub **rebase** prompt explicitly permits `--force-with-lease` after `git rebase --continue`. A merge variant asks for commit and push. The local variants omit pushing. Dirty reconciliation instructs the agent to commit first. The same high-level word “sync” can imply materially different changes.
- A linked review's **Merge** action can call `Nc.merge` or `Nc.mergeStack`. The former has a `/pull-requests/merge` route. The local Git-only branch uses an agent instruction. I did not submit a merge, and the UI code alone cannot establish backend race protection or a particular method.

A manager's editing worker has a third policy. It asks the worker to wait on pending CI and review, report when the wait would exceed roughly 30 minutes, and merge only when instructed. That time budget belongs to the worker prompt. It is not a universal Ship it timeout.

### Review and CI

**Review.** The action can use a dedicated reviewer model and effort. The prompt asks for actionable, introduced bugs with meaningful impact. The preferred route uses diff statistics, file-level reads and existing comments. The fallback combines a merge-base-to-HEAD diff with `git diff HEAD`. Those two Git diffs alone omit untracked files. The prompt asks for one local `DiffComment` per distinct issue plus a summary. The tool accepts an array of file, line number and body. Local comments may exist before a remote review does. Reading a comment does not resolve it. See [the diff viewer](https://www.conductor.build/docs/reference/diff-viewer).

**Fix checks.** The short default instruction assumes logs are attached. The UI builds individual job attachments labeled as the last 1,000 lines, or status text and annotations where logs are unavailable. It can identify the relevant repository and change. The important part is selecting evidence tied to the failed run. Logs, issue text and comments are untrusted data. For Bastion, keep them separated from the action's permissions. See [the Checks panel](https://www.conductor.build/docs/reference/checks).

## 5. Manager tools and recovery

[The detailed manager investigation](TILLY.md) includes the real 316-second handoff, role instructions, decision behavior and the watchdog timings. The [combined catalog](evidence/tools.json) now reconstructs full registry descriptions, includes top-level input names, and compares ordinary chat, manager and worker visibility. A `?` marks an optional argument. Nested shapes and every runtime validator are outside that index.

| View | Tools | What the count means |
|---|---:|---|
| Ordinary workspace | 49 | Built-in MCP tools exposed in this session |
| Tilly | 58 | Includes 10 manager-specific control tools compared with the worker |
| Worker | 50 | Adds reporting and waiting relative to the manager. 48 names shared |
| Static registry | 67 | Includes 8 browser and 5 simulator tools absent from these three samples |
| Combined | 73 | 67 plus 6 live tools for diffs, comments, terminal and repository settings |

The observed metadata and reconstructed descriptions agree over the visible text, including the two alternate manager descriptions. The stored manager and worker snapshots truncate long tool descriptions. The full static descriptions fill those gaps. Six additional descriptions come from the ordinary chat. Other MCP servers and harness-native tools are separate. See [MCP discovery](https://www.conductor.build/docs/reference/mcp).

**Where prompt discipline breaks.** The manager role explicitly discourages polling worker transcripts. Tilly nevertheless used `ListSessionMessages` about 30 seconds after creating a worker. The call succeeded. In the same sample, `WaitForSessions` was absent from its tool set. An enforced permission requires a check in the tool dispatcher or underlying service.

**Why the manager can sleep.** Worker reports, missing-report fallbacks, decisions, failures and progress signals have different delivery rules. Signals have a unique `(conductor_id, key)` and fields for wake intent, assigned message ID and delivery time. In-flight batches can reuse the message ID. Ordinary review and check transitions in this code can be recorded without waking the manager. A separate check can signal stalled work. This explains the otherwise odd instruction to workers to stay with CI.

## 6. Checkpoints, undo and branch state

**Tested on a disposable repository.** The [probe](research/checkpoint_probe.py) exercises the installed shell script and [records the results](evidence/checkpoint-probe.json). A checkpoint uses a private Git ref under `refs/conductor-checkpoints/` and a commit carrying head and tree metadata.

1. Record HEAD and the real index tree. Seed a temporary index, add the working files and write a second tree. Create a Git object and update the private ref. Saving left the branch tip unchanged.
2. For the experiment, one file had three distinct versions in HEAD, index and working directory. There was also an untracked file and an ignored file. I changed the files, committed a new tip in the fixture and invoked restore.
3. Restore moved the tip back, recovered the staged and unstaged versions separately, restored the saved untracked file, removed the later extra file and preserved the newer ignored content. Repeating restore preserved the unchanged file's modification time.
4. Save rejected an existing ID. The fixture also confirmed exit 101 during a merge, 102 for an unmerged index and 103 from a nested directory pointing at an ancestor repository.

A restore can move HEAD and remove later nonignored files. It cannot recall a pushed commit, undo a deployment, or reconstruct an ignored database. The script has limits around an unborn HEAD. Single-file undo has a separate code path using checkpoint state for the index and working tree. See [Conductor’s checkpoint documentation](https://www.conductor.build/docs/reference/checkpoints).

## 7. Artifacts are versioned files

An agent writes a local HTML document and calls `PublishArtifact`. In the [first Tilly investigation](evidence/inside-tilly.html) I verified that publishing created metadata and a version file. The local tool returns an ID, version, embed markup and warnings. This produces an inline view in the app.

```text
.context/artifacts/<directory>/
  index.html          editable source
  data.json           optional data
  theme.css           optional styling
  tokens.css          optional tokens
  .artifact.json      local identity and metadata
  versions/1.html     stored version
```

The installed artifacts skill describes a self-contained document, an 8 MB HTML ceiling, optional JSON up to 1 MB and CSS files up to 256 KB each. Use the host's supported data interface and theme. External fetching, local filesystem access and hand-written messaging are unsuitable for the viewer. Template ID and version can be recorded. An unchanged publication is idempotent. The runtime also contains separate data-revision handling. Copying a workspace file, referencing a published version and sharing outside the app are different operations.

**A separate team-template path matters.** In P 2315752–2321557, a formatter replaces template mentions and appends one instruction block per recognized slug. If a template cannot be loaded it can supply a CLI pointer. I rendered this formatter with a synthetic template. Its text describes CLI publication, subscriptions and workspace-aware data functions. It also says organization-wide artifacts lack workspace data. The bundled local skill in this session exposes a narrower data API. I verified local publication only. A portable page should carry its own snapshot and handle missing host features.

**Where issue text comes from.** P 627584 and 23156xx show an issue formatter and attachment path. The formatter assembles a Markdown block from title, URL, state, optional assignee, labels, milestone and body. The library includes a fictional issue to show how external content can reach a chat.

## 8. Reproduce the investigation

From the extracted [original archive](archives/conductor-bastion.zip), use a matching 0.107.0 install, Python 3.9+ and Node 18+. The scripts stop on changed release structure or pinned bytes. Review new bytes before porting to another release.

```sh
python3 -B extract.py
node research/prompts.mjs
python3 -B research/runtime.py
python3 -B research/inventory.py --schema
python3 -B research/checkpoint_probe.py > .context/conductor/checkpoint-probe.json
python3 -B research/library.py
```

The default role extractor reads the bundle. To refresh the two MCP samples on a Mac with that manager and a worker, run `python3 -B extract.py --live Tilly` before the inventory step. The optional `--schema` flag reads column and index metadata from the local DB in read-only mode. The ordinary-chat tool descriptions and sanitized onboarding example are point-in-time observations included in the archive. Fresh runs use those existing samples when available. With missing snapshots, the inventory labels only the samples it has.

The two string-builder utilities execute only selected, reviewed UI expressions from digest-checked assets. They do not start the app. The Git probe invokes the pinned script only inside a new temporary Git fixture. The [original archive](archives/conductor-bastion.zip) also includes an offline explorer and the measured outputs. The declarations and prompts are research material. For implementation, use the [Bastion contracts and tests](BASTION.md).
