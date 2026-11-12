import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A34, the pure part. CONTRACTS-6.md section 12.

private func vnc(_ socket: String) -> String? {
    URL(string: socket).flatMap { ScreenSharing.url(for: .webSocket(url: $0)) }?.absoluteString
}

@Test func a34_theAddressOfScreenSharing() {
    #expect(vnc("ws://home-mac:41000/v1/socket") == "vnc://home-mac")
    #expect(vnc("ws://home-mac.tail1234.ts.net:41000/v1/socket") == "vnc://home-mac.tail1234.ts.net")
    #expect(vnc("ws://100.101.102.103:41000/v1/socket") == "vnc://100.101.102.103")
    #expect(vnc("ws://[fd7a:115c:a1e0::1]:41000/v1/socket") == "vnc://[fd7a:115c:a1e0::1]")
    #expect(vnc("ws://user:secret@home-mac:41000/v1/socket?x=1") == "vnc://home-mac", "no user, no port, no path")
    #expect(vnc("ws:///v1/socket") == nil)
    #expect(ScreenSharing.url(for: .local(socketPath: "/tmp/pitwall.sock")) == nil)
    #expect(ScreenSharing.title == "Screen Sharing")
}
