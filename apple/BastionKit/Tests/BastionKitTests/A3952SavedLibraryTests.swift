import SwiftUI
import Testing
@testable import BastionKit

@MainActor private final class LibraryVisit52 {
    let host = BastionID.make()
    let window = RGB(red: 22, green: 22, blue: 22)
    let path = ".context/artifacts/report.html"
    var visible = true
    var liveReads = 0
    var workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.name = "Review activity"
        $0.projectID = BastionID.make()
        $0.createdMs = 10
        $0.state = .ready
    }

    var file: BNFileContent {
        .with {
            $0.path = path
            $0.data = Data("<p>Reviewed</p>".utf8)
            $0.revision = KeyProofs.fingerprint($0.data)
            $0.bytes = UInt64($0.data.count)
            $0.text = true
        }
    }

    var row: BNSavedArtifact {
        .with {
            $0.savedID = BastionID.make()
            $0.source.workspaceID = workspace.workspaceID
            $0.source.workspaceCreatedMs = workspace.createdMs
            $0.source.path = path
            $0.bytes = file.bytes
            $0.revision = file.revision
            $0.savedMs = 20
        }
    }

    func reader() -> WorkspaceArtifactReader {
        WorkspaceArtifactReader(window: window, list: { .init(paths: [self.path], incomplete: false) }, read: { path in
            self.liveReads += 1
            return try WorkspaceArtifact(self.file, expectedPath: path)
        }, current: { self.visible })
    }

    func wire(_ commands: [(BNCommand.OneOf_Body, BNCommandResult.OneOf_Result)]) throws -> ReplayDialer {
        var lines = [ReplayLine]()
        func sent(_ message: BNClientMessage) throws {
            lines.append(ReplayLine(n: lines.count, conn: 1, direction: .client, frame: try FrameCodec.encode(message)))
        }
        func returned(_ message: BNHostMessage) throws {
            lines.append(ReplayLine(n: lines.count, conn: 1, direction: .host, frame: try FrameCodec.encode(message)))
        }
        try sent(.with { $0.hello.protocol = Limits.protocolVersion })
        try returned(.with { $0.welcome.protocol = Limits.protocolVersion; $0.welcome.hostID = host })
        for (command, result) in commands {
            let id = BastionID.make()
            try sent(.with { $0.command.body = command; $0.command.commandID = id })
            try returned(.with { $0.commandResult.commandID = id; $0.commandResult.result = result })
        }
        // Keep the connection open until the test explicitly ends the visit.
        try sent(.with { $0.command.body = .listSavedArtifacts(BNListSavedArtifacts()) })
        return ReplayDialer(connections: [lines])
    }
}

