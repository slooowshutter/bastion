import SwiftUI
import Testing
@testable import BastionKit

@MainActor private final class ArchiveVisit60 {
    let host = BastionID.make()
    let path = ".context/artifacts/café.html"
    var visible = true
    let project = BNProject.with {
        $0.name = "Reports"
        $0.projectID = BastionID.make()
        $0.createdMs = 1
    }
    var work = WorkState()

    init() {
        work.projects = [project]
        work.workspaces = [0, 30, 45].map { time in
            BNWorkspace.with {
                $0.workspaceID = BastionID.make()
                $0.projectID = project.projectID
                $0.createdMs = 2
                $0.name = "Same"
                $0.state = time == 0 ? .ready : .archived
                $0.archivedMs = UInt64(time)
            }
        }
    }

    var source: BNWorkspace { work.workspaces[1] }
    var live: BNWorkspace { work.workspaces[0] }

    func dialer() throws -> ReplayDialer {
        let listing = BNArchivedArtifacts.with {
            $0.archive.workspaceID = source.workspaceID
            $0.archive.workspaceCreatedMs = source.createdMs
            $0.archive.archivedMs = source.archivedMs
            $0.paths = [path]
            $0.incomplete = true
        }
        let file = BNFileContent.with {
            $0.data = Data("<p>Verified copy</p>".utf8)
            $0.text = true
            $0.path = path
            $0.bytes = UInt64($0.data.count)
            $0.revision = KeyProofs.fingerprint($0.data)
        }
        func item(_ workspace: BNWorkspace, at: UInt64) -> BNSavedArtifact {
            .with {
                $0.savedID = BastionID.make()
                $0.source.workspaceID = workspace.workspaceID
                $0.source.workspaceCreatedMs = workspace.createdMs
                $0.source.path = path
                $0.savedMs = at
                $0.bytes = file.bytes
                $0.revision = file.revision
            }
        }
        let before = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [item(live, at: 5)] }
        let after = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [item(source, at: 51)] + before.entries }
        var lines = [ReplayLine]()
        func sent(_ message: BNClientMessage) throws {
            lines.append(.init(n: lines.count, conn: 1, direction: .client, frame: try FrameCodec.encode(message)))
        }
        func received(_ message: BNHostMessage) throws {
            lines.append(.init(n: lines.count, conn: 1, direction: .host, frame: try FrameCodec.encode(message)))
        }
        func exchange(_ command: BNCommand.OneOf_Body, _ result: BNCommandResult.OneOf_Result) throws {
            let id = BastionID.make()
            try sent(.with { $0.command.body = command; $0.command.commandID = id })
            try received(.with { $0.commandResult.commandID = id; $0.commandResult.result = result })
        }
        try sent(.with { $0.hello.protocol = Limits.protocolVersion })
        try received(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = host })
        try exchange(.listArchivedArtifacts(listing.archive), .archivedArtifacts(listing))
        try exchange(.readArchivedArtifact(.init()), .file(file))
        try exchange(.listSavedArtifacts(.init()), .savedArtifacts(before))
        try exchange(.saveArchivedArtifact(.init()), .savedArtifacts(after))
        try sent(.with { $0.command.body = .listSavedArtifacts(.init()) })
        return ReplayDialer(connections: [lines])
    }
}

@MainActor @Test func a3960_onlyUniqueArchivedWorkspacesFromTheSelectedMacAppearNewestFirst() throws {
    let visit = ArchiveVisit60()
    let spaces = ArchivedArtifactWorkspace.eligible(in: visit.work)
    #expect(spaces.map(\.id) == [visit.work.workspaces[2].workspaceID, visit.source.workspaceID])
    var changed = visit.work
    changed.workspaces += [visit.source]
    #expect(ArchivedArtifactWorkspace.eligible(in: changed).count == 1)
    changed.workspaces[2].moveID = BastionID.make()
    #expect(ArchivedArtifactWorkspace.eligible(in: changed).isEmpty)
    changed = visit.work
    changed.projects.append(visit.project)
    #expect(ArchivedArtifactWorkspace.eligible(in: changed).isEmpty)
    changed = visit.work
    changed.projects[0].chief = true
    #expect(ArchivedArtifactWorkspace.eligible(in: changed).isEmpty)
    let view = ArchivedArtifactRows(rows: spaces) { _ in Issue.record("Rendering must not pick an archive") }
        .frame(width: 290, height: 480).environment(\.dynamicTypeSize, .accessibility2)
    #expect(ImageRenderer(content: view).cgImage != nil)
}

