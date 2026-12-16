import SwiftUI
import Testing
@testable import BastionKit

private actor HabitReadbacks77: TransportDialer, Transport {
    let identity = BastionID.make()
    private let input = AsyncStream<Data>.makeStream()
    private var replies: [BNCommandResult.OneOf_Result]

    init(_ replies: [BNCommandResult.OneOf_Result]) { self.replies = replies }

    func dial() -> any Transport { self }
    func close() { input.continuation.finish() }

    func receive() async -> Data? {
        var iterator = input.stream.makeAsyncIterator()
        return await iterator.next()
    }

    func send(_ frame: Data) throws {
        guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
        var result = BNHostMessage()
        switch request.body {
        case .hello:
            result.welcome.protocol = Limits.protocolVersion
            result.welcome.hostID = identity
        case .ping(let ping): result.pong.nonce = ping.nonce
        case .command(let command):
            result.commandResult.commandID = command.commandID
            switch command.body {
            case .changeHabit:
                result.commandResult.done = .init()
            case .listHabits where !replies.isEmpty:
                result.commandResult.result = replies.removeFirst()
            default:
                Issue.record("Unexpected habit command")
                close()
                return
            }
        default: return
        }
        input.continuation.yield(try FrameCodec.encode(result))
    }
}

@MainActor private func withReadbacks77(
    _ replies: [BNCommandResult.OneOf_Result],
    _ check: @MainActor (HabitBook, HabitBook.Target) async throws -> Void
) async throws {
    let wire = HabitReadbacks77(replies)
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    let book = HabitBook()
    await client.start()
    defer {
        book.close()
        Task { await client.stop() }
    }
    _ = try await ready91(client)
    let target = HabitBook.Target(recordID: "saved", connection: client, expectedHostID: wire.identity, epoch: 1)
    await book.load(target) { target }
    try #require(book.snapshot != nil && book.notice == nil)
    try await check(book, target)
}

private func habit77() -> BNHabit {
    .with {
        $0.task.habitID = BastionID.make()
        $0.task.projectID = BastionID.make()
        $0.task.projectCreatedMs = Limits.habitEpochMs
        $0.task.projectName = "Studio"
        $0.task.name = "Weekly design and tooling review for the whole project"
        $0.nextMs = Limits.habitEpochMs + Limits.habitWeekMs
        $0.createdMs = $0.nextMs - 1
    }
}

@Test @MainActor func a4277_creationShowsTheVerifiedSlotAndWrapsAtTheMatchingRow() async throws {
    let row = habit77()
    let empty = BNHabitBook.with { $0.checkedMs = row.createdMs }
    let fresh = BNHabitBook.with {
        $0.revision = BastionID.make()
        $0.checkedMs = row.createdMs
        $0.habits = [row]
    }
    try await withReadbacks77([.habitBook(empty), .habitBook(fresh)]) { book, target in
        var draft = row.task
        draft.name = "  \(row.task.name)  "
        let saved = await book.change(.create(draft), revision: empty.revision, on: target) { target }
        try #require(saved && book.snapshot == fresh)
        let text = try #require(book.notice)
        #expect(text.contains("Created “\(row.task.name)”"))
        #expect(text.contains(HabitRow.date(row.nextMs)) && text.contains(" UTC"))

        @MainActor func height(_ width: CGFloat, id: String, revision: String, visible: Bool = true) throws -> Int {
            let board = HabitBoard(book: book, target: target, machine: "Studio Mac", projects: []) {
                visible ? target : nil
            }
            let view = VStack(spacing: 0) {
                board.confirmation(for: id, revision: revision)
                Color.clear.frame(height: 1)
            }
            .frame(width: width)
            .dynamicTypeSize(.accessibility3)
            let image = try #require(ImageRenderer(content: view).cgImage)
            return image.height
        }
        let id = row.task.habitID
        let narrow = try height(220, id: id, revision: fresh.revision)
        let wide = try height(720, id: id, revision: fresh.revision)
        let hidden = try height(220, id: BastionID.make(), revision: fresh.revision)
        let full = Text(verbatim: text).font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(width: 220).dynamicTypeSize(.accessibility3)
        let minimum = try #require(ImageRenderer(content: full).cgImage)
        #expect(narrow >= minimum.height && narrow > wide && wide > hidden)
        #expect(try height(220, id: id, revision: empty.revision) == hidden)
        #expect(try height(220, id: id, revision: fresh.revision, visible: false) == hidden)
        book.dismissNotice()
        #expect(book.notice == nil && book.noticeHabitID == nil)
        #expect(try height(220, id: id, revision: fresh.revision) == hidden)
    }
}

