import SwiftUI
import Testing
@testable import BastionKit

@MainActor @Test func a4166_searchOnlyReadsThePageChosenFromTheOriginalList() async throws {
    let host = BastionID.make()
    let page = BNFileContent.with {
        $0.path = ".context/artifacts/café.html"
        $0.text = true
        $0.data = Data("<p>Fixture</p>".utf8)
        $0.bytes = UInt64($0.data.count)
        $0.revision = KeyProofs.fingerprint($0.data)
    }
    func source(_ name: String, _ project: String, _ time: UInt64) -> ArchivedArtifactWorkspace {
        let owner = BNProject.with { $0.projectID = BastionID.make(); $0.createdMs = 1; $0.name = project }
        let workspace = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = owner.projectID
            $0.name = name
            $0.createdMs = 2
            $0.state = .archived
            $0.archivedMs = time
        }
        return ArchivedArtifactWorkspace(workspace: workspace, project: owner)
    }
    let rows = [source("Main", "Records", 30), source("Branch", "Weather", 20)]
    let saved = BNSavedArtifacts.with { report in
        report.revision = BastionID.make()
        report.entries = rows.map { row in
            .with {
                $0.savedID = BastionID.make()
                $0.source.workspaceID = row.id
                $0.source.workspaceCreatedMs = row.workspace.createdMs
                $0.source.path = page.path
                $0.savedMs = row.workspace.archivedMs
                $0.revision = page.revision
                $0.bytes = page.bytes
            }
        }
    }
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
    try exchange(.listSavedArtifacts(.init()), .savedArtifacts(saved))
    try exchange(.readSavedArtifact(.with { $0.saved = saved.entries[1] }), .file(page))
    try exchange(.listSavedArtifacts(.init()), .savedArtifacts(saved))
    for row in rows {
        let request = try #require(ArchivedArtifactList.target(row.workspace))
        let names = BNArchivedArtifacts.with {
            $0.archive = request
            $0.paths = [".context/artifacts/a.html", page.path]
        }
        try exchange(.listArchivedArtifacts(request), .archivedArtifacts(names))
    }
    let archiveRead = BNReadArchivedArtifact.with {
        $0.source = saved.entries[1].source
        $0.archivedMs = rows[1].workspace.archivedMs
    }
    try exchange(.readArchivedArtifact(archiveRead), .file(page))
    try send(.with { $0.command.body = .listSavedArtifacts(.init()) })
    let wire = ReplayDialer(connections: [frames])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = SavedArtifactAccess(connection: client, host: host, archives: { rows },
        resolve: { id in rows.first { $0.id == id }?.workspace }, ready: { generation })
    let library = SavedArtifactLibrary(access: access, current: { true })
    let reader = WorkspaceArtifactReader(window: RGB(red: 22, green: 22, blue: 22), current: { true })

    func requests() async throws -> [BNCommand.OneOf_Body] {
        try await wire.clientFramesByConnection().joined().compactMap { data -> BNCommand.OneOf_Body? in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(data),
                  case .command(let command) = packet.body else { return nil }
            return command.body
        }
    }
    library.open()
    await library.task?.value
    let list = try #require(library.list)
    let savedVisit = library.search.visit
    func visible(_ text: String) -> [String] {
        library.filter(text, visit: savedVisit)
        return library.search.saved(list, access: access).map(\.id)
    }
    let all = saved.entries.map(\.savedID)
    #expect(visible(" CAFÉ ") == all)
    #expect(visible("ARTIFACTS/café") == all)
    #expect(library.search.summary(2) == "2 matching pages")
    #expect(visible("not here").isEmpty)
    #expect(library.search.summary(0) == "No matching pages")
    #expect(visible("") == all)
    #expect(library.search.summary(2) == nil)
    #expect(visible("BRANCH") == [all[1]])
    #expect(library.search.summary(1) == "1 matching page")
    #expect(SavedArtifactGrid.headline(list) == "2 saved artifacts from 2 workspaces")
    let grid = SavedArtifactGrid(library: library, list: list, reader: reader, width: 290)
        .frame(width: 290).environment(\.dynamicTypeSize, .accessibility2)
    #expect(ImageRenderer(content: grid).cgImage != nil)
    library.choose(list.entries[0], reader: reader)
    #expect(reader.path == nil && library.selection == nil)
    #expect(try await requests().count == 1)
    library.choose(list.entries[1], reader: reader)
    while let task = reader.task { await task.value }
    #expect(library.selection?.id == all[1])
    library.cancel()
    reader.back()
    #expect(library.search.text == "BRANCH")
    library.showArchives()
    library.scan(rows)
    await library.task?.value
    let catalog = try #require(library.catalog)
    let archivedVisit = library.search.visit
    library.filter("old view", visit: savedVisit)
    #expect(library.search.text.isEmpty)
    library.filter("weather", visit: archivedVisit)
    let weather = catalog.results(matching: library.search)
    #expect(weather.map(\.visit.source.id) == [rows[1].id])
    #expect(weather.first?.indices == [0, 1])
    library.filter("café.HTML", visit: archivedVisit)
    let filtered = catalog.results(matching: library.search)
    #expect(filtered.map(\.visit.source.id) == rows.map(\.id))
    #expect(filtered.map(\.indices) == [[1], [1]])
    let results = ArchivedArtifactResults(library: library, reader: reader, catalog: catalog, saved: try #require(library.list))
        .frame(width: 290, height: 480).environment(\.dynamicTypeSize, .accessibility2)
    #expect(ImageRenderer(content: results).cgImage != nil)
    let visit = try #require(filtered.last?.visit)
    library.choosePage(catalog.id, visit: visit, index: 0, path: ".context/artifacts/a.html", reader: reader)
    #expect(reader.path == nil && library.archive == nil)
    #expect(try await requests().count == 5)
    library.choosePage(catalog.id, visit: visit, index: 1, path: page.path, reader: reader)
    while let task = reader.task { await task.value }
    let sent = try await requests()
    #expect(sent.last == .readArchivedArtifact(archiveRead))
    #expect(sent.count == 6)
    library.cancel()
    reader.back()
    library.leaveArchive(reader: reader)
    #expect(library.catalog?.id == catalog.id && library.search.text == "café.HTML")
    library.filter("", visit: archivedVisit)
    #expect(catalog.results(matching: library.search).flatMap(\.indices) == [0, 1, 0, 1])
    library.filter("temporary", visit: archivedVisit)
    library.dismiss()
    library.filter("stale", visit: archivedVisit)
    #expect(library.search.text.isEmpty)
    #expect(await wire.allMismatches().isEmpty)
}
