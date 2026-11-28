# Check of card E808a (the target of a move: move_in_begin, a known move, the names, the lacks, the project and its organization)

## What I checked

**The commits**
- The builder's work is commit `4d019053`. It changed one file, `engine/work/src/move_in.rs` (+1101/-12). That file is in "You may change".
- `3ac352ec` is the lead's change to one manifest of `e808a_known_move_gives_state` (`project_name` "gamma").

**Rules of the card**
- No `not_built("E808a")` is left.
- No signature, type or given doc comment changed. The diff removes only the `not_built` bodies, three `use` lines and the `#[allow(dead_code)]` on `lacks`, which is now called.
- No `Cargo.toml` or lock file changed. `rustix` was already a dependency of `bastion-work` (`rustix.workspace = true`).
- There is no `unwrap` or `expect` outside the tests.
- Every `std::fs` call and `statvfs` runs in `spawn_blocking`. The store closures are synchronous, and no lock is held across an await.
- git runs only through `tools::run` with `TOOL_TIMEOUT`.

**Tests** (one run each, in the foreground)
- `cargo test -p bastion-work --test e808a_move_in` ended with `test result: ok. 13 passed; 0 failed` (1.04 s).
- `cargo test -p bastion-work e808a_` ran the 11 unit tests in `move_in::tests`, all `ok`.
- I did not run the gate.

**An experiment in /tmp** (a scratch repository, removed afterwards; nothing in the card folder was touched):
- On this Mac, `git rev-parse refs/heads/Main` answers the tip of `main`.
- `git update-ref refs/heads/PW-Lisbon <commit>` moved `pw-lisbon`, a branch checked out in another worktree.
- `git check-ref-format --branch PW-Lisbon` passes.

**Counts:** 0 blocker, 1 major, 10 minor.

## What holds

- **The order of 7.7.**
  - Step 1 queries the `move_id` only as an SQL parameter and answers before any check (W10).
  - Then `check_manifest`, then `check-ref-format`, then `lacks`.
  - With `check_only` or any lack, the call returns before step 4. No row, no folder and no intent is written, and `move_id` is empty. `stale_move_holds` and `open_move` run only after that return.
- **Step 2.**
  - The fields are checked in the order of the contract, and only the field name goes into the text.
  - IDs are checked with `is_valid_id`, so they are lower-case hex only and have no case or Unicode twins.
  - File names are exact members of `PACKAGE_FILES`, each at most once. Hashes and commits are lower-case hex of the right length.
  - `checkpoint_n` must be in `1..=checkpoint_max`.
  - A branch must pass `check_branch_name` and also `git check-ref-format --branch` with an echo comparison, so `@{-1}` and `x.lock` are refused.
  - The workspace name must be a city plus an optional `-2..=-99`, with no leading `0` and no `+`.
  - The origin is at most 2,048 bytes, with no whitespace or control character, no leading `-`, and either a known scheme or the scp form. `ext::` is refused.
  - `agent_id` and `provider` follow the rules of CONTRACTS-5.
  - An account must not be `.`, `..` or contain `/`.
  - A head must leave its whole-manifest fields empty or 0.
- **Paths, SQL and logs.**
  - Only checked values reach a path (`move_folder`, `paths().workspace`, `account_folder`, `projects.join`) or a git argument (the branch).
  - Every SQL query is parameterized (`store/src/moves.rs`).
  - The log lines name checked IDs only.
  - No text holds a path of the host. The iCloud and 5.3b texts are the fixed texts of `folders.rs` and `check_folder_access`.
- **The lacks.**
  - Each lack has the text of the table.
  - `in_table_order` is a stable sort.
  - When an existing project matches (the `MOVED` row, the chosen `project_id`, or a normalized origin), its organization is used and `organization_id` is never read.
  - `GITHUB_LOGIN` is checked only for a clone. `TOOLS` comes from `Engine::tools`.
  - `AGENT` checks the registry and an absolute, executable program.
  - `ACCOUNT` checks for an account of the organization of that kind, with its folder (8.2).
  - `BRANCH` checks the base branch and `worktree list --porcelain`, leaving out `w/<workspace_id>` and its canonical path.
  - `DISK` takes `f_bavail × f_frsize` and saturates. One byte below is a lack (unit test).
