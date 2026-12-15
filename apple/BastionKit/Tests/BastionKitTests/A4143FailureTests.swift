import Foundation
import Testing
@testable import BastionKit

private func failed4143() -> BNChat {
    .with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.state = .idle
        $0.createdMs = 100
        $0.lastTurn = .with { $0.seq = 5; $0.status = .failed; $0.completedMs = 110 }
        $0.lastSeq = 6
        $0.activeMs = 111
        $0.failureSetAside = false
    }
}

@Test func a4143_onlyAnExplicitHostFlagOnTheEligibleTurnCounts() throws {
    var chat = failed4143()
    let fresh = try BNChat(serializedBytes: chat.serializedData())
    #expect(fresh.canSetFailureAside && !fresh.failureIsSetAside)
    chat.state = .exited
    chat.failureSetAside = true
    let acknowledged = try BNChat(serializedBytes: chat.serializedData())
    #expect(!acknowledged.canSetFailureAside && acknowledged.failureIsSetAside)
    #expect(acknowledged.recordedTurnOutcome == fresh.lastTurn)
    let invalid: [(inout BNChat) -> Void] = [
        { $0.clearFailureSetAside() }, { $0.clearLastTurn() }, { $0.lastTurn.seq = 7 },
        { $0.state = .running }, { $0.queued = 1 }, { $0.pendingApprovals = 1 },
        { $0.resetsAtMs = 120 }, { $0.continuesAtMs = 120 }, { $0.retry = .init() },
        { $0.parentChatID = BastionID.make() }, { $0.lastTurn.status = .interrupted },
        { $0.lastTurn.status = .completed }, { $0.chatID = "x" }, { $0.workspaceID = "y" }
    ]
    for original in [fresh, acknowledged] {
        for edit in invalid {
            var changed = original
            edit(&changed)
            #expect(!changed.canSetFailureAside && !changed.failureIsSetAside)
        }
    }
}

private actor FailureHost43: TransportDialer {
    let identity = BastionID.make()
    let version: UInt32
    private(set) var received: [BNCommand.OneOf_Body] = []

    init(_ version: UInt32) { self.version = version }

    func dial() -> any Transport { Link(host: self) }

    private func record(_ command: BNCommand) -> Int {
        if let body = command.body { received.append(body) }
        return received.count
    }

    private struct Link: Transport {
        let host: FailureHost43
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
                reply.welcome.protocol = host.version
                reply.welcome.hostID = host.identity
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                reply.commandResult.commandID = command.commandID
                switch await host.record(command) {
                case 1: inbound.continuation.finish(); return
                case 2: reply.commandResult.error.code = .failedPrecondition
                default: reply.commandResult.done = .init()
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a4143_failureCommandChecksHostGenerationAndNeverReplays(_ version: UInt32) async throws {
    let host = FailureHost43(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    let record = failed4143()
    await #expect(throws: ConnectionError.stopped) {
        try await client.setFailureAside(record, generation: generation, expectedHostID: BastionID.make())
    }
    var old = record
    old.clearFailureSetAside()
    let unsupported = version == 1 ? record : old
    await #expect(throws: CommandError.self) {
        try await client.setFailureAside(unsupported, generation: generation, expectedHostID: host.identity)
    }
    #expect(await host.received.isEmpty)
    if version == Limits.protocolVersion {
        await #expect(throws: ConnectionError.stopped) {
            try await client.setFailureAside(record, generation: generation, expectedHostID: host.identity)
        }
        let fresh = try await ready91(client)
        await #expect(throws: ConnectionError.stopped) {
            try await client.setFailureAside(record, generation: generation, expectedHostID: host.identity)
        }
        let request = BNCheckedChatAction.with { $0.expected = record; $0.setFailureAside = true }
        #expect(await host.received == [.checkedChatAction(request)])
        await #expect(throws: CommandError.self) {
            try await client.setFailureAside(record, generation: fresh, expectedHostID: host.identity)
        }
        let next = failed4143()
        try await client.setFailureAside(next, generation: fresh, expectedHostID: host.identity)
        let updated = BNCheckedChatAction.with { $0.expected = next; $0.setFailureAside = true }
        #expect(await host.received == [.checkedChatAction(request), .checkedChatAction(request), .checkedChatAction(updated)])
    }
    await client.stop()
}
