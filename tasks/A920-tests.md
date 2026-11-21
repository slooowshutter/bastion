# A920: the tests of design 15

Card A920 deletes design 15's window. Each test of `apple/MacApp/Tests/PitwallMacUITests/` that built it, or a view only it showed, is listed here, one line each:

- **M** moved: it proves a behavior that the dock window still has. Only how it builds its window and where it finds its views changed; every assertion of behavior stays, but those named "retired" on its line (they checked only a view or a pixel of design 15).
- **R** retired: it proved only a view or a pixel of design 15. Deleted.
- **K** kept: in a file that used design 15, but this function needs no window.

How the moved tests build their window:

- `FixtureDock` (new, `A920Support.swift`, test support): design 15's fixture window (`FixtureWindow`, gone) on the app's dock host (`DockAppHost`, as `AppModel` uses it): the same sample controllers of the work, the chat, the review and the archive, wired as that window wired them. `FixtureDock.chat(...)` is `Fixture.chatWindow(...)`, `FixtureDock.work(...)` is `Fixture.window(...)`. A drawer asked for brings its dock tab forward, as design 15's icon bar opened it; with none asked, the placeholder Search is in front of the review's tabs, as design 15's window opened with no drawer, and the sample terminals are made when they are first asked for, as its Terminal drawer made them.
- `dockHost()` (`A920Support.swift`): the dock window for an `AppModel`, which now takes its dock always.
- `Fixture.dockWindow` (`A905Scene` and the like): the tests of cards A905 to A919, unchanged but where noted.
- Views are found in the dock window's title bar and dock (`DockRootView`) in place of design 15's `FocusShellView`. Design 15's identifiers that the review still sets moved to `ReviewID`: `ShellID.cover` is `ReviewID.editor`, `ShellID.headerRight` is `ReviewID.header`, `ShellID.drawerBody` is `ReviewID.drawerBody`.
- A click on design 15's chat tab, its "+", its rail dot or its icon bar is what that click sent (`ChatTabsAction`, `railClick`, a drawer asked for): the dock sends the same.

Counts: 143 moved, 37 retired, 10 kept (test functions; a test with arguments counts once).

## A02ShellTests.swift (file deleted)
- R `a02_theFourAreasHaveTheSizesOfTheSheet`: only design 15's view (header, rail, icon bar and middle pane).
- R `a02_theHeaderShowsTheTitleAndTheMachine`: only design 15's view (its header); the dock's title bar and host chip: `a910_aClickOnAnotherWorkspaceNamesItAndItsBranchInTheTitleBar`, `a911_theDockOnARealAppShowsTheWorkspaceAndATerminalWithItsPrompt`.
- R `a02_theRailHasOneRowForEachItem`: only design 15's view (the rail).
- R `a02_theIconBarHasTheFourToolsAndTheSearch`: only design 15's view (the icon bar).
- R `a02_theTabBarShowsEachTerminalWithItsMachine`: only design 15's view (its tab bar); a terminal's tab with its machine in the dock: `a08_theShellShowsTheTabsOfTheStores` (moved).
- R `a02_theTerminalSlotHoldsOneViewWithThePaddingsOfTheSheet`: only design 15's view (the terminal slot); the dock's terminal padding: `a916_aTerminalTabsSurfaceHasTheWebsPaddingAndRows`.
- R `a02_theDrawerOpensOverTheMiddlePane`: only design 15's view (the drawer panel).
- R `a02_everyClickBecomesAnAction`: only design 15's view (its buttons and their `ShellAction`s, gone but `selectTab`); a tab used in the dock selects its terminal: `a911_aSecondTerminalIsASecondTabAndClosingATabClosesItsTerminal`.
- R `a02_aNewModelDrawsTheShellAgain`: only design 15's view.
- R `a02_theColorsAreTheColorsOfTheSheet`: only design 15's pixels.
- R `a02_noLabelIsCutOff`: only design 15's view (its labels).
- R `a02_theWindowIsTheWindowOfTheSheet`: only design 15's window; the dock window's: `a905_theWindowHasAClearTitleBarWithItsButtonsOverTheDocksTitleBar`.

## A02ExtraTests.swift (file deleted)
- R `a02_aModelWithNoTabsShowsOnlyTheAddButton`: only design 15's view (its tab bar).
- R `a02_aModelWithNoRailItemsKeepsTheRailButton`: only design 15's view (the rail).
- R `a02_theWindowAtTheMinimumSizeLaysOut`: only design 15's view.
- R `a02_aLongTitleIsCutAndNeverCoversTheChip`: only design 15's view (its header).
- R `a02_theTabsFollowEachOtherWithTheGapOfTheSheet`: only design 15's view (its tab bar).

## A08TabsTests.swift
- M `a08_theShellShowsTheTabsOfTheStores`: the terminal tabs of the stores show their title, machine and status word ("catching up", "paused"); now on the dock window (`DockAppHost`): the tab `term:<id>` has the title, and the machine and status word as its aside (design 15's tooltip "vim on Home Mac" is the dock tab's title and aside).

