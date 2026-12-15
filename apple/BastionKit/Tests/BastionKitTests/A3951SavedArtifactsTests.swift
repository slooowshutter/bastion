import Foundation
import Testing
@testable import BastionKit

private struct Page51: Sendable {
    let path = ".context/artifacts/café.html"
    let bytes = Data("<p>host example</p>".utf8)
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.createdMs = 10
        $0.state = .ready
    }

    var file: BNFileContent {
        .with {
            $0.text = true
            $0.path = path
            $0.data = bytes
            $0.bytes = UInt64(bytes.count)
            $0.revision = KeyProofs.fingerprint(bytes)
        }
    }

    var entry: BNSavedArtifact {
        .with {
            $0.savedID = BastionID.make()
            $0.source.workspaceID = workspace.workspaceID
            $0.source.workspaceCreatedMs = workspace.createdMs
            $0.source.path = path
            $0.bytes = file.bytes
            $0.revision = file.revision
            $0.savedMs = 42
        }
    }
}

private actor SavedHost51: TransportDialer {
    let id = BastionID.make()
    private var replies: [BNCommandResult.OneOf_Result?]
    private(set) var sent = [BNCommand.OneOf_Body]()

    init(_ replies: [BNCommandResult.OneOf_Result?]) { self.replies = replies }

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        sent.append(body)
        guard !replies.isEmpty else {
            Issue.record("Unexpected saved page command")
            return nil
        }
        return replies.removeFirst()
    }

    private struct Wire: Transport {
        let host: SavedHost51
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async -> Data? {
            var next = inbound.stream.makeAsyncIterator()
            return await next.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let body = command.body, let answer = await host.answer(body) else {
                    return inbound.continuation.finish()
                }
                reply.commandResult.commandID = command.commandID
                reply.commandResult.result = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

private func connection51(_ host: SavedHost51) -> Connection {
    Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
}

@Test func a3951_saveReadAfterArchiveAndRemoveAreBoundToOneSelectedList() async throws {
    let page = Page51()
    let saved = BNSavedArtifacts.with {
        $0.revision = BastionID.make()
        $0.entries = [page.entry]
    }
    let empty = BNSavedArtifacts.with { $0.revision = BastionID.make() }
    let host = SavedHost51([.savedArtifacts(BNSavedArtifacts()), .savedArtifacts(saved), .file(page.file), .savedArtifacts(empty)])
    let client = connection51(host)
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let initial = try await client.savedArtifacts(generation: generation, expectedHostID: host.id)
    let original = try WorkspaceArtifact(page.file, expectedPath: page.path)
    let list = try await client.saveArtifact(original, workspace: page.workspace, in: initial)
    var archived = page.workspace
    archived.state = .archived
    archived.archivedMs = 43
    let snapshot = archived
    let item = try #require(list.entry(for: snapshot, path: page.path))
    #expect(list.entry(for: snapshot, path: page.path.decomposedStringWithCanonicalMapping) == nil)
    #expect(!String(reflecting: list).contains(page.path))
    #expect(!String(reflecting: item).contains(item.revision))
    let copy = try await client.savedArtifact(item, workspace: snapshot, in: list)
    #expect(copy.html.utf8.elementsEqual(page.bytes))
    let removed = try await client.removeSavedArtifact(item, workspace: snapshot, in: list)
    #expect(removed.entries.isEmpty)
    await #expect(throws: CommandError.self) { try await client.savedArtifact(item, workspace: snapshot, in: removed) }
    await #expect(throws: CommandError.self) { try await client.saveArtifact(original, workspace: snapshot, in: removed) }
    let sent = await host.sent
    try #require(sent.count == 4)
    guard case .listSavedArtifacts = sent[0], case .changeSavedArtifact(let add) = sent[1],
          case .readSavedArtifact(let read) = sent[2], case .changeSavedArtifact(let remove) = sent[3] else {
        Issue.record("Incorrect command order")
        return
    }
    #expect(add.expectedRevision.isEmpty && add.save.source == item.wire.source && add.save.revision == original.revision)
    #expect(read.saved == item.wire && remove.remove == item.wire && remove.expectedRevision == saved.revision)
}

@Test func a3951_validateAnEntireListBeforeShowingAnyEntriesAndNeverMixVisits() throws {
    let a = Page51(), b = Page51()
    let host = SavedHost51([])
    let client = connection51(host)
    func verified(_ entries: [BNSavedArtifact], revision: String = BastionID.make()) throws -> SavedArtifactList {
        let wire = BNSavedArtifacts.with {
            $0.revision = revision
            $0.entries = entries
        }
        return try SavedArtifactList(wire, connection: client, generation: 1, host: host.id)
    }
    let entry = a.entry
    var later = b.entry
    later.savedMs += 1
    let list = try verified([later, entry])
    #expect(throws: CommandError.self) { try verified([entry, later]) }
    #expect(throws: CommandError.self) { try verified([entry, entry]) }
    #expect(throws: CommandError.self) { try verified([entry, a.entry]) }
    #expect(throws: CommandError.self) { try verified([entry], revision: "") }
    let corrupt: [(inout BNSavedArtifact) -> Void] = [
        { $0.revision = "unverified" }, { $0.savedMs = 0 }, { $0.bytes = 0 },
        { $0.bytes = UInt64(Limits.fileReadMaxBytes) + 1 }, { $0.savedID = "" },
        { $0.source.path = ".context/artifacts/../other.html" },
        { $0.source.workspaceCreatedMs = 0 }, { $0.source.workspaceID = "unknown" }
    ]
    for change in corrupt {
        var bad = entry
        change(&bad)
        #expect(throws: CommandError.self) { try verified([bad]) }
    }
    let anotherVisit = try verified([later, entry])
    #expect(throws: CommandError.self) { try list.check(anotherVisit.entries[1], in: a.workspace) }
    var replaced = a.workspace
    replaced.createdMs += 1
    #expect(throws: CommandError.self) { try list.check(list.entries[1], in: replaced) }
    let changed = try verified([b.entry])
    #expect(throws: CommandError.self) { try changed.checkChange(from: list, removing: list.entries[1]) }
}

@Test func a3951_failedChangesNeverReplayOrExposeHostMessages() async throws {
    let page = Page51()
    let saved = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [page.entry] }
    var newFile = page.file
    newFile.data = Data(repeating: UInt8(ascii: "x"), count: page.bytes.count)
    newFile.revision = KeyProofs.fingerprint(newFile.data)
    let refused = BNError.with { $0.code = .failedPrecondition; $0.message = page.path }
    let host = SavedHost51([.savedArtifacts(saved), .file(newFile), .error(refused), .savedArtifacts(saved), nil])
    let client = connection51(host)
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) { try await client.run(.changeSavedArtifact(BNChangeSavedArtifact())) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.savedArtifacts(generation: generation, expectedHostID: BastionID.make())
    }
    let list = try await client.savedArtifacts(generation: generation, expectedHostID: host.id)
    let item = try #require(list.entries.first)
    await #expect(throws: CommandError.self) { try await client.savedArtifact(item, workspace: page.workspace, in: list) }
    do {
        _ = try await client.removeSavedArtifact(item, workspace: page.workspace, in: list)
        Issue.record("Accepted a denied change")
    } catch let error as CommandError {
        #expect(!error.message.contains(page.path))
    }
    await #expect(throws: CommandError.self) { try await client.removeSavedArtifact(item, workspace: page.workspace, in: list) }
    await #expect(throws: ConnectionError.stopped) { try await client.removeSavedArtifact(item, workspace: page.workspace, in: list) }
    let next = try await ready91(client)
    #expect(next != generation)
    await #expect(throws: ConnectionError.stopped) { try await client.removeSavedArtifact(item, workspace: page.workspace, in: list) }
    #expect(await host.sent.count == 5)
}
