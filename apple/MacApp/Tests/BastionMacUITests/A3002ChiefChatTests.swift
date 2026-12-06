import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A3002 (CONTRACTS-30.md 10.3): in a chat of the Mac app, the
// strip of what Chief does above the message box, who wrote each prompt,
// and the level chip of a workspace. Each from the fixture's host of Chief
// (`A3002HarnessTests.swift`), with a pinned clock.

private let second: UInt64 = 1000

// MARK: - The strip in a thread

@MainActor @Test func a3002_aThreadShowsEachKindOfRow_withItsButtons_aboveTheMessageBox() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    let pane = harness.pane

    // The plans at the top, then the failure of the last minute, the draft, and the held action nearest the box.
    #expect(
        harness.rowIDs == [
            ChiefSamples.proposedPlanID, ChiefSamples.changedPlanID, ChiefSamples.failedActionID, ChiefSamples.draftActionID,
            ChiefSamples.heldActionID,
        ])
    let held = try #require(harness.row(ChiefSamples.heldActionID))
    #expect(held.headText == "Sends in 3 s  → Bastion / beijing / Fix the login")
    #expect(held.bodyText == "Run the login tests again and paste what fails.", "the first line of its text")
    #expect(held.buttons.map(\.title) == ["Undo"] && isShown(pane, ChiefStripID.ring(ChiefSamples.heldActionID)))
    let draft = try #require(harness.row(ChiefSamples.draftActionID))
    #expect(draft.headText == "Draft  → Bastion / tokyo / Billing page")
    #expect(draft.bodyText == "The owner wants the totals in euros, with two decimals.")
    #expect(draft.buttons.map(\.title) == ["Send", "Edit", "Drop"])
    let failed = try #require(harness.row(ChiefSamples.failedActionID))
    #expect(failed.headText == "Failed  → fitfight / lisbon" && failed.bodyText == "The workspace lisbon is archived.")
    #expect(failed.buttons.isEmpty)
    let proposed = try #require(harness.row(ChiefSamples.proposedPlanID))
    #expect(proposed.headText == "Plan waits for your yes  3 workspaces, 1 at once, 3 PRs. 3 tasks.")
    #expect(proposed.bodyText == "Tidy the Talks page" && proposed.buttons.map(\.title) == ["Open"])
    #expect(harness.row(ChiefSamples.changedPlanID)?.headText.hasPrefix("Chief changed the plan") == true)
    // Every button of the strip has its ID.
    for id in [ChiefStripID.undo(ChiefSamples.heldActionID), ChiefStripID.send(ChiefSamples.draftActionID), ChiefStripID.open(ChiefSamples.changedPlanID)] {
        #expect(find(pane, id) is ChiefStripButton, "\(id)")
    }

    // It grows upward from the box, four rows high at most, then scrolls; the list ends above it.
    let strip = topFrame(pane.chiefStrip, in: pane)
    let box = topFrame(try #require(find(pane.composer, ComposerID.box)), in: pane)
    #expect(abs(strip.maxY + Theme.ChiefChat.bottom - box.minY) < 1)
    #expect(strip.height == 4 * Theme.ChiefChat.rowHeight + 3 * Theme.ChiefChat.rowGap && pane.chiefStrip.scrolls)
    #expect(abs(strip.width - box.width) < 1, "as wide as the box")
    #expect(topFrame(pane.list, in: pane).maxY <= strip.minY)
    // The bottom is in view: the held action, nearest the box, shows whole.
    let heldFrame = held.convert(held.bounds, to: pane)
    #expect(heldFrame.maxY <= strip.maxY + 0.5 && heldFrame.minY >= strip.minY - 0.5)

    // The thread of the walk: its running plan, and nothing else.
    harness.show(ChiefSamples.workspaceID, ChiefSamples.planThreadID)
    #expect(harness.rowIDs == [ChiefSamples.planID])
    #expect(harness.row(ChiefSamples.planID)?.headText == "Running plan  " + ChiefSamples.plan().cost)
    #expect(!pane.chiefStrip.scrolls)
}

@MainActor @Test func a3002_openShowsThePlan_throughShowPlan() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    // The responder chain from the pane: a window whose content answers `showPlan`.
    final class Taker: FlippedView, ChiefActions {
        var plans: [String?] = []
        func showChief(_ sender: Any?) {}
        func showPlan(_ sender: Any?) { plans.append(ChiefAsk.planID(of: sender)) }
    }
    let taker = Taker(frame: harness.root.bounds)
    let window = try #require(harness.shell.window)
    window.contentView = taker
    taker.addSubview(harness.root)
    #expect(harness.click(ChiefStripID.open(ChiefSamples.changedPlanID)))
    #expect(taker.plans == [ChiefSamples.changedPlanID])
    #expect(harness.host.sent.isEmpty, "Open sends nothing to the host")
}