## A25bPeekTests.swift (file deleted)
- R `a25b_thePeekOfTheReference`: only design 15's view (the peek window).
- R `a25b_everyClickSendsAnActionAndChangesNothing`: only design 15's view (the peek's buttons).
- R `a25b_escapeClosesTheBarOfTheCodeFirstAndThenThePeek`: only design 15's view (the peek's keys).
- R `a25b_theLineOfADiffIsShownOnce`: only design 15's view (the peek); a line of a diff opens its file at that line in the dock: `a915_anAddedLineIsOnTheGreenWashAndAClickOnALineStillOpensTheFileAtItsLine`, `a917_` path 3.
- R `a25b_theStatusAndAFileWithNoLanguage`: only design 15's view (the peek's foot); the editor's foot: `a26c_` tests.
- R `a25b_aLongPathAndManyTabsStayInsideThePanel`: only design 15's view (the peek's tabs).

## A25bExtraTests.swift (file deleted)
- R `a25b_aClickInsideThePanelSendsNoClose`: only design 15's view (the peek).
- R `a25b_theTabCloseSendsOnlyCloseTab`: only design 15's view (the peek's tabs).
- R `a25b_aPathWithNoFolderShowsOnlyItsName`: only design 15's view (the peek's head); the editor's path line: `a916_aFileTabShowsThePathLineAndTheCodeAtTheWebsSize`.
- R `a25b_anInvalidHostColorGivesAMuteDot`: only design 15's view (the peek's foot).

## A31NotifierTests.swift
- M `a31_theBadgeOfTheRail`: the count of the chats that wait for the owner, "99+" above 99, none at 0; design 15's badge view (`UnreadBadgeView`, only its rail used it) went, so the count is checked after the title of the dock's tab Workspaces; the badge's own size, color and roundness were only design 15's view.

## A31ExtraTests.swift
- M `a31_theBadgeReads99At99`: the count reads "99" at 99; now after the title of the dock's tab Workspaces (the badge's size was only design 15's view).

## A09AppModelTests.swift
- M `a09_theAppShowsALiveShellAndSurvivesARestartOfTheEngine`: a live terminal of the Local engine, its keys, paste and copy, a restart and a crash of the engine, a second terminal, a switch and a close; now on `AppModel` with the dock as its window (the model is `app.host.model`; "the view of the selected tab is on the screen" is its dock tab in front).
- M `a09_aLocalEngineThatForgotThisAppGetsANewToken`: a new token for an engine that lost its devices; now on `AppModel` with the dock (`app.host.model`).

## A09ReconnectSizeTests.swift
- M `a09_aViewResizedWhileTheConnectionWasDownGivesItsSizeToTheHost`: the size of a view resized while the engine was frozen reaches the host after the reconnect; now on `AppModel` with the dock (`app.host.model`).

