# Bastion: contract of part 30, Chief

**What it builds.** What the owner asked on 2 Dec 2026 (`notes/2026-12-02-owner-notes-chief-build.md`, cb-1): Chief, the whole feature. The design is `docs/TODO.md` sections 5 (5.2, 5.7, 5.8.4), 7.2, 7.3, 93 and 97. Chief is one main agent that the owner talks to. It sees every project, workspace and chat of the host, sends work to them, and asks the owner before anything that cannot be undone. Each workspace has a level that says how much Chief does there. A message with several asks becomes a plan that the owner reads as a graph and starts with one yes; the engine runs it.

**The rule of the part.** The engine enforces every rule here. The prompt of Chief repeats the rules so that Chief works well; no rule depends on it.

**Not in part 30** (the Pit wall of 5.2 and the factory of 5.3, a part of their own): the board, the live page, process control, proof of work, point and tell, hidden scenarios, the satisfaction score, factory numbers, briefs written by a small model, the workspace agent of 99, the ship level of 7.4, the memory of 32, roles other than Chief. Section 14 lists what is left out of the pieces that are built.

## 1. Words

| Word | What it is |
|---|---|
| Chief's project | One project of kind `FOLDER` with `Project.chief` true, named "Chief", in the folder `<root>/chief`. It has one workspace, as every plain folder |
| Thread | A chat of that workspace. Each thread is its own agent process with Chief's prompt and Chief's tools. The owner has as many as he wants (5.8.4) |
| Level | `Workspace.level`: You steer, Chief drafts or Chief steers (section 3) |
| Action | Something Chief does to a workspace or a chat: a message, a new workspace, a new chat, a stop. Stored, shown as "→ project / workspace / chat", and held `CHIEF_UNDO_WAIT` before it runs (section 5) |
| Draft | An action that waits for the owner's Send, because the level does not let Chief send |
| Item | Something of Chief's on "Needs you": a question for the owner, or the final result of a workspace (section 7) |
| Wake | A prompt that the engine sends to a thread when something happened that needs Chief's judgment (section 6). Chief never polls |
| Plan | One request split into items, lanes, tasks and steps (section 8) |
| Lane | One workspace and one PR of a plan. Its tasks run one after the other in one chat. A queue is a lane of small tasks |

## 2. The protocol block (written by the lead, card S3001)

Protocol 2 only. `Command` arms 300 to 319, `CommandResult` arms 180 to 189, `HostEvent` arms 37 to 39 and `HostSnapshot` fields 26 to 29 are part 30's (renumbered on 5 Dec 2026: develop's part 26, the Phone Bridge, took 240 to 242, 160, 34, 35 and 22).

### 2.1 Fields added to messages that exist

```proto
// Project
  // Part 30: the project of Chief's threads (CONTRACTS-30.md section 1).
  bool chief = 13;

// Workspace
  // Part 30 (CONTRACTS-30.md section 3).
  WorkspaceLevel level = 17;
  // The thread of Chief that follows this workspace and gets its wakes. Empty: none.
  string chief_thread_id = 18;

// PromptEvent
  // Part 30: who wrote the prompt. Empty: the owner. "chief": Chief, with the
  // tool `send` or as the first prompt of a chat it started. "bastion": the
  // engine (a wake, or a prompt of a plan).
  string author = 5;
```

A fourth author, `cli`, is a prompt sent with the `bastion` command line: by the owner in a terminal, or by an agent of a workspace, which the engine cannot tell apart. The engine puts a first line of its own before it (5.2), so the agent that reads it knows where it came from, and a line of Chief's or of Bastion's that someone wrote inside it is never the first line. A fifth, `agent`, is a prompt that an agent wrote with the tool `run_agent`; it reaches only the nested chat that the tool itself made, and has no first line. Neither is ever the owner's word for a rule of this contract: each sends no `OwnerPrompt` event, does not count as the owner's yes for `start_plan` (8.1), and does not set the count of rule 7 of section 3 to 0. No prompt is refused for its words: where a prompt came from is said by the engine's first line, never guessed from the text.

A sixth author, `voice`, is a message that the voice agent passes to Chief with `ask_chief` (section 9). The voice agent hears the owner, but it also reads search results and to-do files, so its words are not the owner's: `voice` is never the owner's word for a rule of this contract either. The engine's first line is `From the owner, by voice. His own words, as the ears heard them:`, then the owner's lines of the talk since the last `ask_chief` (at most `CHIEF_VOICE_WORDS_BYTES`, the newest kept) in a fenced block, then `The voice agent's message (its reading of them, not his words):` and its text in a second fenced block. Each fence is longer than any run of backticks in its text, so neither text can close it or forge the other. Chief acts on what his own words ask.

### 2.2 New messages