@MainActor @Test func a3002_aFailedRowLeavesAMinuteAfterItEnded() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    #expect(harness.rowIDs.contains(ChiefSamples.failedActionID))
    // It ended 20 s before the sample's moment: 41 s later it is gone.
    harness.clockMs = a3002Base + 41 * second
    harness.render()
    #expect(!harness.rowIDs.contains(ChiefSamples.failedActionID))
}

// MARK: - The strip in another chat

@MainActor @Test func a3002_aChatShowsItsDraftsAtChiefDrafts_andNoneAtYouSteer() throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    let pane = harness.pane
    #expect(harness.rowIDs == [ChiefSamples.draftActionID])
    let draft = try #require(harness.row(ChiefSamples.draftActionID))
    #expect(draft.headText == "Draft from Chief  “Get the login fix moving”", "the thread that wrote it")
    #expect(draft.buttons.map(\.title) == ["Send", "Edit", "Drop"])
    // Not the held action, nor the failure: those are the thread's.
    harness.show(A3002Place.beijing, A3002Place.beijingChat)
    #expect(harness.rowIDs.isEmpty && pane.chiefStrip.superview == nil)

    // At "You steer" the draft shows only in its thread: the strip takes no room.
    harness.show(A3002Place.tokyo, A3002Place.tokyoChat)
    harness.pane.toggleLevelMenu(animated: false)
    let menu = try #require(harness.pane.levelMenu)
    menu.card.rows.first { $0.choice.level == .youSteer }?.onPick?()
    harness.layout()
    #expect(harness.host.levels.map(\.level) == [.youSteer])
    #expect(harness.rowIDs.isEmpty && harness.pane.chiefStrip.superview == nil)
    #expect(harness.pane.list.frame.maxY == harness.pane.composer.frame.minY, "the list reaches the composer")
    // The draft is still the thread's.
    harness.show(ChiefSamples.workspaceID, ChiefSamples.threadID)
    #expect(harness.rowIDs.contains(ChiefSamples.draftActionID))
}

// MARK: - A click counts once

@MainActor @Test func a3002_undoSendAndDropEachGoOnce_onADoubleClick() throws {
    let host = A3002Host()
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID, host: host)
    defer { harness.close() }
    host.holds = true

    // Undo, twice: one command, and the row says "Sending…" with its button off until the host answers.
    #expect(harness.click(ChiefStripID.undo(ChiefSamples.heldActionID)))
    #expect(!harness.click(ChiefStripID.undo(ChiefSamples.heldActionID)))
    harness.chat.send(.undo(ChiefStripKey(hostID: a3002Host, id: ChiefSamples.heldActionID)), in: try #require(harness.chat.frontSlot))
    #expect(host.decisions.map(\.decision) == [.undo])
    #expect(harness.row(ChiefSamples.heldActionID)?.headText.hasPrefix(ChiefStripWords.sending) == true)
    #expect(harness.row(ChiefSamples.heldActionID)?.button(ChiefStripID.undo(ChiefSamples.heldActionID))?.isEnabled == false)
    host.release()
    harness.layout()
    #expect(!harness.rowIDs.contains(ChiefSamples.heldActionID), "undone: the host drops it")

    // Send of the draft, twice: one command, with no text (Chief's own).
    #expect(harness.click(ChiefStripID.send(ChiefSamples.draftActionID)))
    #expect(!harness.click(ChiefStripID.send(ChiefSamples.draftActionID)))
    #expect(!harness.click(ChiefStripID.drop(ChiefSamples.draftActionID)), "the row's buttons are all off")
    #expect(host.decisions.map(\.decision) == [.undo, .send] && host.decisions.last?.hasText == false)
    host.release()
    harness.layout()
    #expect(!harness.rowIDs.contains(ChiefSamples.draftActionID))

    // Drop, twice, in the chat it waits for: one command.
    let other = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { other.close() }
    other.host.holds = true
    #expect(other.click(ChiefStripID.drop(ChiefSamples.draftActionID)))
    #expect(!other.click(ChiefStripID.drop(ChiefSamples.draftActionID)))
    #expect(other.host.decisions.map(\.decision) == [.drop])
    other.host.release()
    other.layout()
    #expect(other.rowIDs.isEmpty && other.pane.chiefStrip.superview == nil)
}

