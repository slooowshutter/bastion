# Check of card A804 (commit 89fb208b; lead fix beee43fd)

Counts: 0 blocker, 4 major, 12 minor.

Scope respected: the commit changes only `Review/MoveSheet.swift`, `Review/MoveController.swift` and the new `A804ExtraTests.swift`. The 10 acceptance tests are unchanged. No `notBuilt("A804")` is left. Only `notBuilt` bodies were removed: every public name, signature and doc comment of the skeleton is kept. No force unwrap, `try!`, `@unchecked Sendable` or `nonisolated(unsafe)`. The four `fatalError` calls are in `unavailable init?(coder:)`, as in `ArchiveSheet`. Nothing was built or run (as asked). Pictures read: a804-move, -lack, -carrying, -done and -failed; also -stays-open and -project, and a30a-archive and `design/reference/SHEET.md` for comparison.

## Findings

1. **major**: `MoveController.swift:272-289` (`stopped`), `:131-136` (`send(.cancel)`); `MoveSheet.swift:451-465` (`buttonStates`). After `move_out_prepare` has answered, an error or a lack leaves the source in `MOVING`, and the sheet gives no way to cancel it.
   - Evidence: a host error, or a cut while the bytes are carried, sets `.failed`, and the only button is "Close". `MoveRunnerError.lacks` thrown at runner step 4 (full `move_in_begin`; one way this happens: a checked shared folder that the check-only head did not count) sets `.ready`. Its button reads "Cancel" but only runs `close()`, because `phase != .moving`. In both cases the source is prepared: its chats are stopped and its terminals are closed. A new check cannot run either, because `preview_move` is refused in `MOVING` (7.12): a pick or "Move" ends with `this workspace is moving`. Section 9 and 7.9 offer Cancel until `move_in_finish` reaches step 5. The problem line also never says that the workspace is now moving. `a804_aRefusalOfAHostShowsInTheSheet` freezes this state as correct (a refusal at `move_in_begin`, after the prepare, followed by "Close" only).
   - Smallest fix: keep the move ID from the last `MoveProgress` (it is not empty once the prepare answered). After a later error or lack, keep `progress`, show "Cancel the move" (`runner.cancel` with that ID, as in `cancelMove`) next to "Close", and add to the problem line: "<name> stays in Moving until you cancel the move or go on from its row." Add a test: refusal after the prepare, then Cancel, then the log reads `target move_cancel, source move_cancel`.

2. **major**: `MoveSheet.swift:119`; `MoveController.swift:188-195`, `:280-282`. Terminals are shown by their ID.
   - Evidence: `live_terminals` holds terminal IDs (engine test `e806a_move_out.rs:197` asserts `vec![terminal.terminal_id]`). `ArchiveController.swift:122` maps them through `terminalTitle`; the move controller does not, so the sheet would read "Terminal 0193…-…: closed". The extra tests hide this with `liveTerminals = ["dev server"]` (`A804ExtraTests.swift:56`). Related problems: a chat whose ID is not in `WorkState` falls back to its raw ID (`?? id`, where the archive uses "" → "New chat"); and the queued chats from `MoveRunnerError.queued` (`:280-282`) are never mapped to titles, so that path shows IDs. `WorkState` has no terminals, and AGENTS.md allows private items only, so the builder could not add a hook. That gap should have been reported as "Not sure".
   - Smallest fix: the lead adds `terminalTitle` to `MoveController`, as `ArchiveController` has it, and A806 wires it. Until then, inside the card: "1 terminal: closed" / "<n> terminals: closed" with no IDs. Run the queued IDs of `.queued` through the same `titles()` as `apply`, and fall back to "New chat". Use real IDs in the fixtures, so the mapping gets tested.

3. **major**: `MoveSheet.swift:457-459`; `MoveController.swift:142-150`. The sheet cannot be left while a move runs.
   - Evidence: in `.moving` the buttons are a disabled "Moving…" and "Cancel the move". From `.finishing` on (`.finishingSource`, `.cancelling` too) Cancel is hidden, so no button is enabled at all. The clone of step 3 can last up to `CLONE_TIMEOUT`, and carrying GBs over SSH can take many minutes. The sheet covers the window for that whole time. `close()` is written for this case ("A move that runs goes on; its row shows the bar (card A805)"), and section 9 places the bar of a `MOVING` workspace in its row, but no control sends `.close` during the move.
   - Smallest fix: in `.moving`, show "Hide" (style `.normal`, it sends `.close`) to the left of "Cancel the move", and keep it while Cancel is hidden. Add a test: Hide during carrying, then the move ends `.moved`, and `showWorkspace` is called once.