## A09UnreachableHostTests.swift
- M `test_a09_aHostThatDoesNotAnswerGetsANotice`: a host that does not answer gets a notice; `AppModel` now takes its dock window (it built design 15's shell before); no other change.

## A16WiringTests.swift (real engine; the rig builds `AppModel` with the dock as its window, views found in its title bar and dock)
- M `a16_aProjectByItsFolderAWorkspaceAndATerminalInIt`: a project added by its folder, a workspace set up and selected, the model's title, rail and header, a terminal in the workspace with its environment, the terminals of no workspace kept apart. Design 15's rail dot and "+" became what they called (`railClick`, `addTab`, cmd-T). Retired assertions: the list closing after a choice (only design 15's panel; the dock's list stays in its tab, asserted instead).
- M `a16_theSettingsOfAProjectGoToPitwallJson`: the settings sheet writes pitwall.json, a refused value shows its error; the sheet covers the dock window.
- M `a16_aSetupCommandRunsByItselfOnlyAfterTheTick`: a setup command runs by itself only once approved; on the dock.
- M `a16_aCommandThatFailsShowsItsErrorAndLeavesTheSheetOpen`: a refused "Add a project" keeps the sheet with the error; on the dock.
- M `a16_aFailedWorkspaceHasABarAndIsDiscardedAfterTheQuestion`: a failed workspace's bar, "Try again", "Discard" asked inside the window; on the dock. Retired assertions: the bar under design 15's header and its tab bar under the bar (only design 15's view; the dock's bar under the list: `a910_theBarOfAWorkspaceThatIsNotReadySitsUnderTheListAndItsDiscardAsksOverTheWindow`).
- M `a16_aNewLoginOpensItsTerminalAndClosesTheSheet`: an organization renamed, "New login" opens its terminal selected with nothing over it (its dock tab in front), a second one shows the host's error; design 15's rail button and closing list are gone (the dock's list is always open).
- M `a16_theOptionsOfATryOpenAProjectAndAWorkspaceWithATerminal`: `--open-project --new-workspace` opens a project, a workspace and its terminal; on the dock.

## A16FixtureTests.swift (design 15's `Fixture.window` became `FixtureDock.work`: the same sample of part 2 on the dock window)
- K `a16_theSampleDataHasTwoOrganizationsThreeProjectsAndFiveWorkspaces`: needs no window.
- M `a16_theFixtureShowsTheWorkspacesInTheRail`: the sample's model (rail, title, subtitle, host), a failed workspace's bar, "Discard" asked in the middle of the window, a setting-up one's step. Design 15's rail dots became the list's rows (the dock's list is always open, asserted instead of "no panel").
- M `a16_eachPanelOfTheFixtureDraws`: the list with its two host chips and five rows; each sheet over a backdrop that covers the whole window, in its middle, at its size, the window under it dimmed (compared with the same point with no sheet). Retired assertions: the list's frame beside the rail and its surface color (only design 15's view).
- M `a16_thePanelAndTheSheetStayOverAModelChange`: the list and a sheet stay, the sheet over all, when a drawer is asked for (its dock tab comes forward); Cancel closes the sheet; the other host's chip shows its empty list. Retired assertions: design 15's shell rebuilding its views, its drawer and its rail button (only design 15's view).
- M `a16_anErrorOfTheHostShowsInTheOrganizationSheet`: the host's error in the organization sheet, in place, gone after a change; on the dock.

## A907ChatInDockTests.swift
- M `a907_allowOnTheApprovalCardInTheDockDoesWhatItDoesInDesign15`: Allow with no host says "The answer was not sent: no connection to this host" in the dock's chat; design 15's half (the same click in its window, whose text the dock's was compared with) is retired with that window, its text written in the test.

## A908ReviewInDockTests.swift
- M `a908_aClickOnAChangedFileOpensItAsATabWithTheChatsAndClosingTheTabClosesTheEditor`: unchanged but where it finds the editor: its identifier was design 15's `ShellID.cover`, now `ReviewID.editor`.
- M `a908_withNoWorkspaceEachDrawerInFrontSaysSoInItsOwnTab`: unchanged but the identifier of the review's header (`ShellID.headerRight`, now `ReviewID.header`).
- M `a908_thePullRequestOfTheWorkspaceSitsAtTheRightOfTheTitleBar`: unchanged but the identifier of the review's header (`ReviewID.header`).
- R `a908_design15DrawsEachDrawerAsBefore` (3 arguments): only design 15's pixels (picture prints of its drawers).

## A910WorkAndTerminalsInDockTests.swift
- (The other seven tests of this file are kept: their `dock.shell` is the test's own dock work host, not design 15's.)
- R `a910_design15DrawsTheListAndTheTerminalDrawerAsBefore` (2 arguments): only design 15's pixels (picture prints).

## A911DockOnTheEngineTests.swift
- R `a911_theOldInitializerKeepsDesign15sShellAsTheWindow`: only design 15's window (`AppModel` without a dock gave design 15's shell; `AppModel` takes its dock always now).

## A912ChatLookTests.swift
- R `a912_design15sWindowDrawsAsBeforeThisCard`: only design 15's pixels (the digest of its window's picture).

## A914WorkspacesLookTests.swift
- R `a914_withNoStyleDesign15sListDrawsAsBefore` (2 arguments): only design 15's pixels (picture prints of its list).
- K `a914_aRowOnAnotherMachineHasItsChip`: it reads `Fixture.workState()`, which stays; no design 15.

## A915ReviewLookTests.swift
- R `a915_withNoStyleEachDrawerOfDesign15DrawsAsBefore` (3 arguments): only design 15's pixels (picture prints of its drawers).

## A916EditorTerminalLookTests.swift
- R `a916_withNoStyleDesign15DrawsAsBefore` (4 arguments: chat, terminal, peek, editor): only design 15's pixels (picture prints of its window, its terminal drawer, its peek and its editor over the chat).
- M `a916_theTitleBarShowsTheSamplesPRAsAQuietChipAndCreatePRWithoutOne`: unchanged but the identifier of the review's header (`ShellID.headerRight`, now `ReviewID.header`).