@MainActor @Test func a3002_aRefusalShowsOnTheRowInTheHostsWords_andTheButtonsComeBack() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    harness.host.refuseNext = "The engine is restarting."
    #expect(harness.click(ChiefStripID.drop(ChiefSamples.draftActionID)))
    let row = try #require(harness.row(ChiefSamples.draftActionID))
    #expect(row.headText == "Not dropped: The engine is restarting.")
    #expect(row.button(ChiefStripID.send(ChiefSamples.draftActionID))?.isEnabled == true)
    // A second try goes, and works.
    #expect(harness.click(ChiefStripID.drop(ChiefSamples.draftActionID)))
    #expect(!harness.rowIDs.contains(ChiefSamples.draftActionID))
    #expect(harness.host.decisions.map(\.decision) == [.drop, .drop])

    // The host's own no: the second undo of an action that ran.
    harness.host.refuseNext = "This action does not wait for that any more."
    #expect(harness.click(ChiefStripID.undo(ChiefSamples.heldActionID)))
    #expect(harness.row(ChiefSamples.heldActionID)?.headText == "Not undone: This action does not wait for that any more.")
}

@MainActor @Test func a3002_anAnswerForARowThatIsGoneIsDropped() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    harness.host.holds = true
    harness.host.refuseNext = "This action does not wait for that any more."
    #expect(harness.click(ChiefStripID.undo(ChiefSamples.heldActionID)))
    // Meanwhile the hold ended: the host ran it, and the row leaves.
    var ran = try #require(harness.host.work.chief.action(ChiefSamples.heldActionID))
    ran.state = .done
    ran.endedMs = a3002Base + 3 * second
    harness.host.fold([.chiefActionUpserted(ran)])
    #expect(!harness.rowIDs.contains(ChiefSamples.heldActionID))
    // Its answer comes: nothing shows, and nothing is kept for it.
    harness.host.release()
    harness.layout()
    let key = ChiefStripKey(hostID: a3002Host, id: ChiefSamples.heldActionID)
    #expect(harness.chat.chief.marks.state(key) == .ready && !harness.rowIDs.contains(ChiefSamples.heldActionID))
    #expect(harness.pane.notice == nil)
}

// MARK: - An edit of a draft

@MainActor @Test func a3002_anEditIsSentWithTheNewText_andTheBoxGetsBackWhatTheOwnerHadTyped() async throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    let draftText = try #require(harness.host.work.chief.action(ChiefSamples.draftActionID)).text
    harness.type("A note of my own")

    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    #expect(harness.box == draftText, "the draft's text in the box")
    let row = try #require(harness.row(ChiefSamples.draftActionID))
    #expect(row.headText.hasPrefix(ChiefStripWords.editing) && row.buttons.map(\.title) == ["Send", "Cancel"])
    #expect(harness.host.sent.isEmpty, "Edit asks nothing of the host")

    // The owner changes it, and sends from the box.
    let mine = "The owner wants the totals in euros, with two decimals, and the VAT on its own line."
    harness.type(mine)
    try harness.returnKey()
    try await a35Until("the edited draft reached the host") { harness.host.decisions.count == 1 }
    harness.layout()
    #expect(harness.host.decisions.first?.decision == .send && harness.host.decisions.first?.text == mine)
    #expect(!harness.rowIDs.contains(ChiefSamples.draftActionID))
    #expect(harness.box == "A note of my own", "what he had typed comes back")
    #expect(harness.host.sent.count == 1, "the box sent no prompt of its own")
}

/// Review finding: the host answers a Send with the action as it ended; a `FAILED` one was not sent, and the
/// owner's edited words come back to the box, as his own.
@MainActor @Test func a3002_aSendThatRanAndFailed_givesTheOwnersWordsBack() async throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    let mine = "Totals in euros, please."
    harness.type(mine)
    harness.host.failNext = "The chat has 20 prompts that wait."
    try harness.returnKey()
    try await a35Until("the edited draft reached the host") { harness.host.decisions.count == 1 }
    harness.layout()
    #expect(harness.box == mine, "not sent: his words are back")
    #expect(!harness.rowIDs.contains(ChiefSamples.draftActionID))
}

/// Review finding: the box trims what it sends; Chief's own text, with white space at its end, still goes as
/// Chief's (5.2 step 5), not as the owner's.
@MainActor @Test func a3002_anEditSentWithNoChange_goesAsChiefsText() async throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    var draft = try #require(harness.host.work.chief.action(ChiefSamples.draftActionID))
    draft.text += "\n"
    harness.host.fold([.chiefActionUpserted(draft)])
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    try harness.returnKey()
    try await a35Until("the draft reached the host") { harness.host.decisions.count == 1 }
    #expect(harness.host.decisions.first.map { $0.decision == .send && !$0.hasText } == true, "no words of the owner")
}

@MainActor @Test func a3002_sendOfTheRowWhileItIsEdited_sendsTheBoxsText() throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    harness.type("Totals in euros, please.")
    #expect(harness.click(ChiefStripID.send(ChiefSamples.draftActionID)))
    #expect(harness.host.decisions.map(\.text) == ["Totals in euros, please."])
    #expect(harness.box.isEmpty && harness.rowIDs.isEmpty)
}

