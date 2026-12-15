import Foundation
import Testing
@testable import BastionKit

private let directory40 = ".context/artifacts/"

private func entry40(
    _ path: String, kind: BNFileKind = .file, git: BNFileGitState = .ignored, bytes: UInt64 = 1
) -> BNFileEntry {
    .with {
        $0.path = path
        $0.kind = kind
        $0.git = git
        $0.bytes = bytes
    }
}

private func page40(_ entries: [BNFileEntry], more: Bool = false) -> BNFileList {
    .with {
        $0.entries = entries
        $0.more = more
    }
}

@Test func a3940_listsOnlyEligiblePlainFilesInRawOrder() throws {
    let first = directory40 + "e\u{301}.html"
    let last = directory40 + "文.html"
    let entries = [
        entry40(".before\tpage"), entry40(directory40 + ".html"),
        entry40(directory40 + "a.html", kind: .link, bytes: 0),
        entry40(directory40 + "b.html", kind: .submodule, bytes: 0),
        entry40(directory40 + "c.html", git: .conflict),
        entry40(directory40 + "d.html", git: .deleted, bytes: 0),
        entry40(first, git: .clean, bytes: UInt64(Limits.fileReadMaxBytes)),
        entry40(directory40 + "file\tname.html"), entry40(directory40 + "g.html", bytes: 0),
        entry40(directory40 + "h.html", bytes: UInt64.max), entry40(directory40 + "i/j.html"),
        entry40(directory40 + "x\\y.html"), entry40(directory40 + "z.html", git: .untracked),
        entry40(last), entry40(".context/artifacts0/other.html")
    ]
    var scan = WorkspaceArtifact.Scan()
    let completed = try scan.append(page40(entries, more: true))
    let list = try #require(completed)
    #expect(list == WorkspaceArtifact.Listing(paths: [first, directory40 + "z.html", last], incomplete: false))
    #expect(!String(reflecting: list).contains(directory40))
    let changed = WorkspaceArtifact.Listing(paths: list.paths.map(\.precomposedStringWithCanonicalMapping), incomplete: false)
    #expect(list != changed)
}

@Test func a3940_skipsNothingSilentlyAndRefusesMalformedPages() throws {
    var empty = WorkspaceArtifact.Scan()
    let result = try empty.append(page40([]))
    #expect(result == WorkspaceArtifact.Listing(paths: [], incomplete: false))
    var skipped = WorkspaceArtifact.Scan()
    let partial = try skipped.append(.with { $0.skippedNames = 1 })
    #expect(partial == WorkspaceArtifact.Listing(paths: [], incomplete: true))
    let path = directory40 + "ok.html"
    let good = entry40(path)
    let faults = [
        page40([], more: true), page40([entry40("")]), page40([entry40("/x")]), page40([entry40("a/../b")]),
        page40([entry40(".context", kind: .link, bytes: 0), good]),
        page40([entry40(".context/artifacts"), good]), page40([good, good]),
        page40([good, entry40(".a")]), page40([good, entry40("z"), entry40("b")]),
        page40([entry40(path, kind: .unspecified)]), page40([entry40(path, git: .UNRECOGNIZED(99))]),
        page40([entry40(String(repeating: "a", count: Limits.fileListPageBytes))]),
        page40((0...Limits.fileListPage).map { entry40(String($0)) }.sorted { $0.path < $1.path })
    ]
    for fault in faults {
        var scan = WorkspaceArtifact.Scan()
        #expect(throws: CommandError.self) { try scan.append(fault) }
    }
    let accent = directory40 + "cafe\u{301}.html"
    let previous = entry40(accent)
    for next in [[], [previous], [entry40(".b")], [entry40(accent.precomposedStringWithCanonicalMapping)]] {
        var scan = WorkspaceArtifact.Scan()
        let more = try scan.append(page40([previous], more: true))
        #expect(more == nil)
        #expect(throws: CommandError.self) { try scan.append(page40(next)) }
    }
}

private actor ListingHost40: TransportDialer {
    let host = BastionID.make()
    let path = directory40 + "cafe\u{301}.html"
    let waiting = AsyncStream<Void>.makeStream()
    private(set) var requests = [BNListFiles]()

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand, to wire: Wire) throws {
        guard case .listFiles(let request) = command.body else {
            Issue.record("Only metadata may be requested")
            return wire.inbound.continuation.finish()
        }
        requests.append(request)
        var message = BNHostMessage()
        message.commandResult.commandID = command.commandID
        switch requests.count {
        case 1:
            message.commandResult.error.code = .failedPrecondition
            message.commandResult.error.message = "Private " + path
        case 2:
            message.commandResult.done = BNDone()
        case 3, 5:
            message.commandResult.files = page40([entry40(".before")], more: true)
        case 4:
            waiting.continuation.yield(())
            return
        case 6:
            return wire.inbound.continuation.finish()
        case 7:
            message.commandResult.files = page40([entry40(path)], more: true)
            message.commandResult.files.cut = true
        default:
            message.commandResult.files = page40([entry40(".context/artifacts0")], more: true)
        }
        wire.inbound.continuation.yield(try FrameCodec.encode(message))
    }

    private struct Wire: Transport {
        let host: ListingHost40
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
                reply.welcome.hostID = host.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command): return try await host.answer(command, to: self)
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3940_onlyExplicitPagesOnOneMacWithoutContentOrReplay() async throws {
    let host = ListingHost40()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await ready91(client)
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.state = .ready
        $0.createdMs = 12
    }
    func list(_ generation: Int) async throws -> WorkspaceArtifact.Listing {
        try await client.workspaceArtifacts(space, generation: generation, expectedHostID: host.host)
    }
    var stale = space
    stale.createdMs = 0
    await #expect(throws: CommandError.self) {
        try await client.workspaceArtifacts(stale, generation: first, expectedHostID: host.host)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.workspaceArtifacts(space, generation: first, expectedHostID: BastionID.make())
    }
    #expect(await host.requests.isEmpty)
    do {
        _ = try await list(first)
        Issue.record("Accepted a denied file list")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Private") && !error.message.contains(host.path))
    }
    await #expect(throws: CommandError.self) { try await list(first) }
    let active = Task {
        try await client.workspaceArtifacts(space, generation: first, expectedHostID: host.host)
    }
    var waiting = host.waiting.stream.makeAsyncIterator()
    _ = await waiting.next()
    active.cancel()
    await #expect(throws: CancellationError.self) { try await active.value }
    await #expect(throws: ConnectionError.stopped) { try await list(first) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await list(first) }
    let final = try await list(next)
    #expect(final == WorkspaceArtifact.Listing(paths: [host.path], incomplete: true))
    let sent = await host.requests
    #expect(sent.allSatisfy { $0.workspaceID == space.workspaceID })
    let cursors = ["", "", "", ".before", "", ".before", "", host.path]
    #expect(sent.map { Data($0.after.utf8) } == cursors.map { Data($0.utf8) })
}
