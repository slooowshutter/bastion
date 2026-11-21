# A921: the tests of one set of values

Card A921 keeps one set of values, the web's: `Theme.style` is never nil (`Theme.defaultStyle`, the first theme of `Themes.all`, until the dock sets its own), the tables fold (`ChatLook` into `Theme.Chat`, `Theme.Code.Web` into `Theme.Code`, `Theme.Review.Web` into `Theme.Review`; `Theme.List` keeps its name and loses its flag), and every view keeps only its web look. `ShellModel` loses `rail`, `railButtonLabel`, `subtitleSymbol` and `drawerMeta` (nothing drew them since A920). The three alphas take the web's (inline code 7, a link's line 25, the focus ring 16) and the terminal's room the web's (sides 20, rows 20).

Each test function of `apple/MacApp/Tests/PitwallMacUITests/` that changed is listed here, one line each:

- **C** changed: it asserted a design-15 value, the rule "no style gives design 15", or a field that went; it now asserts the web's value or the same behavior another way. Assertions that only pinned a design-15 view are named "retired" on its line.
- **R** retired: it proved only the rule "no style gives design 15" or only a view of design 15 that went. Deleted.

Counts: 5 retired (662 tests before, 657 after), 71 changed (test functions; a test with arguments counts once), of which 3 renamed, and 9 of them only for the folded names. Support files changed: 4 (below), and the rigs of six files (one line each).

## How no test leaves a theme behind

`Theme.style` is one global, and the tests run in parallel on the main actor: another test runs only when one waits (`await`) or spins the run loop. A test may put another theme in front only for a stretch with no wait, and puts the default back at its end (`A905Scene.finish()`, `inDockLook`, the rigs' `inTheme`).

- Read: every test that puts a non-default theme in front (an `A905Scene` in Graphite or Clay, a `select` on a style model that a dock window watches, `Theme.style =`) was listed by a script and looked at for a wait while the theme is set. One did: `a919_renameInTheMenuOfAChatTabEditsItsTitleInPlaceReturnSendsItAndEscapeKeepsTheOldOne` waited for its link with Graphite in front; it now puts the default back before that wait.
- Run: a probe, for the check only and not committed, in `Theme.style`'s `didSet` queued a block on the main queue each time a non-default theme came in front; the block runs at the first wait or spin and reported the setter's stack when that same theme was still in front. Two whole runs of the suite reported nothing; the old order of `a919_rename…` was reported (through `A905Scene`).

## Support (no test of its own)

- `A920Support.swift`: `dockHost()`, `FixtureDock` and `inDockLook` put the default theme back (`Theme.defaultStyle`) where they put `nil`; `FixtureDock.refresh` decorates with `chat.decorate(work.decorate(_:))` (the review's `decorate` and the chat's `railHostID` went with `drawerMeta` and the rail).
- `A905DragTests.swift` (`A905Scene.finish()`) and the rigs of `A911`, `A913`, `A917`, `A918`, `A919`: `Theme.style = nil` became `Theme.style = Theme.defaultStyle`, one line each.
- `PartSixSupport.swift`: `drawerBodySize` and `drawerPage` keep their sizes as their own numbers (440 x 841, a head of 48, corners of 12, the meta at 12): the drawer's sizes left `Theme`, only tests read them. New: `flat(_:over:)`, a translucent wash over an opaque ground, as a picture has it.
- `PartThreeSupport.swift`: `inkBounds(of:…)` takes the picture's ground (`background:`, black by default as before): a picture on a theme's `bg` passes it.

## A907ChatInDockTests.swift

- C `a907_withNoStyleEveryColorIsDesign15s`, renamed `a907_withTheDefaultThemeEveryColorComesFromItsTokens`: with no style model every color is the default theme's, from its tokens (was design 15's); the states' colors (`add`, `del`, `amber`, `orange`) are the same in every theme.
- C `a907_withGraphitesTokensTheChatTakesItsColorsFromTheTable`: back on the default theme, `bg` is its `work` (was design 15's black).
- C `a907_theDockWindowGivesItsStyleBackWhenItGoes`, renamed `a907_theDockWindowPutsItsThemeInFrontAndTheSceneGivesTheDefaultBack`: after the scene the default theme is in front (was `nil` and black). The window no longer clears the style when it goes: the theme in front is the owner's.

## A909ChatFixesTests.swift

- R `a909_withNoStyleTheSevenColorsAreDesign15s`: only the rule "no style gives design 15" (its one constant, the waiting border's orange at 50 percent, is pinned in the test below now).
- C `a909_withGraphitesTokensTheSevenColorsTakeTheirValuesFromTheTable`: the web's alphas, the card's: inline code 7 (was 9), a link's line 25 (was 35), the focus ring 16 (was 25); the key cap's color went with design 15's hint; back on the default theme inline code is its `text` at 7 percent.

## A912ChatLookTests.swift

- R `a912_withNoStyleEveryValueOfTheChatIsDesign15s`: only the rule "no style gives design 15".
- C `a912_withGraphitesTokensTheChatTakesTheWebsValues`: the flag `webLook` went; on the default theme the lengths stay the web's (was design 15's 680 and no web look).
- C `a912_inTheDockAllowIsThePillOfTheWebAndDenyIsAtTheRight`: retired "no hint of the keys" (the hint and `ChatBlockID.hint` went).
- C `a912_theComposerAt440_600And900HasNoTwoControlsOverlapping`: retired "no agent chip and no dot" (the chip, the dot and their identifiers went).

## A19ChatListTests.swift (the chat's list)

- C `a19_theListDrawsTheReferenceChat`: the owner's message is the web's bubble with its time (no "You" line); the card says "Run a command" then "on Home Mac"; in the web's column of 1024 the answer "I want to start…" and the second bullet take one line each (two in design 15's 648); the web's head of a tool group reaches `toolHeadInset` out of the column on purpose (A912), so `strays` leaves the tool heads out; the column's ink goes from 244 to the time under the last bubble, `userTimeRight` before 1268 (the web's column of 1080 less 28; was design 15's 432 to 1080), measured from the theme's ground.
- C `a19_aNarrowListKeepsItsSidePadding`: the ink from the theme's ground; the tool heads left out of `strays` (as above).
- C `a19_everyKindOfBlockHasItsLook`: no "You" on the owner's message.
- C `a19_anEmptyChatSaysSo`: the web's empty chat: its title above the text, the two in the middle of the list (was the text alone `emptyTop`, 128, under the top).
- C `a19_whatIsOpenComesFromItsOwner`: an open group's lines sit in the web's box, `toolBoxPaddingY` above and under them (was design 15's rule beside them).

## A20BlockViewsTests.swift, A20ExtraTests.swift (tool groups and approval cards)

- C the helper `fits` leaves the tool heads out of `strays` (the web's head reaches `toolHeadInset` out of the row, A912); this moves `a20_theHeadOfAGroupSaysHowItWent` and the tests below.
- C `a20_aGroupOfToolCallsOpensAndShowsItsLines`: an open group's lines in the web's box (`toolBoxPaddingY` above and under); a line that went well shows no "done" (the web's, 427).
- C `a20_anOpenLineShowsItsCommandAndItsOutput`: the web's box of the lines in every open height.
- C `a20_anOpenGroupIsTallerAndMatchesItsHeight`: the same.
- C `a20_theBlocksOfTheReference`: the rows sit at `sidePadding` in the web's column, so "nothing outside the rows" ends at `sidePadding + width` (design 15's `columnWidth - sidePadding`, the same 664 then); ink from the theme's ground.
- C `a20_anApprovalCardAsksAllowOrDeny`: the web's card says "Run a command" then "on Home Mac" (was "Run a command on" and the name). Retired: the hint of the keys ("↵ allow esc deny") on the first card and its absence on the second (only design 15's view).
- C `a20_anApprovalCardHidesNothing`: retired: the hint of a cut input ("esc deny") (only design 15's view).
- C `a20_theHeadOfAGroupSaysHowItWent`: through `fits` (above).

## A21ComposerTests.swift

- C `a21_theComposerOfTheReference`: the web's placeholder "Ask for a change" (was the default "Ask for a change, @ for files, / for skills"); the box is the web's 1024 wide in the middle (was 712 at 400); everything drawn lies in the box, from the theme's ground (was the box's edges on black: the web's box and ring are too quiet to tell from the ground).

## A22ChatTabsTests.swift

- C `a22_theTabsOfTheReference`: the header's 48 of its picture is the test's own number (design 15's `headerHeight` left `Theme`).

## A23ChatWiringTests.swift, A23EngineTests.swift (real engine)

- C `a23_theFixtureWindowHasTheChatTheComposerAndThreeTabs`: the agents' states of the reference (needs you, working, unread, working, idle, error; idle, unread; idle three times), the two at work and the selected first workspace are read from the dock list's marks (`WorkspaceListView.agentDots`, card A914) in place of the rail's colors, pulses and labels; the composer shows the web's placeholder; the tool heads are left out of `strays`.
- C `a23_theTerminalsAreInTheTerminalDrawer`: a workspace with no chat has no mark of an agent in the list (was its rail dot in its status's color); the subtitle's mark went (`subtitleSymbol`).
- C `a23_aChatFromTheAppAPromptAndTheAnswerOfTheAgent`: the marks the list showed for the workspace ("none" without a chat, then Working, Unread, Idle once seen) in place of the rail's colors.

## A25aFilesDrawerTests.swift

- C `a25a_theColorsOfTheStates`: the web's colors of the tree (A915's `webColor`, now `FilesDrawerView.color(for:)`): a clean file in `text` (was `soft`), added and untracked in the web's green, deleted and conflict in its red, ignored in its `mute` (were `add`, `del`, `mute`).
- C `a25a_theDrawerOfTheReference`: the mark of a changed file is the web's dot, its state in its tooltip (was the letter "M"); a clean file's name in `text`; the web's indent (`listInset` 8 + `treeIndentBase` 12 + depth × 16, then the chevron 14 and `rowGap` 8; were design 15's 10, 8, 14, chevron, icon and gaps), a file's glyph a point wider than a folder's chevron (tolerance 1.5); rows of 28 (were 29.5); the mark `rowPaddingX` from the right; the open row's `hover` is the web's wash over the page (`flat`). Retired: "the drawer is on `surface`" (only design 15's drawer page: black around a `surface` drawer).
- C `a25a_theFilterSendsItsTextAndKeepsIt`: a row's folder in the web's `mute`, `rowGap` after the name (was `treeGap`, the same 8).
- C `a25a_theNoteAndTheEmptyText`: the empty text is the web's `Quiet`, a little above the middle of the room under the filter (was `emptyTop`, 48, under it).

## A26bCodeViewTests.swift

- C `a26b_theTextAndItsLook`: the line of the cursor is on the web's wash, the theme's `text` at 3.5 percent over `bg` (was design 15's white at 4.5 over black, `#0b0b0b`). The sizes it reads through `Theme.Code` are now the web's 12.5, 20, 58 and 6 (were 13, 22, 60 and 10).

## A26cEditorTests.swift

- C `a26c_theEditorOfAFile`: the pane's size is the test's own number (1424 x 897: the rail, icon bar and header widths left `Theme`); the code sits between the web's head and foot (`Theme.Code.headHeight` 32 and `footHeight` 28, were the peek's 44 and 28); the close button `buttonRight` from the edge and `button` high; "Save" hidden while there is nothing to save (the web's; it was shown and off); the head on `bg` (was `surface`). Retired: the place and height of the hidden "Save" beside the close button (the web's Save: `a916_aFileTabShowsThePathLineAndTheCodeAtTheWebsSize`).
- C `a26c_aFileThatIsReadOnlySaysWhy`: the notice under the web's head, lined up with the path (`headPaddingX` 20, was design 15's `noticePaddingX` 16).
- C `a26c_aConflictShowsBothTextsAndTwoChoices`: the halves start under the web's head, the bar and the conflict's title line (`Theme.Code.conflictTitleHeight`, design 15's 28 under its own name).

## A27ChangesDrawerTests.swift

- C `a27_theDrawerOfTheReference`: rows of the web's 32 (were 35.5), `listInset` 8 and `rowPaddingX` 12 from the edges (were `bodyPaddingX` 10 and `changeRowPaddingX` 10); the diff under the list with no line (the list does not scroll) and no space above (design 15's `diffPaddingY`); the first hunk is the web's place line, 20 + 6 (was 28), its text the place "export type ScoreMemberResult = {" (the web drops "@@ … @@"); lines of 20; a removed line's mark "−" (U+2212); the selected row's `hover` taken at its left, as the web's wash over the page (its counts sit at its right end); the washes are the web's `addWash` and `delWash` over `bg` (were 12 percent over black).
- C `a27_theNotesAndTheEmptyDrawer`: "Binary" (was "binary"); a moved file in the same folder says "from order.ts" (the web's words, was "from web/lib/order.ts"); the note in place of the diff at the left, `noteTop` under the list (was centred, `emptyTop` under it).

## A28bPullRequestViewsTests.swift, A28bExtraTests.swift

- C `a28b_theChipOfThePullRequest`: the web's quiet chip, `barHeight` 28 (was `chipHeight` 22), "PR #412" in the interface face after the glyph of its state, `quietPaddingX` at each side (was "#412" monospaced, `chipPaddingX`); the bench hosts the bar at `barHeight`.
- C `a28b_openPRAndPush`: the web's "Create PR" (was "Open PR"), `barSpacing` 6 apart (was `chipGap` 8).
- C `a28b_theChecksOfTheReference`: rows `listInset` from the edges (was `bodyPaddingX`), the name after the web's mark slot (`rowPaddingX + checkSlot + checkGap`), words and quiet names in the web's `mute`; a passed or failed check shows its mark alone (new assertion: which words show), so the word's place is checked on the running one. Retired: "the drawer page is mostly not `bg`" (only design 15's drawer page).
- C `a28b_aClosedPullRequestIsMuteAndShowsOpenPR`: the chip's words are the web's `soft` and its tooltip says "closed" (was the words in `mute`); "Create PR" (was "Open PR").
- C `a28b_aLongCheckNameIsCutAndItsWordIsNot`: a skipped check (the web shows its word; a passed one shows none).
- C `a28b_aPushWithNothingToPushShowsNoButton`: hosted at `barHeight`; no assertion changed.

## A11WorkspaceListTests.swift

- C `a11_theRailHasOneDotForEachWorkspace`, renamed `a11_eachStatusHasAColorOfTheTheme`: the rail's groups (`RailBuilder.groups`) went with `ShellModel.rail`. Retired: one group per organization, the dots' order, labels, selection and pulse (only design 15's rail; the list's order and selection: `a11_theListShowsEveryOrganizationProjectAndWorkspace`, the `a914_` tests). Kept: the four colors of a status, which the header of a workspace still draws.

## A16FixtureTests.swift, A16WiringTests.swift (real engine)

- C `a16_theFixtureShowsTheWorkspacesInTheRail`: the workspaces of each organization (2 and 3) and the selected one are read from the list (`WorkController.sections`, `selectedWorkspaceID`) in place of the rail.
- C `a16_aProjectByItsFolderAWorkspaceAndATerminalInIt`: "no workspace yet" is an empty list (was the rail of machines); "the model's rail has it" is the list's row; the rail item's selection, label and ready color are the row's name and status.
- C `a16_aFailedWorkspaceHasABarAndIsDiscardedAfterTheQuestion`: the failed color of the rail item is the row's `.failed` status; "the rail shows the machine again" is the window's one machine, "This Mac".

## A35WiringTests.swift, A35EngineTests.swift

- C `a35_theFixtureWindowShowsEachDrawerOfDesign15`, `a35_theGitStreamFillsTheHeaderAndPushOffersForceOnlyWhenOriginMoved`, `a35_openPRShowsTheSheetAndCreateSendsWhatTheOwnerWrote`: the chip of the pull request reads the web's "PR #412", "PR #7", "PR #9" (were "#412", "#7", "#9").
- C `a35_aDrawerKeepsItsBodyWhenTheModelOfTheShellChanges`: the new model changes its subtitle (was a rail dot's pulse).
- C `a35_theArchivedGroupRestoresAndDeletesAndAnArchiveThatStoppedCanGoOn`: retired "not in the rail" (the next line, not in the list, stays).
- C `a35_theReviewOfAWorkspaceOnARealEngine`: the hint of Checks is the web's `Quiet`, its first sentence the title and the rest under it (`DrawerHintView.detailID`): the words are looked for in both; an archived workspace is gone from the list's sections (was from the rail).

## A36bExtraTests.swift

- C `a36b_aLongTextWrapsAndGrowsByOneLine`: a longer text, so it still takes two lines in the web's notice size (13, was 13.5).

## A37AgentMenuTests.swift, A37ExtraTests.swift, A39ExtraTests.swift, A39PickersTests.swift (the composer's row)

- R `a37_theAgentChipOfAChat`: only design 15's view (the agent chip of the composer's row; the web's row has none, the agent heads the model's menu: `a912_inTheDockTheModelPickerOpensTheWebsMenuAndAPickDoesWhatItDid`, whose menu shows "Claude Code").
- R `a37_aChipWithOneCharacterIsNotNarrowerThanItsPadding`: only design 15's view (the agent chip).
- R `a39_theAccountChipLooksLikeTheAgentChip`: only design 15's view (the agent chip and the account label of a chat without `account`; the web's row shows no account then).
- C `a39_theEffortAndTheAccountByCapability`: OpenCode (no `account`) has no account control (was design 15's label "Own login"); attach follows the effort `controlGap` after it. Retired: the label's chip on `raised` (only design 15's view).

## A38ApprovalCardTests.swift, F2ATests.swift

- C `a38_aCardWithTheChoicesOfTheAgent`: retired "no hint" (the hint's identifier went); "nothing behind Deny" compares the pixel in Deny with the card beside it (the web's card is a warm wash, was `surface`).
- C `f2a_engineQuestionShowsThreeButtonsAndSendsAlways`: retired "the hint of the keys stays on the first card" (only design 15's view).

## A42WiringTests.swift

- C `a42_theFixtureHoldsACodexChatAndAnOpenCodeChat`: the agent of the chat in front is the composer's (`model.agentName`), which the web shows as the head of the model's menu (was design 15's agent chip, `ComposerID.agentName`); the OpenCode chat (no `account`) has no account control (was the label "Own login").
- C `a42_theComposerRowOfTheOpenCodeChatHasNoOverlapAtAnyWindowWidth`: the row's controls are the web's (no agent chip, no dot before "Runs on", no account label); the narrower composers are 440 and 250 wide (were 600 and 520): the web's row (A912) lets go of "Runs on", dictate, attach and the effort before the model pill narrows. Retired: the machine's dot stays (only design 15's view).
- C `a42_restoreToHereShowsTheCheckNeededSheetAndItsTwoButtons`: the window at its lowest height (640) before "Choose another checkpoint", so the web's chat, more compact than design 15's, is still taller than its list and the jump to the message can be seen.

## A910WorkAndTerminalsInDockTests.swift (the terminal's room: sides 20, rows 20)

- C `a910_theTerminalTestsShowsTheSamplesLastLineAndKeepsItsSurfaceThroughAMove`: zsh's sample is fed once, counted on its screen and what is above it (`selectAll`, `selectedText`): on the web's rows of 20 its first line is above the screen of the first layout (it held 11 rows of 17).
- C `a910_aNarrowerGroupFitsItsTerminalAgain`: the long line wraps at the surface's columns, whatever they are (41 with the web's sides of 20, was the fixed text for design 15's 42).

## A915ReviewLookTests.swift, A916EditorTerminalLookTests.swift

- C (the same values under the folded names `Theme.Review` and `Theme.Code`, nothing else): `a915_aChangedFileShowsItsNameFolderAndCountsAndTheSelectedOneIsOnPress`, `a915_anAddedLineIsOnTheGreenWashAndAClickOnALineStillOpensTheFileAtItsLine`, `a915_theTreeFoldsAndUnfoldsAFolderAndAChangedFileShowsItsMark`, `a915_eachCheckOfTheSampleShowsItsMarkAndName`, `a915_aHintIsTheWebsQuietATitleInSoftAndALineUnderItCentred`, `a916_aFileTabShowsThePathLineAndTheCodeAtTheWebsSize`, `a916_afterClayTheEditorIsOnClaysWorkAndSaveShowsOnlyWithSomethingToSave`, `a916_theTopOfATerminalDissolvesOnlyWhileLinesAreAboveTheScreen`, `a916_theTitleBarShowsTheSamplesPRAsAQuietChipAndCreatePRWithoutOne`.
- C `a915_picturesOfChangesFilesAndChecksInFront` (3 arguments): retired the check of the flag `Theme.Review.Web.isOn` (gone: one look).
- C `a916_aTerminalTabsSurfaceHasTheWebsPaddingAndRows`: the sides take the web's 20 (`px-5`, were 16, the card); the top 0 is checked as a number (the web's value moved to `Theme.Metric`).

## A919DefaultDockTests.swift

- C `a919_renameInTheMenuOfAChatTabEditsItsTitleInPlaceReturnSendsItAndEscapeKeepsTheOldOne`: puts the default theme back before its first wait (the start of its link), not after it; no assertion changed.
