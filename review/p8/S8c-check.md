# Check of S8c (commit bbb052b2)

Read-only check. No build, no test run.

## What holds (no finding)

- Every removed copy matches what replaces it: `ORIGIN_MAX_BYTES` = `MOVE_ORIGIN_MAX_BYTES` (2,048, `usize`, `<=`, bytes); `NAME_MAX_CHARS` 64 `usize`; `GB` 1,000,000,000 `u64`; `LABEL_SUFFIX_MAX` 16 `usize` (used with `suffix.len()` on an ASCII-only rule, so bytes equal characters, as before); `sshNameMax` 253 and `machineOutputMaxBytes` 65,536, both `Int`, used the same way.
- `name_ok` (move_in.rs:265): `name == name.trim()` runs first, so the trim in `check_name` changes nothing; `check_name` refuses count 0, count > 64, `/` and `is_control`, exactly the old terms; `is_format` is still checked. Same result for every input.
- `agent_id_ok` (agents.rs:165): `lowercase || (at > 0 && (digit || '-'))` equals the old `match (0, c) => lowercase; (_, c) => lowercase || digit || '-'`. `provider_ok` (agents.rs:175) is the old local term word for word. Error texts of `check_entry` unchanged.
- `add_clone::part_ok` equals the removed `github_name` closure: 1 to 100 characters, not `.`/`..`, not starting with `-`, `[A-Za-z0-9._-]`.
- `host_name` of move_chats_in.rs was the body of `move_in::host_name` word for word.
- `check_name` error text renders the same ("1 to 64 characters").
- Visibility: `pub(crate)` for `check_name`, `part_ok`, `host_name`, `GB`, `NOT_CHECKED` is the smallest. `agent_id_ok` and `provider_ok` are called from the crate `bastion_work` and live in `bastion_store` (`pub mod agents`), so `pub` is the smallest that compiles; the `pub(crate)` of the card cannot work across crates.
- Tests: only `e808a_origin_at_its_limit` changed, by the name of the constant; its `assert_eq!(.., 2_048)` stays a literal. The test module now imports `AGENT_ID_MAX` itself, since the module no longer does. `NAME_MAX_CHARS` is still used outside tests (`folder_name_ok`, move_in.rs:291), so no unused import.
- New `limits.rs` names and docs match the rows of CONTRACTS-8.md 12 (lines 736 to 738); the tests named there exist (`move_in.rs:1051`, `move_in.rs:1144`).

## Findings

1. **minor**: `Limits.labelSuffixMax` was added with no user and is outside the card and the contract. `apple/BastionKit/Sources/BastionKit/Limits.swift:265-267`.
   - Evidence: no Swift file reads it. The card asks only for `limits.rs` for the label suffix. CONTRACTS-8.md:738 does not mark `LABEL_SUFFIX_MAX` "client too".
   - Smallest fix: delete the three lines.

2. **minor**: CONTRACTS-8.md section 12 and `Limits.swift` disagree on which limits are client limits, and on one doc.
   - Evidence: `moveOriginMaxBytes` (Limits.swift:261) and `sshNameMax` (Limits.swift:269) are now client names, but rows 736 and 739 do not say "client too". `toolOutputMaxBytes` (Limits.swift:270-272) mirrors `TOOL_OUTPUT_MAX_BYTES`, which the "Reused" line (CONTRACTS-8.md:751) does not list. Its doc describes the app's use ("what the machine tool holds of one output line") rather than the limit (limits.rs:163, "what the engine keeps of the output of a tool"). The doc of `nameMaxChars` (Limits.swift:262-263) leaves out "GitHub login", which the row and the Rust doc include.
   - Smallest fix: add "(client too)" to rows 736 and 739; add `TOOL_OUTPUT_MAX_BYTES` (client too: the line limit of the machine tool, A808) to line 751; add "or GitHub login" to the Swift doc.

3. **minor**: row 738 says it has no test, although the section's rule at line 725 is "each has a test at the limit".
   - Evidence: CONTRACTS-8.md:738, Test column: "none: the existing tests of the option do not reach 16".
   - Smallest fix: add a test `e801a_label_suffix_at_limit` (16 characters accepted, 17 refused, with the text that names `LABEL_SUFFIX_MAX`), and name it in the row. Or record the exception as a lead decision.

4. **minor**: other copies of the name limit 64 remain, now next to a named limit. They are outside the list of the card, so this is a follow-up, not a defect of S8c.
   - Evidence:
     - `apple/MacApp/Sources/BastionMacUI/Work/OrganizationSettingsSheet.swift:53` (`name.count > 64`) is the `check_name` rule on the client, the very use that "client too" of row 737 is for.
     - `engine/work/src/add_create.rs:107` and `apple/MacApp/Sources/BastionMacUI/Work/AddProjectSheet.swift:102` hold the folder-name rule, the same 64 that `move_in::folder_name_ok` now reads from `NAME_MAX_CHARS`.
     - `Limits.nameMaxChars` and `Limits.moveOriginMaxBytes` have no user yet.
   - Smallest fix: a follow-up that reads `limits::NAME_MAX_CHARS` and `Limits.nameMaxChars` at those three places.

5. **minor**: a change outside the card. The text `NOT_CHECKED` was deduplicated in `engine/cli/src/machine.rs:447` (now `pub(crate)`) and `engine/cli/src/machine_install.rs:25` (the copy was removed, the item is now imported).
   - Evidence: the card lists only numbers and the named helpers. The two strings were the same ("Not checked: the machine did not answer."), so nothing changes.
   - Smallest fix: keep it, and name it in the card's close note or the commit message.

6. **minor (process)**: `limits.rs` is not in its own PR.
   - Evidence: the card says "`limits.rs` is shared: its own small PR to main (pull main first: the v11 port adds SEARCH_* there)". The commit puts `limits.rs` together with the 13 other files, and this tree has no `SEARCH_*`.
   - Smallest fix: before the part 8 PR, open the small PR for the three new constants on top of a fresh main, then rebase this branch on it.

Counts: 0 blocker, 0 major, 6 minor.