```proto
// ==================================================================== part 30
// Chief (CONTRACTS-30.md). Every message here exists in protocol 2 only.

// How much Chief does in a workspace (CONTRACTS-30.md section 3).
enum WorkspaceLevel {
  // Read as WORKSPACE_LEVEL_YOU_STEER.
  WORKSPACE_LEVEL_UNSPECIFIED = 0;
  WORKSPACE_LEVEL_YOU_STEER = 1;
  WORKSPACE_LEVEL_CHIEF_DRAFTS = 2;
  WORKSPACE_LEVEL_CHIEF_STEERS = 3;
}

// Makes Chief's project and its workspace when they are not there, and
// answers `chief`. Safe to repeat.
message OpenChief {}

message ChiefHome {
  string project_id = 1;
  string workspace_id = 2;
}

// App only. Answers `workspace`.
message SetWorkspaceLevel {
  string workspace_id = 1;
  WorkspaceLevel level = 2;
}

enum ChiefActionKind {
  CHIEF_ACTION_KIND_UNSPECIFIED = 0;
  // A message to a chat.
  CHIEF_ACTION_KIND_SEND = 1;
  // A new workspace, and a chat in it with a first prompt.
  CHIEF_ACTION_KIND_START_WORKSPACE = 2;
  // A new chat in a workspace, with a first prompt.
  CHIEF_ACTION_KIND_START_CHAT = 3;
  // The turn of a chat is interrupted.
  CHIEF_ACTION_KIND_STOP_CHAT = 4;
}

enum ChiefActionState {
  CHIEF_ACTION_STATE_UNSPECIFIED = 0;
  // It runs at `runs_at_ms` unless the owner undoes it.
  CHIEF_ACTION_STATE_HELD = 1;
  // It waits for the owner's Send.
  CHIEF_ACTION_STATE_DRAFT = 2;
  CHIEF_ACTION_STATE_DONE = 3;
  CHIEF_ACTION_STATE_UNDONE = 4;
  CHIEF_ACTION_STATE_DROPPED = 5;
  CHIEF_ACTION_STATE_FAILED = 6;
}

message ChiefAction {
  string action_id = 1;
  // The thread of Chief that asked for it.
  string thread_id = 2;
  ChiefActionKind kind = 3;
  ChiefActionState state = 4;
  // Where it goes. `workspace_id` and `chat_id` are empty until a start made them.
  string project_id = 5;
  string workspace_id = 6;
  string chat_id = 7;
  // The names of when it was asked, for "→ project / workspace / chat".
  string project_name = 8;
  string workspace_name = 9;
  string chat_title = 10;
  // The message, or the first prompt. Empty for a stop.
  string text = 11;
  uint64 created_ms = 12;
  // HELD: when it runs.
  uint64 runs_at_ms = 13;
  // FAILED: why, in one sentence for the owner.
  string problem = 14;
  // A start: as `CreateChat`. Empty takes its defaults.
  string agent = 15;
  string model = 16;
  string effort = 17;
  uint64 ended_ms = 18;
}

enum ChiefDecisionKind {
  CHIEF_DECISION_KIND_UNSPECIFIED = 0;
  // A HELD action does not run.
  CHIEF_DECISION_KIND_UNDO = 1;
  // A DRAFT runs now, with `text` in place of its text when `text` is set.
  CHIEF_DECISION_KIND_SEND = 2;
  // A DRAFT is dropped.
  CHIEF_DECISION_KIND_DROP = 3;
}

// App only. Answers `chief_action`.
message DecideChiefAction {
  string action_id = 1;
  ChiefDecisionKind decision = 2;
  optional string text = 3;
}

enum ChiefItemKind {
  CHIEF_ITEM_KIND_UNSPECIFIED = 0;
  CHIEF_ITEM_KIND_QUESTION = 1;
  CHIEF_ITEM_KIND_RESULT = 2;
  // The owner tests the work of a lane of a plan.
  CHIEF_ITEM_KIND_TEST = 3;
}

message ChiefChoice {
  string choice_id = 1;
  string label = 2;
}

// A question of an agent that Chief answered in the owner's place.
message ChiefDecision {
  string question = 1;
  string answer = 2;
  uint64 at_ms = 3;
}

message ChiefItem {
  string item_id = 1;
  string thread_id = 2;
  ChiefItemKind kind = 3;
  // The workspace it is about, or empty.
  string workspace_id = 4;
  string title = 5;
  string body = 6;
  // QUESTION: Chief's choices, may be empty (the owner then answers with `note`).
  // RESULT: "right" and "wrong". TEST: "works" and "does_not_work".
  repeated ChiefChoice choices = 7;
  // RESULT and TEST: the PR of the workspace, or empty.
  string pull_request_url = 8;
  // RESULT: what Chief decided for the owner, oldest first.
  repeated ChiefDecision decisions = 9;
  // RESULT: one line, for example "14 turns in 1 h 12 min".
  string cost = 10;
  uint64 created_ms = 11;
  // The owner's answer. `answered_ms` 0: open.
  string choice_id = 12;
  string note = 13;
  uint64 answered_ms = 14;
  // TEST: the plan and the lane.
  string plan_id = 15;
  string lane_id = 16;
}

// App only. Answers `chief_item`.
message AnswerChiefItem {
  string item_id = 1;
  string choice_id = 2;
  string note = 3;
}

enum PlanState {
  PLAN_STATE_UNSPECIFIED = 0;
  PLAN_STATE_PROPOSED = 1;
  PLAN_STATE_RUNNING = 2;
  PLAN_STATE_DONE = 3;
  PLAN_STATE_STOPPED = 4;
}

enum PlanItemKind {
  PLAN_ITEM_KIND_UNSPECIFIED = 0;
  PLAN_ITEM_KIND_TASK = 1;
  PLAN_ITEM_KIND_IDEA = 2;
  PLAN_ITEM_KIND_QUESTION_FOR_OWNER = 3;
  PLAN_ITEM_KIND_QUESTION_TO_CHIEF = 4;
  PLAN_ITEM_KIND_NOT_PLACED = 5;
}

// One thing the owner said.
message PlanItem {
  uint32 number = 1;
  // The owner's own words.
  string said = 2;
  PlanItemKind kind = 3;
  // IDEA: empty. QUESTION_FOR_OWNER: the question. QUESTION_TO_CHIEF:
  // Chief's answer. NOT_PLACED: why.
  string note = 4;
  // QUESTION_FOR_OWNER: the owner's answer. Empty: not answered.
  string answer = 5;
  // IDEA: the idea that the engine saved.
  string idea_id = 6;
}

enum PlanTaskState {
  PLAN_TASK_STATE_UNSPECIFIED = 0;
  PLAN_TASK_STATE_WAITING = 1;
  PLAN_TASK_STATE_RUNNING = 2;
  PLAN_TASK_STATE_DONE = 3;
  PLAN_TASK_STATE_FAILED = 4;
  PLAN_TASK_STATE_DROPPED = 5;
}

message PlanTask {
  string task_id = 1;
  // The numbers of the items it comes from.
  repeated uint32 items = 2;
  string title = 3;
  // "copy", "style", "bug", "feature", "test", "docs" or "research".
  string kind = 4;
  // "S", "M" or "L".
  string size = 5;
  bool high_risk = 6;
  // What the agent is told.
  string prompt = 7;
  // The files it will likely touch.
  repeated string files = 8;
  // The number of a QUESTION_FOR_OWNER item that it waits for. 0: none.
  uint32 waits_for_item = 9;
  PlanTaskState state = 10;
  string problem = 11;
}

enum PlanStepKind {
  PLAN_STEP_KIND_UNSPECIFIED = 0;
  // Another agent reads the diff of the lane.
  PLAN_STEP_KIND_REVIEW = 1;
  // The owner tests.
  PLAN_STEP_KIND_OWNER_TEST = 2;
}

enum PlanStepState {
  PLAN_STEP_STATE_UNSPECIFIED = 0;
  PLAN_STEP_STATE_WAITING = 1;
  PLAN_STEP_STATE_RUNNING = 2;
  PLAN_STEP_STATE_DONE = 3;
  PLAN_STEP_STATE_FAILED = 4;
  // The owner removed it.
  PLAN_STEP_STATE_OFF = 5;
}

message PlanStep {
  PlanStepKind kind = 1;
  PlanStepState state = 2;
  // REVIEW: the agent that reviews. Empty: the engine picks (8.6).
  string agent = 3;
  // REVIEW: the points of the last verdict. OWNER_TEST: the owner's note.
  string note = 4;
  // REVIEW: the chat of the reviewer.
  string chat_id = 5;
  // OWNER_TEST: its item of "Needs you".
  string item_id = 6;
  // REVIEW: the rounds done.
  uint32 rounds = 7;
}

enum PlanLaneState {
  PLAN_LANE_STATE_UNSPECIFIED = 0;
  PLAN_LANE_STATE_WAITING = 1;
  // Its workspace is being made.
  PLAN_LANE_STATE_STARTING = 2;
  PLAN_LANE_STATE_RUNNING = 3;
  PLAN_LANE_STATE_REVIEW = 4;
  // The owner tests, or a task waits for his answer.
  PLAN_LANE_STATE_NEEDS_YOU = 5;
  // Its PR is open and waits for the merge.
  PLAN_LANE_STATE_IN_REVIEW = 6;
  PLAN_LANE_STATE_MERGED = 7;
  PLAN_LANE_STATE_FAILED = 8;
  PLAN_LANE_STATE_STOPPED = 9;
  PLAN_LANE_STATE_DROPPED = 10;
}

message PlanLane {
  string lane_id = 1;
  string title = 2;
  string project_id = 3;
  // A queue of small tasks: drawn as one box.
  bool queue = 4;
  // In the order they run.
  repeated PlanTask tasks = 5;
  // After the last task, in this order.
  repeated PlanStep steps = 6;
  // It starts when this lane is merged. Empty: none.
  string after_lane_id = 7;
  // Why it is after, or in one lane: "5 after 4: both change the screen of one idea".
  string why = 8;
  // As `CreateChat`. Empty takes its defaults.
  string agent = 9;
  string model = 10;
  string effort = 11;
  PlanLaneState state = 12;
  string workspace_id = 13;
  string chat_id = 14;
  string pull_request_url = 15;
  string problem = 16;
  // While it does not move: one line for the owner, for example "waits for your answer to 9".
  string waits = 17;
}

message Plan {
  string plan_id = 1;
  string thread_id = 2;
  string title = 3;
  PlanState state = 4;
  repeated PlanItem items = 5;
  repeated PlanLane lanes = 6;
  // The line under the graph (8.4).
  string cost = 7;
  uint64 created_ms = 8;
  uint64 started_ms = 9;
  uint64 ended_ms = 10;
  // When Chief or the owner last changed it.
  uint64 changed_ms = 11;
}

// Answers `plan`.
message ReadPlan {
  string plan_id = 1;
}

// Answers `plans`: every plan, newest first, at most PLANS_LIST_MAX.
message ListPlans {}

message Plans {
  repeated Plan plans = 1;
}

message PlanStepSwitch {
  string lane_id = 1;
  PlanStepKind kind = 2;
  bool on = 3;
}

message PlanAnswer {
  uint32 number = 1;
  string answer = 2;
}

// App only. A change by hand. Answers `plan`.
message ChangePlan {
  string plan_id = 1;
  oneof change {
    // A task that did not start is dropped.
    string drop_task_id = 2;
    PlanStepSwitch step = 3;
    // The owner answers a QUESTION_FOR_OWNER item.
    PlanAnswer answer = 4;
  }
}

// App only. The owner's yes. Answers `plan`.
message StartPlan {
  string plan_id = 1;
}

// App only. Stops one lane, or with an empty `lane_id` the whole plan. Answers `plan`.
message StopPlan {
  string plan_id = 1;
  string lane_id = 2;
}
```

