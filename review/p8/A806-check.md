# A806 check (commit 31326fd7)

Read only. Nothing was built or run. I checked the work against CONTRACTS-8.md sections 3.4, 7.1, 7.3, 7.9, 7.12 and 9, against `tasks/A806.md` and against `AGENTS.md`.

Counts: 0 blocker, 1 major, 5 minor.

## Findings

1. **major**: `apple/MacApp/Sources/PitwallMacUI/AppModel.swift:2605-2619` (`moveEnds`). A source `MOVING` row that this app did not run shows "Moving" with no button.
   - Evidence: CONTRACTS-8.md 7.3 step 1, as it reads now (lead, 17 Nov, from S8b): "`Workspace.moved_to_host_id` is set to `target_host_id` here (so another app can "Go on" to the right host, 7.1)". The engine does this at `engine/work/src/move_out.rs:415`. Section 9 says: "Another app (or the same after a restart) shows "Moving" with "Go on" and "Cancel the move" when both hosts are connected." `moveEnds` never reads `movedToHostID`. Only a run in `moveRuns`, which lives in memory, or a target row (`.moveIn`) gives the ends. So after a restart the source stays stuck in `MOVING` with no way out in the app, and this includes the case where "Try again" finished the target while the source was offline. The trap of the card ("the protocol has no field for it") is older than 7.3 and is wrong now. AGENTS.md says the contract wins over the card. The builder followed the card, so the fault is the card's, not the builder's.
   - Smallest fix: in `moveEnds`, before the `.moveIn` guard, add:
     ```swift
     // A source names its target from the prepare on (7.3 step 1).
     if workspace.step == .moveOut, let there = moveHosts.record(forHostID: workspace.movedToHostID), there.id != hostID,
         let here = moveEnd(hostID), let to = moveEnd(there.id)
     { return (here, to) }
     ```
   - With this, `moveBar` gets `bothConnected`. "Go on" then runs `MoveRunner.goOn` with `targetHostID` = `moved_to_host_id`: the source answers its prepared manifest again, and the target answers its state first (7.7 step 1). "Cancel the move" runs `MoveRunner.cancel`, which cancels the target first.
   - The organization and the project are empty for a run that this app does not know. That is harmless for a target that opened the move. A target that never opened it may answer a lack, which shows as a notice.
   - Also fix the doc comment at lines 2605-2608.
   - Tests: in `A806ExtraTests.swift:423`, keep the case with an empty `moved_to_host_id` (no button). Add a case with `moved_to_host_id = "host-local"`: it shows Go on and Cancel, and Go on sends `move_out_prepare` with `target_host_id` "host-local", then `move_in_begin` to the Local engine.

2. **minor**: `AppModel.swift:2707-2722` (`finishAgain`) and `AppModel.swift:2621-2633` (`moveBar`). Some move actions do not go through the one-move rule.
   - Evidence: "Try again" sends `move_in_finish` straight on the connection, not through `MoveRunner`. So it is not in `running`, there is no busy check, and the bar keeps "Try again" on while the command is out: a second click sends a second `move_in_finish`. Also, the bar offers Go on, Cancel and Try again for another workspace while a move runs here. Go on then only gets `.busy` as a notice. Section 9 says one move at a time.
   - Smallest fix: keep a `Set<String>` of the workspace IDs whose "Try again" is out, and return early when the ID is in it. Pass `bothConnected: both && moveRunning == nil` to `MoveBarModel.make`.

3. **minor**: `AppModel.swift:2584-2603` (`watchMoveRun`). It polls `MoveRunner.running` every 250 ms.
   - Evidence: the 250 ms is a number that the code makes up (AGENTS.md rule 8). The bar lags by up to 250 ms. The loop also keeps `self` strong during each sleep. It ends at `stopping` or at the end of the run, so it is not a leak. I found no retain cycle in the wiring: every stored closure takes `[weak self]`, and the menu items keep their targets in `representedObject`. The `Task`s of Go on, Cancel and Remove hold the model only until a host answers. The polling is the only way to see a run end after its sheet is closed without changing A804, so it is acceptable.
   - Smallest fix: name the interval as a private constant, with one line that says why.

