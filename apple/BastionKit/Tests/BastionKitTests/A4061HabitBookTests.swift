import Foundation
import Testing
@testable import BastionKit

private actor A4061Host: TransportDialer {
    let identity = "café"
    let version: UInt32
    private(set) var requests: [BNCommand] = []
    private var replies: [(BNCommandResult.OneOf_Result, Bool)] = []
    private var pending: (Data, AsyncStream<Data>.Continuation)?

    init(_ version: UInt32 = Limits.protocolVersion) { self.version = version }

    func dial() -> any Transport { Wire(host: self) }

    func queue(_ reply: BNCommandResult.OneOf_Result, hold: Bool = false) {
        replies.append((reply, hold))
    }

    func waitForRequest() async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
        while pending == nil && .now < deadline { await Task.yield() }
        try #require(pending != nil)
    }

    func release() {
        if let (bytes, sink) = pending { sink.yield(bytes) }
        pending = nil
    }

    private func answer(_ command: BNCommand, to sink: AsyncStream<Data>.Continuation) throws {
        requests.append(command)
        guard !replies.isEmpty else {
            Issue.record("Unexpected habit request")
            sink.finish()
            return
        }
        let (reply, hold) = replies.removeFirst()
        var response = BNHostMessage()
        response.commandResult.commandID = command.commandID
        response.commandResult.result = reply
        let bytes = try FrameCodec.encode(response)
        if hold { pending = (bytes, sink) }
        else { sink.yield(bytes) }
    }

    private struct Wire: Transport {
        let host: A4061Host
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello:
                answer.welcome.protocol = host.version
                answer.welcome.hostID = host.identity
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                try await host.answer(command, to: inbound.continuation)
                return
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

private func a4061Sample() -> BNHabitBook {
    let first = Limits.habitEpochMs + Limits.habitWeekMs
    var habit = BNHabit()
    habit.task.habitID = BastionID.make()
    habit.task.projectID = BastionID.make()
    habit.task.projectCreatedMs = Limits.habitEpochMs
    habit.task.projectName = "Design"
    habit.task.name = "Weekly review"
    habit.task.note = "Café"
    habit.createdMs = first - 1
    habit.nextMs = first
    return .with {
        $0.revision = BastionID.make()
        $0.checkedMs = habit.createdMs
        $0.habits = [habit]
    }
}

private func a4061Report(_ time: UInt64, manual: Bool) -> BNHabitRun {
    .with {
        $0.fromMs = time - Limits.habitWeekMs
        $0.toMs = time
        $0.ranMs = time
        $0.manual = manual
        $0.workspaces = 1
        $0.chats = 2
        $0.turns = 3
        $0.failedTurns = 1
        $0.calls = 4
        $0.failedCalls = 2
    }
}

@MainActor private func a4061WithHost(
    _ test: @MainActor (A4061Host, HabitBook, HabitBook.Target) async throws -> Void
) async throws {
    let host = A4061Host()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let book = HabitBook()
    do {
        _ = try await ready91(client)
        let target = HabitBook.Target(recordID: "saved", connection: client, expectedHostID: host.identity, epoch: 1)
        try await test(host, book, target)
    } catch {
        book.close()
        await client.stop()
        throw error
    }
    book.close()
    await client.stop()
}

@MainActor @Test func a4061_changesReadBackEachExactRevisionAndKeepManualReportsSeparate() async throws {
    try await a4061WithHost { host, book, target in
        let sample = a4061Sample()
        let row = sample.habits[0]
        let id = row.task.habitID
        var latest = BNHabitBook()
        latest.checkedMs = sample.checkedMs
        await host.queue(.habitBook(latest))
        await book.load(target) { target }
        try #require(book.snapshot == latest)

        @MainActor func send(_ action: BNChangeHabit.OneOf_Action, after result: BNHabitBook) async throws {
            let revision = try #require(book.snapshot?.revision)
            await host.queue(.done(.init()))
            await host.queue(.habitBook(result))
            let saved = await book.change(action, revision: revision, on: target) { target }
            try #require(saved && book.snapshot == result)
            #expect(!book.saving && !book.loading && book.message == nil)
            let requests = await host.requests
            let change = try #require(requests.dropLast().last?.changeHabit)
            #expect(change.expectedRevision == revision)
            #expect(change.action == action)
            #expect(requests.last?.body == .listHabits(.init()))
        }
        latest = sample
        try await send(.create(row.task), after: latest)
        let slot = BNHabitSlot.with { $0.habitID = id; $0.atMs = row.nextMs + Limits.habitWeekMs }
        latest.revision = BastionID.make()
        latest.habits[0].skippedMs = [slot.atMs]
        try await send(.skip(slot), after: latest)
        latest.revision = BastionID.make()
        latest.habits[0].skippedMs = []
        try await send(.restore(slot), after: latest)
        latest.revision = BastionID.make()
        latest.habits[0].nextMs = 0
        try await send(.pause(id), after: latest)
        latest.revision = BastionID.make()
        latest.habits[0].history = [a4061Report(latest.checkedMs, manual: true)]
        try await send(.runNow(id), after: latest)
        latest.revision = BastionID.make()
        latest.habits[0].nextMs = row.nextMs
        try await send(.resume(id), after: latest)
        latest.revision = BastionID.make()
        latest.habits = []
        try await send(.remove(id), after: latest)
        #expect(await host.requests.count == 15)
    }
}

@MainActor @Test func a4061_staleTextClockAndRefusalCannotConfirmAManualRun() async throws {
    try await a4061WithHost { host, book, target in
        let sample = a4061Sample()
        let row = sample.habits[0]
        let run = BNChangeHabit.OneOf_Action.runNow(row.task.habitID)
        await host.queue(.habitBook(sample))
        await book.load(target) { target }
        #expect(await book.change(run, revision: BastionID.make(), on: target) { target } == false)
        #expect(await book.change(.pause(BastionID.make()), revision: sample.revision, on: target) { target } == false)
        #expect(await host.requests.count == 1)
        var changed = sample
        changed.revision = BastionID.make()
        changed.habits[0].task.note = "Cafe\u{301}"
        changed.habits[0].history = [a4061Report(sample.checkedMs, manual: true)]
        await host.queue(.done(.init()))
        await host.queue(.habitBook(changed))
        #expect(await book.change(run, revision: sample.revision, on: target) { target } == false)
        #expect(book.message != nil && book.snapshot?.revision == changed.revision)
        var scheduled = changed
        scheduled.checkedMs = row.nextMs
        scheduled.habits[0].lastSlotMs = row.nextMs
        scheduled.habits[0].nextMs += Limits.habitWeekMs
        scheduled.habits[0].history.insert(a4061Report(row.nextMs, manual: false), at: 0)
        scheduled.revision = BastionID.make()
        await host.queue(.done(.init()))
        await host.queue(.habitBook(scheduled))
        #expect(await book.change(run, revision: changed.revision, on: target) { target } == false)
        #expect(book.snapshot?.revision == scheduled.revision)
        await host.queue(.error(.with { $0.code = .failedPrecondition; $0.message = "Private server text" }))
        #expect(await book.change(run, revision: scheduled.revision, on: target) { target } == false)
        #expect(book.message?.contains("Private") == false && book.snapshot == nil)
        #expect(await host.requests.count == 6)
    }
}

@MainActor @Test func a4061_aLateReadOrWriteCannotFollowAChangedEpochOrClosedPage() async throws {
    @MainActor final class Selection { var target: HabitBook.Target? }
    try await a4061WithHost { host, book, target in
        let live = Selection()
        live.target = target
        let sample = a4061Sample()
        let run = BNChangeHabit.OneOf_Action.runNow(sample.habits[0].task.habitID)
        await host.queue(.habitBook(sample), hold: true)
        let first = Task { await book.load(target) { live.target } }
        try await host.waitForRequest()
        #expect(book.loading && book.snapshot == nil)
        await book.load(target) { live.target }
        live.target = .init(recordID: target.recordID, connection: target.connection, expectedHostID: host.identity, epoch: 2)
        await host.release()
        await first.value
        #expect(book.snapshot == nil && !book.loading)
        live.target = target
        await host.queue(.habitBook(sample))
        await book.load(target) { live.target }
        await host.queue(.done(.init()), hold: true)
        let write = Task { await book.change(run, revision: sample.revision, on: target) { live.target } }
        try await host.waitForRequest()
        #expect(book.saving && book.snapshot == sample)
        #expect(await book.change(run, revision: sample.revision, on: target) { live.target } == false)
        live.target = nil
        await host.release()
        #expect(await write.value == false)
        #expect(book.snapshot == nil && book.message == nil && !book.saving)
        await host.queue(.habitBook(sample), hold: true)
        let last = Task { await book.load(target) { target } }
        try await host.waitForRequest()
        book.close()
        await last.value
        await host.release()
        #expect(book.snapshot == nil && !book.loading && !book.saving)
        #expect(await host.requests.count == 4)
    }
}

@Test func a4061_onlyTheCurrentProtocolGenerationAndExactHostCanReachTheWire() async throws {
    for version in [UInt32(1), Limits.protocolVersion] {
        let host = A4061Host(version)
        let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        let generation = try await ready91(client)
        let draft = a4061Sample().habits[0].task
        var command = BNChangeHabit()
        command.action = .create(draft)
        await #expect(throws: ConnectionError.stopped) {
            try await client.habits(generation: generation, expectedHostID: "cafe\u{301}")
        }
        await #expect(throws: ConnectionError.stopped) {
            try await client.changeHabit(command, generation: generation - 1, expectedHostID: host.identity)
        }
        if version == 1 {
            await #expect(throws: CommandError.self) {
                try await client.habits(generation: generation, expectedHostID: nil)
            }
        } else {
            command.create.note = "\u{202e}Direction"
            await #expect(throws: CommandError.self) {
                try await client.changeHabit(command, generation: generation, expectedHostID: host.identity)
            }
        }
        #expect(await host.requests.isEmpty)
        await client.stop()
    }
}

