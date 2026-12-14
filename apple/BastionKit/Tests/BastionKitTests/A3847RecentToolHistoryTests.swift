import Foundation
import Testing
@testable import BastionKit

private struct Sample47: Sendable {
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 10
        $0.lastSeq = 19
    }

    func event(_ seq: UInt64, _ id: String, _ status: BNToolStatus) -> BNAgentEvent {
        var event = BNAgentEvent()
        event.seq = seq
        event.tsMs = seq + 100
        event.itemID = id
        event.turnID = "turn"
        event.itemCompleted.item = .with {
            $0.kind = .toolCall
            $0.toolKind = .execute
            $0.itemID = id
            $0.status = status
        }
        return event
    }

    func reply(_ target: BNReadRecentTools) -> BNRecentTools {
        var first = event(5, "older", .running)
        first.itemCompleted.item.inputJson = #"{"command":"echo hello"}"#
        var last = event(18, "older", .completed)
        last.itemCompleted.item.output = "hello"
        let failed = event(11, "other", .failed)
        return BNRecentTools.with {
            $0.target = target
            $0.firstSeq = 4
            $0.events = [first, failed, event(13, "open", .running), last]
        }
    }
}

@Test func a3847_activeCallsStayOutAndFinishedCallsUseEndOrderAndOnlyMeasuredTimes() throws {
    let data = Sample47()
    let target = try #require(RecentToolHistory.target(data.chat))
    let page = data.reply(target)
    let history = try #require(RecentToolHistory(page, target: target))
    #expect(history.hasEarlierEvents && history.calls.count == 2)
    let measured = try #require(history.calls.first)
    #expect(measured.input == #"{"command":"echo hello"}"#)
    #expect(measured.output == "hello" && measured.durationMs == 13)
    #expect(measured.line.command.isEmpty && measured.line.fileReference == nil)
    #expect(measured.shortName == nil && measured.id != "older")
    let failed = try #require(history.calls.last)
    #expect(failed.failed && failed.durationMs == nil && failed.input == "No input recorded.")
}

@Test func a3847_noUnsafeFieldsOrPartlyHiddenValuesSurviveProjection() throws {
    let data = Sample47()
    let target = try #require(RecentToolHistory.target(data.chat))
    var page = data.reply(target)
    page.events[0].itemCompleted.item.inputJson = #"{"password":"example"}"#
    page.events[3].itemCompleted.item.output = #"{"authorization":"example"}"#
    let masked = try #require(RecentToolHistory(page, target: target)?.calls.first)
    #expect(!masked.line.inputJSON.contains("example") && !masked.line.output.contains("example"))
    page = data.reply(target)
    page.events[3].itemCompleted.item.inputCut = true
    page.events[3].itemCompleted.item.output = ""
    page.events[3].itemCompleted.item.outputCut = true
    let cut = try #require(RecentToolHistory(page, target: target)?.calls.first)
    #expect(cut.inputCut && cut.line.inputJSON.isEmpty && cut.line.outputCut)
    page.events = []
    page.firstSeq = 1
    let empty = try #require(RecentToolHistory(page, target: target))
    #expect(!empty.hasEarlierEvents && empty.calls.isEmpty)
}

@Test func a3847_refusesMissingOrAmbiguousEvidence() throws {
    let data = Sample47()
    let target = try #require(RecentToolHistory.target(data.chat))
    for cursor: UInt64 in [0, .max] {
        var chat = data.chat
        chat.lastSeq = cursor
        #expect(RecentToolHistory.target(chat) == nil)
    }
    let changes: [(inout BNRecentTools) -> Void] = [
        { $0.target.workspaceID = BastionID.make() },
        { $0.target.chatID = BastionID.make() },
        { $0.target.chatCreatedMs += 1 },
        { $0.target.throughSeq -= 1 },
        { $0.firstSeq = 0 },
        { $0.firstSeq = 6 },
        { $0.events[3].seq = 20 },
        { $0.events[2].seq = 11 },
        { $0.events[0].rawRef.segment = 1 },
        { $0.events[1].itemCompleted.item.itemID = "older" },
        { $0.events[3].turnID = "other" },
        { $0.events[1].itemCompleted.item.toolKind = .unspecified },
        { $0.events[3].itemCompleted.item.redacted = true },
        { $0.events[3].itemCompleted.item.inputJson = "fragment"; $0.events[3].itemCompleted.item.inputCut = true },
        { $0.events[0].itemCompleted.item.output = "unconfirmed" },
        { $0.events[1].itemCompleted.item.text = "other message" },
        { $0.events[1].prompt = .init() },
        { $0.events.append(data.event(19, "older", .completed)) },
        { $0.events = [data.event(5, "caf\u{e9}", .running), data.event(6, "cafe\u{301}", .failed)] }
    ]
    for (index, change) in changes.enumerated() {
        var page = data.reply(target)
        change(&page)
        #expect(RecentToolHistory(page, target: target) == nil, "Invalid page \(index)")
    }
}

private actor RecentWire47: TransportDialer {
    let example = Sample47()
    let host = BastionID.make()
    private(set) var requests = [BNReadRecentTools]()

    func dial() -> any Transport { Channel(wire: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        guard case .readRecentTools(let target) = command.body else {
            Issue.record("Unexpected command")
            return nil
        }
        requests.append(target)
        var result = BNCommandResult()
        result.commandID = command.commandID
        switch requests.count {
        case 1:
            result.error.code = .failedPrecondition
            result.error.message = "Private host details"
        case 2: return nil
        default: result.recentTools = example.reply(target)
        }
        return result
    }

    private struct Channel: Transport {
        let wire: RecentWire47
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var next = inbound.stream.makeAsyncIterator()
            return await next.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch request.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = wire.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await wire.answer(command) else {
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3847_oneBoundRequestWithoutReplayOrUnfilteredErrors() async throws {
    let wire = RecentWire47()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let target = try #require(RecentToolHistory.target(wire.example.chat))
    func read(_ epoch: Int) async throws -> RecentToolHistory {
        try await client.recentToolHistory(wire.example.chat, generation: epoch, expectedHostID: wire.host)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.recentToolHistory(wire.example.chat, generation: generation, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) { try await read(generation - 1) }
    #expect(await wire.requests.isEmpty)
    do {
        _ = try await read(generation)
        Issue.record("An unavailable report was accepted")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Private"))
    }
    #expect(await wire.requests == [target])
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(generation) }
    #expect(await wire.requests == [target, target])
    let history = try await read(fresh)
    #expect(history.calls.count == 2)
    #expect(await wire.requests == [target, target, target])
}
