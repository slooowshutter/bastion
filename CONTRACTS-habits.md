# Read-only project habits

## 1. Scope

A habit on one Mac makes a weekly report from that engine’s own activity records for one project. The owner chooses a machine, project and name and can keep a short plain-text note about what to review. The note is for the owner. It is never executed, parsed as instructions, added to a prompt or sent to an agent. The report always measures the same facts. No external service, file scan, repository operation, workspace creation, credentials, background agent or shell. Only a paired app or the local app can see or change habits. Nothing is created by default.

## 2. Protocol

Protocol 2 app-only commands on the normal lane. IDs and nonempty revisions follow CONTRACTS.md §3. Only a book that has never been saved uses the empty revision.

* ListHabits (383) returns the full HabitBook (237). No stored response or broadcast. A missing book is empty. Expose a read time, `checked_ms`, from the engine clock to let clients display pending runs without using the phone's clock for decisions.
* ChangeHabit (384) is stored. Compare `expected_revision` exactly inside the engine's store lock. A successful command returns Done. Refresh from the same host after success. No blind retries. Each mutation, including a scheduled update, replaces the revision with a new UUID. Unknown or invalid inputs are refused. Never replace a newer snapshot or let an old view silently update a different row.
* Create carries a new habit ID, project ID, exact project creation time, exact current project name, habit name and note. Require a real non-Chief project. Validate the project against the current store, without a workspace read from disk. Trim name and note, reject controls and bidi overrides, empty names and invalid IDs. Respect NAME_MAX_CHARS for names and IDEA_TEXT_MAX_BYTES for the optional note. Capture project identity permanently. The book is newest added first.
* Pause, resume, run now and remove name only one habit by ID. Paused habits never run on the clock. Manual runs work while paused and do not move the clock. Removal deletes the whole habit including its recorded totals. Only removal and pause are offered if the project is no longer available. No reattachment by name. A rename of the same project does not transfer ownership.
* Skip/restore carries the exact upcoming UTC timestamp. Only one of the next HABIT_UPCOMING slots on an enabled habit. Skipping two separate dates keeps both skipped. Refuse a past or replaced target. Forget skips on pause. Resume always starts with the first future slot.

## 3. Report

Store::habit_report(project_id, project_created_ms, from_ms, to_ms) returns a HabitRun for [from_ms,to_ms) on the same host. Verify that the exact project still exists and is not Chief. Count all currently retained workspaces of that project in Ready or Archived state. Exclude moved copies. Each report includes the following counts.
* distinct chats with a usage row and distinct (chat_id,turn_id) with a usage row during the interval. A turn with at least one failed model row counts as one failed turn, never more.
* all ended tool calls and the subset whose status is failed, by the chat’s workspace as in CONTRACTS-6 §10.1.

Use only retained records. Join usage rows to their recorded workspace, calls to the current chat’s workspace. Exclude data before that workspace was created. Count the same workspace only once. Never expose a chat name or ID, event text, prompt, source path, argument, result or account in a report. A report can be empty. It is not a CI or security scan.

## 4. Clock and storage

* The clock uses a fixed UTC Monday at 06:00, matching the weekly template. Display the time zone explicitly. The first run after creation or resume is strictly in the future. Clock reports cover the preceding HABIT_WEEK_MS ending at that slot. Manual reports cover that period ending at the engine's read time. Save execution time separately from the end of the period.
* Wake on engine start and at most once per HABIT_CHECK_EVERY while enabled, including after clock changes. No repeated scans of user projects. Handle the most recent due slot after a gap. Do not replay old weeks. A skipped due slot advances the clock without a report. An unavailable or replaced project pauses at its due check. Advance the clock, insert the report and replace the revision together under one store lock. Keep last_slot_ms, initially zero, through pauses and history eviction. Save the most recent processed automatic slot, including skips. Never move the clock backwards on a rollback or execute the same automatic slot twice. Keep HABIT_HISTORY runs per habit, most recent execution first.
* Use a single private `engine` value `habits.v1`, standard padded Base64 of the canonical HabitBook protobuf, with checked_ms zero on disk. A successful list supplies checked_ms in the response only. Reject corrupted, unknown, noncanonical or oversized books without overwriting them. Enforce HABIT_MAX and IDEA_LIST_BYTES including future history space, and the per-field budgets in §2. Use the existing blocking store worker. This board holds no file paths or credentials. Errors and logs never include names, notes or raw bytes.