@MainActor @Test func a4061_malformedRowsSlotsAndCountsAreNeverDisplayedOrSent() async throws {
    var sample = a4061Sample()
    let slot = sample.habits[0].nextMs
    sample.checkedMs = slot
    sample.habits[0].lastSlotMs = slot
    sample.habits[0].nextMs += Limits.habitWeekMs
    sample.habits[0].history = [a4061Report(slot, manual: false)]
    let next = sample.habits[0].nextMs
    let row = sample.habits[0]
    let unknown = try BNHabitBook(serializedBytes: [UInt8(0xf8), 0x07, 0x01]).unknownFields
    try #require(try HabitBook.valid(sample))
    let bad: [(inout BNHabitBook) -> Void] = [
        { $0.revision = "" },
        { $0.checkedMs = 0 },
        { $0.unknownFields = unknown },
        { $0.habits.append(row) },
        { $0.habits[0].unknownFields = unknown },
        { $0.habits[0].clearTask() },
        { $0.habits[0].task.projectID = "missing" },
        { $0.habits[0].task.projectCreatedMs = .max },
        { $0.habits[0].task.name = "Leading\n" },
        { $0.habits[0].task.note = "\u{2066}Hidden" },
        { $0.habits[0].task.projectName = String(repeating: "a", count: Limits.nameMaxChars + 1) },
        { $0.habits[0].task.note = String(repeating: "a", count: Limits.ideaTextMaxBytes + 1) },
        { $0.habits[0].lastSlotMs = 0 },
        { $0.habits[0].lastSlotMs = next },
        { $0.habits[0].nextMs = next + 1 },
        { $0.habits[0].skippedMs = [next, next] },
        { $0.habits[0].skippedMs = [next + UInt64(Limits.habitUpcoming) * Limits.habitWeekMs] },
        { $0.habits[0].history.append(row.history[0]) },
        { $0.habits[0].history[0].fromMs = .max },
        { $0.habits[0].history[0].ranMs = slot - 1 },
        { $0.habits[0].history[0].workspaces = 0 },
        { $0.habits[0].history[0].chats = 0 },
        { $0.habits[0].history[0].calls = .max },
        { $0.habits[0].history[0].failedCalls = row.history[0].calls + 1 },
        { $0.habits[0].history[0].failedTurns = row.history[0].turns + 1 },
        { $0.habits[0].history[0].unknownFields = unknown },
    ]
    for alter in bad {
        var changed = sample
        alter(&changed)
        #expect(try HabitBook.valid(changed) == false)
    }
    let old = BNHabitSlot.with { $0.habitID = row.task.habitID; $0.atMs = slot }
    #expect(HabitBook.request(.skip(old), in: sample) == nil)
    #expect(HabitBook.request(.create(row.task), in: sample) == nil)
    #expect(HabitBook.request(.resume(row.task.habitID), in: sample) == nil)
    try await a4061WithHost { host, book, target in
        var malformed = sample
        malformed.habits.append(row)
        await host.queue(.habitBook(malformed))
        await book.load(target) { target }
        #expect(book.snapshot == nil && book.message != nil)
        #expect(await host.requests.count == 1)
    }
}

@MainActor @Test func a4061_aReconnectedGenerationRequiresANewReadBeforeSaving() async throws {
    try await a4061WithHost { host, book, target in
        let sample = a4061Sample()
        let id = sample.habits[0].task.habitID
        await host.queue(.habitBook(sample))
        await book.load(target) { target }
        try #require(book.snapshot == sample)
        let old = try #require(await target.connection.chatActionGeneration)
        await target.connection.stop()
        await target.connection.start()
        let new = try await ready91(target.connection)
        try #require(new != old)
        let changed = await book.change(.pause(id), revision: sample.revision, on: target) { target }
        #expect(!changed && book.snapshot == nil && book.message != nil)
        #expect(await host.requests.count == 1)
        await host.queue(.habitBook(sample))
        await book.load(target) { target }
        #expect(book.snapshot == sample && book.message == nil)
        #expect(await host.requests.count == 2)
    }
}
