# Check of card E806b (the package of a move on the source)

Work: `git diff 477a9b3b..5400ae2d`. One file changed, `engine/work/src/move_package.rs` (+773 −10). Nothing outside "You may change". No acceptance test changed. No new dependency. No `not_built("E806b")` left. No `unwrap`/`expect` outside the tests, no dropped error. The skeleton's types, constants, signatures and doc comments are unchanged.

Tests: `cargo test -p pitwall-work e806b_` → the 6 unit tests passed (`test result: ok. 6 passed`). My first run piped through `head`, which cut it off before the acceptance binary ran. So I also ran that one already-built binary, `cargo test -p pitwall-work --test e806b_package e806b_` → `test result: ok. 9 passed; 0 failed`. I did not run the gate.

Counts: 0 blocker, 1 major, 10 minor.

## Findings

### 1. major: a checked shared folder can give a `shared.pack` that the target refuses, and only after every byte was carried

- File: `engine/work/src/move_package.rs:335-349`. The writer is in `move_pack.rs:342-355`.
- Evidence:
  - `shared.rs:93` (`check_place`) uses `metadata`, which follows a link. So `<main>/<entry>` can be a link to a folder elsewhere, for example `data -> /Volumes/Big/data`.
  - `make_package` passes `<main>/<entry>` to `write_pack(PackKind::Shared, …)`. A `Shared` pack writes every link with its target text and never checks that target (`move_pack.rs:342-355`).
  - The reader refuses the whole pack for a link whose target is absolute (`move_pack.rs:531-533`) or leaves the root. A top entry that is itself a link, or a link inside the folder that points out of it, therefore makes the target answer `the package is damaged` at unpack (7.8 step 2). By then all the bytes were carried. Nothing is lost, but the move fails late and unclearly.
  - 7.5 says "A pack that the writer makes is always one that the reader takes". 7.4 says `<entry>/…`, and a link is not a folder.
  - `e805_links_not_followed` writes absolute links into a `Shared` pack and never reads it back.
- Smallest fix:
  - In this file: look at `<main>/<entry>` with `symlink_metadata`, and stop with `FAILED_PRECONDITION` `<entry> cannot travel: rename or remove it, then move again` when it is not a real folder.
  - For links inside the folder (`move_pack.rs`, card E805), the lead decides: the `Shared` writer applies the reader's link-target rule. It either leaves such a link out with a log line, as `Chats`/`Worktree` do, or gives `CannotTravel`.

### 2. minor (doubt 1): copy-list files found only as files that `git status --ignored=matching` lists as ignored

- File: `move_package.rs:506-519`, test `move_package.rs:939-953`.
- Judgement: the rule is sound.
  - A copy-list file that git does not ignore is either tracked or an untracked file that the checkpoint takes (`checkpoint::take` takes every file that git does not ignore, up to `CHECKPOINT_FILE_MAX_BYTES`). A bigger one is a `TOO_LARGE` lost entry and travels.
  - `CHANGED_COPY` in `lost.rs:211-222` is built from the same `! ` records with the same `matches` and `rebuilt` rules. So every `CHANGED_COPY` entry travels.
- Gap, checked with git 2.54 in /tmp: with `--ignored=matching`, git lists a folder that an ignore rule names (`.envs/`, `secrets/`) as one record. A copy-list file below it (`secrets/.env`, `.envs/.env.local`) does not travel, though 7.4 says "each file of the copy list that is in the worktree". It is not silent: the lost list has the folder as `IGNORED`, so the preview's `stays` shows it. "Never in a package: an ignored folder other than `.context/`" also supports leaving it out.
  - Ignored files inside an untracked folder that git does not ignore (`newdir/.env`) are listed one by one and do travel.
- The unit test asserts that `.envs/.env.local` is absent (`!path.starts_with(".envs")`). That file is a copy-list file by its name (`.env*`), so the test makes the narrow reading into a rule.
- Smallest fix: the lead states the rule in 7.4, for example "a file of the copy list that git lists as ignored on its own; one under an ignored folder stays, as the lost list says". Until then, the test should assert only that `.envs` (the folder) and `.env.link` are absent, with a comment on `.envs/.env.local`.

