import Foundation
import Testing
@testable import BastionKit

private enum SaveReply27: CaseIterable, Sendable {
    case live, archived, identical, different, wrongRevision, wrongWorkspace, missing, stale, cancelled
}

@MainActor @Test(arguments: SaveReply27.allCases)
private func a4127_onlyCurrentVerifiedCopiesGetASaveNotice(_ reply: SaveReply27) async throws {
    let host = BastionID.make()
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.createdMs = 1 }
    let live = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.createdMs = 2
        $0.state = .ready
    }
    let archive = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.createdMs = 3
        $0.state = .archived
        $0.archivedMs = 4
    }
    let source = reply == .archived ? archive : live
    let file = BNFileContent.with {
        $0.path = ".context/artifacts/report.html"
        $0.data = Data("<p>Reviewed</p>".utf8)
        $0.bytes = UInt64($0.data.count)
        $0.text = true
        $0.revision = KeyProofs.fingerprint($0.data)
    }
    let save = BNSaveArtifact.with {
        $0.source.workspaceID = source.workspaceID
        $0.source.workspaceCreatedMs = source.createdMs
        $0.source.path = file.path
        $0.revision = file.revision
    }
    let entry = BNSavedArtifact.with {
        $0.savedID = BastionID.make()
        $0.source = save.source
        if reply == .wrongWorkspace { $0.source.workspaceID = archive.workspaceID }
        $0.savedMs = 5
        $0.bytes = file.bytes
        $0.revision = reply == .different || reply == .wrongRevision
            ? KeyProofs.fingerprint(Data("<p>Previous</p>".utf8)) : file.revision
    }
    let saved = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [entry] }
    let existing = reply == .identical || reply == .different
    var lines = [ReplayLine]()
    func send(_ packet: BNClientMessage) throws {
        lines.append(.init(n: lines.count, conn: 1, direction: .client, frame: try FrameCodec.encode(packet)))
    }
    func receive(_ packet: BNHostMessage) throws {
        lines.append(.init(n: lines.count, conn: 1, direction: .host, frame: try FrameCodec.encode(packet)))
    }
    func exchange(_ body: BNCommand.OneOf_Body, _ result: BNCommandResult.OneOf_Result?) throws {
        let id = BastionID.make()
        try send(.with { $0.command.commandID = id; $0.command.body = body })
        if let result { try receive(.with { $0.commandResult.commandID = id; $0.commandResult.result = result }) }
    }
    try send(.with { $0.hello.protocol = Limits.protocolVersion; $0.hello.protocolMin = Limits.protocolVersionMin })
    try receive(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = host })
    try send(.with { $0.subscribe.handle = 1; $0.subscribe.stream = StreamName.host.name })
    if reply == .archived {
        let target = try #require(ArchivedArtifactList.target(archive))
        try exchange(.listArchivedArtifacts(target), .archivedArtifacts(.with { $0.archive = target; $0.paths = [file.path] }))
        try exchange(.readArchivedArtifact(.with { $0.source = save.source; $0.archivedMs = archive.archivedMs }), .file(file))
    }
    try exchange(.listSavedArtifacts(.init()), .savedArtifacts(existing ? saved : .init()))
    if !existing {
        let change: BNCommand.OneOf_Body = reply == .archived
            ? .saveArchivedArtifact(.with { $0.page = save; $0.archivedMs = archive.archivedMs })
            : .changeSavedArtifact(.with { $0.save = save })
        try exchange(change, reply == .missing ? nil : .savedArtifacts(saved))
    }
    if reply == .live {
        try exchange(.changeSavedArtifact(.with { $0.remove = entry; $0.expectedRevision = saved.revision }),
                     .savedArtifacts(.with { $0.revision = BastionID.make() }))
    }
    // Ending the recording at the mutation simulates losing its reply.
    if reply != .missing { try send(.with { $0.command.body = .listSavedArtifacts(.init()) }) }
    let wire = ReplayDialer(connections: [lines])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func count() async throws -> Int {
        let frames = await wire.clientFramesByConnection()
        return try frames.joined().filter {
            guard case .message(let packet) = try FrameCodec.decodeFromClient($0),
                  case .command = packet.body else { return false }
            return true
        }.count
    }
    weak var owner: SavedArtifactLibrary?
    let access = SavedArtifactAccess(workspace: live, connection: client, host: host,
        archives: { [ArchivedArtifactWorkspace(workspace: archive, project: project)] },
        resolve: { id in [live, archive].first { $0.workspaceID == id } }, ready: {
            if reply == .stale || reply == .cancelled, try await count() == 2 {
                if reply == .stale { return generation + 1 }
                owner?.cancel()
            }
            return generation
        })
    let library = SavedArtifactLibrary(access: access, current: { true })
    owner = library
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22),
        list: { .init(paths: [file.path], incomplete: false) },
        read: { try WorkspaceArtifact(file, expectedPath: $0) }, current: { true })
    var page = try WorkspaceArtifact(file, expectedPath: file.path)
    if reply == .live || reply == .archived {
        reader.load()
        await reader.task?.value
        if reply == .archived {
            library.showArchives()
            library.chooseArchive(try #require(access.archives().first), reader: reader)
            await reader.task?.value
        }
        reader.select(0, path: file.path)
        while let task = reader.task { await task.value }
        guard case .ready(let opened, _) = reader.phase else { Issue.record("Missing preview"); return }
        page = opened
    }
    library.save(page)
    library.save(page)
    await library.task?.value
    let controls = SavedArtifactControls(library: library, reader: reader, page: page)
    #expect(!library.busy)
    #expect(try await count() == (existing ? 1 : reply == .archived ? 4 : 2))
    switch reply {
    case .live:
        #expect(controls.notice == "Saved. This copy stays available after you archive the workspace.")
        let choice = try #require(library.saved(page))
        library.requestRemoval(choice)
        #expect(library.confirmation?.id == entry.savedID)
        library.remove(choice, reader: reader)
        await library.task?.value
        #expect(controls.notice == "Copy removed from Saved. The original file is unchanged.")
        #expect(library.saved(page) == nil)
        #expect(try await count() == 3)
    case .archived:
        #expect(controls.notice == "Saved a copy from the archived workspace.")
        #expect(library.archive?.source.id == archive.workspaceID)
        #expect(library.saved(page)?.item.wire == entry)
    case .identical:
        #expect(controls.notice == "This version was already saved.")
    case .different:
        #expect(controls.notice == "A different version is saved. Open Saved to review it.")
        library.cancel()
        #expect(controls.notice == SavedArtifactLibrary.differentVersion)
    case .cancelled:
        #expect(library.list == nil && controls.notice == nil)
    case .wrongRevision, .wrongWorkspace, .missing, .stale:
        #expect(library.list == nil)
        let notice = try #require(controls.notice)
        #expect(notice.contains("Reopen Saved"))
    }
    #expect(await wire.allMismatches().isEmpty)
    library.dismiss()
    #expect(controls.notice == nil)
}