4. **major (look)**: `MoveSheet.swift:683-686`; pictures a804-move, -lack, -carrying, -failed, -project. With the stays folded, the next section is 4 pt under "Stays in the old copy on home-mac", against 12 pt everywhere else.
   - Evidence: `y -= gap - Theme.Sheet.labelGap` runs whenever the head shows, not only when the list is open. In every main picture, "Chat Tie-break rule: stopped now / Terminal dev server: closed" sits under the folded head as if it were its content. That reads as "the chat and the terminal stay in the old copy". In a804-stays-open the open list gets the correct 12 pt after it.
   - Smallest fix: move that line inside `if !staysScroll.isHidden` (before `place(staysScroll…)`).

5. **minor (builder's words)**: `MoveSheet.swift:809`, `:91`; a804-move. "9 GB · 200000 files · too large to move".
   - Evidence: `too_large` means more files than one pack holds (`MOVE_PACK_ENTRIES_MAX` = 200,000, proto: "More files than one pack holds"), and the walk stops counting at that cap. So "too large" points at the size, which is not the reason; "200000" is a lower bound, and it has no separator.
   - Smallest fix: for a `too_large` row, "<bytes>+ · more than 200,000 files · too many files to move". Format counts with `.formatted()`. "1 file" (instead of the doc comment's "<files> files") is correct English and matches "1 chat" in the archive sheet: keep it.

6. **minor (builder's note, first check)**: `MoveController.swift:82-98`, `:333-353`. Calling `previewMove` before the first check is sound. The head is needed for the organization of 8.2, and `PreviewedSource` makes the runner reuse that preview, so one `preview_move` and one check-only `move_in_begin` go out per open. The doc comment of `open` still holds.
   - Evidence of the nit: the runner logs "source preview_move" and its answer for a call that the wrapper answers from memory. One log line says a command was sent when it was not.
   - Smallest fix: none needed. Optionally add a comment at `PreviewedSource` saying that its first log line is not a sent command.

7. **minor (builder's note, signal 11)**: `A804ExtraTests.swift:333`, `:394`. The diagnosis is right: a window made in code has `isReleasedWhenClosed = true`, so `window.close()` under ARC releases it twice. That happens in the acceptance test `a804_theSheetFollowsTheModel` (`defer { window.close() }`). The lead's `host()` fix covers every caller, so the builder's two `window.isReleasedWhenClosed = false` lines are now redundant.
   - Smallest fix: remove them.

8. **minor (tests)**: `A804ExtraTests.swift:275-278`. `a804_anOlderCheckAnswerChangesNothing` can pass without the old answer ever reaching `apply`: it waits only for the target to return, then 50 `Task.yield()`s. Also `:420-421`: `var preview` is written but never read (a compiler warning), so "every section" has no queued chat anyway. No test picks an organization before Move (the plan's organization is always the default).
   - Smallest fix: wait until the `open` task ended (for example a counter of `apply`/`fail` calls behind `@testable`), then assert. Delete the two dead lines. Pick `org-work` with `willClone` in the plan test.

9. **minor (a11y)**: `MoveSheet.swift:300-303`, `:542-554`, `:748-767`, `:856-858`, `:800-809`.
   - Evidence: the two pop-ups have no accessibility label, so VoiceOver reads "Choose its project, pop up button" without "Project on build-box". The bar is a plain `NSView` with no role or value. The stays head has no expanded or collapsed state (`accessibilityDescription: nil`). A dimmed box reads "assets, checkbox, dimmed" without "too many files to move". Lack fields are added to the document after the pickers (`:550`), so VoiceOver reads the picker before the lack that explains it.
   - Smallest fix: `menu.setAccessibilityLabel(label.stringValue)`; on `MoveBar`, `setAccessibilityElement(true)`, `setAccessibilityRole(.progressIndicator)` and the value as the fraction; `staysButton.setAccessibilityExpanded(staysOpen)`; `checkbox.setAccessibilityHelp(detail)`; insert the lack fields before `organizationLabel` (`addSubview(_:positioned:.below,relativeTo:)`).

10. **minor (look)**: a804-stays-open; `MoveSheet.swift:690-692`. Exactly 5 rows fill the open list and the overlay scroller is hidden, so nothing shows that 61 entries are there. The folded head gives no count or size either. The stays rows are 28 high (borrowed `Theme.Usage.tableRowHeight`) with no lines between them, while the shared box has rows of 32 with lines between them.
    - Smallest fix: "Stays in the old copy on home-mac · <n> entries, <bytes>" in the head (count the "…" entry as `count`), and a list height of 5.5 rows; or use `Theme.Sheet.rowHeight` and the same 1 pt lines as the shared box.

11. **minor (look)**: a804-done, a804-failed; `MoveSheet.swift:408-412`, `:286`. In `.failed` the heading still asks "Move tie-break to build-box?", with no Move button. In `.done` the heading "Moved tie-break to build-box" is followed by the line "Moved. …" (says "Moved" twice), on a 620-high sheet with one line and about 450 pt of empty space. During a re-check after a pick, the pinned line reads "Looking at the files…", but it is the target that is being checked.
    - Smallest fix: failed heading "The move of tie-break stopped"; done heading "tie-break is on build-box"; while `check != nil`, the pinned line "Checking build-box…".

12. **minor (text)**: `MoveSheet.swift:133-137`. "…The agent does not remember the turns above." This is the chat notice of 8.5 copied into a sheet, where nothing is "above".
    - Smallest fix: "<titles>: the agent starts a new session on build-box and does not remember the earlier turns. Their history stays in the chat."

13. **minor**: `MoveSheet.swift:375`. The problem line stops at 3 lines with `.byWordWrapping`, so a longer host text is cut with no "…" (the archive sheet cuts with "…").
    - Smallest fix: `problemField.cell?.truncatesLastVisibleLine = true`.

14. **minor (not proven)**: `MoveSheet.swift:805-807`. The path of a shared folder is an `attributedTitle` with no paragraph style, so the `.byTruncatingMiddle` set on the button may not apply to it. No picture has a long path, and `cutLabels` skips buttons.
    - Smallest fix: add a paragraph style with `.byTruncatingMiddle` (as `staysLine` does), plus a picture with a 120-character path.

15. **minor**: `MoveController.swift:96`, `:318-327`. A failed check shows the host text bare and in lower case (for example `this workspace is moving`). The archive frames it: "The files could not be looked at: <text>. Close this, and try again after." Also `:291-292`: "Cancel the move" with the source not connected shows `.failed` while the run goes on, and the runner is never told to stop.
    - Smallest fix: frame the check error the same way. In `cancelMove`, send `runner.cancel` even with no source, or keep `.moving` and show the text only.

16. **minor (doc comment vs view)**: `MoveSheet.swift:258-259` says "'Cancel' always (its action decides)". The view hides Cancel from `.finishing` on. Hiding it is right for 7.9 (an enabled Cancel that does nothing would be worse), and the builder may not edit the doc comment.
    - Smallest fix: the lead changes the doc comment to "'Cancel' while `canCancel`, or before 'Move'".

## Checked, no finding

- **Shared folders off by default**: `checkedShared` starts empty. `apply` drops checks of folders that left the list. A `too_large` row is disabled in the view and refused in `send(.toggleShared)`.
- **Move off**: `canMove` requires `.ready`, `MoveCheck.canMove` (no lack, no queued chat), and an organization whenever the picker shows. Every new check sets `.looking` first, so Move is off while one is on its way. Toggling a box does not need a new check.
- **No Cancel after `move_in_finish`**: `canCancel` is false for `.finishing`, `.finishingSource` and `.cancelling`. It comes back only when the runner shows `.carrying` again after a "damaged" answer (7.8 step 1, before step 5), which 7.9 allows. Cancel goes through `MoveRunner.cancel` (target first); `a804_cancelDuringTheMoveAsksTheTargetFirst` checks the order.
- **Texts of the contract**: "Stays in the old copy on <source>", "stopped now", "closed", and "Moved. The old copy stays on <source> until you remove it." are exact. The lack texts are shown as the host gave them, in plain `NSTextField`s and menu items (never Markdown or links). The `PROJECT` picker compares the fixed start of the text, with the comment that the card asks for.
- **Pickers (8.2, 7.7)**: the default organization is the same ID, else the same name without case, else none. The picker shows for `will_clone` or the lack `ORGANIZATION`. Projects are filtered to kind `GIT`. A pick sends a new check, and an older answer is dropped (`checks`/`session` counters).
- **Chunks never pass the controller**: only `MoveProgress` reaches it, in order, through an `AsyncStream`.
- **Colors and fonts**: `Theme.Sheet` sizes, `surface`, the title at 15 semibold, body at 13. Stops are in `amber` as in the archive, lacks in `del`, done in `add`, the bar in `blue`. The buttons copy `ArchiveSheetButton`. Buttons are right-aligned with `buttonGap`. Nothing overlaps or is cut in the pictures read.
