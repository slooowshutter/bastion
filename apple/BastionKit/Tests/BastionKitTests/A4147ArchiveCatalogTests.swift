import SwiftUI
import Testing
@testable import BastionKit

@MainActor private final class ArchiveFixture47 {
    let host = BastionID.make()
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.createdMs = 1 }
    var rows = [ArchivedArtifactWorkspace]()
    let page = BNFileContent.with {
        $0.path = ".context/artifacts/café.html"
        $0.text = true
        $0.data = Data("<p>Archived report</p>".utf8)
        $0.revision = KeyProofs.fingerprint($0.data)
        $0.bytes = UInt64($0.data.count)
    }

    init() {
        for time: UInt64 in [80, 60, 40] {
            var space = BNWorkspace()
            space.workspaceID = BastionID.make()
            space.projectID = project.projectID
            space.createdMs = 2
            space.state = .archived
            space.archivedMs = time
            rows.append(.init(workspace: space, project: project))
        }
    }

    func replay() throws -> ReplayDialer {
        var frames = [ReplayLine]()
        func send(_ message: BNClientMessage) throws {
            frames.append(.init(n: frames.count, conn: 1, direction: .client, frame: try FrameCodec.encode(message)))
        }
        func reply(_ message: BNHostMessage) throws {
            frames.append(.init(n: frames.count, conn: 1, direction: .host, frame: try FrameCodec.encode(message)))
        }
        func exchange(_ request: BNCommand.OneOf_Body, _ result: BNCommandResult.OneOf_Result) throws {
            let id = BastionID.make()
            try send(.with { $0.command.commandID = id; $0.command.body = request })
            try reply(.with { $0.commandResult.commandID = id; $0.commandResult.result = result })
        }
        try send(.with { $0.hello.protocol = Limits.protocolVersion })
        try reply(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = host })
        try send(.with { $0.subscribe.handle = 1; $0.subscribe.stream = StreamName.host.name })
        let first = rows[0].workspace
        let saved = BNSavedArtifact.with {
            $0.savedID = BastionID.make()
            $0.source.workspaceID = first.workspaceID
            $0.source.workspaceCreatedMs = first.createdMs
            $0.source.path = page.path
            $0.revision = page.revision
            $0.bytes = page.bytes
            $0.savedMs = first.archivedMs
        }
        let list = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [saved] }
        try exchange(.listSavedArtifacts(.init()), .savedArtifacts(list))
        for (index, row) in rows.enumerated() {
            let request = try #require(ArchivedArtifactList.target(row.workspace))
            let names = BNArchivedArtifacts.with {
                $0.archive = request
                if index != 1 { $0.paths = [page.path] }
                $0.incomplete = index == 2
            }
            try exchange(.listArchivedArtifacts(request), .archivedArtifacts(names))
        }
        let read = BNReadArchivedArtifact.with { $0.source = saved.source; $0.archivedMs = first.archivedMs }
        try exchange(.readArchivedArtifact(read), .file(page))
        try send(.with { $0.command.body = .listSavedArtifacts(.init()) })
        return ReplayDialer(connections: [frames])
    }

    func access(_ client: Connection, _ generation: Int) -> SavedArtifactAccess {
        SavedArtifactAccess(connection: client, host: host, archives: { self.rows }, resolve: { id in
            self.rows.first { $0.id == id }?.workspace
        }, ready: { generation })
    }
}

private func commands47(_ wire: ReplayDialer) async throws -> [BNCommand] {
    try await wire.clientFramesByConnection().joined().compactMap { data -> BNCommand? in
        guard case .message(let packet) = try FrameCodec.decodeFromClient(data),
              case .command(let command) = packet.body else { return nil }
        return command
    }
}

@MainActor @Test func a4147_oneExplicitVisitListsNamesAndOnlyTheSelectedPageIsRead() async throws {
    let app = ArchiveFixture47()
    let wire = try app.replay()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = app.access(client, generation)
    let library = SavedArtifactLibrary(access: access, current: { true })
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), current: { true })
    library.showArchives()
    #expect(try await commands47(wire).isEmpty)
    library.scan(app.rows)
    let cancelled = library.task
    library.cancel()
    await cancelled?.value
    #expect(try await commands47(wire).isEmpty)
    library.scan(app.rows)
    library.scan(app.rows)
    await library.task?.value
    let catalog = try #require(library.catalog)
    let names = try #require(library.list)
    #expect(catalog.pages == 2 && catalog.empty == 1 && catalog.incomplete == 1)
    #expect(catalog.visits.map(\.source.id) == [app.rows[0].id, app.rows[2].id])
    #expect(catalog.missing(from: catalog.copies(in: names)) == 1)
    let first = try #require(catalog.visits.first)
    let path = app.page.path
    library.choosePage(UUID(), visit: first, index: 0, path: path, reader: reader)
    library.choosePage(catalog.id, visit: first, index: 0, path: path.decomposedStringWithCanonicalMapping, reader: reader)
    app.rows.swapAt(1, 2)
    library.choosePage(catalog.id, visit: first, index: 0, path: path, reader: reader)
    #expect(reader.path == nil && library.archive == nil)
    #expect(try await commands47(wire).count == 4)
    app.rows.swapAt(1, 2)
    library.choosePage(catalog.id, visit: first, index: 0, path: path, reader: reader)
    while let task = reader.task { await task.value }
    guard case .ready(let page, _) = reader.phase else {
        Issue.record("Expected an archived page")
        return
    }
    #expect(page.path == path && library.saved(page) != nil)
    library.cancel()
    reader.back()
    library.leaveArchive(reader: reader)
    #expect(library.catalog?.id == catalog.id && library.list?.revision == names.revision)
    #expect(try await commands47(wire).count == 5)
    library.dismiss()
    #expect(library.catalog == nil && library.list == nil && reader.atList)
    #expect(await wire.allMismatches().isEmpty)
}

@MainActor @Test func a4147_archiveLimitsAndStaleOrReplacedWorkspace() async throws {
    let app = ArchiveFixture47()
    let original = app.rows
    let catalog = try ArchivedArtifactCatalog(original)
    #expect(throws: CommandError.self) { try ArchivedArtifactCatalog([original[0], original[0]]) }
    #expect(throws: CommandError.self) {
        try ArchivedArtifactCatalog(Array(repeating: original[0], count: Limits.fileListPage + 1))
    }
    let wire = try app.replay()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = app.access(client, generation)
    let library = SavedArtifactLibrary(access: access, current: { true })
    library.showArchives()
    var restored = original[2].workspace
    restored.archivedMs += 1
    app.rows[2] = .init(workspace: restored, project: app.project)
    #expect(!catalog.matches(app.rows))
    library.scan(original)
    await library.task?.value
    #expect(library.message != nil && library.catalog == nil && !library.busy)
    let visit = ArchivedArtifactBrowser(source: original[0], access: access)
    await #expect(throws: ConnectionError.stopped) { try await visit.load(expectedGeneration: generation + 1) }
    #expect(try await commands47(wire).isEmpty)
}
