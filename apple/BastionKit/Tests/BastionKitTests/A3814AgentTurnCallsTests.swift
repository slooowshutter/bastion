import Foundation
import Testing
@testable import BastionKit

private struct Calls14: Sendable {
    let host = BastionID.make()
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 10
    }
    let turn = "caf\u{e9}/worker"

    func report(_ id: String? = nil, hostID: String? = nil) throws -> AgentTurnReport {
        let scope = try #require(AgentTurnReport.Request(chat: chat, fromMs: 1, toMs: 100))
        let row = BNUsageRow.with {
            $0.chatID = chat.chatID
            $0.turnID = id ?? turn
            $0.keys = [chat.workspaceID, chat.chatID + "/" + $0.turnID, "completed", "missing", "missing"]
            $0.turns = 1
            $0.tsMs = 80
        }
        return try #require(AgentTurnReport(.with { $0.rows = [row] }, request: scope, hostID: hostID ?? host))
    }

    func request() throws -> AgentTurnCalls.Request {
        let report = try report()
        return try #require(AgentTurnCalls.Request(turn: report.turns[0], in: report))
    }

    func row(_ item: String = "step") -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = turn
            $0.keys = [chat.workspaceID, chat.chatID, turn, item, "Read", "completed", "none", "reported"]
            $0.tsMs = 80
            $0.calls = 1
            $0.outputBytes = 17
        }
    }
}

@Test func a3814_callFactsKeepMissingValuesAndSimultaneousCallsDistinct() throws {
    let f = Calls14()
    let request = try f.request()
    var earlier = f.row()
    earlier.tsMs = 10
    earlier.keys[5] = "unknown"
    earlier.keys[6] = "unknown"
    earlier.keys[7] = "missing"
    let zero = f.row("\u{e9}")
    var failed = f.row("e\u{301}")
    failed.keys[5] = "failed"
    failed.failures = 1
    failed.keys[6] = "allow_once"
    failed.durationMs = 25
    let report = BNUsageReport.with { $0.rows = [earlier, zero, failed] }
    let result = try #require(AgentTurnCalls(report, request: request))
    #expect(result.request == request)
    #expect(result.calls.map(\.endMs) == [80, 80, 10])
    #expect(Set(result.calls.map(\.id)).count == 3)
    #expect(result.calls.map(\.outcome) == [.completed, .failed, .unknown])
    #expect(result.calls.map(\.durationMs) == [0, 25, nil])
    #expect(result.calls.map(\.approval) == [nil, .allowOnce, .unknown])
    #expect(result.calls.allSatisfy { $0.name == "Read" })
    #expect(AgentTurnCalls(BNUsageReport(), request: request)?.calls.isEmpty == true)
}

@Test func a3814_exactSelectionAndIdentityRejectMalformedOrMixedRows() throws {
    let f = Calls14()
    let original = try f.report()
    let alias = try f.report(f.turn.decomposedStringWithCanonicalMapping)
    #expect(AgentTurnCalls.Request(turn: alias.turns[0], in: original) == nil)
    let request = try f.request()
    let row = f.row()
    func invalid(_ rows: [BNUsageRow]) -> Bool {
        AgentTurnCalls(.with { $0.rows = rows }, request: request) == nil
    }
    #expect(invalid([row, row]))
    #expect(invalid(Array(repeating: row, count: Limits.usageRowsMax + 1)))
    #expect(AgentTurnCalls(.with { $0.cut = true }, request: request) == nil)
    for edit: (inout BNUsageRow) -> Void in [
        { $0.keys.removeLast() }, { $0.keys[0] = BastionID.make() }, { $0.keys[1] = BastionID.make() },
        { $0.chatID = BastionID.make() }, { $0.turnID = "else" },
        { $0.keys[2] = f.turn.decomposedStringWithCanonicalMapping }, { $0.keys[3] = "" },
        { $0.keys[3] = "multiple words" }, { $0.keys[3] = "\u{202e}" },
        { $0.keys[3] = String(repeating: "a", count: Limits.eventNameMaxBytes + 1) },
        { $0.keys[5] = "active" }, { $0.keys[6] = "allowed" }, { $0.keys[7] = "maybe" },
        { $0.tsMs = 9 }, { $0.tsMs = 81 }, { $0.durationMs = 81 },
        { $0.keys[7] = "missing"; $0.durationMs = 1 }, { $0.calls = 2 }, { $0.failures = 1 },
        { $0.keys[5] = "failed" }, { $0.turns = 1 }, { $0.sharedTurns = 1 },
        { $0.inputNew.value = 1 }, { $0.costReportedUsd = .nan }
    ] {
        var changed = row
        edit(&changed)
        #expect(invalid([changed]))
    }
}

