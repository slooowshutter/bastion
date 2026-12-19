# What to take into Bastion

**Keep Chief and the current engine. Start with one reliable Merge action, then preserve important worker results across restarts.** Both improvements fit the code that already exists. I would spend zero time replacing the harness integrations just to imitate Conductor.

I reviewed the configured `ide` repository at `~/Documents/Code/ide`, using Git objects at `f3f5172dc`. The local tracking refs for `origin/develop` and `origin/main` (`059c3bbc9`) resolved to the same tree, `3576c3e4ef1599708111dd15ee3d7c864cb1b56d`. Paths and line numbers below refer to that snapshot. I did not assume every active worktree included the same edits, build the clients, run a remote operation or modify Bastion. These are source findings and proposed tests.

## 1. What already exists

| System | Conductor pattern | Bastion evidence and decision |
|---|---|---|
| Agent adapters | Dedicated runners, including ACP | `engine/store/src/agents.rs:24–30` registers Claude, Codex, OpenCode via `opencode acp` and Antigravity via `agy acp`. See `engine/agent/src/{claude,codex,acp}/`. Keep. |
| Workspace lifecycle | Isolate editing work, copy files, allocate ports, archive and restore | `engine/work/src/{create,copy,ports,git,archive}.rs` already divide these concerns. Check partial failure and recovery with a fixture project. |
| Checkpoints | Private refs and separate staged and working versions | `engine/work/src/checkpoint.rs:1–5,44–53,289–380` already has private checkpoint and index refs, a temporary index and worktree helpers. Port the fixture cases from [the probe](research/checkpoint_probe.py) into native tests. |
| Manager identity | Session with a role, tools and worker ownership | `deploy/chief/prompt.md`, `engine/work/src/chief/home.rs:39,163,366–387`, `chief/mod.rs:412–480`. Chief loads a built-in prompt and receives a restricted tool set. Keep that boundary. |
| Delegation | Manager writes a complete brief for each fresh worker | `engine/agent/src/tools.rs:397` and `engine/work/src/chief/act.rs:298–402`. Chief already reads, sends, starts and stops work, asks the owner and controls plans. |
| Autonomy | Manager triages, asks for decisions, then continues | Chief has three steering levels, draft behavior, a five-second undo window for held actions, and explicit owner confirmation for push, opening a review, merging and archiving through its tools. Preserve those choices. |
| Plans | Ordinary manager prompt directs independent or dependent work | `engine/work/src/chief/run_step.rs:1–34` decides what to do from facts and the stored plan. `run.rs` applies effects. Lanes, review verdicts, owner tests and replay have explicit states. Reuse this model. |
| Results | Worker sends a dedicated report and the app tracks delivery | Ordinary Chief wakes carry progress and an excerpt of the final answer. `report_result` is Chief reporting **to the owner**. The plan reviewer's `review_verdict` shows how a special return tool could work. |
| Artifacts | Publish a version, show a card, retrieve that version again | Bastion already has verified reads, chat suggestions, a saved library, archive support and offline previews. Preserve those and make a result able to point to a particular revision. |

## 2. First change I would make

**When I click Merge on the Mac, I want the app to show me the exact change and commit I am approving, and refuse if either has changed.** This is a small, testable product change. The necessary backend exists.

Paths below use `Mac` for `apple/MacApp/Sources/BastionMacUI/Review/`, `Kit` for `apple/BastionKit/Sources/BastionKit/Review/` and `Phone` for `apple/PhoneApp/Sources/BastionPhoneUI/Ship/`.

| Entry | Source trace | Consequence |
|---|---|---|
| Mac workspace action | `Kit/WorkspaceAction.swift:27–68` → `Mac/PullRequestViews.swift:190` or `Mac/ReviewController.swift:738` → `ReviewController.swift:1997–2035` | The current selection and step are rechecked. Archive is special. Creation may run a check. Merge can send an agent prompt asking for squash and for a draft to be marked ready. |
| Mac review activity | `Mac/ReviewActivityView.swift:243–276` | Prepares a target and explicitly confirms it using the connection. |
| Phone shipping | `Phone/PhoneShipMerge.swift:135–178` | Also prepares and confirms a target, checking the current offer. |
| Chief tool | `engine/work/src/chief/act.rs:608–655,735–766,1658,1728–1748` | Selects an allowed method, asks the owner, rechecks the current change and uses `--match-head-commit`. This path reports success after the command returns. |
| Separate engine merge command | `engine/work/src/engine.rs:1399–1401`, `review.rs:383`, `pulls.rs:1375–1410` | Has branch and head checks. Its readback-error branch synthesizes a merged state. This is distinct from the checked confirmation route. I did not establish every caller. |

