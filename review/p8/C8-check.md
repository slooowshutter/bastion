# Check of CONTRACTS-8.md (card C8), branch card/C8 at f9590f1e

Checked against the code of this clone, CONTRACTS.md to CONTRACTS-7.md, and the drafts of commit f9590f1e. Commands run: `python3 scripts/proto-compat.py breaking` against v1 and v2 (both pass), `python3 scripts/migrations-check.py check --base 22e14143` (passes), the seven migrations applied in MIGRATIONS order to a temp SQLite file (pass), `cargo check -p bastion-protocol` (passes), `cargo check --workspace --all-targets` (fails, see 12), and one `git bundle create --stdin` in a temp folder.

Counts: 3 blocker, 19 major, 18 minor.

---

## Blockers

### 1. Blocker. 7.6, 7.7, 7.8, 10.2, 11: the target builds paths from names in the manifest that nothing checks
The target takes `MoveManifest` from the app, and the app copies it from the source. The source can be hostile (the threat this check covers). 7.7 checks only `version` and the encoded size. Then:
- `move_id` names `state/moves/<move_id>/` (7.7, 10.2);
- `files[].name` names the file that `move_write` appends to (7.6). The proto comment lists the five names, but no rule tells the target to refuse any other name;
- `workspace_id` names `<root>/w/<workspace_id>` and the refspecs of 7.8 step 4;
- `chat_ids` name `state/chats/<chat_id>/` (8.1);
- `project_name` names `<projects folder>/<project name>` (7.7 PROJECT, 7.8 step 3);
- `branch` and `base_branch` go into refspecs and `git init -b`.

So a move_id such as `../../../../Users/<u>/.ssh` with a file `authorized_keys` lets a hostile source write any bytes it wants on the owner's Mac. That is a path from a compromised host to the owner's Mac. The 11 row "A package" covers only the content of the packs.
**Fix:** add to 7.7 a rule that runs before any lack check and before anything is stored. Answer `INVALID_ARGUMENT` unless all of these hold:
- `move_id`, `workspace_id`, `source_host_id` and every `chat_ids` entry pass `is_valid_id` (UUID v4);
- each `files[].name` is one of the five names of 7.4, and appears at most once;
- each `sha256` is 64 lower-case hex characters;
- `branch` and `base_branch` pass `git check-ref-format --branch`;
- `project_name` passes the project-name rule of CONTRACTS-2.md 3.1;
- `origin_url` passes the origin rule;
- each `needs` entry passes the `agent_id` rule and the alias rule;
- `checkpoint_n` ≤ `checkpoint_max`.

`move_read` (source) answers `NOT_FOUND` for a `file` that is not in the stored manifest. Add tests `e808_bad_names_refused` and `e806_read_unknown_file`.

### 2. Blocker. 7.8, 7.9: a failure in steps 3 to 6 of `move_in_finish` has no way out
7.9 refuses `move_cancel` on the target once step 3 has begun. The way out that 7.9 gives instead is "remove the half-made workspace". But `delete_workspace` takes only "a workspace in `MOVING` with step `MOVE_IN` and `error` set", and that row exists only from step 7. Before step 7 the target has no row, or a `MOVED` row (D7). The last paragraph of 7.8 ("A step that fails leaves `MOVING` … `error` set") cannot be true for steps 3 to 6.

These steps can fail for good:
- Step 4 has two fixed texts that tell the owner to "cancel, then move again", which 7.9 then refuses.
- In step 3, `clone_project` answers `ALREADY_EXISTS` when `<projects folder>/<repo>` exists and is not the matched project (`engine/work/src/add_clone.rs:151-159`). The PROJECT lack checks that case only when there is no origin.
- `check_main_folder` refuses a projects folder that iCloud syncs.

Every resend fails the same way, and the move is stuck.
**Fix:**
- Allow `move_cancel` on the target until step 5 begins. Steps 3 and 4 only add a project, refs and `refs/bastion/move/<id>/head`; the cancel removes that last ref.
- Write the workspace row in `MOVING` (with `error` on a failure) at the start of step 5, before the old copy or the branch is touched, so that every later failure has a row to resume or delete.
- Add the "folder exists" case to the PROJECT lack for an origin too.

### 3. Blocker. 7.9, 9: "Cancel the move" after the target finished leaves two live copies, and "Go on" is stuck
Case: the target answered `READY`, and `move_out_finish` did not reach the source. That is the normal case for Take offline: the laptop goes offline right then, or the app restarts. The source stays `MOVING`. Section 9 then offers two buttons:
- **"Cancel the move"** sends `move_cancel` to both sides. The source goes back to `READY` (7.9). The target answers `done`, because "an unknown or ended `move_id`: `done`". Result: the same workspace, the same chat IDs and the same Claude sessions are `READY` on two hosts. Every later move between them gets the WORKSPACE lack.
- **"Go on"** runs `move_out_prepare` (the manifest again) and then `move_in_begin`. The target answers the WORKSPACE lack for its `READY` row, so the app never sends `move_out_finish`.

**Fix:**
- On the target, `move_cancel` of a finished move answers `FAILED_PRECONDITION` `the move finished on this host`, not `done`.
- The app cancels the target first, and cancels the source only after the target answered a real cancel. It never cancels the source alone while the target cannot be reached.
- `move_in_begin` of a known `move_id` first answers the state of that move (`open`, `finishing` with its step and error, `finished`), before any lack check. "Go on" then sends `move_out_finish` for a finished move, or `move_in_finish` for one that is finishing.
- Tests: `a803_cancelAfterTargetReadyFinishesSource`, `e808_cancel_finished_refused`.

