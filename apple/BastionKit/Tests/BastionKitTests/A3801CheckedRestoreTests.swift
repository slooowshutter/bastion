import Foundation
import Testing
@testable import BastionKit

private actor ArchiveMac81: TransportDialer {
    let owner = BastionID.make()
    let archive = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.name = "Review"
        $0.branch = "work/review"
        $0.state = .archived
        $0.createdMs = 100
        $0.archivedMs = 200
    }
    private(set) var restored: [String] = []
    func dial() -> any Transport { Wire(host: self) }

    func reply(_ command: BNCommand) -> BNCommandResult? {
        guard case .restoreWorkspace(let request) = command.body else {
            Issue.record("Unexpected command")
            return nil
        }
        restored.append(request.workspaceID)
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        var workspace = archive
        workspace.state = .ready
        workspace.archivedMs = 0
        switch restored.count {
        case 1: workspace.projectID = BastionID.make()
        case 2: workspace.workspaceID = BastionID.make()
        case 3: workspace.createdMs += 1
        case 4: workspace.branch += "-other"
        case 5: workspace.archivedMs = archive.archivedMs
        case 6: workspace.state = .restoring
        case 7: reply.done = BNDone(); return reply
        case 8:
            reply.error.code = .failedPrecondition
            reply.error.message = "Internal diagnostic"
            return reply
        case 9: return nil
        default: break
        }
        reply.workspace = workspace
        return reply
    }

    private struct Wire: Transport {
        let host: ArchiveMac81
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = host.owner
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await host.reply(command) else { inbound.continuation.finish(); return }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3801_onlyTheChosenMacAndTheArchivedWorkspaceCanConfirmARestore() async throws {
    let host = ArchiveMac81()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let target = host.archive
    let owner = host.owner
    func restore(_ expected: BNWorkspace) async throws -> BNWorkspace {
        try await client.restoreWorkspace(expected, generation: generation, expectedHostID: owner)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.restoreWorkspace(target, generation: generation, expectedHostID: BastionID.make())
    }
    for state: BNWorkspaceState in [.ready, .archiving, .restoring, .failed, .moved] {
        var changed = target
        changed.state = state
        let invalid = changed
        await #expect(throws: CommandError.self) { try await restore(invalid) }
    }
    var expired = target
    expired.archivedMs = 0
    let invalid = expired
    await #expect(throws: CommandError.self) { try await restore(invalid) }
    #expect(await host.restored.isEmpty)
    for _ in 1...7 {
        await #expect(throws: CommandError.self) { try await restore(target) }
    }
    do {
        _ = try await restore(target)
        Issue.record("A refusal must not report success")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Internal diagnostic"))
    }
    await #expect(throws: ConnectionError.stopped) { try await restore(target) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await restore(target) }
    #expect(await host.restored.count == 9)
    var retry = target
    retry.state = .restoring
    retry.error.message = "Try again"
    let result = try await client.restoreWorkspace(retry, generation: next, expectedHostID: owner)
    #expect(result.workspaceID == target.workspaceID && result.state == .ready)
    #expect(await host.restored == Array(repeating: target.workspaceID, count: 10))
}
