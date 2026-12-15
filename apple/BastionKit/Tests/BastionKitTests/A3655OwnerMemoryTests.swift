import Foundation
import Testing
@testable import BastionKit

private actor MemoryHost55: TransportDialer {
    let identity = "café"
    let version: UInt32
    var book = BNOwnerMemories()
    enum Mode: Sendable { case ordinary, drop, refuse, wrong, race, duplicate }
    var mode: Mode = .ordinary
    private(set) var changes: [BNChangeOwnerMemory] = []
    private(set) var reads = 0

    init(_ version: UInt32 = Limits.protocolVersion) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    func set(_ mode: Mode) { self.mode = mode }
    func respond(_ command: BNCommand) -> BNCommandResult? {
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        switch command.body {
        case .listOwnerMemories:
            reads += 1
            reply.ownerMemories = book
            if mode == .duplicate, let row = book.entries.first { reply.ownerMemories.entries.append(row) }
        case .changeOwnerMemory(let request):
            changes.append(request)
            guard request.expectedRevision == book.revision, mode != .refuse else {
                reply.error.code = .failedPrecondition
                reply.error.message = "Private server text"
                return reply
            }
            if mode == .drop { return nil }
            if mode == .wrong { reply.ownerMemories = book; return reply }
            book.revision = BastionID.make()
            switch request.action {
            case .remember(var row):
                row.learnedMs = 1
                let index = book.entries.firstIndex { $0.memoryID == request.afterID }.map { $0 + 1 } ?? 0
                book.entries.insert(row, at: index)
            case .revise(var row):
                if let index = book.entries.firstIndex(where: { $0.memoryID == row.memoryID }) {
                    row.learnedMs = book.entries[index].learnedMs
                    book.entries[index] = row
                }
            case .forgetID(let id):
                book.entries.removeAll { $0.memoryID == id }
            case nil: reply.error.code = .invalidArgument; return reply
            }
            if mode == .race, !book.entries.isEmpty { book.entries[0].words = "Changed elsewhere" }
            reply.done = BNDone()
        default: reply.error.code = .invalidArgument
        }
        return reply
    }

    private struct Wire: Transport {
        let host: MemoryHost55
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
                guard let result = await host.respond(command) else {
                    inbound.continuation.finish()
                    return
                }
                answer.commandResult = result
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@MainActor private func settle55(_ model: OwnerMemoryBook) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(5))
    while model.busy && .now < end { try await Task.sleep(for: .milliseconds(5)) }
    try #require(!model.busy)
}

@MainActor private func book55(
    _ test: @MainActor (MemoryHost55, OwnerMemoryBook, OwnerMemoryBook.Target) async throws -> Void
) async throws {
    let host = MemoryHost55()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    _ = try await ready91(client)
    let target = OwnerMemoryBook.Target(recordID: "saved", connection: client, expectedHostID: host.identity, epoch: 1)
    let model = OwnerMemoryBook()
    model.show { target }
    try await settle55(model)
    try #require(model.loaded && model.entries.isEmpty && model.problem == nil)
    try await test(host, model, target)
    model.close()
    await client.stop()
}