---

## Majors

### 4. Major. 7.7, 10.1: an open move that was left on the target blocks every later move of that workspace to that host
Migration 0006: `CREATE UNIQUE INDEX move_open ON move (workspace_id, side) WHERE state = 'open'`. Take a move whose target was offline when the owner pressed Cancel (the app could cancel only the source). Its `in` row stays `open`, with its partial files. The next move of that workspace to that host has a new `move_id`, so its `move_in_begin` breaks the unique index. 7.7 defines only the case of the same `move_id`. The app cannot cancel the old move: it does not know the old `move_id`, because the target has no workspace row before step 7 and `MoveInStatus` has no field for it.
**Fix:** a `move_in_begin` with a new `move_id`, for a workspace that has an open `in` move that has not begun step 3 of finish, cancels that old move first (its files removed, its row `cancelled`). After step 3 it answers a lack that names the old `move_id`. Test `e808_new_move_replaces_stale_open`.

### 5. Major. 7.8 step 7, 8.1: `rows.json` is trusted and can take over a chat of another workspace
Step 7 writes "the `chat` rows of `rows.json` (replacing rows with the same ID)", and 8.1 puts their journals in `state/chats/<chat_id>/`. A `rows.json` that names the `chat_id` of a chat of another workspace on the target moves that chat into this workspace, and overwrites its journal. Every column is taken as it is: `agent`, `account`, `workspace_id`, `native_session_id`. The ACCOUNT and AGENT lacks check `manifest.needs`, which nothing compares with `rows.json`. So an alias that skipped every check can reach `CLAUDE_CONFIG_DIR=<home>/.claude-<x>` and the transcript path of 8.3.
**Fix:** before step 5 the target refuses (`the package is damaged`) unless all of these hold:
- every chat row of `rows.json` has `workspace_id` equal to the manifest's;
- the set of `chat_id` values equals `manifest.chat_ids`;
- every (agent, account) pair is in `needs`;
- `native_session_id` passes the rule of 8.3;
- no `chat_id` exists here in another workspace;
- every checkpoint row has the manifest's `workspace_id`.

Test `e809_foreign_chat_id_refused`.

### 6. Major. 7.5, 8.3, 8.4, 11: links in the packs reach the agent's files and the engine's writes
The reader "creates a link only as a link", so links do arrive:
- **`chats.pack`.** 8.3 rule 2 carries the side folder and `memory/` with whatever names and links they hold. Example: a link `memory/MEMORY.md → /Users/<u>/.ssh/id_ed25519`, written into the target's `<account>/projects/<encoded>/memory/`. Claude Code loads `MEMORY.md` into every session of that folder. The key then sits in the transcript, and "Send back" carries the transcript to the hostile host.
- **`worktree.pack`.** A link at `.context` sends the engine's own writes outside the workspace. `shared::make_context` runs `create_dir_all(worktree/.context)`, which follows the link (`engine/work/src/shared.rs:166`), and attachments are written under `.context/attachments/`.

The row of 11 ("names … rebuilt by the target … never taken from the pack") does not hold for the side folder, for `memory/`, or for the date folders of Codex.
**Fix:**
- Refuse every link entry in `chats.pack`.
- In `worktree.pack`, refuse a link whose target is absolute or, joined to its own folder, leaves the pack root. Always refuse a link at `.context` or at a path of the copy list.
- Codex parts `<yyyy>/<mm>/<dd>` must be 4, 2 and 2 digits.
- Tests: `e805_link_in_chats_refused`, `e805_escaping_link_refused`.

### 7. Major. 7.8 step 7, 7.11, D7: the `MOVED` row keeps its old port block, and step 7 breaks the unique index of ports
`move_out_finish` frees the block only through the index ("the unique index of ports leaves out `MOVED`"), so `port_base` keeps its value. On a send back, step 7 updates that row to `MOVING` (8). The index `workspace_port … state NOT IN (4, 6)` counts state 8. If another workspace took the block in the meantime, step 7 fails with a constraint error on every resend. The old worktree is already gone (step 5) and the row is still `MOVED`. The only command left is "Remove the old copy", and that also removes the checkpoint refs, which include the `BEFORE_MOVE_IN` checkpoint made to keep the old copy. Restore handles the same case: `engine/work/src/archive.rs:976-985` (`port_block_taken`, then `port_base = 0`).
**Fix:** step 7 sets `port_base` to 0 when `port_block_taken` is true, as restore step 2 does. Test `e809_send_back_port_taken`.

### 8. Major. 7.7, 8.2: the organization of the move and the organization of the matched project can differ
`Workspace` has no organization. A workspace takes the organization of its project (`Project.organization_id`, proto; `project.organization_id` in 0001). 7.7 takes, in this order: the project of the `MOVED` row, the project the owner chose, or the project whose origin matches. Any of these can belong to an organization other than the `organization_id` of `move_in_begin`. Yet 8.2 says the workspace's organization is that `organization_id`, and the GITHUB_LOGIN and ACCOUNT lacks check that organization. Result: the lacks check one organization, while the chats run with the accounts of another. Either the move fails later, or the owner's choice is silently ignored.
**Fix:** when an existing project matches, its organization is the organization of the move, and the lacks use it (`organization_id` is then ignored, or refused when it differs). `organization_id` counts only for a clone or a new project.

