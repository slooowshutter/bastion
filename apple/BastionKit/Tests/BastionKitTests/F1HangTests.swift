import Foundation
import Network
import Testing
import os

@testable import BastionKit

// Card F1: the BastionKit test run that never ended. The hung test was
// `a33a_aTakenPortGivesTheNextFreeOne`, at `try await client.send(...)`.
// Under load, with the A33a tests side by side, the connect of its TCP client
// to the forward failed with EADDRINUSE: the local port that the kernel gave
// the client clashed with a socket of another test on 127.0.0.1. An
// `NWConnection` whose connect fails goes to `.waiting` and stays there (no
// network change comes on loopback), and a send with `.contentProcessed` on a
// waiting connection is never answered. The `.timeLimit` of the test cancels
// its task, but a continuation does not hear a cancel: the run waited for ever.

/// A plain TCP client of a forward, shared by the tests of A33a and F1.
/// It answers when its connect has ended, one way or the other, and a
/// connect that failed never leaves a send or a receive waiting: the
/// connection is cancelled, so every send ends with an error and every
/// receive with `nil`.
///
/// A connect that failed with EADDRINUSE is made again, a few times, from a
/// local port that a plain `bind` picks. The kernel picked the same local
/// port for every new connection to the same address (seen under load:
/// five tries, five times EADDRINUSE from one port), and `restart()` keeps
/// it too. The clash is most likely with a connection of another test that
/// has the same two ports: the forward listens on a port that is also the
/// local port of a live connection, which `NWListener` allows.
final class ForwardTestClient: Sendable {
    let connection: NWConnection

    /// How many connections one client tries when the local port clashes.
    private static let connectsMax = 5
    /// How long a connect may take before the client gives up on it.
    private static let connectWait: TimeInterval = 10

    convenience init(port: UInt16) async throws {
        try await self.init(port: port, localPort: nil)
    }

    /// `localPort`: the local port of the first connect, so that a test can
    /// force the clash. `nil`: the kernel picks it.
    init(port: UInt16, localPort: UInt16?) async throws {
        let remote = try #require(NWEndpoint.Port(rawValue: port))
        let first = NWParameters.tcp
        if let localPort {
            first.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: localPort)))
        }
        var connection = NWConnection(host: "127.0.0.1", port: remote, using: first)
        for attempt in 1...Self.connectsMax {
            let state = await Self.connect(connection)
            guard case .waiting(let error) = state, error == .posix(.EADDRINUSE), attempt < Self.connectsMax else { break }
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: try f1_freePort())))
            connection = NWConnection(host: "127.0.0.1", port: remote, using: parameters)
        }
        self.connection = connection
    }

    /// Starts a connection and answers with its first state that ends the
    /// connect: `.ready`, or `.cancelled` after a failure or `connectWait`.
    /// A connection that fails later is cancelled too. The `connectWait`
    /// timer applies to the connect only: once the connect has ended, the
    /// timer does nothing, and a ready connection lives until the test
    /// closes it.
    private static func connect(_ connection: NWConnection) async -> NWConnection.State {
        await withCheckedContinuation { (waiter: CheckedContinuation<NWConnection.State, Never>) in
            let answered = OSAllocatedUnfairLock(initialState: false)
            /// True for the first caller only. The state handler and the
            /// timer both claim, under one lock, so the timer cannot cancel
            /// a connection that is already ready.
            @Sendable func claim() -> Bool {
                answered.withLock { done in
                    defer { done = true }
                    return !done
                }
            }
            @Sendable func answer(_ state: NWConnection.State) {
                if claim() { waiter.resume(returning: state) }
            }
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .ready, .cancelled:
                    answer(state)
                case .waiting, .failed:
                    // A waiting connection holds a send for ever: end it.
                    connection?.cancel()
                    answer(state)
                default:
                    break
                }
            }
            // The connect timer. It must win the claim to act, so after
            // `.ready` it does nothing.
            DispatchQueue.global().asyncAfter(deadline: .now() + connectWait) { [weak connection] in
                guard claim() else { return }
                connection?.cancel()
                waiter.resume(returning: .cancelled)
            }
            connection.start(queue: .global())
        }
    }

    func send(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, any Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { waiter.resume(throwing: error) } else { waiter.resume() }
            })
        }
    }

    /// The next bytes. `nil`: the other side closed, or the connection failed.
    func receive() async -> Data? {
        await withCheckedContinuation { (waiter: CheckedContinuation<Data?, Never>) in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, _, _ in
                waiter.resume(returning: (data?.isEmpty ?? true) ? nil : data)
            }
        }
    }

    func receive(count: Int) async -> Data {
        var out = Data()
        while out.count < count, let more = await receive() { out.append(more) }
        return out
    }
}

