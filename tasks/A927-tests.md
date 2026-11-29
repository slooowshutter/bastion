# A927: the tests of the project's sheet, moved to the Projects page

The sheet (`ProjectSettingsSheet`) is gone: a project's settings are the Settings window's Projects page. Each test
below kept its assertions of behavior (what is sent, what is shown, what is refused); only how it opens the view
and where it finds a control changed. The page is drawn by `A927Window` (`A927Support.swift`), never on the
screen; its text fields are `NSTextField`s with the sheet's identifiers (`ProjectSettingsID`), so `type()` and
`text()` work as before; a switch and a menu are SwiftUI, so a test calls what their click calls
(`ProjectsSource.set`). What the page sends is kept in `A927Rig.actions`, as the sheet's `onAction` kept it, and a
host in memory (`A927Host`) gets the commands.

A row of the page saves when its edit ends (Return, or leaving the field), so the sheet's "Save" is the end of an
edit, and its "Cancel" has no counterpart (nothing is pending on a page). A list is one line with commas, where the
sheet had one line for each item.

## Moved

| Test (file) | The behavior it proves | Where it is now |
| --- | --- | --- |
| `a14_theSheetShowsTheFormAndSendsActions` (A14ProjectSettingsTests) | The view shows the form; typing sends the form with the new value and never changes the view's own form; the save sends the form's command; a form with a problem names it and saves nothing. | `a14_thePageShowsTheFormAndSendsActions`, same file. "From bastion.json." is said by the page's line "Saved in bastion.json…", which needs no note then (`sourceNote` nil); "Save" is the end of the edit (the host gets `typed.update()`); "Cancel" is left out. |
| `a14_aChangeOfTheCopyListSendsTheWholeForm` (A14ExtraTests) | A change of the copy list sends the whole form, and the view keeps its own. | Same name and file, on the page: typed as `.env*, secrets/key.pem`. |
| `a16_theSheetShowsTheTickOnlyForACommand` (A16ApprovalTests) | The tick shows only for a command; a click sends the form with the tick and the view keeps its own; the save sends the approval with the settings; a new command text goes out with no tick; the host's error shows where a problem shows; no command, no tick. | `a16_thePageShowsTheTickOnlyForACommand`, same file. The tick is the web's switch "Run it by itself", which saves at once; "no tick" is the switch off and disabled. |
| `a16_theSettingsOfAProjectGoToBastionJson` (A16WiringTests) | On a real engine: "No bastion.json yet", no tick without a command, a rename alone writes no file, a copy list lands in `bastion.json`, the host's refusal shows. | Same name; `Rig.openSettings` presses the heading's button and opens the page on the app; the refusal shows on the base branch's row. |
| `a16_aSetupCommandRunsByItselfOnlyAfterTheTick` (A16WiringTests) | On a real engine: the tick is off for a command nobody approved; ticked and saved, the next workspace runs it; the page shows the tick then. | Same name, the switch on the page. |
| `a16_aFailedWorkspaceHasABarAndIsDiscardedAfterTheQuestion` (A16WiringTests) | A shared folder that git tracks makes the step SHARED fail. | Same name: the shared folder typed on the page. |
| `a16_eachPanelOfTheFixtureDraws` (A16FixtureTests) | Each panel of the fixture draws, a sheet in the middle over a dimmed window. | Same name. `.project` now asserts no sheet over the window and the page's project (`settingsProject`). |
| `a16_thePanelAndTheSheetStayOverAModelChange` (A16FixtureTests) | A sheet and the list stay over a change of the model; Cancel closes the sheet. | Same name, on the organization's sheet. |
| `a910_aSheetOfTheListCoversTheDockWindowAndEscapeClosesIt` (A910WorkAndTerminalsInDockTests) | A sheet of the list covers the dock window, takes the keyboard, and Escape closes it. | Same name, on the organization's sheet (picture `a910-organization-sheet-graphite.png`). |

## Retired

No whole test. These assertions were of the sheet's frame or chrome alone, and went with it:

- `a14_…SendsActions`: `Snapshotter.png(of: sheet, size: ProjectSettingsSheet.size)` (the picture is the page now).
- `a16_…TickOnlyForACommand`: the tick 18 points above the rebuildable field, and "Save" inside the sheet's frame
  (the web's row order replaces the first: command, its switch, the rebuildable folders).
- `a16_eachPanelOfTheFixtureDraws`: `card is ProjectSettingsSheet && cardFrame.size == ProjectSettingsSheet.size`.

## New, prefix `a927_` (A927ProjectsPageTests)

- `a927_thePickerListsTheProjectsTheWorkspacesFirstAndChoosingOneShowsItsValues`
- `a927_aChangeOfTheBaseBranchSendsWhatTheSheetSentWhenItsEditEnds` (typing sends nothing; Return and leaving the field send once)
- `a927_anInvalidValueIsRefusedAsTheSheetRefusedItAndTheHostsErrorShowsOnItsRow`
- `a927_aProjectWithNoBastionJsonSaysSoAndOneWhoseHostIsOffHasItsRowsOff`
- `a927_theHeadingsButtonOpensProjectsWithThatProjectAndTheSearchFindsItsRows`
- `a927_thePageDrawsInThreeThemes` (pictures in `/tmp/a927-shots/`)
- `a927_aBaseBranchChangedOnThePageLandsInTheBastionJsonOfARealEngine`

## Tests of other files that this card broke, changed with the lead's leave (this change only)

- `A914WorkspacesLookTests.swift`, `a914_aHeadingFoldsAndUnfoldsItsGroup`: it expected a sheet after the heading's
  button. It now gives the controller a private Settings window as its opener (never the shared one on the screen)
  and expects that window at Projects, `settingsProject` and the page's project "p-fitfight", and no sheet. Its
  other assertions are as they were.
- `A906SettingsTests.swift`, `a906_aClickOnAThemeCardPutsItInFrontAndOutlinesIt` and
  `a906_theWindowIsInTheThemeInFrontAndFollowsAChangeAtOnce`: they sampled the side's ground at y 400, where the row
  "Keyboard shortcuts" is once Projects is built. They now sample it at `sideGround(model)`: halfway between the
  side's last section and "Restore the defaults", from the sidebar's own pages and group lines, so a page built
  later (Machines, Agents, Dashboard) moves the point instead of landing on it. They assert the same colors.

## Card A927b: what A927's check found

The page's switch is now an AppKit button (`ProjectsSwitch`) and its two menus keep the menu a click opens on an
anchor view with the row's identifier (`ProjectsMenuAnchor`), so the tests press them as a person does (the
switch's accessibility press, an item of the menu) instead of calling `ProjectsSource.set`. A list is one item for
each line again, as the sheet had it. Each "nothing sent" is proven by the page's actions (synchronous) or by the
host's next command in order, not by a wait. Changed in the tests above, their assertions kept:

- `a927_thePickerListsTheProjects…`, `a927_aChangeOfTheBaseBranch…`, `a927_anInvalidValueIsRefused…`,
  `a927_aProjectWithNoBastionJson…`: the menus and the switch pressed; lists with new lines; the host's update
  given (`A927Rig.apply`) where the next change must start from it; the sleeps replaced by counts and order.
- `a14_thePageShowsTheFormAndSendsActions`, `a14_aChangeOfTheCopyListSendsTheWholeForm`: lists with new lines; the
  refused list followed by a known command instead of a sleep; the refused form starts from the form sent.
- `a16_thePageShowsTheTickOnlyForACommand`, `a16_aSetupCommandRunsByItselfOnlyAfterTheTick`: the switch pressed;
  the host's update given before the next change.

New, prefix `a927b_` (A927bProjectsFixesTests):

- `a927b_aValueTypedForOneProjectNeverLandsInAnother` (the picker, a change of the selected workspace, the window
  closed then another project's gear)
- `a927b_anEditIsSavedWhenThePageGoes`
- `a927b_aListItemMayHoldAComma`
- `a927b_aSecondSaveBeforeTheHostsUpdateKeepsTheFirst` (and the switch waits for a command not saved or on its way)
- `a927b_aRefusedSaveCanGoAgainAndItsErrorShowsOnce`
- `a927b_spacesAroundABranchAreRefusedAsTheSheetRefusedThem`

## Card A927c: what A927b's re-check found

New, prefix `a927c_` (A927cProjectsFixesTests), each run first on A927b's code, where the first five failed:

- `a927c_aSavesFormEndsWithTheHostsAnswerSoAHandEditStays` (a saved form stayed the base after the host's update
  and a hand edit: the prefix alone sent the old command, approved)
- `a927c_aValueChangedBackBeforeTheHostsUpdateGoesToo` (`develop` → `release` → `develop` sent no settings the
  second time)
- `a927c_afterAHostsErrorTheSwitchWaitsForTheCommandTheOwnerSees` (the switch approved the old command while the
  field showed the refused new one); Escape then puts the host's command back and its error goes
- `a927c_theSwitchAndTheMenuActOnTheProjectTheyWereDrawnFor` (they acted on the project shown at the click)
- `a927c_aFieldThatClosesWithItsWindowSavesToItsOwnProject` (the save on close read the project once another
  was shown)
- `a927c_aProjectRemovedWhileTheOwnerTypesTakesItsTextWithIt` and
  `a927c_twoFieldsInARowThenAnotherProjectEachSaveToFitfight`: the re-check's paths (the first passed already)

Changed: `a14_thePageShowsTheFormAndSendsActions` (the refused form starts from the sent form as saved,
`asSaved()`); `a927b_aSecondSaveBeforeTheHostsUpdateKeepsTheFirst` (it waits, counting its looks, for the switch
to come on once the page has drawn the host's command).
