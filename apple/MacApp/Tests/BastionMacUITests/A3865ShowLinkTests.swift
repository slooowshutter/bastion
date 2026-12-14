import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3865_localReferencesRequireAnExplicitChoiceAndNeverChangeTheSetting() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let bar = scene.controller.palette
    var opened: [String] = []
    bar.openSettingsPage = { opened.append($0.rawValue + "/" + $1) }
    let recent = bar.recentCommands
    bar.open(">?show=settings:terminal.cursor", animated: false)
    let previous = try #require(bar.items.first)
    #expect(bar.items.count == 1 && previous.label.contains("Cursor") && opened.isEmpty)
    #expect(previous.focus == nil && previous.gear == nil && !bar.waitingForFiles)
    bar.setText("/?show=settings:vault")
    previous.run()
    #expect(opened.isEmpty && bar.isOpen)
    bar.runSelected()
    #expect(opened == ["vault/"] && !bar.isOpen)
    bar.open("> /?show=settings:terminal.cursor", animated: false)
    bar.runSelected()
    #expect(opened == ["vault/", "terminal/terminal.cursor"] && !bar.isOpen)
    #expect(bar.recentCommands == recent)
    bar.open("?show=settings:terminal.cursor", animated: false)
    previous.run()
    #expect(opened.count == 2 && bar.isOpen)
    bar.close()
}

@MainActor @Test func a3865_rejectedLinksDoNotSearchFilesRunCommandsOrEchoValues() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let bar = scene.controller.palette
    let recent = bar.recentCommands
    bar.open("?", animated: false)
    #expect(!bar.items.isEmpty)
    for query in ["?show=", "https://example.invalid/?show=settings:vault", ">?show=dashboard:open",
                  "?show=dashboard:agents/foreign", "/?show=settings:terminal.cursor&layout=classic&more",
                  "?show=settings:terminal.cursor#foreign", "?show=settings:vault&show=settings:voice",
                  "?show=feed:feed-header", "?show=artifacts:foreign", "?show=settings:terminal%2ecursor"] {
        bar.setText(query)
        #expect(bar.items.isEmpty && !bar.waitingForFiles && bar.fileWorkspace == nil)
        #expect(bar.note != nil && bar.note?.contains("foreign") == false)
        bar.runSelected()
        #expect(bar.isOpen && bar.recentCommands == recent)
    }
    bar.close()
}

@MainActor @Test func a3865_dashboardHonorsExistingLayoutAndKeepsTheQueryLocal() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let owner = scene.controller
    owner.attachDashboardSample()
    owner.home.show(page: .overview)
    let model = try #require(owner.dashboard?.model)
    let bar = owner.palette
    let layout = model.layout()
    let different = layout == .classic ? "notion" : "classic"
    bar.open("?show=dashboard:agents&layout=" + different, animated: false)
    #expect(bar.items.isEmpty && bar.note?.contains("Appearance") == true && model.layout() == layout)
    bar.setText("?show=dashboard:agents&layout=" + layout.rawValue)
    #expect(bar.items.count == 1 && model.page == .overview)
    bar.runSelected()
    #expect(!bar.isOpen && model.page == .agents && model.layout() == layout)
    bar.open("?show=dashboard:bookmarks", animated: false)
    bar.runSelected()
    #expect(DashboardPageFocus.selected(in: model) == .bookmarks && !bar.isOpen)
}

@MainActor @Test func a3865_feedComesFromTheVerifiedVisibleDock() async throws {
    let organization = BastionID.make()
    let project = BastionID.make()
    let workspace = BastionID.make()
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
    snapshot.projects = [.with {
        $0.projectID = project
        $0.organizationID = organization
        $0.name = "Library"
        $0.kind = .folder
    }]
    snapshot.workspaces = [.with {
        $0.workspaceID = workspace
        $0.projectID = project
        $0.name = "Review"
        $0.state = .ready
        $0.createdMs = 1_794_493_380_000
    }]
    try await withFixApp(snapshot: snapshot, answer: { _ in nil }) { app, host in
        let owner = host.controller
        owner.feed.attach(app, visibility: { _ in true })
        try await a35Until("the live workspace appears") {
            app.hosts["rec-box"]?.work.workspaces.first?.workspaceID == workspace
        }
        app.work.show(workspaceID: workspace, onHost: "rec-box")
        host.rootView.layoutSubtreeIfNeeded()
        let bar = owner.palette
        bar.open("?show=feed:feed-header", animated: false)
        #expect(bar.items.count == 1 && bar.items.first?.label.contains("Review") == true)
        bar.runSelected()
        let id = WorkspaceFeedPanel.id
        #expect(!bar.isOpen && owner.dock.model.group(holding: id)?.active == id)
    }
}
