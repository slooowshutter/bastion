# Check of card E809a (move_in_finish steps 1 to 5, the start rules of move_in)

Checked: commit 4b226828 (the builder), against `tasks/E809a.md`, `CONTRACTS-8.md` 7.7 to 7.11, 8.5 and 11 of the folder, and `AGENTS.md`. The later commits (2f1a4b7f, d2e0cd63) are the lead's.

Commands, in `/Users/marclamy/bastion-build/p8/E809a/engine`:

- `cargo test -p bastion-work --test e809a_move_finish`: `test result: ok. 13 passed; 0 failed` (the 12 of the card and `e809a_opencode_session_id_cleared`).
- `cargo test -p bastion-work e809a_`: the 15 unit tests of `move_finish::tests` pass (`ok. 15 passed`), and the 13 above. I ran this one twice by mistake: the second run was only to count the results, with the same build.
- One git experiment, in a folder under `/tmp` that my command made and then removed (finding 3).

Counts: 0 blockers, 2 majors, 6 minors.

## Findings

### 1. major: a `move_in` intent from step 5 on with no open move stays open for ever

`engine/work/src/move_finish.rs:983-986` (`intent_at_start`, the branch `Ok(None) if intent.step >= ROW_STEP`).

Evidence: 7.8 step 14 ends in this order: "the `move` row `finished`; `state/moves/<move_id>/` removed except …; the intent closed". The removal of a package folder (up to gigabytes) comes between the finished row and the closed intent. If the engine stops there, the row is `READY`, the move is finished, and the intent is open at step 14. At every later start this branch only logs "it stays open". After that:
- `load_chats` skips every chat of that `READY` workspace at every start (`chats/start.rs:579`, an open `move_in` intent at step 6 or later), and nothing ever closes the intent;
- `move_write` refuses each later move of that workspace into this host while the intent is open (`move_in_write.rs:198`), and `move_cancel_in` refuses it as `PAST_CANCEL` (`move_in_write.rs:258-260`).

The same happens if "Remove the half-made copy" (E809d) cancels the move row without closing this intent. The archive rules handle the twin case: `archive.rs:1311-1317` closes the intent of a restore whose workspace is already `READY`.

Smallest fix: in that branch, close the intent with a log line. With no open move nothing can go on, and closing an intent removes nothing (7.10). Add a case to `e809a_start_at_step_5`: move row finished, intent at step 14, expect the intent closed.

### 2. major: `rows.json` `workspace` is not compared with the manifest (builder note 4)

`engine/work/src/move_finish.rs:233-290` (`checked_rows`). See also the doc of `Finishing.rows` at line 100, "checked at step 2", and `move_build.rs:20-23`.

Evidence: only the manifest's `name`, `branch` and `start_ref` passed `check_manifest`, `git check-ref-format`, the lack `BRANCH` and the ancestor check of step 4. `rows.workspace.name`, `.branch` and `.start_ref` are not checked at all, and `Finishing.rows` hands them to E809b as checked. Step 8 says "the workspace row gets its name …, branch, `start_ref`". If E809b takes them from `finishing.rows.workspace`, a package can:
- name a branch other than the one step 4 checked: the base branch, the branch of another workspace, or a value starting with `-` for the `git worktree add` of step 9;
- name a workspace that breaks the name rule.

The step-2 list of the contract does not name this check, so the builder did not deviate: this is a gap in the contract. But section 11 puts the boundary of `rows.json` at this step, and the card's trap says "every name in it". `parent_chat_id` of a chat row is unchecked too (8.1 sets it as `load_chats` does).

Smallest fix, here (about 3 lines plus one unit test): refuse as `DAMAGED` unless `rows.workspace.name == manifest.name`, `rows.workspace.branch == manifest.branch` and `rows.workspace.start_ref == manifest.start_ref`. Also refuse a `parent_chat_id` that is neither empty nor one of `chat_ids`. The other fix is for the lead to pin E809b to the manifest's values. Either way, write the decision down for E809b.

### 3. minor: the bundle fetch of step 4 takes `fetch.prune` from the owner's config