@Test func a3814_hidesCommandsPrivateLabelsAndIdentifiersWithoutInventingDecisions() throws {
    let f = Calls14()
    let request = try f.request()
    for name in ["echo example", "path/to/item", "mcp__test__api_key", "secret", "\u{202e}Read", f.chat.chatID] {
        var row = f.row()
        row.keys[4] = name
        row.keys[5] = "declined"
        row.keys[6] = "deny"
        let result = try #require(AgentTurnCalls(.with { $0.rows = [row] }, request: request))
        let call = try #require(result.calls.first)
        #expect(call.name == "Tool")
        #expect(call.outcome == .declined && call.approval == .deny)
    }
}

private actor CallsHost14: TransportDialer {
    let facts = Calls14()
    let version: UInt32
    private(set) var queries: [BNUsageQuery] = []

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func received(_ query: BNUsageQuery) -> Int {
        queries.append(query)
        return queries.count
    }

    private struct Wire: Transport {
        let host: CallsHost14
        let inbound = AsyncStream<Data>.makeStream()

        func close() async { inbound.continuation.finish() }
        func receive() async throws -> Data? {
            var reader = inbound.stream.makeAsyncIterator()
            return await reader.next()
        }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var response = BNHostMessage()
            switch packet.body {
            case .hello:
                response.welcome.protocol = host.version
                response.welcome.hostID = host.facts.host
            case .ping(let ping): response.pong.nonce = ping.nonce
            case .command(let command):
                guard case .usageQuery(let query) = command.body else {
                    Issue.record("Unexpected command")
                    inbound.continuation.finish()
                    return
                }
                response.commandResult.commandID = command.commandID
                switch await host.received(query) {
                case 1: inbound.continuation.finish(); return
                case 2:
                    response.commandResult.error.code = .invalidArgument
                    response.commandResult.error.message = "Private diagnostics"
                case 3: response.commandResult.usageReport.cut = true
                default: response.commandResult.usageReport.rows = [host.facts.row()]
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(response))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3814_onlyReadsSelectedTurnOnOneBoundConnection(_ version: UInt32) async throws {
    let host = CallsHost14(version)
    let f = host.facts
    let request = try f.request()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ epoch: Int) async throws -> AgentTurnCalls {
        try await client.agentTurnCalls(request, generation: epoch, expectedHostID: f.host)
    }
    if version == 1 {
        await #expect(throws: CommandError.self) { try await read(generation) }
        #expect(await host.queries.isEmpty)
        return
    }
    let other = try Calls14().request()
    await #expect(throws: ConnectionError.stopped) {
        try await client.agentTurnCalls(other, generation: generation, expectedHostID: f.host)
    }
    #expect(await host.queries.isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    #expect(await host.queries.count == 1)
    await #expect(throws: CommandError(code: .invalidArgument, message: "This Mac does not support recorded tool calls.")) {
        try await read(fresh)
    }
    await #expect(throws: CommandError.self) { try await read(fresh) }
    let result = try await read(fresh)
    #expect(result.request == request && result.calls.count == 1)
    let queries = await host.queries
    #expect(queries.count == 4)
    for query in queries {
        #expect(query.groupBy == [.workspace, .chat, .toolTurn, .toolItem, .tool, .toolStatus, .toolApproval, .toolDurationReported])
        #expect(query.filter.map(\.key) == [.workspace, .chat, .toolTurn])
        #expect(query.filter.map(\.values) == [[f.chat.workspaceID], [f.chat.chatID], [f.turn]])
        #expect(query.fromMs == 10 && query.toMs == 81)
    }
}
