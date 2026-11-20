import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A945b, items 3 and 4: in a workspace that moves or moved
// (CONTRACTS-8.md 7.12) the buttons of its chats that would send are off,
// with the reason as their tooltip, and nothing is sent: an approval card of
// part 5, "Restore to here", the buttons under a notice that send (Retry,
// "Stop then retry", "Start a new session", "Check again", "Open a terminal
// there"), and a prompt of the app (the Rebase button). The buttons that send
// nothing for the workspace stay on. Design 15's sample with the agents of
// part 5, on the dock, joined to a host in memory, never on the screen.

private let tieRule = Fixture.chatIDs[0]
private let codexID = AgentSamples.codexChat.chatID
private let reason = "Moved to Studio"

/// The hosts of `window` with the workspace of the sample changed.
@MainActor
private func a945bPut(_ window: FixtureDock, _ hosts: [WorkHost], _ change: @escaping (inout PWWorkspace) -> Void) {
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

/// The Codex chat, its agent process ended, under four notices, the rows
/// `notice-1` to `notice-4`: "retry" (Retry), "new_session" ("Start a new
/// session"), "install" ("Copy the install command", "Open a terminal on
/// Home Mac", "Check again") and "fix_on_host" ("Open a terminal there",
/// Retry).
private func a945bBlocked() -> ChatState {
    var state = ChatState()
    var reset = PWSessionReset()
    reset.chat = AgentSamples.codexChat
    reset.chat.state = .exited
    reset.chat.pendingApprovals = 0
    ChatStore.reset(&state, reset)
    for (index, action) in ["retry", "new_session", "install", "fix_on_host"].enumerated() {
        var notice = PWNotice()
        notice.level = .error
        notice.text = "The chat stopped (\(action))."
        notice.action = action
        var event = PWAgentEvent()
        event.seq = UInt64(index + 1)
        event.tsMs = 1_794_493_900_000 + UInt64(index)
        event.body = .notice(notice)
        ChatStore.apply(&state, event)
    }
    return state
}

/// The control of `id` under `root`, and whether it is off with the reason.
@MainActor
private func a945bIsOff(_ root: NSView, _ id: String) -> Bool {
    guard let control = find(root, id) as? NSControl else {
        Issue.record("no control \(id)")
        return false
    }
    return !control.isEnabled && control.toolTip == reason
}

/// The names of the commands of a chat that the host got.
private func a945bSends(_ host: A929Host) async -> [String] {
    await host.host.commands.compactMap { command -> String? in
        switch command.body {
        case .answerApproval?: "answer_approval"
        case .restoreCheckpoint?: "restore_checkpoint"
        case .retryChat?: "retry_chat"
        case .stopChat?: "stop_chat"
        case .updateChat?: "update_chat"
        case .sendPrompt?: "send_prompt"
        case .checkAgent?: "check_agent"
        case .createChat?: "create_chat"
        // Card A945d: the other notices' buttons that send.
        case .openTerminal?: "open_terminal"
        case .removeNestedRepo?: "remove_nested_repo"
        case .readProjectConfig?: "read_project_config"
        case .openAgentLogin?: "open_agent_login"
        default: nil
        }
    }
}

@MainActor @Test func a945b_aMovedWorkspaceSendsNothingAndItsButtonsThatWouldAreOff() async throws {
    let window = try FixtureDock.chat(agents: true)
    let host = try await A929Host()
    let chat = window.chat
    let root = window.root
    window.connect(host.connection)
    chat.nameOfHostID = { $0 == "host-studio" ? "Studio" : nil }
    var confirmations = 0
    var menus = 0
    var workspaceTerminals = 0
    chat.popUpMenu = { _, _ in menus += 1 }
    chat.openTerminalThere = { _, _ in workspaceTerminals += 1 }
    chat.confirmNewSession = { done in
        confirmations += 1
        done(true)
    }
    let ready = window.work.hosts()
    let samples = chat.sampleState
    let blocked = a945bBlocked()
    let userRows = chatRows(ChatSamples.reference()).compactMap { row -> UserRow? in if case .user(let user) = row { user } else { nil } }
    let restorable = try #require(userRows.last { $0.restorePoint != nil })
    let point = try #require(restorable.restorePoint)
    do {
        a945bPut(window, ready) {
            $0.state = .moved
            $0.movedToHostID = "host-studio"
        }

        // The card of part 5 of the Codex chat: each choice off, with the reason.
        chat.send(ChatTabsAction.select(codexID))
        root.layoutSubtreeIfNeeded()
        for choice in ["allowOnce", "denyAndStop"] {
            #expect(a945bIsOff(root, ChatBlockID.choice("0:2", choice)), "\(choice)")
            #expect(!press(root, ChatBlockID.choice("0:2", choice)))
        }

        // "Restore to here" of the owner's message: off, with the reason; sent anyway, no question opens.
        chat.send(ChatTabsAction.select(tieRule))
        root.layoutSubtreeIfNeeded()
        #expect(a945bIsOff(root, ChatListID.restore(restorable.id)))
        #expect(!press(root, ChatListID.restore(restorable.id)))
        chat.send(ChatListAction.restore(n: point))
        #expect(!chat.hasSheet, "no question of a restore")
        if let shown = chat.shown { chat.restore(shown, n: point, check: .unspecified) }

        // The notices of the blocked Codex chat: what sends is off, the rest stays on.
        chat.sampleState = { $0 == codexID ? blocked : samples($0) }
        chat.send(ChatTabsAction.select(codexID))
        root.layoutSubtreeIfNeeded()
        #expect(a945bIsOff(root, ChatListID.noticeButton("notice-1", 0)), "Retry")
        #expect(a945bIsOff(root, ChatListID.noticeButton("notice-2", 0)), "Start a new session")
        #expect(isOn(root, ChatListID.noticeButton("notice-3", 0)) && isOn(root, ChatListID.noticeButton("notice-3", 1)), "Copy, the login terminal")
        #expect(a945bIsOff(root, ChatListID.noticeButton("notice-3", 2)), "Check again")
        #expect(a945bIsOff(root, ChatListID.noticeButton("notice-4", 0)) && a945bIsOff(root, ChatListID.noticeButton("notice-4", 1)))
        #expect(!press(root, ChatListID.noticeButton("notice-1", 0)))
        // Sent anyway, each sends nothing.
        let shown = try #require(chat.shown)
        let sending: [NoticeButtonAction] = [
            .retry, .stopThenRetry, .startNewSession, .checkAgain, .logIn, .chooseModel, .openTerminalThere, .startAnyway,
            .removeNestedRepo("vendor/lib/"),
        ]
        #expect(sending.allSatisfy { $0.sendsForTheWorkspace })
        for action in sending {
            chat.run(action, rowID: "notice-1", in: shown)
        }
        chat.retry(codexID, onHost: Fixture.workHostID)
        #expect(confirmations == 0, "no confirmation of a new session")
        #expect(menus == 0 && workspaceTerminals == 0 && !chat.hasSheet, "no model picker, no terminal there, no question of the project's files")

        // The Rebase button's prompt is not sent.
        #expect(await chat.sendPrompt("Rebase onto main.", inWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID) == false)

        try await Task.sleep(for: .milliseconds(300))
        let sent = await a945bSends(host)
        #expect(sent.isEmpty, "\(sent)")

        // Ready again: on, with no tooltip, and Retry and "Restore to here" act.
        a945bPut(window, ready) { _ in }
        root.layoutSubtreeIfNeeded()
        #expect(isOn(root, ChatListID.noticeButton("notice-1", 0)))
        #expect((find(root, ChatListID.noticeButton("notice-1", 0)) as? NSControl)?.toolTip == nil)
        #expect(press(root, ChatListID.noticeButton("notice-1", 0)))
        try await a35Until("the retry") { await a945bSends(host) == ["retry_chat"] }
        chat.send(ChatTabsAction.select(tieRule))
        root.layoutSubtreeIfNeeded()
        #expect(press(root, ChatListID.restore(restorable.id)))
        #expect(chat.hasSheet, "the question of the restore")
        chat.cancelRestore()
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}
