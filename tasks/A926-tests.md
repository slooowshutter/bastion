# A926: part 8's tests on the dock

Card A926 moves the two test files of part 8 that still built design 15's window to the dock window, as card A920 moved design 15's tests (`tasks/A920-tests.md`). Every function is **M**, moved: it proves a behavior that the dock window has. Only how it builds its window and where it finds its views changed; every assertion of behavior stays as it was. None is retired.

How the moved tests build their window:

- The bench makes its `AppModel` with `dock: dockHost()` (`A920Support.swift`), as `a911_` and `a917_` do, in place of an `AppModel` with no `dock:`; the line `_ = host(app.shell, size: Theme.Metric.referenceSize)` goes (the dock host has its window).
- Views are found in the dock window's title bar and dock, laid out (`bench.window`, which is `dock.rootView`), in place of `app.shell`: the move sheet and the old copy sheet are over it (`DockAppHost.setSheet`), the bar of a workspace in `MOVING` is at the foot of the tab Workspaces.
- `app.shell.model` is `app.host.model` (the dock host's model).
- A806b: the sheet "Add a machine" is the `AddMachineSheet` of a `SheetOverlay` among the subviews of `dock.rootView` (`bench.sheets`), in place of the subviews of `app.shell`.

Counts: 15 moved (8 of A806, 7 of A806b), 0 retired, 0 kept.

## A806ExtraTests.swift

- M `a806_welcomeFeaturesReachMoveHosts`: `Welcome.features` reach `MoveHosts`; a host with no `move` gets no move item, and the chip's menu has "Add a machine…". `chipMenu` checks the header's host on `app.host.model`.
- M `a806_takeOfflineOpensTheSheetWithTheLocalEngine`: "Take offline" opens the move sheet from build-box to This Mac over the dock window, checks both hosts, and "Cancel" takes it away (`MoveSheetID.heading` in `bench.window`).
- M `a806_theBarOfAMovingWorkspaceShowsTheBytesWhileTheMoveRunsHere`: the bar of a `MOVING` workspace says "Moving to This Mac…" with 40 percent while the move runs here, with no button, and goes at the end (`MoveBarID` in `bench.window`).
- M `a806_aSourceRowWhoseTargetIsNotKnownShowsMovingWithNoButton`: a source row with no known target shows "Moving" with no button, in the bar and in the list's row.
- M `a806_removeTheOldCopyTypesTheNameThenAsksAgainForAChangedCopy`: "Remove the old copy…" types the name, then asks again for a changed copy, and sends `delete_workspace` twice, the second with `even_if_changed` (`OldCopyID` in `bench.window`).
- M `a806_tryAgainSendsMoveInFinishWithANewCommandThenFinishesTheSource`: "Try again" of a target that stopped sends `move_in_finish` as a new command each time, then finishes the source.
- M `a806_afterARestartTheSourceRowGoesOnToItsTarget`: "Go on" of a source row after a restart prepares again and finishes on its target.
- M `a806_cancelTheMoveFromTheBarAsksTheTargetFirst`: "Cancel the move" of the bar cancels the target first, then the source.

## A806bAddMachineWiringTests.swift

- M `a806b_itemOpensTheSheet`: "Add a machine…" of the chip's menu opens one sheet over the dock window (a second pick opens no second one: `bench.sheets.count == 1`), the other sheets wait for it, and "Close" takes it away.
- M `a806b_finishedInstallAddsRecordAndConnects`: an install writes the record and its token, shows the login hint, and the app connects to the new host, which the dock host's model lists (`app.host.model.hosts`).
- M `a806b_updateOfKnownMachineKeepsRecord`: a machine with a record runs `install --update` with no device name, keeps its record and its token, and connects again.
- M `a806b_closedSheetEndsTheTool`: closing the sheet ends the tool's process; nothing is added.
- M `a806b_quitEndsTheTool`: quitting the app ends the tool's process.
- M `a806b_tokenIsInNoLogAndNoPrintedValue`: the token is in no log line, no printed model, no notice and not in the host file.
- M `a806b_noRunStartsAfterTheSheetClosedOrTheAppQuit`: no process starts with no sheet, after the sheet closed, or after the quit.

## The card's own tests (`a926_`, new files)

- `A926PartEightInDockTests.swift`: the title bar's chip and a machine chip of the tab Workspaces hold "Add a machine…" and the move items (`a926_theTitleBarsChipAndAMachineChipHoldAddAMachineAndTheMoveItems`); the command bar's two commands open the same sheets (`a926_theBarsTwoCommandsOpenTheSameSheets`); the `MOVING` and `MOVED` rows in the web's list (`a926_theMovingAndMovedRowsInTheWebsList`); a right click on a `MOVED` row and on a ready row (`a926_aRightClickOnAMovedRowShowsItsTwoItemsWhichDoWhatPartEightsDo`); a selected `MOVED` row shows its chats, read-only (`a926_selectingAMovedRowShowsItsChatsReadOnly`).
- `A926DialogLookTests.swift`: each sheet in the dock window in graphite, cursor and clay at 1512 by 945, its pictures in `/tmp/a926-shots/tests/`, its texts and order as part 8's tests assert them (`a926_theMoveSheetInTheDockWindowInThreeThemes`, `a926_addAMachineInTheDockWindowInThreeThemesPassingAndFailing`, `a926_theOldCopySheetAndTheMovedRowsInThreeThemes`); a dialog grows with what it shows and keeps its top, its header's close button closes it (`a926_theDialogGrowsWithWhatItShowsAndKeepsItsTop`).
- `A926TokenTests.swift`: the token of "Add a machine" is in no view, no log line and no model of these screens, and in the token store (`a926_theTokenOfAddAMachineIsInNoViewNoLogLineAndNoModel`).
