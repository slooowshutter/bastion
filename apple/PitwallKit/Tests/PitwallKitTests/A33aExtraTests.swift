import Foundation
import Network
import Testing
import os

@testable import PitwallKit

// Extra tests of card A33a: the pieces that the acceptance tests do not reach
// (two connections apart, the host closing, the last port, a workspace ID that
// needs escaping). The host here is a WebSocket listener of this test on
// 127.0.0.1, as in A33aPortForwardTests.swift.

/// A host that tags every binary message with the number of its own WebSocket
/// connection, so bytes of two connections can never pass for one another.
private final class TaggingHost: Sendable {
    let listener: NWListener
    private let counter = OSAllocatedUnfairLock(initialState: 0)

    init() throws {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.setClientRequestHandler(.global()) { _, _ in
            NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let counter = self.counter
        listener.newConnectionHandler = { peer in
            let tag = UInt8(truncatingIfNeeded: counter.withLock { $0 += 1; return $0 })
            peer.start(queue: .global())
            TaggingHost.serve(peer, tag: tag)
        }
        listener.start(queue: .global())
    }

    private static func serve(_ peer: NWConnection, tag: UInt8) {
        peer.receiveMessage { data, context, _, error in
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if error != nil || meta?.opcode == .close || (data == nil && context == nil) {
                peer.cancel()
                return
            }
            if let data, meta?.opcode == .binary {
                let binary = NWConnection.ContentContext(identifier: "tag", metadata: [NWProtocolWebSocket.Metadata(opcode: .binary)])
                peer.send(content: Data([tag]) + data, contentContext: binary, isComplete: true, completion: .idempotent)
            }
            serve(peer, tag: tag)
        }
    }

    func url() async throws -> URL {
        for _ in 0..<500 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        return try #require(URL(string: "ws://127.0.0.1:\(listener.port?.rawValue ?? 0)\(Limits.socketPath)"))
    }
}

/// A host that closes its WebSocket as soon as the client sends one byte.
private final class ClosingHost: Sendable {
    let listener: NWListener
    private let closed = OSAllocatedUnfairLock(initialState: false)

    init() throws {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = true
        options.setClientRequestHandler(.global()) { _, _ in
            NWProtocolWebSocket.Response(status: .accept, subprotocol: nil)
        }
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [closed] peer in
            peer.start(queue: .global())
            ClosingHost.serve(peer, closed: closed)
        }
        listener.start(queue: .global())
    }

    private static func serve(_ peer: NWConnection, closed: OSAllocatedUnfairLock<Bool>) {
        peer.receiveMessage { _, context, _, error in
            let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            if error != nil || meta?.opcode == .close || (context == nil) {
                peer.cancel()
                return
            }
            if meta?.opcode == .binary, closed.withLock({ $0 = true; return true }) {
                let close = NWConnection.ContentContext(identifier: "close", metadata: [NWProtocolWebSocket.Metadata(opcode: .close)])
                peer.send(content: nil, contentContext: close, isComplete: true, completion: .contentProcessed { _ in peer.cancel() })
                return
            }
            serve(peer, closed: closed)
        }
    }