### 9. Major. 7.3 step 3, 7.11 step 1: `BEFORE_MOVE` and `BEFORE_MOVE_IN` lose the protections of decision 35
`engine/work/src/checkpoint.rs` turns on the archive's protections with `kind == pb::CheckpointKind::BeforeArchive` (lines 740 and 766). These are clearing skip-worktree and assume-unchanged in the scratch index, and the kept-index rule. A move checkpoint of another kind gets neither. So edits of flagged files are not in the checkpoint, not in `worktree.pack`, and not in `stays`. They are lost when the owner removes the old copy. 7.3 says only "with the owner's index kept". `checkpoint.rs` is in no card.
**Fix:** say that both move kinds are treated as `BEFORE_ARCHIVE` in `checkpoint.rs` (`matches!(kind, BeforeArchive | BeforeMove | BeforeMoveIn)`), and give that line to S8 or E806. Test `e806_flagged_file_travels`.

### 10. Major. 7.12, 9: "Remove the old copy" deletes work written after the checkpoint, with no check
The source worktree stays on disk from prepare step 3 until the owner removes it. While a transfer can take an hour, other writers can still change it: a process the engine did not stop, the owner's editor, or a shell over SSH. CONTRACTS-6 decision 35 made this a blocker for the archive and fixed it with a second checkpoint. Here, `delete_workspace` of a `MOVED` copy runs `git worktree remove --force` "first", with no look at whether the copy changed.
**Fix:** before anything is removed, the delete of a `MOVED` copy compares the worktree tree and the lost list with the `BEFORE_MOVE` checkpoint and the manifest. On any difference it answers `FAILED_PRECONDITION` `the old copy changed after the move: <n> files`. The app then shows the files, and needs a second typed confirmation. Test `e809_delete_old_copy_changed_refused`.

### 11. Major. 7.10: the engine start closes every move intent
`engine/work/src/engine.rs:406-416` sends only archive intents to `intent_at_start`. Every other intent is closed ("Every other intent is of a creation"). No card may change `engine.rs` (S8 lists the arms, `is_stored`, `beside`, the guard and `not_archived` only). So:
- `move_out` at steps 1 to 4 never goes back to `READY`: the workspace stays `MOVING`, read-only, with its intent closed;
- `move_in` never resumes after step 3.

**Fix:** S8 adds the dispatch for `move_out` and `move_in` (a skeleton `intent_at_start` and `go_on` in `move_out.rs` and `move_finish.rs`), in the same place in the start order as archive intents (before `load_chats`, with `go_on` after it).

### 12. Major. 15: the file lists of the cards cannot hold the work
- **The four new `workspace` columns.** `engine/store/src/workspaces.rs` (`WORKSPACE_COLUMNS`, `workspace_of`, `insert_workspace`, `update_workspace`) must read and write them. No card has that file, and both E806 and E809 need it. `cargo check --workspace --all-targets` on f9590f1e already fails: `error[E0063]: missing fields came_from_host_id, move_id, moved_ms and 1 other field in initializer of bastion_protocol::pb::Workspace` in `bastion-store`.
- **E806 needs private helpers of `archive.rs`.** `archivable` (the 7.2 refusals with their texts, l.237), `lost_of` (l.283), `worktree_folder` (l.227), `keep_index` (l.715) and `crash_point` (l.156) are private. Only E809 may change `archive.rs`, and only `delete_now`.
- **E809 needs `intent_at_start` in `archive.rs` too.** A `delete` intent of a `MOVED` or half-made workspace falls into the `(kind, state)` arm and is closed at the next start (l.1316-1326), against "a crash in the middle goes on".
- **E807 cannot add a chat to a running engine.** `load` of `chats/start.rs` is private (l.258), and `load_chats` runs only at start (l.568).
- **`checkpoint.rs`** (finding 9).
- **`BastionMacUI/Hosts/HostChipMenu.swift`**, where "Add a machine…" goes, is in no card.

**Fix:** S8 adds the four columns to `workspaces.rs`, makes those `archive.rs` helpers `pub(crate)`, adds a `pub(crate)` "load one chat" to `chats/start.rs`, and changes the two `checkpoint.rs` lines. Add `HostChipMenu.swift` to A802. Add the `intent_at_start` arm to E809's list.

### 13. Major. 7.11, 8.1: the chats in memory on the target have no rule
The chats of a `MOVED` copy are loaded and their journals are open (`session:` streams work in `MOVED`, 7.12). 7.11 step 2 moves those journals to `old-copy/` while the engine holds them. If the engine stops between 7.11 step 2 and step 7, the next start runs `load_chats` on rows whose journals are gone:
- `Journal::open` makes the folder again (`engine/agent/src/journal.rs:358`);
- the store is ahead of the journal, so the chat gets a cut: `cuts` + 1 and its turn rows removed;
- after that, step 11 writes the journals into those remade folders.

The new chats of a first move must also join the running engine, and the contract does not say how (see 12).
**Fix:**
- 7.11 step 2 calls `forget_chats_of` first.
- From 7.11 step 2 to step 11, `load_chats` skips the chats of a workspace that has an open `move_in` intent.
- Step 11 loads each chat with the new "load one chat" function and `add_chat`.
- Test `e809_crash_between_old_copy_and_rows`.