## A919DefaultDockTests.swift
- R `a919_theProgramOpensTheDockWindowAndDesign15sOnlyWithFocus`: only design 15's choice (`--focus`); the dock is the only window, which `AppWindow.open` makes: `a919_onARealEngineTheAppsWindowIsTheDock`.
- M `a919_restoreAndDeleteInTheArchivedGroupDoWhatDesign15sDo`: "Restore" and "Delete" of the dock's archived group, with no host: the failure "No connection to this host" under the name, the sheet that asks for the name over the whole window; design 15's half (the same clicks in its window, whose results the dock's were compared with) is retired with that window, its results written in the test.
- M `a919_onARealEngineTheAppsDefaultWindowIsTheDockAndFocusGivesDesign15s`, renamed `a919_onARealEngineTheAppsWindowIsTheDock`: the app's window is the dock, with the workspace, its branch, project and port in the title bar and its row in the list. Retired half: `--focus` gave design 15's window (only design 15's window). The rig makes the app with `AppWindow.open`, as `main.swift` does.
- M `a919_onARealEngineRenameInAChatTabRenamesTheChatInTheTabAndOnTheHost`: unchanged but the rig (`AppWindow.open` in place of `AppWindow(arguments:).open`).
- M `a919_onARealEngineAnArchivedWorkspaceIsInTheArchivedGroupOfTheListAndRestoreBringsItBack`: unchanged but the rig (`AppWindow.open` in place of `AppWindow(arguments:).open`).

## LeadBundleKeysTests.swift
- R `lead_theRailButtonSaysWhatItOpens`: only design 15's view (the button of its rail and its tooltip); the dock's way to the list is the tab titled "Workspaces": `a905_theFixtureGivesItsPanelsInTheDefaultLayout`, and the menu item "Workspaces" (⇧⌘L) of `main.swift`.

## LeadComposerTests.swift (through `A35Bench`, now on the dock)
- M `lead_aRefusedPromptComesBackAboveTheTextTypedSince`: a refused prompt comes back above the text typed since; the composer found in the dock's chat tab.
- M `lead_aPromptAboveTheByteLimitStaysInTheBoxAndIsNotSent`: a prompt above the byte limit stays and is not sent; on the dock.

## LeadEditorReloadTests.swift (through `A35Bench`, now on the dock; the editor is found by `ReviewID.editor`, design 15's `ShellID.cover`)
- M `lead_aLateReloadKeepsWhatTheOwnerTypedAfterTheClick`: on the dock.
- M `lead_aReloadThatASaveOvertookChangesNothing`: on the dock.
- M `lead_aSlowHostGetsOneLookAtTheOpenFileAtATime`: one look at a time at the open file of the editor; on the dock. Retired assertion: the same for a file of design 15's peek (only design 15's view; the dock opens every file in the editor).
- M `lead_noLookAtTheOpenFileWhileTheHostIsAwayAndOneWhenItIsBack`: on the dock.

## A920Support.swift (new, support, no test)
- `dockHost()`, `inDockLook`, `reviewHeader` and `FixtureDock`, as said above.

## A35Support.swift (support, no test)
- `A35Bench` builds design 15's sample on the dock (`FixtureDock.chat`) in place of `Fixture.chatWindow`; its `shell` became `root`, the dock window's title bar and dock. Every test through it is moved by this alone, but where the list says more.

## A35CheckerTests.swift (through `A35Bench`, now on the dock; the editor by `ReviewID.editor`, a drawer's body by `ReviewID.drawerBody`, design 15's `ShellID.cover` and `ShellID.drawerBody`)
- M `a35check_whatTheOwnerTypesWhileASaveIsOnItsWayStays`: through `A35Bench`, on the dock.
- M `a35check_aReloadAfterThePollDoesNotReplaceWhatTheOwnerTypedMeanwhile`: through `A35Bench`, on the dock.
- M `a35check_aGitStreamThatTheHostEndsIsNotAskedAgainInALoop`: through `A35Bench`, on the dock.
- M `a35check_theForceConfirmationCanBeClosedAfterTheWorkspaceChanged`: through `A35Bench`, on the dock.
- M `a35check_pushIsNotOfferedForAProjectWithNoOrigin`: through `A35Bench`, on the dock.
- M `a35check_twoClicksOnRebaseMakeOneChatAndSendOnePrompt`: through `A35Bench`, on the dock.
- M `a35check_twoClicksOnRebaseSendOnePromptToTheChatOnTheScreen`: through `A35Bench`, on the dock.
- M `a35check_aChatMovedByThePillWhileItWaitsAtALimitCanGoOn`: through `A35Bench`, on the dock.
- M `a35check_aForwardWhosePortStoppedListeningCanBeStopped`: through `A35Bench`, on the dock.
- M `a35check_theChecksDrawerWithNoGitHubLoginSaysWhatToDo`: through `A35Bench`, on the dock; the Checks tab brought forward, as design 15's drawer opened.
- M `a35check_theDrawersOfAStreamThatEndedAndOfAFailedWorkspaceHaveAButton`: through `A35Bench`, on the dock; the Checks tab brought forward, as design 15's drawer opened.

## A35WiringTests.swift (through `A35Bench` or `FixtureDock`, now on the dock; the editor by `ReviewID.editor`, the header by `ReviewID.header`; a drawer asked for brings its tab forward, as design 15's icon bar opened it)
- M `a35_theFixtureWindowShowsEachDrawerOfDesign15`: each drawer of the sample shows its files (the tree's rows: the tab is lower than design 15's drawer), changes or checks; the counts and the pull request in the header (the dock's title bar); the count of changed files on Changes (its tab's "3"); the count of the chats that wait (the Workspaces tab's "4"). Retired assertions: design 15's drawer meta line ("fitfight", "3 files", "3 of 4 passed"), the empty line of part 1, the places of the header's parts beside the host chip and the chat tabs, the badge on the icon bar (only design 15's view).
- M `a35_aDrawerKeepsItsBodyWhenTheModelOfTheShellChanges`: a new model keeps the drawer's views and the filter keeps the keyboard; another drawer (the terminal) is another tab, with no body of the review. Retired assertion: the terminal drawer's tab bar (only design 15's view).
- M `a35_aDrawerWithNothingToShowSaysWhatToDo`: no workspace, a plain folder, a workspace being set up, a failed one: each hint and its button (the list's tab comes forward, Files comes forward).
- M `a35_theFilesDrawerListsEveryPageAndAFileOpensInThePeek`: the list of both pages, a folder that opens, a file that opens with one read of the right size, the tree marking it, the poll that asks the revision then reads it again, a second file; the file opens in the editor (its tab with the chats), not in the peek. Retired assertions: the peek over the middle pane, its back button and Escape (only design 15's view).
- M `a35_theEditorSavesWithTheRevisionAndShowsAConflict`: the editor's save, conflict, "Keep mine", "Take theirs", a host's error, the close that asks; the file opens directly in the editor (design 15 opened it through the peek's "Open full"), one read. Retired assertions: the peek gone after "Open full" and the editor in the frame of the chat (only design 15's view; the dock's file tab is in the chats' group, asserted).
- M `a35_theDiffFillsTheHeaderAndTheChangesDrawer`: the counts (in the review's part of the title bar), no diff of a file before Changes shows, the diff of each file, a line of the diff opening its file at that line (in the editor, not the peek), a new diff after a turn that edited; "2 files" and "1 file" are the Changes tab's count.
- M `a35_theGitStreamFillsTheHeaderAndPushOffersForceOnlyWhenOriginMoved`: the stream's pull request, "Behind", the Checks of the stream ("1 of 2 passed" is the tab's "1/2"), push and force; on the dock.
- M `a35_openPRShowsTheSheetAndCreateSendsWhatTheOwnerWrote`: on the dock, views found in its title bar and dock.
- M `a35_rebaseSendsItsFixedPromptToTheChatOnTheScreen`: on the dock, views found in its title bar and dock.
- M `a35_theAccountPickerAsksFirstAndTheLimitLineChangesTheAccountAndStartsAgain`: on the dock, views found in its title bar and dock.
- M `a35_theOrganizationSettingSendsAccountChange`: on the dock, views found in its title bar and dock.
- M `a35_thePortsOfTheHostStreamAreLinksAndAClickForwardsThenOpensTheBrowser`: on the dock, views found in its title bar and dock.
- M `a35_noForwardForAHostWithNoTokenOrForAPortThatIsNotListed`: on the dock, views found in its title bar and dock.
- M `a35_archiveShowsThePreviewAndSendsTheChoicesAndAResendIsANewCommand`: on the dock, views found in its title bar and dock.
- M `a35_theArchivedGroupRestoresAndDeletesAndAnArchiveThatStoppedCanGoOn`: the archived workspaces apart from the list, newest first, with their dates; "Restore" while the host works, its refusal, a second restore as a new command that shows the workspace; "Delete" asking for the name, its refusal and a second command; an archive that stopped, with "Try again". The group's buttons are the archive's actions here (the dock's group sends them, `a919_restoreAndDeleteInTheArchivedGroupDoWhatDesign15sDo`). Retired assertions: design 15's group under its list (its count label, its rows' places at the bottom of the list, "Restoring…", the buttons and the tooltip of its row; the dock's row: `a919_`).
- M `a35_continueOnIsSentOnceAlsoAfterALookAtAnotherChat`: "Continue on" sent once, also after a look at another chat (chosen by what a chat's tab sends, `ChatTabsAction.select`); on the dock.
- M `a35_aFileDeletedOnDiskCanBeSavedAsANewFileAndAFailedReadCanBeTriedAgain`: a failed read with "Try again", a file deleted on disk saved as new, in the editor. Retired assertions: the same failed read in the peek (only design 15's view).
- M `a35_theUsageSheetAsksForWhatItsViewNeeds`: through the bench, on the dock; the bench's work counts the test's usage sheet, as `AppModel`'s work counts its own (else a render of the work, which a slow run can bring, takes the sheet away).
- K `a35_theForceTextOfTheAppIsTheTextOfTheEngine`: no window.
- K `a35_theFilesChangedTextOfTheAppIsTheTextOfTheEngine`: no window.

## A35EngineTests.swift (real engine; `AppModel` with the dock as its window)
- M `a35_theReviewOfAWorkspaceOnARealEngine`: the review of a workspace on a real engine: the git stream, the Files list, the file in the editor and its save, a conflict and "Keep mine", the Changes diff, the Checks hint, the host chip's menu, a forward, a notification and the count of the chats that wait (the Workspaces tab's count), the archive and the restore from the archived group (the dock's group, in the dock's look). Each drawer is its dock tab, brought forward. Retired assertions: design 15's drawer meta "alpha" and "1 file" (the latter is the Changes tab's "1" now), the peek before the editor (only design 15's view).

## A23EngineTests.swift (real engine; `AppModel` with the dock as its window)
- M `a23_aChatFromTheAppAPromptAndTheAnswerOfTheAgent`: a chat made in a plain folder's workspace, a prompt and the answer of the replay agent, the model's rail dots (idle, working, unread, idle once seen), the seen position kept, a terminal that shows with its view. The chat is made by New Chat (cmd-N, the dock's "+"; design 15's "+" of its chat tabs) and has its dock tab; the terminal's dock tab comes in front with its surface. Retired assertions: the terminals in design 15's middle pane and its Terminal drawer, the unread dot on design 15's chat tab (only design 15's view; the dock's tab has no dot yet, A905's notes).

## A42EngineTests.swift (real engine)
- M `a42_aCodexChatOnARealEngineAnswersPong`: a Codex chat on a real engine answers "pong", with its capabilities; `AppModel` with the dock as its window, the chat found in its dock tab.

## A713BenchTests.swift (support: `A713Bench`, no test of its own)
- The bench puts `AppModel` in the dock window (`dockHost()`, its titled window that is never shown) in place of design 15's shell in a window of its own; the model is `app.host.model`. Every test through it is moved by this alone:
- M `a713_yieldedViewKeepsTheHostSize` (A713SizeRuleTests.swift): through `A713Bench`, on the dock window.
- M `a713_sizesOnTheirWayCount` (A713SizeRuleTests.swift): through `A713Bench`, on the dock window.
- M `a713_ownSizeWhileYieldedIsTaken` (A713SizeRuleTests.swift): through `A713Bench`, on the dock window.
- M `a713_tinyFrameSendsTheSmallestSize` (A713SizeRuleTests.swift): through `A713Bench`, on the dock window.
- M `a713_presenceSent` (A713PresenceTests.swift): through `A713Bench`, on the dock window.
- M `a713_idleSendsInactive` (A713PresenceTests.swift): through `A713Bench`, on the dock window.
- M `a713_noPresenceOnV1` (A713PresenceTests.swift): through `A713Bench`, on the dock window.
- M `a713_idleJitterIsNoInput` (A713PresenceTests.swift): through `A713Bench`, on the dock window.
- M `a713_presenceWiring` (A713PresenceTests.swift): through `A713Bench`, on the dock window.
- M `a713_updateTextsOfEachCase` (A713UpdateTextsTests.swift): through `A713Bench`, on the dock window.
- M `a713_updateReasonWithoutText` (A713UpdateTextsTests.swift): through `A713Bench`, on the dock window.

## A713OneViewerTests.swift
- M `a713_oneViewerSizesAsBefore`: with one viewer the host gets the size of each view, after a resize, a reset, a reconnect and a tab switch; through `A713Bench` on the dock (the model is `app.host.model`, the window lays out its dock). Retired assertion: the view of the tab behind has a grid other than 80x24 (design 15 gave every view the window's size at the start; the dock gives a tab behind no frame, so its grid can be the host's).

## A713OnTheirWayTests.swift
- M `a713_dragThenResetShowsNoBanner`: through `A713Bench` on the dock.
- M `a713_dragThenReconnectShowsNoBanner`: through `A713Bench` on the dock.
- M `a713_engineBackAtAnOlderSize`: through `A713Bench` on the dock.
- M `a713_endedTerminalLosesTheBanner`: the same, and the model is `app.host.model`.

## A713aPairingWiringTests.swift
- The bench `A713aBench` gives the pairing controller the dock (`dockHost()`) as its window in place of design 15's shell; its sheet goes over the dock's title bar and dock. Each test through it is moved by this alone:
- M `a713a_addPhoneBeginsPairing`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theSheetShowsTheCodeOfTheAnswer`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_allowSendsAnswerPairForTheShownAsker`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_denySendsAnswerPair`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_anErrorOfAllowShowsAndChangesNothing`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_sheetCloseEndsPairing`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_showANewCodeBeginsAgain`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_onlyCreatorShowsAsker`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_reconnectOpensSheetOfOwnOffer`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theLocalEngineExplains`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_aHostOfVersion1HasNoPairing`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_noCodeOutlivesTheSheet`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theWholeFlowAgainstTheScriptedHost`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theItemIsOffWhileNotConnected`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theArmStartsAgainWhenTheAskerConnects`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_aCanceledAskerShowsItsName`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_anEventOfAnotherHostOrOfferChangesNothing`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_noKeyReachesTheWindowUnderTheSheet`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theOwnSheetWaitsForTheOtherSheet`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_twoOwnOffersShowOneAfterTheOther`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_aStaleErrorNeverShows`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_aHostThatLeavesClosesTheSheet`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_aDropNeverRepeatsACommandOfTheSheet`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_allowBeforeTheArmSendsNothing`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_theMinutesFollowTheClockOfTheHost`: through `A713aBench`, the pairing sheet over the dock window.
- M `a713a_throughAppModel`: "Add a phone…" through `AppModel`, its sheet over the window, the other parts counting it, a render keeping it; `AppModel` with the dock as its window.

## LeadQuitTests.swift (`QuitBench`: `AppModel` with the dock as its window; the editor found by `ReviewID.editor`, design 15's `ShellID.cover`)
- M `lead_quitAsksAboutTheEditorsOfEveryWorkspaceAndKeepEditingKeepsThem`: through the bench on the dock.
- M `lead_saveAndQuitWritesEveryEditorBeforeTheAppStops`: through the bench on the dock.
- M `lead_aSaveThatFailsAtQuitKeepsTheAppAndTheText`: through the bench on the dock.
- M `lead_quitWritesTheNewestDraftOfTheChat`: the composer found in the dock's chat tab.

## A408WiringTests.swift
- M `a408_toolsDrawerOpensFromIconBar`: the Tools drawer, asked for, shows a row for each tool of the chat; on the dock it is the tab Tools, closed until asked, then in front. Retired assertions: design 15's drawer title and meta line ("Claude Code") and the second click of its icon bar that closed it (only design 15's view).
- M `a408_fixtureScreenshotHasToolsDrawer`: the sample's tools, servers, sub-agents and device request, and the Tools tab with the notion group and the first tool, in a picture of the dock window.
- K `a408_loginFlowSendsFinish`: no window.
- K `a408_deviceSwitchesInHostMenu`: no window.

## F2ATests.swift (design 15's sample on the dock: `FixtureDock.chat(nested:)` and `A35Bench`)
- K `f2a_engineQuestionShowsThreeButtonsAndSendsAlways`: block views alone, no window.
- K `f2a_agentApprovalKeepsItsTwoButtons`: block views alone, no window.
- M `f2a_alwaysGoesToTheHostAsAllowAlways`: "Always" of an engine question goes to the host as allow-always, Return stays allow-once; the chat selected by what its tab sends (`ChatTabsAction.select`, the dock's tab and design 15's alike).
- M `f2a_nestedRunEventGivesARowThatOpensItsChat`: a nested run's row with the event's text, and a click on it opens the nested chat; the chat selected as above.
- R `f2a_nestedChatsAreOrderedAndIndented`: only design 15's view (the order, indent, mark and tooltip of its chat tabs, `ChatTabsView`, which the dock does not show: its chats are dock tabs).
- M `f2a_headOfANestedChatNamesItsParent`: a nested chat's head names its parent and links to it, an orphan's names none; in the dock's chat tab.
- M `f2a_theNestedFixtureShowsTheQuestionAndTheRow`: the nested sample shows its messages, the nested row and the engine question with its three buttons on the screen; the plain sample has none of them and no tab of the nested chat (a dock tab now).
- M `f2a_aShortChatDrawsItsRowsInAScreenshot`: a short chat's rows are laid out before the picture; the picture of the dock window.

## A42WiringTests.swift (`A42Bench` builds the sample with its Codex and OpenCode chats on the dock, `FixtureDock.chat(agents:)`, in place of `Fixture.chatWindow(agents:)`; views found in the dock's title bar and dock)
- M `a42_theFixtureHoldsACodexChatAndAnOpenCodeChat`: the Codex chat in front with its approval's choices, its model and effort; the OpenCode chat's choices and deny note; the plain sample with its Claude chat only. The chats are dock tabs. Retired assertion: the arrow of design 15's "+" ("a host with a registry has the agent menu", only design 15's chat tabs).
- M `a42_theAgentMenuChecksEachAgentAndMakesAChatOfTheChosenOne`: the agent menu asks `check_agent` for each agent, its open lines follow the answers, a line makes a chat of that agent, "+" then takes it again, "Manage agents…" opens the sheet. The menu is opened by what the arrow of design 15's "+" sent (`ChatTabsAction.agentMenu`) and "+" by `ChatTabsAction.new`: the dock does not show that tab bar (see the report).
- M `a42_aBlockedLineOfTheMenuLogsInOrChecksAgain`: a blocked line of the agent menu: "Log in…" opens the login terminal with its line, its close checks the agent again, "Check again" and "Open a terminal". The menu is opened as above.
- M `a42_theModelPickerAsksListModelsWhenItOpens`: through the bench, on the dock.
- M `a42_anApprovalCardAnswersWithItsChoiceOrDenyAndStop`: through the bench, on the dock.
- M `a42_installAndLoginOpenTheTerminalAndTheChatGoesOnWhenItCloses`: through the bench, on the dock.
- M `a42_newSessionChooseModelManageAgentsAndRetry`: through the bench, on the dock.
- M `a42_startAnywayShowsTheFilesThenAllowsThemAndRetries`: through the bench, on the dock.
- M `a42_aNestedRepositoryIsRemovedOrKept`: through the bench, on the dock.
- M `a42_theAgentsSheetAddsEditsAndRemovesAnEntry`: through the bench, on the dock.
- M `a42_restoreToHereShowsTheCheckNeededSheetAndItsTwoButtons`: through the bench, on the dock.
- M `a42_theLimitLinesOfAnAccountAreForAChatWithLimits`: through the bench; its `UsageController` takes the dock (`DockAppHost`) as its window, in place of design 15's shell.
- M `a42_theComposerRowOfTheOpenCodeChatHasNoOverlapAtAnyWindowWidth`: no two controls of the OpenCode chat's composer overlap, at the reference size and the smallest window; the dock window resized to each.
- M `a42_theLoginTabShowsInEveryWorkspaceWithItsLineAndTheChatGoesOnWhenItCloses`: the login terminal's tab, selected, with its line above the terminal, in every workspace, then `check_agent` and `retry_chat` when it closes; `AppModel` with the dock (the tab in front among its group, design 15's Terminal drawer).
- K `a42_theLoginTerminalHasItsLineAboveIt`: no window.
- K `a42_theUsageSheetShowsClaudeAAndCodexAAsTwoLines`: no window.

## A23ChatWiringTests.swift (design 15's sample on the dock: the bench and the tests build `FixtureDock.chat`; a click on a chat's tab is what it sends, `ChatTabsAction.select`)
- M `a23_theFixtureWindowHasTheChatTheComposerAndThreeTabs`: the chat fills its dock tab (list on top, composer at the bottom, centered, the approval card on the screen), the composer's words, three chat tabs in the order of their making with their titles, the first in front and shown, the title and branch, the model's rail dots, the terminals apart from the chats. Retired assertions: design 15's middle pane, the centre of its header, the state dots of its chat tabs, its branch mark and cut labels (only design 15's view).
- M `a23_theTerminalsAreInTheTerminalDrawer`: the terminals, asked for, come forward beside the chat with their machines; the selected one shows its text; the other tab shows the other terminal. Retired assertions: design 15's drawer, its head, tab row, paddings and colors, and its "x" (only design 15's view).
- M `a23_aWorkspaceWithNoChatKeepsItsTerminalsInTheMiddle`: with no chat, the terminals are in the middle group, between the list and the tools; the model's subtitle and dot. Retired assertions: design 15's drawer line and the "+" of its chat tabs in its header (only design 15's view; the dock's "+": `a913_`).
- M `a23_aClickOnATabWatchesThatChatAndUnwatchesTheOther`: on the dock; the workspaces chosen by what design 15's rail called (`railClick`).
- M `a23_plusMakesAChatAndADoubleClickRenamesIt`: "+" (`ChatTabsAction.new`) makes a chat with the host's defaults, a fourth chat tab titled "New chat", watched. Retired half: the rename field over design 15's chat tab (only design 15's view; the dock's rename in place: `a919_renameInTheMenuOfAChatTabEditsItsTitleInPlaceReturnSendsItAndEscapeKeepsTheOldOne`).
- M `a23_returnWithAnEmptyComposerAllowsTheWaitingApproval`: through the bench, on the dock.
- M `a23_restoreAsksInTheWindowAndSendsTheCheckpoint`: through the bench, on the dock.
- M `a23_aPasteOfAPNGMakesAnUploadingChipAndThePromptCarriesIt`: through the bench, on the dock.
- M `a23_theControlsOfTheComposerSendTheirCommands`: through the bench, on the dock.
- M `a23_theDraftSurvivesASwitchOfChat`: the draft and the selected chat kept across a switch and a new window; on the dock.
- M `a23_aCommandWithNoHostSaysSoAboveTheComposer`: with no host, Allow and a prompt say so and the prompt comes back; on the dock.

## Round 2 (no test moved or retired)
- `A713Bench` and the a713 tests are unchanged. They failed alone on the dock because the dock gave a terminal's surface the web's look before its tab was placed, and the font change told the host the grid of the stand-in frame (201x55) before the real one; the host's echo made the view yield for a moment. Fixed in `SwiftTermSurface.setLook`: in no window, the look's grid is known, not told.
- A905DragTests.swift (support `A905Scene`, no test changed): `finish()` puts design 15's colors back (`Theme.style = nil`) at once. Before, the scene's window gave them back only when AppKit let it go, and a test of design 15's values (`a19_`) that started in between saw the dock's look; the whole suite, now run to its end, showed it.