### 3. minor (doubt 2): the text for `rows.json` above its limit

- File: `move_package.rs:354-359`.
- Judgement: the contract gives no text for this case. 7.4 says only "At most `MOVE_ROWS_MAX_BYTES`", and 7.3 step 4 has texts only for the package size and for git or disk errors. The builder's text is fine: `LIMIT_EXCEEDED` `the rows of the workspace and its chats are larger than <n> bytes`, with no path of the host. It is right not to reuse `TOO_LARGE` (`the package is larger than <n> GB`), which would mislead.
- Smallest fix: the lead adds the text to 7.4 or 7.3. Then the file names it as a `pub const`, as `TOO_LARGE` and `NOT_MADE` are, so the app and card E807b share it.

### 4. minor (doubt 3): the retry for an empty bundle reads git's English text, and the engine fixes no locale for git

- File: `move_package.rs:457-466` (the match at 459).
- Evidence:
  - `tools::command_with` (`tools.rs:220-241`) sets no `LC_ALL` or `LANG` for git. Only `git_stream.rs:164-165` sets `LC_ALL=C`.
  - The engine gets `LANG=en_US.UTF-8` from the macOS plist and `LANG=C.UTF-8` from the Linux unit (CONTRACTS-8.md 5.3). But `LC_ALL`, `LC_MESSAGES` or `LANGUAGE` in the systemd user manager's environment win over `LANG`, and the git of Linux distributions ships translations. So "Refusing to create empty bundle." can come translated. The retry is then skipped and the result is `TOOL_FAILED`.
  - This is close to unreachable in `make_package`: the step 3 checkpoint ref is a local commit that origin never has, so a thin bundle is never empty. Only the builder's synthetic test (a workspace ID with no ref) reaches it.
- Smallest fix: run both `bundle create` calls with `("LC_ALL","C")` added to a copy of `env`, as `git_stream.rs` does.

### 5. minor (doubt 4): a checked shared folder missing from the main folder stops the package

- File: `move_package.rs:340-347`.
- Evidence:
  - The missing `from` makes `write_pack` fail with `Io`, which becomes `INTERNAL` and then `TOOL_FAILED` `NOT_MADE`, with the cause only in the log.
  - `shared.rs` `place_link` makes `<main>/<entry>` at every workspace creation, so it is missing only when the owner removed it later. Stopping is safe (nothing is lost, back to `READY`), but the owner cannot act on "could not be made", and the preview will have shown that folder with 0 bytes.
- Smallest fix: leave a missing entry out with a log line. There is nothing to carry, and on the target step 11 makes nothing for it. The other choice is `FAILED_PRECONDITION` `<entry> is not in the main folder`. Either way, decide in 7.4.

### 6. minor (doubt 5): the bytes of a bundle can differ between two runs on a large repository

- File: `move_package.rs:456-466`.
- Judgement: this is harmless.
  - The manifest hashes the files as they were written.
  - A prepared move answers its stored manifest again and never makes the package again (7.3).
  - A crash at steps 1 to 4 goes back to `READY`, and the next prepare has a new `move_id` (7.10).
  - Only `e806b_package_at_limit` and `e806b_made_again_same_bytes` need equal bytes, and they run on a tiny repository.
- No change needed. If the lead wants a guarantee, `-c pack.threads=1` on that one call.

### 7. minor: a parent link in `<main>/<entry>` is followed, so a shared folder can be read from outside the main folder

- File: `move_package.rs:340-346`.
- Evidence: `main.join(entry)` with an entry such as `a/data`, where `a` is a link (one committed in the repository is enough), packs `<target of a>/data`. `write_pack` uses `symlink_metadata` only on the last part. The bytes go only to the owner's other host, and `shared.rs` follows the same link already. So this is low risk, but it is "a shared folder outside the main folder".
- Smallest fix: check each parent part of `<main>/<entry>` with `symlink_metadata`. Refuse (`FAILED_PRECONDITION`) when one of them is not a real folder.

