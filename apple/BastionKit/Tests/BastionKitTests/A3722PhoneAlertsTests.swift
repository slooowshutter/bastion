import Foundation
import Testing
@testable import BastionKit

private actor AlertHost22: TransportDialer {
    let id = BastionID.make()
    let revision = BastionID.make()
    let version: UInt32
    private(set) var changes: [BNChangePhoneAlerts] = []
    private(set) var reads = 0

    init(version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult? {
        var result = BNCommandResult()
        result.commandID = command.commandID
        switch command.body {
        case .readPhoneAlerts:
            reads += 1
            switch reads {
            case 1: result.phoneAlerts = BNPhoneAlerts()
            case 2: result.phoneAlerts.muteFailed = true
            case 3: result.phoneAlerts.revision = "invalid"
            case 4: result.done = BNDone()
            case 5:
                result.error.code = .invalidArgument
                result.error.message = "unsafe host detail"
            default:
                result.phoneAlerts.revision = revision
                result.phoneAlerts.muteFinished = true
            }
        case .changePhoneAlerts(let change):
            changes.append(change)
            switch changes.count {
            case 1: result.done = BNDone()
            case 2: result.phoneAlerts.revision = revision
            case 3:
                result.error.code = .failedPrecondition
                result.error.message = "unsafe host detail"
            case 4: return nil
            default: Issue.record("Replayed an alert change")
            }
        default:
            Issue.record("Unexpected command")
            return nil
        }
        return result
    }

    private struct Wire: Transport {
        let host: AlertHost22
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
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
                reply.welcome.hostID = host.id
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard let answer = await host.answer(command) else {
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult = answer
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3722_alertsUseTheCurrentPairingAndOnlyACompleteRevision(_ version: UInt32) async throws {
    let host = AlertHost22(version: version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    var change = BNChangePhoneAlerts()
    change.muteFinished = true
    change.muteFailed = false
    let read = { try await client.phoneAlerts(generation: generation, expectedHostID: host.id) }
    func save(_ value: BNChangePhoneAlerts) async throws {
        try await client.changePhoneAlerts(value, generation: generation, expectedHostID: host.id)
    }
    await #expect(throws: CommandError.self) { try await save(change) }
    change.muteNeedsYou = false
    await #expect(throws: ConnectionError.stopped) {
        try await client.changePhoneAlerts(change, generation: generation, expectedHostID: "different")
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.phoneAlerts(generation: generation - 1, expectedHostID: host.id)
    }
    if version == 1 {
        await #expect(throws: CommandError.self) { try await read() }
        await #expect(throws: CommandError.self) { try await save(change) }
    }
    #expect(await host.reads == 0)
    #expect(await host.changes.isEmpty)
    guard version == Limits.protocolVersion else { return }
    #expect(try await read() == BNPhoneAlerts())
    try await save(change)
    #expect(await host.changes == [change])
    for _ in 0..<3 {
        await #expect(throws: CommandError.self) { try await read() }
    }
    await #expect(throws: CommandError(code: .invalidArgument,
        message: "This Mac couldn’t read the alert settings. Check the pairing and Mac version.")) { try await read() }
    let saved = try await read()
    #expect(saved.revision == host.revision && saved.muteFinished && !saved.muteFailed)
    change.expectedRevision = "invalid"
    await #expect(throws: CommandError.self) { try await save(change) }
    #expect(await host.changes.count == 1)
    change.expectedRevision = saved.revision
    change.muteFinished = false
    await #expect(throws: CommandError.self) { try await save(change) }
    await #expect(throws: CommandError(code: .failedPrecondition,
        message: "Check the current alert settings on this Mac before trying again.")) { try await save(change) }
    await #expect(throws: ConnectionError.stopped) { try await save(change) }
    let fresh = try await ready91(client)
    #expect(fresh != generation)
    await #expect(throws: ConnectionError.stopped) { try await save(change) }
    #expect(try await client.phoneAlerts(generation: fresh, expectedHostID: host.id) == saved)
    #expect(await host.changes.count == 4)
}