### 14. Major. 4.4, 7.7: the engine needs `gh`, but the probe says it is optional
`Tools::find` fails when `gh` is not on the PATH (`engine/work/src/tools.rs:24-35`). With no `Tools`, every git command of the engine fails (`Engine::tools`, `engine.rs:512`): projects, workspaces, checkpoints, moves. The 4.4 row "`gh` … Required: no" lets a fresh Mac or Ubuntu machine install green. Every move into it then fails at finish with "the program gh is not in the PATH of the engine". No lack checks for it. On Ubuntu, a `gh` installed with snap is in `/snap/bin`, which the unit's PATH (5.3) leaves out.
**Fix:** make `gh` required in 4.4, with the one command (Mac `brew install gh`, Ubuntu `sudo apt install gh`). Add a lack `TOOLS` in 7.7. Either add `/snap/bin` to the Linux PATH or say it is not supported.

### 15. Major. 7.4 `repo.bundle`: `--not` and `--remotes=origin` on standard input need git 2.42
Before git 2.42, `rev-list --stdin` (and so `git bundle create --stdin`) accepts only revisions and `--`. Every other line dies with "options not supported in --stdin mode"; the 2.42 release notes add `--not` and the pseudo-options on standard input. `GIT_MIN_VERSION` is 2.31. Ubuntu 22.04 has 2.34, Debian 12 has 2.39, and the Apple git of Xcode 16 has 2.39.5. So every move out of such a host fails at prepare step 4. (The form works with git 2.54, checked in a temp folder.)
**Fix:** keep only revisions on standard input. Either put `--not --remotes=origin` on the command line after `--stdin` (the form CONTRACTS-6.md 13 uses), or write `^<sha>` lines from `git for-each-ref --format=%(objectname) refs/remotes/origin/`.

### 16. Major. 5.1: the client cannot run `--build` of a Linux program
"A program that is missing, or whose `--build` is not the build of the tool, stops step 3 before any copy." The tool runs on the Mac. A static Linux ELF from `Contents/Resources/engines/linux-<arch>/` cannot run there. The test `e803_build_checked_before_copy` therefore asks for something that cannot be done.
**Fix:** E804 writes `engines/linux-<arch>/BUILD` beside the two programs, and the tool compares that file. The script keeps its own check on the machine (`fail build`).