`engine/work/src/move_finish.rs:790`.

Evidence: the organization's gitconfig includes `~/.config/git/config` and `~/.gitconfig` (`logins.rs:31-35`), and the repository's own `.git/config` applies as well. I tested this in a temp repo. `git -c fetch.prune=true fetch --no-tags <bundle> '+refs/bastion/cp/X/*:refs/bastion/cp/X/*'` printed `- [deleted] (none) -> refs/bastion/cp/X/old` and `-> refs/bastion/cp/X/1-index`: every ref of the workspace's checkpoint namespace that the package lacks is deleted. On a move back to a host that holds the workspace as `MOVED` (D7), those are the old copy's refs, and they go before step 6 takes its checkpoint. With `--no-prune` the refs stayed (tested). `fetch.pruneTags` did not reach tags for a bundle path (tested).

Smallest fix: add `--no-prune` to the `fetch` vector.

### 4. minor: no branch rule for a project that step 3 makes

`engine/work/src/move_finish.rs:818` (only the ancestor check), with `move_in.rs:572`.

Evidence: the lack `BRANCH` runs only for an existing project (`move_in.rs:572`), and step 1 runs before step 3. `check_manifest` does not refuse `branch == base_branch`. Take a manifest from a broken or hostile source whose `branch` is its `base_branch` (or the origin's default branch, for a clone):
- `git clone --branch <base>` checks that branch out in the new main folder;
- its tip is an ancestor of the head, so step 4 passes;
- step 7 would then move the branch that the main folder has checked out.

The project is fresh, so no owner work is lost. But the main folder is left inconsistent, and the move ends as a half-made copy at step 9.

Smallest fix: in step 4, refuse with the `BRANCH` base-branch text of 7.7 when `manifest.branch` equals `project.settings.base_branch`, ignoring case. Or run the `BRANCH` lack for the project of step 3.

### 5. minor: the project of step 3 is found again by its folder, not stored (builder note 1)

`engine/work/src/move_finish.rs:602-629` (`made_before`).

Evidence: the card says "Store the project ID in the `move` row the moment step 3 makes the project". `bastion_store::moves` has no call for it (only `insert_move`, `set_move_manifest` and `end_move`), and the store is not under "You may change". So the builder finds the project again by what step 3 makes: a project of kind `GIT` in the folder of the clone or the bundle, made after the move opened, with no origin in the bundle case. The resend works (`e809a_resend_after_step_4`). The side effect: a project that something else made in that folder after the move opened is taken silently, without the lack `PROJECT` and the picker. That could be another open move of a project with the same name and no origin, or the owner. Nothing is lost: the branch check of step 4 still holds.

Smallest fix: accept it as is. Or a shared change adds `set_move_project(move_id, project_id)`, step 3 calls it, and `made_before` goes. AGENTS rule 2 asked the builder to stop here; the report says what it did instead.

### 6. minor: a resend counts the `unpacked/` of the earlier run against `DISK`

`engine/work/src/move_finish.rs:547-567`, with `633-647`.

Evidence: after a failure at step 3 or 4, `unpacked/` stays. It is removed only by step 2, and only after a refusal there. The lacks of step 1 run before that and count free space with it still on the disk. The resend then needs about 3 × the package instead of 2 ×, so near the limit it is refused although the first run passed.

Smallest fix: remove `unpacked/` (with `remove_folder`, on a blocking thread) at the start of step 1, before the lacks. Step 2 makes it again anyway.

### 7. minor: test gaps for traps of the card

`engine/work/src/move_finish.rs` `mod tests`; `engine/work/tests/e809a_move_finish.rs:659`.

Evidence:
- No test of the case-twin rule of step 4. Pack the refs (`git pack-refs --all`) so the volume cannot fold the name, give the target a diverged `refs/heads/PW-x`, move `pw-x`, and expect `BRANCH_HAS_MORE`.
- No test of step 5 on a `MOVED` row whose port block another workspace took (expect `port_base` 0).
- No test of `ORIGIN_LACKS` from the path where the bundle does not name the branch (a `head_commit` missing after the one fetch).
- `e809a_opencode_session_id_cleared` checks that the ID is cleared only once E809b is built (`if whole.is_some()`). Until then only the unit test `e809a_rows_other_sessions_cleared` covers it.

Smallest fix: add the three tests.

### 8. minor: a file outside "You may change"

`engine/work/tests/e809a_move_finish.rs:611-670`.

Evidence: the card allows only `move_finish.rs`. The builder appended `e809a_opencode_session_id_cleared` to the acceptance file, as the card's late line asks ("Add the acceptance test"). No existing test changed. The card contradicts itself here.

Smallest fix: the lead accepts the addition, or moves the test into `move_finish.rs` `mod tests`.

## The builder's notes

1. No project ID in the `move` row: an acceptable workaround, because no store call exists. It is not what the card says. See finding 5.
2. Its own refusals and texts. The four required files are right: the source always writes `repo.bundle`, `worktree.pack`, `chats.pack` and `rows.json`, and `shared.pack` only with `include_shared` (`move_package.rs:322-359`). A manifest without one of them would fail later anyway. `PROJECT_FAILED` and `REFS_FAILED` follow the style of 7.3 ("The log of the engine has the cause."), keep the code (`TOOL_FAILED` or `INTERNAL`), and log the cause. Errors the owner can act on pass through as they are. Fine. The lead should add both texts to the contract, since clients read them.
3. A start closes an intent of step 5 or later only when the move is open and its step-5 row is missing. This is right and safe. The row is the first write of step 5, so no row means nothing of the workspace was written: the same as steps 1 to 4. "An error on the row waits for the owner" matches the restore rule (`archive.rs:1301`). The gap is the other branch, an intent with no open move: finding 1.
4. `rows.json` name and branch are not compared: finding 2.

## What holds

- Every check of 7.8 step 2 is there, in `checked_rows`, before any row or file is written (`unpacked/` aside, and it is removed on a refusal):
  - the workspace ID of the chats and of the checkpoints;
  - the set of chat IDs, duplicates included;
  - (agent, account) in `needs`;
  - the session rule for `claude` and `codex` only, with any other chat's session ID cleared (8.5);
  - a chat ID of another workspace;
  - a session ID of another workspace, ignoring case.

  Each check has its own unit test, and that test fails without its check.
- Git commands take only checked values: branches through `check-ref-format`, IDs, hex commits, `--branch=<base>`, and `--` before the clone paths. Fetch destinations are only `refs/bastion/cp/<id>/*` and `refs/bastion/move/<move_id>/head`, and git drops destination names that are not valid refs. No fetch writes `refs/heads/`. The branch check lists all of `refs/heads/`, compares names without case, and gives full ref names to `merge-base --is-ancestor`.
- The head is taken from the bundle only when `list-heads` names the branch. Otherwise it is `update-ref` to `head_commit` after `cat-file -e`, with at most one `git fetch origin`. Either way a head that is not `head_commit` is `DAMAGED`.
- The order holds:
  - the intent step is written before each step;
  - the row of step 5 is the first write of the workspace, and a port block that another workspace took becomes 0;
  - from step 5 on, an error goes to the row before the answer;
  - before step 5, the intent is closed and the move stays open.
- The line is taken, and the `move` row read again under it, in `move_in_finish`, `intent_at_start` and `go_on`. The `move_lock` barrier runs before the lengths are read. A damaged file is cut to 0 bytes (with `O_NOFOLLOW`), and only that file.
- A project from the bundle uses `git clone --branch` into a folder made with one exclusive `create_dir`, and that folder is removed after a failure. No `git init`.
- The hashes and the unpack run on blocking threads. No lock of the store is held across an `await`. No `unwrap` on input, no dropped error, no new dependency. No `not_built("E809a")` is left.

## For E809b (not a finding of this card)

`Finishing` has no field for the branch tip that step 4 approved. In a D7 move the owner can still commit in the old copy's folder between step 4 and step 6. So step 7 should run the ancestor check again on the `<old>` it gives to `update-ref refs/heads/<branch> <head> <old>`.
