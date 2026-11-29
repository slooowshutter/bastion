# Bastion: contract of part 17, daily use

**What it builds.** What the owner needs to work in Bastion every day instead of Conductor (notes `notes/2026-11-25-owner-notes-daily-use.md`, du-1 to du-5). Wave 1 fixes the daily loop of the owner's own workflow (new workspace, chat, diff, PR, archive): nothing waits in silence (section 2), every long wait shows its steps (section 3), and the first run asks for nothing that the Mac already has (section 4). Wave 2 (sections 6 and after) gives each workspace its stage and what is left before merge (`docs/TODO.md` 35) and makes "Needs you" (`docs/TODO.md` 30) a page.

**Cards of wave 1.** E1701, E1702, E1703 (engine), A1701, A1702, A1703, A1704 (Mac and iPhone). No two cards change the same file. The lead wrote the limits (section 1, both files), the protocol block (section 3.1) and its arm in `HostStore`; a card does not change them.

**Protocol rules** (as parts 9 to 12): the new arm `HostEvent.command_steps` (32) is at the end of its `oneof`, protocol 2 only (CONTRACTS-7.md 6.5). A connection of version 1 never gets it (`HostNumbers::number` in `engine/net/src/version.rs` skips it, as the pairing arms).

**Words.** Every text a person reads says Bastion (the owner, 21 Nov). Since 28 Nov the code, the files and the IDs say Bastion too.

## 1. Limits

Written once in `engine/core/src/limits.rs` and once in `apple/BastionKit/Sources/BastionKit/Limits.swift` (by the lead).

| Name | Value | What |
|---|---|---|
| `COMMAND_STEPS_EVERY` | 250 ms | At most one `command_steps` of a command in this time; the latest state is always sent at the end of each period (3.2) |
| `COMMAND_STEP_DETAIL_MAX_BYTES` | 200 | `detail` of one `CommandStep`, cut at a character boundary |
| `GIT_CAUSE_MAX_BYTES` | 300 | The cause of a git failure given to the app (2.2 rule 3); Rust only |
| `SLOW_HINT_AFTER` | 5 s | A wait of the app says at once what it waits for, and after this time also how long and the likely cause (2.3) |

Existing limits used here: `FOLDER_ACCESS_WAIT` (5 s, the look at a folder), `TOOL_TIMEOUT` (120 s), `CLONE_TIMEOUT` (1800 s).

## 2. Nothing waits in silence (bugs 3 and 7 of `docs/BUGS.md`)

### 2.1 Why

On 20 and 23 Nov every git call of the engine into `~/Documents` waited for a macOS grant that nobody could click on the host, 120 s each, so the Changes drawer said "Loading…" and the first prompt said "Queued" with no reason (bug 7). The stable signature of 23 Nov (`deploy/signing-keychain.sh`) keeps a grant once given, but a new host, a revoked grant or a moved folder brings the same silence back. Bug 8 (an expired Claude login) is fixed by part 12 (CONTRACTS-12.md 7).

### 2.2 The engine (E1701)

1. **Look before git.** Before the listing of the places below a workspace for a Claude start (`claude_below`, CONTRACTS-5.md 5.10), before the checkpoint before a prompt (`deliver` in `engine/work/src/chats.rs`, through `engine/work/src/chats/checkpoints.rs`) and before `diff_workspace` (`engine/work/src/review.rs`), the engine looks at the worktree folder and at the git folder of its project's main clone with `check_folder_access` (`engine/work/src/engine.rs`, CONTRACTS-2.md 5.3b; its table joins looks, so a poll every `LIST_POLL_INTERVAL` starts no new thread while one waits).
2. **A look that fails** ends the command at once with the error of the look (its text says where to allow `bastiond`, and holds no path of the host). For the diff: that error, not "git could not make the diff". For the checkpoint: no git call runs; the warning notice of the checkpoint says "The checkpoint before this prompt could not be made: " and the text of the look; the prompt is delivered as today after a failed checkpoint.
3. **A git call that fails** gives its cause to the app. The diff's error and the checkpoint's notice end with ": " and the last non-empty line of git's stderr, with the worktree folder written as "the workspace" and the home folder as `~`, cut to 300 bytes at a character boundary. The engine's log keeps the whole stderr as today.
4. Tests `e1701_`: a look that fails ends the diff and the checkpoint within `FOLDER_ACCESS_WAIT` plus 1 s (a test look that never answers, as the tests of 5.3b do) and starts no git process; the texts of rules 2 and 3; a path of the host never in a text; a diff and a checkpoint that work are unchanged.

