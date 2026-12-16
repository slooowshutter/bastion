import BastionKit
import Testing
@testable import BastionMacUI

private let server4329 = "Plugin:Calendar"
private let row4329 = "server:\(server4329)"

@MainActor private func withCopy4329(
    names: [String] = [server4329, "Other"], reply: String = "plugin-calendar",
    _ test: @MainActor (AgentLoadsState, AgentLoadsState.Keys, A923Host) async throws -> Void
) async throws {
    let host = A923Host()
    await host.set { command in
        switch command.body {
        case .listAgentInventory(let request):
            return .agentInventory(.with {
                $0.agent = request.agent
                $0.account = request.account
                $0.readMs = request.refresh ? 2 : 1
                $0.servers = names.map { name in
                    .with { $0.name = name; $0.status = "connected"; $0.transport = "http"; $0.copyable = true }
                }
            })
        case .agentInventoryAction(let request):
            if case .pluginOff = request.action {
                return .error(.with { $0.code = .failedPrecondition; $0.message = "Plugin unavailable" })
            }
            return .mcpServer(.with { $0.serverID = BastionID.make(); $0.name = reply; $0.error = "private diagnostic" })
        default: return nil
        }
    }
    let snapshot = BNHostSnapshot.with {
        $0.agents = [.with { $0.agentID = "claude"; $0.kind = .claude }]
        $0.organizations = [.with {
            $0.organizationID = BastionID.make()
            $0.accounts = [.with { $0.agent = "claude"; $0.name = "a" }]
        }]
    }
    try await withFixApp(snapshot: snapshot) { app, _ in
        try await a35Until("the test host snapshot") { app.hosts["rec-box"]?.state.epoch != nil }
        let connection = try await a923Connect(host)
        let previous = app.chat.connection
        app.chat.connection = { _ in connection }
        defer {
            app.chat.connection = previous
            Task { await connection.stop() }
        }
        let loads = AgentLoadsState(app: app)
        loads.follow(hostID: "rec-box")
        loads.appeared()
        try await a35Until("the initial inventory") { loads.inventory?.readMs == 1 }
        let keys = try #require(loads.keys)
        try await test(loads, keys, host)
    }
}

@MainActor @Test func a4329_onlyTheExactUniqueRowShowsTheCopiedBadge() async throws {
    try await withCopy4329 { state, keys, host in
        state.perform(.giveToEveryAgent(server4329), shown: keys)
        state.perform(.giveToEveryAgent(server4329), shown: keys)
        try await a35Until("copy confirmed") { state.busy.isEmpty }
        #expect(state.inventory?.servers.map(\.inBastion) == [true, false])
        #expect(state.rowErrors.isEmpty)
        let sent = await host.commands.compactMap { $0.command.agentInventoryAction.action }
        #expect(sent == [.giveToEveryAgent(server4329)])
    }
    try await withCopy4329(reply: "private-name") { state, keys, _ in
        state.perform(.giveToEveryAgent(server4329), shown: keys)
        try await a35Until("copy refused") { state.busy.isEmpty }
        #expect(state.rowErrors[row4329] == "Bastion could not confirm the copied server. Refresh to check.")
        #expect(state.inventory?.servers.map(\.inBastion) == [false, false])
    }
}

@MainActor @Test func a4329_ambiguousAndCanonicallyEquivalentRowsCannotBeCopied() async throws {
    for names in [["café", "café"], ["café", "cafe\u{301}"], ["cafe\u{301}"]] {
        try await withCopy4329(names: names) { state, keys, host in
            state.perform(.giveToEveryAgent("café"), shown: keys)
            #expect(state.rowErrors["server:café"] == "Bastion could not identify this server. Refresh to check.")
            #expect(state.busy.isEmpty)
            #expect(await host.commands.allSatisfy { $0.command.agentInventoryAction.action == nil })
        }
    }
}

@MainActor @Test func a4329_oldRepliesCannotMarkANewVisitOrRefreshedRow() async throws {
    for refresh in [false, true] {
        try await withCopy4329 { state, keys, host in
            await host.hold { $0.agentInventoryAction.giveToEveryAgent == server4329 }
            // The following action runs only once the delayed reply has been consumed.
            state.perform([.giveToEveryAgent(server4329), .pluginOff("fixture")], shown: keys)
            try await a35Until("the held copy") {
                await host.commands.contains { $0.command.agentInventoryAction.giveToEveryAgent == server4329 }
            }
            if refresh {
                state.refresh()
                try await a35Until("the refreshed row") { state.inventory?.readMs == 2 }
            } else {
                state.disappeared()
                state.appeared()
            }
            await host.release()
            try await a35Until("the next action") { state.rowErrors["plugin:fixture"] == "Plugin unavailable" }
            #expect(state.busy.isEmpty && state.rowErrors[row4329] == nil)
            #expect(state.inventory?.servers.map(\.inBastion) == [false, false])
        }
    }
}
