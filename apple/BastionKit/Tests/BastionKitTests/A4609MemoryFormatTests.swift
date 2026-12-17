import Foundation
import Testing
@testable import BastionKit

private actor MemoryWire4609: TransportDialer, Transport {
    let hostID = BastionID.make()
    private let input = AsyncStream<Data>.makeStream()
    private var replies: [BNCommandResult]
    private(set) var reads = 0
    private(set) var writes: [BNChangeOwnerMemory] = []

    init(_ replies: [BNCommandResult]) { self.replies = replies }
    func dial() -> any Transport { self }
    func close() { input.continuation.finish() }

    func receive() async -> Data? {
        var iterator = input.stream.makeAsyncIterator()
        return await iterator.next()
    }

    func send(_ frame: Data) throws {
        guard case .message(let message) = try FrameCodec.decodeFromClient(frame) else { return }
        var result = BNHostMessage()
        switch message.body {
        case .hello:
            result.welcome.protocol = Limits.protocolVersion
            result.welcome.hostID = hostID
        case .ping(let ping): result.pong.nonce = ping.nonce
        case .command(let command):
            switch command.body {
            case .listOwnerMemories: reads += 1
            case .changeOwnerMemory(let change): writes.append(change)
            default: Issue.record("Unexpected command")
            }
            if replies.isEmpty {
                Issue.record("Unexpected replay or extra request")
                result.commandResult.error.code = .failedPrecondition
            } else {
                result.commandResult = replies.removeFirst()
            }
            result.commandResult.commandID = command.commandID
        default: return
        }
        input.continuation.yield(try FrameCodec.encode(result))
    }
}

private func list4609() -> BNCommandResult {
    .with {
        $0.ownerMemories.revision = BastionID.make()
        $0.ownerMemories.entries = [.with {
            $0.memoryID = BastionID.make()
            $0.kind = .decision
            $0.words = "Use a paper map"
            $0.learnedMs = 1
        }]
    }
}

@MainActor private func settle4609(_ book: OwnerMemoryBook) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
    while book.busy && .now < deadline { await Task.yield() }
    try #require(!book.busy)
}

@MainActor private func withMemory4609(
    _ replies: [BNCommandResult],
    _ test: @MainActor (OwnerMemoryBook, MemoryWire4609) async throws -> Void
) async throws {
    let host = MemoryWire4609(replies)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    _ = try await ready91(client)
    let book = OwnerMemoryBook()
    defer { book.close() }
    let target = OwnerMemoryBook.Target(recordID: "selected", connection: client, expectedHostID: host.hostID, epoch: 1)
    book.show { target }
    try await settle4609(book)
    try await test(book, host)
}

@MainActor @Test func a4609_unknownMemoryFieldsRetireTheEntirePreviousList() async throws {
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let initial = list4609()
    var envelope = initial
    envelope.unknownFields = unknown
    var collection = initial
    collection.ownerMemories.unknownFields = unknown
    var entry = initial
    entry.ownerMemories.entries[0].unknownFields = unknown
    for unreadable in [envelope, collection, entry] {
        try await withMemory4609([initial, unreadable]) { book, host in
            let previous = try #require(book.entries.first)
            #expect(book.loaded && book.problem == nil)
            book.reload()
            try await settle4609(book)
            #expect(!book.loaded && book.entries.isEmpty && book.selectedID == nil)
            #expect(book.problem != nil && book.notice == nil && !book.canUndo)
            book.revise(previous, words: "Use another map", kind: .fact)
            book.forget(previous)
            book.remember("New map", kind: .rule)
            book.undo()
            #expect(!book.busy)
            #expect(await host.reads == 2)
            #expect(await host.writes.isEmpty)
        }
    }
}

@MainActor @Test func a4609_onlyACleanReceiptAndCleanReadbackAuthorizeUndo() async throws {
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let initial = list4609()
    let done = BNCommandResult.with { $0.done = .init() }
    let empty = BNCommandResult.with { $0.ownerMemories.revision = BastionID.make() }
    var envelope = done
    envelope.unknownFields = unknown
    var receipt = done
    receipt.done.unknownFields = unknown
    var changed = empty
    changed.ownerMemories.unknownFields = unknown
    for (reply, list) in [(envelope, empty), (receipt, empty), (done, changed), (done, empty)] {
        try await withMemory4609([initial, reply, list]) { book, host in
            let note = try #require(book.entries.first)
            book.forget(note)
            try await settle4609(book)
            let confirmed = reply == done && list == empty
            #expect(book.canUndo == confirmed)
            #expect((book.notice == "Forgotten") == confirmed)
            #expect((book.problem == nil) == confirmed)
            #expect(book.loaded == (list == empty))
            #expect(book.entries.isEmpty)
            if !confirmed { book.undo() }
            #expect(!book.busy)
            #expect(await host.reads == 2)
            let changes = await host.writes
            try #require(changes.count == 1)
            #expect(changes[0].expectedRevision == initial.ownerMemories.revision)
            #expect(changes[0].forgetID == note.memoryID)
        }
    }
}

@MainActor @Test func a4609_cancellationAndUnknownChangesCannotSendOrUseTheReplayLane() async throws {
    let host = MemoryWire4609([])
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let change = BNChangeOwnerMemory.with {
        $0.remember.memoryID = BastionID.make()
        $0.remember.kind = .fact
        $0.remember.words = "Map"
    }
    let read = Task { @MainActor in try await client.ownerMemories(generation: generation, expectedHostID: host.hostID) }
    let write = Task { @MainActor in try await client.changeOwnerMemory(change, generation: generation, expectedHostID: host.hostID) }
    read.cancel()
    write.cancel()
    await #expect(throws: CancellationError.self) { try await read.value }
    await #expect(throws: CancellationError.self) { try await write.value }
    let unknown = try BNChangeOwnerMemory(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    var malformed = change
    malformed.unknownFields = unknown
    var note = change
    note.remember.unknownFields = unknown
    let revised = BNChangeOwnerMemory.with { $0.revise = note.remember }
    for value in [malformed, note, revised] {
        await #expect(throws: CommandError.self) {
            try await client.changeOwnerMemory(value, generation: generation, expectedHostID: host.hostID)
        }
    }
    await #expect(throws: CommandError.self) { try await client.run(.listOwnerMemories(.init())) }
    await #expect(throws: CommandError.self) { try await client.run(.changeOwnerMemory(change)) }
    #expect(await host.reads == 0)
    #expect(await host.writes.isEmpty)
}
