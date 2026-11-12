import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A34, on top of the acceptance tests. CONTRACTS-6.md
// section 12. No test opens Screen Sharing.

@Test func a34_theAddressKeepsUpperCasedLetters() throws {
    let socket = try #require(URL(string: "ws://Home-Mac.Tail1234.ts.net:41000/v1/socket"))
    let url = try #require(ScreenSharing.url(for: .webSocket(url: socket)))
    #expect(url.absoluteString == "vnc://Home-Mac.Tail1234.ts.net")
}

@MainActor @Test func a34_theMenuKeepsItsTargetAlive() throws {
    // The menu is made by a function that then returns: the endpoint and the
    // closure of the call are gone, and only the menu is held.
    var opened: [URL] = []
    let menu = try #require(a34_makeMenu { opened.append($0) })
    menu.performActionForItem(at: 0)
    #expect(opened.map(\.absoluteString) == ["vnc://home-mac"])
}

@MainActor
private func a34_makeMenu(open: @escaping @MainActor (URL) -> Void) -> NSMenu? {
    let socket = URL(string: "ws://home-mac:41000/v1/socket")
    guard let socket else { return nil }
    return HostChipMenu.make(endpoint: .webSocket(url: socket), open: open)
}
