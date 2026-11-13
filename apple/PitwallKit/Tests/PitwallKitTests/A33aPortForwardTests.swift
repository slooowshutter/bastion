import Foundation
import Network
import Testing
import os

@testable import PitwallKit

// Acceptance tests of card A33a: the forward of a port. The rules are in
// the doc comments of `Forward/PortForward.swift`. The host here is a
// WebSocket listener of this test on 127.0.0.1: no engine and no tailnet.

/// What a fake host saw.
private final class HostLog: Sendable {
    struct State {
        var authorizations: [String] = []
        var origins: [String] = []
        var largestMessage = 0
        var messages = 0
        var closed = 0
    }
    let state = OSAllocatedUnfairLock(initialState: State())
}

/// A host that sends every binary message back, in upper case when it is
/// ASCII text of lower case letters.
private final class FakeHost: Sendable {
    let listener: NWListener
    let log = HostLog()

    init(echo: Bool = true) throws {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        let log = self.log
        options.setClientRequestHandler(.global()) { _, headers in
            log.state.withLock { state in
                for (name, value) in headers {
                    if name.lowercased() == "authorization" { state.authorizations.append(value) }
                    if name.lowercased() == "origin" { state.origins.append(value) }
                }
            }
            return NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { peer in
            peer.start(queue: .global())
            FakeHost.serve(peer, log: log, echo: echo)
        }
        listener.start(queue: .global())
    }

    private static func serve(_ peer: NWConnection, log: HostLog, echo: Bool) {
        peer.receiveMessage { data, context, _, error in
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if error != nil || meta?.opcode == .close || (data == nil && context == nil) {
                log.state.withLock { $0.closed += 1 }
                peer.cancel()
                return
            }
            if let data, meta?.opcode == .binary {
                log.state.withLock { state in
                    state.messages += 1
                    state.largestMessage = max(state.largestMessage, data.count)
                }
                if echo {
                    let binary = NWConnection.ContentContext(identifier: "echo", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
                    peer.send(content: Data(data.map { $0 >= 97 && $0 <= 122 ? $0 - 32 : $0 }), contentContext: binary, isComplete: true, completion: .idempotent)
                }
            }
            serve(peer, log: log, echo: echo)
        }
    }

    func url() async throws -> URL {
        for _ in 0..<500 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        return try #require(URL(string: "ws://127.0.0.1:\(listener.port?.rawValue ?? 0)\(Limits.socketPath)"))
    }

    func target(port: UInt16, workspace: String = "0190a1b2-0000-7000-8000-000000000001") async throws -> ForwardTarget {
        ForwardTarget(socketURL: try await url(), deviceID: "device-1", token: "token-2", workspaceID: workspace, port: port)
    }
}

/// A plain TCP client of the forward.
private final class Client: Sendable {
    let connection: NWConnection

    init(port: UInt16) throws {
        connection = NWConnection(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)), using: .tcp)
        connection.start(queue: .global())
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

/// A free port of 127.0.0.1, high enough to have free neighbours.
private func freePort() throws -> UInt16 {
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

private func eventually(_ what: String, seconds: Double = 20, _ check: () async -> Bool) async {
    for _ in 0..<Int(seconds * 50) {
        if await check() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("never happened: \(what)")
}

@Test(.timeLimit(.minutes(1))) func a33a_theAddressAndTheHeader() throws {
    let socket = try #require(URL(string: "ws://home-mac:41000/v1/socket"))
    let target = ForwardTarget(socketURL: socket, deviceID: "d1", token: "t2", workspaceID: "0190a1b2-0000-7000-8000-000000000001", port: 3000)
    #expect(PortForwarder.url(for: target)?.absoluteString == "ws://home-mac:41000/v1/fwd/0190a1b2-0000-7000-8000-000000000001/3000")
    #expect(PortForwarder.authorization(deviceID: "d1", token: "t2") == "Bearer d1:t2")
    var secure = target
    secure.socketURL = try #require(URL(string: "wss://user:pw@home.tail1.ts.net/v1/socket?x=1"))
    #expect(PortForwarder.url(for: secure)?.absoluteString == "wss://home.tail1.ts.net/v1/fwd/0190a1b2-0000-7000-8000-000000000001/3000")
    var bad = target
    bad.socketURL = try #require(URL(string: "http://home-mac:41000/v1/socket"))
    #expect(PortForwarder.url(for: bad) == nil)
    bad.socketURL = try #require(URL(string: "ws:///v1/socket"))
    #expect(PortForwarder.url(for: bad) == nil)
    #expect(Limits.forwardPath == "/v1/fwd" && Limits.forwardChunkBytes == 65_536 && Limits.forwardsMax == 20 && Limits.forwardConnectionsMax == 64)
}

@Test(.timeLimit(.minutes(1))) func a33a_bytesGoBothWaysWithTheTokenInTheHeader() async throws {
    let host = try FakeHost()
    let forwarder = PortForwarder()
    let port = try freePort()
    let info = try await forwarder.open(try await host.target(port: port))
    #expect(info == ForwardInfo(workspaceID: "0190a1b2-0000-7000-8000-000000000001", port: port, localPort: port))
    #expect(await forwarder.forwards == [info])

    let client = try Client(port: info.localPort)
    try await client.send(Data("get / http".utf8))
    #expect(await client.receive(count: 10) == Data("GET / HTTP".utf8))
    try await client.send(Data("again".utf8))
    #expect(await client.receive(count: 5) == Data("AGAIN".utf8))
    #expect(await forwarder.connectionCount(workspaceID: info.workspaceID, port: port) == 1)
    let seen = host.log.state.withLock { $0 }
    #expect(seen.authorizations == ["Bearer device-1:token-2"] && seen.origins.isEmpty)

    // The client ends: the host sees its WebSocket close, and the count falls.
    client.connection.cancel()
    await eventually("the host sees the close") { host.log.state.withLock { $0.closed } == 1 }
    await eventually("the connection is gone") { await forwarder.connectionCount(workspaceID: info.workspaceID, port: port) == 0 }
    await forwarder.closeAll()
    host.listener.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_aLargeBodyArrivesWholeInChunksOfTheLimit() async throws {
    let host = try FakeHost()
    let forwarder = PortForwarder()
    let info = try await forwarder.open(try await host.target(port: try freePort()))
    let client = try Client(port: info.localPort)
    // 1 MiB of digits: the echo leaves them as they are.
    let body = Data((0..<1_048_576).map { UInt8(48 + $0 % 10) })
    async let back = client.receive(count: body.count)
    try await client.send(body)
    #expect(await back == body)
    let seen = host.log.state.withLock { $0 }
    #expect(seen.largestMessage <= Limits.forwardChunkBytes && seen.messages >= 16, "\(seen.largestMessage) \(seen.messages)")
    await forwarder.closeAll()
    host.listener.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_aTakenPortGivesTheNextFreeOne() async throws {
    let host = try FakeHost()
    let forwarder = PortForwarder()
    let port = try freePort()
    // Something of this Mac listens on the port already.
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: try #require(NWEndpoint.Port(rawValue: port)))
    let squatter = try NWListener(using: parameters)
    squatter.newConnectionHandler = { $0.cancel() }
    squatter.start(queue: .global())
    await eventually("the port is taken") { squatter.port?.rawValue == port }

    let info = try await forwarder.open(try await host.target(port: port))
    #expect(info.port == port && info.localPort > port, "\(info)")
    // The same forward again is the same forward.
    #expect(try await forwarder.open(try await host.target(port: port)) == info)
    #expect(await forwarder.forwards.count == 1)
    // It works on its real port.
    let client = try Client(port: info.localPort)
    try await client.send(Data("ok".utf8))
    #expect(await client.receive(count: 2) == Data("OK".utf8))
    await forwarder.closeAll()
    squatter.cancel()
    host.listener.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_closeStopsListeningAndEndsTheConnections() async throws {
    let host = try FakeHost()
    let forwarder = PortForwarder()
    let first = try await forwarder.open(try await host.target(port: try freePort(), workspace: "0190a1b2-0000-7000-8000-00000000000b"))
    let second = try await forwarder.open(try await host.target(port: try freePort(), workspace: "0190a1b2-0000-7000-8000-00000000000a"))
    #expect(await forwarder.forwards.map(\.workspaceID) == [second.workspaceID, first.workspaceID], "sorted by workspace")
    let client = try Client(port: first.localPort)
    try await client.send(Data("a".utf8))
    #expect(await client.receive(count: 1) == Data("A".utf8))

    await forwarder.close(workspaceID: first.workspaceID, port: first.port)
    #expect(await client.receive() == nil, "the open connection ends")
    #expect(await forwarder.forwards == [second])
    let late = try Client(port: first.localPort)
    #expect(await late.receive() == nil, "nothing listens any more")
    await forwarder.close(workspaceID: "no such workspace", port: 1)

    // Only the forwards of one host.
    let other = try #require(URL(string: "ws://127.0.0.1:1/v1/socket"))
    await forwarder.closeAll(socketURL: other)
    #expect(await forwarder.forwards == [second])
    await forwarder.closeAll(socketURL: try await host.url())
    #expect(await forwarder.forwards.isEmpty)
    host.listener.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_aHostThatRefusesEndsTheConnection() async throws {
    // A plain TCP listener that answers 404 before any upgrade, as the engine does for a port that is not listed.
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let refuser = try NWListener(using: parameters)
    refuser.newConnectionHandler = { peer in
        peer.start(queue: .global())
        peer.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
            peer.send(content: Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in peer.cancel() })
        }
    }
    refuser.start(queue: .global())
    await eventually("the refuser listens") { (refuser.port?.rawValue ?? 0) != 0 }
    let socket = try #require(URL(string: "ws://127.0.0.1:\(refuser.port?.rawValue ?? 0)/v1/socket"))
    let forwarder = PortForwarder()
    let target = ForwardTarget(socketURL: socket, deviceID: "d", token: "t", workspaceID: "w", port: try freePort())
    let info = try await forwarder.open(target)
    let client = try Client(port: info.localPort)
    try await client.send(Data("hello".utf8))
    #expect(await client.receive() == nil)
    await eventually("the connection is gone") { await forwarder.connectionCount(workspaceID: "w", port: target.port) == 0 }
    #expect(await forwarder.forwards == [info], "the forward itself stays: the next connection can work")
    await forwarder.closeAll()
    refuser.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_theLimits() async throws {
    let host = try FakeHost(echo: false)
    let forwarder = PortForwarder()
    let bad = ForwardTarget(socketURL: try #require(URL(string: "http://127.0.0.1:9/v1/socket")), deviceID: "d", token: "t", workspaceID: "w", port: 3000)
    await #expect(throws: ForwardError.badHost) { try await forwarder.open(bad) }

    // 64 connections of one forward; one more is closed at once.
    let info = try await forwarder.open(try await host.target(port: try freePort()))
    var clients: [Client] = []
    for _ in 0..<Limits.forwardConnectionsMax { clients.append(try Client(port: info.localPort)) }
    await eventually("64 connections", seconds: 10) { await forwarder.connectionCount(workspaceID: info.workspaceID, port: info.port) == Limits.forwardConnectionsMax }
    let extra = try Client(port: info.localPort)
    #expect(await extra.receive() == nil)
    #expect(await forwarder.connectionCount(workspaceID: info.workspaceID, port: info.port) == Limits.forwardConnectionsMax)
    for client in clients { client.connection.cancel() }

    // 20 forwards for the app; one more is refused.
    for index in 1..<Limits.forwardsMax {
        _ = try await forwarder.open(try await host.target(port: try freePort(), workspace: "w\(index)"))
    }
    #expect(await forwarder.forwards.count == Limits.forwardsMax)
    await #expect(throws: ForwardError.tooManyForwards) { try await forwarder.open(try await host.target(port: try freePort(), workspace: "one too many")) }
    await forwarder.closeAll()
    #expect(await forwarder.forwards.isEmpty)
    host.listener.cancel()
}
