import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

// Describe AppKit's two sides of the attachment without ever presenting a window.
@MainActor private final class HiddenPanel26: NSWindow {
    weak var child26: NSWindow?
    weak var parent26: NSWindow?
    override var attachedSheet: NSWindow? { child26 }
    override var sheetParent: NSWindow? { parent26 }
}

@MainActor private func panel26() -> HiddenPanel26 {
    let panel = HiddenPanel26(contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
                              styleMask: [.titled], backing: .buffered, defer: true)
    panel.isReleasedWhenClosed = false
    return panel
}

@MainActor @Test func a4126_onlyTheOwnedDetachedPanelPassesTheSheetCheck() async throws {
    try await withFixApp { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .talks)
        try #require(dock.controller.window?.isVisible == false)
        board.openWindow()
        let detached = try #require(board.presentationWindow)
        try #require(board.isDetached && !detached.isVisible)
        let room = model.talkRoom
        let parent = panel26()
        let panel = panel26()
        let unrelated = panel26()
        defer {
            parent.child26 = nil
            panel.parent26 = nil
            panel.child26 = nil
            room.close()
            detached.close()
            parent.close()
            panel.close()
            unrelated.close()
        }
        room.show(model)
        room.attach(panel)
        #expect(!room.owns(panel, on: parent, in: model))
        parent.child26 = panel
        #expect(!room.owns(panel, on: parent, in: model))
        panel.parent26 = parent
        #expect(room.owns(panel, on: parent, in: model))
        #expect(!room.owns(unrelated, on: parent, in: model))
        #expect(!board.hostsTalkSheet(panel), "An unrelated parent cannot replace the detached Dashboard")
        #expect(!board.allowsTalk(panel) && !board.allowsTalk(nil))
        #expect(!room.ready && room.session.phase == .idle)
        panel.child26 = unrelated
        #expect(!room.owns(panel, on: parent, in: model))
        panel.child26 = nil
        room.attach(unrelated)
        #expect(!room.owns(panel, on: parent, in: model))
        room.attach(panel)
        #expect(room.owns(panel, on: parent, in: model))

        try #require(board.canOpenWindow)
        #expect(!board.allowsPresentationAction && !board.isInFront)
        let overlay = NSView(frame: dock.rootView.bounds)
        dock.rootView.addSubview(overlay)
        #expect(!board.canOpenWindow && !board.allowsTalk(panel))
        board.returnToDock()
        #expect(board.isDetached && board.presentationWindow === detached)
        overlay.removeFromSuperview()
        #expect(board.canOpenWindow && !board.allowsPresentationAction)

        model.page = .overview
        room.refresh()
        #expect(!room.owns(panel, on: parent, in: model))
        model.page = .talks
        #expect(!room.owns(panel, on: parent, in: model))
        room.show(model)
        room.attach(panel)
        #expect(room.owns(panel, on: parent, in: model))
        parent.child26 = nil
        #expect(!room.owns(panel, on: parent, in: model))
        room.attach(nil)
        #expect(!room.ready && room.choices.isEmpty && room.session.phase == .idle)
        #expect(!parent.isVisible && !panel.isVisible && !unrelated.isVisible && !detached.isVisible)
    }
}

@MainActor @Test func a4126_panelReplacementAndClosureRetireTheOriginalSession() async throws {
    try await withFixApp { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.home.show(page: .talks)
        board.view.layoutSubtreeIfNeeded()
        let room = model.talkRoom
        let panel = panel26()
        defer { room.close(); panel.close() }
        room.show(model)
        try await a35Until("the live Mac in the hidden room") { room.ready }
        let before = room.session
        room.attach(panel)
        #expect(!board.hostsTalkSheet(panel))
        #expect(room.session !== before && room.session.phase == .idle)
        room.start(before, held: true)
        let retained = room.session
        room.resign(panel)
        #expect(!retained.holding && retained.phase == .idle)
        room.attach(nil)
        #expect(!room.ready && room.selected == nil)
        room.start(retained, held: false)
        #expect(!room.ready && room.session.phase == .idle && before.phase == .idle)
    }
}
