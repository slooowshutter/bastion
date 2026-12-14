import Foundation
import Testing
@testable import BastionKit

private struct AgentFacts66: Sendable {
    let host = BastionID.make()
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 10
    }

    var request: AgentTurnReport.Request? { .init(chat: chat, fromMs: 1, toMs: 100) }

    func row(_ turn: String = "turn", _ status: String = "completed") -> BNUsageRow {
        var row = BNUsageRow()
        row.chatID = chat.chatID
        row.turnID = turn
        row.keys = [chat.workspaceID, chat.chatID + "/" + turn, status, "reported", "reported"]
        row.turns = 1
        row.tsMs = 80
        row.durationMs = 8
        row.costReportedUsd = 0.125
        return row
    }

    func read(_ rows: [BNUsageRow]) -> AgentTurnReport? {
        guard let request else { return nil }
        return AgentTurnReport(.with { $0.rows = rows }, request: request, hostID: host)
    }
}

@Test func a3766_zeroAndPartialPricesKeepDistinctTurnTimeAndOrder() throws {
    let f = AgentFacts66()
    var free = f.row("earlier", "interrupted")
    free.tsMs = 40
    free.durationMs = 0
    free.costReportedUsd = 0
    let paid = f.row("paid", "max_turns")
    let zero = try #require(f.read([free]))
    #expect(zero.durationMs == 0 && zero.costUSD == 0)
    var other = paid
    other.keys[3] = "missing"
    other.costReportedUsd = 0
    let partial = try #require(f.read([other, free, paid]))
    #expect(partial.turns.map(\.outcome) == [.maxTurns, .interrupted])
    #expect(partial.durationMs == 8 && partial.costUSD == nil && partial.turns.first?.costUSD == nil)
    #expect(f.read([paid, other]) == f.read([other, paid]))
    var missing = f.row("failure", "failed")
    missing.keys[4] = "missing"
    missing.durationMs = 0
    let mixed = try #require(f.read([free, missing, paid]))
    #expect(mixed.turns.first?.outcome == .failed)
    #expect(mixed.durationMs == nil && mixed.costUSD == 0.25)
    #expect(f.read([])?.durationMs == nil && f.read([])?.costUSD == nil)
    #expect(f.read([f.row("old", "unknown")])?.turns.first?.outcome == .unknown)
}

@Test func a3766_rejectsDuplicatesAndMalformedOrContradictoryData() {
    let f = AgentFacts66()
    let initial = f.row()
    #expect(f.read([initial, initial]) == nil)
    for change: (inout BNUsageRow) -> Void in [
        { $0.chatID = BastionID.make() }, { $0.keys[0] = BastionID.make() },
        { $0.keys[1] += "other" }, { $0.keys[2] = "private diagnostics" },
        { $0.keys[3] = "missing" }, { $0.keys[4] = "missing" }, { $0.keys = [] },
        { $0.tsMs = 100 }, { $0.tsMs = 9 }, { $0.turns = 2 }, { $0.durationMs = 81 },
        { $0.turnID = "else" }, { $0.costReportedUsd = -1 }, { $0.costReportedUsd = .nan }
    ] {
        var row = initial
        change(&row)
        #expect(f.read([row]) == nil)
    }
    var extra = initial
    extra.keys[3] = "missing"
    extra.costReportedUsd = 0
    extra.keys[2] = "failed"
    #expect(f.read([initial, extra]) == nil)
    var huge = initial
    huge.costReportedUsd = .greatestFiniteMagnitude
    var also = f.row("next")
    also.costReportedUsd = huge.costReportedUsd
    #expect(f.read([huge, also]) == nil)
    #expect(AgentTurnReport.Request(chat: BNChat(), fromMs: 1, toMs: 100) == nil)
    #expect(AgentTurnReport.Request(chat: f.chat, fromMs: 1, toMs: f.chat.createdMs) == nil)
}

private actor AgentHost66: Transport, TransportDialer {
    let facts = AgentFacts66()
    let inbound = AsyncStream<Data>.makeStream()
    private(set) var queries: [BNUsageQuery] = []

    func dial() -> any Transport { self }
    func close() async { inbound.continuation.finish() }
    func receive() async throws -> Data? {
        var reader = inbound.stream.makeAsyncIterator()
        return await reader.next()
    }

    func send(_ frame: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else {
            Issue.record("Invalid packet")
            inbound.continuation.finish()
            return
        }
        var response = BNHostMessage()
        switch packet.body {
        case .hello:
            response.welcome.protocol = Limits.protocolVersion
            response.welcome.hostID = facts.host
        case .ping(let ping): response.pong.nonce = ping.nonce
        case .command(let command):
            guard case .usageQuery(let query) = command.body else {
                Issue.record("Unexpected fallback")
                inbound.continuation.finish()
                return
            }
            queries.append(query)
            response.commandResult.commandID = command.commandID
            switch queries.count {
            case 1: response.commandResult.error.code = .invalidArgument
            case 2: response.commandResult.usageReport.cut = true
            default: response.commandResult.usageReport.rows = [facts.row()]
            }
        default: return
        }
        inbound.continuation.yield(try FrameCodec.encode(response))
    }
}

@Test func a3766_onlyTheSelectedChatAndConnectionAreReadOncePerRequest() async throws {
    let host = AgentHost66()
    let f = host.facts
    let request = try #require(f.request)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ pin: String, _ epoch: Int) async throws -> AgentTurnReport {
        try await client.agentTurns(request, generation: epoch, expectedHostID: pin)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(f.host, generation - 1) }
    await #expect(throws: ConnectionError.stopped) { try await read("other", generation) }
    #expect(await host.queries.isEmpty)
    await #expect(throws: CommandError.self) { try await read(f.host, generation) }
    await #expect(throws: CommandError.self) { try await read(f.host, generation) }
    let report = try await read(f.host, generation)
    #expect(report.hostID == f.host && report.request == request && report.turns.count == 1)
    let queries = await host.queries
    #expect(queries.count == 3)
    for query in queries {
        #expect(query.groupBy == [.workspace, .turn, .turnStatus, .costReported, .durationReported])
        #expect(query.filter.map(\.key) == [.workspace, .chat])
        #expect(query.filter.map(\.values) == [[f.chat.workspaceID], [f.chat.chatID]])
        #expect(query.fromMs == 10 && query.toMs == 100)
    }
}