The workspace button's priority is merged → archive, dirty → commit and push, unpushed → push, ahead without an active review → create, conflicts → resolve, failing checks → fix, otherwise merge for open **or draft**. Pending checks disable merge. The prompt is specified in `CONTRACTS-6.md` section 5.6, so changing the UI contract and its tests together matters.

**Why reuse the review path.** `engine/work/src/review.rs:450–489` reconstructs the target on confirmation and compares it with the prepared target. `engine/work/src/pulls/checked_merge.rs:44–133` validates the selected number and repository, branch, draft status, checks, review state, mergeability and head. It compares the branch tip and performs readback. `engine/work/src/pulls.rs:1338` supplies the expected head to the remote operation. A changed or uncertain outcome has a distinct error path.

### Proposed implementation order

1. Route both Mac header triggers to the existing review preparation flow. Share selection checks and the in-progress lock with review activity. Update the tooltip to explain that a confirmation follows. Ensure the public action cannot silently fall back to the merge prompt.
2. Present the repository, change number, target, head and method. Require a separate, deliberate action to mark a draft ready. Discard stale offers on a changed host, workspace generation, login, selected review or commit.
3. Confirm through the checked engine call. If readback is inconclusive, show “Merge submitted. Checking GitHub.” Refresh the exact number before offering any retry. Keep the existing plan and Chief authorization rules.
4. Reuse the same underlying verification and readback logic in Chief and the older merge command where their contracts permit. The app-only prepare API should stay app-only. Share the engine logic underneath it.

**Acceptance tests** should extend the existing `A28cActionButtonTests` and `A945cMovedReviewTests` plus engine tests with a fake GitHub client.

- Draft offers no one-click path to ready plus merge. Pending, failed, conflicting, review-required and incomplete states never submit an unchecked command.
- Preparing commit A and confirming after a push of B or a base change stops and asks for a fresh review. Closing and replacing a review on the same branch cannot redirect the confirmation.
- Switch workspaces during preparation or double-click across the header and review screen. There must be at most one submission for the intended target and zero agent merge prompts.
- Remote success followed by an unreadable result is uncertain until readback confirms it. A queued change must never display as already merged. A repository that disallows squash still has a valid allowed method or a clear blocker.

## 3. Make worker results survive interruption

