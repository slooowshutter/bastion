import Foundation
import Testing

@testable import BastionKit

private func a3919Rename() -> BNDiffEntry {
    .with {
        $0.status = .renamed
        $0.path = "src/café.swift"
        $0.oldPath = "src/old.swift"
    }
}

@Test func a3919_onlyOneUnambiguousListCanResolveTheFile() throws {
    let move = a3919Rename()
    let list = BNWorkspaceDiff.with { $0.files = [move] }
    try list.checkForStep()
    let faults: [(inout BNWorkspaceDiff) -> Void] = [
        { $0.cut = true }, { $0.files[0].status = .modified }, { $0.files[0].oldPath = "" },
        { $0.files[0].oldPath = "../a" }, { $0.files[0].oldPath = move.path },
        { $0.files[0].path = "/src" }, { $0.files.append(move) },
        { $0.files[0].status = .unspecified },
        { $0.files[0].path = String(repeating: "a", count: Limits.diffListBytes) },
        { $0.skipped = [.with { $0.path = move.path }] },
        { $0.files.append(.with { $0.status = .added; $0.path = move.path.decomposedStringWithCanonicalMapping }) }
    ]
    for fault in faults {
        var changed = list
        fault(&changed)
        #expect(throws: CommandError.self) { try changed.checkForStep() }
    }
    for path in ["/", "", ".git/config", "one/.GiT/config", "./file", "a//b", "sub/../etc", "a\nb", "x\u{202e}y"] {
        #expect(!BNWorkspaceDiff.validStepPath(path))
    }
    #expect(BNWorkspaceDiff.validStepPath("src/a b.txt"))
}

private actor StepHost19: TransportDialer {
    let host = BastionID.make()
    let space = BastionID.make()
    private(set) var lists: [BNDiffWorkspace] = []
    private(set) var reads: [BNDiffFile] = []

    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        switch command.body {
        case .diffWorkspace(let request):
            lists.append(request)
            if lists.count == 1 { return nil }
            reply.diff.files = [a3919Rename()]
            reply.diff.cut = lists.count == 2
        case .diffFile(let request):
            reads.append(request)
            switch reads.count {
            case 1:
                reply.error.code = .failedPrecondition
                reply.error.message = "Private path"
            case 2:
                return nil
            case 3:
                reply.fileDiff.path = request.path.decomposedStringWithCanonicalMapping
            case 4:
                reply.diff.files = [a3919Rename()]
            case 5:
                reply.fileDiff.path = request.path
                reply.fileDiff.text = String(repeating: "x", count: Limits.diffFileMaxBytes + 1)
            default:
                reply.fileDiff.path = request.path
                reply.fileDiff.text = "@@ -1 +1 @@\n-A\n+B\n"
            }
        default:
            Issue.record("Unexpected command for a diff")
            return nil
        }
        return reply
    }

    private struct Wire: Transport {
        let host: StepHost19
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
            case .command(let command):
                guard let answer = await host.answer(command) else { return inbound.continuation.finish() }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3919_usesExactPathsAndNeverReplaysTheRequestAfterDisconnect() async throws {
    let host = StepHost19()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let first = try await ready91(client)
    let move = a3919Rename()
    func list(_ generation: Int) async throws -> BNWorkspaceDiff {
        try await client.diffWorkspace(workspaceID: host.space, generation: generation, expectedHostID: host.host)
    }
    func read(_ generation: Int, _ old: String) async throws -> BNFileDiff {
        try await client.diffFile(workspaceID: host.space, path: move.path, oldPath: old, generation: generation, expectedHostID: host.host)
    }
    await #expect(throws: CommandError.self) { try await read(first, "../wrong") }
    await #expect(throws: ConnectionError.stopped) {
        try await client.diffWorkspace(workspaceID: host.space, generation: first, expectedHostID: BastionID.make())
    }
    await #expect(throws: ConnectionError.stopped) { try await read(first - 1, move.oldPath) }
    #expect(await host.lists.isEmpty)
    #expect(await host.reads.isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await list(first) }
    let second = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await list(first) }
    #expect(await host.lists.count == 1)
    await #expect(throws: CommandError.self) { try await list(second) }
    #expect(try await list(second).files == [move])
    do {
        _ = try await read(second, move.oldPath)
        Issue.record("Refused file was accepted")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Private"))
    }
    await #expect(throws: ConnectionError.stopped) { try await read(second, move.oldPath) }
    let third = try await ready91(client)
    #expect(await host.reads.count == 2)
    for _ in 0..<3 {
        await #expect(throws: CommandError.self) { try await read(third, move.oldPath) }
    }
    let result = try await read(third, move.oldPath)
    #expect(result.path == move.path && result.text.hasSuffix("+B\n"))
    let sent = BNDiffFile.with { $0.workspaceID = host.space; $0.path = move.path; $0.oldPath = move.oldPath }
    #expect(await host.reads == Array(repeating: sent, count: 6))
    #expect(await host.lists.map(\.workspaceID) == Array(repeating: host.space, count: 3))
}
