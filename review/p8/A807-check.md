# Check of card A807 (commit 464f39ee)

Counts: 0 blocker, 0 major, 2 minor.

Scope respected: only `PhoneMoveRows.detail(of:)` in `WorkspacesScreen.swift`, one new `case` inside the `switch` of `PhoneRoot.workspace(_:on:chats:facts:now:)`, and the new `A807ExtraTests.swift` changed. The acceptance test is unchanged. No `notBuilt("A807")` is left (only the acceptance test's comment names it). No force unwrap, `try!`, `@unchecked Sendable` or `nonisolated(unsafe)` in the diff. The `?? detail` avoids an unwrap; `try #require` is in tests only.

Tests: `swift test --package-path apple/PhoneApp --filter a807` ran once, after no gate was running: 3 of 3 pass (`a807_movingAndMovedRows`, `a807_movingWithAChatThatNeedsTheOwnerStillSaysMoving`, `a807_movedRowKeepsItsIdentityAndChatDot`).

## Findings

1. **minor**: `apple/PhoneApp/Sources/PitwallPhoneUI/PhoneRoot.swift:1014-1016`. The move case replaces the line only. `state` stays the dot of the chats, so a `MOVING` or `MOVED` row can still show the state "Needs you".
   - Evidence: the builder's own case (`A807ExtraTests.swift:24-32`: `MOVING`, a chat with `requiresAction` and `pendingApprovals = 1`) gives `row.state == .needsYou`, because `AgentDot.of(chat:)` returns `.needsYou` when `pendingApprovals > 0`. The row then has an orange dot and a semibold name, draws "Moving" in orange (`WorkspacesScreen.swift:265-271`), sorts first in the list (`PhoneRoot.before`, by `state.rawValue`), and VoiceOver reads "Needs you, <name>, Moving, …" (`WorkspacesScreen.swift:320`). An approval answered from there is refused by the host (`this workspace is moving`, 7.12). The test checks only `detail`, so it passes. The card's own reason, "(the move stopped its chats)", points the other way.
   - Why only minor: the card and the doc comment of `PhoneMoveRows` name only the line ("uses it before the line of the dot"). 7.3 step 1 ends pending approvals when `MOVING` starts, so "Needs you" comes only from a stale chat row. The states that can really happen there are idle and unread (blue, strong). The lead decides whether the dot should follow the move too.
   - Smallest fix, if wanted (inside the allowed `switch`, colors already in `PhoneAgentState`): in that case also set `state = space.state == .moving ? .working : .idle` (like `.settingUp` sets `.working`, and a moved workspace is dim on the Mac). Then add `#expect(row.state != .needsYou)` to `a807_movingWithAChatThatNeedsTheOwnerStillSaysMoving`.

2. **minor**: `apple/PhoneApp/Tests/PitwallPhoneUITests/A807ExtraTests.swift:35-44` (`a807_movedRowKeepsItsIdentityAndChatDot`). The test does not show what the card asks: "the row of a `MOVED` workspace opens nothing new on the phone that it did not open before".
   - Evidence: it compares 3 fields of the row (`id`, `state`, `name`) between `MOVED` and `READY`. It leaves out `branch`, `folder`, `group`, `machine`, `created` and `ageSeconds`. What a tap opens (`onOpen` → `.chat(recordID:workspaceID:)`, then `PhoneRoot.chatValues` / `terminalValues` / `terminalTabs`) is never reached.
   - Smallest fix: compare the whole row with the line put back (`var same = moved; same.detail = ready.detail; #expect(same == ready)`; `PhoneWorkspace` is `Equatable`). Also compare `PhoneRoot.terminalTabs(on:workspaceID:watched:)` (or the `tabs` of `chatValues`) for the same host in `MOVED` and in `READY`.

## Checked, no finding

- **No move command, no control for one.** Nothing in `apple/PhoneApp/Sources` builds a move command (`preview_move`, `move_out_prepare`, `move_in_begin`, `move_cancel`, `move_*_finish`, `move_read`, `move_write`), and no button, menu or link offers one. The phone sends only `send_prompt`, `answer_approval`, `interrupt_chat`, `resize_terminal`, `set_presence`, terminal input, watch/unwatch and push registration.
- **What the owner can do from the row, as allowed by the card.** A `MOVING` or `MOVED` row still opens the chat screen it opened before: composer, approvals, Stop, and the terminal button for a listed terminal. The host refuses those commands with the texts of 7.12, and 7.3 step 2 closes the terminals. The card accepts this ("opens nothing new … its chats answer with the refusal of the host"), and the commit adds nothing new to open.
- **Words.** `detail(of:)` gives exactly "Moving" and "Moved", and `nil` for every other state. In `PhoneRoot.workspace` the case comes before `.settingUp`, `.failed` and `default`; `WorkspaceList.status` maps both states to `.other`, so no other row changes. The A701 and A708 rows are untouched.
- **Both rows stay listed.** `isListed` is unchanged, and the acceptance test asserts it.
- **Look.** No color, font, size or view changed. The only change is the line string, and it keeps the color that `detailColor` already gives it.
- **Style.** `case _ where PhoneMoveRows.detail(of:) != nil` calls the function twice, and its `?? detail` is never used. Given that the card limits the edit to the `switch`, this is acceptable; it is not a finding.
