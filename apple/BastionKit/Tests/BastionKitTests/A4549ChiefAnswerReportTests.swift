import Foundation
import Testing
@testable import BastionKit

private typealias Window4549 = ChiefAnswerReport.Window

private func clock4549(_ zone: String = "UTC") throws -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    return calendar
}

private func page4549(_ window: Window4549) -> BNChiefAnswers {
    let outcomes: [BNChiefReceiptOutcome] = [.questionAnswered, .looksRight, .somethingWrong, .works, .doesNotWork]
    var reply = BNChiefAnswers()
    reply.target = window.request
    reply.receipts = outcomes.map { choice in
        .with {
            $0.itemID = BastionID.make()
            $0.answeredMs = window.request.toMs - 1
            $0.outcome = choice
        }
    }
    reply.receipts[4].answeredMs = window.request.fromMs
    return reply
}

@Test func a4549_theCheckedDayAndClockIncludeOnlyMillisecondsFromMidnightThroughTheTap() throws {
    let calendar = try clock4549()
    let start = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_780_000_000))
    let ms = UInt64(start.timeIntervalSince1970) * 1_000
    let tap = start.addingTimeInterval(1)
    for (offset, from, to) in [(0.0, ms, ms + 1_001), (0.00025, ms + 1, ms + 1_001), (-0.00025, ms, ms + 1_000)] {
        let window = try #require(Window4549(now: tap, calendar: calendar, offset: offset))
        #expect(window.checkedAt == tap)
        #expect(window.request.fromMs == from && window.request.toMs == to)
        let report = try #require(ChiefAnswerReport(page4549(window), window: window))
        #expect(report.reply.receipts.allSatisfy { start <= report.answerDate($0) && report.answerDate($0) <= tap })
        #expect(window.isCurrent(now: tap.addingTimeInterval(1), calendar: calendar, offset: offset))
        #expect(!window.isCurrent(now: start, calendar: calendar, offset: offset))
        #expect(!window.isCurrent(now: tap, calendar: calendar, offset: offset + 1))
        let other = try clock4549("Africa/Abidjan")
        #expect(!window.isCurrent(now: tap, calendar: other, offset: offset))
    }
    let midnight = try #require(Window4549(now: start, calendar: calendar, offset: 0))
    #expect(midnight.request.fromMs == ms && midnight.request.toMs == ms + 1)
    #expect(Window4549(now: start, calendar: calendar, offset: 0.00025) == nil)
    for bad in [Date.distantFuture, .distantPast, Date(timeIntervalSince1970: .infinity),
                Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: 1)] {
        #expect(Window4549(now: bad, calendar: calendar, offset: 0) == nil)
    }
    for bad in [Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude, Limits.chiefAnswerWindow] {
        #expect(Window4549(now: tap, calendar: calendar, offset: bad) == nil)
    }
}

@Test func a4549_aRepeatedHourCountsAndMidnightInvalidatesTheRead() throws {
    let calendar = try clock4549("America/New_York")
    let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1)))
    let next = try #require(calendar.date(byAdding: .day, value: 1, to: start))
    let tap = next.addingTimeInterval(-0.00025)
    let window = try #require(Window4549(now: tap, calendar: calendar, offset: 0))
    #expect(window.request.toMs - window.request.fromMs == UInt64(Limits.chiefAnswerWindow * 1_000))
    #expect(window.isCurrent(now: tap, calendar: calendar, offset: 0))
    #expect(!window.isCurrent(now: next, calendar: calendar, offset: 0))
}

