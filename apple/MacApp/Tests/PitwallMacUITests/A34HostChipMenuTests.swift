import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A34: the menu of the host chip. The rules are
// in the doc comments of `Hosts/HostChipMenu.swift`. No test opens
// Screen Sharing.

@MainActor @Test func a34_theMenuOfAHostOnTheTailnet() throws {
    var opened: [URL] = []
    let socket = try #require(URL(string: "ws://home-mac:41000/v1/socket"))
    let menu = try #require(HostChipMenu.make(endpoint: .webSocket(url: socket)) { opened.append($0) })
    #expect(menu.items.count == 1)
    let item = try #require(menu.items.first)
    #expect(item.title == "Screen Sharing" && item.identifier?.rawValue == HostChipMenuID.screenSharing && item.isEnabled && item.image != nil)
    #expect(item.target != nil && item.action != nil && opened.isEmpty)
    menu.performActionForItem(at: 0)
    #expect(opened.map(\.absoluteString) == ["vnc://home-mac"])
}

@MainActor @Test func a34_noMenuForThisMac() throws {
    #expect(HostChipMenu.make(endpoint: .local(socketPath: "/tmp/pitwall.sock")) { _ in } == nil)
    let noHost = try #require(URL(string: "ws:///v1/socket"))
    #expect(HostChipMenu.make(endpoint: .webSocket(url: noHost)) { _ in } == nil)
}

@MainActor @Test func a34_onlyAVncAddressOpens() throws {
    // These open nothing: the scheme is checked first.
    for text in ["https://example.com", "file:///Applications", "ws://home-mac:41000"] {
        #expect(!HostChipMenu.openScreenSharing(try #require(URL(string: text))), "\(text)")
    }
}
