import Foundation
import Testing
@testable import BastionKit

private struct Archive58 {
    let path = ".context/artifacts/café.html"
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.createdMs = 2
        $0.state = .archived
        $0.archivedMs = 3
    }
    var listing: BNArchivedArtifacts {
        .with {
            $0.archive.workspaceID = space.workspaceID
            $0.archive.workspaceCreatedMs = space.createdMs
            $0.archive.archivedMs = space.archivedMs
            $0.paths = [path]
            $0.incomplete = true
        }
    }
    var file: BNFileContent {
        .with {
            $0.path = path
            $0.text = true
            $0.data = Data("<p>Synthetic café</p>".utf8)
            $0.bytes = UInt64($0.data.count)
            $0.revision = KeyProofs.fingerprint($0.data)
        }
    }
    var item: BNSavedArtifact {
        .with {
            $0.savedID = BastionID.make()
            $0.source.workspaceID = space.workspaceID
            $0.source.workspaceCreatedMs = space.createdMs
            $0.source.path = path
            $0.savedMs = 5
            $0.bytes = file.bytes
            $0.revision = file.revision
        }
    }
}

private actor ArchiveHost58: TransportDialer {
    let id = BastionID.make()
    let replacement = BastionID.make()
    private var first = true
    private var replies: [BNCommandResult.OneOf_Result?]
    private(set) var sent = [BNCommand.OneOf_Body]()

    init(_ replies: [BNCommandResult.OneOf_Result?]) { self.replies = replies }

    func dial() -> any Transport {
        defer { first = false }
        return Wire(host: self, id: first ? id : replacement)
    }

    private func answer(_ body: BNCommand.OneOf_Body) -> BNCommandResult.OneOf_Result? {
        sent.append(body)
        guard !replies.isEmpty else {
            Issue.record("Unexpected archive command")
            return nil
        }
        return replies.removeFirst()
    }

    private struct Wire: Transport {
        let host: ArchiveHost58
        let id: String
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
                reply.welcome.hostID = id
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

private func connection58(_ host: ArchiveHost58) -> Connection {
    Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
}

@Test func a3958_explicitListOpenSaveAndReopenKeepAllThreeSourcesDistinct() async throws {
    let sample = Archive58()
    let item = sample.item
    let updated = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [item] }
    let host = ArchiveHost58([
        .archivedArtifacts(sample.listing), .file(sample.file), .savedArtifacts(.init()), .savedArtifacts(updated),
        .file(sample.file), .file(sample.file), .archivedArtifacts(sample.listing)
    ])
    let client = connection58(host)
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let space = sample.space
    #expect(await host.sent.isEmpty)
    let archive = try await client.archivedArtifacts(space, generation: generation, expectedHostID: host.id)
    #expect(archive.incomplete && archive.paths == [sample.path])
    #expect(!String(reflecting: archive).contains(sample.path))
    #expect(await host.sent.count == 1)
    let page = try await client.archivedArtifact(sample.path, workspace: space, in: archive)
    #expect(page.html.utf8.elementsEqual(sample.file.data))
    #expect(await host.sent.count == 2)
    let empty = try await client.savedArtifacts(generation: generation, expectedHostID: host.id)
    let saved = try await client.saveArchivedArtifact(page, workspace: space, archive: archive, in: empty)
    let entry = try #require(saved.entries.first)
    let copy = try await client.savedArtifact(entry, workspace: space, in: saved)
    #expect(copy.revision == page.revision)
    var live = space
    live.state = .ready
    live.archivedMs = 0
    let current = try await client.workspaceArtifact(live, path: sample.path, generation: generation, expectedHostID: host.id)
    let another = try await client.archivedArtifacts(space, generation: generation, expectedHostID: host.id)
    for wrong in [current, copy] {
        await #expect(throws: CommandError.self) { try await client.saveArchivedArtifact(wrong, workspace: space, archive: archive, in: empty) }
    }
    for wrong in [page, copy] {
        await #expect(throws: CommandError.self) { try await client.saveArtifact(wrong, workspace: live, in: empty) }
    }
    await #expect(throws: CommandError.self) { try await client.saveArchivedArtifact(page, workspace: space, archive: another, in: empty) }
    await #expect(throws: CommandError.self) { try await client.saveArchivedArtifact(page, workspace: space, archive: archive, in: saved) }

    let sent = await host.sent
    try #require(sent.count == 7)
    guard case .listArchivedArtifacts(let list) = sent[0], case .readArchivedArtifact(let read) = sent[1],
          case .listSavedArtifacts = sent[2], case .saveArchivedArtifact(let add) = sent[3],
          case .readSavedArtifact(let reopen) = sent[4], case .readWorkspaceArtifact = sent[5],
          case .listArchivedArtifacts = sent[6] else {
        Issue.record("Wrong archive command order")
        return
    }
    #expect(list == sample.listing.archive && read.source == item.source && read.archivedMs == space.archivedMs)
    #expect(add.archivedMs == space.archivedMs && add.expectedRevision.isEmpty && add.page.source == read.source)
    #expect(add.page.revision == page.revision && reopen.saved == item)
}

@Test func a3958_listsCheckEveryNameAndTheExactArchiveBeforeUse() throws {
    let sample = Archive58()
    let host = ArchiveHost58([])
    let client = connection58(host)
    func verified(_ wire: BNArchivedArtifacts) throws -> ArchivedArtifactList {
        try ArchivedArtifactList(wire, workspace: sample.space, connection: client, generation: 1, host: host.id)
    }
    let distinct = sample.path.decomposedStringWithCanonicalMapping
    let list = try verified(sample.listing)
    #expect(throws: CommandError.self) { try list.check(distinct, in: sample.space) }
    var pair = sample.listing
    pair.paths = [distinct, sample.path]
    #expect(try verified(pair).paths.count == 2)
    let corrupt: [(inout BNArchivedArtifacts) -> Void] = [
        { $0.clearArchive() }, { $0.archive.workspaceID = BastionID.make() },
        { $0.archive.workspaceCreatedMs += 1 }, { $0.archive.archivedMs += 1 },
        { $0.paths.append(sample.path) }, { $0.paths.append(distinct) },
        { $0.paths = [".context/artifacts/../page.html"] },
        { $0.paths = [".context/artifacts/" + String(repeating: "a", count: Limits.fileListPageBytes) + ".html"] },
        { $0.paths = (0...Limits.fileListPage).map { ".context/artifacts/\($0).html" }.sorted() }
    ]
    for mutate in corrupt {
        var wire = sample.listing
        mutate(&wire)
        #expect(throws: CommandError.self) { try verified(wire) }
    }
    let replaced: [(inout BNWorkspace) -> Void] = [
        { $0.workspaceID = BastionID.make() }, { $0.createdMs += 1 }, { $0.archivedMs += 1 },
        { $0.projectID = BastionID.make() }, { $0.state = .ready }, { $0.state = .restoring },
        { $0.movedMs = 1 }, { $0.moveID = BastionID.make() }, { $0.movedToHostID = BastionID.make() }
    ]
    for mutate in replaced {
        var space = sample.space
        mutate(&space)
        #expect(!list.belongs(to: space))
    }
}

@Test func a3958_rejectIncompleteOrChangedReadsAndUnconfirmedSavesWithoutReplay() async throws {
    let sample = Archive58()
    var prior = sample.item
    prior.source.path = ".context/artifacts/earlier.html"
    prior.savedMs -= 1
    let before = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [prior] }
    let valid = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [sample.item, prior] }
    let corrupt: [(inout BNSavedArtifacts) -> Void] = [
        { $0.revision = before.revision }, { $0.entries[0].bytes += 1 },
        { $0.entries[0].source.workspaceID = BastionID.make() }, { $0.entries[1].bytes += 1 },
        { $0.entries[0].revision = KeyProofs.fingerprint(Data("changed".utf8)) }
    ]
    var badFile = sample.file
    badFile.path = sample.path.decomposedStringWithCanonicalMapping
    var badLength = sample.file
    badLength.bytes += 1
    var badHash = sample.file
    badHash.data[0] ^= 1
    let refused = BNError.with { $0.code = .failedPrecondition; $0.message = sample.path }
    var replies: [BNCommandResult.OneOf_Result?] = [
        .archivedArtifacts(sample.listing), .file(badFile), .file(badLength), .file(badHash),
        .file(sample.file), .savedArtifacts(before)
    ]
    for mutate in corrupt {
        var changed = valid
        mutate(&changed)
        replies.append(.savedArtifacts(changed))
    }
    replies += [.error(refused), nil]
    let host = ArchiveHost58(replies)
    let client = connection58(host)
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let space = sample.space
    let generic: [BNCommand.OneOf_Body] = [
        .listArchivedArtifacts(sample.listing.archive), .readArchivedArtifact(.init()), .saveArchivedArtifact(.init())
    ]
    for command in generic {
        await #expect(throws: CommandError.self) { try await client.run(command) }
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.archivedArtifacts(space, generation: generation, expectedHostID: host.replacement)
    }
    let archive = try await client.archivedArtifacts(space, generation: generation, expectedHostID: host.id)
    var later = space
    later.archivedMs += 1
    await #expect(throws: CommandError.self) { try await client.archivedArtifact(sample.path, workspace: later, in: archive) }
    for _ in [badFile, badLength, badHash] {
        await #expect(throws: CommandError.self) { try await client.archivedArtifact(sample.path, workspace: space, in: archive) }
    }
    let page = try await client.archivedArtifact(sample.path, workspace: space, in: archive)
    let list = try await client.savedArtifacts(generation: generation, expectedHostID: host.id)
    func save() async throws -> SavedArtifactList {
        try await client.saveArchivedArtifact(page, workspace: space, archive: archive, in: list)
    }
    await #expect(throws: CommandError.self) { try await client.saveArchivedArtifact(page, workspace: later, archive: archive, in: list) }
    let start = AsyncStream<Void>.makeStream()
    let cancelled = Task {
        for await _ in start.stream { break }
        return try await client.saveArchivedArtifact(page, workspace: space, archive: archive, in: list)
    }
    cancelled.cancel()
    start.continuation.finish()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    for _ in corrupt {
        await #expect(throws: CommandError.self) { try await save() }
    }
    do {
        _ = try await save()
        Issue.record("Accepted a denied change")
    } catch let error as CommandError {
        #expect(!error.message.contains(sample.path))
    }
    await #expect(throws: ConnectionError.stopped) { try await save() }
    let next = try await ready91(client)
    #expect(next != generation)
    await #expect(throws: ConnectionError.stopped) { try await save() }
    let sent = await host.sent
    #expect(sent.count == replies.count)
    guard case .saveArchivedArtifact(let change) = sent.last else {
        Issue.record("Missing save command")
        return
    }
    #expect(change.expectedRevision == before.revision)
}
