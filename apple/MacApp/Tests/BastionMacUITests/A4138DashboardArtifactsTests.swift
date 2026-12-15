import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4138_openTheMachineLibraryFromHomeWithoutSelectingAWorkspace() async throws {
    let calls = Shared<[String]>([])
    try await withFixApp(answer: { request in
        switch request.body {
        case .listSavedArtifacts?:
            calls.change { $0.append("saved") }
            return .savedArtifacts(.init())
        case .readWorkspaceArtifact?, .readArchivedArtifact?, .readSavedArtifact?, .changeSavedArtifact?, .saveArchivedArtifact?:
            calls.change { $0.append("unexpected") }
            return nil
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the artifact library’s connected Mac has a host snapshot") {
            app.hosts["rec-box"]?.state.epoch != nil
        }
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        let parent = try #require(dock.controller.window)
        try #require(!parent.isVisible)
        dock.controller.home.show(page: .overview)
        let selection = app.work.selected
        let keys = DashboardPageKeys(model)
        keys.press(.artifacts)
        let page = try #require(model.artifacts)
        #expect(DashboardPageFocus.selected(in: model) == .artifacts)
        #expect(model.page == .machines && page.selected == nil)
        board.view.layoutSubtreeIfNeeded()
        let row = try #require(page.machines.first)
        try #require(row.target != nil)
        #expect(calls.value.isEmpty)
        let cover = NSView(frame: dock.rootView.bounds)
        dock.rootView.addSubview(cover)
        page.open(row)
        #expect(page.selected == nil && calls.value.isEmpty)
        cover.removeFromSuperview()
        page.open(row)
        let selected = try #require(page.selected)
        try await a35Until("the explicit Saved read") { calls.value == ["saved"] }
        let library = try #require(page.library(selected))
        #expect(library.archives().isEmpty)
        #expect(app.work.selected == selection)
        let host = try #require(app.hosts[row.id])
        app.hosts[row.id]?.welcomeHostID = "another-host"
        model.refresh()
        #expect(!page.active(selected) && page.selected == nil)
        #expect(page.library(selected) == nil)
        page.open(row)
        #expect(page.selected == nil)
        app.hosts[row.id] = host
        model.refresh()
        #expect(page.selected == nil)
        DashboardPageKeys(model).press(.page(.machines))
        #expect(model.artifacts == nil && DashboardPageFocus.selected(in: model) == .page(.machines))
        page.open(row)
        #expect(page.selected == nil && calls.value == ["saved"])
        #expect(parent.attachedSheet == nil && !parent.isVisible)
    }
}

@MainActor @Test func a4138_paletteOnlyOpensTheChooserAndOldKeysCannotChangeTheDestination() async throws {
    try await withFixApp { app, dock in
        let owner = dock.controller
        let board = try #require(owner.dashboard)
        board.model.registeredApp = { [weak app] in app }
        let old = DashboardPageKeys(board.model)
        owner.palette.open(">Artifacts: Browse saved and archived pages", animated: false)
        try #require(owner.palette.items.first?.key == "artifacts.open")
        owner.palette.runSelected()
        let chooser = try #require(board.model.artifacts)
        #expect(!owner.palette.isOpen && chooser.selected == nil)
        old.press(.page(.ideas))
        #expect(board.model.artifacts === chooser)
        let row = try #require(chooser.machines.first)
        app.hosts[row.id]?.connectionState = .disconnected
        board.model.refresh()
        #expect(chooser.machines.first?.target == nil)
        chooser.open(row)
        #expect(chooser.selected == nil)
        board.model.page = .overview
        #expect(board.model.artifacts == nil)
        #expect(owner.window?.isVisible == false)
    }
}