- **The project and the normalized origin.**
  - The test table holds.
  - Only projects of kind `GIT` with an origin are compared.
  - A GitHub origin goes through `pulls::github_repo` plus the repository rule.
- **The known move.**
  - The whole manifest is compared, so another manifest is `INVALID_ARGUMENT` `OTHER_MANIFEST`.
  - `OPEN` reads `received` from the disk with `symlink_metadata`.
  - `FINISHING` takes the intent step, plus the workspace `error` when `move_id` matches.
- **Two begins of one workspace.**
  - The unique index decides which begin wins. The loser of the same move answers from the row that won, and the loser of another move removes its folder and gets `WORKSPACE`.
  - A row of the side `out` is never answered as a move of the side `in`.

## Findings

### 1. major: a case twin of a branch passes `BRANCH`, and on macOS git treats it as the same branch

- **File:** `engine/work/src/move_in.rs:813-814` (the base branch) and `:364-377` (`checked_out_elsewhere`)
- **Evidence:**
  - Both comparisons are exact text: `*branch == project.settings.base_branch`, and `line.strip_prefix("branch ") == Some("refs/heads/<branch>")`.
  - `check_branch_name` and `git check-ref-format --branch` both take `Main` or `PW-Lisbon`.
  - On the case-insensitive APFS of macOS, loose refs are files, so `refs/heads/Main` is `refs/heads/main` (the experiment above). `update-ref refs/heads/PW-Lisbon` moved the `pw-lisbon` of another worktree.
  - So a manifest with branch `Main` passes `BRANCH` while `main` is the base, and `PW-Lisbon` passes while `pw-lisbon` is checked out in another workspace.
  - 7.8 step 4 (E809a) then finds that "branch" here and lets it pass whenever its tip is an ancestor of the moved head. That is the usual case for the base branch, and a hostile source can arrange it. Step 7 then moves the owner's base branch, or another workspace's checked-out branch, to the moved head. Nothing is lost (the reflog keeps it), but the main folder or that worktree suddenly shows foreign changes.
  - The same holds for NFC/NFD twins of a non-ASCII branch, because APFS also ignores the Unicode normalization form.
  - The card asks for this check, and the brief names case and normalization twins.
- **Smallest fix:**
  - Compare without case in both places: `branch.to_lowercase() == project.settings.base_branch.to_lowercase()`, and in `checked_out_elsewhere` compare `line.to_lowercase()` with `wanted.to_lowercase()`.
  - For normalization twins, there is no NFC function without a new dependency. Either refuse a non-ASCII `branch` in step 2 as `branch`, or let the lead decide.
  - Add a unit case `checked_out_elsewhere(porcelain, "PW-Moved", &[])`, expecting true.

### 2. minor: a name with spaces at its ends passes, and its raw value is used

- **File:** `engine/work/src/move_in.rs:259-261` (`name_ok`), used by `project_name` (`:216`) and by an account (`:312-321`)
- **Evidence:**
  - `name_ok` counts the characters of `name.trim()` but checks and returns nothing about the raw value.
  - So `" beta "` passes, and so does `"beta"` followed by hundreds of `U+3000` (Unicode whitespace, not control). That over-long value stays below `MOVE_MANIFEST_MAX_BYTES`.
  - The raw value is then used:
    - `projects.join(" beta ")` (`:695`), so a bundle project opens with a folder ` beta `;
    - `.claude-b ` for the account `"b "`;
    - the PROJECT and ACCOUNT texts.
  - A real source never sends this, because `check_name` stored the trimmed name. This is the other side of builder note 3: a control character at an end is refused, but a space at an end is not.
- **Smallest fix:** in `name_ok`, add `&& name == name.trim()`. This also covers note 3 and the over-long padding.

### 3. minor (contract gap): `project_name` becomes a folder name but passes only the project-name rule

