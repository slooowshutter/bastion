import AppKit
import Testing
@testable import BastionMacUI

@MainActor private func a3902Board(_ scene: A905Scene) -> DashboardController {
    let board = DashboardController(style: scene.style, defaults: MemoryDefaults())
    board.model.isFixture = true
    board.model.registeredApp = { nil }
    scene.controller.attach(board)
    return board
}

@MainActor @Test func a3902_homeCanLendAnActiveTabButOtherOverlaysBlockTransfers() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.controller.close(); scene.finish() }
    let board = a3902Board(scene)
    scene.controller.openDashboard(page: .overview)
    scene.controller.home.show(page: .needsYou)
    let dim = DockDimView()
    dim.place(in: scene.root.bounds)
    dim.show(scene.root.bounds, animated: false)
    scene.root.addSubview(dim)
    try #require(!scene.controller.root.hasSheet && board.isInHome)
    board.openWindow()
    #expect(board.isInHome && !board.isDetached)
    dim.removeFromSuperview()
    board.openWindow()
    let child = try #require(board.presentationWindow)
    #expect(board.isDetached && !board.isInHome && board.model.page == .needsYou)
    #expect(scene.dock.panel(DashboardController.panelID)?.view.window === scene.window)
    scene.root.addSubview(dim)
    board.returnToDock()
    #expect(board.presentationWindow === child)
    dim.removeFromSuperview()
    board.returnToDock()
    #expect(board.presentationWindow === scene.window)
}

@MainActor @Test func a3902_oneDashboardSurvivesRelayoutAndReturnsToTheSameTab() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.controller.close(); scene.finish() }
    let board = a3902Board(scene)
    scene.controller.openDashboard(page: .needsYou)
    let tab = DashboardController.panelID
    let old = board.placement
    let forward = board.model.forward
    let original = try #require(scene.dock.panel(tab)?.view)
    #expect(original === board.view && board.presentationWindow === scene.window)
    var reads = 0
    board.model.read = { reads += 1; return DashboardState() }
    board.openWindow()
    let detached = try #require(board.presentationWindow)
    let moved = board.placement
    #expect(detached !== scene.window && !detached.isVisible && !scene.window.isVisible)
    #expect(detached.title == "Dashboard" && detached.styleMask.contains(.resizable))
    #expect(board.isDetached && !board.allowsPresentationAction && board.placement != old)
    #expect(DashboardWindow.owner(of: detached) === scene.controller)
    #expect(detached.contentView === original && board.model.page == .needsYou)
    let placeholder = try #require(scene.dock.panel(tab)?.view)
    let button = try #require(placeholder.subviews.first as? NSButton)
    #expect(placeholder.window === scene.window && button.title == "Show Dashboard window")
    button.performClick(nil)
    board.openWindow()
    scene.dock.needsLayout = true
    scene.root.layoutSubtreeIfNeeded()
    #expect(board.placement == moved && board.presentationWindow === detached && original.window === detached)
    detached.close()
    #expect(!board.isDetached && board.placement != moved && detached.contentView == nil)
    #expect(DashboardWindow.owner(of: detached) == nil)
    #expect(board.presentationWindow === scene.window && scene.dock.panel(tab)?.view === original)
    #expect(board.model.page == .needsYou && board.model.forward == forward && reads == 0)
}

@MainActor @Test func a3902_standaloneFromAClosedTabPreservesClosureAndHomeOrTabCanReclaim() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.controller.close(); scene.finish() }
    let board = a3902Board(scene)
    let tab = DashboardController.panelID
    scene.controller.openDashboard(page: .overview)
    scene.dock.change { $0.close(tab) }
    try #require(board.isClosed && !board.isOpen)
    board.openWindow()
    let first = try #require(board.presentationWindow)
    #expect(!board.isOpen && board.isClosed && first.contentView === board.view)
    board.returnToDock()
    #expect(first.contentView == nil && board.presentationWindow == nil && board.isClosed && !board.isOpen)
    board.openWindow()
    scene.controller.home.show(page: .needsYou)
    #expect(!board.isDetached && board.isInHome && board.view.superview === scene.controller.home.stage)
    board.openWindow()
    #expect(board.isDetached && !board.isInHome && !scene.controller.home.isOn && board.model.page == .needsYou)
    scene.controller.openDashboard(page: .overview)
    #expect(!board.isDetached && board.isInFront && board.presentationWindow === scene.window)
    #expect(board.model.page == .overview && board.isOpen && !board.isClosed)
}

@MainActor @Test func a3902_workspaceCarryKeepsThePlaceholderAndOwnerCloseReleasesTheWindow() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let board = a3902Board(scene)
    scene.controller.openDashboard(page: .overview)
    let id = DashboardController.panelID
    let place = try #require(DashboardController.place(in: scene.dock.model))
    board.openWindow()
    let detached = try #require(board.presentationWindow)
    let placeholder = try #require(scene.dock.panel(id)?.view)
    var next = scene.dock.model
    next.close(id)
    board.carry(place, into: &next)
    board.keep(for: next)
    scene.dock.use(next)
    #expect(scene.dock.panel(id)?.view === placeholder && board.view.window === detached)
    scene.dock.change { $0.close(id) }
    #expect(!board.isOpen && board.isDetached && board.view.window === detached)
    scene.controller.close()
    #expect(!board.isDetached && detached.contentView == nil && !board.canOpenWindow)
    board.openWindow()
    #expect(board.presentationWindow == nil)
}

@MainActor @Test func a3902_sheetsAndCommandBarBlockTransfersInEitherDirection() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.controller.close(); scene.finish() }
    let board = a3902Board(scene)
    scene.controller.openDashboard(page: .overview)
    let cover = NSView(frame: scene.root.bounds)
    scene.root.addSubview(cover)
    try #require(scene.controller.root.hasSheet)
    board.openWindow()
    #expect(!board.canOpenWindow && !board.isDetached)
    cover.removeFromSuperview()
    scene.controller.palette.open(">", animated: false)
    try #require(scene.controller.palette.isOpen)
    board.openWindow()
    #expect(!board.isDetached)
    scene.controller.palette.close()
    board.openWindow()
    let window = try #require(board.presentationWindow)
    scene.root.addSubview(cover)
    board.returnToDock()
    #expect(board.isDetached && board.presentationWindow === window && !board.allowsPresentationAction)
    cover.removeFromSuperview()
    board.returnToDock()
    #expect(board.presentationWindow === scene.window && !board.isDetached)
}