### 17. Major. 15.2 E804: a builder cannot add the x86_64 target
`rust-toolchain.toml` lists only `aarch64-unknown-linux-musl`, and the installed toolchains hold only `aarch64-apple-darwin` and `aarch64-unknown-linux-musl` (`~/.rustup/toolchains/*/lib/rustlib`). Adding `x86_64-unknown-linux-musl` needs a download (the builder's sandbox has no network) and a change to `rust-toolchain.toml`, which is not in E804's list.
**Fix:** the lead installs the target and adds it to `rust-toolchain.toml` in S8, or E804 becomes a lead card with that file in its list.

### 18. Major. 15.2 A801: `MachineTool` in BastionKit breaks the iPhone build
BastionKit builds for `.iOS(.v17)` (`apple/BastionKit/Package.swift:9`), and the lead's full gate builds the iPhone app for the Simulator (`scripts/gate.sh`). `MachineTool` "runs the tool" as a child process, and `Foundation.Process` does not exist on iOS. The Mac app already runs its child processes in BastionMacUI (`Hosts/LocalEngine.swift`).
**Fix:** keep the line parser in `BastionKit/Hosts/MachineLines.swift`, and put the runner in `BastionMacUI/Hosts/MachineTool.swift`.

### 19. Major. 16.2, 4.4, D11: the drill cannot run as written, and it would write in the owner's projects folder
- **The probe stops the drill install.** The `root` check passes only for `mine`, or for `missing` with `sudo yes`. `/tmp/pw-p8` is missing on the 14, and the owner's `sudo` asks for a password there. So the required check fails, although `make_root` does a plain `mkdir -p` there.
- **The drill writes in the owner's projects folder.** The 16's throwaway Local engine makes the no-origin project with `git init` in `<projects folder>/<name>`. The projects folder is `~/Documents/Code` when that folder exists (`engine/work/src/engine.rs:563-577`), so the drill makes a project in the owner's real, iCloud-synced projects folder. D11 says "never the owner's projects".
- **Step 5 breaks 4.1 rule 7.** `bastion machine remove … --root /tmp/pw-p8 --label-suffix p8` has no `--port`, and rule 7 says the test options are given together or not at all.

**Fix:**
- The probe also prints `root missing writable` when the parent can be written, and the check passes on that.
- 16.2 writes `"projects_folder": "/tmp/pw-p8-projects"` into `state/settings.json` of both drill roots before step 1.
- Add `--port 48000` to step 5.

### 20. Major. 6.1, 7.10, 15.2 E810: `doctor` cannot know which jobs or units are its own
`bastiond` gets only `--role`, `--root` and `--port`, so `bastion doctor` does not know the label suffix. The `service` check then looks at the stable `com.marclamy.bastion.engine` and `bastion-engine.service`. That gives a wrong answer for every test install (the drill, I801 "doctor green", `--test`) and a failure for the Local engine of the app, which has no service. 7.10 and 7.11 also speak of a "warning" of `doctor`, and `doctor` prints only `ok` or `FAIL` (`engine/cli/src/bin/bastion.rs:471`). A `FAIL` for every `old-copy/` kept on purpose makes `doctor` red for good.
**Fix:**
- The install writes `state/service.json` (the two labels or unit names).
- The `service` check reads that file, and passes as "no service" when there is none.
- `moves` reports `old-copy/` folders as `ok` with a count, and only a folder with no move row as `FAIL`. Or add a `warn` level in the contract.

### 21. Major. 15.2: cards that are too big, and a wrong "needs"
- **Too big.** E806 has six commands and their store, the bundle, `rows.json`, three packs, the start rules and 14 tests. E809 has 13 steps, D7, the start rules, two delete cases and 12 tests. Each is several times the 400 lines of the rule. E801 (14 tests), E803 (install, remove, renderer, the units, and a rewrite of `deploy-host.sh`) and E808 (9 lacks, origin matching, write, cancel) are likely above it.
- **Wrong needs.** E806 makes `chats.pack`, which needs the code that collects the Claude and Codex files and checks the session ID. That code is E807's (8.3, 8.4). But E807 needs only E805 and comes after E806. So E806 must either copy those rules or call a `not_built` body.

**Fix:**
- Split E806 into prepare and package (incl. `move_pack` use), and read, finish, cancel and start rules.
- Split E809 into finish steps 1 to 10, then the chats and the end, D7 and delete.
- Move the source half of E807 (collect and check the files) before E806, or make E806 need E807.

### 22. Major. 8.2, 7.7, 7.9, 9 (A804, A805): the app has no control for three things the engine asks of the owner
- 8.2 says "else the owner picks" an organization. The PROJECT lack says "choose its project". A804 has no organization picker and no project picker, and no test for them.
- 7.9 tells the owner to "remove the half-made workspace". A805 has only "Remove the old copy…" for `MOVED`.

So those cases end in a state the app cannot leave.
**Fix:** add both pickers to A804 (with `a804_picksOrganization` and `a804_picksProject`). Add "Remove the half-made copy…" to A805 for a target `MOVING` with `error` (`a805_removeHalfMade`).

---

## Minors

### 23. Minor. 3.2, 11: the guard fails open, blocks the thread, and claims too much
- **Fails open.** `DeviceStore::is_keyed` answers `false` when `devices.json` cannot be read (`engine/net/src/devices.rs:215-221`). So the guard lets a phone through exactly when the file read fails.
- **Blocks.** `Engine::guard` is a sync function on the async path (`engine.rs:820`), and the engine holds no `DeviceStore`. Opening and reading the file there is a blocking call in an async function (AGENTS rule 9).
- **Claims too much.** 11 says part 8 "closes the one-command path". But an agent can run `bastion token new x`, which works with no engine (CONTRACTS.md 9.3, l.474), and then speak as a non-`cli` token device.

**Fix:** allow the move commands only when `caller.device_id != cli` and `DeviceStore::is_approver(device_id)` is true. `is_approver` fails closed and means exactly "a token device that is not revoked". Read it with `spawn_blocking` before `guard`. Reword the row of 11.

### 24. Minor. 3.3, 15.1 S8: S8 is bigger than it says
- **No rewrite hook.** `version.rs` today only drops events and `pair_offer` (`HostNumbers`). Nothing rewrites enum values inside `Workspace` or `Checkpoint` in snapshots, `host` events, command results (`list_checkpoints`) or `session:` events (`CheckpointEvent`). Sending `MOVING` as `ARCHIVING` needs a new pass in `conn.rs` and in the session path.
- **Exhaustive matches that break.** `engine/agent/src/notes.rs:209-217` (`kind_name`) does not compile with two new `CheckpointKind` values. `BastionKit/Tests/BastionKitTests/A712CompatTests.swift:315-326`, an existing test, does not compile with `.moving`.
- **Notes.** It is not said whether a move checkpoint writes a `checkpoint` note into a chat. An archive writes none.

**Fix:** list these three files in S8, and say "no note in any chat" as for the archive.

### 25. Minor. 5.4: `deploy-host.sh` takes on the probe's required checks, and its dry run stops matching the real run
Through `bastion machine install`, a deploy to an existing host now needs every required probe check to pass: iCloud off, a desktop session, 10 GB free, the tailnet rule run from the developer's Mac. Any of these can refuse the 14 where today's script works. `--dry-run <host>` keeps today's code, so it prints steps that the real run no longer takes. That breaks the script's own rule: "the dry run and the real run cannot differ".
**Fix:** say which checks `deploy-host.sh` may skip (for example a `--deploy` mode that keeps only `ssh`, `system` and `root`), and make `--dry-run <host>` print the tool's command line.

### 26. Minor. 6.1: the Linux table misses one piece and misstates two
- **Missing.** Push sends to Apple with `/usr/bin/curl` and HTTP/2 (`engine/work/src/push.rs:886`, `apns.rs`). A Linux host with a paired phone needs `curl` there.
- **Projects folder.** The row says Linux uses `~/Code`, but the code is the same on both systems: `~/Documents/Code` when it exists (`engine.rs:572`).
- **Tailscale operator.** "The user must be its operator" is stronger than the engine needs: `status` and `whois` only read.

**Fix:** add the `curl` row and a probe line for it, and correct the two rows.

### 27. Minor. 4.1 rule 7, 5.3: `--root` has no character rule
`@ROOT@` goes into `ExecStart=`, `StandardOutput=append:` and the plist. In a unit file, a space splits `ExecStart` and `%` is a systemd specifier. In the `sed` of `deploy-host.sh`, `&` and `|` break the replacement. Only the home folder has a rule.
**Fix:** `--root` must match the home rule `^/[A-Za-z0-9._/-]+$`.

### 28. Minor. 7.5: gaps in the pack reader's refusals
- The refusal list has no entry count (`MOVE_PACK_ENTRIES_MAX`) and no size cap for a link's data. The writer is limited, the reader is not.
- On APFS, two entries that differ only in case or Unicode normalization collide (`EEXIST`) and are reported as "the package is damaged". A Linux source with `README` and `readme` hits this.
- At a resume (7.10, steps 1 and 2), `unpacked/<pack>/` must be removed first, because the reader wants a new empty folder.

**Fix:** add the two limits to the reader, a fixed text for a name collision, and "removed and made again" to 7.10.

### 29. Minor. 7.4 `worktree.pack`: the package must use the whole lost list
The preview list stops at `LOST_LIST_MAX` and adds a `…` entry (`lost::shown` and `page`). If the package is built from that page, `TOO_LARGE` files past entry 1,000 neither travel nor show in `stays`.
**Fix:** say that the package uses `lost::entries` in full.

### 30. Minor. 7.8 step 3: `git init -b <base>` and then a fetch into that branch is refused
A fetch into the checked-out branch of a non-bare repository is refused ("refusing to fetch into branch … checked out"). The unborn branch of `git init` counts as checked out. Even past that, the main folder's files would not match `HEAD`.
**Fix:** `git clone --branch <base> <bundle> <folder>`, then `git remote remove origin`.

### 31. Minor. 7.8 step 10: `shared.pack` with `Conflict::Beside` writes into a shared folder that other workspaces use
When `<main>/<entry>` exists and is not empty, the moved files are merged into a folder that other workspaces of the target use. A file with the same name gets a `.bastion-kept-n` name.
**Fix:** in that case put the folder in `state/moves/<id>/old-copy/shared/<entry>`, and say so in the sheet.

### 32. Minor. 7.3, 7.7, 7.8: the disk checks are too narrow
- The DISK lack counts twice the package. It leaves out the checkout of the worktree and, with `will_clone`, the whole clone.
- The source has no free-disk check before it builds the package.
- `move_in_finish` does not run the lacks again, and the organization, accounts or disk may have changed since `move_in_begin`.

**Fix:** count the bundle's `--disk-usage` and the clone, check the source volume at prepare, and run the lacks at finish step 1.

### 33. Minor. 7.8 steps 4 and 6: a move can fast-forward a branch that is not the workspace's
Step 6 moves any branch named `branch` that is an ancestor of the moved head, with `update-ref`. A wrong or hostile manifest can fast-forward a branch of the owner's main clone that is not checked out, for example `release`.
**Fix:** allow the update only when the branch is missing here or is the branch of this workspace's `MOVED` row. Otherwise add a lack `BRANCH`.

### 34. Minor. 4.5, 4.4: text from the machine goes into what the app shows
`value` has only its control characters removed, so bidi overrides (Cf) pass. `text` holds `<user>`, `<os>` and `<arch>` from the machine.
**Fix:** remove the forbidden scalars of the name rule (CONTRACTS-7.md section 1) from every value of the machine before it goes into `value` or `text`.

### 35. Minor. 4.3 probe, D3: on a Mac without the developer tools, the probe opens a dialog
`/usr/bin/git --version` on such a Mac is the shim of `xcode-select`, and it shows the "Install Command Line Developer Tools" dialog on that Mac's screen. So the probe changes something there.
**Fix:** on macOS, run `xcode-select -p` first, and print `tool git -` when it fails.

### 36. Minor. 7.2: `--disk-usage` needs git 2.31, not 2.38
`git rev-list --disk-usage` exists since git 2.31, which is `GIT_MIN_VERSION`. Only the `=human` form came with 2.38. So the "at least" branch can never run.
**Fix:** drop it.

### 37. Minor. Text: five small mismatches
- The proto comment on `MoveInBegin.project_id` says "for a project with no origin". 7.7 says "a project here of kind `GIT`", and takes it second in its order.
- Section 2 says "An SSH carrier: never". The lead's list says "not built in part 8".
- `engine/cli/tests/e802_machine_script.rs` is both an S8 acceptance test and in E802's "may change" (AGENTS rule 3).
- `PW_IN_ROOT` speaks of "the real path" on the machine, which the tool cannot know; it can only go by the text of `--root`.
- D6 says "stop the agents at a turn boundary". 7.3 step 1 interrupts a running turn. Say which, in 14.1.

### 38. Minor. 8.3, 16.4: the second run of E800 proved another path on the same Mac, not on another host
`logs/e800b-1.json` and `e800b-2.json` have the same `credential_expires_at` (2026-12-15) as `e800-turn1.json`, which was the 16. `e800-turn2.json`, the run on the 14, has 2026-12-11. So the run with "another path" ran on one Mac, and no run tried another host and another path together. That combination is exactly Take offline. The record `tasks/E800.md` is not in this clone.
**Fix:** add "another host and another path together" to 16.4, and cover it in the drill (16.2 step 3).

### 39. Minor. 3.1: `move_read` and `move_write` hold the commands queued behind them on the connection
Not "beside": each 512 KiB disk read or write, and the `fsync` at a file's end, holds every later command of that connection, such as resizes and terminal opens on the same host.
**Fix:** run both beside. They keep their order anyway, because the app sends the next chunk only after the answer.

### 40. Minor. 4.4: `tailscale` on the client is looked up by the list of `ws.rs`
That list has no `/opt/homebrew/bin/tailscale`. The app's PATH has no Homebrew folder, so a client with the Homebrew `tailscale` and no Tailscale.app fails every tailnet check.
**Fix:** add `/opt/homebrew/bin/tailscale` to the tool's list, or say that only Tailscale.app is supported on the client.

---

## Round 2

The third version was checked: commits 72ab59f3 (contract) and d454441f (drafts and four stubs).

Commands run:
- `proto-compat.py breaking` against v1 and v2: status 0.
- `migrations-check.py check --base 22e14143`: status 0.
- `cargo check --workspace --all-targets --offline`: fails (new finding 44).

### The blockers and majors of round 1

| # | Status | What decided it |
|---|---|---|
| 1 Manifest names | Fixed | 7.7 step 2, and the `file` checks of 7.6. Its rules break the check-only call of 7.1: new finding 41 |
| 2 No way out of finish steps 3 to 6 | Fixed | Cancel is allowed until step 5 (7.9), and the row is written at step 5 (7.8) |
| 3 Two live copies, "Go on" stuck | Fixed | `MoveState` (7.7 step 1), finished moves refuse cancel, the target is cancelled first, and the source is cancelled alone only for a move the target never opened |
| 4 Stale open move | Fixed | 7.7 step 4 |
| 5 `rows.json` trusted | Fixed | 7.8 step 2 |
| 6 Links in packs | Fixed | 7.5 reader, 8.4 |
| 7 Port block on send back | Fixed | 7.8 step 5 |
| 8 Two organizations | Fixed | 7.7 "The project and its organization", 8.2 |
| 9 Move checkpoints and decision 35 | Fixed | 7.3 step 3, S8, `s8_move_kinds_keep_flags` |
| 10 Changed old copy removed | Fixed | 7.12, `lost.json`, `even_if_changed`. One detail is wrong: minor 46 |
| 11 Start closes move intents | Fixed | 7.10, S8 |
| 12 Files no card owns | **Still open in part** | Finding 12b |
| 13 Chats in memory during D7 | Fixed in the contract | 7.11 step 1, 7.8 step 12. It needs 12b to be buildable |
| 14 `gh` optional | Fixed | 4.4, `--update`, the lack `TOOLS` |
| 15 Bundle stdin needs git 2.42 | Fixed | 7.4: revisions and `^<object>` lines only |
| 16 Linux `--build` on the Mac | Fixed | `BUILD` file (5.1, E804, `e803a_linux_build_file_checked`) |
| 17 x86_64 target | Fixed | E804 is a lead card, with `rust-toolchain.toml` |
| 18 `Process` in BastionKit | Fixed | A801 parser in Kit, A808 runner in BastionMacUI |
| 19 Drill | Fixed | `missing writable`, `projects_folder` under each drill root, `--port` in remove. The app's `--root` puts the Local root exactly at that folder (`main.swift:218-221`) |
| 20 `doctor` services | Fixed | `state/service.json`; `moves` counts the kept folders |
| 21 Card sizes and needs | **Still open in part** | Finding 21b. E806a now needs E807a, which is right |
| 22 Pickers, half-made removal | Fixed | 9, A804, A805 |

### 12b. Major, still open. 15.1: S8 still leaves out helpers the target cards need
These are private and in no card's list:
- **In `engine.rs`:** `add_context` (l.551), `projects_folder` (l.564), `checked_projects_folder` (l.582), `organization_or_first` (l.1061) and `logged_in_env` (l.1071). They are methods of `impl Engine` in module `engine`, so sibling modules such as `move_in.rs` and `move_finish.rs` cannot call them. E808a needs them for the PROJECT and GITHUB_LOGIN lacks. E809a needs them for `clone_project` and `open_project` at step 3.
- **In `chats.rs`:** `add_chat` (l.1148) is private, and so is the type `State` that the private `load` returns. 7.8 step 12 and 8.1 tell E807b to call "load one chat" and then `add_chat`, but `move_chats_in.rs` can reach neither. The one-chat load must also set `parent_chat_id`, as `load_chats` does.

**Fix:** S8 makes those five `engine.rs` methods `pub(crate)`. Its "load one chat" becomes `pub(crate) async fn load_one_chat(&self, row: ChatRow) -> Result<(), EngineError>`, doing `load`, then `parent_chat_id`, then `add_chat`.

### 21b. Major, still open. 15.2: E806a and E809a are still about twice the 400 lines of the rule
- **E806a** holds `preview_move` (sizes, the walk of the shared folders, `stays`, the head), prepare steps 1 to 5 with the intent and back to `READY`, the source disk check, the bundle, three packs, `rows.json`, `lost.json`, the hashes, and the whole store of `move` for both sides. It has 13 tests.
- **E809a** holds finish steps 1 to 5 and 7 to 14 (the clone or the clone of the bundle, the refs, the row and port, update-ref, the transaction of rows, worktree add, checkout, packs into place with `kept-shared`, the steps of 6.1 from COPY, setup, the end) and the start rules. It has 14 tests, among them the full move with two engines.

**Fix:**
- Split E806a into a part with preview, prepare steps 1 to 3, the store of `move` and back to `READY`, and a part with the package (step 4: bundle, packs, `rows.json`, `lost.json`, hashes; step 5).
- Split E809a into steps 1 to 5 with the start rules, and steps 7 to 14 with `e809a_full_two_engine_move`.

### New, brought by the fixes

### 41. Major (new). 7.1, 7.7 step 2: the check-only `move_in_begin` with the head is always refused
7.1 sends first `move_in_begin { manifest head, …, check_only true }`. The head has "every field but `move_id`, the checkpoint fields and `files`" (7.1), and 7.7 says that with `check_only`, steps 2 and 3 run. Step 2 then refuses with `INVALID_ARGUMENT`, because it requires all of these:
- `move_id` passes `is_valid_id` (it is empty in a head);
- `checkpoint_n` is 1 or more (it is 0);
- `checkpoint_commit` and `head_commit` are 40 or 64 hex characters (they are empty).

So the sheet can never show its lacks, and every move stops at its first call. `e808a_check_only_stores_nothing` and `e808a_bad_names_refused` cannot both follow the text.
**Fix:** in 7.7 step 2, with `check_only`, the fields that a head lacks (`move_id`, `checkpoint_n`, `checkpoint_commit`, `head_commit`, `checkpoint_max`, `files`) must be empty or 0, and are not checked. The full manifest of the second call is checked whole.

### 42. Major (new). 7.7 BRANCH, 7.8 step 4: Send back is refused after "Remove the old copy"
The fix of finding 33 refuses any branch of that name that is not the branch of this workspace's `MOVED` row. "Remove the old copy" (7.12) follows CONTRACTS-6.md 7.6, which ends with "The branch stays".

So a common flow is refused: Take offline A→B, "Remove the old copy" on A, then "Send back" B→A. A has no `MOVED` row any more, but its main clone still has the local branch, so the lack is BRANCH: "A branch <branch> is on <host> already, and it is not this workspace's". The same happens after "Remove the half-made copy" on a target, which keeps the branch too (7.9). The owner can only get out with `git branch -D` in a terminal of that host.
**Fix:** a branch of that name also passes when its tip is an ancestor of `manifest.head_commit`; then nothing is lost by moving it (the rule of the second version). Keep the refusal for a branch with commits the package lacks, for the project's base branch, and for a branch that is checked out anywhere. The hostile fast-forward of finding 33 is then limited to a branch that is not checked out and is not the base. Or: "Remove the old copy" and "Remove the half-made copy" also delete the branch, whose commits stay reachable from the checkpoint refs.

### 43. Major (new). 15.2 E809a: one acceptance test reaches E809b's `not_built`
`e809a_send_back_port_taken` is a send back, so `move_in_finish` runs step 6, the old copy. That is E809b's `move_old_copy.rs`, which E809a calls while it is still `not_built`, and `not_built` panics (`engine/protocol/src/lib.rs:47`: `pub fn not_built(card: &str) -> !`). 15.2 says a call into a later card "meets its `not_built` body only in a path its own tests do not take". This test takes that path, so E809a cannot pass its own gate.
**Fix:** move `e809a_send_back_port_taken` to E809b, or write it to stop at step 5 and check `port_base` there.

### 44. Major (new). The drafts: `cargo check --workspace --all-targets` fails on the new field `DeleteWorkspace.even_if_changed`
Section 18 says "`cargo check --workspace` passes". That holds without `--all-targets`. With it, 13 test targets of `bastion-work` fail (the lib test, `e56_cli_guard`, `e21_shared`, `e419_wiring` and others) with `error[E0063]: missing field even_if_changed in initializer of bastion_protocol::pb::DeleteWorkspace` at `engine/work/tests/common/archive_world.rs:255`. The gate runs `cargo clippy --workspace --all-targets`, so S8 fails its gate as listed. `archive_world.rs` is an existing test helper, so it must be named, as `A712CompatTests.swift` is.
**Fix:** add `even_if_changed: false` (or `..Default::default()`) at `archive_world.rs:255` in the drafts, and list that file in 15.1 as a change of an existing test.

### Minors where a fix is wrong

**45.** 7.8 step 1 ("the lacks again") has two problems.
- **DISK** asks again for 3 × `manifest.bytes` + spare free, while the package (1×) already sits on that disk. A target that had between 3× and 4× free at begin fails at finish, after the whole transfer.
- **WORKSPACE and BRANCH** would fire on this move's own `MOVING` row and own branch if step 1 ran again on a resend after step 5.

**Fix:** DISK counts what is still needed (2 × bytes + spare). Say that step 1 runs only while the move has not reached step 5, and that WORKSPACE and BRANCH leave out this move's own row and branch.

**46.** 7.12 compares the old copy with `checkpoint::worktree_tree`, which is `tree_now(…, false)` (`checkpoint.rs:356-361`), against a `BEFORE_MOVE` tree made in archive mode, with the flags cleared. For a workspace with a skip-worktree or assume-unchanged file whose disk bytes differ from the index, the two trees always differ. Every "Remove the old copy" then asks for the second confirmation, which teaches the owner to confirm.
**Fix:** compare with `worktree_tree_all` (archive mode, l.370).

**47.** 7.7 step 2 checks `needs[].account` by "1 to `AGENT_ID_MAX` characters of `a`–`z`, `0`–`9` and `-`". The engine accepts any account name of 1 to 64 characters with no `/` and no control character (`check_name`, `engine.rs:219-227`, used in `update_organization`), so an account such as `B` or `work.b` makes every move refuse.
**Fix:** use that rule, plus "not `.` or `..`".

**Counts in round 2:**
- From round 1, still open: 2 majors (12b, 21b).
- New: 4 majors (41 to 44), no blocker.
- Minors with a wrong fix: 3 (45 to 47).
