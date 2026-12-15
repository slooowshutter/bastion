# Bastion: contracts of part 6

Date: 12 Nov 2026 (lead 3). Third version: it holds the fixes of two checks (the first: 9 blockers and 25 major findings; the second, of the second version: 4 blockers and 13 major findings). Part 6 is review and the move off Conductor (PLAN.md part 6, IMPLEMENTATION.md section 13, ARCHITECTURE.md sections 8, 9, 21 and 22.5 to 22.10). This file, `proto/`, `engine/migrations/`, the signature files and the acceptance tests are the contracts of part 6. They rank as `CONTRACTS.md`, `CONTRACTS-2.md` and `CONTRACTS-3.md`, and every rule of those still holds unless a line here says that it changes. Section 15 lists every such change.

Only the lead changes this file, in a commit of its own. Every number that code needs is in section 14. Section 16 lists what the lead decided here, with the owner's open questions answered by a default.

**Done when** (PLAN.md): the owner does not open Conductor for one week.

## 1. Words

| Word | Meaning |
|---|---|
| Tree | The paths of a worktree that git tracks, plus those that it does not track and does not ignore, plus the roots of 3.2 |
| Revision | The SHA-256 of the bytes of a file, as 64 lower-case hex characters. The engine computes it from the bytes on disk: no git filter, no line-end change |
| Base | `origin/<base branch>` of the project; with no origin, the local branch `<base branch>` |
| Merge base | `git merge-base <base> HEAD` |
| Worktree tree | The git tree of the worktree as it is now, made as a checkpoint makes it (CONTRACTS-3.md 10.5: a temporary index, tracked changes, untracked files that git does not ignore, files above `CHECKPOINT_FILE_MAX_BYTES` left out), with no commit and no ref |
| Pull request (PR) | A pull request of the GitHub repository of origin whose head is the branch of the workspace in that same repository (not a fork) |
| Check | One check run or one status of the head commit of a PR |
| Archive | A workspace with no worktree, whose work is kept so that it can come back (section 7) |
| Lost entry | A file or a folder of a worktree that an archive would not keep by itself (7.3) |
| Forward | A TCP port of the host that the app opens on `127.0.0.1` of the client (section 11) |

## 2. Commands of part 6

Every command of part 6 is a command of the upper engine (CONTRACTS-2.md section 5). The table says, for each one: the result kind, whether the result is stored for a repeated `command_id` (CONTRACTS.md 8.1), and whether it runs beside the later commands of its connection (CONTRACTS-3.md 11.1).

| Command | Result | Stored | Beside | Refused in these workspace states (`FAILED_PRECONDITION`) |
|---|---|---|---|---|
| `list_files` | `files` | no | yes | every state but `READY` |
| `read_file` | `file` | no | no | every state but `READY` |
| `write_file` | `file` | **yes** | no | every state but `READY` |
| `diff_workspace`, `diff_file` | `diff`, `file_diff` | no | yes | every state but `READY`; a project of kind `FOLDER` |
| `push_branch` | `pull_request` or `done` | **yes** | yes | every state but `READY`; kind `FOLDER`; no GitHub origin |
| `create_pull_request` | `pull_request` | **yes** | yes | the same |
| `merge_pull_request` (5.7.1, protocol 2, refused from `cli`) | `pull_request` | **yes** | yes | the same |
| `read_pull_request` (5.7.2, protocol 2) | `pull_request_details` | no | yes | the same |
| `refresh_pull_request` (5.7.3, protocol 2) | `pull_request` or `done` | no | yes | the same |
| `preview_archive` | `archive_preview` | no | yes | every state but `READY`; kind `FOLDER` |
| `archive_workspace` | `workspace` | **yes** | yes | the same, except `ARCHIVING` with `error` set (a resend goes on, 7.1) |
| `restore_workspace` | `workspace` | **yes** | yes | every state but `ARCHIVED`, and `RESTORING` with `error` set |
| `delete_workspace` | `done` | **yes** | yes | every state but `ARCHIVED` |
| `usage_query`, `limit_history` | `usage_report`, `limit_samples` | no | yes | (no workspace) |

A result that fits in no message frame is an error of that command (`INTERNAL`), never silence (CONTRACTS-3.md 11.1); the byte budgets of section 14 keep every result below the frame.

**Commands of older parts in the new states.** In `ARCHIVING`, `ARCHIVED` and `RESTORING`: `open_terminal` with that workspace, `send_prompt`, `retry_chat`, `upload_attachment`, `restore_checkpoint`, a subscribe to its `git:` stream and a forward to its ports (`/v1/fwd`) are `FAILED_PRECONDITION` (a forward: 404); `read_events`, `list_checkpoints` and the `session:` streams work (the journals stay); `create_chat` is `FAILED_PRECONDITION` (it was already: the workspace is not `READY`).

**Error texts.** Every error of a git or `gh` command is answered with a fixed text of this file (CONTRACTS-3.md 10.7 does the same): what the tool printed can hold a path of the host, a remote with a token, or a name; it goes to the log of the engine only.

## 3. Files (cards E42, A25, A26)

### 3.1 The path rule

