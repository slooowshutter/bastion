import Foundation
import Testing
@testable import BastionKit

@Test(arguments: [false, true])
func a4634_onlyKnownMachineReportsOnTheRequestedVisitReachTheCaller(facts: Bool) async throws {
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }

    let host = BastionID.make()
    let id = BastionID.make()
    let start = try [
        send(.hello(.with { $0.protocol = Limits.protocolVersion })),
        receive(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = host })),
        send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    ]
    let request: BNCommand.OneOf_Body = facts ? .readMachineFacts(.init()) : .readMachineLoad(.init())
    let command = try send(.command(.with { $0.commandID = id; $0.body = request }))
    let answer = BNCommandResult.with {
        $0.commandID = id
        if facts {
            $0.machineFacts.measuredMs = 1
            $0.machineFacts.batteryPercent = 0
        } else {
            $0.machineLoad.measuredMs = 1
            $0.machineLoad.samples = [.with { $0.atMs = 1; $0.processes = 1; $0.memoryPercent = 0 }]
        }
    }
    let opaque = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    var envelope = answer
    envelope.unknownFields = opaque
    var payload = answer
    if facts { payload.machineFacts.unknownFields = opaque } else { payload.machineLoad.unknownFields = opaque }
    var malformed = [envelope, payload]
    if !facts {
        var sample = answer
        sample.machineLoad.samples[0].unknownFields = opaque
        malformed.append(sample)
    }

    // The first connection drops mid-read. Leave the final read pending on its replacement.
    var next = start
    for result in malformed + [answer] {
        next += [command, try receive(.commandResult(result))]
    }
    let wire = ReplayDialer(connections: [start + [command], next + [command, command]])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    @Sendable func read(_ generation: Int) async throws {
        if facts {
            let result = try await client.machineFacts(generation: generation, expectedHostID: host)
            #expect(result.onBattery == nil && result.power == "0% charge" && result.hardware == nil)
        } else {
            let result = try await client.machineLoad(generation: generation, expectedHostID: host)
            let total = try #require(result.window(.hour)?.total)
            #expect(total.processor == nil && total.memory == 0 && total.last?.hasAgents == false)
        }
    }
    func sent() async throws -> [BNCommand] {
        try await wire.clientFramesByConnection().joined().compactMap {
            guard case .message(let packet) = try FrameCodec.decodeFromClient($0),
                  case .command(let request) = packet.body else { return nil }
            return request
        }
    }
    let old = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await read(old) }
    let current = try await ready91(client)
    #expect(current != old)
    await #expect(throws: ConnectionError.stopped) { try await read(old) }

    // Cancellation must win even over a stale-generation error, before any request is sent.
    let gate = AsyncStream<Void>.makeStream()
    let cancelled = Task {
        for await _ in gate.stream {}
        try await read(old)
    }
    cancelled.cancel()
    gate.continuation.finish()
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try await sent().count == 1)
    for _ in malformed {
        await #expect(throws: Connection.otherKind) { try await read(current) }
    }
    try await read(current)
    let pending = Task { try await read(current) }
    let expected = malformed.count + 3
    let deadline = ContinuousClock.now.advanced(by: .seconds(Limits.engineStopWait))
    while try await sent().count < expected && .now < deadline { await Task.yield() }
    pending.cancel()
    await #expect(throws: CancellationError.self) { try await pending.value }
    let commands = try await sent()
    #expect(commands.count == expected && Set(commands.map(\.commandID)).count == expected)
    #expect(commands.allSatisfy { $0.body == request })
    #expect(await wire.allMismatches().isEmpty)
}
