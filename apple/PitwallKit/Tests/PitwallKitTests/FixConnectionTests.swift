import Foundation
import Testing

@testable import PitwallKit

// Fix wave, brief "kit", item 1: the commands that wait in `Connection.run`.
// The engine queues at most `Limits.commandsWaitingMax` commands of one
// connection and closes it at one more; a burst after a reconnect must never
// pass that, and a caller that is cancelled leaves nothing behind.

/// A host that is down until the test brings it up. Up, it says `welcome`
/// to each `hello` and keeps the ID of each command it gets; it answers
/// them only while `answers` is true.
private actor FixHost {
    private var up = false
    private var answers = false
    private var links = 0
    private var queues: [Int: [Data?]] = [:]
    private var waiters: [Int: CheckedContinuation<Data?, Never>] = [:]
    /// The command IDs that each connection got, in order.
    private(set) var commands: [Int: [String]] = [:]

    var dials: Int { links }
    var allCommands: [String] { commands.keys.sorted().flatMap { commands[$0] ?? [] } }

    func set(up: Bool, answers: Bool) {
        self.up = up
        self.answers = answers
    }

    func accept() throws -> Int {
        guard up else { throw TransportError.notConnected("the host is down") }
        links += 1
        queues[links] = []
        return links
    }

    func next(_ link: Int) async -> Data? {
        if let first = queues[link]?.first {
            queues[link]?.removeFirst()
            return first
        }
        return await withCheckedContinuation { waiters[link] = $0 }
    }

    func close(_ link: Int) { push(link, nil) }

    /// Closes every connection, as a host that restarts.
    func cutAll() { for link in queues.keys.sorted() { push(link, nil) } }

    /// The command IDs of the connection `link`.
    func commandIDs(of link: Int) -> [String] { commands[link] ?? [] }

    func received(_ link: Int, _ frame: Data) {
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var answer = PWHostMessage()
        switch message.body {
        case .hello:
            answer.welcome.hostName = "Fix"
            answer.welcome.protocol = 1
        case .ping(let ping):
            answer.pong.nonce = ping.nonce
        case .command(let command):
            commands[link, default: []].append(command.commandID)
            guard answers else { return }
            answer.commandResult.commandID = command.commandID
            answer.commandResult.done = PWDone()
        default:
            return
        }
        if let frame = try? FrameCodec.encode(answer) { push(link, frame) }
    }

    private func push(_ link: Int, _ frame: Data?) {
        if let waiter = waiters.removeValue(forKey: link) {
            waiter.resume(returning: frame)
        } else {
            queues[link]?.append(frame)
        }
    }
}

private struct FixTransport: Transport {
    let host: FixHost
    let link: Int

    func send(_ frame: Data) async throws { await host.received(link, frame) }
    func receive() async throws -> Data? { await host.next(link) }
    func close() async { await host.close(link) }
}

private struct FixDialer: TransportDialer {
    let host: FixHost
    var endpoint: URL? { nil }

    func dial() async throws -> any Transport {
        FixTransport(host: host, link: try await host.accept())
    }
}

/// What the callers of `run` got, by kind.
private actor Outcomes {
    private(set) var done = 0
    private(set) var full = 0
    private(set) var cancelled = 0
    private(set) var other: [String] = []

    func take(_ result: Result<PWCommandResult, any Error>) {
        switch result {
        case .success: done += 1
        case .failure(let error as ConnectionError) where error == .tooManyCommands: full += 1
        case .failure(is CancellationError): cancelled += 1
        case .failure(let error): other.append("\(error)")
        }
    }
}

/// A wait before each new try, so that a host that is down is not dialed in a loop.
private let timing = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0, 0.05])

private func connection(_ host: FixHost) -> Connection {
    Connection(dialer: FixDialer(host: host), credentials: Credentials(deviceID: PitwallID.make(), token: "t", build: "b"), timing: timing)
}

/// Runs `listModels` in a task of its own, and records what it got.
private func call(_ connection: Connection, into outcomes: Outcomes) -> Task<Void, Never> {
    Task {
        do {
            await outcomes.take(.success(try await connection.run(.listModels(PWListModels()))))
        } catch {
            await outcomes.take(.failure(error))
        }
    }
}

private func eventually(_ what: String, seconds: Double = 20, _ condition: @Sendable () async -> Bool) async {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("not in \(seconds) seconds: \(what)")
}

@Test func fix_commandsMadeOfflineNeverPassTheQueueOfTheEngine() async {
    let host = FixHost()
    let connection = connection(host)
    let outcomes = Outcomes()
    await connection.start()
    // 300 commands while the host is down: each reopen of a chat screen adds one.
    let calls = (0..<300).map { _ in call(connection, into: outcomes) }
    await eventually("the cap holds the rest") { await outcomes.full == 300 - Limits.commandsWaitingMax }
    #expect(await connection.waitingCommands == Limits.commandsWaitingMax)

    await host.set(up: true, answers: true)
    for call in calls { await call.value }
    #expect(await outcomes.done == Limits.commandsWaitingMax)
    #expect(await outcomes.full == 300 - Limits.commandsWaitingMax)
    #expect(await outcomes.other.isEmpty)
    #expect(await host.allCommands.count == Limits.commandsWaitingMax, "the burst after the connect stays under the queue of the engine")
    #expect(await host.dials == 1, "one connection: the host never had a reason to close it")
    #expect(await connection.waitingCommands == 0)
    await connection.stop()
}

@Test func fix_aCancelledCommandIsGoneAndNeverSent() async {
    let host = FixHost()
    let connection = connection(host)
    let outcomes = Outcomes()
    await connection.start()
    let calls = (0..<10).map { _ in call(connection, into: outcomes) }
    await eventually("ten commands wait") { await connection.waitingCommands == 10 }
    for call in calls { call.cancel() }
    await eventually("each caller is told") { await outcomes.cancelled == 10 }
    #expect(await connection.waitingCommands == 0, "no cancelled command stays")

    // The host comes back: a new command goes and is answered, and none of the cancelled ones went.
    await host.set(up: true, answers: true)
    let last = call(connection, into: outcomes)
    await last.value
    #expect(await outcomes.done == 1)
    #expect(await host.allCommands.count == 1, "only the command made after the cancel reached the host")
    await connection.stop()
}

@Test func fix_aCommandCancelledAfterItWentIsNotSentAgain() async {
    let host = FixHost()
    await host.set(up: true, answers: false)
    let connection = connection(host)
    let outcomes = Outcomes()
    await connection.start()
    let sent = call(connection, into: outcomes)
    await eventually("the host got it") { await host.allCommands.count == 1 }
    sent.cancel()
    await eventually("the caller is told") { await outcomes.cancelled == 1 }
    #expect(await connection.waitingCommands == 0)

    // The connection drops: the next one does not send the cancelled command again.
    await host.set(up: true, answers: true)
    await host.cutAll()
    await eventually("a second connection") { await host.dials == 2 }
    await call(connection, into: outcomes).value
    #expect(await host.commandIDs(of: 2).count == 1, "only the new command went on the second connection")
    await connection.stop()
}
