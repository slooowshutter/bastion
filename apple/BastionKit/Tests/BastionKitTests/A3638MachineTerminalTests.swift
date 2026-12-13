import Foundation
import Testing
@testable import BastionKit

private actor A3638Host: TransportDialer {
    let answers: [BNCommandResult.OneOf_Result?]
    private(set) var received: [BNCommand] = []

    init(_ answers: [BNCommandResult.OneOf_Result?]) { self.answers = answers }
    func dial() -> any Transport { Wire(host: self) }

    private func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        received.append(command)
        return answers.indices.contains(received.count - 1) ? answers[received.count - 1] : .done(BNDone())
    }

    private struct Wire: Transport {
        let host: A3638Host
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard let result = await host.answer(command) else { inbound.continuation.finish(); return }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.result = result
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }

    nonisolated func client() -> Connection {
        Connection(dialer: self, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    }
}

private func a3638Terminal() -> BNTerminalInfo {
    .with { $0.terminalID = BastionID.make(); $0.state = .running; $0.createdMs = 1 }
}

@Test func a3638_machineShellUsesOnlyDefaultsAndCannotReplayAcrossConnections() async throws {
    let info = a3638Terminal()
    let host = A3638Host([nil, .terminal(info)])
    let client = host.client()
    await #expect(throws: ConnectionError.stopped) { try await client.openMachineTerminal(generation: 0) }
    await client.start()
    let first = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await client.openMachineTerminal(generation: first) }
    let fresh = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await client.openMachineTerminal(generation: first) }
    let opened = try await client.openMachineTerminal(generation: fresh)
    #expect(opened == info)
    let commands = await host.received
    #expect(commands.map(\.body) == [.openTerminal(BNOpenTerminal()), .openTerminal(BNOpenTerminal())])
    #expect(Set(commands.map(\.commandID)).count == 2)
    #expect(await client.waitingCommands == 0)
    await client.stop()
}

@Test func a3638_aRefusalOrUnrelatedTerminalCannotBeTreatedAsAnOpenedShell() async throws {
    let changes: [(inout BNTerminalInfo) -> Void] = [
        { $0.terminalID = "" }, { $0.workspaceID = "other" }, { $0.name = "Setup" },
        { $0.folder = "other" }, { $0.state = .exited }, { $0.restarts = 1 }, { $0.createdMs = 0 }
    ]
    var replies: [BNCommandResult.OneOf_Result?] = [.error(.with { $0.code = .spawnFailed }), .done(BNDone())]
    for change in changes {
        var info = a3638Terminal()
        change(&info)
        replies.append(.terminal(info))
    }
    let host = A3638Host(replies)
    let client = host.client()
    await client.start()
    let generation = try await ready91(client)
    for index in replies.indices {
        do {
            _ = try await client.openMachineTerminal(generation: generation)
            Issue.record("An unrelated shell was accepted")
        } catch let error as CommandError {
            #expect(error.code == (index == 0 ? .spawnFailed : .internal))
        }
    }
    await client.stop()
}