### 8. minor: `repo.bundle` is never synced, and neither is the package folder

- File: `move_package.rs:325`, `385-405` (`Measured::add`), `456-466`.
- Evidence: git writes the bundle with no fsync, and the folder entries are not synced either. If the power fails after step 5 stores the manifest, `repo.bundle` can come back short or zeroed. Its hash then never matches: the target cuts it to 0 and asks for it again, until the owner cancels. Nothing is lost.
- Smallest fix: in `Measured::add`, on the blocking thread, `File::open(&path)?.sync_all()` before the hash. Then sync the folder once before the manifest is answered.

### 9. minor: `rows.json` is serialized on the async thread

- File: `move_package.rs:351-353`.
- Evidence: `serde_json::to_vec(&rows)` can make up to 64 MiB (`MOVE_ROWS_MAX_BYTES`) inside the async function. The card says the work of `rows.json` runs on `spawn_blocking` (AGENTS.md rule 9). Only the write is on a blocking thread now.
- Smallest fix: move `to_vec` and the limit check into the `blocking` closure that writes the file.

### 10. minor (for the lead): `.context/` "whole" against "Never in a package"

- File: `move_package.rs:520-523`.
- Evidence: `.context/` is packed whole, so a `node_modules/` or `target/` under it travels. 7.4 says "Never in a package: a folder of `REBUILD_FOLDERS` or `rebuildable`". An agent's reference clone with its own `.git` under `.context/` stops the move with `<path> cannot travel`. That is as 7.5 says, but it is a likely case.
- The builder followed the card. The lead decides whether `.context/` leaves out the rebuild folders.

### 11. minor (not measured): the time limit of `git bundle create`

- File: `move_package.rs:457`. The limit is in `checkpoint.rs:87`.
- Evidence: `git_fed` stops git at `TOOL_TIMEOUT` (120 s), and the engine turns `core.commitGraph` off for every git command (`tools.rs:237-239`). A project with no origin always makes a full bundle, and one near `MOVE_PACKAGE_MAX_BYTES` (4 GiB) may not finish in 120 s. The result is `TOOL_FAILED`, and such a workspace can then never move.
- Smallest fix: the lead decides on a longer limit for this one command (the contract reuses `TOOL_TIMEOUT`).

## Checked and found right

- **Bundle:**
  - Its input is revisions only, on stdin: the branch, every `refs/pitwall/cp/<id>/` ref, then the base branch (with no origin or with `full_bundle`) or one `^<object>` line for each object of `refs/remotes/origin/`.
  - It is thin only when `pb_project`'s `origin_url` is not empty.
  - `head_commit` is `refs/heads/<branch>` in the main folder.
  - Every git argument built from a value starts with `refs/`, comes from a valid ID, or is an absolute path. `move_id` is checked with `is_valid_id` before the folder is made.
- **Lost list:** the whole list (`lost_of`), never a page. `TOO_LARGE` and `CHANGED_BYTES` go into `worktree.pack`. A name that is not UTF-8 stops with `CannotTravel`. `lost.json` takes `modified_ms` from `symlink_metadata`.
- **Manifest:** `needs` and `chat_ids` sorted. `checkpoint_max` is the highest number in `rows.json`. `files` follow the order of `PACKAGE_FILES`.
- **Limit:** above the limit, `LIMIT_EXCEEDED` with the limit in GB rounded down. Git and disk errors are hidden as `NOT_MADE` and logged.
- **Files and modes:** the folder has mode 0700, the files 0600 (`repo.bundle` gets git's umask, inside the 0700 folder). An old `shared.pack` is removed when the package has none.
- **Unit tests:** the five that the card asks for are there, plus one for the empty bundle. Apart from the over-assertion of finding 2, each one tests its rule.
