import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A945, items 1 to 3: in a workspace that moves or moved the
// app sends nothing for its chats (CONTRACTS-8.md 7.12): a click on an
// approval card, "Continue on" of the limit line, and "+" New chat; the
// reason shows above the composer, a draft in the box or not, and the draft
// stays; on the target of a move the reason names the source. Design 15's
// sample on the dock, joined to a host in memory, never on the screen.

private let tieRule = Fixture.chatIDs[0]

/// The hosts of `window` with the workspace of the sample changed.
@MainActor
private func a945Put(_ window: FixtureDock, _ hosts: [WorkHost], _ change: @escaping (inout PWWorkspace) -> Void) {
    let changed = hosts.map { host in
        var host = host
        host.work.workspaces = host.work.workspaces.map { workspace in
            guard workspace.workspaceID == Fixture.chatWorkspaceID else { return workspace }
            var moved = workspace
            change(&moved)
            return moved
        }
        return host
    }
    window.work.hosts = { changed }
    window.chat.hosts = { changed }
    window.refresh()
    window.root.layoutSubtreeIfNeeded()
}

/// The line above the composer of a pane: its text, `nil` while hidden.
@MainActor
private func a945Notice(_ pane: ChatPaneView) -> String? {
    guard let field = find(pane, ChatShellID.notice) as? NSTextField, !field.isHidden else { return nil }
    return field.stringValue
}

@MainActor @Test func a945_aMovedWorkspaceAnswersNothingMakesNoChatAndShowsItsReasonOverADraft() async throws {
    let window = try FixtureDock.chat(agents: true)
    let host = try await A929Host()
    let chat = window.chat
    window.connect(host.connection)
    chat.send(ChatTabsAction.select(tieRule))
    window.root.layoutSubtreeIfNeeded()
    var menus: [NSMenu] = []
    chat.popUpMenu = { menu, _ in menus.append(menu) }
    chat.nameOfHostID = { $0 == "host-studio" ? "Studio" : nil }
    let ready = window.work.hosts()
    do {
        let pane = chat.pane
        #expect(chat.shown?.chatID == tieRule && isShown(window.root, ChatBlockID.allow("req-1")), "the chat in front waits on an approval")
        // The owner has begun a prompt.
        let text = try #require(pane.composerText)
        text.string = "half a thought"
        text.didChangeText()

        a945Put(window, ready) {
            $0.state = .moved
            $0.movedToHostID = "host-studio"
        }
        // The reason above the composer, with the draft in the box; the draft stays.
        #expect(a945Notice(pane) == "Moved to Studio")
        #expect(pane.composerText?.string == "half a thought" && pane.composerText?.isEditable == false)
        // The card's Allow and Deny are off, with the reason (card A945b): a click sends nothing.
        for id in [ChatBlockID.allow("req-1"), ChatBlockID.deny("req-1")] {
            #expect(!press(window.root, id))
            #expect((find(window.root, id) as? NSControl)?.toolTip == "Moved to Studio")
        }
        // Sent anyway, as a click did before card A945b, the answer is not sent.
        chat.send(ChatListAction.answer(requestID: "req-1", allow: true))
        // "+" makes no chat, and the arrow's menu offers none: each agent is off, with the reason.
        #expect(await chat.newChat(inWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID) == nil)
        chat.send(ChatTabsAction.agentMenu)
        let menu = try #require(menus.last)
        let lines = menu.items.filter { ($0.representedObject as? String)?.hasPrefix("agentMenu.line.") == true }
        #expect(!lines.isEmpty && lines.allSatisfy { !$0.isEnabled })
        let notes = menu.items.filter { ($0.representedObject as? String)?.hasPrefix("agentMenu.note.") == true }.map(\.title)
        #expect(notes.count == lines.count && notes.allSatisfy { $0 == "Moved to Studio" })

        // Ready again: no line, the draft as it was, the composer and the menu on, and Allow answers.
        a945Put(window, ready) { _ in }
        #expect(a945Notice(pane) == nil)
        #expect(pane.composerText?.string == "half a thought" && pane.composerText?.isEditable == true)
        chat.send(ChatTabsAction.agentMenu)
        let again = try #require(menus.last)
        #expect(again.items.contains { ($0.representedObject as? String)?.hasPrefix("agentMenu.line.") == true && $0.isEnabled })
        #expect(press(window.root, ChatBlockID.allow("req-1")))
        try await a35Until("the answer of Allow") { await !host.requests().isEmpty }
        // The calls of a host leave in their order (card A929): a click of the moved workspace would have come first.
        #expect(await host.requests() == ["req-1"])
        #expect(await !host.host.commands.contains { if case .createChat? = $0.body { true } else { false } })
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a945_continueOnIsOffInAMovedWorkspaceAndWaitStaysOn() async throws {
    let bench = try await A35Bench(answer: { command in
        guard case .updateChat(let update)? = command.body else { return nil }
        var chat = PWChat()
        chat.chatID = update.chatID
        chat.account = update.account
        return .chat(chat)
    })
    do {
        let root = bench.root
        // The chat in front waits at its limit, as its host lists it.
        var hosts = bench.window.work.hosts()
        for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID {
            for chat in hosts[index].work.chats.indices where hosts[index].work.chats[chat].chatID == tieRule {
                hosts[index].work.chats[chat].state = .limitWait
            }
        }
        bench.chat.sampleState = { _ in nil }
        bench.chat.nameOfHostID = { $0 == "host-studio" ? "Studio" : nil }
        a945Put(bench.window, hosts) { _ in }
        #expect(isOn(root, LimitWaitID.continueOn("Claude Max 1")) && isOn(root, LimitWaitID.wait))

        a945Put(bench.window, hosts) {
            $0.state = .moving
            $0.movedToHostID = "host-studio"
        }
        let button = try #require(find(root, LimitWaitID.continueOn("Claude Max 1")) as? NSButton)
        #expect(!button.isEnabled && button.toolTip == "Moving to Studio")
        #expect(isOn(root, LimitWaitID.wait), "Wait only hides the line")
        // Its action, sent anyway, sends nothing.
        bench.chat.send(LimitWaitAction.continueOn(account: "Claude Max 1"))

        a945Put(bench.window, hosts) { _ in }
        #expect(press(root, LimitWaitID.continueOn("Claude Max 1")))
        try await a35Until("the turn is asked again") { await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count == 1 }
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update.account } else { nil } } == ["Claude Max 1"])
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}

@MainActor @Test func a945_onTheTargetTheReasonNamesTheSource() async throws {
    let window = try FixtureDock.chat()
    let chat = window.chat
    chat.nameOfHostID = { $0 == "host-studio" ? "Studio" : nil }
    let ready = window.work.hosts()
    for (source, reason) in [("host-studio", "Moving here from Studio"), ("host-gone", "Moving here"), ("", "Moving here")] {
        a945Put(window, ready) {
            $0.state = .moving
            $0.step = .moveIn
            $0.movedToHostID = ""
            $0.cameFromHostID = source
        }
        #expect(chat.movedReason(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID) == reason)
        #expect(a945Notice(chat.pane) == reason)
        #expect(chat.pane.composer.model.placeholder == reason && !chat.pane.composer.model.isEnabled)
    }
}
