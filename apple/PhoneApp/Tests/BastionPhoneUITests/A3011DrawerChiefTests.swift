#if os(macOS)
import AppKit
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// The Drawer design (#195) replaced the tab bar of the phone: Chief is the drawer's row between the Dashboard and
// Needs you (CONTRACTS-30.md 11.1 rule 1), with its mark, and it opens Chief's place.

@MainActor
@Test func a3011_chiefIsTheDrawersRowBetweenTheDashboardAndNeedsYou() throws {
    @MainActor final class Opened { var chief = 0 }
    let opened = Opened()
    var values = PhoneDrawerSample.values
    values.place = .chief
    let drawer = PhoneDrawer(values: values, actions: PhoneDrawerActions(openChief: { opened.chief += 1 }))
        .environment(\.phoneStillPicture, true)
        .preferredColorScheme(.dark)
    let frame = NSRect(x: 0, y: 0, width: PhoneSnapshot.points.width, height: 1600)
    let hosting = NSHostingView(rootView: drawer)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = hosting
    hosting.frame = frame
    defer { withExtendedLifetime(window) {} }
    hosting.layoutSubtreeIfNeeded()

    let nodes = a3012Nodes(hosting)
    let ids = nodes.compactMap(\.id)
    let places = ["drawer.dashboard", "drawer.chief", "drawer.needsYou"].map { ids.firstIndex(of: $0) }
    #expect(places.allSatisfy { $0 != nil }, "\(ids)")
    if let dashboard = places[0], let chief = places[1], let needsYou = places[2] {
        #expect(dashboard < chief && chief < needsYou, "\(ids)")
    }
    // A tap on the row opens Chief's place.
    #expect(nodes.first { $0.id == "drawer.chief" }?.press() == true)
    #expect(opened.chief == 1)
}
#endif
