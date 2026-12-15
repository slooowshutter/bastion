import Foundation
import Testing
@testable import BastionKit

private func workspace89() -> BNWorkspace {
    .with {
        $0.workspaceID = BastionID.make()
        $0.projectID = BastionID.make()
        $0.createdMs = 7
        $0.state = .ready
    }
}

@Test func a3889_pinStateRequiresAFreshDecisionOnTheSameWorkspace() throws {
    let untouched = workspace89()
    var state = WorkState()
    var snapshot = BNHostMessage()
    snapshot.resumeReset.host.snapshot.workspaces = [untouched]
    WorkStore.reduce(&state, snapshot)
    #expect(state.workspacePinTarget(untouched) == nil)
    snapshot.resumeReset.host.snapshot.supportsWorkspacePins = true
    WorkStore.reduce(&state, snapshot)
    #expect(state.workspacePinTarget(untouched) == untouched)
    var current = untouched
    current.pin.pinned = true
    current.pin.changedMs = 9
    var update = BNHostMessage()
    update.hostEvent.workspaceUpserted = current
    WorkStore.reduce(&state, update)
    #expect(state.workspacePinTarget(untouched) == nil)
    #expect(state.workspacePinTarget(current)?.isPinned == true)
    var moved = current
    moved.groupID = BastionID.make()
    moved.title = "My workspace"
    state.workspaces = [moved]
    #expect(state.workspacePinTarget(current) == moved)
    state.workspaces.append(current)
    #expect(state.workspacePinTarget(current) == nil)
    for change in 0...6 {
        var changed = current
        switch change {
        case 0: changed.pin.changedMs = 0
        case 1: changed.createdMs += 1
        case 2: changed.pin.changedMs += 1
        case 3: changed.pin.pinned = false
        case 4: changed.archivedMs = 10
        case 5: changed.projectID = BastionID.make()
        default: changed.state = .moving
        }
        state.workspaces = [changed]
        #expect(state.workspacePinTarget(current) == nil)
    }
    current.pin.pinned = false
    current.pin.changedMs += 1
    update.hostEvent.workspaceUpserted = current
    WorkStore.reduce(&state, update)
    #expect(state.workspacePinTarget(current)?.isPinned == false)
    #expect(state.workspacePinTarget(untouched) == nil)
    snapshot.resumeReset.host.snapshot.supportsWorkspacePins = false
    WorkStore.reduce(&state, snapshot)
    #expect(state.workspacePinTarget(untouched) == nil)
}

private actor PinHost89: TransportDialer {
    let owner = BastionID.make()
    let target = workspace89()
    private(set) var changes: [BNSetWorkspacePin] = []
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        guard case .setWorkspacePin(let request) = command.body else {
            Issue.record("Unexpected command")
            return nil
        }
        changes.append(request)
        var reply = BNCommandResult()
        reply.commandID = command.commandID
        var workspace = target
        workspace.pin.pinned = request.pinned
        workspace.pin.changedMs = request.expectedChangedMs + 1
        switch changes.count {
        case 1: workspace.workspaceID = BastionID.make()
        case 2: workspace.projectID = BastionID.make()
        case 3: workspace.createdMs += 1
        case 4: workspace.pin.pinned.toggle()
        case 5: workspace.pin.changedMs = request.expectedChangedMs
        case 6: workspace.clearPin()
        case 7: workspace.state = .archived
        case 8: reply.done = BNDone(); return reply
        case 9:
            reply.error.code = .failedPrecondition
            reply.error.message = "Internal diagnostic"
            return reply
        case 10: return nil
        default: break
        }
        reply.workspace = workspace
        return reply
    }

    private struct Wire: Transport {
        let host: PinHost89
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
                guard let answer = await host.answer(command) else { inbound.continuation.finish(); return }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test func a3889_pinChecksTheConnectionAndExactReplyAndNeverReplaysOnReconnect() async throws {
    let host = PinHost89()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let target = host.target
    let owner = host.owner
    func pin(_ item: BNWorkspace) async throws -> BNWorkspace {
        try await client.setWorkspacePin(item, pinned: true, generation: generation, expectedHostID: owner)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.setWorkspacePin(target, pinned: true, generation: generation, expectedHostID: BastionID.make())
    }
    var malformed = target
    malformed.pin.pinned = true
    await #expect(throws: CommandError.self) { try await pin(malformed) }
    #expect(await host.changes.isEmpty)
    for _ in 1...8 {
        await #expect(throws: CommandError.self) { try await pin(target) }
    }
    do {
        _ = try await pin(target)
        Issue.record("A refusal must not report success")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition && !error.message.contains("Internal diagnostic"))
    }
    await #expect(throws: ConnectionError.stopped) { try await pin(target) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await pin(target) }
    #expect(await host.changes.count == 10)
    let pinned = try await client.setWorkspacePin(target, pinned: true, generation: next, expectedHostID: owner)
    #expect(pinned.isPinned)
    let cleared = try await client.setWorkspacePin(pinned, pinned: false, generation: next, expectedHostID: owner)
    #expect(!cleared.isPinned && cleared.hasPin && cleared.pin.changedMs > pinned.pin.changedMs)
    let requests = await host.changes
    #expect(requests.count == 12)
    #expect(requests.allSatisfy { $0.workspaceID == target.workspaceID && $0.createdMs == target.createdMs })
    #expect(requests.dropLast().allSatisfy { $0.expectedChangedMs == 0 && $0.pinned })
    #expect(requests.last?.expectedChangedMs == pinned.pin.changedMs && requests.last?.pinned == false)
}