@MainActor @Test func a3002_aChangeOfChatEndsTheEdit_keepsTheDraft_andGivesTheBoxBack() throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    harness.type("Half a thought")
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    harness.type("Chief's text, changed a little")

    // Another chat, of another workspace: the edit ends there.
    harness.show(A3002Place.seoul, A3002Place.seoulChat)
    #expect(harness.box.isEmpty, "the other chat's box has its own text")
    harness.show(A3002Place.tokyo, A3002Place.tokyoChat)
    #expect(harness.box == "Half a thought")
    let row = try #require(harness.row(ChiefSamples.draftActionID))
    #expect(row.headText.hasPrefix(ChiefStripWords.draftHere) && row.buttons.map(\.title) == ["Send", "Edit", "Drop"])
    #expect(harness.host.sent.isEmpty, "nothing was sent, and the draft is the host's still")

    // Cancel ends it the same way.
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    #expect(harness.click(ChiefStripID.cancel(ChiefSamples.draftActionID)))
    #expect(harness.box == "Half a thought")
    // Saved drafts keep the owner's words, never Chief's.
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    harness.chat.saveDrafts()
    #expect(harness.chat.chief.edits[A3002Place.tokyoChat]?.before == "Half a thought")
}

@MainActor @Test func a3002_aDraftThatLeavesWhileEditedEndsTheEdit() throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    harness.type("Mine")
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    // The workspace was archived: the engine dropped the draft.
    var dropped = try #require(harness.host.work.chief.action(ChiefSamples.draftActionID))
    dropped.state = .dropped
    harness.host.fold([.chiefActionUpserted(dropped)])
    harness.layout()
    #expect(harness.rowIDs.isEmpty && harness.box == "Mine" && harness.chat.chief.edits.isEmpty)
}

@MainActor @Test func a3002_anEditEndsWhenItsWorkspaceLeavesChiefDrafts_andTheMenusKeysAreNotTheChats() throws {
    let harness = A3002Chat(A3002Place.tokyo, A3002Place.tokyoChat)
    defer { harness.close() }
    harness.type("Mine")
    #expect(harness.click(ChiefStripID.edit(ChiefSamples.draftActionID)))
    harness.pane.toggleLevelMenu(animated: false)
    // Return while the menu is open is the menu's: the chat takes no key then.
    let window = try #require(harness.shell.window)
    let key = try #require(
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    #expect(!harness.chat.handleKey(key))
    try #require(harness.pane.levelMenu).card.rows.first { $0.choice.level == .youSteer }?.onPick?()
    harness.layout()
    #expect(harness.rowIDs.isEmpty && harness.box == "Mine" && harness.chat.chief.edits.isEmpty)
    #expect(harness.host.decisions.isEmpty, "the draft stays the thread's")
}

// MARK: - The ring

@MainActor @Test func a3002_theRingAtFiveTwoAndZeroSeconds_onTheHostsClock() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    let held = try #require(harness.host.work.chief.action(ChiefSamples.heldActionID))
    #expect(held.runsAtMs == held.createdMs + 5 * second)
    // This Mac's clock is 90 s behind the host's: the ring counts on the host's.
    harness.chat.hostClockOffset = { _ in 90 }
    func at(_ hostMs: UInt64) throws -> (String, Double, Bool) {
        harness.clockMs = hostMs - 90 * second
        harness.render()
        harness.pane.chiefStrip.refreshClock()
        let row = try #require(harness.row(ChiefSamples.heldActionID))
        let ring = try #require(find(harness.pane, ChiefStripID.ring(ChiefSamples.heldActionID)) as? ChiefStripRing)
        return (row.headText, ring.left, row.button(ChiefStripID.undo(ChiefSamples.heldActionID))?.isEnabled ?? false)
    }
    let five = try at(held.createdMs)
    #expect(five.0.hasPrefix("Sends in 5 s") && five.1 == 1 && five.2)
    let two = try at(held.createdMs + 3 * second)
    #expect(two.0.hasPrefix("Sends in 2 s") && abs(two.1 - 0.4) < 0.001 && two.2)
    let late = try at(held.createdMs + 4_200)
    #expect(late.0.hasPrefix("Sends in 1 s"), "rounded up: never 0 before the end")
    let zero = try at(held.runsAtMs)
    #expect(zero.0.hasPrefix(ChiefStripWords.sending) && zero.1 == 0 && !zero.2)
    // Long after (the Mac slept): still "Sending…" until the host says DONE.
    let after = try at(held.runsAtMs + 60 * second)
    #expect(after.0.hasPrefix(ChiefStripWords.sending) && !after.2)

    // The row's words, as a value.
    var row = ChiefStripRow(
        key: ChiefStripKey(hostID: a3002Host, id: "a"), kind: .held(createdMs: 0, runsAtMs: 5000), place: "", text: "")
    #expect(row.label(nowMs: 0) == "Sends in 5 s" && row.label(nowMs: 3000) == "Sends in 2 s" && row.label(nowMs: 5000) == "Sending…")
    #expect(row.ringLeft(nowMs: 0) == 1 && row.ringLeft(nowMs: 3000) == 0.4 && row.ringLeft(nowMs: 5000) == 0)
    row.state = .sending
    #expect(row.label(nowMs: 1000) == "Sending…" && row.ringLeft(nowMs: 1000) == 0 && !row.takesClick(nowMs: 1000))
}

