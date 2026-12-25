import BastionKit
import Foundation
import Network
import Testing
@testable import BastionPhoneUI

@Test func a34b_largeCompressedRectangleDrainsBeforeTheNextOne() throws {
    // Two Z_SYNC_FLUSH rectangles in one zlib stream. The first is a solid 256×256 tile.
    let first = Data([120, 156, 236, 193, 49, 1, 0, 0, 0, 194, 160, 245, 79, 237, 97, 13, 160])
        + Data(count: 127) + Data([110, 0, 0, 0, 255, 255])
    let next = Data([210, 130, 66, 0, 0, 0, 0, 255, 255])
    let size = 256 * 256 * VNCDisplay.pixelBytes
    let inflater = VNCInflater()
    let pixels = try inflater.decode(first, count: size)
    #expect(pixels == Data(count: size))
    #expect(try inflater.decode(next, count: 8) == Data([42, 0, 42, 0, 42, 0, 42, 0]))
    #expect(throws: VNC.Failure.invalidMessage) { try VNCInflater().decode(first, count: size / 2) }
    #expect(throws: VNC.Failure.invalidMessage) { try VNCInflater().decode(first, count: size + 2) }
}

private func withScreenPeer(_ bytes: Data, check: (VNCStream) async throws -> Void) async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
    let listener = try NWListener(using: parameters)
    let (ports, ready) = AsyncThrowingStream<NWEndpoint.Port, Error>.makeStream()
    let (peers, accepted) = AsyncStream<NWConnection>.makeStream()
    listener.stateUpdateHandler = { [weak listener] state in
        switch state {
        case .ready:
            if let port = listener?.port { ready.yield(port) }
            ready.finish()
        case .failed(let error): ready.finish(throwing: error)
        default: break
        }
    }
    listener.newConnectionHandler = { accepted.yield($0) }
    listener.start(queue: .global())
    defer { listener.cancel() }
    var portsIterator = ports.makeAsyncIterator()
    let port = try #require(try await portsIterator.next())
    let client = NWConnection(host: .ipv4(.loopback), port: port, using: .tcp)
    client.start(queue: .global())
    defer { client.cancel() }
    let timeout = Task {
        try await Task.sleep(for: .seconds(Limits.handshakeTimeout))
        accepted.finish()
        client.cancel()
    }
    defer { timeout.cancel() }
    var connections = peers.makeAsyncIterator()
    let peer = try #require(await connections.next())
    peer.start(queue: .global())
    defer { peer.cancel() }
    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
        peer.send(content: bytes, completion: .contentProcessed { error in
            if let error { reply.resume(throwing: error) } else { reply.resume() }
        })
    }
    try await check(VNCStream(connection: client))
}

@Test func a34b_serverRefusalKeepsItsReason() async throws {
    let reason = Data("Busy".utf8)
    for version in ["003.003", "003.007", "003.008"] {
        let greeting = Data("RFB \(version)\n".utf8) + Data(count: version == "003.003" ? 4 : 1)
        try await withScreenPeer(greeting + Data(VNC.long(UInt32(reason.count))) + reason) { stream in
            do {
                _ = try await stream.open(password: String(UUID().uuidString.prefix(8)))
                Issue.record("The server refused the connection")
            } catch let failure as VNC.Failure {
                #expect(failure.localizedDescription.contains("Busy"))
            }
        }
    }
}

@Test func a34b_serverRefusalBoundsTheReasonBeforeReadingIt() async throws {
    let bytes = Data("RFB 003.008\n".utf8) + Data([0]) + Data(VNC.long(UInt32(Limits.maxMessageFrame + 1)))
    try await withScreenPeer(bytes) { stream in
        await #expect(throws: VNC.Failure.invalidMessage) {
            try await stream.open(password: String(UUID().uuidString.prefix(8)))
        }
    }
}

@Test func a34b_resizeInvalidatesTheOldFrameBeforeRedrawing() async throws {
    func update(width: Int, encoding: VNC.Encoding) -> Data {
        Data([0, 0, 0, 1, 0, 0, 0, 0] + VNC.word(width) + [0, 1] + VNC.long(encoding.rawValue))
    }
    var bytes = update(width: 2, encoding: .raw) + Data(count: 4)
    bytes += update(width: 1, encoding: .desktopSize)
    bytes += update(width: 1, encoding: .raw) + Data(count: 2)
    bytes.append(255)
    try await withScreenPeer(bytes) { stream in
        let (widths, events) = AsyncStream<Int?>.makeStream()
        await #expect(throws: VNC.Failure.invalidMessage) {
            try await stream.watch(VNCDisplay(width: 2, height: 1), onResize: {
                events.yield(nil)
            }) { image in
                events.yield(image.width)
            }
        }
        events.finish()
        var seen: [Int?] = []
        for await width in widths { seen.append(width) }
        #expect(seen == [2, nil, 1])
    }
}
