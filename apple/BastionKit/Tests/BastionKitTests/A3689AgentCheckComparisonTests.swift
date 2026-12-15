import Foundation
import Testing
@testable import BastionKit

@MainActor @Test func a3689_verifiedAgentKindsAndLabelsKeepAmbiguityAndUnknownResultsVisible() throws {
    let names = DashboardCheckMac.names(["Mac", "mác", "/untrusted/path"])
    #expect(names == ["1 · Mac", "2 · mác", "3 · Mac"])
    let agents = AgentSamples.agents
    let checked = DashboardCheckMac(id: "one", name: names[0], agents: agents, statuses: AgentSamples.statuses)
    let other = DashboardCheckMac(id: "two", name: names[1], agents: agents + [agents[0]])
    let rows = DashboardCheckRow.rows(checked, other)
    #expect(rows.map(\.second) == [.ambiguous, .unchecked, .unchecked])
    #expect(rows.allSatisfy { $0.result == .incomplete })
    let pair = try #require(DashboardCheckPair([checked, other], previous: nil))
    let swap = pair.selecting(other.id, first: true)
    #expect(swap.first == other.id && swap.second == checked.id)
    #expect(DashboardCheckPair([checked], previous: swap) == nil)
}

private actor CheckHost89: TransportDialer {
    let id = BastionID.make()
    private(set) var requests = [BNCheckAgent]()
    func dial() -> any Transport { Wire(host: self) }

    func answer(_ check: BNCheckAgent) -> BNAgentStatus {
        requests.append(check)
        var status = BNAgentStatus()
        status.agentID = requests.count == 1 ? "another" : check.agentID
        status.account = requests.count == 2 ? "another" : check.account
        status.found = true
        status.login = .loggedIn
        status.loginHint = "Untrusted hint"
        status.version = requests.count == 3 ? "1.2 /private/location" : "1.2"
        return status
    }

    private struct Wire: Transport {
        let host: CheckHost89
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .checkAgent(let check) = command.body else {
                    Issue.record("Unexpected command")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult.commandID = command.commandID
                reply.commandResult.agentStatus = await host.answer(check)
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3689_exactMacAndDefaultAccountRequiredBeforeReturningASafeResult() async throws {
    let agent = try #require(AgentSamples.agents.first { $0.agentID == "codex" })
    let host = CheckHost89()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.checkAgent(agent, generation: generation, expectedHostID: "different")
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.checkAgent(agent, generation: generation - 1, expectedHostID: host.id)
    }
    let custom = try #require(AgentSamples.agents.first { !$0.builtIn })
    await #expect(throws: CommandError.self) {
        try await client.checkAgent(custom, generation: generation, expectedHostID: host.id)
    }
    #expect(await host.requests.isEmpty)
    for _ in 0..<2 {
        await #expect(throws: CommandError.self) {
            try await client.checkAgent(agent, generation: generation, expectedHostID: host.id)
        }
    }
    let partial = try await client.checkAgent(agent, generation: generation, expectedHostID: host.id)
    #expect(partial == .found(version: nil, login: .loggedIn))
    #expect(partial.text == "Version unknown · Logged in" && !partial.complete)
    let known = try await client.checkAgent(agent, generation: generation, expectedHostID: host.id)
    #expect(known.text == "1.2 · Logged in" && known.complete)
    let sent = await host.requests
    #expect(sent.count == 4 && sent.allSatisfy { $0.agentID == agent.agentID && $0.account == "a" })
}