This is the most valuable part of Conductors to adapt. The [Conductor trace](TILLY.md#a-real-handoff) shows the worker publishing evidence and explicitly returning a report. The app separately tracks delivery and can detect a missing report. One should not have to keep a model running to wait for that.

**Current Bastion behavior is intentional.** `CONTRACTS-30.md` section 6 rule 4 explicitly makes wakes transient. Actions, items and plans persist. `engine/work/src/chief/mod.rs:632–680` keeps a bounded queue in memory. `chief/wake.rs:326–379` waits for an idle thread, takes the lines and tries to send them. A failed send loses those lines. `chief/wake.rs:597–661` builds a turn-ended line from progress and a shortened last answer. `engine/core/src/limits.rs:1729–1737` sets a three-second quiet period, 4,000 answer bytes and 50 pending lines. The manager can recover current state with `overview`. It may miss the precise test result or blocker in a lost notification.

**Proposed first cut.** Persist completed work, decisions requiring a reply and blockers. Keep the ordinary activity stream transient. Make each result readable from Chief's overview even if the wake that mentions it disappears.

```text
Worker-provided content
  outcome        completed | blocked | needs_owner | failed
  summary        what changed or what was learned
  evidence       test name, result, reference to output or artifact revision
  open_question  optional and specific

Host-provided envelope
  owner, request, assignment, workspace generation, chat, turn
  observed HEAD, index and worktree state, upstream, linked review and observed SHA
  result ID, delivery state, time and stable prompt ID
```

1. Expose a narrow result tool only to an assigned ordinary worker. Resolve identity and ownership on the host. A worker can report what it saw. It cannot choose another owner or authorize a push by writing text.
2. Store the result before acknowledging it. A uniqueness key containing assignment and turn prevents duplicates. Record that an explicit result satisfies the turn-end fallback. Keep the evidence accessible even if the answer is longer than the existing excerpt.
3. At turn end, reuse the current summary when no explicit result arrived. Do not generate a second wake for a nested agent or a running plan lane. Respect ownership changes and queued follow-ups.
4. Deliver one reference when Chief is free, using a stable prompt ID across attempts. On restart, reconcile receipts with stored prompts before resending. Existing plan effects already demonstrate deterministic identities. Never replay a merge, push or file edit to regenerate a notification.
5. Preserve `report_result` as Chief's user-facing card. A short card can link to the full result and identify any pending decision. If the reported state disagrees with Git, show both with the time of observation.

**Acceptance tests** should cover a restart after writing a result, a lost acknowledgment, a duplicate report, a very long answer with a blocker at the end, a silent worker, and an owner taking back a workspace. A running plan lane still follows its existing runner. Each eligible result stays discoverable and produces at most one visible completion.

## 4. Extract the useful parts of Ship it

Bastion's existing action prompts are already specific about hooks, preserving both sides of conflicts, and avoiding untrusted check names in instructions. The Conductor examples show where deterministic orchestration would help.

| Step | Delegate to a model | Verify or execute in the engine |
|---|---|---|
| Commit | Explain the diff, identify unrelated changes, propose a message | Selected paths, expected index, hook outcome, produced commit |
| Push | Explain divergence and possible reconciliation | Remote identity, expected refs, approval and actual upstream |
| Create | Draft title and body for the entire change, respect templates | Base, head, draft flag, exact returned URL and number. Reconcile after a lost reply before retrying |
| Review | Examine risky changes, reproduce bugs, return focused findings | Diff snapshot, path, side, line, duplicate detection and explicit permission before posting externally |
| Fix checks | Analyze bounded failure evidence associated with a specific run | Current commit, check identity, log size and attempt budget. Discard stale failures |
| Conflicts | Resolve the semantic conflict and test the outcome | Checkpoint, chosen strategy, unresolved entries, final Git state and authorization before any remote write |
| Wait | Explain an actionable blocker | Persist expected head and last observed checks. Resume on a meaningful change. Re-evaluate on restart |
| Merge | Explain why a change is blocked | Prepared target, owner confirmation, allowed method, comparison and readback |

The smallest useful **Ship** experience can stop at “ready for your approval.” Use the existing plan driver for long waits. Record the remote head and the review being watched. When the head changes, invalidate stale results. If a failure needs code changes, start or resume the assigned worker with bounded evidence. A better prompt can improve the repair. The host should know when to resume and when to stop.

## 5. Bring artifacts across cleanly

- `engine/work/src/review/artifacts.rs:25–44,100–121` and `Kit/WorkspaceArtifact.swift:19–30` accept a single direct `.context/artifacts/<name>.html` file and verify workspace identity and revision. Conductor uses `<name>/index.html` plus metadata and versions. Blindly copying a Conductor folder will miss the expected shape.
- `apple/MacApp/Sources/BastionMacUI/Chat/ChatArtifactReference.swift` checks completed assistant text before suggesting a path. `Kit/WorkspaceArtifactPreview.swift:1–78` renders an offline still preview with JavaScript off. A script-only page can have a blank preview. That finding is about the preview renderer.
- Keep the checked reader and existing saved and archived library. Add an explicit publish operation that captures content by revision and can return a stable result reference. Render a useful static first frame and reserve interaction for an isolated viewer. The same publication twice should reuse the revision. Old messages should still open the page they originally cited.
- A future importer can flatten a selected self-contained published HTML version into Bastion's accepted file shape and keep original identity in app metadata. Review dependencies on Conductor-only APIs first. No workspace files have been migrated.

## 6. A realistic cutover test

Use one disposable project, a test remote, two worktrees and one Chief thread. Give the same small issue to the workflow on Mac, then inspect progress and approve from the phone. Exercise a setup failure, a failing check, a replaced head and an engine restart before confirmation. Have a worker attach proof, archive and restore, then open the original proof again.

The meaningful measurements are manual rescues per issue, duplicate or lost results, stale actions refused, time spent waiting on a model during CI, and whether the owner can tell what is ready from one screen. I would move daily work after that loop is reliable. The comparison offers no basis for a numerical speedup estimate.