@MainActor @Test func a3655_savedNotesRemainOnOneMacAndUndoReturnsToTheSamePosition() async throws {
    try await book55 { host, model, target in
        model.show { target }
        #expect(await host.reads == 1)
        model.remember("  Café\r\nnotes ", kind: .fact)
        #expect(model.busy)
        model.remember("Duplicate", kind: .idea)
        try await settle55(model)
        let first = try #require(model.entries.first)
        #expect(first.words == "Café notes" && model.selectedID == first.memoryID)
        model.remember("Another", kind: .brief)
        try await settle55(model)
        #expect(model.groups(matching: "CAFE").first?.entries == [first])
        #expect(model.groups(matching: "").map(\.kind) == [.fact, .brief])
        model.revise(first, words: "One thing", kind: .rule)
        try await settle55(model)
        #expect(model.notice == "Moved to Rules")
        #expect(model.groups(matching: "rule").first?.entries.first?.words == "One thing")
        let revised = try #require(model.entries.last)
        #expect(revised.learnedMs == first.learnedMs)
        model.forget(first)
        #expect(model.problem != nil && !model.busy)
        model.forget(revised)
        try await settle55(model)
        #expect(model.canUndo && model.entries.count == 1)
        #expect(model.selectedID == model.entries.first?.memoryID)
        model.undo()
        model.undo()
        try await settle55(model)
        #expect(!model.canUndo && model.notice == "Restored")
        #expect(model.selectedID == first.memoryID && model.entries.last == revised)
        #expect(await host.changes.count == 5)
        model.forget(revised)
        try await settle55(model)
        model.close()
        model.undo()
        #expect(!model.canUndo && model.entries.isEmpty && model.selectedID == nil && model.notice == nil)
        #expect(await host.changes.count == 6)
    }
}

@MainActor @Test func a3655_staleReceiptsAndReplacedTargetsCannotConfirmOrOfferUndo() async throws {
    try await book55 { host, model, target in
        model.remember("", kind: .rule)
        #expect(!model.busy && model.problem != nil)
        await host.set(.refuse)
        model.remember("Refused", kind: .rule)
        try await settle55(model)
        #expect(model.problem?.contains("Private") == false && model.notice == nil)
        await host.set(.race)
        model.remember("Requested", kind: .fact)
        try await settle55(model)
        #expect(model.entries.first?.words == "Changed elsewhere" && model.problem != nil)
        #expect(model.notice == nil && model.selectedID == nil)
        await host.set(.duplicate)
        model.reload()
        try await settle55(model)
        #expect(model.problem != nil && !model.loaded && model.entries.isEmpty)
        await host.set(.ordinary)
        model.reload()
        try await settle55(model)
        let entry = try #require(model.entries.first)
        let new = OwnerMemoryBook.Target(recordID: target.recordID, connection: target.connection, expectedHostID: host.identity, epoch: 2)
        model.forget(entry)
        model.show { new }
        try await settle55(model)
        #expect(model.target == new && !model.canUndo && model.entries == [entry])
        #expect(await host.changes.count == 2)
        model.show { nil }
        #expect(model.entries.isEmpty && model.target == nil)
    }
}

@Test func a3655_onlyTheReadyPinnedHostAcceptsMemoryReadsOrEdits() async throws {
    for version in [UInt32(1), Limits.protocolVersion] {
        let host = MemoryHost55(version)
        let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
        await client.start()
        let generation = try await ready91(client)
        await #expect(throws: ConnectionError.stopped) {
            try await client.ownerMemories(generation: generation, expectedHostID: "cafe\u{301}")
        }
        await #expect(throws: ConnectionError.stopped) {
            try await client.changeOwnerMemory(.init(), generation: generation - 1, expectedHostID: nil)
        }
        if version == 1 {
            await #expect(throws: CommandError.self) {
                try await client.ownerMemories(generation: generation, expectedHostID: nil)
            }
        }
        #expect(await host.changes.isEmpty)
        #expect(await host.reads == 0)
        await client.stop()
    }
}

@MainActor @Test func a3655_ambiguousEditsReadTheSameMachineAgainButNeverReplay() async throws {
    try await book55 { host, model, target in
        await host.set(.wrong)
        model.remember("A thought", kind: .idea)
        try await settle55(model)
        #expect(model.problem != nil && model.notice == nil && model.entries.isEmpty)
        #expect(await host.reads == 2)
        await host.set(.drop)
        model.remember("Another thought", kind: .idea)
        try await settle55(model)
        _ = try await ready91(target.connection)
        #expect(await host.changes.count == 2)
        #expect(await host.reads == 2)
        #expect(model.problem != nil && !model.loaded && !model.canUndo)
    }
}
