import Foundation
import Testing

@testable import BastionKit

// swift-BastionKit-03-B1: a HostMessage that has no known arm (a newer host)
// is dropped inside `Connection`; it does not close the connection
// (CONTRACTS-7.md 2.5 and 2.6 rule 6).

/// A host that says `welcome`, then sends a message frame with no body, and answers commands.
private actor BugHost {
    private(set) var dials = 0
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?

    func accept() {
        dials += 1
        queue = []
    }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func received(_ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var answer = BNHostMessage()
        switch message.body {
        case .hello:
            answer.welcome.hostName = "Bug"
            answer.welcome.protocol = 1
            if let welcome = try? FrameCodec.encode(answer) { push(welcome) }
            // An unknown arm of a newer host: no field of this schema is set.
            push(Data([FrameCodec.kindMessage]))
            return
        case .command(let command):
            answer.commandResult.commandID = command.commandID
            answer.commandResult.done = BNDone()
        default:
            return
        }
        if let frame = try? FrameCodec.encode(answer) { push(frame) }
    }
}

private struct BugTransport: Transport {
    let host: BugHost

    func send(_ frame: Data) async throws { await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.push(nil) }
}

private struct BugDialer: TransportDialer {
    let host: BugHost
    var endpoint: URL? { nil }

    func dial() async throws -> any Transport {
        await host.accept()
        return BugTransport(host: host)
    }
}

@Test func bug_aHostMessageWithNoKnownArmIsDroppedAndTheConnectionStays() async throws {
    let host = BugHost()
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.05])
    let connection = Connection(dialer: BugDialer(host: host), credentials: Credentials(deviceID: BastionID.make(), token: "t", build: "b"), timing: timing)
    await connection.start()
    _ = try await connection.run(.listModels(BNListModels()))
    try await Task.sleep(for: .milliseconds(200))
    #expect(await host.dials == 1, "the unknown arm must not close the connection")
    await connection.stop()
}
