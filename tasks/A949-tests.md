# A949: the tests of the organization's sheet, moved to the Account page

The sheet (`OrganizationSettingsSheet`) is gone: an organization's settings are the Settings window's Account page.
Each test below kept its assertions of behavior (what is sent, what is shown, what is refused); only how it opens the
view and where it finds a control changed. The page is drawn by `A949Window` (`A949Support.swift`), never on the
screen, on a `WorkController` (`A949Rig`) joined to a host in memory (`A927Host`), or on an app joined to one
(`A949AppBench`). Its text fields are `NSTextField`s with the sheet's identifiers (`OrganizationSettingsID`), so
`type()` and `text()` work as before; its buttons are `NSButton`s with theirs, so `press()` works; a menu is the
page's `ProjectMenuField`, whose menu a test chooses in as a click does (`a949Choose`). What the page sends is kept in
`A949Rig.actions`, as the sheet's `onAction` kept it.

A row of the page saves when its edit ends (Return, or leaving the field), and a menu or a button at once, so the
sheet's "Save" is the end of an edit, and its "Cancel" has no counterpart (nothing is pending on a page). An action
carries the organization it was made for (`.change(form, row:, of:)`, `.newLogin(name:, of:)`,
`.checkLogin(gitLoginID:, of:)`).

## Moved

| Test (file) | The behavior it proves | Where it is now |
| --- | --- | --- |
| `a15_theSheetShowsTheOrganizationAndSendsActions` (A15OrganizationSettingsTests) | The view shows the organization, its logins and accounts; a move sends the form with it moved; the first cannot go up, the last cannot go down; Check and New login send theirs; a name with a problem names it and saves nothing. | `a15_thePageShowsTheOrganizationAndSendsActions`, same file. The move is saved at once (the host gets `moved.update()`); the problem shows on the name's row; "Save" and "Cancel" are left out. |
| `a15_noLoginSendsAnEmptyGitLoginID` (A15ExtraTests) | "No login" sends an empty `git_login_id`. | Same name and file, on the page's login menu. |
| `a15_addIsOffWithAnEmptyName` (A15ExtraTests) | Add is off with no name; a trimmed name adds a claude account. | Same name and file; the field empties after Add. |
| `a15_removingTheOnlyAccountLeavesAnEmptyList` (A15ExtraTests) | Removing the only account sends an empty list, and the view lays out with none. | Same name and file; the host's update applied, the page has no account row. |
| `a15_checkIsOffWithoutALogin` (A15ExtraTests) | No Check without a login. | Same name and file: the page has no Check then. |
| `a16_eachPanelOfTheFixtureDraws` (A16FixtureTests) | Each panel of the fixture draws. | Same name. `.organization` now asserts no sheet over the window and the page's organization (`settingsOrganization`). |
| `a16_thePanelAndTheSheetStayOverAModelChange` (A16FixtureTests) | A sheet and the list stay over a change of the model; Cancel closes the sheet. | Same name, on "Add a project", the list's one sheet left. |
| `a16_anErrorOfTheHostShowsInTheOrganizationSheet` (A16FixtureTests) | The host's error shows in the organization's settings; a change takes it away. | `a16_anErrorOfTheHostShowsOnTheOrganizationsRow`: on the name's row ("Home Mac did not save it: …"); the row's next change takes its place, and the next visit starts with none. |
| `a16_aNewLoginOpensItsTerminalAndClosesTheSheet` (A16WiringTests) | On a real engine: a new name is saved and listed; "New login" opens the terminal "GitHub login", selected, nothing over it; the same name again shows the host's error. | `a16_aNewLoginOpensItsTerminalInTheWindowFromTheAccountPage`: the heading's button opens Account with the organization; the window comes in front of Settings; the error is on the row of "New login". |
| `a35_theOrganizationSettingSendsAccountChange` (A35WiringTests) | "Change account at a limit" shows Automatic, and Manual goes out with `update_organization` of o2. | Same name, on the page: sent at once. |
| `a36b_theSettingOfTheOrganization` (A36bLimitWaitTests) | The setting's words and choices; a pick of the value that shows sends nothing, the other is sent; the owner's value shows. | Same name and file, on the page's row (`AccountChangeSettingView` went with the sheet). |
| `a910_aSheetOfTheListCoversTheDockWindowAndEscapeClosesIt` (A910WorkAndTerminalsInDockTests) | A sheet of the list covers the dock window, takes the keyboard, and Escape closes it. | Same name, on "Add a project" (picture `a910-add-project-sheet-graphite.png`). |