@Test @MainActor func a4277_manualCountsIncludeEndedFailuresAndKeepTheSchedule() async throws {
    var row = habit77()
    row.skippedMs = [row.nextMs]
    let id = row.task.habitID
    let original = BNHabitBook.with {
        $0.revision = BastionID.make()
        $0.checkedMs = row.createdMs
        $0.habits = [habit77(), row]
        $0.habits[0].task.name = "Another report"
    }
    let run = BNHabitRun.with {
        $0.manual = true
        $0.ranMs = original.checkedMs
        $0.toMs = $0.ranMs
        $0.fromMs = $0.toMs - Limits.habitWeekMs
        $0.workspaces = 1
        $0.calls = 12_345
        $0.failedCalls = $0.calls
    }
    var fresh = original
    fresh.revision = BastionID.make()
    fresh.habits[1].history = [run]
    var paused = fresh
    paused.revision = BastionID.make()
    paused.habits[1].skippedMs = []
    paused.habits[1].nextMs = 0
    var empty = paused
    empty.revision = BastionID.make()
    var zero = run
    zero.workspaces = 0
    zero.calls = 0
    zero.failedCalls = 0
    empty.habits[1].history.insert(zero, at: 0)
    try await withReadbacks77([.habitBook(original), .habitBook(fresh), .habitBook(paused),
                               .habitBook(empty), .habitBook(empty)]) { book, target in
        let saved = await book.change(.runNow(id), revision: original.revision, on: target) { target }
        try #require(saved && book.snapshot == fresh && book.noticeHabitID == id)
        let text = try #require(book.notice)
        #expect(text.contains("Manual report") && text.contains(row.task.name))
        #expect(text.contains("\(run.workspaces.formatted()) workspace ·"))
        #expect(text.contains("\(run.calls.formatted()) completed tool calls"))
        #expect(!text.lowercased().contains("failed") && book.message == nil)
        let didPause = await book.change(.pause(id), revision: fresh.revision, on: target) { target }
        try #require(didPause && book.snapshot == paused)
        let didRun = await book.change(.runNow(id), revision: paused.revision, on: target) { target }
        try #require(didRun && book.snapshot == empty)
        let result = try #require(book.notice)
        #expect(result.contains("\(zero.workspaces.formatted()) workspaces"))
        #expect(result.contains("\(zero.calls.formatted()) completed tool calls"))
        #expect(result.contains("Schedule unchanged"))
        await book.load(target) { target }
        #expect(book.notice == nil && book.noticeHabitID == nil)
    }
}

@Test @MainActor func a4277_noNoticeAfterStaleWeeklyOrFailedReadback() async throws {
    let row = habit77()
    let empty = BNHabitBook.with { $0.checkedMs = row.createdMs }
    let created = BNHabitBook.with {
        $0.revision = BastionID.make()
        $0.checkedMs = row.createdMs
        $0.habits = [row]
    }
    var weekly = created
    weekly.revision = BastionID.make()
    weekly.checkedMs = row.nextMs
    weekly.habits[0].lastSlotMs = row.nextMs
    weekly.habits[0].nextMs += Limits.habitWeekMs
    weekly.habits[0].history = [.with {
        $0.ranMs = row.nextMs
        $0.toMs = row.nextMs
        $0.fromMs = row.nextMs - Limits.habitWeekMs
    }]
    try await withReadbacks77([.habitBook(empty), .habitBook(created), .habitBook(created),
                               .habitBook(weekly), .error(.with { $0.code = .failedPrecondition })]) { book, target in
        let accepted = await book.change(.create(row.task), revision: empty.revision, on: target) { target }
        try #require(accepted && book.notice != nil)
        for expected in [created, weekly] {
            let saved = await book.change(.runNow(row.task.habitID), revision: created.revision, on: target) { target }
            #expect(!saved && book.snapshot == expected && book.message != nil)
            #expect(book.notice == nil && book.noticeHabitID == nil)
        }
        let failed = await book.change(.runNow(row.task.habitID), revision: weekly.revision, on: target) { target }
        #expect(!failed && book.snapshot == nil && book.message != nil && book.notice == nil)
    }
}
