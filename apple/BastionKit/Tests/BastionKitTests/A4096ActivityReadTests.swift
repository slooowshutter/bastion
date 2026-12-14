import Foundation
import Testing
@testable import BastionKit

actor ActivityWire96: TransportDialer, Transport {
    let identity = BastionID.make()
    private let input = AsyncStream<Data>.makeStream()
    private var snapshot: BNHabitBook
    private var pending = [String]()
    private(set) var revisions = [String]()

    init(_ snapshot: BNHabitBook) { self.snapshot = snapshot }

    private var acknowledgeOnly = false
    func refuseToChange() { acknowledgeOnly = true }

    func dial() -> any Transport { self }

    func receive() async -> Data? {
        var next = input.stream.makeAsyncIterator()
        return await next.next()
    }

    func close() { input.continuation.finish() }

    func send(_ frame: Data) throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
        var result = BNHostMessage()
        switch packet.body {
        case .hello:
            result.welcome.protocol = Limits.protocolVersion
            result.welcome.hostID = identity
        case .ping(let ping): result.pong.nonce = ping.nonce
        case .command(let command):
            result.commandResult.commandID = command.commandID
            switch command.body {
            case .listHabits: result.commandResult.habitBook = snapshot
            case .readHabitActivity(let read):
                pending.append(command.commandID)
                revisions.append(read.expectedRevision)
                return
            case .changeHabit(let change):
                try #require(snapshot.revision == change.expectedRevision)
                let first = try #require(snapshot.habits.first)
                let id = first.task.habitID
                if !acknowledgeOnly {
                    switch change.action {
                    case .remove(id): snapshot.habits = []
                    case .pause(id):
                        snapshot.habits[0].nextMs = 0
                        snapshot.habits[0].skippedMs = []
                    case .resume(id): snapshot.habits[0].nextMs = Limits.habitEpochMs + Limits.habitWeekMs
                    case .skip(let slot) where slot.habitID == id:
                        snapshot.habits[0].skippedMs.append(slot.atMs)
                    case .restore(let slot) where slot.habitID == id:
                        snapshot.habits[0].skippedMs.removeAll { $0 == slot.atMs }
                    default:
                        Issue.record("Unexpected write")
                        close()
                        return
                    }
                    snapshot.revision = BastionID.make()
                }
                result.commandResult.done = .init()
            default:
                Issue.record("Unexpected command")
                close()
                return
            }
        default: return
        }
        input.continuation.yield(try FrameCodec.encode(result))
    }

    func waitForRead() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
        while pending.isEmpty && .now < deadline { await Task.yield() }
        try #require(!pending.isEmpty)
    }

    func reply(_ value: BNCommandResult.OneOf_Result) throws {
        let id = try #require(pending.first)
        pending.removeFirst()
        var result = BNHostMessage()
        result.commandResult.commandID = id
        result.commandResult.result = value
        input.continuation.yield(try FrameCodec.encode(result))
    }
}

@MainActor func withHabitActivity96(
    _ run: @MainActor (HabitBook, HabitBook.Target, ActivityWire96, BNHabitBook, BNHabitActivity) async throws -> Void
) async throws {
    let slot = Limits.habitEpochMs + Limits.habitWeekMs
    var source = BNHabitBook()
    source.revision = BastionID.make()
    source.checkedMs = slot - 1
    source.habits = [.with {
        $0.task.habitID = BastionID.make()
        $0.task.projectID = BastionID.make()
        $0.task.projectCreatedMs = Limits.habitEpochMs
        $0.task.projectName = "Design"
        $0.task.name = "Review"
        $0.createdMs = source.checkedMs
        $0.nextMs = slot
    }]
    let chart = BNHabitActivity.with {
        $0.checkedMs = slot
        $0.revision = source.revision
        $0.calls = Array(repeating: 0, count: Int(Limits.habitPastMs / Limits.habitBucketMs))
    }
    let wire = ActivityWire96(source)
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    _ = try await ready91(client)
    let target = HabitBook.Target(recordID: "saved", connection: client, expectedHostID: wire.identity, epoch: 1)
    let book = HabitBook()
    await book.load(target) { target }
    try #require(book.snapshot == source)
    try await run(book, target, wire, source, chart)
}