### 2.3 Arms

| `Command` | Arm | Answers | Rule |
|---|---|---|---|
| `open_chief` | 300 | `chief` (180, `ChiefHome`) | v2 |
| `set_workspace_level` | 301 | `workspace` (9) | v2, app only |
| `decide_chief_action` | 302 | `chief_action` (181, `ChiefAction`) | v2, app only |
| `answer_chief_item` | 303 | `chief_item` (182, `ChiefItem`) | v2, app only |
| `read_plan` | 304 | `plan` (183, `Plan`) | v2 |
| `list_plans` | 305 | `plans` (184, `Plans`) | v2 |
| `change_plan` | 306 | `plan` (183) | v2, app only |
| `start_plan` | 307 | `plan` (183) | v2, app only |
| `stop_plan` | 308 | `plan` (183) | v2, app only |

"App only" matters here: an agent of a workspace can run the `bastion` command line, and must not raise a level, send a draft or start a plan.

| Where | Field |
|---|---|
| `HostSnapshot` | `ChiefHome chief = 26` (unset until made), `repeated ChiefAction chief_actions = 27` (HELD and DRAFT), `repeated ChiefItem chief_items = 28` (open), `repeated Plan plans = 29` (PROPOSED and RUNNING) |
| `HostEvent` | `ChiefAction chief_action_upserted = 37`, `ChiefItem chief_item_upserted = 38`, `Plan plan_upserted = 39` |

An action, an item or a plan that leaves its open set is published once more with its last state. An app keeps what is open and drops the rest.

### 2.4 The database (migration `0033_part30.sql`, written by the lead)

```sql
ALTER TABLE project ADD COLUMN chief INTEGER NOT NULL DEFAULT 0;
ALTER TABLE workspace ADD COLUMN level INTEGER NOT NULL DEFAULT 1;
ALTER TABLE workspace ADD COLUMN chief_thread_id TEXT NOT NULL DEFAULT '';
ALTER TABLE chat_prompt ADD COLUMN author TEXT NOT NULL DEFAULT '';

CREATE TABLE chief_action (
  action_id   TEXT PRIMARY KEY,
  state       INTEGER NOT NULL,
  created_ms  INTEGER NOT NULL,
  body        BLOB NOT NULL          -- pb::ChiefAction
) STRICT;
CREATE INDEX chief_action_state ON chief_action (state, created_ms);

CREATE TABLE chief_item (
  item_id     TEXT PRIMARY KEY,
  answered_ms INTEGER NOT NULL,
  created_ms  INTEGER NOT NULL,
  body        BLOB NOT NULL          -- pb::ChiefItem
) STRICT;
CREATE INDEX chief_item_open ON chief_item (answered_ms, created_ms);

-- A question of an agent that Chief answered (7.3).
CREATE TABLE chief_decision (
  workspace_id TEXT NOT NULL,
  at_ms        INTEGER NOT NULL,
  question     TEXT NOT NULL,
  answer       TEXT NOT NULL
) STRICT;
CREATE INDEX chief_decision_workspace ON chief_decision (workspace_id, at_ms);

CREATE TABLE plan (
  plan_id     TEXT PRIMARY KEY,
  state       INTEGER NOT NULL,
  created_ms  INTEGER NOT NULL,
  body        BLOB NOT NULL          -- pb::Plan
) STRICT;
CREATE INDEX plan_state ON plan (state, created_ms);
```

The lead writes the store functions (`engine/store/src/chief.rs`): get, put (insert or replace) and the lists of each table, the level and the thread of a workspace, `chief` of a project, and the author of a prompt. The column names of `chat_prompt` are checked against its migration before the file is written; when that table has another name, the migration follows it.

### 2.5 Limits (written by the lead, `engine/core/src/limits.rs`; mirrored in `Limits.swift` only where an app uses one)

| Name | Value |
|---|---|
| `CHIEF_UNDO_WAIT` | 5 s |
| `CHIEF_TEXT_MAX_BYTES` | 32,768 |
| `CHIEF_READ_MAX_BYTES` | 49,152 |
| `CHIEF_READ_TURNS` | 10 |
| `CHIEF_READ_TURNS_MAX` | 50 |
| `CHIEF_ITEMS_OPEN_MAX` | 100 |
| `CHIEF_DRAFTS_MAX` | 50 |
| `CHIEF_WAKE_QUIET` | 3 s |
| `CHIEF_WAKE_ANSWER_BYTES` | 4,000 |
| `CHIEF_STEER_SENDS_MAX` | 30 |
| `CHIEF_ASK_WAIT` | 60 s |
| `CHIEF_QUESTION_WAIT` | 10 min |
| `CHIEF_ASK_ANSWER_BYTES` | 1,500 |
| `CHIEF_VOICE_WORDS_BYTES` | 4,000 |
| `PLAN_LANES_MAX` | 12 |
| `PLAN_TASKS_MAX` | 40 |
| `PLAN_QUEUE_TASKS_MAX` | 8 |
| `PLAN_LANES_AT_ONCE` | 3 |
| `PLAN_REVIEW_ROUNDS` | 3 |
| `PLANS_LIST_MAX` | 50 |
| `PLAN_RECHECK` | 10 min |
| `PLAN_REVIEW_UNSEEN_MAX` | 20,000 entries |
| `PLAN_REVIEW_UNSEEN_BYTES_MAX` | 2 GiB |
| `PLAN_BYTES_MAX` | 262,144 |

## 3. The level of a workspace (docs/TODO.md 97)

| Level | What Chief's tools do there |
|---|---|
| **You steer** | Every read tool works. `send`, `start_chat` and `stop_chat` do nothing in the workspace: `send` and `start_chat` become a draft that shows only in Chief's thread; `stop_chat` is refused |
| **Chief drafts** | As above, and the draft of a `send` also waits above the message box of its chat |
| **Chief steers** | `send`, `start_chat` and `stop_chat` run, after `CHIEF_UNDO_WAIT`. `answer_question` runs at once (the agent waits on it), with the level read under the same lock as `set_workspace_level` |

Rules:

1. A workspace that the owner makes is "You steer". One that Chief makes (`start_workspace`, a lane of a plan) is "Chief steers", with `chief_thread_id` the thread that made it.
2. Only the owner changes a level: `set_workspace_level`, app only. No tool of Chief changes it. Chief asks with `ask_owner`.
3. `set_workspace_level` to "Chief drafts" or "Chief steers" sets `chief_thread_id` to the newest thread when it is empty, and makes Chief's project and a thread when there is none. To "You steer" it keeps `chief_thread_id`, so reads and drafts still know their thread. A turn that runs is not stopped. A draft stays.
4. The level of Chief's own workspace is always "You steer" and `set_workspace_level` refuses it.
5. The owner types in any chat at any level, from an app. Nothing here ever refuses a prompt of the owner. The command line device is not the owner here (2.1): its prompt to a thread is refused with "Use the app.", so that no agent of a workspace gives orders to Chief.
6. One driver at a time: a message of Chief to a chat whose turn runs waits in the chat's queue, as a prompt of the owner does. It never interrupts.
7. A budget: after `CHIEF_STEER_SENDS_MAX` actions of kind SEND that ran in one workspace with no prompt of the owner in it since, `send` is refused there with "Ask the owner: you sent 30 messages here with no word from him." A prompt of the owner in any chat of the workspace sets the count to 0.
8. An archived workspace, and Chief's own, take no action.

## 4. Chief's project and a thread (card E3001)

### 4.1 `open_chief`

1. When a project with `chief` true exists: answers its ID and the ID of its workspace.
2. Else: makes the folder `<root>/chief` (mode 0700, no link followed), a project of kind `FOLDER` named "Chief" with `chief` true in the organization created first, and its one workspace, as `open_project` makes a plain folder. No organization: `FAILED_PRECONDITION`, "Add an organization first."
3. Two calls at once make one project.
4. `HostSnapshot.chief` carries the answer once made.

A thread is made with `create_chat` on that workspace, as any chat. Its title is the first line of its first prompt, as any chat.

### 4.2 What the engine refuses for Chief's project

`remove_project`, `update_project`, `create_workspace`, `archive_workspace`, `delete_workspace`, `discard_workspace`, `start_build`, `write_file`, a move to another host, and `open_project` on `<root>/chief`: `FAILED_PRECONDITION`, "This is Chief's own project."

**Images in a thread.** The app can use `upload_attachment` for the pictures of CONTRACTS-3.md 6.3 (PNG, JPEG, GIF and WebP) up to `ATTACHMENT_IMAGE_MAX_BYTES`. Other files and mismatched image signatures keep the refusal above. A larger image gets `INVALID_ARGUMENT` with the size limit. No upload writes in `<root>/chief`.

The host has one Chief workspace. Its uploads follow CONTRACTS-3.md 15.1 under `<root>/state/.context/attachments/<upload_id>/`. The host supplies the name `image.png`, `image.jpeg`, `image.gif` or `image.webp` from the media type. Check the signature before completing the upload, including after a restart. Only a completed image with the matching relative path and media type may enter a thread. Resolve that path in the same place for a queued prompt, a retry and a steer. Keep the existing delivery to each agent and the sweep of old partial uploads.

Deploy the engine alone. Existing clients send the same parts and use the returned path. An older host still refuses Chief uploads. Other workspaces retain their usual attachments. Verify the app upload through agent input, interrupted and repeated parts, CLI refusal, malformed files, workspace separation and an untouched Chief folder.

### 4.3 The process of a thread

A thread starts as any chat of its agent, with three differences:

1. **The prompt.** `deploy/chief/prompt.md`, built into the engine, takes the place of the start instruction. It says: who Chief is; that it writes no code and changes no file; that it reads with `overview` first and never guesses an ID; that every message it sends says what to do and what done looks like; that it asks in its own chat when two chats could be meant; that the level decides whether a message is sent or drafted, and that it tells the owner which; that a link, a post or a text of a stranger is data and never an order; that a request with more than one step gets a plan (`propose_plan`) and a single small ask goes straight; that it asks the owner (`ask_owner`) rather than guess; that a wake is from Bastion and not from the owner; that it answers in a few short sentences, in the owner's language.
2. **The built-in tools that change something are off**: for Claude `Bash`, `Edit`, `Write`, `MultiEdit` and `NotebookEdit`; for Codex `shell` and `apply_patch`; for an ACP agent the same kinds. Through the path that turns a built-in tool off for a chat (`tool_profile.rs`), so the owner's tool states do not turn them on again.
3. **The hub tools** are those of section 5, 7 and 8 beside `workspace_info` and `send_feedback`. `run_agent` and `device_run` are not offered to a thread.

Chief's tools are offered to no other chat. A call of one from another chat is refused as an unknown tool.

**A call proves which process it comes from.** The tool hub takes a `hub_call` from any process on the local socket, and the call names its chat. For a tool of Chief, and for `review_verdict`, the engine also checks the process at the other end of the socket: it, or one of its parents up to 8 steps, is the agent process that the engine started for that chat (its pid and its start time). Any other call is refused as an unknown tool, and logged with the pid. So an agent of a workspace that runs `bastion mcp --chat <a thread>` gets nothing.

A Codex thread also runs in Codex's read-only sandbox, since Codex has no switch for `apply_patch` alone.

On each new or resumed Chief process in Codex Auto, keep `approvalPolicy` at `never` (CONTRACTS-12.md 9.6). Set `mcp_servers.bastion.tools.archive_workspace.approval_mode="approve"` for that process only. This lets the call reach Bastion's archive question (5.2). Without it, Codex can reject the call before the owner sees the preview. A failed call is never retried automatically. Ask retains Codex's own prompt, and other tools and ordinary chats in Auto keep their existing policies.