@Test func a4549_onlyTheExactWindowWithOrderedUniqueReceiptsAndPossibleCutIsAccepted() throws {
    let calendar = try clock4549()
    let window = try #require(Window4549(now: Date(timeIntervalSince1970: 1_780_000_000), calendar: calendar, offset: 0))
    let page = page4549(window)
    #expect(ChiefAnswerReport(page, window: window)?.reply == page)
    let unknown = try BNChiefAnswers(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let changes: [(inout BNChiefAnswers) -> Void] = [
        { $0.clearTarget() }, { $0.target.fromMs += 1 }, { $0.target.toMs += 1 },
        { $0.unknownFields = unknown }, { $0.target.unknownFields = unknown }, { $0.receipts[0].unknownFields = unknown },
        { $0.receipts[0].itemID = "" }, { $0.receipts[0].itemID = page.receipts[1].itemID },
        { $0.receipts[0].outcome = .unspecified }, { $0.receipts[0].outcome = .UNRECOGNIZED(99) },
        { $0.receipts[0].answeredMs = window.request.toMs }, { $0.receipts[4].answeredMs = window.request.fromMs - 1 },
        { $0.receipts.reverse() }, { $0.cut = true }
    ]
    for change in changes {
        var bad = page
        change(&bad)
        #expect(ChiefAnswerReport(bad, window: window) == nil)
    }
    var full = BNChiefAnswers.with { $0.target = window.request }
    #expect(ChiefAnswerReport(full, window: window)?.reply.receipts.isEmpty == true)
    full.receipts = (0..<Limits.chiefAnswersMax).map { _ in
        .with { $0.itemID = BastionID.make(); $0.answeredMs = window.request.fromMs; $0.outcome = .works }
    }
    for cut in [false, true] {
        full.cut = cut
        #expect(ChiefAnswerReport(full, window: window)?.reply.cut == cut)
    }
    full.receipts.append(page.receipts[4])
    #expect(ChiefAnswerReport(full, window: window) == nil)
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4549_anExplicitPairedReadHasNoFallbackReplayOrStoredResult(_ version: UInt32) async throws {
    let host = BastionID.make()
    let calendar = try clock4549()
    let window = try #require(Window4549(now: Date(timeIntervalSince1970: 1_780_000_000), calendar: calendar, offset: 0))
    let page = page4549(window)
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let hello = try send(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let subscribe = try send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let welcome = BNWelcome.with {
        $0.protocol = version
        $0.hostID = host
        $0.hostTimeMs = UInt64(Date().timeIntervalSince1970 * 1_000)
    }
    let start = [hello, try receive(.welcome(welcome)), subscribe]
    let id = BastionID.make()
    let read = try send(.command(.with { $0.commandID = id; $0.readChiefAnswers = window.request }))
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let refusal = try receive(.commandResult(.with {
        $0.commandID = id
        $0.error.code = .failedPrecondition
        $0.error.message = "Private diagnostics"
    }))
    let wrong = try receive(.commandResult(.with { $0.commandID = id; $0.done = .init() }))
    let dirty = try receive(.commandResult(.with { $0.commandID = id; $0.chiefAnswers = page; $0.unknownFields = unknown }))
    let success = try receive(.commandResult(.with { $0.commandID = id; $0.chiefAnswers = page }))
    let wire = ReplayDialer(connections: [
        start + [read], start + [read, refusal, read, wrong, read, dirty, read, success, read, read]
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func commands(on source: ReplayDialer) async throws -> [BNCommand] {
        try await source.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command
        }
    }
    func check(_ generation: Int) async throws -> ChiefAnswerReport {
        try await client.chiefAnswers(window, generation: generation, expectedHostID: host)
    }
    await #expect(throws: CommandError.self) { try await client.run(.readChiefAnswers(window.request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.chiefAnswers(window, generation: generation, expectedHostID: BastionID.make())
    }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await check(generation) }
        #expect(try await commands(on: wire).isEmpty)
        return
    }
    var unverified = welcome
    unverified.hostTimeMs = 0
    let noClock = ReplayDialer(connections: [[hello, try receive(.welcome(unverified)), subscribe, read]])
    let other = Connection(dialer: noClock, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await other.start()
    defer { Task { await other.stop() } }
    let epoch = try await ready91(other)
    await #expect(throws: ConnectionError.stopped) {
        try await other.chiefAnswers(window, generation: epoch, expectedHostID: host)
    }
    #expect(try await commands(on: noClock).isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await check(generation) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await check(generation) }
    do {
        _ = try await check(next)
        Issue.record("A refused history read was accepted")
    } catch let error as CommandError {
        #expect(error.message == "This Mac could not read Chief answers.")
    }
    for _ in [wrong, dirty] {
        await #expect(throws: CommandError.self) { try await check(next) }
    }
    let report = try await check(next)
    #expect(report.window == window && report.reply == page)
    let pending = Task { try await client.chiefAnswers(window, generation: next, expectedHostID: host) }
    let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
    while try await commands(on: wire).count < 6 && .now < deadline { await Task.yield() }
    pending.cancel()
    await #expect(throws: CancellationError.self) { try await pending.value }
    let sent = try await commands(on: wire)
    #expect(sent.count == 6 && Set(sent.map(\.commandID)).count == sent.count)
    #expect(sent.allSatisfy { $0.body == .readChiefAnswers(window.request) })
    #expect(await wire.allMismatches().isEmpty)
}
