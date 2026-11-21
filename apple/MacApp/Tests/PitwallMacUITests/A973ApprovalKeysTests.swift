import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A973: Return and Escape on the chat in front do only what
// the approval card's own buttons do (`ChatBlockViews`: "never allows a row
// with `inputCut` by a key"). Return takes the first button that allows and
// is on, never "Always" of an engine question; Escape the first that denies;
// a key with no such button does nothing. Design 15's sample on the dock,
// never on the screen, joined to a host in memory (`A929Host`).

private let tieRule = Fixture.chatIDs[0]

/// The state of the chat in front with one request that waits.
private func a973State(_ request: PWApprovalRequested) -> ChatState {
    var state = ChatState()
    var reset = PWSessionReset()
    reset.chat = Fixture.chatWorkState().chats.first { $0.chatID == tieRule } ?? PWChat()
    ChatStore.reset(&state, reset)
    var event = PWAgentEvent()
    event.seq = 1
    event.tsMs = 1_794_493_900_000
    event.body = .approvalRequested(request)
    ChatStore.apply(&state, event)
    return state
}

private func a973Request(
    _ id: String, server: String = "", options: [PWApprovalOption] = [.allowOnce, .deny], choices: [(String, PWApprovalOption)] = [],
    cut: Bool = false
) -> PWApprovalRequested {
    var request = PWApprovalRequested()
    request.requestID = id
    request.toolName = "Bash"
    request.inputJson = cut ? #"{"cut":true}"# : #"{"command":"npm test"}"#
    request.inputCut = cut
    request.options = options
    request.server = server
    request.choices = choices.map { id, kind in
        var choice = PWApprovalChoice()
        choice.id = id
        choice.label = id
        choice.kind = kind
        return choice
    }
    return request
}

@MainActor @Test func a973_returnAllowsNothingThatTheCardDoesNotAllowAndEscapeDeniesAsItsCard() async throws {
    let window = try FixtureDock.chat()
    let nsWindow = try #require(window.dock.window)
    let host = try await A929Host()
    window.connect(host.connection)
    let chat = window.chat
    chat.send(ChatTabsAction.select(tieRule))
    window.root.layoutSubtreeIfNeeded()
    let samples = chat.sampleState
    func key(_ code: UInt16, _ characters: String) throws -> NSEvent {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: nsWindow.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
    func show(_ request: PWApprovalRequested) {
        let state = a973State(request)
        chat.sampleState = { $0 == tieRule ? state : samples($0) }
    }
    func answers() async -> [String] {
        await host.host.commands.compactMap { command in
            guard case .answerApproval(let answer)? = command.body else { return nil }
            return "\(answer.requestID) \(answer.decision) \(answer.choiceID)"
        }
    }
    do {
        // Part 3, the input cut: "Allow" is off, so Return does nothing; Escape denies.
        show(a973Request("cut", cut: true))
        #expect(!chat.handleKey(try key(36, "\r")))
        #expect(chat.handleKey(try key(53, "\u{1B}")))
        try await a35Until("the deny of the cut input") { await answers() == ["cut deny "] }

        // An engine question with no "Allow once": Return sends no "Always" and nothing else.
        show(a973Request("always", server: "github", options: [.allowAlways, .deny]))
        #expect(!chat.handleKey(try key(36, "\r")))
        #expect(chat.handleKey(try key(53, "\u{1B}")))
        try await a35Until("the deny of the question") { await answers().count == 2 }

        // An engine question with no "Deny": Escape does nothing; Return allows once.
        show(a973Request("once", server: "github", options: [.allowOnce, .allowAlways]))
        #expect(!chat.handleKey(try key(53, "\u{1B}")))
        #expect(chat.handleKey(try key(36, "\r")))
        try await a35Until("the allow of the question") { await answers().count == 3 }

        // An engine question, its input cut: Return does nothing.
        show(a973Request("engine-cut", server: "github", options: [.allowOnce, .allowAlways, .deny], cut: true))
        #expect(!chat.handleKey(try key(36, "\r")))

        // Part 5, its input cut: the choices that allow are off; Escape takes the first that denies.
        show(a973Request("five", options: [.allowOnce, .denyAndStop], choices: [("yes", .allowOnce), ("no", .denyAndStop)], cut: true))
        #expect(!chat.handleKey(try key(36, "\r")))
        #expect(chat.handleKey(try key(53, "\u{1B}")))
        try await a35Until("the deny of part 5") { await answers().count == 4 }

        // Part 3 with a whole input: Return allows once, as before.
        show(a973Request("plain"))
        #expect(chat.handleKey(try key(36, "\r")))
        try await a35Until("the allow of part 3") { await answers().count == 5 }

        // In the order sent, and no other.
        #expect(await answers() == ["cut deny ", "always deny ", "once allowOnce ", "five denyAndStop no", "plain allowOnce "])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}