// MARK: - Who wrote a prompt

@MainActor @Test func a3002_aPromptOfEachAuthor_withTheFirstLineOff() throws {
    let host = A3002Host()
    let harness = A3002Chat(A3002Place.sessions, A3002Place.sessionsChat, size: NSSize(width: 1000, height: 1400), host: host)
    defer { harness.close() }
    harness.states[A3002Place.sessionsChat] = a3002AuthorsState(host)
    harness.render()
    let rows = ChatRows.make(a3002AuthorsState(host), timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let users = rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }
    #expect(users.map(\.author) == [.bastion, .owner, .cli, .chief])
    let shown = shownText(harness.pane.list)
    for line in [A3002Words.bastion, A3002Words.cli, A3002Words.chief] {
        #expect(!shown.contains(line), "the first line is not drawn: \(line)")
    }
    #expect(shown.contains("Rebase on main before you push"))
    // A name above each bubble the owner did not write; none above his.
    for user in users {
        let line = find(harness.pane.list, ChiefStripID.author(user.id))
        if user.author == .owner {
            #expect(line == nil)
        } else {
            #expect(line?.accessibilityLabel() == "From \(user.author.name)", "\(user.author)")
        }
    }
    // Chief's mark, Bastion's gear.
    let chiefLine = try #require(find(harness.pane.list, ChiefStripID.author("prompt-s-p4")))
    #expect(chiefLine.subviews.contains { $0 is ChiefMarkGlyph })
    #expect(ChatListView.authorSymbol(.bastion) == "gearshape" && ChatListView.authorSymbol(.cli) == "terminal")
    // The bubble of another is drawn apart from the owner's own.
    func bubble(_ rowID: String) -> NSView? {
        func search(_ view: NSView) -> NSView? {
            if view.layer?.cornerRadius == Theme.Chat.bubbleRadius { return view }
            return view.subviews.lazy.compactMap(search).first
        }
        return find(harness.pane.list, ChatListID.row(rowID)).flatMap(search)
    }
    let owner = try #require(bubble("prompt-s-p2"))
    let chief = try #require(bubble("prompt-s-p4"))
    #expect(owner.layer?.backgroundColor != chief.layer?.backgroundColor && chief.layer?.borderWidth == 1)

    // A prompt of Chief that waits says so, without its line.
    let queue = harness.pane.composer.model.queue
    #expect(queue.map(\.author) == [.chief] && queue.first?.text == "Then start task 2: show the last sign-in on the Account page.")
    #expect(shownText(harness.pane.composer).contains("Chief · "))

    // An agent's prompt, in the nested chat its tool made: its name, no line to take off.
    harness.states[A3002Place.reviewChat] = a3002NestedState(host)
    harness.show(A3002Place.sessions, A3002Place.reviewChat)
    #expect(find(harness.pane.list, ChiefStripID.author("prompt-n-p1"))?.accessibilityLabel() == "From An agent")

    // A voice message is whole: its line is a head, smaller and quiet.
    harness.states[ChiefSamples.threadID] = a3002ThreadState(host)
    harness.show(ChiefSamples.workspaceID, ChiefSamples.threadID)
    #expect(find(harness.pane.list, ChiefStripID.author("prompt-t-p2"))?.accessibilityLabel() == "From By voice")
    let head = try #require(find(harness.pane.list, ChiefStripID.voiceHead("prompt-t-p2")))
    #expect(shownText(head) == A3002Words.voice)
    let headView = try #require(head.subviews.first as? NSTextView)
    let headFont = try #require(headView.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(headFont.pointSize < Theme.Chat.userTextSize)
}