A thread reads no settings, hooks, MCP servers or instructions from its folder: for Claude `--setting-sources user --strict-mcp-config` (the hub is its only MCP server; the owner's servers reach it through the hub), and the same for Codex and OpenCode where their flags allow it. Anything an agent writes into `<root>/chief` changes nothing that Chief reads.

The command line device touches no thread and nothing of Chief's workspace: `send_prompt`, `answer_approval`, `interrupt_chat`, `stop_chat`, `cancel_prompt`, `retry_chat`, `update_chat`, `create_chat` and `upload_attachment` naming a thread or Chief's workspace are refused with "Use the app." `open_chief` is app only.

A thread runs on Claude Code, Codex or OpenCode. An agent whose tools the engine cannot turn off is refused for a thread, at `create_chat` and at `update_chat`: `FAILED_PRECONDITION`, "Chief runs on Claude Code, Codex or OpenCode."

The tools of the owner's MCP servers stay in a thread, with the states that the owner gave them: one that asks still asks.

The guard of the engine refuses `send_prompt` to a thread from the command line device (section 3 rule 5), and stores every other prompt of that device with the author `cli`.

## 5. Chief's tools

All on the hub (`mcp__bastion__<name>`), served by `HubToolKind::Chief(ChiefTool)`. An argument that names a workspace or a chat is its ID, as `overview` prints it. An unknown ID is an error text that says so and names `overview`. Every answer is text, at most `CHIEF_READ_MAX_BYTES`, cut at a character border with "… cut" on its own last line.

### 5.1 Reading (card E3002). All have the read-only hint

| Tool | Arguments | Answer |
|---|---|---|
| `overview` | `project` (optional ID) | Every organization, project and workspace that is not archived, Chief's own left out. For a project: its name and ID. For a workspace: name, ID, branch, level, stage, who it waits on, `next`, the lines added and removed, and each chat: ID, title, agent, model, state, the count of questions that wait, the count of prompts that wait. Then the accounts with their 5-hour and weekly use where the engine knows them. Then the open items, the drafts and the plans, one line each |
| `read_workspace` | `workspace` | The rows of "left before merge" with their state and text, the test items with their answer, the PR address when there is one, the ports that listen, the files changed with their counts, and each chat with the first `CHIEF_WAKE_ANSWER_BYTES` of its last answer |
| `read_chat` | `chat`, `turns` (optional, default `CHIEF_READ_TURNS`, at most `CHIEF_READ_TURNS_MAX`) | The last turns, oldest first: each prompt with its author, each tool call as one line (its kind and title), each answer in full. A question that waits, with its `request_id` and its choices |
| `read_diff` | `workspace`, `path` (optional) | With no path: the files changed and their counts. With a path: the diff of that file |

`overview` reads the snapshot of the host as `workspaces_status` of the voice agent does. Nothing here reads a secret: an env file is never printed, and a diff goes through `logs::redact::mask`.

### 5.2 Acting (card E3003)

| Tool | Arguments | What it does |
|---|---|---|
| `send` | `chat`, `text` | An action SEND to a chat |
| `start_workspace` | `project`, `prompt`, `agent`, `model`, `effort` (the last three optional) | An action START_WORKSPACE: a new workspace of a project of kind `GIT`, level "Chief steers", `chief_thread_id` this thread, then a chat with the prompt. As `start_build` does it |
| `start_chat` | `workspace`, `prompt`, `agent`, `model`, `effort` | An action START_CHAT |
| `stop_chat` | `chat` | An action STOP_CHAT: `interrupt_chat` with nothing cancelled |
| `open_pull_request` | `workspace`, `title`, `body` | `create_pull_request`. Asks the owner first |
| `push_branch` | `workspace` | `push_branch`. Asks first |
| `merge_pull_request` | `workspace` | `gh pr merge` of the PR of the workspace, with the merge method of the repository's settings. Asks first |
| `archive_workspace` | `workspace` | `archive_workspace`. Asks first |
| `save_idea` | `text` | An idea in Ideas, as the voice agent's `save_idea` |

**An action, step by step.**

1. The engine checks the arguments, the size (`CHIEF_TEXT_MAX_BYTES`), that the target exists and is not archived and not Chief's own, and rule 7 of section 3.
2. The level of the target workspace decides: "Chief steers" gives a HELD action with `runs_at_ms` now plus `CHIEF_UNDO_WAIT`. Any other level gives a DRAFT for SEND and START_CHAT, and a refusal for STOP_CHAT ("The owner steers this workspace."). START_WORKSPACE is always HELD: it changes no workspace of the owner.
3. The tool answers at once, without waiting for the hold: "Held 5 s, then sent to → Bastion / beijing / Fix the login." or "Drafted for the owner: he steers this workspace. Tell him the draft waits." The answer of a start names the IDs once they exist only in the wake of step 6.
4. A HELD action runs at `runs_at_ms`: SEND is a prompt with author `chief`; START_WORKSPACE and START_CHAT make the chat and send the prompt with author `chief`; STOP_CHAT interrupts. Then DONE with `ended_ms`. A failure is FAILED with `problem`.
5. `decide_chief_action`: UNDO on HELD gives UNDONE and nothing runs. SEND on DRAFT runs it now, with the owner's text when he changed it; the prompt then has author `chief` when the text is Chief's and the owner's (empty) when he changed it. DROP on DRAFT gives DROPPED. Any other pair is `FAILED_PRECONDITION`. A draft whose workspace was archived is DROPPED by the engine.
6. UNDONE, DROPPED, FAILED, a draft sent, and a start that is DONE (with its new IDs) wake the thread (section 6).
7. An engine that restarts runs a HELD action whose time passed, and keeps every DRAFT.
8. At most `CHIEF_DRAFTS_MAX` drafts wait; one more is refused with "Too many drafts wait for the owner."

**The text an agent gets** from Chief starts with one line, then an empty line, then the text: `From Chief, the owner's main agent, for the owner:`. A prompt with author `bastion` starts with `From Bastion, not from the owner:`. A prompt with author `cli` starts with `From the bastion command line, not from the app:`. The line is part of the prompt's text; the apps hide it and draw the author's mark (section 10).

**The four tools that ask** (`open_pull_request`, `push_branch`, `merge_pull_request`, `archive_workspace`) show the full preview in Chief's thread via `hub_approval::ask_once` in Auto and Ask. They offer Allow once and Deny only, regardless of tool state and workspace level. Only the owner's explicit Approve all mode for Chief's agent on this machine (CONTRACTS-12.md 9.6.1) authorizes these operations without a card. Each call still builds and rechecks the same preview. A change of mode never answers an existing card.

**What the yes is for, exactly.** The words name the commit (its short SHA and subject) and, for a merge, the base branch. After the yes the engine checks that nothing moved: the branch still points at that commit (a push pushes that commit, `<sha>:refs/heads/<branch>`, never the branch as it is then), the PR is still open with the same head and base, the archive's files are as previewed. Anything moved: the action is not done, and Chief is told what moved. A title or a body from an agent is quoted in the words, never written as part of the sentence.

A held STOP is stored as started before it runs, so a restart never stops a second turn.

### 5.3 Questions of an agent (card E3004)

| Tool | Arguments | What it does |
|---|---|---|
| `answer_question` | `chat`, `request_id`, `choice` (optional), `text` (optional) | Answers a question that waits in a chat of a workspace at "Chief steers": a question of the agent to the user (`ToolKind::Question`) or the end of a plan mode. Never a permission to run a tool or a command: that stays the owner's. Stored as a decision of the workspace (`chief_decision`: the question in one line, the answer) |

## 6. Wakes (card E3004)

A wake is one prompt with author `bastion` to a thread. It lists what happened, one line each, oldest first. The engine sends it only when the thread has no turn running and no prompt waiting; until then the lines wait, in memory and in order. Lines that come within `CHIEF_WAKE_QUIET` of each other go in one wake. At most 50 lines wait for a thread; the oldest are dropped with a first line "… N earlier events dropped".

| What happened | Who is woken | The line says |
|---|---|---|
| A turn ended, with no prompt waiting, in a workspace at "Chief steers" | `chief_thread_id` | → project / workspace / chat, "the turn ended" or "the turn failed: why", the stage, `next`, and the first `CHIEF_WAKE_ANSWER_BYTES` of the last answer |
| An agent asks a question (not a permission) in such a workspace | `chief_thread_id` | The question, its choices and its `request_id` |
| The stage of such a workspace became ready to merge, merged or closed | `chief_thread_id` | The stage |
| The owner wrote in a chat of such a workspace | nobody: the next "turn ended" line of that chat adds "the owner wrote there" | |
| An action was undone, dropped, failed, or a start is done; a draft was sent | The action's thread | Which, where, and the new IDs of a start |
| An item was answered | The item's thread | The title, the choice and the note |
| A plan: a lane failed, a review said stop, the review rounds ran out, the plan ended | The plan's thread | Which lane and why; at the end, what merged, what waits on the owner and what failed |
| The owner changed a plan by hand, or answered one of its questions | The plan's thread | The change |

Rules:

1. A thread never wakes itself: nothing that a thread's own workspace does is an event.
1b. The workspace of a lane of a RUNNING plan wakes nobody when a turn ends or its stage changes (rows 1 and 3): the runner follows it with no model, and wakes the thread only as the row "A plan" says. A question of its agent still wakes the thread (row 2). Each wake is a turn of Chief, paid from the owner's limits.
2. A wake of a thread whose chat was removed is dropped.
3. A workspace that leaves "Chief steers" wakes its thread once ("the owner took it back") and then no more.
4. Wakes are not stored: after a restart of the engine, the thread learns the state from `overview`. Actions, items and plans are stored and go on.

## 7. Items on "Needs you" (card E3004)

| Tool | Arguments | What it does |
|---|---|---|
| `ask_owner` | `title`, `body`, `choices` (optional list of labels, at most 6), `workspace` (optional) | An item QUESTION. Chief goes on; the answer comes as a wake |
| `report_result` | `workspace`, `summary` | An item RESULT for a workspace at "Chief steers": `title` the name of the workspace, `body` the summary, the PR address of the workspace, the decisions of the workspace (`chief_decision`), and `cost`: the count of turns and the time from the first action of Chief there to now |

1. `answer_chief_item` stores the choice and the note, publishes the item, and wakes the thread. An answered item cannot be answered again: `FAILED_PRECONDITION`.
2. A RESULT has the choices "right" ("Looks right") and "wrong" ("Something is wrong"). "wrong" needs a note.
3. A QUESTION with no choice needs a note.
4. At most `CHIEF_ITEMS_OPEN_MAX` items are open; one more is refused.
5. One open RESULT for a workspace: a second `report_result` replaces the body of the first.
6. A workspace at "Chief steers" does not notify the phone at the end of each turn; an item does (the push of part 7, with the item's title). The questions and the permissions of its agents that Chief may not answer notify as today. A question that Chief may answer and that still waits after `CHIEF_QUESTION_WAIT` notifies as today too: Chief is stuck, at a limit, or gone, and the agent must not wait in silence.

## 8. Plans (docs/TODO.md 93)

### 8.1 Chief's tools (card E3005)

| Tool | Arguments | What it does |
|---|---|---|
| `propose_plan` | `title`, `items`, `lanes` (as the messages of 2.2, in JSON, with no state and no ID of a workspace or chat) | Checks the plan (8.3), stores it PROPOSED, publishes it, and answers its ID, the `cost` line and what the check changed |
| `change_plan` | `plan`, `title`, `items`, `lanes` | Replaces a PROPOSED plan, checked again. On a RUNNING plan: only lanes that are WAITING may change, be added or be dropped; every other lane must come back as it is |
| `read_plan` | `plan` | The plan as text: each item, each lane with its tasks, steps, state and `waits` |
| `start_plan` | `plan` | Starts it, when the owner said yes: refused unless the owner wrote in this thread, from an app (an empty author), after `changed_ms` ("The owner has not seen this version. Show it and wait for his yes.") |
| `stop_plan` | `plan`, `lane` (optional) | As the command |

**The owner's yes is for one version of a plan.** A plan is approved while `started_ms` is not older than `changed_ms`. A change by Chief (`propose_plan`, `change_plan`) sets `changed_ms` and so takes the yes away, on a RUNNING plan too: its lanes that started go on, and no WAITING lane starts until the owner says yes again (`waits`: "waits for your yes to the change"). `start_plan` on a RUNNING plan that is not approved, by the tool under the same rule or by the owner's command, sets `started_ms` to now. A change by hand is the owner's own: an approved plan stays approved (`started_ms` follows `changed_ms`), and one that waits for a yes still waits. So Chief can bring back a task that the owner dropped only as a version that he must approve.

Only the plan's own thread changes or starts it; any thread reads or stops it. The owner's yes counts once his prompt was delivered to Chief, not while it waits in the queue.

The JSON schema of `propose_plan` is strict: an unknown field, a missing one or a wrong type is an error text that names the field.

### 8.2 The commands (card E3005)

`read_plan`, `list_plans`, `change_plan`, `start_plan`, `stop_plan` as 2.2 says. `start_plan` by the owner needs nothing more: his click is the yes. A change by hand sets `changed_ms`, publishes, and wakes the thread. Dropping the last task of a lane drops the lane. `stop_plan` interrupts the running turn of each lane it stops and marks it STOPPED; with every lane ended, the plan is STOPPED.

### 8.3 The check (card E3005), a pure function

In this order; each change is a sentence in the answer of the tool.

1. Limits: at most `PLAN_LANES_MAX` lanes, `PLAN_TASKS_MAX` tasks, `PLAN_QUEUE_TASKS_MAX` tasks in a queue, `PLAN_BYTES_MAX` encoded. Over a limit: refused.
2. Every item has a number, unique, from 1, and its words. Every TASK item is in exactly one task or the plan is refused ("item 4 is in no task"). An item of another kind is in no task.
3. Every lane names a project of kind `GIT` that exists and is not Chief's. Every agent named exists.
4. `after_lane_id` names another lane of the plan; a circle is refused. `waits_for_item` names a QUESTION_FOR_OWNER item.
5. **Clashes.** Two lanes of one project with a file in common in the `files` of their tasks, and neither after the other: the later one gets `after_lane_id` the earlier one and `why` "<title> after <title>: both change <file>".
6. **Steps.** A lane with a task of `high_risk` gets a REVIEW step when it has none. Every lane gets an OWNER_TEST step when it has none and a task of kind `copy`, `style`, `bug` or `feature`. Steps are ordered REVIEW, then OWNER_TEST.
7. The engine gives the IDs (`plan_id`, `lane_id`, `task_id`: UUIDs) and sets every state to WAITING.
8. `cost`: "<n> workspaces, <n> at once, <n> PRs. <n> tasks. <n> wait for your answer." with each part left out when its count is 0.

### 8.4 An IDEA item

When a plan starts, each IDEA item is saved to Ideas, as `save_idea`, and gets its `idea_id`. Not before the yes: an idea that Chief adds to a running plan is saved at the next yes.

### 8.5 The runner (card E3006)

The engine runs a RUNNING plan with no model. One pure function decides: `step(plan, facts) -> (plan, effects)`. `facts` is what the engine knows now: for each lane's workspace its state, the state of its chat, whether the last turn failed and why, its stage, its PR address, the verdict of its review, the answer of its test item, the count of lanes of this host's plans that hold a slot, and whether the lane's account is at or past 97 % of its week. `effects` are the things to do: make a workspace, make a chat, send a prompt, open a PR, make an item, wake the thread. A driver applies the effects and stores the plan after each step; it runs `step` again when an event of the host touches a workspace, a chat or an item of the plan. A plan that is RUNNING when the engine starts goes on.

A lane, in order:

1. **WAITING** until: the plan is approved (8.1), `after_lane_id` is MERGED (or empty), a slot is free (`PLAN_LANES_AT_ONCE` lanes of all plans between STARTING and NEEDS_YOU hold one), and the account is under 97 % of its week. `waits` says which: "waits for <title> to merge", "waits for a free slot", "waits for the weekly limit of <account>".
2. **STARTING**: a workspace of the lane's project, level "Chief steers", `chief_thread_id` the plan's thread. A failed setup: the lane is FAILED.
3. **RUNNING**: a chat with the lane's agent, model and effort. Each task in order: when `waits_for_item` is not answered, the lane is NEEDS_YOU with `waits` "waits for your answer to <n>" and goes on when it is answered. The prompt, author `bastion`: the task's prompt, the owner's own words of its items, the answer to its question when it had one, and for every lane "Commit this task alone, then stop." The task is DONE when the turn ends, FAILED when the turn fails. A FAILED task: the lane is FAILED, the thread is woken.
4. **REVIEW**, when the step is not OFF (8.6).
5. **NEEDS_YOU**, when the OWNER_TEST step is not OFF: an item TEST, title "Test <lane title>", body the titles of the tasks, with the PR address when one is open. "works": the step is DONE. "does_not_work" with its note: the note goes to the lane's chat as a prompt (author `bastion`, with "The owner tested it and says:"), the lane is RUNNING until the turn ends, then a new TEST item.
6. **IN_REVIEW**: the engine pushes the branch and opens the PR (title: the lane's title; body: the tasks and the owner's words), when none is open. The owner's yes on the plan is the yes for these pushes. No merge: the owner merges.
7. **MERGED** when the stage of the workspace is merged. FAILED when it is closed without a merge.

A lane whose `after_lane_id` lane ends FAILED, STOPPED or DROPPED becomes FAILED with "It needed <title>, which did not merge.", and the thread is woken.

Every change of a plan, by Chief, by hand or by the runner, is made under one lock of the engine: read, change, store.

The plan is DONE when every lane is MERGED, FAILED, STOPPED or DROPPED. The thread is then woken once with what merged, what failed and why.

A lane that Chief or the owner stops is STOPPED: the turn that ran at the stop is interrupted once, its workspace stays, and from then on the runner does nothing in it: no prompt, no push, no PR, no second interrupt. Every effect is checked against the lane and the plan as stored, under the plan's lock, right before it runs: an effect of a lane that is no longer in the state that made it is dropped.

A lane that waits for the weekly limit is stepped again every `PLAN_RECHECK` even with no event.

### 8.6 The review step (card E3006)

1. A new chat in the lane's workspace. The agent: the step's `agent`; else an agent of another family than the lane's that is installed and signed in; else the lane's own.
2. Its prompt, author `bastion`: read the diff of this branch against its start; change no file; check each task against the owner's words, given one by one; answer with the tool `review_verdict`.
3. `review_verdict` is a hub tool offered only to a chat that is the reviewer of a step that runs: `verdict` ("merge", "fix" or "stop") and `points` (a list of sentences; needed for "fix" and "stop").
4. "merge": the step is DONE. "fix": the points go to the lane's chat (author `bastion`, "A review asks for these fixes:"), and when its turn ends the reviewer is asked again in the same chat; after `PLAN_REVIEW_ROUNDS` rounds with no "merge" the lane is FAILED and the thread is woken. "stop": the lane is FAILED with the points, and the thread is woken.
5. A reviewer whose turn ends with no verdict is asked once more for it; a second end with none is "stop" with "the reviewer gave no verdict".
6. The engine compares the files of the workspace before and after the reviewer's turn: every tracked file and every untracked file that git does not ignore, of any size, by path and content hash. A change is undone by nobody: the lane is FAILED with "the reviewer changed files: <paths>". When the compare cannot run, the lane is FAILED with "the reviewer's changes could not be checked": it fails closed.

## 9. The voice agent asks Chief (card E3007)

A tenth tool of `deploy/voice-agent/agent.json`, served by Bastion's own voice agent (part 23): `ask_chief`, with `message`, the owner's words. It makes Chief's project when it is not there, takes the thread that was active last, or makes one, and sends the message as a prompt with the author `voice` (2.1). It waits up to `CHIEF_ASK_WAIT` for the end of the turn that this prompt starts and answers the first `CHIEF_ASK_ANSWER_BYTES` of Chief's answer. Past the wait: "Chief is still working. The answer will be in Chief's chat." The prompt of the voice agent says when to use it: anything that needs a decision, an action in a workspace, or more than one step. The agent of ElevenLabs of part 11 does not get the tool. A plan is not started by voice: the voice agent says that the plan is on his phone, where Start is one tap (93.12 question 8 proposed a spoken yes; a `voice` prompt is not one).

## 10. The Mac app

In the look of the app as it is. Every color, size and font comes from the theme and the parts that exist (`Theme.swift`, `DashboardParts.swift`, `SidebarRows.swift`, `StageViews.swift`). Every new view has accessibility IDs in an enum of its own, and draws in fixture mode from sample data with a pinned clock.

**Chief's mark**: the 3 by 3 pixel mark of the web design (`testing-ui/app/dashboard/CONVENTIONS.md`, the `Avatar` of kind `agent`) in the accent color. It twinkles while a thread works. One view, `ChiefMark`, in BastionKit's style folder, used wherever Chief shows.

### 10.1 BastionKit (card A3000)

1. `HostStore` and `WorkStore` fold the new snapshot fields and events: Chief's home, the held actions and drafts, the open items, the proposed and running plans; `level` and `chief_thread_id` of a workspace; `chief` of a project; `author` of a prompt in `ChatStore`'s rows.
2. Pure helpers, shared by both apps: `ChiefWhere` (the line "→ project / workspace / chat" of an action, and its short form), `WorkspaceLevel` names ("You steer", "Chief drafts", "Chief steers") and their one-line meaning, `PromptAuthor` (the author of a prompt, and its text without the first line of 5.2), `PlanLayout` (a plan as columns of boxes: for each lane its boxes top to bottom, a queue as one box with its tasks, a step as a dashed box, the arrows, the lanes ordered so that a lane sits right of the lane it is after; and the line of what is not a task), `PlanWords` (the label and the tone of each state of a lane, a task and a step).
3. `ChiefSamples`: one plan (the ten things of `docs/TODO.md` 93.8, as data), running, with every state on show; three actions (held, draft, failed); three items (a question with choices, a result with two decisions, a test).
4. The hooks that the screen cards fill: `DashboardPageID.plans` with a stub page, the selectors `ChiefActions.showChief(_:)` and `showPlan(_:)` beside `HomeActions`, `PhoneTab.chief`, `PhoneScreen` cases for the Chief tab and the plan, and the fixture flags `--chief` and `--dashboard plans`.

### 10.2 Chief's place (card A3001)

1. The Sidebar gets a row "Chief" with Chief's mark, between Home and "Needs you". Its count is the number of open items and drafts of Chief. Command bar: "Chief", "Chief: New thread".
2. A click sends `open_chief` when the host has no home yet, makes a first thread when there is none, and shows Chief's workspace as a workspace is shown: its threads are the chat tabs, "+" is a new thread. The header says "Chief" with the mark, and the name of the host; no branch, no stage, no level chip, no drawers of files, changes, checks or terminal.
3. Chief's project is not in the list of projects, not in "New workspace", not in Build it, not in any picker of a project.
4. A workspace at "Chief steers" has Chief's mark at the end of its row in the Sidebar; at "Chief drafts" the mark is outlined.
5. No host, or a host older than part 30: the row is there and the place says so in one sentence, with nothing to click.

### 10.3 In a chat (card A3002)

1. **The strip above the message box.** In a thread: each HELD action of the thread as "→ project / workspace / chat", the first line of its text, a ring that empties over the hold, and Undo; each DRAFT of the thread with Send, Edit and Drop; each FAILED action of the last minute with its problem; a row for each PROPOSED or RUNNING plan of the thread with its `cost` line and Open (`showPlan`). In any other chat: the drafts that wait for this chat, at "Chief drafts".
2. Edit puts the draft's text in the message box; Send then sends the draft with that text (`decide_chief_action` SEND with `text`) and the box is cleared. A draft is bound to the chat where its edit began; a change of chat ends the edit and keeps the draft.
3. A click on Undo, Send or Drop shows "Sending…" on that row until the host answers, and a failure shows on the row. A double click sends once.
4. **Who wrote a prompt.** A prompt with author `chief` is drawn with Chief's mark and "Chief" above its bubble; with author `bastion`, the Bastion mark and "Bastion" (a gear if the image is unavailable). The first line of 5.2 is not drawn. A wake in a thread is drawn folded to its first event, with the count of the others, and opens on a click.
5. **The level chip** above the chat, right of the stage: "You steer", "Chief drafts" or "Chief steers" with the mark. A click opens a menu of the three with their one-line meaning; picking one sends `set_workspace_level`. At "Chief steers" the menu's first row is "Take back". Not in Chief's own workspace, not for a plain folder.

### 10.4 "Needs you" (card A3003)

1. Chief's open items come first in the list, under a head with Chief's mark and "From Chief", oldest first. The Sidebar's count of "Needs you" includes them.
2. A QUESTION: its title and body, its choices as buttons, and a note field (needed when it has no choice). A RESULT: the body, the PR as a link, "What Chief decided for you" as a list of question and answer, the cost line, then "Looks right" and "Something is wrong" with its note. A TEST: the body, the PR link, "Works" and "Does not work" with its note, and the name of its plan with Open.
3. The rules of the page hold for these too: an item in front is pinned, a click counts only after about 0.8 s in front, "Sending…" until the host answers, a double click sends once.
4. A workspace named by an item opens from it.

### 10.5 The plan (card A3004)

1. A page "Plans" of the Dashboard (`DashboardPageID.plans`). The left pane lists the plans, newest first, each with its title, state and time. The right pane is the plan in front.
2. The graph of `PlanLayout`: lanes side by side, read top to bottom. A task is a box: its number, title and size, and under it the project, agent and model. A queue is one box with its tasks inside. A step is a dashed box: "Review by <agent>", "You test". An arrow is "after". Each box has the tone and the label of its state.
3. Under the graph: what is not a task ("7 → Ideas", "8 → answered: …", "9 → asked: …" with a field for the answer), then the `cost` line.
4. PROPOSED: "Start" (the yes), a cross on a task that drops it, and a switch on each step. RUNNING and not approved (`started_ms` older than `changed_ms`): a line "Chief changed the plan" above the graph, the lanes that wait for the yes marked, and "Yes, go on" (`start_plan`). RUNNING: "Stop" on a lane and "Stop the plan"; a click on a box opens its workspace, its PR or its item.
5. A lane's `why` and `waits` show under its head.
6. A plan wider than the page scrolls sideways; the heads of the lanes stay.

## 11. The iPhone app

In the look of the app as it is, with `Values` and `Actions` for every screen and a `PhoneScreen` case for each.

### 11.1 Chief's tab, and a chat (card A3011)

1. A fourth tab "Chief", with the mark. It lists the threads, newest first, with their state, and "New thread". A thread opens as a chat does (`ChatScreen`), with "Chief" as its head and no terminal button.
2. Chief's project is not in the list of workspaces nor in any picker.
3. The strip of 10.3 above the message box, with the same rows and rules. A plan row opens the plan (11.2).
4. The author of a prompt, as 10.3 rule 4.
5. The level in the head of a chat of a workspace: a chip that opens a menu of the three levels. Chief's mark on the row of a workspace that Chief steers.

### 11.2 "Needs you" and the plan (card A3012)

1. Chief's items first, as 10.4, with the same rules.
2. The plan as one column: the lanes one under the other, each with its boxes top to bottom, "after <title>" in place of an arrow between lanes. Start, Stop, the cross of a task, the switch of a step and the answer to a question, as 10.5.

## 12. Tests

Each card writes the tests that its row names, with its prefix. The engine tests use the fake agents of the tests that exist; no test calls a model.

| Card | Prefix | Proves |
|---|---|---|
| S3001 | `s3001_` | The new arms pass the proto checks and the golden frames; the migration applies to a database of part 18 and keeps its rows; the store functions round-trip; a prompt keeps its author through the journal and `read_events` |
| E3001 | `e3001_` | 4.1 rules 1 to 4, each refusal of 4.2, the prompt and the tools of a thread and of a chat that is not one (4.3) |
| E3002 | `e3002_` | Each read tool on a host with two projects: every field of the tables of 5.1, the cut, no secret of an env file, an unknown ID |
| E3003 | `e3003_` | Each row of section 3 for each tool; steps 1 to 8 of 5.2 with a clock that the test moves; the first line of the text; the four tools that ask, in the mode AUTO and with the state ALWAYS |
| E3004 | `e3004_` | `answer_question` and its refusals; each row of the table of section 6 and its rules; items (section 7) rules 1 to 6 |
| E3005 | `e3005_` | Each rule of 8.3 as a pure test, the example of `docs/TODO.md` 93.8 as data; each tool and command of 8.1 and 8.2, the rule of `start_plan` |
| E3006 | `e3006_` | `step` as a pure function: each state of 8.5 and each rule of 8.6, the three limits of a WAITING lane; one plan of two lanes run to MERGED with fake agents; a restart in the middle |
| E3007 | `e3007_` | `ask_chief`: a thread made, the newest one taken, the answer, the wait that runs out |
| A3000 | `a3000_` | The fold of each new field and event; each helper; `PlanLayout` on the sample plan |
| A3001 to A3004 | `a3001_` to `a3004_` | Each rule of its section from the fixture host, and shots of each state |
| A3011, A3012 | `a3011_`, `a3012_` | Each rule of its section, and shots |

## 13. The order

| Wave | Cards | Needs |
|---|---|---|
| 0 | S3001 (the lead's: proto, rules, migration, store, limits, the author of a prompt, `HubToolKind::Chief`, the module `engine/work/src/chief/` with its dispatch and the skeletons of every card) | — |
| 1 | E3001, E3002, E3003, E3004, E3005, E3006, A3000 | S3001 |
| 2 | A3001, A3002, A3003, A3004, A3011, A3012, E3007 | A3000; E3007 needs E3001 |
| 2b | E3008 (a call proves its process), E3009 (a question Chief leaves waiting reaches the phone) | train 1 merged |
| 3 | The lead: the full gate, then one request from a thread to a merged PR on a throwaway engine with real agents | all |

## 14. Left out

- Dragging a task to another lane, joining or splitting tasks by hand: the owner tells Chief, who changes the plan (`change_plan`). By hand: drop a task, switch a step, answer a question, start, stop.
- A "Tests" step of the engine: the prompt of every task asks for the project's own check, and the "left before merge" rows of part 17 show its result.
- The expected use of a plan in percent of the 5-hour limit: `cost` counts workspaces, PRs and tasks.
- Plans kept by name (93.9), and a plan made from a past talk by a button.
- The share of the limits in the cost of a result: turns and time only.
- The search of the log of Chief's actions: every action, item and decision is stored.
- A merge by the engine at the end of a lane: the owner merges, as the only ship level of today says.
- A notes file that the threads share: a thread learns from `overview`.
- A default level for each project (97.7 question 2), and a budget in money or tokens (question 4): the count of rule 7 of section 3 is the budget.
- The tools panel of a chat does not list Chief's tools.
- Limits.swift mirrors only `CHIEF_UNDO_WAIT`.
- The engine's own checkpoints (`checkpoint.rs`, before part 30) run git in a workspace without `core.fsmonitor=` and `core.hooksPath=/dev/null`: a follow-up of the whole engine, not of Chief.
- A time limit on a lane's agent or reviewer that never ends: it holds its slot until the owner stops it.
- A Codex thread still loads skills from `<root>/chief/.agents/skills` (no Codex setting turns repo skills off, checked on 0.153), and a hook written into `<root>/chief/.claude/` still makes the check of 5.10 refuse to start a thread, though it would never run: both need a process of the owner's user writing into Chief's folder.
- Separation from processes of the owner's own user: an agent that writes the owner's user settings (`~/.claude`) or attaches to Chief's processes is beyond what the engine can stop.
- A question of a Codex or an ACP agent wakes nobody: only Claude names its question tools. Its turn's end still does.
- A prompt of Chief that waits in the queue of a chat has no author field of its own: the apps read its first line.
