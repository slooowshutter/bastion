import SwiftUI
import Testing
@testable import BastionKit

private func a4431File(_ text: String) -> BNFileContent {
    .with {
        $0.path = WorkspaceArtifact.directory + "private-name.html"
        $0.text = true
        $0.data = Data(text.utf8)
        $0.bytes = UInt64($0.data.count)
        $0.revision = KeyProofs.fingerprint($0.data)
    }
}

@MainActor @Test func a4431_detailsRequireAVerifiedReadButNoPreviewImage() async throws {
    let library = SavedArtifactLibrary(access: nil, current: { true })
    let file = a4431File("<p>café 🪴</p>")
    var reads = 0
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), list: {
        .init(paths: [file.path], incomplete: false)
    }, read: { path in
        reads += 1
        switch reads {
        case 1: return try WorkspaceArtifact(file, expectedPath: path)
        case 2: return try WorkspaceArtifact(a4431File("x"), expectedPath: path)
        case 3: return try WorkspaceArtifact(file, expectedPath: path, origin: .archived(UUID()))
        default: throw ConnectionError.stopped
        }
    }, current: { true })
    reader.library = library
    defer { library.dismiss() }
    func details() -> ArtifactSourceDetails? { ArtifactSourceDetails(reader, expanded: .constant(true)) }
    reader.load()
    await reader.task?.value
    reader.select(0, path: file.path)
    #expect(details() == nil)
    await reader.task?.value
    let opened = try #require(details())
    #expect(opened.origin == "Workspace file")
    #expect(opened.size == "\(file.data.count) bytes")
    #expect(opened.saved == nil && opened.archived == nil)
    let narrow = opened.frame(width: 280).environment(\.dynamicTypeSize, .accessibility2)
    #expect(ImageRenderer(content: narrow).cgImage != nil)
    reader.back()
    reader.select(0, path: file.path)
    await reader.task?.value
    #expect(details()?.size == "1 byte")
    for _ in 0..<2 {
        reader.back()
        reader.select(0, path: file.path)
        await reader.task?.value
        #expect(details() == nil)
    }
    reader.dismiss()
    #expect(details() == nil)
}

@MainActor @Test func a4431_sameFileInSavedAndArchivedKeepsTheDatesOfItsOwnVisit() async throws {
    let host = BastionID.make()
    let file = a4431File("<p>Private page</p>")
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.createdMs = 1 }
    let workspace = BNWorkspace.with {
        $0.projectID = project.projectID
        $0.workspaceID = BastionID.make()
        $0.createdMs = 2
        $0.state = .archived
        $0.archivedMs = 1_800_000_000_000
    }
    let source = ArchivedArtifactWorkspace(workspace: workspace, project: project)
    let copy = BNSavedArtifact.with {
        $0.savedID = BastionID.make()
        $0.source.workspaceID = workspace.workspaceID
        $0.source.workspaceCreatedMs = workspace.createdMs
        $0.source.path = file.path
        $0.bytes = file.bytes
        $0.revision = file.revision
        $0.savedMs = 1_750_000_000_000
    }
    let secondSpace = BNWorkspace.with {
        $0.projectID = project.projectID
        $0.workspaceID = BastionID.make()
        $0.createdMs = 3
        $0.state = .ready
    }
    var secondCopy = copy
    secondCopy.savedID = BastionID.make()
    secondCopy.source.workspaceID = secondSpace.workspaceID
    secondCopy.source.workspaceCreatedMs = secondSpace.createdMs
    secondCopy.savedMs = 1_700_000_000_000
    let target = try #require(ArchivedArtifactList.target(workspace))
    var frames = [ReplayLine]()
    func send(_ packet: BNClientMessage) throws {
        frames.append(.init(n: frames.count, conn: 1, direction: .client, frame: try FrameCodec.encode(packet)))
    }
    func receive(_ packet: BNHostMessage) throws {
        frames.append(.init(n: frames.count, conn: 1, direction: .host, frame: try FrameCodec.encode(packet)))
    }
    func exchange(_ body: BNCommand.OneOf_Body, _ result: BNCommandResult.OneOf_Result) throws {
        let id = BastionID.make()
        try send(.with { $0.command.commandID = id; $0.command.body = body })
        try receive(.with { $0.commandResult.commandID = id; $0.commandResult.result = result })
    }
    try send(.with { $0.hello.protocol = Limits.protocolVersion })
    try receive(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = host })
    try send(.with { $0.subscribe.handle = 1; $0.subscribe.stream = StreamName.host.name })
    try exchange(.listSavedArtifacts(.init()), .savedArtifacts(.with { $0.revision = BastionID.make(); $0.entries = [copy, secondCopy] }))
    try exchange(.readSavedArtifact(.with { $0.saved = copy }), .file(file))
    try exchange(.readSavedArtifact(.with { $0.saved = secondCopy }), .file(file))
    try exchange(.listArchivedArtifacts(target), .archivedArtifacts(.with { $0.archive = target; $0.paths = [file.path] }))
    try exchange(.readArchivedArtifact(.with { $0.source = copy.source; $0.archivedMs = workspace.archivedMs }), .file(file))
    try send(.with { $0.command.body = .listSavedArtifacts(.init()) })
    let wire = ReplayDialer(connections: [frames])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = SavedArtifactAccess(connection: client, host: host, archives: { [source] }, resolve: { id in
        [workspace, secondSpace].first { $0.workspaceID == id }
    }, ready: { generation })
    let library = SavedArtifactLibrary(access: access, current: { true })
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), current: { true })
    reader.library = library
    func details() -> ArtifactSourceDetails? { ArtifactSourceDetails(reader, expanded: .constant(true)) }
    library.open()
    await library.task?.value
    let entry = try #require(library.list?.entries.first)
    library.choose(entry, reader: reader)
    while let task = reader.task { await task.value }
    let saved = try #require(details())
    #expect(saved.origin == "Saved copy")
    #expect(saved.saved == artifactDate(copy.savedMs))
    #expect(saved.archived == artifactDate(workspace.archivedMs))
    library.cancel()
    #expect(details() == nil)
    // Leave the earlier reader at its old page while the library selects the other copy.
    let secondReader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), current: { true })
    secondReader.library = library
    let second = try #require(library.list?.entries.last)
    library.choose(second, reader: secondReader)
    await secondReader.task?.value
    let other = try #require(ArtifactSourceDetails(secondReader, expanded: .constant(true)))
    #expect(other.saved == artifactDate(secondCopy.savedMs) && other.archived == nil)
    #expect(details() == nil)
    library.cancel()
    secondReader.dismiss()
    reader.back()
    #expect(reader.savedEntry == nil)
    library.showArchives()
    library.chooseArchive(source, reader: reader)
    await reader.task?.value
    reader.select(0, path: file.path)
    while let task = reader.task { await task.value }
    let archive = try #require(details())
    #expect(archive.origin == "Archived file")
    #expect(archive.saved == nil && archive.archived == artifactDate(workspace.archivedMs))
    for info in [saved, other, archive] {
        let text = [info.origin, info.size, info.saved ?? "", info.archived ?? ""].joined()
        for hidden in [file.path, "private-name", "Private page", file.revision, copy.savedID, workspace.workspaceID, host] {
            #expect(!text.contains(hidden))
        }
    }
    let requested = try await wire.clientFramesByConnection().joined().compactMap { data -> BNCommand? in
        guard case .message(let message) = try FrameCodec.decodeFromClient(data),
              case .command(let command) = message.body else { return nil }
        return command
    }
    #expect(requested.count == 5)
    #expect(await wire.allMismatches().isEmpty)
}