@MainActor @Test func a3002_aWakeIsFoldedToItsFirstEvent_andOpensOnAClick() throws {
    let host = A3002Host()
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID, size: NSSize(width: 1000, height: 1400), host: host)
    defer { harness.close() }
    harness.states[ChiefSamples.threadID] = a3002ThreadState(host)
    harness.render()
    let rowID = "prompt-t-p3"
    var row = try #require(find(harness.pane.list, ChatListID.row(rowID)))
    #expect(shownText(row).contains("13 of the 14 login tests pass"))
    #expect(!shownText(row).contains("lisbon"), "the others are folded")
    #expect(text(row, ChiefStripID.fold(rowID)) == "2 more events")
    let folded = row.frame.height

    #expect(press(harness.pane.list, ChiefStripID.fold(rowID)))
    harness.layout()
    row = try #require(find(harness.pane.list, ChatListID.row(rowID)))
    #expect(shownText(row).contains("lisbon") && shownText(row).contains("the owner wrote there"))
    #expect(text(row, ChiefStripID.fold(rowID)) == "Show less" && row.frame.height > folded)
    #expect(harness.host.sent.isEmpty)

    #expect(press(harness.pane.list, ChiefStripID.fold(rowID)))
    harness.layout()
    #expect(!shownText(try #require(find(harness.pane.list, ChatListID.row(rowID)))).contains("lisbon"))

    // Out of a thread (a prompt of a plan in a chat of a lane) nothing is folded.
    var lane = A3002Log(at: a3002Base)
    lane.prompt("w1", author: "bastion", "\(A3002Words.bastion)\n\n" + A3002Words.wakeLines.joined(separator: "\n"), at: a3002Base)
    harness.states[A3002Place.seoulChat] = lane.state(of: try #require(host.work.chats.first { $0.chatID == A3002Place.seoulChat }))
    harness.show(A3002Place.seoul, A3002Place.seoulChat)
    #expect(find(harness.pane.list, ChiefStripID.fold("prompt-w1")) == nil)
    #expect(shownText(harness.pane.list).contains("lisbon"))
}

@MainActor @Test func a3002_theRowsOfAWakeAndOfAVoiceMessage() {
    var log = A3002Log(at: a3002Base)
    log.prompt("w", author: "bastion", "\(A3002Words.bastion)\n\n" + A3002Words.wakeLines.joined(separator: "\n"), at: a3002Base)
    log.prompt("one", author: "bastion", "\(A3002Words.bastion)\n\nOnly one event.", at: a3002Base)
    log.prompt("v", author: "voice", "\(A3002Words.voice)\n\nmerge it", at: a3002Base)
    let rows = ChatRows.make(log.state(of: BNChat()), timeZone: .gmt, locale: Locale(identifier: "en_US_POSIX"))
    let users = rows.compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }
    #expect(users.count == 3)
    #expect(users[0].events.count == 3 && users[0].events[0] == ChatMarkdown.blocks(A3002Words.wakeLines[0]))
    #expect(users[0].headBlocks == 0)
    #expect(users[1].events.isEmpty, "one event: nothing to fold")
    #expect(users[2].headBlocks == 1 && users[2].events.isEmpty)
    #expect(users[2].blocks.first == ChatMarkdown.blocks(A3002Words.voice).first)
}

// MARK: - The level chip

