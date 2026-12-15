import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4206_exactLocalDestinationsNeedExplicitActivationAndKeepTheirLayout() async throws {
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let scene = try A905Scene(theme: "graphite")
            defer { scene.finish() }
            let owner = scene.controller
            owner.attachDashboardSample()
            let board = try #require(owner.dashboard)
            let model = board.model
            model.page = .overview
            let bar = owner.palette
            bar.open("?show=dashboard:projects", animated: false)
            let stale = try #require(bar.items.first)
            #expect(bar.items.count == 1 && !model.showingProjects)
            bar.setText("?show=dashboard:artifacts")
            stale.run()
            #expect(bar.isOpen && !model.showingProjects && model.artifacts == nil)
            bar.setText(">?show=dashboard:projects")
            try #require(bar.items.count == 1)
            bar.runSelected()
            #expect(!bar.isOpen && board.isOpen && model.showingProjects)
            owner.home.show(page: .agents)
            bar.open("/?show=dashboard:artifacts", animated: false)
            let open = try #require(bar.items.first)
            #expect(model.artifacts == nil)
            open.run()
            let chooser = try #require(model.artifacts)
            #expect(owner.home.isOn && !bar.isOpen && chooser.selected == nil)
            for name in ["project", "projects/foreign", "artifacts/file.html", "artifacts?open"] {
                bar.open("?show=dashboard:" + name, animated: false)
                #expect(bar.items.isEmpty && model.artifacts === chooser && chooser.selected == nil)
                bar.close()
            }
            #expect(!scene.controller.root.hasSheet && owner.window?.isVisible != true)
        }
    }
}

@MainActor @Test func a4206_searchableProjectsCommandPreservesAnExplicitSelection() throws {
    let (scene, board) = try a959Window(A959States())
    defer { scene.dock.window?.close() }
    let project = try #require(AgentsProject.ordered(scene.work.hosts()).first?.id)
    let owner = scene.dock.controller
    owner.showProjectInHome(project)
    owner.palette.open(">Projects: Open in Dashboard", animated: false)
    try #require(owner.palette.items.first?.key == "projects.open")
    owner.palette.runSelected()
    #expect(board.model.titleProject == project && board.model.showingProjects && owner.home.isOn)
}
