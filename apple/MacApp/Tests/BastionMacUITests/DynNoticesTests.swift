import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// From the check of the "mac" work and the "kit" leftovers: an error of the
// connection reads as a sentence, a refused terminal makes one toast, a
// cancelled command none, and routine diagnostics stay in the log.

@MainActor @Test func dyn_anErrorOfTheConnectionReadsAsASentence() {
    let busy = "Too many requests are waiting for this machine. Try again when it is connected."
    #expect(AppModel.text(of: ConnectionError.tooManyCommands) == busy)
    #expect(ChatController.text(of: ConnectionError.tooManyCommands) == busy, "the chat's commands say the same")
    for error in [ConnectionError.stopped, .handshakeTimeout, .badHandshake] {
        #expect(!AppModel.text(of: error).contains("\(error)"), "\(error)")
    }
    // A refusal of the host was told by `newTerminal` already: one toast. A cancelled one: none.
    #expect(AppModel.terminalFailure(AppError.host("no shell on this machine"), hostName: "Box") == nil)
    #expect(AppModel.terminalFailure(CancellationError(), hostName: "Box") == nil)
    #expect(AppModel.terminalFailure(ConnectionError.tooManyCommands, hostName: "Box") == "Box did not open a terminal: \(busy)")
    #expect(AppModel.terminalFailure(AppError.noSuchHost("rec-gone"), hostName: "The machine") == "The machine did not open a terminal: it is not one of the machines of this app")
}

@MainActor @Test func dyn_aCancelledCommandShowsNoFailure() throws {
    let window = try FixtureDock.chat()
    var notices: [String] = []
    window.chat.notice = { notices.append($0) }
    window.chat.fail("The model list did not load", CancellationError())
    #expect(notices.isEmpty)
    window.chat.fail("The model was not changed", ConnectionError.tooManyCommands)
    #expect(notices == ["The model was not changed: Too many requests are waiting for this machine. Try again when it is connected."])
}

@MainActor @Test func dyn_aCheckOfAnAgentThatFailsIsLoggedNotToasted() async throws {
    var snapshot = BNHostSnapshot()
    snapshot.agents = AgentSamples.agents
    let checks = Shared(0)
    let refuse: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { command in
        guard case .checkAgent = command.body else { return nil }
        checks.change { $0 += 1 }
        return a35Error(.internal, "the check failed")
    }
    try await withFixApp(snapshot: snapshot, answer: refuse) { app, _ in
        try await a35Until("the registry came") { !app.chat.agents(onHost: "rec-box").isEmpty }
        app.chat.showAgents(onHost: "rec-box")
        // Each check is refused; the line of each agent keeps its last state, and nothing pops up.
        try await a35Until("every check was refused") { checks.value == AgentSamples.agents.count }
        try await Task.sleep(for: .milliseconds(200))
        #expect(app.lastNotice == nil)
        app.log("Box: an event of the terminal list is missing")
        #expect(app.lastNotice == nil, "a log line is no notice")
    }
}