- **File:** `engine/work/src/move_in.rs:216`, `:675`, `:695`
- **Evidence:**
  - With no origin, `<projects folder>/<project_name>` is the folder of the new project (7.7, 7.8 step 3).
  - The project-name rule of CONTRACTS-2.md 3.1 lets through `.`, `..`, `.hidden`, `-x` and `.git`.
  - Today `..` and `.` are stopped only because those folders always exist, which gives the lack `PROJECT` ("A folder .. is in the projects folder of …"). `.hidden` and `.git` open a move.
  - CONTRACTS-2.md 3.1 has a "Project folder name (for clone and create)" rule: `[A-Za-z0-9._-]{1,64}`, not `.` or `..`, not starting with `.` or `-`.
  - The builder followed 7.7 to the letter.
- **Smallest fix:** a lead decision. With no origin, also require the project folder name rule. Either refuse in step 2 as `project_name`, or give the lack `PROJECT`.

### 4. minor: Unicode format characters (bidi, zero-width) pass `origin_url`, `project_name` and an account, and reach the lack texts

- **File:** `engine/work/src/move_in.rs:259-261`, `:280-291`
- **Evidence:**
  - `char::is_control` is only the `Cc` category.
  - `U+202E` (right-to-left override), `U+2066..U+2069` and `U+200B..U+200F` are `Cf`, and `U+200B` is not whitespace, so all of them pass.
  - The app shows them in "Clone <origin> on <host> first.", "A folder <name> …" and "The account <x> …". A crafted origin can then read as another repository.
  - This matches the codebase's existing `check_name`, so it is not a break of the letter of the contract.
- **Smallest fix:** for `origin_url`, require `c.is_ascii_graphic()` for every character. For names, refuse the bidi and zero-width ranges as well. A lead decision for names, since `check_name` has the same gap.

### 5. minor (contract gap): manifest fields that no rule checks

- **File:** `engine/work/src/move_in.rs:197-226`
- **Evidence:**
  - `bytes` is never compared with the sum of `files[].bytes`. `DISK` uses `manifest.bytes`, so a whole manifest with `bytes` 0 and files of any size passes `DISK` with only `MOVE_DISK_SPARE_BYTES`.
  - The target does not check that sum against `MOVE_PACKAGE_MAX_BYTES`. `move_write` (E808b) then lets the source fill the volume, beyond what section 11 means by "up to the manifest sizes".
  - `start_ref`, the manifest's `organization_id` (field 11) and `organization_name` are not in step 2 at all. None of them reaches anything in this card. But `start_ref` ends up in a chat's context text (`chats.rs:611`) if E809a ever takes it from the manifest.
- **Smallest fix:**
  - In a whole manifest, refuse as `files` when `files.iter().try_fold(0u64, |sum, f| sum.checked_add(f.bytes)) != Some(m.bytes)`, or when that sum is above `MOVE_PACKAGE_MAX_BYTES`.
  - Lead: add `start_ref` to step 2 (the branch rule plus `check-ref-format`, or empty), or state that E809a takes it only from a checked `rows.json`.

### 6. minor: a `move_id` that is an `out` move of this host goes past step 1 and can cancel a stale move before it is refused

- **File:** `engine/work/src/move_in.rs:435-441`, `:460`, `:885-887` with `:943-947`
- **Evidence:**
  - Step 1 filters out rows of the side `out`, so the call goes on to the lacks.
  - With a `workspace_id` that has no lack, step 4 runs `move_cancel_in` on that workspace's open `in` move. Only then does `open_move` find the `out` row and answer `FAILED_PRECONDITION` `OWN_MOVE`.
  - A refused call has then changed state. It takes an approver and a crafted manifest.
- **Smallest fix:** in step 1, answer `FAILED_PRECONDITION` `OWN_MOVE` for a row of the side `out`, before any check. Keep the check in `won` for the race.

### 7. minor: the per-need work is quadratic, and runs on a manifest already over the size limit

