# F2A The engine question card and the nested chats in the window (finding 1 of the first code check)
Status: merged
Part: 4   Writer: the lead's fixer (Opus 5.5)

Fix finding 1 (the blocker) of `review/p4-code-check-1.md`: card A408 did not wire in what CONTRACTS-4.md 11.5 and 11.6 ask. Read those sections, card A407 (`tasks/A407.md`, the views it made: `EngineQuestionButtons`, `NestedRunRowView`, `NestedRuns.ordered`) and the finding.

1. An approval whose `server` is set (an engine question, CONTRACTS-4.md section 9) shows `EngineQuestionButtons` (Allow once, Always, Deny, only the options of the request; the server name) in place of the two old buttons, and the answer sends the chosen option (`ALLOW_ONCE`, `ALLOW_ALWAYS`, `DENY`) through `answerApproval`. Return and Escape keep their meaning (Allow once, Deny). An approval of the agent itself (no `server`) is unchanged.
2. A `nested_run` event becomes a `NestedRunRowView` row in the chat ("<agent> · <model> — <title>") that opens the nested chat.
3. Where the app lists the chats of a workspace, they are ordered with `NestedRuns.ordered`: a nested chat sits under its parent, indented by its depth; an orphan says "Started by another chat".
4. The head of a nested chat says "Started by <parent title>", with a link back to the parent.
5. The fixture mode gets one engine question (server `notion`, tool `search`) and one nested run in the sample chat, so that a screenshot shows them: add a fixture flag only if the fixture cannot show them otherwise.

Do not change the look of anything that exists (docs/TODO.md section 18): only these additions, in the style of design 15 and with `Theme` values.

You may change: `apple/PitwallKit/Sources/PitwallKit/Chat/ChatRows.swift`, `apple/PitwallKit/Sources/PitwallKit/Chat/NestedRuns.swift`, `apple/MacApp/Sources/PitwallMacUI/Chat/ChatBlockViews.swift`, `Chat/ChatListView.swift`, `Chat/ChatController.swift`, `Chat/ChatTabsView.swift`, `Chat/ChatPane.swift`, `Chat/NestedRunViews.swift`, `Work/WorkspaceListView.swift`, `AppModel.swift`, `Fixture/` and its JSON files, and new test files `apple/PitwallKit/Tests/PitwallKitTests/F2ATests.swift` and `apple/MacApp/Tests/PitwallMacUITests/F2ATests.swift`. Ignore rule 10 of AGENTS.md.

Tests (`f2a_` prefix): the engine question shows three buttons and sends `ALLOW_ALWAYS` on Always; an agent approval still shows its two buttons; a `nested_run` event gives a row that opens its chat; nested chats are ordered and indented; the head of a nested chat names its parent. Each fails on the old code.

Done when: `swift test --package-path apple/PitwallKit --filter "a40|f2a"` and `swift test --package-path apple/MacApp --filter "a2|a40|f2a"` pass, and `swift run --package-path apple/MacApp PitwallApp --fixture --screenshot /tmp/f2a.png` (with your flag if you added one) shows the engine question card and the nested run row: say which command makes that picture. Do not run the full gate; the lead runs it. Do not start sub-agents. Report: Done, Not done, Not sure.

Review: merged in round 2. Builder time of the first round: 1142 seconds. Two rounds (Opus). Round 1 drew an empty chat in the fixture picture; round 2 fixed the fixture, keeps nested_run events in ChatStore, reads --nested in main.swift, shows the tool title once. The lead's picture (--fixture --nested): the nested run row, the engine question card with Allow once, Always, Deny and the server name, the nested chat's tab after its parent. Fixer's runs: PitwallKit a40|a17|f2a 104 pass, MacApp a2|a40|f2a 184 pass.
