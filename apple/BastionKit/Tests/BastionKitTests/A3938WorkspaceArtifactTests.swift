import Foundation
import Testing
@testable import BastionKit

private let path38 = ".context/artifacts/café 📄.html"
private let page38 = Data("<p>Private café 文</p>".utf8)

private func file38(_ data: Data = page38) -> BNFileContent {
    .with {
        $0.path = path38
        $0.revision = KeyProofs.fingerprint(data)
        $0.data = data
        $0.bytes = UInt64(data.count)
        $0.text = true
    }
}

@Test func a3938_requiresOneByteExactHTMLFilename() {
    for name in ["a", "café 📄", "cafe\u{301}", "\u{301}", ".hidden", "doc.html"] {
        #expect(WorkspaceArtifact.accepts(path: ".context/artifacts/\(name).html"))
    }
    for path in ["", "page.html", "/" + path38, "./" + path38, ".Context/artifacts/a.html",
                 ".context/Artifacts/a.html", path38 + "x", path38 + "?id", "file:///" + path38] {
        #expect(!WorkspaceArtifact.accepts(path: path))
    }
    for name in [".html", "a.HTML", "a.htm", "a/.git/x.html", "sub/file.html", "../x.html", "/x.html",
                 "nested/\u{301}x.html", "a\\x.html", "a\u{0}x.html", "\nx.html", "\u{85}x.html",
                 "\u{061c}x.html", "\u{200e}x.html", "\u{2028}x.html", "\u{2029}x.html",
                 "x\u{202e}.html", "\u{2069}x.html"] {
        #expect(!WorkspaceArtifact.accepts(path: ".context/artifacts/" + name))
    }
}

@Test func a3938_requiresAllBytesAndMatchingDigestAndHidesDiagnostics() throws {
    let file = file38()
    let artifact = try WorkspaceArtifact(file, expectedPath: path38)
    #expect(artifact.path.utf8.elementsEqual(path38.utf8))
    #expect(artifact.html.utf8.elementsEqual(page38))
    #expect(artifact.revision == file.revision)
    var output = ""
    dump(artifact, to: &output)
    for rendered in [output, String(describing: artifact), String(reflecting: artifact)] {
        #expect(!rendered.contains("Private") && !rendered.contains("café") && !rendered.contains(file.revision))
    }
    let full = file38(Data(repeating: 97, count: Limits.fileReadMaxBytes))
    let max = try WorkspaceArtifact(full, expectedPath: path38)
    #expect(max.html.utf8.elementsEqual(full.data))
    for data in [Data(), Data([0xc3, 0x28]), Data([97, 0, 98]), full.data + Data([97])] {
        let invalid = file38(data)
        #expect(throws: CommandError.self) { try WorkspaceArtifact(invalid, expectedPath: path38) }
    }
    let faults: [(inout BNFileContent) -> Void] = [
        { $0.path = path38.decomposedStringWithCanonicalMapping }, { $0.path += ".html" },
        { $0.binary = true }, { $0.text = false }, { $0.written = true }, { $0.mode = 1 },
        { $0.offset = 1 }, { $0.bytes += 1 }, { $0.bytes -= 1 }, { $0.bytes = .max },
        { $0.revision = "" }, { $0.revision = file.revision.uppercased() },
        { $0.revision = full.revision }, { $0.data[0] ^= 1 }
    ]
    for fault in faults {
        var changed = file
        fault(&changed)
        #expect(throws: CommandError.self) { try WorkspaceArtifact(changed, expectedPath: path38) }
    }
}

