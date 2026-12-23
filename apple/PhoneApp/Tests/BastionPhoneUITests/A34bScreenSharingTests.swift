import BastionKit
import CoreGraphics
import Foundation
import Network
import Testing
@testable import BastionPhoneUI

@Test func a34b_onlyPairedTailnetAddressesCanBeUsed() throws {
    func target(_ address: String) throws -> String? {
        let url = try #require(URL(string: "ws://\(address):41234/v1/socket?query"))
        return VNC.address(.webSocket(url: url))
    }
    #expect(try target("100.64.0.2") == "100.64.0.2")
    #expect(try target("[fd7a:115c:a1e0::3]") == "fd7a:115c:a1e0::3")
    for outside in ["127.0.0.1", "192.168.10.2", "100.128.0.1", "localhost", "[::1]"] {
        #expect(try target(outside) == nil)
    }
    #expect(VNC.address(.local(socketPath: "/tmp/example")) == nil)
}

@MainActor @Test func a34b_aVisitDoesNotStartAScreenConnection() {
    let session = PhoneScreenSession()
    session.input(VNC.key(0xff09))
    #expect(!session.started && session.image == nil && session.problem == nil)
    session.connect(to: "127.0.0.1", password: String(UUID().uuidString.prefix(8)))
    #expect(!session.started && session.problem != nil)
    session.stop()
    #expect(!session.started && session.image == nil)
    #expect(!VNC.accepts(""))
    #expect(!VNC.accepts(String(UUID().uuidString.prefix(9))))
}

@Test func a34b_trackpadMovesRelativelyAndZoomTracksThePointer() {
    let portrait = CGSize(width: 320, height: 640)
    var pad = VNCTrackpad(width: 1280, height: 720)
    #expect(pad.frame(in: portrait) == CGRect(x: 0, y: 230, width: 320, height: 180))
    pad.move(CGPoint(x: -10, y: 5), in: portrait)
    #expect(pad.point == CGPoint(x: 600, y: 380))
    pad.magnify(4, in: portrait)
    #expect(pad.frame(in: portrait).origin == CGPoint(x: -440, y: -60))
    pad.move(CGPoint(x: 800, y: -600), in: portrait)
    #expect(pad.point == CGPoint(x: 1279, y: 0))
    let withKeyboard = CGSize(width: 320, height: 200)
    #expect(pad.frame(in: withKeyboard).maxX == withKeyboard.width)
    #expect(pad.frame(in: withKeyboard).minY == 0)
    pad.resetZoom()
    #expect(pad.zoom == 1 && pad.point.x == 1279)
}

@Test func a34b_pointerAndKeysAlwaysRelease() {
    let at = CGPoint(x: 511, y: 257)
    #expect(VNC.click(at: at, buttons: 4) == Data([5, 4, 1, 255, 1, 1, 5, 0, 1, 255, 1, 1]))
    let chord = VNC.text("a", command: true)
    #expect(chord == Data([
        4, 1, 0, 0, 0, 0, 255, 231, 4, 1, 0, 0, 0, 0, 0, 97,
        4, 0, 0, 0, 0, 0, 0, 97, 4, 0, 0, 0, 0, 0, 255, 231,
    ]))
    #expect(VNC.text("\n\u{8}", command: false) == VNC.key(0xff0d) + VNC.key(0xff08))
    #expect(VNC.text("→", command: false) == VNC.key(0x01002192))
}

@Test func a34b_overlappingCopiesAndMalformedUpdates() throws {
    var display = try VNCDisplay(width: 2, height: 3)
    let all = VNCDisplay.Rect(x: 0, y: 0, width: 2, height: 3)
    let original = Data(0..<12)
    try display.draw(original, in: all)
    let before = try display.image()
    try display.copy(x: 0, y: 0, to: .init(x: 0, y: 1, width: 2, height: 2))
    #expect(display.pixels == original.prefix(4) + original.prefix(8))
    #expect(before.dataProvider?.data as Data? == original)
    try display.draw(Data([255, 0]), in: .init(x: 1, y: 1, width: 1, height: 1))
    #expect(display.pixels[6] == 255 && display.pixels[7] == 0)
    #expect(throws: VNC.Failure.self) { try display.copy(x: 1, y: 0, to: all) }
    #expect(throws: VNC.Failure.self) { try display.draw(Data([1]), in: all) }
    #expect(throws: VNC.Failure.self) { try display.check(.init(x: 2, y: 0, width: 1, height: 1)) }
    #expect(throws: VNC.Failure.self) { try VNCDisplay(width: 0, height: 1) }
    #expect(throws: VNC.Failure.self) { try VNCDisplay(width: 65535, height: 65535) }
}

