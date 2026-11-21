# A948 the tests of the agents sheet and the servers sheet, moved to the Agents page

The sheets are gone: the agents of a host, their sub-agents and their MCP servers are the Settings window's Agents page (SwiftUI). A SwiftUI control cannot be found or pressed from a test, so a moved test drives what the page's controls call: the rows as the page shows them (`AgentEntryShown`), and the states the page draws and acts through (`AgentFormState`, `McpServersState`, `SubAgentsState`). Every assertion of behavior stays (what is sent, what is shown, what is refused); what asked only a sheet's frame, size, color or picture is retired.

## A40AgentsSheetTests.swift

- `a40_theAgentsSheet`: moved. The same five rows (`AgentsSheetModel` with their versions) as the page shows them: the page is "Agents"; names; the kind in the note; the command; the status (the version after the name, the rest in the note); a problem in amber (`noteIsProblem`); built in: no edit, no remove, and a command that does not change; used by chats: remove off and "Used by 2 chats"; the buttons of 18.1 ("Log in…", "Open a terminal", "Check again"); a refusal on its row. Retired: the sheet's size, its intro sentence ("The agents that a chat on Home Mac can run. Three are built in.": the page names the host in "Installed"'s aside), row heights, button frames, the picture's colors, "the view changes nothing itself". The presses (add, edit, remove, a line's button) are tested on the app: `a948_anAgentIsAddedEditedAndRemovedWithTheSheetsCommands`, `a948_logInInstallAndCheckAgainDoWhatTheSheetsButtonsDid`.
- `a40_theFormOfANewEntry`, `a40_theFormOfAnEntryThatExists`: unchanged. The form's view (`AgentEditSheet`) stays, because `A40TypingTests.swift` (not this card's file) builds it. The page's own form (`AgentFormState`) is tested in `a948_anAgentIsAddedEditedAndRemovedWithTheSheetsCommands`.

## A40ExtraTests.swift

- `a40_fortyRowsScrollInsideTheSheetAndDoneStays`: retired (the scroll and the frame of "Done" in the sheet; the page scrolls as every Settings page does).
- `a40_theButtonsInsideTheListAreFilledApartFromTheRow`: retired (the fill of the sheet's buttons against its rows).
- `a40_theNotesUnderTheFieldsShowTheirWholeText`: unchanged (the form's view stays).

## A403ServersSheetTests.swift

Each test drives `McpServersState`, as the page's controls do, in place of `McpServersSheet`:

- `a403_secretFieldShowsSetNeverValue`: "Set" and "Replace" (`isSet`), "Replace", the empty field, a typed value, "Save": `.setSecret` with it; after the save no field, no copy and no shown text holds it.
- `a403_validationMatchesContract`: unchanged (the form's rules).
- `a403_loginButtonOnlyForOauth`: the rows that can log in; "Log in" sends `.logIn` for an OAuth server only.
- `a403_removeAsksFirst`: "Remove" asks first, with its text; "Keep" sends nothing; only the confirmation's "Remove" sends `.remove`.
- `a403_addTurnsOffInOtherOrganizations`: "On in" for a new server; "Save" sends `.upsert` then `.setToolState` off in the other organizations; an edit has no "On in" and turns nothing off.
- `a403_listShowsOriginOnly`: the origin rule unchanged; the rows show the origin, never a path or a query.
- `a403_sheetRowsMatchTheFixture`: the rows unchanged; the page shows the model's rows and the row's error.

## A405SubAgentsTests.swift, A405ExtraTests.swift

Unchanged. `SubAgentsEditor` stays: the organization settings still show it (card A949 moves that sheet). The page's sub-agents are tested in `a948_aSubAgentIsAddedEditedAndRemovedThroughItsSection` with the same commands.

## A42WiringTests.swift (only the lines of the sheets)

- `a42_theAgentMenuChecksEachAgentAndMakesAChatOfTheChosenOne`: "Manage agents…" opens the Agents page with the host of the menu (`part5.openAgentsPage`), and no sheet, in place of the sheet's heading.
- `a42_newSessionChooseModelManageAgentsAndRetry`: the notice's "Manage agents…" opens the Agents page with the chat's host, no sheet; "Done" is gone.
- `a42_theAgentsSheetAddsEditsAndRemovesAnEntry`: the same steps and assertions on the page's rows (`agentsSection`) and form (`AgentFormState`): the rows, the answers of `check_agent`, "Not installed", "Log in…"; add, edit, remove with `upsert_agent` and `remove_agent` as before; the refusal on the row and its end; "Log in…" of a provider: the line of 17.3, and the form closes. Retired: the picture `a42-agents.png` of the sheet.

## Not this card's files

- `A713aPairingWiringTests.swift`, `a713a_throughAppModel`, lines 1121-1122: `app.openServersSheet(onHost:)` was "another sheet of the window" that holds the pairing sheet back. No sheet opens now (the Agents page opens instead), so `pairing.otherSheetIsOpen()` is false there. The test needs another sheet for that step (for example `app.openAddMachine()`).
- `A40TypingTests.swift` builds `AgentEditSheet`, which keeps that view in the app though the page no longer shows it. Retiring that test lets `AgentEditSheet` go.
