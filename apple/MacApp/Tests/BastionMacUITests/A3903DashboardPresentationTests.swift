import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3903_hiddenTransferStopsTheArmedCardAndReturningRestartsItsDelay() async throws {
    let box = A959States()
    let (window, board) = try a959Window(box)
    defer { window.dock.controller.close() }
    let model = board.model
    let item = try await a959Front(window, board, box, "c-ask")
    let key = try #require(item.frontKey)
    let allow = try a959Button(item, "Allow").action
    try #require(model.needsYouArmed(key))
    var sent = 0
    model.needsYou.send = { _, _, _ in sent += 1 }
    board.openWindow()
    let detached = try #require(board.presentationWindow)
    try #require(board.isDetached && !detached.isVisible)
    #expect(DashboardWindow.owner(of: detached) === window.dock.controller)
    box.advance(NeedsYouModel.armDelay)
    #expect(!model.needsYouArmed(key))
    #expect(!model.perform(allow, for: item))
    let cover = NSView(frame: window.root.bounds)
    window.root.addSubview(cover)
    try #require(window.dock.controller.root.hasSheet)
    #expect(PageCover.isCovered(board.view))
    #expect(!model.perform(allow, for: item))
    cover.removeFromSuperview()
    board.returnToDock()
    #expect(!board.isDetached && board.presentationWindow === window.root.window)
    #expect(!model.needsYouArmed(key) && sent == 0)
    #expect(DashboardWindow.owner(of: detached) == nil)
}

@MainActor @Test func a3903_agentsRetireTheOldRequestAndToolSelectionAcrossAWindowRoundTrip() throws {
    let box = A959States()
    let (window, board) = try a959Window(box)
    defer { window.dock.controller.close() }
    let model = board.model
    let agent = try a959Item(board, "c-ask").agent
    model.page = .agents
    let link = AgentsLink.of(model)
    link.chat = window.chat
    link.clock = { box.uptime }
    link.after = { _, _ in }
    link.pin(agent.id)
    link.appeared()
    let frame = window.root.bounds
    link.saw(frame, in: frame)
    let first = try #require(link.detail(of: agent, timeZone: .gmt, locale: .current).request)
    let button = try #require(first.buttons.first(where: { $0.enabled }))
    let access = link.accessVisit
    let project = link.projectVisit
    box.advance(link.armDelay + 1)
    try #require(link.isArmed(first, of: agent))
    board.openWindow()
    try #require(board.isDetached)
    #expect(access != link.accessVisit && project != link.projectVisit)
    let moved = try #require(link.detail(of: agent, timeZone: .gmt, locale: .current).request)
    box.advance(link.armDelay + 1)
    #expect(!link.isArmed(moved, of: agent))
    #expect(!model.allowsDashboardAction && model.agentDestinations().isEmpty)
    board.returnToDock()
    link.appeared()
    link.saw(frame, in: frame)
    let current = try #require(link.detail(of: agent, timeZone: .gmt, locale: .current).request)
    box.advance(link.armDelay + 1)
    #expect(link.isArmed(current, of: agent))
    #expect(first != moved && moved != current && current != first)
    #expect(!link.answer(button, request: first, of: agent))
    #expect(!link.answer(button, request: moved, of: agent))
}

@MainActor @Test func a3903_oldHourlyTargetCannotReadAfterTheSameDashboardReturns() async throws {
    try await withFixApp { app, dock in
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .overview)
        dock.rootView.layoutSubtreeIfNeeded()
        try await a35Until("the live activity source") { !DashboardHourlyActivity.Source.available(model).isEmpty }
        let original = try #require(DashboardHourlyActivity.Source.available(model).first)
        board.openWindow()
        try #require(board.isDetached)
        #expect(!original.current(model))
        #expect(DashboardHourlyActivity.Source.available(model).isEmpty)
        board.returnToDock()
        dock.rootView.layoutSubtreeIfNeeded()
        let back = try #require(DashboardHourlyActivity.Source.available(model).first)
        #expect(back.id == original.id && back.placement != original.placement)
        #expect(!original.current(model))
    }
}