- **File:** `engine/work/src/move_in.rs:736-760`
- **Evidence:**
  - `agents.iter().any(...)` deduplicates in O(n²), and makes one store lookup per new `agent_id`.
  - A frame of `MAX_MESSAGE_FRAME` (1 MiB) holds about 95,000 needs with distinct short IDs. They all pass step 2, and `lacks` runs them all even though `VERSION` already fails on size.
  - Most IDs have no registry entry, so there is no await in the loop. It holds a runtime thread for seconds.
  - The answer then holds about 95,000 `AGENT` lacks, about 4 MB, which is above `MAX_MESSAGE_FRAME`.
  - Within `MOVE_MANIFEST_MAX_BYTES` it is harmless.
- **Smallest fix:**
  - Deduplicate with a `HashMap<&str, Option<pb::Agent>>`, as `seen` already does for accounts.
  - Skip `need_lacks` when the encoded manifest is above `MOVE_MANIFEST_MAX_BYTES`. The `VERSION` lack stops the move anyway. A lead nod is needed, since 7.7 says "all of them".

### 8. minor: the order of the lacks is tested only through the sort helper

- **File:** `engine/work/src/move_in.rs:1156-1190`
- **Evidence:**
  - `e808a_lacks_in_table_order` sorts a hand-made list.
  - `lacks` computes `PROJECT` (`:495`) before `ORGANIZATION` (`:502-503`), so only the call to `in_table_order` (`:537`) puts them in table order.
  - No test makes both fail through `lacks`, so removing that call would pass every test.
  - No test covers the case twin of finding 1 either.
- **Smallest fix:** a unit or engine test with an organization that is not here and a taken folder (`project_name` "epsilon"), expecting `[ORGANIZATION, PROJECT]`.

### 9. minor (for the lead): refusals and texts that are not in the contract

- **File:** `engine/work/src/move_in.rs:40`, `:44`, `:48`, `:657-662`
- **Evidence:** the contract gives no refusal for these cases. The builder's notes do not mention them, although the card says to report where the contract is silent.
  - `OWN_MOVE` (`FAILED_PRECONDITION`).
  - `NOT_GIT` (`FAILED_PRECONDITION`) for a chosen project of kind `FOLDER`.
  - `NOT_FOUND` "no project <id>" for an unknown `project_id`. This is the call's value, unchecked, and it goes into the text.
  - `WORKTREES_FAILED` (`TOOL_FAILED`).
- **Smallest fix:** none in code. The lead confirms the texts, or adds them to 7.7.

### 10. minor (for the lead, builder note 2): limits and rules written a second time

- **File:** `engine/work/src/move_in.rs:51`, `:55`, `:62`, `:259`, `:295-309`, `:325-337`
- **Evidence:** AGENTS.md rule 8 says never write a number twice. The card allows only this file, and `check_name`, `check_entry` and `add_clone::part_ok` are private, so the builder could not call them. These are copies:
  - `ORIGIN_MAX_BYTES` 2,048: only in the text of 7.7, not in section 12.
  - `NAME_MAX_CHARS` 64: also inline in `engine.rs:222`.
  - `GB`: also in `move_out.rs:51`.
  - `name_ok`: a copy of `check_name`.
  - `agent_id_ok` and `provider_ok`: copies of `store/src/agents.rs` `check_entry`.
  - `github_name`'s `1..=100` part rule: a copy of `add_clone::part_ok`.
- **Smallest fix:** a lead shared change. Add `MOVE_ORIGIN_MAX_BYTES` (and a name limit) to `limits.rs` and section 12. Make `check_name`, the agent ID and provider rules, and `part_ok` `pub(crate)`. Then `move_in.rs` calls them.

### 11. minor (not sure): the folder of the account `a` is never checked, though the card names `codex_folder`

- **File:** `engine/work/src/move_in.rs:771`
- **Evidence:**
  - Every `a` need is skipped.
  - 7.7 says "… not `a` and not an account of the organization for that kind; **or** its config folder (CONTRACTS-5.md 13.1) is missing here". For Codex `a`, that folder is `~/.codex`.
  - The card lists `codex_folder` among the functions to call, and it differs from `account_folder` only by mapping `a` to `~/.codex`. The builder never calls it.
  - On the other side, `account_folder`'s doc says `a` "can always take a chat".
- **Smallest fix:** a lead decision. If the folder is meant, then for Codex use `codex_folder(home, account)` and require that folder for `a` too, without the organization test.