@MainActor @Test func a3002_theChipAtEachLevel_itsMenu_andTakeBack() throws {
    let harness = A3002Chat(A3002Place.seoul, A3002Place.seoulChat)
    defer { harness.close() }
    let pane = harness.pane
    let chip = pane.levelChip
    #expect(chip.superview === pane && chip.text == "You steer")
    #expect(chip.subviews.contains { ($0 as? ChiefMarkGlyph)?.isHidden == true }, "no mark at You steer")
    // On the row of the stage, at the right of the column.
    let column = min(Theme.Chat.columnWidth, pane.bounds.width)
    let right = ((pane.bounds.width - column) / 2).rounded() + column - Theme.Chat.sidePadding
    #expect(abs(chip.frame.maxX - Theme.ChiefChat.chipPaddingX - right) < 1)
    #expect(topFrame(pane.list, in: pane).minY >= chip.frame.maxY)

    // Its menu: the three levels with their meaning, the one in use checked.
    pane.toggleLevelMenu(animated: false)
    var menu = try #require(pane.levelMenu)
    #expect(chip.isOpen && find(harness.root, LevelChipID.menu) === menu)
    #expect(text(harness.root, LevelChipID.menuTitle) == LevelChipModel.title)
    #expect(menu.card.choices.map(\.title) == ["You steer", "Chief drafts", "Chief steers"])
    #expect(menu.card.choices.map(\.meaning) == WorkspaceLevels.all.map(WorkspaceLevels.meaning))
    #expect(menu.card.choices.map(\.current) == [true, false, false])
    for level in WorkspaceLevels.all { #expect(find(harness.root, LevelChipID.row(level)) != nil) }
    // Under the chip, its right on the chip's right, and the rows fit the card.
    let card = menu.card.convert(menu.card.cardRect, to: harness.root)
    let chipFrame = chip.convert(chip.bounds, to: harness.root)
    #expect(card.minY >= chipFrame.maxY && abs(card.maxX - chipFrame.maxX) < 1)
    for row in menu.card.rows { #expect(card.contains(row.convert(row.bounds, to: harness.root))) }

    // The keys of a menu: ↓ twice and Return picks "Chief drafts".
    #expect(menu.handleKey(125) && menu.handleKey(125) && menu.handleKey(36))
    harness.layout()
    #expect(harness.host.levels.map(\.level) == [.chiefDrafts] && pane.levelMenu == nil)
    #expect(chip.text == "Chief drafts")
    #expect(chip.subviews.contains { ($0 as? ChiefMarkGlyph).map { !$0.isHidden && $0.outlined } == true }, "the mark outlined")

    // Escape closes it, and sends nothing.
    pane.toggleLevelMenu(animated: false)
    menu = try #require(pane.levelMenu)
    #expect(menu.handleKey(53) && pane.levelMenu == nil && harness.host.levels.count == 1)

    // A click on "Chief steers".
    pane.toggleLevelMenu(animated: false)
    menu = try #require(pane.levelMenu)
    let steers = try #require(find(harness.root, LevelChipID.row(.chiefSteers)) as? LevelMenuRow)
    #expect(steers.accessibilityPerformPress())
    harness.layout()
    #expect(chip.text == "Chief steers")
    #expect(chip.subviews.contains { ($0 as? ChiefMarkGlyph).map { !$0.isHidden && !$0.outlined } == true }, "the mark filled")

    // At "Chief steers" the first row is "Take back": "You steer".
    pane.toggleLevelMenu(animated: false)
    menu = try #require(pane.levelMenu)
    #expect(menu.card.choices.first?.title == "Take back" && menu.card.choices.count == 4)
    #expect(find(harness.root, LevelChipID.takeBack) === menu.card.rows.first)
    #expect(try #require(find(harness.root, LevelChipID.takeBack) as? LevelMenuRow).accessibilityPerformPress())
    harness.layout()
    #expect(harness.host.levels.map(\.level) == [.chiefDrafts, .chiefSteers, .youSteer])
    #expect(chip.text == "You steer" && harness.host.work.level(ofWorkspace: A3002Place.seoul) == .youSteer)
    // The level in use again sends nothing.
    pane.toggleLevelMenu(animated: false)
    try #require(pane.levelMenu).card.rows.first?.onPick?()
    #expect(harness.host.levels.count == 3)
}

@MainActor @Test func a3002_aPickIsOnItsWayUntilTheHostAnswers_andANoShowsAboveTheBox() throws {
    let harness = A3002Chat(A3002Place.seoul, A3002Place.seoulChat)
    defer { harness.close() }
    harness.host.holds = true
    harness.pane.toggleLevelMenu(animated: false)
    try #require(harness.pane.levelMenu).card.rows[2].onPick?()
    harness.layout()
    #expect(harness.pane.level?.sending == true && !harness.pane.levelChip.isEnabled)
    harness.pane.toggleLevelMenu(animated: false)
    #expect(harness.pane.levelMenu == nil, "no menu while a pick is on its way")
    harness.host.refuseNext = "The workspace is archived."
    harness.host.release()
    harness.layout()
    #expect(harness.pane.level == LevelChipModel(level: .youSteer, sending: false))
    #expect(harness.pane.notice?.contains("The workspace is archived.") == true)
}

@MainActor @Test func a3002_noChipNorStageInChiefsWorkspace_noChipInAPlainFolder_norOnAHostWithNoChief() throws {
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID)
    defer { harness.close() }
    #expect(harness.pane.level == nil && harness.pane.levelChip.superview == nil)
    #expect(harness.pane.progress == nil)
    harness.show(A3002Place.notesFolder, A3002Place.notesChat)
    #expect(harness.pane.level == nil && harness.pane.levelChip.superview == nil)
    harness.show(A3002Place.beijing, A3002Place.beijingChat)
    #expect(harness.pane.level?.level == .chiefSteers)
    // A host older than part 30 says no level and holds nothing of Chief.
    harness.host.work.chief = ChiefState()
    for index in harness.host.work.workspaces.indices { harness.host.work.workspaces[index].level = .unspecified }
    harness.render()
    #expect(harness.pane.level == nil && harness.pane.levelChip.superview == nil && harness.rowIDs.isEmpty)
}

@MainActor @Test func a3002_theFixtureWindowHasNoChipUntilChiefIsThere() throws {
    let window = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { window.close() }
    let chat = try #require(window.chat)
    #expect(chat.pane.levelChip.superview == nil && chat.pane.chiefStrip.superview == nil, "the fixture of every other flag is as before")
    window.attachChiefSample()
    chat.render()
    #expect(chat.pane.level?.level == .youSteer)
    // Through the window's own way: the fixture's Chief answers.
    chat.pane.toggleLevelMenu(animated: false)
    try #require(chat.pane.levelMenu).card.rows[1].onPick?()
    chat.render()
    #expect(chat.pane.level?.level == .chiefDrafts)
    #expect(window.work?.hosts().first { $0.chip.id == Fixture.workHostID }?.work.level(ofWorkspace: Fixture.chatWorkspaceID) == .chiefDrafts)
}

// MARK: - A voice message is speech

/// The fonts of the text views under `root`.
@MainActor
private func a3002Fonts(_ root: NSView) -> [NSFont] {
    var fonts: [NSFont] = []
    if let text = root as? NSTextView, let storage = text.textStorage, storage.length > 0 {
        storage.enumerateAttribute(.font, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let font = value as? NSFont { fonts.append(font) }
        }
    }
    for child in root.subviews { fonts += a3002Fonts(child) }
    return fonts
}

@MainActor @Test func a3002_theFencedBlocksOfAVoiceMessageAreSpeech_quotedPassages_notCode() throws {
    let host = A3002Host()
    let harness = A3002Chat(ChiefSamples.workspaceID, ChiefSamples.threadID, size: NSSize(width: 1000, height: 1400), host: host)
    defer { harness.close() }
    harness.states[ChiefSamples.threadID] = a3002ThreadState(host)
    harness.render()
    let rowID = "prompt-t-p2"
    let row = try #require(find(harness.pane.list, ChatListID.row(rowID)))
    // Two passages: the owner's own words, then the voice agent's reading. No code anywhere in the bubble.
    let owners = try #require(find(row, ChiefStripID.voicePassage(rowID, 0)))
    let reading = try #require(find(row, ChiefStripID.voicePassage(rowID, 1)))
    #expect(shownText(owners) == "also the talks page, the button is too low on my phone, and I want to search my talks")
    #expect(shownText(reading) == "The owner wants the Talk button higher on small phones, and a search of his talks.")
    #expect(a3002Fonts(row).allSatisfy { !$0.fontDescriptor.symbolicTraits.contains(.monoSpace) })
    #expect(!shownText(row).contains("Copy"), "no header of a code block")
    // The chat's body font, as the rest of the bubble.
    let ownersFont = try #require(a3002Fonts(owners).first)
    func textView(_ root: NSView, containing words: String) -> NSTextView? {
        if let text = root as? NSTextView, text.string.contains(words) { return text }
        return root.subviews.lazy.compactMap { textView($0, containing: words) }.first
    }
    let labelView = try #require(textView(row, containing: "The voice agent's message"))
    let label = try #require(a3002Fonts(labelView).first)
    #expect(ownersFont.pointSize == label.pointSize && ownersFont.fontName == label.fontName)
    // The label line between them stays, and the head above them.
    #expect(shownText(row).contains("The voice agent's message (its reading of them, not his words):"))
    #expect(find(row, ChiefStripID.voiceHead(rowID)) != nil)
    // An accent bar at the left of each; the owner's words a little stronger than the agent's reading.
    func bar(_ passage: NSView) -> NSColor? {
        passage.subviews.first { $0.frame.width == Theme.Chat.quoteBarWidth }?.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))
    }
    #expect(bar(owners)?.alphaComponent == 1 && abs((bar(reading)?.alphaComponent ?? 0) - Theme.ChiefChat.voiceReadingBar) < 0.01)
    let ownersText = try #require(owners.subviews.compactMap { $0 as? NSTextView }.first)
    let readingText = try #require(reading.subviews.compactMap { $0 as? NSTextView }.first)
    #expect(ownersText.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Theme.Color.text)
    #expect(readingText.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == Theme.Color.soft)
    // Under the bubble's text, in the column of its words.
    #expect(owners.frame.minX == Theme.Chat.bubblePaddingX && reading.frame.minY > owners.frame.maxY)

    // Every other prompt keeps its code as code: the owner's, and Chief's.
    var log = A3002Log(at: a3002Base)
    log.prompt("c1", "Run this:\n\n```sh\nnpm test -- login\n```", at: a3002Base)
    log.answer("c1a", "Ran it.")
    log.prompt("c2", author: "chief", "\(A3002Words.chief)\n\n```sh\nnpm test -- login\n```", at: a3002Base + 60_000)
    harness.states[A3002Place.seoulChat] = log.state(of: try #require(host.work.chats.first { $0.chatID == A3002Place.seoulChat }))
    harness.show(A3002Place.seoul, A3002Place.seoulChat)
    for id in ["prompt-c1", "prompt-c2"] {
        let code = try #require(find(harness.pane.list, ChatListID.row(id)))
        #expect(a3002Fonts(code).contains { $0.fontDescriptor.symbolicTraits.contains(.monoSpace) }, "\(id)")
        #expect(findAll(code, prefix: "chief.author.voicePassage").isEmpty)
    }
}