@Test @MainActor func a4096_earlierVisitCannotOverwriteChartOrSurviveRefresh() async throws {
    try await withHabitActivity96 { book, target, wire, source, chart in
        let first = book.activityVisit
        await book.readActivity(revision: BastionID.make(), on: target) { target }
        #expect(await wire.revisions.isEmpty)
        let task = Task { await book.readActivity(revision: source.revision, on: target) { target } }
        try await wire.waitForRead()
        #expect(book.activityVisit != first && book.readingActivity)
        await book.readActivity(revision: source.revision, on: target) { target }
        #expect(await wire.revisions == [source.revision])
        book.hideActivity()
        try await wire.reply(.habitActivity(chart))
        await task.value
        #expect(book.activity == nil && !book.readingActivity && book.activityMessage == nil)
        let next = Task { await book.readActivity(revision: source.revision, on: target) { target } }
        try await wire.waitForRead()
        try await wire.reply(.habitActivity(chart))
        await next.value
        #expect(book.activity == chart && book.snapshot == source)
        await book.load(target) { target }
        #expect(book.activity == nil && book.snapshot == source)
    }
}

@Test @MainActor func a4096_writesRetirePendingReadWithoutWaitingForIt() async throws {
    try await withHabitActivity96 { book, target, wire, source, chart in
        let read = Task { await book.readActivity(revision: source.revision, on: target) { target } }
        try await wire.waitForRead()
        let id = try #require(source.habits.first?.task.habitID)
        let removed = await book.change(.remove(id), revision: source.revision, on: target) { target }
        #expect(removed && book.snapshot?.habits.isEmpty == true)
        try await wire.reply(.habitActivity(chart))
        await read.value
        #expect(book.snapshot?.revision != source.revision && book.message == nil)
        #expect(book.activity == nil && book.activityMessage == nil && !book.readingActivity)
    }
}

@Test @MainActor func a4096_brokenSeriesOrEarlierClockNeverReplacesReports() async throws {
    try await withHabitActivity96 { book, target, wire, source, chart in
        let edits: [(inout BNHabitActivity) -> Void] = [
            { $0.revision = BastionID.make() }, { $0.calls.removeLast() },
            { $0.calls.append(0) }, { $0.calls[0] = UInt64.max },
            { $0.checkedMs = source.checkedMs - 1 }, { $0.checkedMs = UInt64.max },
        ]
        for edit in edits {
            var broken = chart
            edit(&broken)
            let task = Task { await book.readActivity(revision: source.revision, on: target) { target } }
            try await wire.waitForRead()
            try await wire.reply(.habitActivity(broken))
            await task.value
            #expect(book.snapshot == source && book.message == nil)
            #expect(book.activity == nil && book.activityMessage != nil && !book.readingActivity)
        }
    }
}

@Test @MainActor func a4096_movedHostAndStaleGenerationCannotRead() async throws {
    try await withHabitActivity96 { book, target, wire, source, chart in
        let client = target.connection
        let active = await client.chatActionGeneration
        let stale = try #require(active) + 1
        do {
            _ = try await client.habitActivity(source.revision, generation: stale, expectedHostID: wire.identity)
            Issue.record("Accepted a different generation")
        } catch ConnectionError.stopped {}
        #expect(await wire.revisions.isEmpty)
        final class Selection { var present = true }
        let selection = Selection()
        let read = Task {
            await book.readActivity(revision: source.revision, on: target) { selection.present ? target : nil }
        }
        try await wire.waitForRead()
        selection.present = false
        try await wire.reply(.habitActivity(chart))
        await read.value
        #expect(book.snapshot == nil && book.activity == nil && book.message == nil)
    }
}