@MainActor @Test func a3952_openArchiveWithSamePathNeverReadsTheOriginalEvenWhenRetried() async throws {
    let visit = LibraryVisit52()
    let saved = BNSavedArtifacts.with { $0.revision = BastionID.make(); $0.entries = [visit.row] }
    let empty = BNSavedArtifacts.with { $0.revision = BastionID.make() }
    let change = BNCommand.OneOf_Body.changeSavedArtifact(BNChangeSavedArtifact())
    let list = BNCommand.OneOf_Body.listSavedArtifacts(BNListSavedArtifacts())
    let read = BNCommand.OneOf_Body.readSavedArtifact(BNReadSavedArtifact())
    let wire = try visit.wire([
        (list, .savedArtifacts(BNSavedArtifacts())), (change, .savedArtifacts(saved)), (list, .savedArtifacts(saved)),
        (read, .error(.with { $0.code = .failedPrecondition })), (read, .file(visit.file)), (change, .savedArtifacts(empty))
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let access = SavedArtifactAccess(workspace: visit.workspace, connection: client, host: visit.host,
                                     resolve: { id in id == visit.workspace.workspaceID ? visit.workspace : nil },
                                     ready: { generation })
    let library = SavedArtifactLibrary(access: access, current: { visit.visible })
    let reader = visit.reader()
    reader.load()
    await reader.task?.value
    reader.select(0, path: visit.path)
    while let task = reader.task { await task.value }
    guard case .ready(let page, _) = reader.phase else {
        Issue.record("Live page missing")
        return
    }
    #expect(library.list == nil && visit.liveReads == 1)
    library.save(page)
    library.save(page)
    await library.task?.value
    let choice = try #require(library.saved(page))
    #expect(choice.item.wire == saved.entries[0])
    library.cancel()
    reader.back()
    library.dismiss()
    visit.workspace.state = .archived
    visit.workspace.archivedMs = 30
    let other = LibraryVisit52()
    let fresh = SavedArtifactAccess(workspace: other.workspace, connection: client, host: visit.host,
                                    resolve: { id in id == visit.workspace.workspaceID ? visit.workspace : other.workspace },
                                    ready: { generation })
    let browser = SavedArtifactLibrary(access: fresh, current: { visit.visible })
    browser.open()
    await browser.task?.value
    let item = try #require(browser.list?.entries.first)
    browser.choose(item, reader: reader)
    await reader.task?.value
    if case .failed = reader.phase {} else { Issue.record("Refused read should fail") }
    reader.retry()
    while let task = reader.task { await task.value }
    guard case .ready(let copy, _) = reader.phase else {
        Issue.record("Archived copy missing")
        return
    }
    #expect(copy.revision == page.revision && visit.liveReads == 1)
    let selected = try #require(browser.saved(copy))
    #expect(selected.space.archivedMs == 30)
    let view = SavedArtifactControls(library: browser, reader: reader, page: copy)
        .frame(width: 290).environment(\.dynamicTypeSize, .accessibility2)
    #expect(ImageRenderer(content: view).cgImage != nil)
    browser.requestRemoval(selected)
    browser.confirmation = nil
    browser.remove(selected, reader: reader)
    #expect(browser.task == nil && browser.selection != nil)
    browser.requestRemoval(selected)
    browser.remove(selected, reader: reader)
    await browser.task?.value
    #expect(browser.list?.entries.isEmpty == true && browser.selection == nil && reader.path == nil)
    #expect(browser.browsing && visit.liveReads == 1)
    let frames = await wire.clientFramesByConnection()
    let commands = try frames.joined().compactMap { data -> BNCommand? in
        guard case .message(let message) = try FrameCodec.decodeFromClient(data),
              case .command(let command) = message.body else { return nil }
        return command
    }
    #expect(commands.count == 6)
    visit.visible = false
    browser.dismiss()
    reader.dismiss()
    #expect(browser.list == nil && !browser.active && !reader.active)
}

@MainActor @Test func a3952_invalidatingOrCancellingASaveWhileCheckingTheVisitCannotSendIt() async throws {
    let visit = LibraryVisit52()
    let wire = try visit.wire([])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let started = AsyncStream<Void>.makeStream()
    var events = started.stream.makeAsyncIterator()
    let proceed = AsyncStream<Void>.makeStream()
    let access = SavedArtifactAccess(workspace: visit.workspace, connection: client, host: visit.host,
                                     resolve: { _ in visit.workspace }, ready: {
        started.continuation.yield(())
        var next = proceed.stream.makeAsyncIterator()
        _ = await next.next()
        return generation
    })
    let library = SavedArtifactLibrary(access: access, current: { visit.visible })
    let page = try WorkspaceArtifact(visit.file, expectedPath: visit.path)
    library.save(page)
    _ = await events.next()
    visit.workspace.createdMs += 1
    proceed.continuation.yield(())
    await library.task?.value
    #expect(library.list == nil && library.message != nil)
    library.save(page)
    _ = await events.next()
    let pending = library.task
    library.dismiss()
    proceed.continuation.yield(())
    await pending?.value
    #expect(library.list == nil && library.message == nil && !library.busy)
    let frames = await wire.clientFramesByConnection()
    for data in frames.joined() {
        if case .message(let message) = try FrameCodec.decodeFromClient(data), case .command = message.body {
            Issue.record("Unexpected saved page command")
        }
    }
}
