import AppKit
import BastionKit
@testable import BastionMacUI
import Testing

@MainActor @Test func a1302_databaseButtonKeepsTheHostBesideItsReviewControls() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let window = scene.controller
    let root = window.root
    root.setHost(HostChip(id: Fixture.workHostID, name: "Home Mac", shortName: "Home", colorHex: "#34d399"))
    let button = try #require(window.data?.button)
    let review = try #require(root.headerRight)
    for withHome in [false, true] {
        if withHome { window.attachDashboardSample() }
        root.layoutSubtreeIfNeeded()
        #expect(!button.isHidden && !root.hostChip.isHidden && !review.isHidden)
        #expect(root.hostChip.frame.maxX + DockMetrics.hostGap == review.frame.minX)
        let next = withHome ? root.homeButton.frame : root.hostChip.frame
        #expect(button.frame.maxX + DockMetrics.hostGap == next.minX)
        #expect(root.detailRect.map { $0.maxX <= button.frame.minX } ?? true)
    }
}