## The builder's notes

1. **`<host>` is the computer name.**
   - **Verdict:** right, and accepted.
   - The work `Engine` gets no `--name`: `Host.name` lives in `bastiond.rs:179` and goes only to the net layer.
   - No production launch passes `--name`: `LocalEngine.swift:156`, `:225` and the systemd template of 5.3 do not. Only tests pass it, so the text matches `Welcome.host_name` in practice.
   - `host_name()` is a copy of `bastiond.rs:441-449`. If the lead ever wants `--name` honoured, a shared change can carry `Host.name` into `EngineOptions`.
2. **2,048 and 64 as private constants.**
   - **Verdict:** the only option the card left, so acceptable for this card. It breaks rule 8 (finding 10).
   - 2,048 is not in section 12. 64 already exists inline in `engine.rs`'s private `check_name`.
   - The lead should move both into `limits.rs`.
3. **A control character at either end is refused, though `check_name` would trim it.**
   - **Verdict:** right and safe.
   - The manifest's value is used as it came, never trimmed. 7.7 states "no control character", and a real source sends trimmed names.
   - But the rule stops halfway: spaces at the ends still pass and are used raw (finding 2).

## Round 2

**What I read:** `git diff 4d019053..befb773f -- engine/work/src/move_in.rs`, which covers commits `95bd2ffb` and `befb773f`. Only `move_in.rs` changed; the 5 lines in `e808a_move_in.rs` are the lead's `3ac352ec`. I ran no cargo command. Two git experiments ran in throwaway folders in /tmp, which I then removed.

**Counts:** 0 blocker, 2 major (one left over from round 1, one new from a fix), 3 minor.

### What the fixes do, and what holds

**The case twins of the major are fixed.**
- `same_branch` (`one == other || one.to_lowercase() == other.to_lowercase()`) now drives both checks: the base branch and each `branch refs/heads/…` line of `worktree list`.
- The path exclusion of the old copy did not change. `Main`/`main` and `PW-Moved`/`pw-moved` are now `BRANCH`, and the unit test `e808a_case_twin_is_the_same_branch` covers them.
- Refusing a twin on a Linux volume that keeps case is harmless.

**The other fixes:**
- **Note 3:** `name_ok` now requires `name == name.trim()` and counts the raw characters. This closes finding 2.
- **Decision 3:** with no origin, `project_name` must also pass `folder_name_ok`, so `.`, `..`, `.hidden`, `-x` and non-ASCII names are refused. With an origin, `project_name` is never a folder, because a clone takes the repository name and a match takes no folder. So the rule sits in the right place.
- **Decision 4:** `origin_url` must be printable ASCII. Names and accounts refuse `is_format`.
- **Package limit:** `files_ok` now checks the files' total against `MOVE_PACKAGE_MAX_BYTES` with `checked_add`.
- **Step 1:** it answers through `won`, so an `out` row gets `OWN_MOVE` before any check or cancel. This closes finding 6. No real flow sends a target the ID of one of its own `out` moves.
- **Project ID text:** an unchecked `project_id` no longer reaches a text.
- **Decision 11:**
  - every need is checked: `a` needs `<home>/.claude` (`config_folder`) or `<home>/.codex` (`codex_folder`);
  - `acp` takes only `a`, with no folder;
  - `provider:<p>` still needs only its agent entry;
  - the dedup is a `HashMap` (finding 7).
- **New tests:** `e808a_lacks_of_an_engine_in_table_order` tests the order through `lacks` itself (finding 8). `e808a_account_a_needs_its_folder` covers decision 11.
- **Still clean:** the order of steps 1 to 5 did not change, and nothing new is written with `check_only` or a lack. No new `unwrap`, blocking call or dependency.

### 1. major, still open in part: an NFC/NFD twin of a branch still passes `BRANCH`

