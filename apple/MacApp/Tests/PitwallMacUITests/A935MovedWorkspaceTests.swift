import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A935, item 1: in a workspace that moves or moved the app
// starts no chat work (CONTRACTS-8.md 7.12). The composer of every pane of
// its chats is off and says why, and the approval keys do nothing; back in
// a `READY` workspace, all of it is on again. Design 15's sample on the
// dock, joined to a scripted host (`A35Bench`), never on the screen.

private let tieRule = Fixture.chatIDs[0]
private let review = Fixture.chatIDs[1]

private func tab(_ chatID: String) -> String { "chat:\(chatID)" }

/// The pane that the tab of a chat holds now.
@MainActor
private func pane(_ dock: DockView, _ chatID: String) -> ChatPaneView? {
    (dock.panel(tab(chatID))?.view as? DockChatView)?.pane as? ChatPaneView
}

/// What a pane's composer shows: on or off, and the text where nothing is typed.
@MainActor
private func composer(_ pane: ChatPaneView) -> (on: Bool, editable: Bool, send: Bool, placeholder: String) {
    let placeholder = (find(pane, ComposerID.placeholder) as? NSTextField)?.stringValue ?? "none"
    let send = (find(pane, ComposerID.send) as? NSControl)?.isEnabled ?? false
    return (pane.composer.model.isEnabled, pane.composerText?.isEditable ?? false, send, placeholder)
}

@MainActor @Test func a935_aMovedWorkspaceTakesNoPromptAndNoAnswerUntilItIsReadyAgain() async throws {
    let bench = try await A35Bench()
    do {
        let window = bench.window
        let view = window.view
        let nsWindow = try #require(view.window)
        // Two chats of the workspace side by side: a pane each.
        let chats = try #require(view.model.group(holding: tab(tieRule))).id
        view.change(using: tab(review)) { $0.move(tab(review), to: chats, edge: .right) }
        window.root.layoutSubtreeIfNeeded()
        let panes = [try #require(pane(view, tieRule)), try #require(pane(view, review))]
        for pane in panes {
            let shown = composer(pane)
            #expect(shown.on && shown.editable && shown.placeholder == ComposerView.webPlaceholder)
        }

        // The workspace in another state, as its host's list says.
        let ready = window.work.hosts()
        func put(_ state: PWWorkspaceState, movedTo hostID: String) {
            let hosts = ready.map { host in
                var host = host
                host.work.workspaces = host.work.workspaces.map { workspace in
                    guard workspace.workspaceID == Fixture.chatWorkspaceID else { return workspace }
                    var changed = workspace
                    changed.state = state
                    changed.movedToHostID = hostID
                    return changed
                }
                return host
            }
            window.work.hosts = { hosts }
            window.chat.hosts = { hosts }
            window.refresh()
            window.root.layoutSubtreeIfNeeded()
        }
        window.chat.nameOfHostID = { $0 == "host-studio" ? "Studio" : nil }
        // Return with the keyboard in the left pane, as the owner presses it.
        let returnKey = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        nsWindow.makeFirstResponder(panes[0].composerText)
        #expect(bench.chat.shown?.chatID == tieRule)
        #expect(bench.chat.state.approvals.first != nil, "the chat in front waits on an approval")

        // Moving to a host that no record names, then moved to a known one.
        for (state, hostID, reason) in [(PWWorkspaceState.moving, "host-gone", "Moving to another host"), (.moved, "host-studio", "Moved to Studio")] {
            put(state, movedTo: hostID)
            for pane in panes {
                let shown = composer(pane)
                #expect(!shown.on && !shown.editable && !shown.send, "\(state): the composer is off")
                #expect(shown.placeholder == reason)
            }
            #expect(!bench.chat.handleKey(returnKey), "\(state): Return answers nothing")
        }

        // Ready again: on, with the usual words, and Return answers.
        put(.ready, movedTo: "")
        for pane in panes {
            let shown = composer(pane)
            #expect(shown.on && shown.editable && shown.placeholder == ComposerView.webPlaceholder)
        }
        nsWindow.makeFirstResponder(panes[0].composerText)
        #expect(bench.chat.handleKey(returnKey))
        let answers = {
            await bench.commands { body -> [String]? in
                guard case .answerApproval(let answer) = body else { return nil }
                return [answer.chatID, answer.requestID, "\(answer.decision)"]
            }
        }
        try await a35Until("the answer of Return") { await !answers().isEmpty }
        // The commands of a host leave in their order (card A929): an answer
        // of the keys while the workspace moved would have come first.
        #expect(await answers() == [[tieRule, "req-1", "allowOnce"]])
    } catch {
        await bench.stop()
        throw error
    }
    await bench.stop()
}
