import Foundation
import Testing

@testable import BastionKit

// Review finding 6 (13 Nov): a command whose frame is above the limit waited
// until the connection stopped. Nothing had left, so no result could come.

/// A host in memory that answers `hello`, the pings and each command, and
/// keeps the commands of each connection in the order of their arrival.
private actor CommandHost {
    private struct Link {
        /// Frames that the client did not read yet. `nil` is the end.
        var queue: [Data?] = []
        var waiter: CheckedContinuation<Data?, Never>?
        var open = true
    }

    private var links: [Int: Link] = [:]
    private var lastLink = 0
    private(set) var commands: [Int: [BNCommand]] = [:]

    func accept() -> Int {
        lastLink += 1
        links[lastLink] = Link()
        return lastLink
    }

    func next(_ link: Int) async -> Data? {
        if links[link]?.queue.isEmpty == false { return links[link]?.queue.removeFirst() ?? nil }
        guard links[link]?.open == true else { return nil }
        return await withCheckedContinuation { links[link]?.waiter = $0 }
    }

    /// Cuts a connection: the client reads the end, and its sends fail.
    func cut(_ link: Int) {
        guard links[link]?.open == true else { return }
        links[link]?.open = false
        push(link, nil)
    }

    func received(_ link: Int, _ frame: Data) throws {
        guard links[link]?.open == true else { throw TransportError.notConnected("cut") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var answer = BNHostMessage()
        switch message.body {
        case .hello:
            answer.welcome.hostName = "Command Host"
            answer.welcome.protocol = Limits.protocolVersion
        case .ping(let ping):
            answer.pong.nonce = ping.nonce
        case .command(let command):
            commands[link, default: []].append(command)
            answer.commandResult.commandID = command.commandID
            answer.commandResult.done = BNDone()
        default:
            return
        }
        if let frame = try? FrameCodec.encode(answer) { push(link, frame) }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = links[link]?.waiter {
            links[link]?.waiter = nil
            waiter.resume(returning: frame)
        } else {
            links[link]?.queue.append(frame)
        }
    }
}

private struct CommandTransport: Transport {
    let host: CommandHost
    let link: Int

    func send(_ frame: Data) async throws { try await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.cut(link) }
}

private struct CommandDialer: TransportDialer {
    let host: CommandHost

    func dial() async throws -> any Transport {
        CommandTransport(host: host, link: await host.accept())
    }
}

/// `true` when `run` failed with `tooLarge` of the message frame limit. A
/// stop of the watchdog gives `stopped`: the command waited.
private func failsAsTooLarge(_ connection: Connection, _ command: BNCommand.OneOf_Body) async -> Bool {
    let watchdog = Task {
        try await Task.sleep(for: .seconds(20))
        await connection.stop()
    }
    defer { watchdog.cancel() }
    do {
        _ = try await connection.run(command)
        Issue.record("an oversized command got a result")
    } catch FrameError.tooLarge(_, let max) {
        #expect(max == Limits.maxMessageFrame)
        return true
    } catch {
        Issue.record("an oversized command failed late, with \(error): it waited for a result that could not come")
    }
    return false
}

@Test(.timeLimit(.minutes(1))) func lead_anOversizedCommandFailsAtOnceAndIsNeverSentOrReplayed() async throws {
    let host = CommandHost()
    let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])
    let connection = Connection(dialer: CommandDialer(host: host), credentials: Credentials(deviceID: BastionID.make(), token: "t", build: "b"), timing: timing)
    let events = Task { for await _ in connection.events {} }
    defer { events.cancel() }

    var write = BNWriteFile()
    write.workspaceID = "0190a1b2-0000-7000-8000-000000000001"
    write.path = "big.bin"
    write.data = Data(count: Limits.maxMessageFrame)
    let oversized = BNCommand.OneOf_Body.writeFile(write)

    // Before any connection: it does not wait for one.
    guard await failsAsTooLarge(connection, oversized) else { return }

    await connection.start()
    _ = try await connection.run(.listTerminals(BNListTerminals()))
    guard await failsAsTooLarge(connection, oversized) else { return }
    // Frames leave in order: when the next result is here, everything before it arrived.
    _ = try await connection.run(.listTerminals(BNListTerminals()))
    let first = await host.commands[1] ?? []
    #expect(first.count == 2 && first.allSatisfy { $0.body == .listTerminals(BNListTerminals()) }, "the host got: \(first.map(\.body))")

    // A new connection sends again the commands that wait. None waits.
    await host.cut(1)
    _ = try await connection.run(.listTerminals(BNListTerminals()))
    let second = await host.commands[2] ?? []
    #expect(second.count == 1 && second.allSatisfy { $0.body == .listTerminals(BNListTerminals()) }, "the host got after the reconnect: \(second.map(\.body))")

    await connection.stop()
}
