import Foundation
import Testing
@testable import BastionKit

private actor ShellHost11: TransportDialer {
    let host = BastionID.make()
    let shell: BNTerminalInfo = .with {
        $0.terminalID = BastionID.make()
        $0.epoch = 7
        $0.createdMs = 1
        $0.state = .running
    }

    private let supports: Bool
    private var active: AsyncStream<Data>.Continuation?
    private var handle: UInt32?
    private(set) var streams: [String] = []
    private(set) var inputs: [Data] = []
    private(set) var commands: [BNCommand.OneOf_Body] = []

    init(supports: Bool = true) { self.supports = supports }

    func dial() -> any Transport {
        let wire = Wire(host: self)
        active = wire.inbound.continuation
        return wire
    }

    func cut() { active?.finish() }

    func publish(_ epoch: UInt32) throws {
        var message = BNHostMessage()
        message.resumeReset.handle = try #require(handle)
        message.resumeReset.epoch = epoch
        message.resumeReset.terminal.cols = 80
        message.resumeReset.terminal.rows = 24
        active?.yield(try FrameCodec.encode(message))
    }

    private func sent(_ frame: Data) throws {
        var answer = BNHostMessage()
        switch try FrameCodec.decodeFromClient(frame) {
        case .input(let header, let bytes):
            #expect(header.epoch == shell.epoch)
            inputs.append(bytes)
            return
        case .message(let packet):
            switch packet.body {
            case .hello:
                answer.welcome.protocol = Limits.protocolVersion
                answer.welcome.hostID = host
                answer.welcome.features = supports ? ["terminals"] : []
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .subscribe(let sub):
                streams.append(sub.stream)
                if sub.stream == StreamName.terminal(shell.terminalID).name {
                    handle = sub.handle
                    try publish(shell.epoch)
                }
                return
            case .command(let command):
                commands.append(try #require(command.body))
                answer.commandResult.commandID = command.commandID
                answer.commandResult.terminal = shell
            default: return
            }
        }
        active?.yield(try FrameCodec.encode(answer))
    }

    private struct Wire: Transport {
        let host: ShellHost11
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws { try await host.sent(frame) }
    }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    }
}

private func watch11(_ client: Connection, _ host: ShellHost11, _ visit: UUID) async throws {
    let generation = try #require(await client.chatActionGeneration)
    let reply = try await client.openMachineTerminal(generation: generation, expectedHostID: host.host)
    try await client.watchMachineTerminal(reply, generation: generation, expectedHostID: host.host, visit: visit)
    for await event in client.events {
        if case .terminalCatchingUp(reply.terminalID, false) = event { return }
    }
    Issue.record("The selected terminal did not arrive.")
}

@Test func a3711_onlyTheVisitingScreenCanSendOrFitAndAResetEndsIt() async throws {
    let host = ShellHost11()
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let id = host.shell.terminalID
    let visit = UUID()
    let other = UUID()
    await #expect(throws: ConnectionError.stopped) {
        try await client.openMachineTerminal(generation: generation, expectedHostID: BastionID.make())
    }
    #expect(await host.commands.isEmpty)
    try await watch11(client, host, visit)
    await #expect(throws: ConnectionError.stopped) {
        try await client.watchMachineTerminal(host.shell, generation: generation, expectedHostID: host.host, visit: other)
    }
    await client.unwatchMachineTerminal(id, visit: other)
    await client.unwatchTerminal(id)
    await client.sendInput(Data([1]), to: id)
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendMachineTerminalInput(Data([2]), to: id, visit: other)
    }
    let size = BNResizeTerminal.with { $0.terminalID = id; $0.cols = 80; $0.rows = 24 }
    await #expect(throws: ConnectionError.stopped) {
        try await client.resizeMachineTerminal(size, visit: other)
    }
    try await client.sendMachineTerminalInput(Data([3]), to: id, visit: visit)
    try await client.resizeMachineTerminal(size, visit: visit)
    #expect(await host.commands == [.openTerminal(BNOpenTerminal()), .resizeTerminal(size)])
    #expect(await host.inputs == [Data([3])])
    try await host.publish(host.shell.epoch + 1)
    for await event in client.events {
        if case .terminalStreamFailed(let target, .staleEpoch, _) = event {
            #expect(target == id)
            break
        }
        if case .terminalReset = event { Issue.record("A new process replaced the visit"); break }
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendMachineTerminalInput(Data([4]), to: id, visit: visit)
    }
}

@Test func a3711_machineWatchDoesNotReconnectAndOrdinaryWatchStillFollows() async throws {
    let host = ShellHost11()
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    let visit = UUID()
    let ordinary = BastionID.make()
    await client.watchTerminal(ordinary)
    try await watch11(client, host, visit)
    await host.cut()
    let fresh = try await ready91(client)
    #expect(fresh != generation)
    await #expect(throws: ConnectionError.stopped) {
        try await client.sendMachineTerminalInput(Data([1]), to: host.shell.terminalID, visit: visit)
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.watchMachineTerminal(host.shell, generation: generation, expectedHostID: host.host, visit: visit)
    }
    // A reply fences any subscriptions sent on the second welcome.
    _ = try await client.openMachineTerminal(generation: fresh, expectedHostID: host.host)
    let streams = await host.streams
    #expect(streams.count { $0 == StreamName.terminal(ordinary).name } == 2)
    #expect(streams.count { $0 == StreamName.terminal(host.shell.terminalID).name } == 1)
    #expect(await host.inputs.isEmpty)
}

@Test func a3711_missingTerminalCapabilityRefusesBeforeOpen() async throws {
    let host = ShellHost11(supports: false)
    let client = host.client()
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: CommandError.self) {
        try await client.openMachineTerminal(generation: generation, expectedHostID: host.host)
    }
    #expect(await host.commands.isEmpty)
}