### 2.3 The Mac app, Changes and Queued (A1701)

1. **Changes while no diff has come:** "Reading the changes on <machine>…" at once. After `SLOW_HINT_AFTER`, a second line in the secondary color: "No answer from git for <n> s. macOS may be waiting for an approval on <machine>." (n counts live, whole seconds). `<machine>` is the name the machine has in the app.
2. **Changes after an error:** the engine's message as it comes (it now holds the cause, 2.2 rule 3) and "Try again", as today.
3. **A queued prompt** says why it waits, in the place of the bare word "Queued":
   - The workspace is not ready: "Starts when the workspace is ready · <step text>" (`WorkspaceList.stepText`).
   - A turn of this chat runs: "Sends when this turn ends".
   - Else, after `SLOW_HINT_AFTER`: "Waiting for <machine> · <n> s".
4. Tests `a1701_`: each text, the switch after `SLOW_HINT_AFTER` with a test clock, the machine name.

### 2.4 Machines that need an update (A1702)

1. The row of a machine whose engine answered "update required" (`ConnectionState.rejected(.updateRequired)`) shows the state "Needs an update", not "Not connected", in Settings › Machines and in the Machines menu of the status bar, and keeps it while card A977 tries again every minute. The reason line ("Update Bastion on <machine>." or "Update Bastion on this Mac.") is shown under the name, not only in the tooltip.
2. Its "…" menu gets "Update…", first, which opens "Add a machine" as `openAddMachine()` does today (it runs `install --update` when it finds the machine's record).
3. The iPhone's Machines sheet shows "Needs an update" and the line "Update Bastion on <machine> from your Mac."
4. Tests `a1702_` (Mac) and `A1702` UI or unit tests on the iPhone side: the state of each case, the reason line, the menu item.

## 3. Every long wait shows its steps (bug 5, `docs/TODO.md` 34)

### 3.1 The protocol block (written by the lead)

```proto
// HostEvent, arm 32. Not kept in the snapshot. Never on protocol 1.
CommandSteps command_steps = 32;

message CommandSteps {
  string command_id = 1;            // the command these steps belong to
  repeated CommandStep steps = 2;   // every step, in order, PENDING until it starts
  bool done = 3;                    // the command ended: its result follows or came
}

message CommandStep {
  string id = 1;                    // a fixed ID among the steps of its command
  StartStepState state = 2;         // PENDING, RUNNING, DONE, FAILED (part 12)
  string detail = 3;                // one line; when FAILED, the cause
  optional uint64 duration_ms = 4;  // set when DONE or FAILED
}
```

The app keeps the latest `CommandSteps` of each command in `HostState.commandSteps` (by `command_id`, emptied by a snapshot).

### 3.2 Clone from GitHub (E1703)

1. `clone_project` sends `command_steps` with the `command_id` of its command on the `host` stream. The steps, in order:

   | ID | Shown as | Detail while it runs |
   |---|---|---|
   | `check` | Checking the folder and the login | — |
   | `clone` | Cloning `<owner>/<repo>` | git's progress line, for example "Receiving objects 42% (1,204/2,866)" |
   | `open` | Opening the project | — |

2. One event when the command begins (`check` RUNNING), one at each change of a step's state, and progress at most once per `COMMAND_STEPS_EVERY` for the command, the latest state always sent at the end of each period. The last event has `done` true. Each event is the whole list.
3. The clone runs `gh repo clone <repo> <folder> -- --progress`. The engine reads git's stderr while it runs, splits it on `\r` and `\n`, and sends the last line as the `detail` of `clone`, cut to `COMMAND_STEP_DETAIL_MAX_BYTES`, with no path of the host. The time limit stays `CLONE_TIMEOUT`, with the kill of the process group of `run_with`.
4. A step that fails is FAILED with its cause in `detail` (the same text as the command's error); the steps after it stay PENDING; the command's result is the error as today.
5. The event changes no snapshot and is not stored. A command sent again with the same `command_id` gets its stored result and no new steps.
6. Tests `e1703_`: the order and states of the events of a clone from a local bare repository (a `gh` stand-in on `PATH`, as the tests of part 2 do), the progress cut and the time between two events, a failed clone, no event on protocol 1, no path of the host in a detail.

### 3.3 The Setup terminal of a new workspace (E1702)

1. **The engine writes its own lines into a terminal.** The terminal session gets a command that writes bytes to the terminal's screen and its log through the same path as the output of the shell (`Core::output` in `engine/term/src/session.rs`), and `TerminalSession::note(bytes)`. The bytes never go to the shell.
2. **Every new workspace gets its "Setup" terminal**, whether its project has a setup command or not. It opens as soon as the worktree folder exists (the end of the step `WORKTREE`); the lines of the steps before are written at once, then each step writes its lines when it ends.
3. **The lines**, in the theme's ANSI colors: dim for the prompt and the details, green for ✔, red for ✕, bold for a group. Each step with its time in seconds, one decimal:

   ```
   bastion ❯ new workspace lusaka · charlot · from main

   ▶ Worktree
     ✔ git fetch origin main (1.2s)
     ✔ branch lusaka from origin/main at cb08615 (0.3s)
   ▶ Files
     ✔ copied .env, .env.local, ios/GoogleService-Info.plist (3 files)
     ✔ linked .turbo to the main folder
     ✔ made .context
     ✔ ports 41020 to 41029 (BASTION_PORT=41020)
   ▶ Setup
   ```

   Then the setup command runs in that terminal as today (typed, and Return only when the owner allowed it). With no setup command the last line is "✔ Ready in <t>s". A step that fails writes "✕ <step>: <cause>" and the terminal stays open. A list of copied files longer than 5 names shows the first 5 and "and <n> more".
4. No line of the engine is cut by the shell's first prompt: the notes come before it.
5. Tests `e1702_`: the screen text of a new workspace with and without a setup command, and with a failed step; the note never reaches the shell (a shell that echoes its input shows nothing of it); the terminal exists for a project with no setup command.

### 3.4 Add a project, with its steps (A1703)

1. While a clone runs, the sheet shows the steps of 3.2 in place of a grey button: a mark for each state (the `DialogMark` of "Add a machine": run, ok, fail, pending), its name, the detail line under the running step, its time at the right in monospaced digits. The row of "Add a machine" (`AddMachineListRow`) moves to a shared file `apple/MacApp/Sources/BastionMacUI/Dock/StepList.swift` and both sheets use it.
2. A failed step shows its cause in red under it, and the sheet's button becomes "Try again".
3. "Open a folder" and "New project" keep their single answer, with "Working…" on the button while they run.

## 4. The first run asks for nothing that the Mac already has (`docs/TODO.md` 18)

### 4.1 The GitHub login of the machine (E1703)

Decided by the owner on 25 Nov (du-5): the login that `gh` already has on a machine is used, with no new login. This brings back, in today's code, the change of 12 Nov that was reverted (commits f3bcdbe9 and d7537d88).

1. When the host user has a folder `~/.config/gh`, the engine offers at each start a login with the fixed ID `00000000-0000-4000-8000-00000000c1a0` and the name "GitHub on this machine". Its folder `state/gh/<that ID>` is a link to `~/.config/gh`, so every path that sets `GH_CONFIG_DIR` works unchanged. It is checked and used as every other login. The engine never removes it or the folder it points to. The rows of CONTRACTS-2.md 7 apply.
2. At that start, every organization of this host that has no login gets this login as its login, and the change is published as any other change of an organization.
3. Tests `e1703_`: the row and the link exist after a start when `~/.config/gh` exists and not when it does not; a second start changes nothing; an organization with no login gets it, one with a login keeps its own; the link is never followed for a removal.

### 4.2 Add a project (A1703)

1. **The machine is a field of the sheet,** at its top: "On <machine> ▾", the machines that are connected, by default the one of the host chip. A change reloads the logins and the repositories of that machine.
2. **The login is chosen by itself:** the organization's login, else the first login that works on that machine. The list of repositories loads at once.
3. **No login works:** the list's place shows "Log in to GitHub on <machine>" with a button that opens the existing login terminal of that machine and, when the login works, sets it as the organization's login and loads the list.
4. **After the project is added,** the sheet shows "Create first workspace" (the main button) and "Done". "Create first workspace" makes a workspace as the "+" of the project does, opens it, and closes the sheet.

### 4.3 Get started and empty states (A1704)

1. **Get started, "Log in":** when the organization has no login, the login made there becomes its login.
2. **A project with no workspace** shows a row "New workspace" with a button under its heading, always visible, not only the "+" on hover.
3. **The notice "<machine> does not answer"** gets a button "Connect again", which does what the item of the host chip's menu does.
4. **The Setup tab** opens by itself when the engine's "Setup" terminal of a new workspace appears (3.3), once for each workspace, as today's rule does at the step SETUP.
5. Tests `a1704_`: each of the four.

## 5. Not in wave 1

- A shorter time limit for git calls: the look of 2.2 finds the cause of bug 7 in 5 s, and a large repository can need more than a short limit.
- Steps for "Open a folder" and "New project": they answer in about a second.
- Clone and add a project on the iPhone.
- Pairing a Mac with no SSH key (problem 10 of `docs/TODO.md` 18): "Add a machine" works for the owner.
- The usage limit (`docs/TODO.md` 23): built in another workspace.

## 6. Wave 2: where each workspace is, and "Needs you"

The owner's asks: `docs/TODO.md` 35 ("I never know when a workspace is ready for a PR") and 30 (one page of what waits on him, with a link to the exact page to test), decided on 25 Nov (du-2 to du-4): the stage names of 35.2, "Tested by you" after the PR (35.10 question 2), engine only, no Chief. The facts come from plain code, at once, with no tokens. The agent of a chat adds one thing that code cannot know: what the owner should test (`.context/review.json`, 7.4).

**Cards of wave 2.** E1711 (engine: git facts for every workspace, 8), E1712 (engine: the progress of a workspace, its tests and the start instruction, 7), A1711 (Mac: the stage in the list and above the chat, 9), A1712 (Mac: "Needs you" with To test, To do and the workspaces by stage, 10), A1713 (iPhone, 11). They start after wave 1 is merged (A1711 changes `WorkspaceListView.swift` after A1704; E1712 routes its command in `engine.rs` after E1703).

**Shared change S17b (the lead):** the protocol block (6.1), the migration `0021_part17.sql` (7.5), the limits (6.2), `WorkStore` keeps `WorkspaceProgress` by workspace (6.3), the stubs of 8.3 with `not_built("E1711")`, and the cards E44c of `athens-v1` (`GitState.uncommitted` 10, `PullRequest.conflicts` 9), taken onto the lead branch by cherry-pick (commits `bb28da1d`, `ee9c8e42`), whose facts the rows 2 and 9 need.

### 6.1 The protocol block (written by the lead)

Numbers chosen above every arm and field claimed in the other workspaces on 25 Nov (`Command` 151 and `CommandResult` 102 in `montevideo`; `PullRequest` 9 in `athens-v1`). All protocol 2 only; a connection of version 1 never gets the new arms or fields (the host clears `PullRequest.review_decision` and `merge_state`, skips `workspace_progress_upserted`, empties `HostSnapshot.workspace_progress`, and answers `answer_test_item` with `INVALID_ARGUMENT` "This command needs protocol 2.").

```proto
enum WorkspaceStage { IDEA = 1; BUILDING = 2; READY_FOR_PR = 3; IN_REVIEW = 4; READY_TO_MERGE = 5; MERGED = 6; CLOSED = 7; }
enum WaitsOn { WORKING = 1; YOU = 2; GITHUB = 3; STOPPED = 4; IDLE = 5; NOBODY = 6; }
enum LeftState { DONE = 1; NOT_DONE = 2; UNKNOWN = 3; }
enum LeftWho { AGENT = 1; YOU = 2; GITHUB = 3; }
enum TestAnswer { OPEN = 1; WORKS = 2; DOES_NOT_WORK = 3; LATER = 4; }

message LeftRow { string id = 1; LeftState state = 2; LeftWho who = 3; string text = 4; string url = 5; }
message TestItem { string id = 1; string title = 2; string url = 3; repeated string steps = 4; string expect = 5;
                   TestAnswer answer = 6; string note = 7; uint64 answered_ms = 8; uint64 later_until_ms = 9; }
message WorkspaceProgress { string workspace_id = 1; WorkspaceStage stage = 2; WaitsOn waits_on = 3;
                            repeated LeftRow left = 4; string next = 5; repeated TestItem tests = 6;
                            uint64 idle_since_ms = 7; uint64 updated_ms = 8; }
message AnswerTestItem { string workspace_id = 1; string item_id = 2; TestAnswer answer = 3; string note = 4; }

HostSnapshot.workspace_progress = 21 (repeated WorkspaceProgress)
HostEvent.workspace_progress_upserted = 33 (WorkspaceProgress)
Command.answer_test_item = 160, answered with CommandResult.done (5)
PullRequest.review_decision = 20 (string: "APPROVED", "CHANGES_REQUESTED", "REVIEW_REQUIRED" or empty)
PullRequest.merge_state = 21 (string: GitHub's mergeStateStatus, for example "BEHIND", "CLEAN", "BLOCKED", or empty)
```

A workspace's progress leaves the snapshot when the workspace is removed (its `workspace_removed` is enough; no event of its own).

### 6.2 Limits (written by the lead)

| Name | Value | What |
|---|---|---|
| `PROGRESS_EVERY` | 1 s | At most one `workspace_progress_upserted` of a workspace in this time; the latest state always sent at the end of each period |
| `IDLE_AMBER_AFTER` | 1 h | An Idle workspace shows amber after this time since `idle_since_ms` (35.10 question 4) |
| `REVIEW_FILE_MAX_BYTES` | 65,536 | `.context/review.json`; a bigger file is read as no items, with a warning in the log |
| `TEST_ITEMS_MAX` | 20 | Items read from one file; the rest are dropped |
| `TEST_TEXT_MAX_BYTES` | 500 | `title`, `url`, `expect` and each step, each, cut at a character boundary |
| `TEST_NOTE_MAX_BYTES` | 4,000 | The owner's note of "Does not work" |
| `TEST_LATER_FOR` | 12 h | "Later" hides a test item from "Needs you" this long |

### 6.3 `WorkStore` (written by the lead)

`WorkState.progress: [String: BNWorkspaceProgress]`, by `workspace_id`: filled from the snapshot, replaced by each `workspace_progress_upserted`, removed with its workspace.

## 7. The progress of a workspace (E1712)

### 7.1 The function

One pure function in `engine/work/src/progress.rs`: the facts of one workspace in, its `WorkspaceProgress` out. Its facts: the workspace (`error`), its chats (`state`, `pending_approvals`, `active_ms`), its `GitState` from 8 (or none yet), its test items with their answers (7.4), the time. One table test covers every stage, every mark and every row.

### 7.2 The rows of "left before merge", in this order

Each row is `DONE`, `NOT_DONE` (with who does it) or `UNKNOWN` (with why, never shown as done). A row that does not apply to this workspace is not in the list (the owner's question of du-3: a repository with no CI has no CI row).

| # | `id` | Shown when | Done when | Not done: who, and `text` |
|---|---|---|---|---|
| 1 | `agent_done` | Always | No chat of the workspace is STARTING, RUNNING, REQUIRES_ACTION or LIMIT_WAIT | You when a chat is REQUIRES_ACTION: "An agent waits for your answer" (next: "answer 2 approvals"). Else Agent: "An agent is working", or "Waits at the usage limit" |
| 2 | `committed` | Always | `uncommitted` is 0 and `unpushed` is 0 | Agent. "3 files not committed", "2 commits not pushed" |
| 3 | `questions` | Always | No chat has a pending approval | You. "2 approvals wait" |
| 4 | `pr_open` | The project has a GitHub origin (`no_origin` false) | A PR of the branch is open and not a draft | Agent. "No PR yet", or "Draft" |
| 5 | `ci` | The PR has checks other than the preview's | No check failed and none runs | Agent when one failed: "2 checks fail: lint, test". GitHub while they run: "3 checks run" |
| 6 | `preview` | The PR has a check whose name starts with "Vercel" or "Netlify" (any case) | That check passed; `url` is its link | GitHub: "The preview builds", or Agent: "The preview failed" |
| 7 | `tested` | The workspace has test items (7.4) | Every item is WORKS | You: "2 of 3 to test". Agent when one is DOES_NOT_WORK: "The agent fixes: <title>" |
| 8 | `reviews` | `review_decision` is not empty | `APPROVED` | Agent for `CHANGES_REQUESTED`: "Changes asked". GitHub for `REVIEW_REQUIRED`: "Waits for a review" |
| 9 | `up_to_date` | A PR is open | No `conflicts`, and `merge_state` is not `BEHIND` | Agent. "Conflicts with <base>", or "Behind <base>" |
| 10 | `merge` | The project has a GitHub origin | The PR is merged | You. "Merge it" |

`url` of rows 4 to 10 is the PR's address when the row has no link of its own. Before the first `GitState` of the workspace comes, rows 2, 4 to 6 and 8 to 10 are `UNKNOWN` with "Reading git…".

### 7.3 The stage, who it waits on, and "next"

**Stage** (35.2), the first that holds:

1. `MERGED`: the PR is merged. `CLOSED`: the newest PR is closed and not merged.
2. `IDEA`: `ahead` is 0, `uncommitted` is 0 and there is no PR.
3. `READY_TO_MERGE`: a PR is open and every row before `merge` is done.
4. `IN_REVIEW`: a PR is open or a draft.
5. `READY_FOR_PR`: rows 1 to 3 are done and `ahead` is above 0.
6. `BUILDING`: otherwise.

**Waits on**, the first that holds: `NOBODY` (merged or closed); `YOU` (a chat is REQUIRES_ACTION, or the workspace has a setup `error`); `WORKING` (a chat is STARTING or RUNNING); `STOPPED` (a chat is LIMIT_WAIT); then the `who` of the first row not done: `YOU`, `GITHUB`, or, for `AGENT`, `IDLE` (nobody has the ball: 35.3). `idle_since_ms` is the newest `active_ms` of its chats, else the workspace's creation; 0 unless `IDLE`.

**`next`**: empty when every row is done, else "next: " and the words of the first row not done, for the owner: "the agent finishes", "commit and push", "answer 2 approvals", "open the PR", "fix 2 checks", "checks run", "the preview builds", "you test <title of the first open item>", "address the review", "a review", "resolve the conflicts", "update from <base>", "you merge".

### 7.4 Test items from `.context/review.json`

1. **The start instruction** (`start_instruction` in `engine/work/src/chats.rs`) gets one paragraph: "When you finish a change that a person can see (a page, a screen, a form, a button, an email), write `.context/review.json` with what the owner should test: `{\"items\":[{\"id\":\"signup\",\"title\":\"Test the new sign-up form\",\"url\":\"/signup\",\"steps\":[\"Sign up with a new email\"],\"expect\":\"You land on the dashboard\"}]}`. `url` is a full http(s) address or a path on the workspace's dev server. Write the whole file each time; leave out what needs no human eyes."
2. **The engine reads the file** of every workspace when it changes (its modification time, looked at with the git facts of 8, every `GIT_STATE_INTERVAL`). A file above `REVIEW_FILE_MAX_BYTES`, not JSON, or of another shape is read as no items, with one warning in the log for each change of the file. At most `TEST_ITEMS_MAX` items. `id`: the item's own, else its index. `url`: kept only when it starts with `http://`, `https://` or `/`. Texts cut to `TEST_TEXT_MAX_BYTES`. The file is never followed through a link (`O_NOFOLLOW`), and a file that is not a regular file is no items.
3. **Answers** are stored by (workspace, item `id`) in `test_answer` (7.5). An item with no row is OPEN. A DOES_NOT_WORK answer becomes OPEN again when the file is written after it (its modification time is newer than `answered_ms`): the agent says it fixed it. A WORKS answer stays while the item's `title` and `url` stay the same. LATER hides it until `later_until_ms`, then it is OPEN.
4. **`answer_test_item`** stores the answer (`note` only with DOES_NOT_WORK, cut to `TEST_NOTE_MAX_BYTES`; LATER sets `later_until_ms` to now plus `TEST_LATER_FOR`), publishes the progress, and answers `done`. With DOES_NOT_WORK it also sends a prompt to the workspace's chat that was active last (as `send_prompt` does: a checkpoint first, the queue while a turn runs; a new chat of the workspace's default agent when it has none): `The owner tested "<title>" and it does not work: <note>. Fix it, then write .context/review.json again.` An unknown workspace or item is `NOT_FOUND`.

### 7.5 The migration `0021_part17.sql` (written by the lead)

```sql
CREATE TABLE test_answer (
    workspace_id TEXT NOT NULL,
    item_id TEXT NOT NULL,
    answer INTEGER NOT NULL,          -- TestAnswer
    note TEXT NOT NULL DEFAULT '',
    title TEXT NOT NULL DEFAULT '',   -- of the item when answered (rule 7.4.3)
    url TEXT NOT NULL DEFAULT '',
    answered_ms INTEGER NOT NULL,
    later_until_ms INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (workspace_id, item_id)
);
```

Rows of a workspace are deleted with the workspace (archive keeps them, delete removes them).

### 7.6 Publishing

The engine computes the progress of a workspace when one of its facts changes: a chat or the workspace is published, its `GitState` changes (8.3), its review file changes, an answer is stored, and once a minute for the Idle time. It publishes `workspace_progress_upserted` only when the result differs from the last one sent (`updated_ms` aside), at most once per `PROGRESS_EVERY` for each workspace, and keeps it in `HostSnapshot.workspace_progress`. Archived workspaces have none.

### 7.7 Tests `e1712_`

The table test of 7.1 to 7.3; the reading of the file (each rule of 7.4.2, a link, a big file, a bad shape); answers and their resets (7.4.3); `answer_test_item` and its prompt; the publish rule of 7.6 (no event when nothing changed); version 1 gets nothing of it.

## 8. Git facts for every workspace (E1711)

1. **Every open workspace is watched by the engine itself,** not only the one an app shows: the `git:` loop (`engine/work/src/git_stream.rs`) runs for each workspace that is not archived, from the engine's start and from its creation, until its archive. The intervals stay those of today (`GIT_STATE_INTERVAL`, `FETCH_INTERVAL` once per project, `PR_INTERVAL` once per project). An app that subscribes gets the same loop's events, with no second loop.
2. **The PR query** reads the checks (`statusCheckRollup`) of every branch of a watched workspace, as today for the shown one, and also `reviewDecision` and `mergeStateStatus` into `PullRequest.review_decision` and `merge_state`.
3. **Two functions for E1712** (stubs by the lead): `GitWatch::latest(&self, workspace_id: &str) -> Option<pb::GitState>` (the last state sent, or none yet) and `GitWatch::changes(&self) -> tokio::sync::broadcast::Receiver<String>` (the ID of each workspace whose state changed).
4. Tests `e1711_`: a workspace no app shows gets its state and its PR facts; an archived one stops; the two new fields from a `gh` stand-in; `latest` and `changes`; one loop per workspace with an app subscribed.

## 9. The Mac: the stage in the list and above the chat (A1711)

1. **The workspace row** shows the stage as a small chip after the name (theme's tertiary text, the accent only for "Ready to merge", amber for an Idle row past `IDLE_AMBER_AFTER`), and its tooltip is the `next` line. The dot of the row stays `AgentDot`.
2. **Above the chat,** one line: "<Stage> · <n> left · <next>", for example "In review · 3 left · next: you test /signup". With nothing left: "<Stage> · nothing left". A click opens a popover with the rows: a mark for each state (the `DialogMark` of the step list: ok, run for not done by GitHub, pending, fail for a failed check, warn for unknown), the text, who ("you", "the agent", "GitHub"), and the link when the row has one.
3. No stage line before the workspace's first progress comes.
4. Tests `a1711_` and pictures (`--fixture --screenshot`) of each stage, in `graphite` and one light theme.

## 10. The Mac: "Needs you" (A1712)

The page of card A959 (`Dashboard/Pages/DashboardNeedsYouPage.swift`) gets the two groups it left out, and a part below it. It follows the web reference `testing-ui/app/dashboard/pages/needs-you.tsx`: the list on the left in the owner's order, the item in front on the right with all it takes to act.

1. **To test** (after "Stops an agent"): each OPEN test item of every workspace, oldest first, with its workspace and project. In front: the title, a button that opens its link (a full address as it is; a path on the workspace's dev server, through the link of its listening port of part 6, or "Start the dev server" with the workspace's Run when none listens), the steps, what to expect, and three answers: "Works", "Does not work" (with a note field, sent with ⌘↩) and "Later". An answer is pinned in front until the host answers (the rules of the A959 blocker: no answer under the pointer, "Sending…" until done).
2. **To do:** a workspace whose setup failed ("The setup of <workspace> failed", its cause, "Try again"), and a machine that needs an update (2.4, with "Update…").
3. **Workspaces by stage,** below the list: Ready to merge, Ready for PR, In review, Building, Idea, each with its count, and in each the workspaces with their `next` line; Idle ones past `IDLE_AMBER_AFTER` in amber. A click opens the workspace.
4. The count of the page counts the items of 1 and 2 too.
5. Tests `a1712_` and pictures of the page with each kind in front.

## 11. The iPhone (A1713)

1. **The workspace row** shows the stage chip and, when the agent is not working, the `next` line as its second line.
2. **A third tab, "Needs you",** with a red count of the items that stop an agent: the chats that ask (a tap opens the chat), the OPEN test items (a tap opens the link in Safari over Tailscale; "Works", "Does not work" with a note, "Later"), and the workspaces whose setup failed.
3. Tests `A1713` (UI tests in the Simulator, as A3101 does) and pictures of the tab.

## 12. Not in wave 2

- Chief: the titles that it would write, the merge of items, the Idle question (35.6), the morning list.
- The draft with one Send, the visuals and the PRs of others (`docs/TODO.md` 82).
- Decisions from numbered lists in files (30.5), `AskUserQuestion` as options (to-do 56).
- The project's check command (row 3 of 35.4) and the ship level (row 11): neither exists yet.
- A notification when a workspace becomes "Ready to merge".
