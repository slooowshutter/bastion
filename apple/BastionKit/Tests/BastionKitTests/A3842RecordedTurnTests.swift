import Foundation
import Testing
@testable import BastionKit

private struct Record42: Sendable {
    let host = BastionID.make()
    let chat = BNChat.with {
        $0.workspaceID = BastionID.make()
        $0.chatID = BastionID.make()
        $0.createdMs = 50
    }

    func row(_ id: String = "caf\u{e9}") -> BNUsageRow {
        .with {
            $0.chatID = chat.chatID
            $0.turnID = id
            $0.keys = [chat.workspaceID, chat.chatID + "/" + id]
            $0.tsMs = 90
            $0.turns = 1
            $0.costReportedUsd = 2
            $0.inputNew.value = 25
            $0.inputNew.reported = 1
        }
    }

    var detail: BNUsageReport {
        var value = row()
        value.keys += ["completed", "reported", "reported"]
        return .with { $0.rows = [value] }
    }

    func report(_ rows: [BNUsageRow]) -> WorkspaceTurnReport? {
        WorkspaceTurnReport(.with { $0.rows = rows }, hostID: host, workspaceID: chat.workspaceID, fromMs: 1, toMs: 100)
    }

    func choose() throws -> WorkspaceTurnReport.Inspection {
        let listing = try #require(report([row("first"), row()]))
        let selected = try #require(listing.records.first { $0.id == 1 })
        return try #require(WorkspaceTurnReport.Inspection(record: selected, report: listing, chat: chat))
    }
}

@Test func a3842_sameTimeAndAmountsDoNotMakeTwoTurnsInterchangeable() throws {
    let data = Record42()
    let target = try data.choose()
    let record = try #require(target.verified(data.detail))
    #expect(record.turns.count == 1 && record.turns.first?.durationMs == 0)
    #expect(record.turns.first?.costUSD == 2 && record.request.fromMs == 50)
    #expect(target.query.filter.map(\.key) == [.workspace, .chat, .turn])
    #expect(target.query.filter.last?.values == [data.row().keys[1]])
    let before = try #require(data.report([data.row()]))
    let after = try #require(data.report([data.row("cafe\u{301}")]))
    #expect(WorkspaceTurnReport.Inspection(record: before.records[0], report: after, chat: data.chat) == nil)
    #expect(data.report([data.row(), data.row()]) == nil)
    var later = data.chat
    later.createdMs = 91
    #expect(WorkspaceTurnReport.Inspection(record: before.records[0], report: before, chat: later) == nil)
}

@Test func a3842_changedFiguresOtherIdentitiesAndIncompleteEvidenceStayClosed() throws {
    let data = Record42()
    let target = try data.choose()
    for i in 0...8 {
        var raw = data.detail
        switch i {
        case 0: raw.cut = true
        case 1: raw.rows[0].costReportedUsd += 1
        case 2: raw.rows[0].inputNew.value += 1
        case 3: raw.rows[0].durationMs = 1
        case 4: raw.rows[0].tsMs += 1
        case 5: raw.rows[0].keys[2] = "unknown"
        case 6:
            raw.rows[0].turnID = "cafe\u{301}"
            raw.rows[0].keys[1] = data.chat.chatID + "/cafe\u{301}"
        case 7: raw.rows.append(data.detail.rows[0])
        default: raw.rows = []
        }
        #expect(target.verified(raw) == nil)
    }
}

private actor InspectionWire42: Transport, TransportDialer {
    let source: Record42
    let inbox = AsyncStream<Data>.makeStream()
    private(set) var requests = [BNUsageQuery]()
    init(_ data: Record42) { source = data }

    func dial() -> any Transport { self }
    func close() async { inbox.continuation.finish() }
    func receive() async throws -> Data? {
        var reader = inbox.stream.makeAsyncIterator()
        return await reader.next()
    }

    func send(_ frame: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else {
            Issue.record("Unexpected transport message")
            inbox.continuation.finish()
            return
        }
        var response = BNHostMessage()
        switch packet.body {
        case .hello:
            response.welcome.protocol = Limits.protocolVersion
            response.welcome.hostID = source.host
        case .ping(let ping): response.pong.nonce = ping.nonce
        case .command(let command):
            guard case .usageQuery(let query) = command.body else {
                Issue.record("Inspection unexpectedly requested private data")
                inbox.continuation.finish()
                return
            }
            requests.append(query)
            response.commandResult.commandID = command.commandID
            response.commandResult.usageReport = source.detail
            response.commandResult.usageReport.cut = requests.count == 1
        default: return
        }
        inbox.continuation.yield(try FrameCodec.encode(response))
    }
}

@Test func a3842_healthOfOneConnectionAndOneQueryPerInspection() async throws {
    let data = Record42()
    let selection = try data.choose()
    let host = InspectionWire42(data)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ pin: String, _ epoch: Int) async throws -> AgentTurnReport {
        try await client.recordedTurn(selection, generation: epoch, expectedHostID: pin)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(data.host, generation - 1) }
    await #expect(throws: ConnectionError.stopped) { try await read("another", generation) }
    #expect(await host.requests.isEmpty)
    await #expect(throws: CommandError.self) { try await read(data.host, generation) }
    #expect(await host.requests == [selection.query])
    let report = try await read(data.host, generation)
    #expect(report.turns.count == 1 && report.hostID == data.host)
    #expect(await host.requests == [selection.query, selection.query])
}