All paths are relative to the folder of the workspace, with `/` between parts. A path is refused with `INVALID_ARGUMENT` when it is empty, absolute, has an empty part, a `.` or `..` part, a NUL or a control character, is not UTF-8, or has a part equal to `.git` with no regard to case (the Mac's disk does not tell `.git` from `.GIT`). The engine resolves the path one part at a time with `symlink_metadata`. A link is followed only when its target, made absolute and resolved, is inside the folder of the workspace, or inside the real folder of one of the project's shared folders (`<main>/<shared>`, CONTRACTS-2.md 6.1 step `SHARED`); any other link: `NOT_FOUND`. What the path names must be a plain file for `read_file` and `write_file` (a folder, a FIFO, a socket or a device: `FAILED_PRECONDITION`). **No race between the check and the use** (an agent can swap a part for a link in between): the file is opened with `O_NOFOLLOW` (`rustix::fs::open` with `OFlags::NOFOLLOW`) in the real folder that the check resolved, and the engine compares the device and inode of the open file (`fstat`) with those of the check; a difference is `NOT_FOUND`. The temporary file of a write is made with `O_CREAT | O_EXCL | O_NOFOLLOW` in that real folder, and renamed by its name in that folder (security review of the skeleton, 12 Nov).

### 3.2 `list_files { workspace_id, after }`

Gives `files { entries, more, skipped_names }`, in the byte order of the paths, each after `after` (empty: from the first), at most `FILE_LIST_PAGE` entries and at most `FILE_LIST_PAGE_BYTES` of encoded entries. `more` is true when more follow: the client asks again with `after` = the last path.

1. **Sources**, run in the folder of the workspace: `git ls-files -s --cached --others --exclude-standard -z` (a tracked line is `<mode> <object> <stage>\t<path>`: the mode gives the kind, `120000` a link, `160000` a submodule, any other a file; an untracked line is the bare path, and `lstat` gives its kind), and `git status --porcelain=v2 -z --untracked-files=all --no-renames` for the states. The paths are those of both sources together (a staged deletion is in `git status` only). The engine sorts the paths and keeps each path once (a path in conflict is listed by git three times; an untracked folder that is a repository of its own comes as `nested/`, and is one entry of the kind `SUBMODULE` with the path `nested`).
2. **The roots**: also listed, though git ignores them: every file under `.context/` and under each shared folder of the project (walked with `symlink_metadata`, links not followed, at most `FILE_LIST_MAX` files for all roots together), and each file of the copy list that exists in the worktree. Their state is `IGNORED`.
3. **The state** (`git` of an entry), from the two letters XY of `git status` (X the index, Y the worktree): `?` `UNTRACKED`; `U` in either letter, or `AA`, or `DD`: `CONFLICT`; else Y first: `D` `DELETED`, `M` or `T` `MODIFIED`; else X: `A` `ADDED`, `D` `DELETED`, `M` or `T` `MODIFIED`, `R` or `C` `RENAMED`; a path that git does not name: `CLEAN`. A deleted file is listed, with 0 bytes, so the tree shows it.
4. `bytes` is the size from `lstat` (0 for a link, a submodule and a deleted file).
5. A path that is not valid UTF-8 is not listed; `skipped_names` counts them.
6. A project of kind `FOLDER`: every plain file under its folder (links not followed, a `.git` folder skipped), state `CLEAN`, except the folders named in `REBUILD_FOLDERS` and in the project's `rebuildable` list (CONTRACTS-2.md section 4), at most `FILE_LIST_MAX` (then `cut` is true). Each page walks the folder again: a page costs a walk.

### 3.3 `read_file { workspace_id, path, offset, max_bytes }`

Gives `file { path, revision, bytes, offset, data, binary, text, mode }`:

- `data`: at most `min(max_bytes, FILE_READ_MAX_BYTES)` bytes from `offset`. `max_bytes` 0 gives no data: a cheap look at the revision.
- `revision`: of the whole file, only when the file has at most `FILE_READ_MAX_BYTES` bytes; else empty (the file opens read-only, and no write is possible).
- `binary`: the first `BINARY_SNIFF_BYTES` bytes hold a NUL. `text`: the whole file is valid UTF-8 (only set when `revision` is).
- `mode`: the permission bits.

### 3.4 `write_file { workspace_id, path, base_revision, data, create }`

`data` is at most `FILE_WRITE_MAX_BYTES`.

1. With `create` false: `base_revision` must not be empty (`INVALID_ARGUMENT`), the path must name a plain file (through allowed links, 3.1) of at most `FILE_READ_MAX_BYTES` (else `FAILED_PRECONDITION`: no write without a revision), and its revision now must be `base_revision`. Else nothing is written, and the answer is `file` with `written` false and the revision of now. The app then shows both versions (3.6).
2. With `create` true: nothing may exist at the path (`ALREADY_EXISTS`, also for a link); the missing folders are made (mode 0755).
3. The engine writes `<folder>/.bastion-write-<uuid>` beside the target (the real folder of the file, after links), with the mode of the old file (0644 for a new one), calls `fsync`, and renames it over the target. On any failure it removes that temporary file. A crash can leave one: git ignores the pattern `.bastion-write-*` (the engine adds the line to the exclude file of the project when it first writes a file of that project, CONTRACTS-2.md 6.5), and the next write in that folder removes such files that are older than `WRITE_LEFTOVER_AGE`.
4. The answer: `file` with `written` true, the new revision, `bytes`, `offset` 0, no `data`.
5. Between the check of rule 1 and the rename, another writer (an agent) can write the file: the window is a few milliseconds, and this is accepted (decision 1).
6. A write is a change of the owner, not of an agent: no checkpoint and no note in a chat. The next checkpoint of a turn takes it.
7. The result is stored for the `command_id` (section 2): a client that sends the same write again after a cut gets the first answer, not a conflict with its own write.

### 3.5 Changes while the owner looks

No stream of file events. The app reads again: the list and the open file when the Files drawer or a peek opens; then, while one of them is on the screen, the revision of the open file (`read_file` with `max_bytes` 0) every `FILE_POLL_INTERVAL` and the list every `LIST_POLL_INTERVAL`; and both at the end of each turn of a chat of that workspace that had a tool call of the kind `EDIT` (not at each call: a turn can edit a hundred files).

### 3.6 The editor (card A26)

The app's own code view (PLAN.md B18): `NSTextView` with the system monospaced font of `Theme`, line numbers, the colors of `codeTheme` of `v15-focus-peek.tsx` from a small rule set of keywords, strings, comments and numbers for the languages of section 14 (decision 3), find in the file (cmd-F), go to line (cmd-L), undo. A file opens **read-only**, with a line that says why, when it is binary, not UTF-8, or above `FILE_READ_MAX_BYTES`. Line ends and a missing last line end are written back as they were read. cmd-S writes with the revision that was read. An answer `written` false shows the two versions side by side with "Keep mine" (write again with the new revision) and "Take theirs" (read again). A file that changed on disk while the owner edits it (the revision poll) is not replaced: a line says "Changed on disk. Reload, or keep yours and save over it".

## 4. The diff (cards E43, A27)

### 4.1 `diff_workspace { workspace_id }`

1. The base: `origin/<base branch>` when the project has an origin and that ref exists, else the local branch `<base branch>`. The merge base: `git merge-base <base> HEAD`. No base ref, or no merge base (unrelated histories): `FAILED_PRECONDITION` with the text `the branch has no common commit with <base>`.
2. The worktree tree (section 1), made with the code of checkpoints: the lead gives `checkpoint::worktree_tree` in the skeleton. It takes the line of the workspace (CONTRACTS-3.md 10.6: one checkpoint, restore or worktree tree of a workspace at a time), so a diff never removes the temporary index of a checkpoint that runs.
3. `git -c core.quotePath=false diff --raw --numstat -z -M --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ <merge base> <worktree tree>`. The output holds every raw record first, then every numstat record. A raw record is `:<old mode> <new mode> <old id> <new id> <letter>[score]\0<path>\0` (a rename or a copy: `\0<old path>\0<new path>\0`); a numstat record is `<added>\t<removed>\t<path>\0` (a rename: `<added>\t<removed>\t\0<old path>\0<new path>\0`). For example a rename of `a.txt` to `b.txt` with no change: `:100644 100644 <id> <id> R100\0a.txt\0b.txt\0` and `0\t0\t\0a.txt\0b.txt\0`. The status letters: `A` `ADDED`, `M` `MODIFIED`, `D` `DELETED`, `R` `RENAMED` (with `old_path`), `T` `TYPE_CHANGED`, `C` (a copy) `ADDED`. `added` and `removed` come from the numstat records; a binary file has `-\t-` there: no counts and `binary` true.
4. Files above `CHECKPOINT_FILE_MAX_BYTES` that are not in the tree are listed in `skipped` (path and bytes, at most `CHECKPOINT_SKIPPED_MAX`), not as changes.
5. Gives `diff { base, merge_base, files, added, removed, skipped, cut }`: at most `DIFF_FILES_MAX` files and `DIFF_LIST_BYTES` of encoded entries, in path order; `cut` when more. `added` and `removed` are the sums of all files, also of those after the cut.

### 4.2 `diff_file { workspace_id, path, old_path }`

`git -c core.quotePath=false --literal-pathspecs diff --no-color --no-ext-diff --no-textconv --src-prefix=a/ --dst-prefix=b/ -U3 -M <merge base> <worktree tree> -- [<old path>] <path>` (`old_path` comes from the client, from `diff_workspace`; without it git prints a renamed file as new). Gives `file_diff { path, text, cut }`: the output with every invalid UTF-8 byte replaced, then cut at `DIFF_FILE_MAX_BYTES` at a line end with `cut` true (the cut comes after the replacement, so the text is never above the limit). A path that is not in the diff: an empty text. A binary file: an empty text. The path rule of 3.1 holds.

### 4.3 In the app (card A27)

The header shows `+<added> -<removed>` (design 15, the top right). The Changes drawer (`v15-drawer-changes.png`) lists the files with their counts, and under the list the diff of the selected file: hunks with their head line, the line numbers of both sides, added lines on `add` at 12 percent, removed lines on `del` at 12 percent. `UnifiedDiff.parse(text) -> [DiffHunk]` is a pure function in `BastionKit`. A click on a line opens the file in the peek at that line. The header counts are read when the workspace shows and with the list (3.5), the diff when the drawer opens, every `LIST_POLL_INTERVAL` while it is open, and at the end of a turn with an `EDIT` tool call.

## 5. Pushes, pull requests and checks (cards E44, A28)

### 5.1 The repository

Only for a project whose origin is a GitHub repository: `https://github.com/<owner>/<name>(.git)` or `git@github.com:<owner>/<name>(.git)` or `ssh://git@github.com/<owner>/<name>(.git)`. `<owner>/<name>` is passed to every `gh` call as `--repo`, so a second remote (a fork's `upstream`) never changes the target. The organization of the project must have a GitHub login (CONTRACTS-2.md section 7); `gh` and `git` run with the environment of the workspace (its login and git identity). Else: `FAILED_PRECONDITION` with `this project has no GitHub origin` or `the organization of this project has no GitHub login`.

### 5.2 `push_branch { workspace_id, force }`

`git push --porcelain -u origin <branch>:<branch>` (always `-u`: a worktree made from `origin/main` has `main` as its upstream). With `force` true (only after the owner confirmed it in the app, after a rebase): also `--force-with-lease=<branch> --force-if-includes`, with no explicit value, so a commit that someone else pushed and that this worktree never had is never replaced (an explicit value would trust the last background fetch); never a plain `--force`. Hooks run (`pre-push` included), under `PUSH_TIMEOUT`. Gives `pull_request` when the branch has an open PR (5.4), else `done`. A push that origin refuses because the branch moved there (the porcelain line of the ref holds `!` and `[rejected]` with `non-fast-forward`, `fetch first` or `stale info`): `FAILED_PRECONDITION` `origin has commits that this branch does not have`, so the app can offer "Push with force" by the code alone. Any other failure: `TOOL_FAILED` with one of `origin refused the push`, `the push took too long`, `git could not push`.

### 5.3 `create_pull_request { workspace_id, title, body, draft }`

Only on the owner's click (ARCHITECTURE.md section 9). `title`: 1 to `PR_TITLE_MAX` characters, no control character. `body`: at most `PR_BODY_MAX_BYTES`.

1. The branch must have at least one commit that the base does not have (`git rev-list --count <base>..HEAD` above 0), else `FAILED_PRECONDITION` `the branch has no commit to propose`.
2. `push_branch` (5.2, no force).
3. A fresh ask: `gh pr list --repo R --head <branch> --state open --json number,url,isDraft,isCrossRepository,headRefName`. An open PR of the same repository: the answer is that PR with `existed` true, and nothing is made.
4. Else `gh pr create --repo R --base <base branch> --head <branch> --title=<title> --body-file <file> [--draft]`, with a body file of mode 0600 in `state/tmp/`, removed after.
5. The PR is read back (5.4) and is the answer.

The app's sheet fills the title with the title of the newest chat of the workspace and the body with "Made with Bastion." and the titles of its chats, each in a code span (so an `@name` in a title notifies nobody). It says how many files are not committed: they are not in the PR. The owner edits both before "Create".

### 5.4 The state of the PR, in the `git:` stream

`GitState` gets `pull_request` (unset when the branch has none), `pr_error`, and `unpushed`: the count of commits of the branch that `origin/<branch>` does not have (`git rev-list --count origin/<branch>..HEAD`; with no such ref, the count of `<base>..HEAD`), computed with `behind` and `ahead` (CONTRACTS-2.md section 9).

1. **The list**: for each project with at least one watched `git:` stream, when the last ask is older than `PR_INTERVAL`, and then every `PR_INTERVAL` while one is watched: `gh pr list --repo R --state all --limit PR_LIST_MAX --json number,url,state,isDraft,headRefName,isCrossRepository,updatedAt`, written to a file (`run_to_file`: the output can be large). PRs with `isCrossRepository` true are dropped. For each branch: an open PR counts first; with none, the newest by `updatedAt`.
2. **The checks**: for each watched workspace whose branch has a PR, in the same round: `gh pr view <number> --repo R --json statusCheckRollup,mergeable`, also to a file (`mergeable`: 5.6 rule 2). An entry `CheckRun` (`name`, `workflowName`, `status`, `conclusion`, `detailsUrl`, `startedAt`) or `StatusContext` (`context`, `state`, `targetUrl`, `startedAt`).
3. **The name of a check**: `<workflowName> / <name>` for a check run with a workflow name, else `name`; `context` for a status. Two entries with the same name: the one with the newest `startedAt` counts.
4. **The state of a check**: a `CheckRun` whose `status` is not `COMPLETED` is `PENDING`; a completed one by its `conclusion`: `SUCCESS` and `NEUTRAL` `PASSED`, `SKIPPED` `SKIPPED`, `CANCELLED` `CANCELLED`, `FAILURE`, `TIMED_OUT`, `ACTION_REQUIRED`, `STARTUP_FAILURE` and `STALE` `FAILED`, any other `FAILED`. A `StatusContext` by its `state`: `SUCCESS` `PASSED`, `PENDING` and `EXPECTED` `PENDING`, `FAILURE` and `ERROR` `FAILED`.
5. **The PR**: `number`, `url`, `state` (`OPEN`, `DRAFT` for an open PR with `isDraft`, `MERGED`, `CLOSED`), `checks` sorted by name and cut at `CHECKS_MAX`, and `checks_passed`, `checks_failed`, `checks_pending`, counted before the cut (`SKIPPED` and `CANCELLED` are in no count).
6. **URLs**: a URL that does not start with `https://` is replaced by an empty one. The app opens only `https://` URLs.
7. A failed ask keeps the old state and sets `pr_error` to one of the fixed texts `GitHub did not answer`, `the GitHub login of this organization is not logged in`, `gh failed`.
8. On protocol 2, `GitState.check_timings` holds one `CheckTiming` per visible check from the same observation, after picking the newest runs, sorting and cutting. Omit the list when no run has a time. Use the `CheckRun` values `startedAt` and `completedAt` for a passed or failed run with both dates, `startedAt` alone for `IN_PROGRESS`, and an empty record otherwise. A retained read with `pr_error` retains its times. A replacement replaces both lists. Clients show time only for a current, error-free pull with aligned lists and valid, ordered UTC dates no later than their clock. Do not send timings on protocol 1 or in command replies.

### 5.5 In the app (card A28)

The header shows the PR as a chip `#<number>` in the color of its state (open `add`, draft `soft`, merged `blue`, closed `mute`); a click opens the URL. The Checks drawer (`v15-drawer-checks.png`) lists the checks with their state; a click opens the check's URL. A button "Push" in the workspace header when `unpushed` is above 0. When a push answers `FAILED_PRECONDITION` (origin moved), the app offers "Push with force" with a confirmation that says that the commits of origin that this branch does not have are replaced.

**Replaced on 25 Nov 2026 (5.6).** In the Mac app, "Create PR", "Push", "Push with force" and the sheet of 5.3 are gone: one action button sends each step to the agent. The chip and the Checks drawer stay. The commands `push_branch` and `create_pull_request` stay in the protocol.

### 5.6 One action button, through the agent (cards E44c, A28c)

Decided by the owner on 25 Nov 2026 (`notes/2026-11-25-owner-notes-pr-buttons.md`): every step from a commit to the merge is a prompt to the agent, as in Conductor, so it shows in the chat. GitHub is asked every 30 seconds.

**Engine (E44c).**

1. `PR_INTERVAL` is 30 seconds (it was 60).
2. `PullRequest.conflicts`: true when `mergeable` is `CONFLICTING` in the `gh pr view` of 5.4 rule 2, and the PR is open or a draft. `MERGEABLE`, `UNKNOWN` (GitHub has not computed it yet), no value, or a merged or closed PR: false. The read-back of 5.2 and 5.3 asks for `mergeable` too, with the same rule.
3. `GitState.uncommitted`: the count of records of `git --no-optional-locks status --porcelain=v1 -z --untracked-files=all --no-renames` in the worktree, computed with `unpushed`. The same files as `FileListing.uncommitted` of the app (3.2).
4. Protocol 1 gets neither field (CONTRACTS-7.md 2.4): `version.rs` clears them in the `git:` stream and in the `pull_request` result.

**App (A28c).** The header shows the chip of 5.5 and at most one action button (`prbar.action`), in the look of "Create PR" (`Theme.Review`, card A916). It shows only when the project has a GitHub origin and its organization a GitHub login (5.1), and the host is connected (`isReady`). Its action is the first row that holds:

| # | When | Label | A click |
|---|---|---|---|
| 1 | The PR is merged | Archive | Opens the archive sheet of the workspace, as the menu "Archive Workspace…" does. No prompt |
| 2 | `uncommitted` above 0 | Commit and push | Prompt 1 |
| 3 | `unpushed` above 0 | Push | Prompt 2 |
| 4 | No PR, or a closed one, and `ahead` above 0 | Create PR | Prompt 3 |
| 5 | An open or draft PR with `conflicts` | Resolve conflicts | Prompt 4 |
| 6 | An open or draft PR with `checks_failed` above 0 | Fix checks | Prompt 5 |
| 7 | An open or draft PR with `checks_pending` above 0 | Merge, off, with the tooltip "Checks are still running" | Nothing |
| 8 | An open or draft PR | Merge | Prompt 6 |

No row holds: no button. The prompt goes to the chat on the screen, or to a new chat when the workspace has none, exactly as "Rebase" (section 6): the same `sendPrompt`, so a checkpoint comes first and a prompt sent while a turn runs waits in the queue (CONTRACTS-3.md 7.4). One at a time for a workspace: the button is off while its prompt is on its way. The tooltip of an enabled button is the first sentence of its prompt. `<base>` is the base branch of the project (`main` when empty), `<number>` the number of the PR, No text from GitHub goes into a prompt: the name of a check is anyone's who can push a workflow, so the agent lists the failed checks itself.

1. `Commit every change in this workspace with a short message that says what changed, then push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. If a hook fails, fix the cause and try again. Never use --no-verify or a plain --force.`
2. `Push this branch to origin. If origin has commits that this branch does not have: when they are only this branch's commits from before a rebase, push with --force-with-lease --force-if-includes; else merge them in first, then push. Never use --no-verify or a plain --force.`
3. `Open a pull request of this branch into <base> with gh. First commit and push anything that is left. Give it a short title, and a body that says what changed and how it was tested. Then tell me its number.`
4. `Pull request #<number> has conflicts with <base>. Fetch, merge origin/<base> into this branch, and resolve every conflict so that the work of both sides stays. Run the tests, then commit and push. Do not rebase: the branch is already on GitHub.`
5. `Checks failed on pull request #<number>. List them with gh pr checks <number>, read the logs of the failed ones with gh, fix the cause, run the tests, then commit and push.`
6. `Merge pull request #<number> with gh pr merge <number> --squash. If it is a draft, mark it ready first with gh pr ready. If GitHub refuses, tell me why and change nothing else.`

"Rebase" (section 6) stays as it is, beside the button. It does not push, so a branch that it rewrote still has its old commits on origin, and the next step is "Commit and push" or "Push". Prompts 1 and 2 then push with a lease, as "Push with force" of 5.2 did: a merge would bring the old copies of the commits back into the PR (review of 26 Nov 2026). `--force-if-includes` refuses when origin got a commit that this branch never saw, also after the engine's own fetch moved `origin/<branch>`.

### 5.7 The merge, the details and the refresh of a PR (cards E44d, A28d)

Added on 5 Dec 2026 at the owner's ask: the app merges a PR itself, shows what GitHub shows of it, and asks for its state when it comes to the front. The action button of 5.6 stays as it is; these commands are for the PR drawer of `docs/TODO.md` section 8. Each runs `gh` with `--repo R` in the worktree, with the environment of the workspace, and is refused as `push_branch` is (section 2 and 5.1). A failure of `gh` is one of the fixed texts of 5.4 rule 7 unless a rule below says otherwise; what `gh` printed goes to the log only.

#### 5.7.1 `merge_pull_request { workspace_id, method }`

Only on the owner's click: from the device `cli` it is refused with "Use the app." (an agent merges with `gh` itself, 5.6 prompt 6). Stored, so a resend after a cut never merges twice.

1. `method` is `MERGE`, `SQUASH` or `REBASE`, else `INVALID_ARGUMENT`, before any run.
2. The open PR of the branch, as 5.3 step 3. None: `FAILED_PRECONDITION` `this branch has no open pull request`.
3. `gh pr view <number> --repo R --json statusCheckRollup,mergeable,reviewDecision,mergeStateStatus,headRefOid`: its checks (5.4), `conflicts` (5.6) and review (CONTRACTS-17.md 8.2).
4. Each `FAILED_PRECONDITION`, the first that holds: a draft, `a draft pull request cannot be merged`; `conflicts`, or the merge state `DIRTY`, `the pull request has conflicts with its base branch`; `checks_failed` or `checks_pending` above 0, `a check of the pull request failed or still runs`; a merge state other than `CLEAN`, `HAS_HOOKS` and `UNSTABLE` (`BLOCKED`, `BEHIND`, `UNKNOWN`, none), `GitHub does not allow this merge yet`.
5. `headRefOid` must be the last commit of `refs/heads/<branch>` in the worktree, so GitHub merges what the workspace holds: no commit that is not pushed is left behind, and none that the owner never saw goes in. Else, and when the worktree has no such branch, `FAILED_PRECONDITION` `the pull request does not end at the last commit of this branch`. A `headRefOid` that is not 40 or 64 lower-case hex characters: `TOOL_FAILED` `gh failed`. A `git` that does not start or end: `TOOL_FAILED` `git could not read the branch`.
6. `gh pr merge <number> --repo R --merge|--squash|--rebase --match-head-commit=<headRefOid>`, under `TOOL_TIMEOUT`: GitHub refuses too when the head moved after step 3. Never `--admin` (it passes over the rules of the branch), `--auto` or `--delete-branch` (the worktree stands on the branch). A status that is not 0: the texts of 5.4 rule 7, with `GitHub refused the merge` in the place of `gh failed`.
7. The PR is read back (`number,url,state,isDraft,statusCheckRollup,mergeable,reviewDecision,mergeStateStatus`) and is the answer: `MERGED`, or still `OPEN` when a merge queue took it. A read back that fails: the PR of step 3 with the state `MERGED`, `conflicts` false and no merge state (decision 19: the merge happened). The `git:` streams show the answer at once.

#### 5.7.2 `read_pull_request { workspace_id }`

Reads only.

1. **The PR of the branch**: `gh pr list --repo R --head <branch> --state all --limit PR_LIST_MAX --json number,url,state,isDraft,headRefName,isCrossRepository,updatedAt`, picked as 5.4 rule 1 (open first, else the newest). None: an empty `pull_request_details`, with no `pull_request`.
2. `gh pr view <number> --repo R --json title,body,comments,reviews,statusCheckRollup,mergeable,reviewDecision,mergeStateStatus`. `pull_request` gets its checks, `conflicts`, `review_decision` and `merge_state` as a round does (5.4, CONTRACTS-17.md 8.2); the `git:` streams show it at once.
3. `title` cut at `PR_TITLE_MAX` characters; `body` at `PR_BODY_MAX_BYTES`. `comments` (`author.login`, `body`, `createdAt`, `url`) and `reviews` (`author.login`, `state`, `body`, `submittedAt`), each in GitHub's order, oldest first: the newest `PR_COMMENTS_MAX`, and `cut` true when some were left out. Each `body` cut at `PR_COMMENT_MAX_BYTES`, at a character border. Only GitHub's words and forms reach a client: a review `state` other than `APPROVED`, `CHANGES_REQUESTED`, `COMMENTED`, `DISMISSED`, `PENDING`, a time not of the form `2026-12-05T10:00:00Z` (a fraction and an offset may follow), and a URL that is not `https://` are empty. An output that is no JSON object: `TOOL_FAILED` `gh failed`.

#### 5.7.3 `refresh_pull_request { workspace_id }`

An app that comes to the front sends it for the workspace on its screen, so it does not wait up to `PR_INTERVAL` for the next round. The PR of the branch as 5.7.2 rule 1, viewed as a round views it (`statusCheckRollup,mergeable,reviewDecision,mergeStateStatus`). The answer is that `pull_request`, or `done` when the branch has none, and the `git:` streams show it at once.

#### 5.7.4 Review a specific commit before merging (E4199, A4200)

This is a separate app action. The button and prompts of 5.6 and the commands of 5.7.1 to 5.7.3 stay as they are. Both commands require an app on protocol 2. They run beside other work and are bound to the displayed host and connection. An older host that does not know the commands cannot offer this action.

1. On a click to review the merge, `prepare_pull_merge` (283, read only) takes the workspace ID, its creation time and the selected number. It answers `pull_merge_target` (241). Require the same ready, active workspace, project, organization and GitHub login. Resolve the repository from the origin. Require the exact open number, its GitHub URL and the branch in that repository. Refuse forks, drafts, conflicts, failed or pending checks, missing or incomplete verification, required reviews, changes requested and all refusals of 5.7.1. Read the actual base branch and verify the full head commit against the local branch.
2. The target carries the workspace and project IDs and creation times, organization and GitHub login IDs, repository, branch, number, actual base branch and head commit. Show the owner what will merge and where. Ask for the method and an explicit, separate confirmation.
3. `confirm_pull_merge` (284, stored) takes that target and the method of 5.7.1. Repeat the checks, require every field still matches and send the merge once for that repository and number with `--match-head-commit` bound to the reviewed head. Return `pull_request` only from a matching readback. An open request is still open. If the result cannot be established, show an uncertain outcome and ask the owner to check GitHub. Never retry automatically, including on reconnect or by using the earlier command.

## 6. Behind, and the rebase button (card A29)

The `git:` stream has `behind` (CONTRACTS-2.md section 9). When `behind` is above 0, the workspace header shows "Behind <base> by <n>" and a button "Rebase". The button sends this prompt, with `<base>` filled in, to the chat on the screen (a prompt, so a checkpoint comes first, ARCHITECTURE.md 22.5); with no chat in the workspace it makes one first:

```
Rebase this branch on <base>. Fetch first. Resolve every conflict so that the work of both sides stays, then run the tests and tell me what changed. Do not push.
```

A project with no origin has `behind` 0 and never shows the button. Nothing in the engine changes for this.

## 7. Archive, restore and delete (cards E45 lead, A30)

ARCHITECTURE.md 22.6 holds the method. Here are its exact rules.

### 7.1 States, store, intents

- The states `ARCHIVING`, `ARCHIVED` and `RESTORING` exist in the schema since part 2. The commands of 2 respect them.
- Migration `0003_part6.sql` adds to `workspace`: `archive_checkpoint INTEGER` (the number of the checkpoint of the archive; NULL when not archived), `archive_choices TEXT` (the choices of the archive as JSON, written before step 4: a resume reads only them) and `archived_ms INTEGER`; and to `organization`: `account_change TEXT NOT NULL DEFAULT 'automatic'`. `SCHEMA_VERSION` becomes 3. `Workspace` gets `archived_ms`.
- `WorkspaceStep` gets the values `ARCHIVE` and `RESTORE`: `step` in `ARCHIVING` and `RESTORING` is one of them, and the number of the step of 7.4 or 7.5 is in the intent.
- Each of the three commands writes an intent before each step that changes a disk, and clears it at the end, in the intent table of CONTRACTS-2.md 6.1. At a start of the engine (CONTRACTS-2.md 6.6, extended): an intent of an archive whose step 4 had not started goes back to `READY` (nothing was moved; `archive_checkpoint` and `archive_choices` are cleared); an intent from step 4 on goes on from the step after the last that finished, with the stored choices (each step can run again: a moved file is not there any more, a removed worktree is gone). A restore that did not finish goes on from its step. A delete that did not finish goes on (7.6). **Nothing else is deleted at a start**: no sweep of refs or folders that look orphaned (two engines on one host can share a project, and a store can come back from a backup).
- A step that fails: the state goes back to the state before the command when no step from 4 on (archive) or from 2 on (restore) had begun (and the two archive columns are cleared); else it stays in `ARCHIVING` or `RESTORING` with `step` and `error` set, and the owner sends the same command again (section 2 allows it): it goes on from that step, with the stored choices (the `choices` of the resend are not read).

### 7.2 What an archive refuses

`preview_archive` and `archive_workspace` answer `FAILED_PRECONDITION`, and change nothing, when: the project is of kind `FOLDER` (the folder is the owner's main folder); the state is not `READY`; `HEAD` does not name the branch of the workspace (the text names neither: `the worktree is not on the branch of this workspace`); or git is in the middle of an operation (the git folder of the worktree has `MERGE_HEAD`, `CHERRY_PICK_HEAD`, `REVERT_HEAD`, `BISECT_LOG`, `rebase-merge/` or `rebase-apply/`, or its index holds a conflict, as a `stash pop` leaves it: `finish or abort the git operation first`).

### 7.3 `preview_archive { workspace_id }`

Gives `archive_preview { lost, running_chats, live_terminals }`.

- `running_chats`: the chats with a turn that runs. `live_terminals`: the terminals that are alive. The archive stops them; the app names them in its confirmation.
- `lost`: what a checkpoint made now would not keep, and what no other rule keeps. Computed from the worktree tree (section 1) and `git status --porcelain=v2 -z --ignored=matching --untracked-files=normal` (ignored content comes as folders, collapsed by git):
  - `TOO_LARGE`: an untracked file above `CHECKPOINT_FILE_MAX_BYTES`.
  - `IGNORED`: an ignored file or folder, except `.context/`, the shared folder links, the files of the copy list whose bytes equal the master copy, `.bastion-write-*` files, and the folders named in `REBUILD_FOLDERS` or in the project's `rebuildable` list. One entry for each ignored top folder that git gives, with its total bytes.
  - `CHANGED_COPY`: a file of the copy list whose bytes differ from the master copy.
  - `NESTED_REPO`: a folder that is a git repository of its own (a checkpoint keeps it as a link with no content).
  - A folder that is a repository with no commit is `NESTED_REPO` too. A folder of `REBUILD_FOLDERS` or `rebuildable` is left out at any depth (`pkg/node_modules/`). `git status` runs with `--no-renames`.
- The entries are sorted by path. At most `LOST_LIST_MAX` entries and `LOST_LIST_BYTES` of encoded entries; then one entry with the path `…`, `count` the number of the rest, and their bytes. The `…` entry accepts only `KEEP` (nothing that the owner did not see is moved to a shared folder or deleted). `running_chats` and `live_terminals` are IDs.

### 7.4 `archive_workspace { workspace_id, choices }`

`choices` gives, for each entry of `lost`, `MOVE_TO_SHARED`, `KEEP` or `DELETE` (the `…` entry: `KEEP` only, and it holds for all the rest). Before step 1, nothing changed yet, the engine refuses with `INVALID_ARGUMENT`: a missing choice, a choice for a path that is not an entry, a choice other than `KEEP` for `…`, and a `MOVE_TO_SHARED` that breaks one of these rules (`<top>` is the first part of the path: for an entry `data/` it is `data`): the worktree tree holds no path under `<top>` (no tracked file and no small untracked file there: they would come back into a folder that must be a link); `<main>/<top>` does not exist or is an empty folder; every entry under `<top>` has the same choice; the entry is not `CHANGED_COPY`; the project file can be written (it is not `FILE_BROKEN`, CONTRACTS-2.md section 4).

1. State `ARCHIVING`. Every chat of the workspace is marked as being stopped (so the queue does not start, CONTRACTS-3.md 7.4); a turn that runs is interrupted (CONTRACTS-3.md 7.5); every process is stopped (`stopped`); pending approvals end as the end of a process ends them. The queues stay.
2. Every terminal of the workspace is closed.
3. A checkpoint of the kind `BEFORE_ARCHIVE` (a new kind; its note goes into no chat). **A checkpoint that fails ends the archive**: the state goes back to `READY`, nothing was moved, the answer is `TOOL_FAILED` `the checkpoint failed: nothing was archived`. Its number goes into `workspace.archive_checkpoint`, with the intent, before step 4. A resume of an archive never runs step 3 again once its number is stored.
4. `lost` is computed again (7.3). An entry that has no choice now (a file that came after the preview), other than one that the `…` entry covers: the archive stops, the state goes back to `READY` (the archive columns cleared), and the answer is `FAILED_PRECONDITION` `files changed since the preview` (the app shows the new preview). A choice whose entry is gone now is skipped. A process that the engine did not stop (a `nohup` server) can still write: what it writes after this step is lost with the worktree, as the confirmation of the app says.
5. The choices. `KEEP`: the entry moves to `state/archive/<workspace_id>/files/<path>` (a rename; across two disks a copy, `fsync`, then the removal of the source). `MOVE_TO_SHARED`: `<worktree>/<top>` moves to `<main>/<top>`, then the project file gets `<top>` in its shared folders. `DELETE`: nothing now (step 7 removes it).
6. `.context/` moves to `state/archive/<workspace_id>/context/` (ARCHITECTURE.md 22.6 says `state/context/<id>/`: one folder for each archive is simpler to remove; section 15).
7. `git worktree remove --force <folder>`; then, only when `<folder>` is exactly `<root>/w/<workspace_id>`, whatever is left of it is removed; then `git worktree prune`. The branch stays, local and remote.
8. State `ARCHIVED`, `archived_ms`, and the port block is free.

### 7.5 `restore_workspace { workspace_id }`

1. Refused (`FAILED_PRECONDITION`, nothing changes) when the branch has commits that the checkpoint does not know: `git merge-base --is-ancestor <branch> <head of the checkpoint>` fails (the branch moved since the archive: decision 6). The text: `the branch has new commits since the archive: make a new workspace from it`. A branch that no longer exists is made again at the head of the checkpoint. The branch is the one of the workspace row (the checkpoint's own message is not read).
2. State `RESTORING`. When another workspace holds the old port block, `port_base` becomes 0 first (the unique index of ports counts `RESTORING`). `git worktree add <root>/w/<workspace_id> <branch>`. A branch that is checked out in another worktree: `FAILED_PRECONDITION` `the branch is checked out in another folder`.
3. The files of the checkpoint `archive_checkpoint` as a restore does it (CONTRACTS-3.md 10.7, the three commands), so the work is back as uncommitted work. It comes back **unstaged**: a file that was staged and new is untracked again, and files that git did not track get the modes 0644 or 0755 (decision 7).
4. The kept files (`state/archive/<id>/files/`; a kept repository replaces the empty folder that the checkpoint left at its place) and `.context/` move back first, then the steps of CONTRACTS-2.md 6.1 run from `COPY` (the copy step skips a file that exists: a kept `.env` stays), the shared links, the exclude file, a port block (the old block when it is free).
5. The setup command, under the rules of CONTRACTS-2.md 6.1 step `SETUP` (approved: it runs; else it waits for Return in the Setup tab).
6. State `READY`. `archive_checkpoint` and `archived_ms` are cleared; `state/archive/<id>/` is removed. The chats are as they were; the next prompt starts a process with `--resume`.

### 7.6 `delete_workspace { workspace_id, name }`

Only for an `ARCHIVED` workspace, and only when `name` equals its name (else `INVALID_ARGUMENT` `the name does not match`). The order: an intent `delete`; then the files while the rows still exist: the journals of its chats, the checkpoint refs (`refs/bastion/cp/<workspace_id>/*`), `state/archive/<workspace_id>/`; then, in one transaction, the rows of the workspace, its chats, prompts, turns and checkpoints (the usage rows stay: history with no content), and the intent. A crash in the middle: at the next start the intent is found and the delete goes on (removing what is already gone is no error). The branch stays. `chat_removed` and `workspace_removed` go out on the `host` stream.

### 7.7 Test 18

`tests/workspace/test18.sh`: a workspace with uncommitted and staged work, a changed `.env` (a copied file), a 1 GB file outside git, and a shared folder. Preview: the big file is `TOO_LARGE`, `.env` is `CHANGED_COPY`. Archive with `KEEP` for both; restore. Every byte of every file is back (compared file by file), `git status --porcelain` is the same as before when the index letter is ignored (the staged work is unstaged now, as 7.5 says, and a staged new file comes back untracked), the shared folder was not touched, and nothing was lost without a choice.

## 8. Notifications and "next unread" (card A31)

App only. A macOS notification (`UNUserNotificationCenter`) when a chat changes its `AgentDot` while it is not on the screen or the app is not active: to `needsYou` ("<workspace> · <chat title> needs you", with the tool of the approval), or from `working` to `unread` or `error` ("<workspace> · <chat title> finished" or "… failed"). Only a change seen live counts: the first snapshot after a start or a reconnect notifies nothing. A click on the notification shows that chat. At most one notification for a chat in `NOTIFY_MIN_GAP`. The first one asks macOS for the permission (the dialog is the owner's). A program with no bundle identifier (the tests, `swift run`) makes no notification call at all. "Next unread" (shift-cmd-J; cmd-J is Toggle Terminal): the next chat in the order of the rail whose dot is `needsYou`, then `unread`, then `error`; with none the menu item is off. The rail shows the count of such chats beside its bottom button.

## 9. The account of a chat (cards E46 lead, A36)

### 9.1 A change by hand

`update_chat` gets `account`: the **name** of an account of the organization for `claude` (`AgentAccount.name`, as CONTRACTS-3.md 3.2), or `a`. Another name: `NOT_FOUND`. The change takes effect at a turn boundary: an idle process is stopped now (`stopped`), one in a turn at its end. Before the next start of a process the engine:

1. Writes the note `account` (`from`, `to`, `by`: `user`, `limit`, or `back` of 9.3) into the journal. It gives the event `notice` with the text `Now on account <to>` (for `back`: `Back on account <to>: its limit reset`).
2. Copies the transcript: the file `<config of from>/projects/<encoded folder>/<native_session_id>.jsonl` (the encoded folder: the absolute folder of the workspace with every character that is not an ASCII letter or digit replaced by `-`, as Claude names it) to the same path in the config folder of `to`, as a new file and a rename over the old one, **always** (an older copy of a turn made before would be missing the newer turns), except when both paths resolve to the same file (the owner's own link of `projects`, as on the 16). The folder `<native_session_id>/` beside it (the agent's files of that session) is copied the same way when it exists.
3. Starts the process under the config folder of `to` with `--resume` (CONTRACTS-3.md 6.2).

### 9.2 At a limit

`DECODER_VERSION` becomes 3: `TurnCompleted.limit` is true when the `result` of the turn has `is_error` true **and** either its error text holds `usage limit` (no case) or a `rate_limit_event` of this turn had `rate_limit_info.status` `rejected`; never when the error text holds `context` (a full context window is no usage limit). A turn that ended well is never `limit`, whatever its events said. (No recording holds a real limit: decision 10. The journal keeps the frames, so a fix of this rule reads every chat again.)

When a turn ends with `limit`, and the organization's `account_change` is `automatic` (a new field of `Organization`, default `automatic`), the engine looks for the next account of the organization for `claude`, in its order, after the current one and then from the first (wrapping around once, never the current one). An account is tried at most once until a turn of the chat ends without `limit` (the count is in memory and in the `account` notes: it survives no restart, and that is accepted). An account qualifies when, for each standard window (10.2), its newest sample newer than `LIMIT_SAMPLE_FRESH` (any source) has no percent of 100 or more and a status that is not `rejected` or `limited` (an unknown percent counts as below 100: decision 25); an account with no such sample at all qualifies too. With one: the change of 9.1 (`by` `limit`), then the engine **starts the turn itself** (a fourth moment of start, added to CONTRACTS-3.md 7.4): with the blocks of the same prompt when the turn made no item of the agent, else with the text `Continue.` as a new prompt that it accepts and delivers at once (the work of the turn is in the transcript; the agent must not do it twice). With none, or with `account_change` `manual`: the note `limit_wait` (`resets_at_ms`: the earliest reset of a full window of the current account, or 0 when not known) gives the state `LIMIT_WAIT` (CONTRACTS-3.md 6.1) and `Chat.resets_at_ms`. The queue waits; the owner chooses in the app (card A36): "Continue on account <x>" (any other account: `update_chat` with `account`, then `retry_chat`; for a chat in `LIMIT_WAIT`, `retry_chat` starts the turn as the automatic change does: the same blocks, or `Continue.`), or wait (at the reset the app shows the chat as idle again; nothing starts by itself, as CONTRACTS-3.md 7.4 says for every start).

This changes ARCHITECTURE.md section 21 ("samples never choose an account"): the samples choose among the accounts here, by the owner's decision of sequential failover (decision 9).

### 9.3 A full account waits for its reset, and the first account comes back (added 23 Nov 2026, the owner's ask of `docs/TODO.md` section 96)

The owner puts the account whose usage comes back soonest (the one with a 5-hour window) first, and a reserve after it. Three rules, all for the kinds of the limit rule (CONTRACTS-5.md 12.4):

1. **A full window counts until its reset.** In the rule of 9.2, the newest sample of a standard window counts when it is newer than `LIMIT_SAMPLE_FRESH`, **or** when it is full (as 9.2 says) and its `resets_at_ms` is after now. So no chat tries an account before the reset that its own limit gave, and nothing polls: at the reset the sample stops counting, and the account qualifies again. A newer sample of the window (a probe that sees room) wins, as before. The reset of `limit_wait` comes from the same samples.
2. **A new chat** with no account named (`create_chat` with `account` empty) gets the first account of the order of its kind that qualifies by its samples (its config folder is not checked here, as before), or the first account when none does. A name given by the client is kept.
3. **Back to the first account.** When a prompt starts a new process for a chat (no process lives), with `account_change` `automatic`, the engine looks at the accounts **before** the chat's account in the order: the first one that qualifies at a limit (9.2: samples and config folder) and that this chat did not hit a limit on since its last turn with no limit goes first. The change of 9.1 runs before the start, with `by` `back`. Never for a chat whose account the owner chose (`update_chat` with `account`, or `create_chat` with a name; in memory, as the count of 9.2), never while the chat waits (`LIMIT_WAIT`), and never for the prompt of the engine after a limit or the first turn on a new account. A process lives up to `AGENT_IDLE_STOP` (1 hour) after its last turn, as long as the prompt cache of Claude Code on a subscription (its transcripts write only `ephemeral_1h` tokens, seen on 23 Nov): so the change mostly comes when that cache is gone, and costs none.

Not in this version: a state "Full until 15:40" on each account row of Settings → Account (the page shows the 5-hour share of each account already), and a move of a chat whose process still lives.

### 9.4 A chat that waits continues by itself after the reset (added 25 Nov 2026, the owner's ask of `docs/TODO.md` section 23)

**Setting the default from Usage** (E4055). Protocol 2 app command `set_reset_default` (382) is stored. Match organization ID, name, creation time and the exact previous `continue_at_reset`, including empty. Only change that field to `on` or `off` and return and publish the Organization. Keep each chat’s explicit choice. This command never starts a chat or schedules a timer. The engine consults the default when it arms a wait and checks it again when the timer fires. Changing the default to off can prevent an already scheduled restart. Turning it on does not schedule an existing unarmed wait.

1. **The setting.** `Organization.continue_at_reset`: `on` (the default, also when empty) or `off`; another value is `INVALID_ARGUMENT`. Stored as given (migration `0016_continue_at_reset.sql`). The Mac shows it as the switch "Automatically restart after a limit" on Settings → Account, under "Change account at a limit". **A chat's own choice wins:** `update_chat` with `continue_at_reset` true or false stores `on` or `off` for that chat (the column `chat.continue_at_reset`, empty: its organization's), and `Chat.continue_at_reset` sends it. Off drops the continue of the wait now; on arms the wait again, also one that rule 5 stopped. A move to another host does not take the chat's choice.
2. **Armed at each `limit_wait`.** When the note `limit_wait` is written (9.2), and at the start of the engine for every chat that waits, the engine looks at the accounts the chat may use: every account of its kind in the order with `account_change` `automatic` and an account that the owner did not choose, else only the chat's own. For each, the latest known reset of its full windows (all of them must reset); the earliest of those that is ahead is the reset of the wait. With none ahead, a reset of the note `limit_wait` that has passed (the engine was down at that moment) is the reset: the chat goes on now, once. With neither, when an account of that list qualifies now (9.2) and the chat hit no limit on it since its last turn without one, the reset is now: there is nothing to wait for (added 2 Dec 2026: a chat waited 9 days on an account with room, after a start there failed). `Chat.continues_at_ms` is that reset plus `LIMIT_RESET_GRACE` (60 s), only in `LIMIT_WAIT`; 0 when the setting is off, no account has room and no reset is known, or rule 5 stopped it. **A start in a wait that fails** (the owner's `retry_chat` or the engine's own continue: the agent does not answer the start request, or ends before it is ready) arms the wait again by this rule, except while the engine stops. No cron job: a task of the engine reads the wall clock in steps of at most a minute, so a host that slept continues once when it wakes.
3. **The continue.** At `continues_at_ms`, chats of one reset go one after the other, `LIMIT_RESET_SPACING` (30 s) apart. Nothing happens when the wait is no longer the same one (a newer `limit_wait`, a turn, the owner's retry), the workspace is archived, or the setting went off. The accounts on which the chat hit a limit are forgotten; the first account of the list of rule 2 that qualifies (9.2) takes the chat, with the note `account` `by` `back` when it is another one (9.1, also with a process that still lives). None qualifies: a newer sample says the limit is still there, and the chat waits again for its new reset. Then the notice `The limit reset: this chat goes on by itself.` and the start of 9.2: the same blocks when the turn made no item, else `Continue.`, then the queue.
4. **A full window whose reset passed** says nothing in the rule of 9.2, however fresh its sample: the window is new.
5. **It stops by itself.** When a chat that the engine continued at a reset waits at a limit again, or its start fails, before a turn ends without a limit, it is not armed again: the notice (warning) `The chat did not go on after the reset, so it waits for you. Continue by hand.`, and `continues_at_ms` 0. A stop of the owner (`stop_chat`, an archive) of a chat that waits, or that the engine was continuing, does the same with no notice. A turn without a limit, or the owner's `retry_chat`, allows the next continue. In memory only, as `limited`.
6. **Protocol.** The three fields are of protocol 2: a connection of version 1 gets neither (`engine/net/src/version.rs`, as part 8's fields).
7. **The app.** At the right of the buttons of the waiting chat's line, the switch "Automatically restart at <time>" (the format of `It resets at`; the time is `continues_at_ms`, else a minute after `resets_at_ms`, else none), which shows the chat's choice (else its organization's) and changes it for this chat. The dot of such a chat is not "needs you": it does not need the owner. **Codex** goes through the same rules: its reset comes from `account/rateLimits/updated`. The iPhone has no limit line yet.

Not in this version: the setting "Longest wait" of TODO.md 23.3 (the owner asked for the weekly window, so every wait counts), and `autoContinueAtUsageLimit` off through `--settings`: Claude Code's own wait is for an interactive session, and a chat in stream mode ends its turn at the limit (9.2), so no chat continues twice. To check at the first real limit (TODO.md 23.5).

## 10. The usage dashboard (cards E47, A32)

### 10.1 `usage_query { from_ms, to_ms, group_by, filter, utc_offset_minutes }`

Gives `usage_report { rows, cut, price_coverage, workspace_models, day_coverage }`, from the three tables only (CONTRACTS-3.md section 9), for rows with `from_ms <= ts_ms < to_ms`.

- **Two families of keys.** Turn keys: `DAY`, `DAY_HOUR`, `HOUR`, `WEEKDAY`, `AGENT`, `ACCOUNT`, `MODEL`, `ORGANIZATION`, `WORKSPACE`, `CHAT`, `TURN`, read from `usage_turn`. Tool keys: `DAY`, `DAY_HOUR`, `HOUR`, `WEEKDAY`, `TOOL`, `SOURCE`, `WORKSPACE`, `CHAT`, read from `tool_call` (its workspace comes from the `chat` row; a chat that was deleted gives `unknown`). **The family of a query** is tools when a group or filter key is `TOOL`, `SOURCE` or one of the tool-only keys below. Otherwise it is turns. A tools query with a turn-only key: `INVALID_ARGUMENT`.
- **Reported facts** (E3764). Three more turn-only keys work as groups or filters over `usage_turn`. `TURN_STATUS` is one of `completed`, `failed`, `interrupted`, `max_turns` or `unknown` for any other stored word. `COST_REPORTED` and `DURATION_REPORTED` are each `reported` for a non-NULL value (including zero), else `missing`. These group model rows. A turn can appear under more than one key value, so a client counts the same turn once and must never add up a repeated duration. A missing model price is never a claim of free usage. This is historical usage, not the current chat status. Turns without usage rows are absent. An older host can reject these added keys as invalid. No automatic replay.
- **Ended calls** (E3813). Five tool-only keys group and filter `tool_call`. `TOOL_ITEM` and `TOOL_TURN` are the stored item and turn IDs within a chat. `TOOL_STATUS` is `completed`, `failed`, `declined`, `cancelled` or `unknown`. `TOOL_APPROVAL` is `allow_once`, `deny`, `expired`, `cancelled`, `none` for NULL (no answer recorded) or `unknown` for other stored words. `TOOL_DURATION_REPORTED` is `reported` for a non-NULL duration, including zero, else `missing`. Only grouping by both `CHAT` and `TOOL_ITEM` identifies one ended call. That row sets `ts_ms` to the end and gives the stored `chat_id` and `turn_id`. Clients verify both IDs, keep unknowns and partial ranges explicit, and never infer inputs or active permissions. Older hosts may reject these keys. Do not retry automatically.
- **A row of a turn** (`TURN` in `group_by`): `ts_ms` of the row is the end of the turn and `chat_id`, `turn_id` are set, so the app can put the limit samples of that chat and turn beside it (view 4 of ARCHITECTURE.md 21: `LimitSample` has `chat_id` and `turn_id`).
- **Formats** of a key, in the time zone `utc_offset_minutes`: `DAY` `YYYY-MM-DD`, `DAY_HOUR` `YYYY-MM-DD HH`, `HOUR` `00` to `23`, `WEEKDAY` `1` (Monday) to `7`; `WORKSPACE`, `ORGANIZATION`, `CHAT` the IDs (the app has the names); `TURN` `<chat_id>/<turn_id>`. One offset for the whole query: a change of the clock inside the range is off by one hour, and that is accepted.
- **Filters**: a list of `{ key, values }`; a row passes when, for each filter, its value is one of the values (AND between filters, OR inside one).
- **Sums**: `turns` counts distinct `(chat_id, turn_id)`; `duration_ms` sums the duration of each distinct turn once; the token buckets sum the non-NULL values and `reported` counts the rows with a value (the app shows "not reported" for 0); `cost_reported_usd`. Tool rows: `calls`, `failures` (status `failed`), `duration_ms`, `output_bytes`.
- **Price coverage** (E4050). When the only group is MODEL or WORKSPACE and the family is turns, `price_coverage` has one record per returned row, in the same order. `key` repeats the exact group name. `rows` counts contributing usage_turn rows after filters. `reported` counts those with a non-NULL price, including explicit zero. One turn can involve several models. A missing price contributes nothing to the reported sum and the amount is partial. If the coverage would put the encoded report over USAGE_REPORT_BYTES, leave all of it out. Keep the same rows and cut flag. Empty coverage on a nonempty report means unknown, including older engines. Clients must check the keys and counts before relying on coverage. Never infer a price from tokens.
- **Daily coverage** (E4350). Only turn queries grouped by DAY alone can include `day_coverage`. Send one record per returned day in row order, including on a cut report. The `day` repeats the exact key. After filtering, `rows` counts model rows and `reported` counts those with a price. The `timed_turns` count includes each distinct chat and turn pair with any recorded duration once. A recorded zero counts for either measure. Omit the entire list if it would put the encoded report over USAGE_REPORT_BYTES. Preserve the rows, sums and cut flag. Empty coverage means unknown on a nonempty report. Clients verify matching days, at least as many model rows as turns, reported rows no greater than model rows, timed turns no greater than turns and zero sums for absent measurements. A partial amount cannot establish a daily comparison.
- **Models by workspace** (E4214). Only a turn query grouped by WORKSPACE alone can include `workspace_models`. Each entry names an exact `workspace_id`, a reported `model` and how many matching turns used that model, in byte order by workspace then model. A turn may use several models. Each counts once for that turn. For each workspace the sum of those counts equals `price_coverage.rows`. Never sum them as a count of distinct turns. Omit the entire list on cut, absent price coverage, more than USAGE_ROWS_MAX entries or an encoded report larger than USAGE_REPORT_BYTES. Preserve the workspace rows, prices and cut flag. Empty means unavailable. Clients verify the complete list against workspace and price rows. Only a unique leader among fully identified models may be named as most frequent. Do not infer the current model from past use.
- **Shared** (CONTRACTS-3.md decision 29): `shared_turns` counts the turns of the row that overlapped a turn of another chat on the same account (`[ts_ms - duration_ms, ts_ms]` intersect).
- As many rows as fit in `USAGE_REPORT_BYTES`, at most `USAGE_ROWS_MAX`, in the order of the keys; `cut` when more.

### 10.2 `limit_history { from_ms, to_ms, account, bucket_ms }`

Gives `limit_samples { samples, cut }`, oldest first. With `bucket_ms` above 0, only the newest sample of each window of each account in each bucket of that length. As many as fit in `LIMIT_REPORT_BYTES`, **never cut inside one `ts_ms`** (all samples of one moment, or none of them); `cut` when more: the client asks again with `from_ms` = the last `ts_ms` + 1. Each sample has its standard window (`standard_window`) by this table, tried in order, and keeps its native name:

| Native name | Standard |
|---|---|
| `five_hour`, `Current session` | `session` |
| `seven_day`, `Current week (all models)` | `weekly_all` |
| `seven_day_<x>`, `Current week (<X>)` | `weekly_<x>` (lower case) |
| any other | the native name |

The app: a sheet "Usage" from the menu and from the account chip, with the five views of ARCHITECTURE.md section 21 (Swift Charts, a system framework).

## 11. Ports and the forward (cards E48 lead, A33)

### 11.1 The ports of a workspace

Every `PORT_SCAN_INTERVAL` while a client watches the `host` stream, the engine lists the TCP sockets that listen and belong to a workspace: a process of a tree that the engine started for it (its terminals and its agent processes, with every descendant), **or** a port inside its port block (a dev server that left its tree, by `nohup` or a double fork, is still found by its port). macOS: `lsof -nP -iTCP -sTCP:LISTEN +c 0 -FpRcPn` (`R` the parent pid, for the trees; an exit status 1 with no output means nothing listens, not a failure); Linux: `/proc/net/tcp` and `tcp6` with `/proc/<pid>/fd` and `/proc/<pid>/stat`. At most `PORTS_MAX` ports for a workspace, the lowest first. The `host` stream gets `workspace_ports { workspace_id, ports }` (and `HostSnapshot.ports`): each `port`, `address`, `pid`, `command` (at most 80 characters). Sent only on a change.

### 11.2 The forward

The app does it (decision 11): it holds the host records and the device tokens.

1. The app listens on `127.0.0.1:<port>` of the client (the same number, or the next free one above it; the link then shows the real one, with the note that a dev server that names its own port can need the same number).
2. For each TCP connection that it accepts, it opens one WebSocket to the host engine at `/v1/fwd/<workspace_id>/<port>`, with the device ID and its token in the header `Authorization: Bearer <device_id>:<token>` (never in the URL; `DeviceStore::check` needs both), and the same checks as the main socket (CONTRACTS.md 11.1: the Tailscale identity, the token compared in constant time, a revoked device and the device `cli` refused, no `Origin`, the `Host` check). Check 1b of CONTRACTS.md 11.1 changes: it answers 404 for every path but `/v1/socket` and `/v1/fwd/<uuid>/<1-65535>`.
   Before the upgrade the host answers in plain HTTP: 403 for a bad device or token, 404 for a path or a workspace that is not known or not `READY`. 
3. The host engine scans the ports of that workspace again (11.1) and connects to the port only when it is listed now: to `127.0.0.1:<port>`, else `[::1]:<port>` (a socket listening on `0.0.0.0` or `::` is reached on loopback too). Else it answers 404 before the upgrade, and writes a line in its log.
4. Bytes go both ways as binary WebSocket messages of at most `FORWARD_CHUNK_BYTES`, one at a time: a side reads the next chunk only after the one before was written to the other side (no queue of a whole download). When one side ends, every byte that was read from it is delivered first, then both are closed (no half-close). Each side sends WebSocket ping frames every `PING_INTERVAL` and closes after `PING_TIMEOUT` with no pong (the numbers of CONTRACTS.md section 5); the bytes of the TCP stream are never framed as messages of the protocol.
5. Limits: `FORWARDS_MAX` listening ports for an app, `FORWARD_CONNECTIONS_MAX` connections for one forward (one more is closed at once). A forward ends when the app quits, when the owner closes it, and when the connection to the host is lost for good.

The app shows a link for each port in the workspace header ("localhost:3000"); a click opens the forward and then the browser. Test 19: a dev server that listens only on `127.0.0.1` of the host opens at `localhost` on the client, with hot reload over a WebSocket.

## 12. Screen Sharing (card A34)

A menu item of the host chip: "Screen Sharing". It opens `vnc://<the Tailscale address of the host>` with `NSWorkspace`. Screen Sharing on the host is the owner's setting (by-hand list).

## 13. The move off Conductor (card E49 lead, with the owner)

The owner has about 52 open workspaces in Conductor on the 16 (`~/conductor/workspaces/<repo>/<city>`, each a git worktree). The move never pushes anything to origin and never changes the Conductor worktree (decision 12).

1. `bastion import conductor --list` (on the 16) prints for each worktree: repository, origin, branch, ahead and behind its origin branch, uncommitted files and bytes, untracked files above `CHECKPOINT_FILE_MAX_BYTES`, the size of `.context`, and whether it can move: it cannot with a detached `HEAD`, no origin, a git operation in progress, or a host workspace on that branch already. Nothing changes.
2. `bastion import conductor --move <folder> --to <ssh host>`:
   - On the 16: the worktree tree (section 1) made with a temporary index (the owner's index and branch do not change), a commit of it, and a temporary ref `refs/bastion/import/<id>` to that commit (a bundle takes only refs); `git bundle create <file> <branch> refs/bastion/import/<id> --not --remotes=origin`. When git answers that the bundle would be empty, or a fetch of it on the host lacks a prerequisite (a stale `origin/*` on the 16), the bundle is made again with no `--not`. The temporary ref is removed after.
   - The bundle, the files of the copy list, `.context/` and the big untracked files go to the host by `scp` into `state/import/<id>/`.
   - On the host: the project is opened, or cloned from origin with the login of its organization (the owner names the organization, `--org`). The bundle is fetched into the main clone. A workspace is made **on the branch itself** (`create_workspace` with the new start `existing_branch`: the step `NAME` picks only the name of the workspace, the step `WORKTREE` runs `git worktree add <folder> <branch>` with no `-b`; a branch that the main clone does not have: `NOT_FOUND`), then the tree of the import commit is restored as uncommitted work (the three commands of CONTRACTS-3.md 10.7), then the copy list files and `.context/` from the import folder (not from the master), then the setup.
   - It prints the new workspace. The Claude chats of Conductor stay in Conductor (decision 13).
3. **One pilot first**: the lead moves one workspace that the owner names, the owner checks it, then the rest in groups of ten.

## 14. Limits and lists

The Rust names go to `engine/core/src/limits.rs`, the ones the app needs to `Limits.swift`.

| Name | Value | What |
|---|---|---|
| `FILE_LIST_PAGE` | 5,000 | Entries of one `list_files` |
| `FILE_LIST_PAGE_BYTES` | 786,432 | Encoded entries of one `list_files` |
| `FILE_LIST_MAX` | 200,000 | Files of the roots, or of a project of kind `FOLDER` |
| `FILE_READ_MAX_BYTES` | 524,288 | One `read_file`; a bigger file has no revision and opens read-only |
| `FILE_WRITE_MAX_BYTES` | 524,288 | One `write_file` |
| `FILE_POLL_INTERVAL` | 3 seconds | The revision of the open file |
| `LIST_POLL_INTERVAL` | 10 seconds | The list and the diff, while shown |
| `DIFF_FILES_MAX` | 2,000 | Files of one `diff_workspace` |
| `DIFF_LIST_BYTES` | 786,432 | Encoded files of one `diff_workspace` |
| `DIFF_FILE_MAX_BYTES` | 524,288 | The text of one `diff_file` |
| `PUSH_TIMEOUT` | 300 seconds | A push, with its hooks |
| `PR_TITLE_MAX` | 256 characters | |
| `PR_BODY_MAX_BYTES` | 65,536 | |
| `PR_INTERVAL` | 30 seconds | Between two asks of the PRs of a project (60 until 25 Nov 2026, 5.6) |
| `PR_LIST_MAX` | 200 | PRs of one ask |
| `CHECKS_MAX` | 100 | Checks of one PR in the `git:` stream |
| `PR_COMMENTS_MAX` | 50 | Comments, and reviews, of one `read_pull_request`: the newest (5.7.2) |
| `PR_COMMENT_MAX_BYTES` | 4,096 | The body of one comment or review of `read_pull_request` |
| `LOST_LIST_MAX` | 1,000 | Entries of `lost` |
| `LOST_LIST_BYTES` | 393,216 | Encoded entries of `lost` (the choices of an archive repeat its paths: both fit in a frame) |
| `BINARY_SNIFF_BYTES` | 8,000 | A NUL in these first bytes makes a file binary (git's rule) |
| `WRITE_LEFTOVER_AGE` | 3,600 seconds | A `.bastion-write-*` file older than this is a leftover of a crash |
| `PORTS_MAX` | 64 | Ports listed for one workspace |
| `REBUILD_FOLDERS` | `node_modules`, `.venv`, `venv`, `target`, `.next`, `.turbo`, `DerivedData`, `__pycache__`, `.pytest_cache`, `.gradle`, `Pods` | ARCHITECTURE.md 22.6 |
| `NOTIFY_MIN_GAP` | 30 seconds | Between two notifications of one chat |
| `LIMIT_SAMPLE_FRESH` | 900 seconds | A sample newer than this counts in 9.2 |
| `USAGE_ROWS_MAX` | 5,000 | Rows of one `usage_query` |
| `USAGE_REPORT_BYTES` | 786,432 | Encoded rows of one `usage_query` |
| `LIMIT_REPORT_BYTES` | 786,432 | Encoded samples of one `limit_history` |
| `PORT_SCAN_INTERVAL` | 5 seconds | Between two looks at the ports |
| `FORWARD_CHUNK_BYTES` | 65,536 | One WebSocket message of a forward |
| `FORWARDS_MAX` | 20 | Forwards of one app |
| `FORWARD_CONNECTIONS_MAX` | 64 | Connections of one forward |
| Languages of the editor | Swift, Rust, TypeScript, JavaScript, Python, Go, JSON, YAML, TOML, Markdown, shell, SQL, HTML, CSS | 3.6 |

## 15. What changes in the older contracts and the architecture

| Where | Change |
|---|---|
| CONTRACTS.md 11.1, check 1b | Also `/v1/fwd/<uuid>/<port>` (11.2) |
| CONTRACTS-2.md 6.5, the exclude file | Also `.bastion-write-*` |
| CONTRACTS-2.md 6.6, at a start | Also the intents of archive, restore and delete (7.1), and the orphans of a delete (7.6) |
| CONTRACTS-2.md, `create_workspace` | A new start: `existing_branch` (13) |
| CONTRACTS-2.md section 9, `GitState` | `pull_request`, `pr_error`, `unpushed` (5.4) |
| CONTRACTS-3.md 7.4 | A fourth moment of start: after the change of account at a limit, and `retry_chat` of a chat in `LIMIT_WAIT` (9.2) |
| PLAN.md part 6 | The Claude chats of a moved workspace stay in Conductor (decision 13) |
| CONTRACTS-3.md 3.2 and 6.1 | The change of account is part 6, not part 4; `LIMIT_WAIT` is used (9.2) |
| CONTRACTS-3.md 5 | `DECODER_VERSION` 3; the notes `account` and `limit_wait`; `TurnCompleted.limit` |
| CONTRACTS-3.md 10.2 | The kind `BEFORE_ARCHIVE` |
| CONTRACTS-3.md 11.1 | `update_chat` gets `account` |
| ARCHITECTURE.md 21 | Limit samples choose the next account at a limit (9.2) |
| ARCHITECTURE.md 22.6 | `.context` of an archive is kept in `state/archive/<id>/context/` |
| ARCHITECTURE.md 22.8 | The app forwards, not the Local engine (11.2) |
| ARCHITECTURE.md 22.10 | The move off Conductor uses a bundle, as 22.10 says for a move between hosts |

## 16. What the lead decided

| # | Decision | Why |
|---|---|---|
| 1 | Files are read and written whole, with a SHA-256 revision. No stream of file events: the app looks again while it shows a file. A write that loses a race of a few milliseconds with an agent is accepted | A file watcher is a new dependency and a design of its own. SHA-256 is in the workspace already (`sha2`) |
| 2 | The diff is between the merge base and the worktree tree, made as a checkpoint makes it | One tree-to-tree diff handles untracked files, renames and deletions the same way, and reuses the tested checkpoint code |
| 3 | No tree-sitter in part 6: colors from a small rule set | A new dependency for each language. The owner asked for "read, small edits" first (B18) |
| 4 | A push only on the owner's click; force only with lease, only after a confirmation; hooks run | Owner question 2, answered by default |
| 5 | An archive interrupts a turn that runs, after the owner confirmed in the app | Waiting for a turn that waits for an approval could last for ever. The app names the running chats first |
| 6 | A restore refuses when the branch moved since the archive | Owner question 4, by default: a reset would hide the new commits |
| 7 | Restored work comes back unstaged, with the modes that git gives | The checkpoint keeps content, not the index or modes of untracked files |
| 8 | Ignored content gets one choice for each top folder that git reports, default `KEEP` in the app | Owner question 7, by default |
| 9 | The automatic change of account at a limit is on for each organization; samples choose; it wraps around once; after real work the agent gets "Continue." | ARCHITECTURE.md section 8 (sequential failover). Owner question 6, by default |
| 10 | The limit rule of the decoder is a first guess | No fixture holds a limit. The journal keeps the frames |
| 11 | The app forwards ports, not the Local engine | The app holds the host records and the tokens; a forward only matters while the app runs |
| 12 | The move off Conductor pushes nothing and keeps the branch | Owner question 1, by default: private work never goes to origin; open PRs keep their branch |
| 13 | The Claude chats of a moved workspace stay in Conductor | Owner question 3, by default: the paths differ on the host, and a resume would read the wrong folder |
| 14 | The Files drawer lists `.context/`, the shared folders and the files of the copy list, though git ignores them | Owner question 5, by default: the owner opens them most |
| 15 | A forward reaches the ports of the workspace's process trees and of its port block, scanned again at each connection | Owner question 8, by default. Never any other port of the host's loopback |
| 16 | Delete is only for an archived workspace, with its name typed | Nothing else in the product deletes work (ARCHITECTURE.md 22.6) |
| 17 | A force push that `--force-if-includes` stops (`remote ref updated since checkout`) answers like a moved origin: `FAILED_PRECONDITION` `origin has commits that this branch does not have` | Found by the skeleton (12 Nov); same meaning for the owner: fetch, look, then push again |
| 18 | 5.3 rule 1 counts the commits of the branch that `push_branch` sends: `git rev-list --count <base>..refs/heads/<branch>`, not `HEAD` | An agent can switch the branch of a worktree; the count must match what goes to origin |
| 19 | The `INVALID_ARGUMENT` errors of 5.3 say which field: `the title is empty`, `the title is too long`, `the body is too long`. A failure to read the PR back after it was made: `done` with no PR, and the next round of the `git:` stream shows it | The PR exists on GitHub; reporting a failure would make the owner create a second one |
| 20 | `diff_workspace` and the merge base with a `HEAD` that has no commit: the engine looks for a commit first and answers `FAILED_PRECONDITION` `the workspace has no commit yet` | `git merge-base` ends with 128 there, not 1 |
| 21 | 10.1 `shared_turns`: a turn counts with every row it has in the group (its span is from its first to its last row, its account the account of its rows). `cost_reported_usd` is the sum of the costs that rows reported (no field counts them in this version) | One rule for the builder of E47 |
| 22 | 3.2 `cut` is true when a file was left out, also at exactly `FILE_LIST_MAX` files with one more waiting | One meaning for the app: "there is more" |
| 23 | 3.1 opens of a client path go through `open_checked` and `create_exclusive` only. Known gap: a parent folder swapped for a link between the check and the temporary file of a write is not caught; an `openat` on a folder descriptor closes it, and is the fix if a test shows it | The window is small and needs an agent racing the app inside its own workspace |
| 24 | `fetch_error` of the `git:` stream sends one of three fixed texts (`origin could not be reached`, `origin refused the login`, `git could not fetch`), never a line of git's output | The error-text rule of section 2; the last line of stderr can hold a URL with a token. Fixed by the lead in the wiring card A35 |
| 25 | 9.2, which account qualifies at a limit: a known percent of 100 or more, or a status `rejected` or `limited`, disqualifies; an unknown percent does not. An account other than `a` with no config folder never qualifies, and `update_chat` to it answers `FAILED_PRECONDITION` `account <x> is not logged in on this host`: the engine never creates an account's config folder | Card E46 and its checker: the agent's events often carry a status with no percent; a chat must never move to an account with no login |
| 26 | `LIMIT_WAIT` stays over the end of the agent process until the next turn starts, and a waiting turn is always written in the journal (the note `limit_wait`), never kept in memory only | Card E46 and its checker: a restart during the automatic change lost the turn |
| 27 | The automatic change starts the turn again with the same blocks, or with `Continue.` when the agent already gave an item in it; this is a new prompt of the engine, delivered ahead of the queue | Card E46 |
| 28 | When the first turn after a change made by a limit ends in an error with no item, the chat goes back to the account it came from, waits in `LIMIT_WAIT`, and the notice says that account did not answer | Card E46 and its checker |
| 29 | A forward's target is a loopback address only when every listening socket of the scan that can accept on that address and port belongs to the workspace (a socket on `::` counts for `127.0.0.1` too); else that address is dropped, and a port with no target left is neither listed nor forwarded (404). Residual: sockets of other users of the host, which the scan does not see without root | Card E48 and its checker: a program outside on `127.0.0.1:<same port>` got the forward |
| 30 | `PORT_SCAN_TIMEOUT` 10 s (lsof, ps, the /proc read) and `FORWARD_DIAL_TIMEOUT` 5 s, in `limits.rs`; a failed scan is the answer for the waiters of its round. The silence clock of a forward stops while that side waits in its own TCP write | Card E48 and its checker |
| 31 | `port_block_start` in `state/settings.json` (default 41000) is where the engine starts its port blocks; a block shares no port with a taken one. The test engine of the 14 gets 45000, so its workspaces never get the stable engine's numbers. Workspaces made before keep their blocks | Card E48: the two engines on one host handed out the same blocks |
| 32 | 7.4 step 7: before the worktree is pruned, `<git dir>/worktrees/<id>/modules` (the git folders of submodules fetched in the workspace, with their unpushed commits) moves to `state/archive/<id>/modules`, and a restore moves it back | Card E45: `git worktree prune` deleted a submodule's unpushed commits at an archive |
| 33 | A resend after a failed step of `archive_workspace`, `restore_workspace` or `delete_workspace` uses a new `command_id` (a repeated ID gives back the stored error); the commands answer at their end and run as their own task, so a client that goes away does not stop one between steps | Card E45; card A30 sends a fresh ID for "Try again" |
| 34 | The app offers "Push with force" on the fixed text `origin has commits that this branch does not have`, not on `FAILED_PRECONDITION` alone (that code also answers "no GitHub origin", "no GitHub login" and a workspace that is not ready); a test ties the app's text to the engine's | Card A35 and its checker: 5.2 said "by the code alone" |
| 35 | Replaces the line of 7.4 step 3 "a resume of an archive never runs step 3 again once its number is stored": the owner's index is kept as a commit under `refs/bastion/cp/<workspace_id>/index-<n>` (only delete removes it), and **step 7 takes the checkpoint again**. Step 7 starts, on every run (first run, resend, engine start): `lost` is computed again and every entry with no `DELETE` choice is kept as in step 5; a checkpoint `BEFORE_ARCHIVE` is taken again and its number written to `archive_checkpoint` (a failure leaves `ARCHIVING` with an error and removes nothing); then the file `state/archive/<id>/removing` is written, after which no checkpoint is taken for this archive; `modules/`, `logs/` and `refs/` of `<git folder>/worktrees/<id>/` move to `state/archive/<id>/git/`; then `git worktree remove --force`; at the end `removing` is removed. For the checkpoint of an archive, the skip-worktree and assume-unchanged flags are cleared in the scratch index for flagged paths that exist on disk | Card E45 and its checker: work written while an archive waited was removed at step 7 (blocker), and edits of flagged files, the worktree's reflog and refs, and bytes only the index held were lost |
| 36 | 7.5 step 4 also: `state/archive/<id>/git/` moves back into the git folder of the new worktree; a kept file takes the place of a file of the checkpoint at the same path. A restore that cannot link a shared folder because a real folder sits at its name fails the step with a text that names the folder | Card E45 and its checker |
| 37 | 7.3: the rebuild-folder exception applies under `IGNORED` only; `NESTED_REPO` also covers a folder whose `.git` git cannot read; a file whose bytes a checkout would change (line ends, a clean filter that changes the size) is a lost entry of the new kind `LOST_WHY_CHANGED_BYTES` ("Git would change its bytes"). A file with a `filter`, `ident` or `working-tree-encoding` attribute is compared by its bytes, so a filter that keeps the size is seen too (review of 13 Nov, finding 3) | Card E45 and its checker |

## 17. The cards

| ID | Card | Writer | Needs |
|---|---|---|---|
| E42 | `list_files`, `read_file`, `write_file`, the path rule | Builder | the skeleton |
| E43 | `diff_workspace`, `diff_file` | Builder | `checkpoint::worktree_tree` (skeleton) |
| E44 | `push_branch`, `create_pull_request`, the PR state in the `git:` stream | Builder; the lead reviews every environment variable and every `gh` call | — |
| E45 | Archive, restore, delete, migration 0003, test 18 | Lead, then a checker | E42 |
| E46 | The account of a chat: by hand and at a limit; `DECODER_VERSION` 3 | Lead, then a checker | — |
| E47 | `usage_query`, `limit_history` | Builder | — |
| E48 | Ports, the `/v1/fwd` endpoint, test 19 | Lead, then a checker | — |
| E49 | `bastion import conductor` | Lead | E45 |
| A25 | The Files drawer and the peek | Builder | E42 |
| A26 | The editor | Builder | A25 |
| A27 | The Changes drawer, the diff view, `UnifiedDiff.parse`, the `+ -` of the header | Builder | E43 |
| A28 | The PR sheet, the PR chip, "Push", the Checks drawer | Builder | E44 |
| A29 | "Behind by n" and "Rebase" | Builder | — |
| A30 | The archive sheet with the lost entries, the archived list, restore, delete | Builder | E45 |
| A31 | Notifications and "next unread" | Builder | — |
| A32 | The usage sheet | Builder | E47 |
| A33 | The port links and the forward | Builder | E48 |
| A34 | Screen Sharing | Builder | — |
| A36 | The account of a chat: the picker, the confirmation with the costs, the `LIMIT_WAIT` choices, the organization setting | Builder | E46 |
| A35 | The wiring of part 6 in the window | Lead | A25 to A36 |
