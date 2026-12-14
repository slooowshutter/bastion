import SwiftUI
import Testing
@testable import BastionKit

@MainActor private final class Library4137 {
    let host = BastionID.make()
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.createdMs = 1 }
    var workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.createdMs = 2
        $0.state = .archived
        $0.archivedMs = 13
    }
    var visible = true
    let file = BNFileContent.with {
        $0.path = ".context/artifacts/summary.html"
        $0.text = true
        $0.data = Data("<p>summary</p>".utf8)
        $0.revision = KeyProofs.fingerprint($0.data)
        $0.bytes = UInt64($0.data.count)
    }

    init() { workspace.projectID = project.projectID }

    func replay() throws -> ReplayDialer {
        let saved = BNSavedArtifact.with {
            $0.savedID = BastionID.make()
            $0.source.workspaceID = workspace.workspaceID
            $0.source.workspaceCreatedMs = workspace.createdMs
            $0.source.path = file.path
            $0.revision = file.revision
            $0.bytes = file.bytes
            $0.savedMs = 8
        }
        let pages = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [saved] }
        let archive = BNArchivedArtifacts.with {
            $0.archive.workspaceID = workspace.workspaceID
            $0.archive.workspaceCreatedMs = workspace.createdMs
            $0.archive.archivedMs = workspace.archivedMs
            $0.paths = [file.path]
        }
        var frames: [ReplayLine] = []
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
        try exchange(.listSavedArtifacts(.init()), .savedArtifacts(pages))
        try exchange(.readSavedArtifact(.init()), .file(file))
        try exchange(.listArchivedArtifacts(archive.archive), .archivedArtifacts(archive))
        try exchange(.listSavedArtifacts(.init()), .savedArtifacts(pages))
        try send(.with { $0.command.body = .listSavedArtifacts(.init()) })
        return ReplayDialer(connections: [frames])
    }
}

@MainActor @Test func a4137_anArchiveOnlyMacCanOpenSavedBrowseArchivesAndGoBack() async throws {
    let visit = Library4137()
    let wire = try visit.replay()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = SavedArtifactAccess(connection: client, host: visit.host, archives: {
        [ArchivedArtifactWorkspace(workspace: visit.workspace, project: visit.project)]
    }, resolve: { $0 == visit.workspace.workspaceID ? visit.workspace : nil }, ready: { generation })
    let library = SavedArtifactLibrary(access: access, current: { visit.visible })
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), current: { visit.visible })
    #expect(access.workspace == nil && reader.libraryOnly && reader.atList)
    reader.load()
    #expect(reader.task == nil)
    let liveFile = try WorkspaceArtifact(visit.file, expectedPath: visit.file.path)
    library.save(liveFile)
    #expect(library.task == nil)
    library.open()
    await library.task?.value
    let saved = try #require(library.list?.entries.first)
    library.choose(saved, reader: reader)
    while let task = reader.task { await task.value }
    guard case .ready(let page, _) = reader.phase else {
        Issue.record("Expected only the saved copy")
        return
    }
    let choice = try #require(library.saved(page))
    library.remove(choice, reader: reader)
    #expect(library.confirmation == nil && !library.busy)
    library.cancel()
    reader.back()
    #expect(reader.atList && library.browsing)
    library.showArchives()
    let source = try #require(access.archives().first)
    library.chooseArchive(source, reader: reader)
    await reader.task?.value
    #expect(reader.listing?.paths == [visit.file.path])
    library.leaveArchive(reader: reader)
    #expect(reader.atList && reader.listing == nil)
    library.dismiss()
    library.open()
    await library.task?.value
    let refreshed = try #require(library.list?.entries.first)
    visit.workspace.createdMs += 1
    library.choose(refreshed, reader: reader)
    #expect(library.selection == nil && reader.atList)
    visit.visible = false
    library.open()
    #expect(!library.busy && !reader.active && !library.active)
    let frames = await wire.clientFramesByConnection()
    let commands = try frames.joined().compactMap { data -> BNCommand? in
        guard case .message(let message) = try FrameCodec.decodeFromClient(data),
              case .command(let command) = message.body else { return nil }
        return command
    }
    #expect(commands.count == 4)
    let mismatches = await wire.allMismatches()
    #expect(mismatches.isEmpty)
}

@MainActor @Test func a4137_aChangedLibraryGenerationCannotAuthorizeTheListOrItsRows() async throws {
    let visit = Library4137()
    let wire = try visit.replay()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let list = try await client.savedArtifacts(generation: generation, expectedHostID: visit.host)
    let stale = SavedArtifactAccess(connection: client, host: visit.host, archives: { [] },
                                    resolve: { _ in visit.workspace }, ready: { generation + 1 })
    await #expect(throws: ConnectionError.stopped) { try await stale.checkLibrary(list) }
    await #expect(throws: ConnectionError.stopped) { try await stale.check(visit.workspace, list: list) }
}
