import AppKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4258_clippedOverviewRejectsRealOverlaysAndRetiredButtons() async throws {
    try await a2206Layout(.classic) {
        let (dock, board) = try a959Window(A959States())
        let window = try #require(dock.dock.window)
        defer { window.close() }
        try #require(!window.isVisible && !window.isKeyWindow)
        let model = board.model
        model.page = .overview
        model.refresh()
        dock.root.layoutSubtreeIfNeeded()
        let page = board.view
        page.frame = NSRect(x: 0, y: 0, width: 360, height: 1450)
        page.layoutSubtreeIfNeeded()
        let visit = model.overviewVisit
        try #require(!page.visibleRect.isEmpty && page.visibleRect != page.bounds)
        #expect(model.acceptsOverviewAction(visit))

        let cover = NSView(frame: dock.root.convert(page.visibleRect, from: page))
        dock.root.addSubview(cover)
        #expect(!model.acceptsOverviewAction(visit))
        cover.removeFromSuperview()
        #expect(model.acceptsOverviewAction(visit))
        page.isHidden = true
        #expect(!model.acceptsOverviewAction(visit))
        page.isHidden = false
        model.page = .agents
        model.page = .overview
        #expect(!model.acceptsOverviewAction(visit))
        #expect(!window.isVisible && !window.isKeyWindow)
    }
}
