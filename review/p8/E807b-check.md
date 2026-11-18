# E807b check (builder commit 026cc2d8, base 6ef51085)

Scope: `git diff 6ef51085 026cc2d8` changes only `engine/work/src/move_chats_in.rs`, which the card allows. The public names and signatures (`NEW_SESSION`, `read_rows`, `place_chats`) are unchanged. The builder rewrote only the doc comment of `place_chats` in its own file, to give the order it chose: the notice first, then the open. No `not_built("E807b")` is left. No dependency was added. There is no `unwrap` or `expect` outside the tests: `unwrap_or_default` at :478 and `unwrap_or(Value::Null)` at :459 cannot panic. Disk work runs on `spawn_blocking` (`blocking`, :181), and no store lock is held across an `await`.

Test runs, once each, in the foreground:
- `cargo test -p pitwall-work --test e807b_chats_in`: `test result: ok. 8 passed; 0 failed`.
- `cargo test -p pitwall-work e807b_`: my own `grep | tail` filter cut the summary line of the lib unit tests. Cargo still went on to the last test binary (`tests/s5e_new_session.rs`) and printed no `error: test failed`. Without `--no-fail-fast`, cargo stops at the first failing binary, so the 6 unit tests in `move_chats_in::tests` and the acceptance binary passed. I did not run it again, because of the once-each limit.
- I did not run clippy, fmt or the gate.

What I checked and found sound:
- Every value of a row that reaches a path is checked first. `chat_id` passes `is_valid_id`. `workspace_id` must equal the workspace. A `chat_id` that appears twice is refused. A session ID becomes part of a path only through `session_id_ok`, and only for the entries `claude` and `codex`. The account folder comes from `config_folder("a")`, `account_folder` or `codex_folder`. These refuse `/`, `.`, `..` and `provider:`, and they are the same rule as the `ACCOUNT` lack in `move_in.rs:843-847`.
- Every entry of `chats.pack` is checked before anything is written (`check`, :225-308). That covers the top folders, the chat folders against `rows.json`, the segment names, the parts of Claude and the Codex date parts (4/2/2 digits, exactly one file ending in `-<id>.jsonl`). Below the side folder and `memory/` only files and folders are accepted, and the refusal of a missing account folder also comes before any write.
- The projects folder is encoded from the real path of this host's `<root>/w/<workspace_id>`. The transcript and the Codex file are written with `create_new` (no link is followed) and then renamed over the old one. A failed copy is removed. `memory/` uses `Conflict::Beside`. The journal folder gets mode 0700 and its files 0600.
- A chat of any other entry, or one with no agent files, has its `native_session_id` cleared. Its notice is written only when the journal does not already end with one, so a second run writes no second notice. A chat whose session travelled gets nothing written to its journal (`e807b_rows_rebuilt_same_last_seq` passes). `read_rows` reads at most `MAX + 1` bytes, and any failure is `DAMAGED` with the cause in the log.
- A second run gives the same files: the journals and `memory/` were moved and are no longer in the package, the transcripts are copied again with the same bytes, and the notice is skipped. The 5 unit tests the card asks for are there, and each one would fail without its rule.

## Findings

1. **Major. A hostile package can overwrite or shadow the Codex session file of a chat in another workspace.**
   - **Where:** `move_chats_in.rs:252-255`, `:293-298` and `:415`.
   - **Evidence:** the target checks only that the Codex file name ends with `-<native_session_id>.jsonl` from `rows.json`. Nothing checks that this ID is not the session of another chat on this host. `<CODEX_HOME>/sessions/` is shared by every chat of the account in every workspace, so 8.4 "the folder under the account is the target's own" does not keep chats apart.
   - **How it can be used:** a source that once held a chat of this host knows its session ID and the file name (it moved the chat out, or received it at a send back). It sends a Codex chat with that ID:
     - at the same `yyyy/mm/dd/<name>`, `replace_file` overwrites the other chat's rollout;
     - at an earlier date, a second file with that ID appears, and `find_codex_session` (`accounts.rs:318-340`) returns the oldest match.

     Either way, the other chat resumes a forged history. That is "write an agent file elsewhere" (section 11). The same thing works for Claude, but only inside this workspace's projects folder: at a send back, the old copy's transcript of a chat that the source deleted gets replaced.
   - **Smallest fix:** in `place_chats`, before `check` returns, refuse with `DAMAGED` any `claude` or `codex` row whose `native_session_id` is non-empty and equals the `native_session_id` of a store chat whose `chat_id` is not in `rows.chats`. That is one store read. Or the lead adds the same rule to 7.8 step 2 (card E809a). Tell the lead either way, because 7.8 step 2 does not list it.