@MainActor @Test func a3960_previewThenSaveOneArchiveWithoutOpeningItsIdenticallyNamedLiveFile() async throws {
    let visit = ArchiveVisit60()
    let wire = try visit.dialer()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = SavedArtifactAccess(
        workspace: visit.live, connection: client, host: visit.host,
        archives: { ArchivedArtifactWorkspace.eligible(in: visit.work) },
        resolve: { id in visit.work.workspaces.first { $0.workspaceID == id } }, ready: { generation })
    let library = SavedArtifactLibrary(access: access, current: { visit.visible })
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22),
        list: { .init(paths: [visit.path], incomplete: false) },
        read: { _ in Issue.record("Read live page"); throw ConnectionError.stopped },
        current: { visit.visible })
    func commands() async throws -> [BNCommand] {
        let frames = await wire.clientFramesByConnection()
        return try frames.joined().compactMap { data -> BNCommand? in
            guard case .message(let message) = try FrameCodec.decodeFromClient(data),
                  case .command(let command) = message.body else { return nil }
            return command
        }
    }
    reader.load()
    await reader.task?.value
    library.showArchives()
    let item = try #require(access.archives().last)
    #expect(try await commands().isEmpty)
    library.chooseArchive(item, reader: reader)
    guard case .listing = reader.phase else { Issue.record("Missing loading state"); return }
    await reader.task?.value
    #expect(reader.listing?.incomplete == true)
    reader.select(0, path: visit.path.decomposedStringWithCanonicalMapping)
    #expect(reader.path == nil)
    #expect(try await commands().count == 1)
    reader.select(0, path: visit.path)
    while let task = reader.task { await task.value }
    guard case .ready(let page, _) = reader.phase else { Issue.record("No preview"); return }
    #expect(try await commands().count == 2)
    library.save(page)
    await library.task?.value
    let choice = try #require(library.saved(page))
    #expect(choice.space.workspaceID == visit.source.workspaceID)
    let sent = try await commands()
    #expect(sent.count == 4)
    #expect(sent.last?.saveArchivedArtifact.archivedMs == visit.source.archivedMs)
    #expect(sent.last?.saveArchivedArtifact.page.revision == page.revision)
    #expect(sent.last?.saveArchivedArtifact.page.source.workspaceID == item.id)

    library.cancel()
    reader.back()
    #expect(reader.listing?.incomplete == true)
    library.leaveArchive(reader: reader)
    #expect(reader.listing?.incomplete == false)
    #expect(library.showingArchives && library.archive == nil)
    visit.work.workspaces[1].archivedMs += 1
    library.chooseArchive(item, reader: reader)
    #expect(library.archive == nil)
    #expect(try await commands().count == 4)
    library.dismiss()
    #expect(!library.showingArchives && reader.active && reader.atList)
}

@MainActor @Test func a3960_restoreDuringAnArchiveSelectionInvalidatesTheReader() async throws {
    let visit = ArchiveVisit60()
    let wire = try visit.dialer()
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = SavedArtifactAccess(
        workspace: visit.live, connection: client, host: visit.host,
        archives: { ArchivedArtifactWorkspace.eligible(in: visit.work) },
        resolve: { id in visit.work.workspaces.first { $0.workspaceID == id } }, ready: { generation })
    let library = SavedArtifactLibrary(access: access, current: { visit.visible })
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), list: { .init(paths: [], incomplete: false) },
        read: { _ in Issue.record("Live read"); throw ConnectionError.stopped }, current: { visit.visible })
    reader.load()
    await reader.task?.value
    library.showArchives()
    library.chooseArchive(try #require(access.archives().last), reader: reader)
    visit.work.workspaces[1].state = .restoring
    await reader.task?.value
    #expect(!reader.active && !library.active)
    #expect(reader.listing == nil)
    library.dismiss()
    #expect(!reader.active)
}