/// A free port of 127.0.0.1, as the kernel picks it for a plain `bind`.
/// The socket is closed before the port is used, so another socket may take
/// the port in between: the connect then fails with EADDRINUSE, and the
/// retry of `ForwardTestClient` asks for another port.
private func f1_freePort() throws -> UInt16 {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) } }
    try #require(bound == 0)
    _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) } }
    return UInt16(bigEndian: address.sin_port)
}

/// A send on a connection that cannot connect ends with an error. Nothing
/// listens on port 1 of 127.0.0.1 (the other tests use it as a dead host), so
/// the connect is refused and the connection goes to `.waiting`, as the
/// client of the hung test did after its EADDRINUSE. With the client of before
/// (no state handler) this send waited for ever. A 5 s guard cancels the
/// connection if the send has not ended, so a return of the bug fails here
/// and does not hang the run.
@Test(.timeLimit(.minutes(1))) func f1_aSendOnAConnectionThatCannotConnectEnds() async throws {
    let started = ContinuousClock.now
    let client = try await ForwardTestClient(port: 1)
    let guardTimer = Task {
        try await Task.sleep(for: .seconds(5))
        Issue.record("the send did not end in 5 s: a waiting connection holds it")
        client.connection.cancel()
    }
    await #expect(throws: (any Error).self) { try await client.send(Data("hello".utf8)) }
    guardTimer.cancel()
    #expect(ContinuousClock.now - started < .seconds(5))
    #expect(await client.receive() == nil)
}

/// A plain TCP host on 127.0.0.1 that sends every byte back.
private final class F1EchoHost: Sendable {
    let listener: NWListener
    /// The accepted connections, held so that they live as long as the host.
    private let peers = OSAllocatedUnfairLock<[NWConnection]>(initialState: [])

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let peers = self.peers
        listener.newConnectionHandler = { peer in
            peers.withLock { $0.append(peer) }
            peer.start(queue: .global())
            F1EchoHost.echo(peer)
        }
        listener.start(queue: .global())
    }

    private static func echo(_ peer: NWConnection) {
        peer.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, isComplete, error in
            if let data, !data.isEmpty { peer.send(content: data, completion: .idempotent) }
            if isComplete || error != nil { peer.cancel() } else { echo(peer) }
        }
    }

    /// The port, once the listener has one (at most 5 s).
    func port() async throws -> UInt16 {
        for _ in 0..<500 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        let port = listener.port?.rawValue ?? 0
        try #require(port != 0, "the echo host has no port after 5 s")
        return port
    }

    func close() {
        listener.cancel()
        for peer in peers.withLock({ $0 }) { peer.cancel() }
    }
}

/// The local port of a connection that is ready.
private func f1_localPort(_ connection: NWConnection) -> UInt16? {
    guard case .hostPort(_, let port) = connection.currentPath?.localEndpoint else { return nil }
    return port.rawValue
}

/// The connect timer of `ForwardTestClient` ends with the connect. Before
/// this, it cancelled every connection 10 s after its start, ready or not,
/// so a test that a forward closes a connection passed without the forward.
@Test(.timeLimit(.minutes(1))) func f1_aReadyConnectionStillSendsAndReceivesAfter12s() async throws {
    let host = try F1EchoHost()
    defer { host.close() }
    let client = try await ForwardTestClient(port: try await host.port())
    try #require(client.connection.state == .ready)
    try await Task.sleep(for: .seconds(12))
    #expect(client.connection.state == .ready, "the connection lives past the connect timer")
    try await client.send(Data("still here".utf8))
    #expect(await client.receive(count: 10) == Data("still here".utf8))
    client.connection.cancel()
}

/// The clash of the hung run, forced: a second connection from the same
/// local port to the same host port has the same four values as a live one,
/// so its connect fails with EADDRINUSE. The client tries again from another
/// local port and ends ready.
@Test(.timeLimit(.minutes(1))) func f1_aTakenLocalPortGivesAnotherOne() async throws {
    let host = try F1EchoHost()
    defer { host.close() }
    let hostPort = try await host.port()
    let local = try f1_freePort()

    let first = try await ForwardTestClient(port: hostPort, localPort: local)
    try #require(first.connection.state == .ready)
    try #require(f1_localPort(first.connection) == local, "the first connection uses the forced local port")

    let second = try await ForwardTestClient(port: hostPort, localPort: local)
    #expect(second.connection.state == .ready, "the clash is retried, not left waiting")
    let secondLocal = try #require(f1_localPort(second.connection))
    #expect(secondLocal != local)
    try await second.send(Data("ok".utf8))
    #expect(await second.receive(count: 2) == Data("ok".utf8))
    first.connection.cancel()
    second.connection.cancel()
}