4. **minor**: `WorkController.swift` and `AppModel.swift`. A selected `MOVING` or `MOVED` workspace still offers chats, terminals and new chats.
   - Evidence: `WorkspaceMoveRows.isReadOnly` (`WorkspaceListView.swift:493`) is never used. The card says "the app greys what it can" (7.12) and gives this card that part of WorkController. The engine refuses with the fixed texts, so this is safe, but the card asked for it. ARCHIVING has no greying either, so there is no model to copy.
   - Smallest fix: where the window offers a new chat, a new terminal or the composer, turn them off when `WorkspaceMoveRows.isReadOnly(selected.workspace)`. If that needs `ChatController.swift`, report it to the lead as the card says.

5. **minor**: `WorkController.swift:126-131` (`selected`). Picking a host chip alone can switch the window to the other copy of the selected workspace.
   - Evidence: `selected` now looks at `pickedHostID` first. `selectHost` (line 337) changes only `pickedHostID`. So an owner working in a READY workspace on host B who picks the chip of host A, only to browse its list, gets the window switched to the read-only MOVED old copy on A: the header, the chats and the terminals all change. The list highlights the same ID, so the result is consistent, but it surprises the owner. This change also touches the selection of every workspace, which is wider than the WorkController scope of the card.
   - Smallest fix: let the lead decide. Either keep it (and write it down), or prefer the host of the last pick of a row (`show`, `railClick`, `.select`) over a chip pick.

6. **minor**: `A806ExtraTests.swift`. Two rules have no test.
   - No test checks that "Cancel the move" from the bar cancels the target first (7.9).
   - No test covers Go on from the bar of a source row. Go on is reached only through Try again.
   - The test at line 423 asserts the rule of finding 1 that is now wrong.

## Checked, no finding

- **A host without `move` (3.4)**: `host.features` is set at each `welcome`. `WorkspaceMoveMenu.items` (A805) checks `hasMove` on both the source and the target. The test at line 312 covers a source without `move`.
- **Take offline**: the target is the `isLocal` record. `moveHosts` takes its host ID from `welcomeHostID`, because `firstWelcome` stores none for the Local engine. The test at line 331 shows the sheet as build-box to "This Mac", with the check-only begin sent to the Local engine.
- **Send back**: it targets the record whose host ID (`firstHostID`, patched for the Local engine) equals `came_from_host_id`.
- **Two moves at once**: there is one `MoveRunner` and one `MoveController`, made in `init`. The runner throws `.busy`. The menu turns off through `aMoveRuns`, and `openMove` refuses while a sheet is open. Only the gaps of finding 2 remain.
- **The `WatchedMoveHost` wrapper**: each call passes its arguments and the host's answer or error through unchanged, in the same order, and it never copies the chunk bytes. It drops nothing and changes no frame. It adds one hop to the main actor after the prepare, after the begin that is not check-only, and after each `move_written`. That only delays, and `render` runs at most once per whole percent. The bar shows the bytes after the sheet is hidden, and the test at line 355 covers it ("40 percent").
- **A workspace on two hosts (MOVED here, READY there)**: the row line, the MOVED menu ("Show on", "Remove the old copy…" with `even_if_changed` on the second try) and the end of a move (`showWorkspace` on the target) are right.
- **Files changed**: only the three files the card allows. In `WorkController`, the changes are `renderBar`, `sections` and `selected` (see finding 5).
- **Forbidden code**: there is no force unwrap, no `try!`, no `@unchecked Sendable` and no `nonisolated(unsafe)` in the diff. No `notBuilt("A806")` is left.
- **Logs**: the move log goes through `NSLog`. It holds runner lines only, with no bytes and no token.