## Retired

No whole test of behavior. These assertions were of the sheet's frame or chrome alone, and went with it:

- `a15_…SendsActions`: `Snapshotter.png(of: sheet, size: OrganizationSettingsSheet.size)` and "the sheet never changes its
  own form" (a page has no form of its own; the picture is the page now).
- `a16_anErrorOfTheHost…`: the error label inside the sheet, left of "Cancel" on the row of its buttons
  (`WorkShellID.sheetError`, gone with the overlay's error line).
- `a16_eachPanelOfTheFixtureDraws`: `card is OrganizationSettingsSheet && cardFrame.size == OrganizationSettingsSheet.size`.
- `a36b_theSettingCutsItsHelpAt300` (A36bExtraTests): the setting view's help cut with "…" at a width of 300; the
  page's description wraps.
- `a36b_theSettingOfTheOrganization`: the pop-up 140 wide at the right edge, and its picture on a black page.

## New, prefix `a949_` (A949AccountPageTests)

- `a949_thePageShowsTheOrganizationItsAccountsAndGitHubAsTheSheetDid`
- `a949_withNoGitNameThePersonIsGitHubsAccountAndWithNeitherThereIsNone`
- `a949_eachRowSendsWhatTheSheetSentWhenItsEditEnds` (typing sends nothing; a second change before the host's update
  keeps the first; the same value written another way sends nothing)
- `a949_aRefusedValueAndTheHostsErrorShowOnTheirRow`
- `a949_aNewLoginShowsItsTerminalInTheWindowInFrontAndThePageStays`
- `a949_changeAccountAtALimitOnAccountAndUsageWritesTheSameSetting`
- `a949_everyOpenerOpensAccountWithItsOrganizationAndTheLinkOpensAgents` (the list's heading, the review's
  "Organization settings", "Open Agents")
- `a949_theToolsOfTheOrganizationAreReadAndSetAsTheSheetsToolsTabDid`
- `a949_theUsagePageShowsTheSwitchForTheSelectedWorkspacesOrganization`
- `a949_aFieldTypedForOneOrganizationNeverWritesAnotherThroughThePicker`
- `a949_aChangeOfTheSelectedWorkspaceEndsAnEditForItsOrganizationAndDropsTheRest`
- `a949_nothingTypedSurvivesTheWindowsCloseAndAnAnswerOfThatVisitShowsNothing`
- `a949_aMachineThatIsNotConnectedHasItsRowsOff`
- `a949_theSearchAndTheCommandBarFindTheRowsAsAccount`
- `a949_thePageDrawsInThreeThemes` (pictures in `/tmp/a949-shots/`)

## Card A949b: what A949's check found

- Retired: `a15_theWordsForALogin` (A15OrganizationSettingsTests), with `OrganizationForm.loginText`, which only it
  used (the page's login menu has its own words: the login's name, its account as the note).
- `a15_removingTheOnlyAccountLeavesAnEmptyList` and `a949_eachRowSendsWhatTheSheetSentWhenItsEditEnds`: a removal is
  asked first; they press "Remove" in the question under the row.
- `a949_theSearchAndTheCommandBarFindTheRowsAsAccount`: the command bar's rows are read from the bar's own source
  (`pageRows`, "Category: Label") without opening it, whose field would take the keyboard.

New, prefix `a949b_` (A949bAccountFixesTests):

- `a949b_removingAnAccountAsksFirst` (Cancel sends nothing; Remove sends the list without it)
- `a949b_aSlowNewLoginAnswerNeverUndoesASelectionMadeSince` (another workspace selected, or another organization
  shown, before the answer: the selection stays, the row says where the terminal is)
- `a949b_theUsageRowAndTheResultsForgetAVisitsNote`
- `a949b_aChangeWhileTheHostIsAwaySaysSoAndReturnSendsItLater`
- `a949b_thePickerKeepsEachOrganizationsErrorOnItsWay`
- `a949b_theToolsAreReadOnlyWhileThePageShowsThem`
- `a949b_theHostsTokenShowsNowhere`
- `a949b_theOrganizationRowIsFoundOnlyWithSeveralAndTheOrdinalsReadRight`
