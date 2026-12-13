import AppKit
import Testing
@testable import BastionMacUI

@MainActor @Test
func a3135_longTitleAndBranchStopBeforeMachineAndReviewControls() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let root = scene.controller.root
    let controls = NSView()
    root.setHeaderRight(controls, width: 265)
    root.setHost(HostChip(id: "host", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"))
    root.show(title: "Working on a very long project name", branch: "feature/organize-the-workspaces-and-navigation", detail: "ide :41070")
    scene.window.setContentSize(NSSize(width: 680, height: 720))
    root.layoutSubtreeIfNeeded()
    let host = try #require(find(root, DockHostChipView.id))
    #expect(!host.isHidden && host.frame.maxX <= controls.frame.minX)
    #expect(root.titleTextEnd <= host.frame.minX - DockMetrics.titleSpacing)
    #expect(root.titleTextEnd >= DockMetrics.titleLead)
    #expect(root.detailRect == nil)
    #expect(root.accessibilityHelp()?.contains(root.branch) == true)
    let narrow = try scene.png()
    Attachment.record(narrow, named: "a3135-narrow.png")

    scene.window.setContentSize(NSSize(width: 1400, height: 720))
    root.show(title: "Editor", branch: "feature/navigation", detail: "ide :41070")
    root.layoutSubtreeIfNeeded()
    let detail = try #require(root.detailRect)
    #expect(detail.maxX <= root.titleTextEnd)
    #expect(detail.width > 0)
}