2. **Major (builder's note 1). Yes: the publish through `chats_for_snapshot` can make every client miss a new chat.**
   - **Where:** `move_chats_in.rs:122-134` and `chats.rs:1246-1256`.
   - **Evidence:** `chats_for_snapshot` locks every chat of the host and sets `published = st.chat()` on each one, but `place_chats` puts only its own chats on the stream.
   - **The race:** `create_chat` does `add_chat(state)` and then `chat.state.lock().await; publish_chat(&mut st)` (`chats.rs:2773-2775`). If step 12 runs on another thread and locks the new chat in that gap, `published` is set first. Then `publish_chat` sees no change (`chats.rs:1232`) and returns early. The new chat is not in the snapshot and no `chat_upserted` is sent. Every client (phone, second Mac, any later subscriber) misses it until one of its listed fields changes.
   - **No loss for chats that already exist:** every other change of a listed field is published under the same hold of the lock.
   - **Side effect:** step 12 also waits on the lock of every busy chat on the host.
   - **Smallest fix (the lead, `chats/start.rs` belongs to S8):** `load_one_chat` publishes the chat it added: `let chat = self.add_chat(state)?; self.publish_chat(&mut chat.state.lock().await);`. Then `place_chats` drops its loop at :119-134. The builder cannot call `publish_chat` from its own file.

3. **Minor (builder's note 4). Two chats of one account make two identical `.pitwall-kept-<n>` copies of `memory/` at a send back.**
   - **Where:** `move_chats_in.rs:409`.
   - **Evidence:** every Claude chat of the workspace carries the same `memory/`, because the source reads it once per chat from one projects folder. When it differs from the target's copy, each chat's `move_into(…, Beside)` compares only with `MEMORY.md`, not with `-kept-1`, and so makes `-kept-1`, `-kept-2` and so on. That is one copy per chat, and more at each send back. Nothing is lost.
   - **Smallest fix:** place `memory/` only for the first chat in `rows.chats` with that projects folder. Leave the others in the package, where step 14 removes them. This stays the same on a second run, because the choice goes by the order of the rows, not by what is still in the package.

4. **Minor (builder's note 2). The text for a missing account folder is invented.**
   - **Where:** `move_chats_in.rs:36-39` and `:313-320`.
   - **Evidence:** the contract has no text for a missing account folder at step 12. The builder's text also does not name the account, so the owner does not know which account to log in to.
   - **Failing is right:** the error comes before any write, and after a login a resend goes on. The contract already has a text for this case: the `ACCOUNT` lack of 7.7, as `move_in.rs:862` builds it ("The account <x> of <agent> has no folder on <host>: …").
   - **Smallest fix:** use that text with the account and the agent, or ask the lead. Rule 7 says to invent none.

5. **Minor. The store row of a chat is not checked against the workspace before it is cleared and loaded.**
   - **Where:** `move_chats_in.rs:109-116`.
   - **Evidence:** `check` compares `rows.json` with the workspace, but the row read from the store is used as it is. `add_chat` replaces any chat that is already in the engine (`chats.rs:1161-1165`).
   - **Why it matters:** if step 2 (E809a) ever lets through a `chat_id` of another workspace, step 12 clears that chat's session and replaces it in the engine while its process may be running.
   - **Smallest fix:** `if row.workspace_id != workspace.workspace_id { return Err(damaged(...)) }` after the read.

6. **Minor. A resend that runs step 12 again in the same engine loads the chats of the first run a second time.**
   - **Where:** `move_chats_in.rs:116` and `:452`.
   - **Evidence:** this happens after a failure in the middle of step 12. `load_one_chat` replaces the `Chat` object, so a `session:` subscriber of the first run waits forever on the old broadcast. `new_session_notice` also opens the journal of a chat that is already loaded, and `journal.rs:23-25` says one process opens it one time.
   - **Smallest fix (the lead):** `load_one_chat` returns early when the chat is already in the engine for this workspace.

7. **Minor. The open made for the notice hides a torn tail from the open of `load_one_chat`.**
   - **Where:** `move_chats_in.rs:452`, against `chats/start.rs:269-281`.
   - **Evidence:** `Journal::open` in `new_session_notice` cuts the torn tail first, so the load sees `cut_at_open() == 0`. When the torn record held exactly one event, the notice takes its place in the count (`read.seq == last_seq`). `cuts` does not grow, and a client that resumes reads another event under the same `seq`.
   - **Why minor:** only a broken or hostile journal has a torn tail, and the card allowed this order.
   - **Smallest fix:** when `journal.cut_at_open() > 0` in `new_session_notice`, return that fact and add 1 to `row.cuts` before `load_one_chat`.

8. **Minor. Some rules have no test.**
   - **Where:** the `tests` module of `move_chats_in.rs`.
   - **What is missing:** a link under `claude/<chat_id>/`, in the side folder, in `memory/` or under `codex/` is refused (section 11, "no link travels"); the journal has mode 0700 and its files 0600; a missing account folder writes nothing.
   - **Smallest fix:** one `symlink` case in `e807b_transcript_with_another_name` and one mode assertion in `e807b_place_twice_same_files_one_notice`.

9. **Minor. The doc comment is not accurate.**
   - **Where:** `move_chats_in.rs:95-97`.
   - **Evidence:** it says "the agent files are copied, so the package keeps them until step 14". But `memory/` and the journals are moved (`move_into`). A second run is still safe, because a moved part is no longer needed.
   - **Smallest fix:** say "the transcript, the side folder and the Codex file are copied; the journal and `memory/` are moved".

## The builder's notes

1. **The publish:** see finding 2. It is a real but narrow race with `create_chat`. The fix belongs in `load_one_chat`.
2. **The invented text:** see finding 4. Use the 7.7 `ACCOUNT` text.
3. **`..` and `provider:` refused as damaged: correct, nothing to change.**
   - `..` cannot pass 7.7 step 2, which refuses `.` and `..` in `needs`. 7.8 step 2 also requires every (agent, account) of a row to be in `needs`.
   - A `provider:` account exists only for an added Codex entry (CONTRACTS-5.md 13.1, 8.5). Such a chat never carries files, and the source's `codex_folder` gives `None` for `provider:` too (E807a check, finding 1).
   - The target calls `codex_folder`, so if the lead fixes `provider:` there, both sides change together.
4. **Two kept copies:** confirmed. It means clutter, never a loss. See finding 3.

Counts: 0 blocker, 2 major (1, 2), 7 minor (3 to 9).