    func url() async throws -> URL {
        for _ in 0..<500 where (listener.port?.rawValue ?? 0) == 0 { try await Task.sleep(for: .milliseconds(10)) }
        return try #require(URL(string: "ws://127.0.0.1:\(listener.port?.rawValue ?? 0)\(Limits.socketPath)"))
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
private func a33a_freePort() throws -> UInt16 {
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

private func a33a_eventually(_ what: String, seconds: Double = 20, _ check: () async -> Bool) async {
    for _ in 0..<Int(seconds * 50) {
        if await check() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
    Issue.record("never happened: \(what)")
}

@Test(.timeLimit(.minutes(1))) func a33a_twoConnectionsDoNotMixTheirBytes() async throws {
    let host = try TaggingHost()
    let forwarder = PortForwarder()
    let workspace = "0190a1b2-0000-7000-8000-0000000000cc"
    let target = ForwardTarget(socketURL: try await host.url(), deviceID: "d", token: "t", workspaceID: workspace, port: try a33a_freePort())
    let info = try await forwarder.open(target)

    let first = try Client(port: info.localPort)
    let second = try Client(port: info.localPort)
    await a33a_eventually("both connections") { await forwarder.connectionCount(workspaceID: workspace, port: target.port) == 2 }

    let bytesFirst = Data(repeating: 0x41, count: 8_192)  // "A"
    let bytesSecond = Data(repeating: 0x42, count: 8_192)  // "B"
    async let backFirst = first.receive(count: bytesFirst.count + 1)
    async let backSecond = second.receive(count: bytesSecond.count + 1)
    try await first.send(bytesFirst)
    try await second.send(bytesSecond)
    let (gotFirst, gotSecond) = await (backFirst, backSecond)

    // Each connection got its own tag, and only its own bytes.
    #expect(gotFirst.dropFirst() == bytesFirst)
    #expect(gotSecond.dropFirst() == bytesSecond)
    #expect(gotFirst.first != gotSecond.first)

    first.connection.cancel()
    second.connection.cancel()
    await forwarder.closeAll()
    host.listener.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_theHostClosingEndsTheTCPClient() async throws {
    let host = try ClosingHost()
    let forwarder = PortForwarder()
    let workspace = "0190a1b2-0000-7000-8000-0000000000dd"
    let target = ForwardTarget(socketURL: try await host.url(), deviceID: "d", token: "t", workspaceID: workspace, port: try a33a_freePort())
    let info = try await forwarder.open(target)

    let client = try Client(port: info.localPort)
    try await client.send(Data("hello".utf8))
    #expect(await client.receive() == nil, "the client reads the end when the host closes its WebSocket")
    await a33a_eventually("the connection is gone") { await forwarder.connectionCount(workspaceID: workspace, port: target.port) == 0 }
    #expect(await forwarder.forwards == [info], "the forward stays open for the next connection")

    await forwarder.closeAll()
    host.listener.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_theLastPortTakenGivesNoFreePort() async throws {
    // Something of this Mac listens on 65535 already: nothing is left above it.
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 65_535)
    let squatter = try NWListener(using: parameters)
    squatter.newConnectionHandler = { $0.cancel() }
    squatter.start(queue: .global())
    await a33a_eventually("65535 is taken") { squatter.port?.rawValue == 65_535 }

    let forwarder = PortForwarder()
    let socket = try #require(URL(string: "ws://127.0.0.1:1/v1/socket"))
    let target = ForwardTarget(socketURL: socket, deviceID: "d", token: "t", workspaceID: "w", port: 65_535)
    await #expect(throws: ForwardError.noFreePort) { try await forwarder.open(target) }
    #expect(await forwarder.forwards.isEmpty)

    squatter.cancel()
}

@Test(.timeLimit(.minutes(1))) func a33a_aWorkspaceIDThatNeedsEscaping() throws {
    let socket = try #require(URL(string: "ws://home-mac:41000/v1/socket"))
    let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    for workspace in ["a b", "a/b", "a?b#c", "emoji-\u{1F600}", "pct%zz", "quote\"x", "semi;colon"] {
        let target = ForwardTarget(socketURL: socket, deviceID: "d", token: "t", workspaceID: workspace, port: 3000)
        // A URL or nil, never a crash.
        guard let url = PortForwarder.url(for: target) else { continue }
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(url.host == "home-mac" && url.port == 41_000)
        let segments = components.percentEncodedPath.split(separator: "/", omittingEmptySubsequences: true)
        // "/v1/fwd/<workspace>/3000": the workspace is one whole segment.
        #expect(segments.count == 4)
        #expect(String(segments[2]).removingPercentEncoding == workspace)
        #expect(String(segments[2]) == (workspace.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))
    }
    // The plain UUID stays byte for byte as the host expects it.
    let uuid = ForwardTarget(socketURL: socket, deviceID: "d", token: "t", workspaceID: "0190a1b2-0000-7000-8000-000000000001", port: 3000)
    #expect(PortForwarder.url(for: uuid)?.absoluteString == "ws://home-mac:41000/v1/fwd/0190a1b2-0000-7000-8000-000000000001/3000")
}
