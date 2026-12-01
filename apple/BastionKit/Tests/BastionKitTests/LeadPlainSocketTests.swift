import Foundation
import Testing
@testable import BastionKit

/// Security review of 12 Nov: the bundle allows plain sockets to any host,
/// so the dialer itself keeps a plain ws:// (with the token in `hello`) on
/// the tailnet and the loopback.
@Test func lead_aPlainSocketIsOnlyForTheTailnetAndTheLoopback() async throws {
    for host in ["100.86.226.24", "100.64.0.1", "100.127.255.255", "charlot.tailf0af17.ts.net", "localhost", "127.0.0.1", "[::1]", "[fd7a:115c:a1e0::1]"] {
        #expect(WebSocketDialer.isPlainAllowed(host: host), "\(host)")
    }
    for host in ["100.128.0.1", "100.63.255.255", "192.168.1.10", "10.0.0.2", "example.com", "evil.ts.net.example.com", "8.8.8.8", "[2001:db8::1]", "",
                 "charlot", "1681056536", "0x64560018", "100.064.0.1", "0100.86.0.1", "100.86.226.24.", "[fd7a:115c:a1e0::1%en0]", "a_b.ts.net", "ts.net"] {
        #expect(!WebSocketDialer.isPlainAllowed(host: host), "\(host)")
    }
    let dialer = WebSocketDialer(url: try #require(URL(string: "ws://example.com:7433/v1/socket")))
    await #expect(throws: TransportError.self) { _ = try await dialer.dial() }
}
