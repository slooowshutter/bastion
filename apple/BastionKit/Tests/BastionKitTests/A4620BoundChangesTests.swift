import Foundation
import Testing

@testable import BastionKit

private actor ChangesHost20: TransportDialer {
    let host = BastionID.make()
    let version: UInt32
    private(set) var lists = [BNDiffWorkspace]()
    private(set) var files = [BNDiffFile]()

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        // Interrupt the first list and the first file. An automatic retry would
        // succeed on the next connection and incorrectly expose its contents.
        switch command.body {
        case .diffWorkspace(let request):
            lists.append(request)
            guard lists.count > 1 else { return nil }
            reply.diff.cut = true
            reply.diff.files = [.with { $0.path = "café"; $0.oldPath = "old"; $0.status = .renamed }]
        case .diffFile(let request):
            files.append(request)
            guard files.count > 1 else { return nil }
            reply.fileDiff.path = files.count == 2 ? request.path.decomposedStringWithCanonicalMapping : request.path
            reply.fileDiff.cut = true
        default:
            Issue.record("Unexpected Changes command")
            return nil
        }
        return reply
    }

    private struct Wire: Transport {
        let host: ChangesHost20
        let input = AsyncStream<Data>.makeStream()

        func receive() async -> Data? {
            var messages = input.stream.makeAsyncIterator()
            return await messages.next()
        }

        func close() async { input.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = host.version
                reply.welcome.hostID = host.host
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let result = await host.answer(command) else { return input.continuation.finish() }
                reply.commandResult = result
            default: return
            }
            input.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4620_ordinaryChangesAllowPartialResultsAndDoNotFollowAReconnect(_ version: UInt32) async throws {
    let host = ChangesHost20(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let space = "workspace"
    func list(_ generation: Int) async throws -> BNCommandResult.OneOf_Result {
        try await client.readChanges(workspaceID: space, generation: generation, expectedHostID: host.host)
    }
    func file(_ generation: Int, _ old: String = "old") async throws -> BNCommandResult.OneOf_Result {
        try await client.readChanges(workspaceID: space, path: "café", oldPath: old, generation: generation, expectedHostID: host.host)
    }
    let first = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.readChanges(workspaceID: space, generation: first, expectedHostID: BastionID.make())
    }
    await #expect(throws: CommandError.self) { try await file(first, "../old") }
    #expect(await host.lists.isEmpty)
    #expect(await host.files.isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await list(first) }
    let second = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await list(first) }
    #expect(await host.lists.count == 1)
    guard case .diff(let diff) = try await list(second) else {
        Issue.record("Missing partial list")
        return
    }
    #expect(diff.cut && diff.files.first?.oldPath == "old")
    #expect(throws: CommandError.self) { try diff.checkForStep() }
    await #expect(throws: ConnectionError.stopped) { try await file(second) }
    let third = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await file(second) }
    #expect(await host.files.count == 1)
    await #expect(throws: CommandError.self) { try await file(third) }
    guard case .fileDiff(let partial) = try await file(third) else {
        Issue.record("Missing partial file")
        return
    }
    #expect(partial.cut && partial.path == "café")
    #expect(await host.lists.map(\.workspaceID) == [space, space])
    let expected = BNDiffFile.with { $0.workspaceID = space; $0.path = "café"; $0.oldPath = "old" }
    #expect(await host.files == Array(repeating: expected, count: 3))
}