private actor ArtifactHost38: TransportDialer {
    let first = BastionID.make()
    let second = BastionID.make()
    let version: UInt32
    let waiting = AsyncStream<Void>.makeStream()
    private var connected = false
    private(set) var requests: [BNReadWorkspaceArtifact] = []

    init(version: UInt32) { self.version = version }

    func dial() -> any Transport {
        defer { connected = true }
        return Wire(host: self, id: connected ? second : first)
    }

    private func answer(_ command: BNCommand, to wire: Wire) throws {
        guard case .readWorkspaceArtifact(let request) = command.body else {
            Issue.record("Unexpected fallback command")
            return wire.inbound.continuation.finish()
        }
        requests.append(request)
        var message = BNHostMessage()
        message.commandResult.commandID = command.commandID
        switch requests.count {
        case 1:
            message.commandResult.error.code = .failedPrecondition
            message.commandResult.error.message = "Private details for " + path38
        case 2:
            message.commandResult.done = BNDone()
        case 3:
            message.commandResult.file = file38()
            message.commandResult.file.path = path38.decomposedStringWithCanonicalMapping
        case 4:
            waiting.continuation.yield(())
            return
        case 5:
            return wire.inbound.continuation.finish()
        default:
            message.commandResult.file = file38()
        }
        wire.inbound.continuation.yield(try FrameCodec.encode(message))
    }

    private struct Wire: Transport {
        let host: ArtifactHost38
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
                reply.welcome.protocol = host.version
                reply.welcome.hostID = id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command): return try await host.answer(command, to: self)
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a3938_usesOnlyAnExplicitBoundReadAndNeverReplaysOnAnotherMac(_ version: UInt32) async throws {
    let host = ArtifactHost38(version: version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await ready91(client)
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.state = .ready
        $0.createdMs = 53
    }
    let request = BNReadWorkspaceArtifact.with {
        $0.workspaceID = space.workspaceID
        $0.workspaceCreatedMs = space.createdMs
        $0.path = path38
    }
    func read(_ generation: Int, _ mac: String) async throws -> WorkspaceArtifact {
        try await client.workspaceArtifact(space, path: path38, generation: generation, expectedHostID: mac)
    }
    await #expect(throws: CommandError.self) { try await client.run(.readWorkspaceArtifact(request)) }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await read(first, host.first) }
        #expect(await host.requests.isEmpty)
        return
    }

    let faults: [(inout BNWorkspace) -> Void] = [
        { $0.workspaceID = "bad-id" }, { $0.createdMs = 0 }, { $0.state = .archived },
        { $0.archivedMs = 2 }, { $0.movedMs = 3 }, { $0.moveID = BastionID.make() },
        { $0.movedToHostID = BastionID.make() }
    ]
    for fault in faults {
        var changed = space
        fault(&changed)
        await #expect(throws: CommandError.self) {
            try await client.workspaceArtifact(changed, path: path38, generation: first, expectedHostID: host.first)
        }
    }
    await #expect(throws: CommandError.self) {
        try await client.workspaceArtifact(space, path: "a.html", generation: first, expectedHostID: host.first)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(first, host.second) }
    await #expect(throws: ConnectionError.stopped) { try await read(first - 1, host.first) }
    #expect(await host.requests.isEmpty)
    do {
        _ = try await read(first, host.first)
        Issue.record("Accepted a refused page")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition)
        #expect(!error.message.contains("Private") && !error.message.contains(path38))
    }
    await #expect(throws: CommandError.self) { try await read(first, host.first) }
    await #expect(throws: CommandError.self) { try await read(first, host.first) }
    let active = Task {
        try await client.workspaceArtifact(space, path: path38, generation: first, expectedHostID: host.first)
    }
    var waiting = host.waiting.stream.makeAsyncIterator()
    _ = await waiting.next()
    active.cancel()
    await #expect(throws: CancellationError.self) { try await active.value }
    await #expect(throws: ConnectionError.stopped) { try await read(first, host.first) }
    let second = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(first, host.second) }
    await #expect(throws: ConnectionError.stopped) { try await read(second, host.first) }
    let artifact = try await read(second, host.second)
    #expect(artifact.html.utf8.elementsEqual(page38))
    let sent = await host.requests
    #expect(sent == Array(repeating: request, count: 6))
    #expect(sent.allSatisfy { $0.path.utf8.elementsEqual(path38.utf8) })
}