/// A loopback peer exercises real TCP framing without opening anyone's desktop.
private func a34b_withServer(_ bytes: Data, test: (VNCStream, NWConnection) async throws -> Void) async throws {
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
        do { try await Task.sleep(for: .seconds(Limits.handshakeTimeout)) }
        catch { return }
        accepted.finish()
        client.cancel()
    }
    defer { timeout.cancel() }
    var iterator = peers.makeAsyncIterator()
    let peer = try #require(await iterator.next())
    peer.start(queue: .global())
    defer { peer.cancel() }
    try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
        peer.send(content: bytes, completion: .contentProcessed { error in
            if let error { reply.resume(throwing: error) } else { reply.resume() }
        })
    }
    try await test(VNCStream(connection: client), peer)
}

@Test func a34b_appleBannerAuthenticationAndIncrementalFrames() async throws {
    let challenge = Data(0..<16)
    let password = String(UUID().uuidString.prefix(8))
    var server = Data("RFB 003.889\n".utf8) + Data([3, 1, 30, 2]) + challenge
    server += Data([0, 0, 0, 0, 0, 2, 0, 1]) + Data(count: 16) + Data([0, 0, 0, 1, 65])
    server += Data([2, 3, 0, 0, 0, 0, 0, 0, 1, 65]) // Bell and a clipboard change
    server += Data([0, 0, 0, 1, 0, 0, 0, 0, 0, 2, 0, 1, 0, 0, 0, 0, 0, 124, 31, 0])
    server.append(255) // An unsupported message must end the session.
    try await a34b_withServer(server) { stream, peer in
        let initial = try await stream.open(password: password)
        #expect(initial.width == 2 && initial.height == 1)
        await confirmation("Frame displayed once") { seen in
            do {
                try await stream.watch(initial) { frame in
                    #expect(frame.width == 2 && frame.height == 1)
                    #expect(frame.dataProvider?.data as Data? == Data([0, 124, 31, 0]))
                    seen()
                }
                Issue.record("The server's invalid message should end the session")
            } catch VNC.Failure.invalidMessage {
                // Expected after the first frame.
            } catch { Issue.record(error) }
        }
        let wire: Data = try await withCheckedThrowingContinuation { reply in
            let count = 30 + VNCDisplay.format.count + VNC.encodings.count + 20
            peer.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error { reply.resume(throwing: error) }
                else { reply.resume(returning: data ?? Data()) }
            }
        }
        #expect(wire.prefix(13) == Data("RFB 003.008\n".utf8) + Data([2]))
        #expect(wire.dropFirst(13).prefix(16) == (try VNC.response(to: challenge, password: password)))
        #expect(wire.dropFirst(29).first == 1)
        #expect(wire.suffix(20) == Data([3, 0, 0, 0, 0, 0, 0, 2, 0, 1, 3, 1, 0, 0, 0, 0, 0, 2, 0, 1]))
    }
}

@Test func a34b_compressedRectanglesShareOneBoundedStream() throws {
    let first = Data([120, 156, 98, 168, 145, 103, 0, 0, 0, 0, 255, 255])
    let next = Data([146, 103, 96, 168, 1, 0, 0, 0, 255, 255])
    let inflater = VNCInflater()
    #expect(try inflater.decode(first, count: 4) == Data([0, 124, 31, 0]))
    #expect(try inflater.decode(next, count: 4) == Data([31, 0, 0, 124]))
    #expect(throws: VNC.Failure.invalidMessage) { try VNCInflater().decode(first, count: 2) }
    #expect(throws: VNC.Failure.invalidMessage) { try VNCInflater().decode(next, count: 4) }
}

@Test func a34b_rejectsUnauthenticatedAndFailedLogins() async throws {
    let banner = Data("RFB 003.008\n".utf8)
    let password = String(UUID().uuidString.prefix(8))
    try await a34b_withServer(banner + Data([1, 1])) { stream, _ in
        await #expect(throws: VNC.Failure.passwordRequired) { try await stream.open(password: password) }
    }
    try await a34b_withServer(banner + Data([1, 2]) + Data(count: 19) + Data([1])) { stream, _ in
        await #expect(throws: VNC.Failure.rejected) { try await stream.open(password: password) }
    }
}