- **File:** `engine/work/src/move_in.rs` (`same_branch`, its use in `branch_lack` and in `checked_out_elsewhere`)
- **Evidence:** an experiment in /tmp on this Mac.
  - A worktree holds the branch `café` in NFC.
  - `git worktree list --porcelain` prints the NFC name.
  - `git check-ref-format --branch café` (NFD) passes, and echoes the NFD bytes unchanged, so the echo test of step 2 passes.
  - `git update-ref refs/heads/café <two>` moved the NFC `café` of the other worktree.
  - `to_lowercase` does not change the normalization form, so `same_branch` says "not the same". The damage of round-1 finding 1 stays possible here: E809a step 7 can move that branch.
- **Reach:**
  - It needs a non-ASCII branch that is the base or is checked out on the target.
  - Bastion's own branch names (prefix plus city) are ASCII, so only a branch the owner named himself is exposed.
  - Commits are kept in the reflog.
- **Smallest fix:** in step 2, refuse a non-ASCII `branch` and `base_branch` (`branch.is_ascii()`, field `branch` / `base_branch`). Then case is the only twin left, and `same_branch` handles it. Or the lead accepts the narrow rest and downgrades it to minor.

### 2. major, new from decision 11: a later card's acceptance test can no longer pass

- **File:** `engine/work/tests/e809a_move_finish.rs:364-405` (`e809a_foreign_chat_id_refused`), with `move_in.rs` `need_lacks`
- **Evidence:**
  - That test puts a chat `claude` / `a` on the source, so the manifest needs `(claude, a)`.
  - On the target it sets `agent_paths.claude`, then calls `e809_world::opened`, which asserts `checked.lacks.is_empty()` (`e809_world/mod.rs:61`).
  - `EngineWorld` makes only `root/state` and `home/Code` (`engine_world.rs:49`), and nothing in the engine makes `home/.claude`.
  - Now `<home>/.claude` is required for `a`, so the target answers the lack `ACCOUNT` "The account a of Claude Code has no folder on …". The test then fails in `opened`, before it reaches the refusal it tests.
  - The E809a builder may not change a test (AGENTS.md rule 3), so the card cannot pass as written.
  - No other move test has a chat (I checked e806 to e809 and `e809_world`). `e807b` makes its own `.claude` folders.
- **Smallest fix (lead, test file):** before `opened`, add `std::fs::create_dir_all(two.target.top.join("home/.claude")).expect("the folder of the account a");`.

### 3. minor: `is_format` is a list, and it misses some invisible or bidi characters

- **File:** `engine/work/src/move_in.rs` (`is_format`)
- **Evidence:** `U+061C` (Arabic letter mark, a bidi control) passes, and so do these other invisible characters:
  - `U+00AD` (soft hyphen);
  - `U+180E`;
  - `U+FFF9`–`U+FFFB`;
  - the tag characters `U+E0000`–`U+E007F`;
  - the line and paragraph separators `U+2028`/`U+2029` inside a name. They are whitespace, so the trim rule refuses them only at the ends.
- **Smallest fix:** add `'\u{061C}' | '\u{00AD}' | '\u{180E}' | '\u{2028}' | '\u{2029}' | '\u{FFF9}'..='\u{FFFB}' | '\u{E0000}'..='\u{E007F}'` to the `matches!`.

### 4. minor (for the lead): a legitimate project with no origin and a name like "My App" now cannot move

- **File:** `engine/work/src/move_in.rs` (the `project_name` row of `check_manifest`)
- **Evidence:**
  - This follows decision 3, and it is safe.
  - But the sheet's check-only call already ends in `INVALID_ARGUMENT` "the manifest holds a value that this host refuses: project_name", which tells the owner neither why nor what to do (rename the project on the source).
- **Smallest fix:** none needed. If the lead wants it explained, give a `PROJECT` lack with a text in that case instead of the refusal.

### 5. minor: an origin with non-ASCII characters is refused

- **File:** `engine/work/src/move_in.rs` (`origin_ok`)
- **Evidence:**
  - A non-GitHub origin with a non-ASCII path or an IDN host now fails step 2 with `INVALID_ARGUMENT`.
  - Before, it went on to a normalized-origin match or the lack "Clone … first".
  - This is my round-1 suggestion, and GitHub origins are ASCII.
- **Smallest fix:** none needed. The lead accepts it.
