import Foundation
import Testing
@testable import BastionKit

private func chat4337() -> BNChat {
    .with {
        $0.workspaceID = BastionID.make()
        $0.chatID = BastionID.make()
        $0.createdMs = 100
        $0.lastSeq = 30
    }
}

private func page4337(_ target: BNReadRecentTurns) -> BNRecentTurns {
    func turn(_ start: UInt64, _ end: UInt64, _ from: UInt64, _ to: UInt64, _ status: BNTurnStatus) -> BNRecordedTurn {
        .with {
            $0.startedSeq = start
            $0.startedMs = from
            $0.outcome.seq = end
            $0.outcome.completedMs = to
            $0.outcome.status = status
        }
    }
    return .with {
        $0.target = target
        $0.firstSeq = 3
        $0.turns = [
            turn(3, 5, 100, 800, .completed), turn(8, 10, 800, 800, .failed),
            turn(13, 14, 900, 2_000, .interrupted), turn(18, 30, 2_500, 7_000, .maxTurns)
        ]
        $0.turns[0].outcome.durationMs = 0
        $0.turns[3].outcome.durationMs = 1_000
    }
}

@Test func a4337_completePairsPreserveElapsedAndReportedTimesSeparately() throws {
    let chat = chat4337()
    let target = try #require(RecentTurnHistory.target(chat))
    #expect(target.workspaceID == chat.workspaceID && target.chatID == chat.chatID)
    #expect(target.chatCreatedMs == chat.createdMs && target.throughSeq == chat.lastSeq)
    let page = page4337(target)
    let decoded = try BNRecentTurns(serializedBytes: page.serializedData())
    let report = try #require(RecentTurnHistory(decoded, target: target))
    #expect(report.hasEarlierEvents && report.turns == page.turns)
    #expect(report.turns[0].outcome.hasDurationMs && report.turns[0].outcome.durationMs == 0)
    #expect(!report.turns[1].outcome.hasDurationMs)
    let last = try #require(report.turns.last)
    #expect(last.outcome.completedMs - last.startedMs == 4_500 && last.outcome.durationMs == 1_000)
    for first in [1, target.throughSeq] {
        let empty = BNRecentTurns.with { $0.target = target; $0.firstSeq = first }
        let history = try #require(RecentTurnHistory(empty, target: target))
        #expect(history.turns.isEmpty && history.hasEarlierEvents == (first > 1))
    }
}

@Test func a4337_rejectsAmbiguousOverlappingAndUnknownData() throws {
    let target = try #require(RecentTurnHistory.target(chat4337()))
    let unknown = try BNRecentTurns(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    let invalid: [(inout BNRecentTurns) -> Void] = [
        { $0.clearTarget() }, { $0.target.chatID = BastionID.make() }, { $0.target.workspaceID = BastionID.make() },
        { $0.target.chatCreatedMs += 1 }, { $0.target.throughSeq += 1 },
        { $0.unknownFields = unknown }, { $0.target.unknownFields = unknown },
        { $0.turns[0].unknownFields = unknown }, { $0.turns[0].outcome.unknownFields = unknown },
        { $0.firstSeq = 0 }, { $0.firstSeq += 1 }, { $0.turns = []; $0.firstSeq = target.throughSeq + 1 },
        { $0.turns[1] = $0.turns[0] }, { $0.turns.swapAt(1, 2) }, { $0.turns[1].startedSeq = 5 },
        { $0.turns[1].outcome.seq = 8 }, { $0.turns[3].outcome.seq += 1 },
        { $0.turns[0].startedMs -= 1 }, { $0.turns[1].startedMs -= 1 },
        { $0.turns[1].outcome.completedMs -= 1 }, { $0.turns[3].outcome.completedMs = .max },
        { $0.turns[2].clearOutcome() }, { $0.turns[1].outcome.status = .unspecified },
        { $0.turns[3].outcome.status = .UNRECOGNIZED(123) }
    ]
    for (index, edit) in invalid.enumerated() {
        var page = page4337(target)
        edit(&page)
        #expect(RecentTurnHistory(page, target: target) == nil, "Invalid page \(index)")
    }
}

private actor TurnsHost4337: TransportDialer {
    let id = BastionID.make()
    let version: UInt32
    private(set) var requests = [BNReadRecentTurns]()

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) throws -> BNCommandResult? {
        guard case .readRecentTurns(let target) = command.body else {
            Issue.record("Unexpected fallback command")
            return nil
        }
        requests.append(target)
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        switch requests.count {
        case 1:
            reply.error.code = .notFound
            reply.error.message = "Private journal details"
        case 2: reply.done = .init()
        case 3:
            reply.recentTurns = page4337(target)
            reply.recentTurns.target.throughSeq += 1
        case 4:
            reply.recentTurns = page4337(target)
            reply.unknownFields = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
        case 5: return nil
        default: reply.recentTurns = page4337(target)
        }
        return reply
    }

    private struct Wire: Transport {
        let host: TurnsHost4337
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var next = inbound.stream.makeAsyncIterator()
            return await next.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var result = BNHostMessage()
            switch packet.body {
            case .hello:
                result.welcome.protocol = host.version
                result.welcome.hostID = host.id
            case .ping(let ping): result.pong.nonce = ping.nonce
            case .subscribe(let sub):
                #expect(!sub.stream.hasPrefix("session:"))
                return
            case .command(let command):
                guard let answer = try await host.answer(command) else { return inbound.continuation.finish() }
                result.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(result))
        }
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4337_onePrivateReadOnTheExpectedGenerationOnly(_ version: UInt32) async throws {
    let host = TurnsHost4337(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let chat = chat4337()
    let target = try #require(RecentTurnHistory.target(chat))
    func read(_ generation: Int) async throws -> RecentTurnHistory {
        try await client.recentTurnHistory(chat, generation: generation, expectedHostID: host.id)
    }
    await #expect(throws: CommandError.self) { try await client.run(.readRecentTurns(target)) }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await read(generation) }
        #expect(await host.requests.isEmpty)
        return
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.recentTurnHistory(chat, generation: generation, expectedHostID: BastionID.make())
    }
    for cursor: UInt64 in [0, .max] {
        let invalid = BNChat.with { $0 = chat; $0.lastSeq = cursor }
        await #expect(throws: CommandError.self) {
            try await client.recentTurnHistory(invalid, generation: generation, expectedHostID: host.id)
        }
    }
    #expect(await host.requests.isEmpty)
    do {
        _ = try await read(generation)
        Issue.record("Refused page was accepted")
    } catch let error as CommandError {
        #expect(error.code == .notFound && !error.message.contains("Private"))
    }
    for _ in 2...4 {
        await #expect(throws: CommandError.self) { try await read(generation) }
    }
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    #expect(await host.requests == Array(repeating: target, count: 5))
    let history = try await read(next)
    #expect(history.turns == page4337(target).turns)
    #expect(await host.requests == Array(repeating: target, count: 6))
}
