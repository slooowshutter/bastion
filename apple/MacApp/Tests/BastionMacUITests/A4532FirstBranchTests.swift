import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4532_onlyTheChosenMacAndLiveBranchCanSupplyProjectFacts() async throws {
    let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio"; $0.createdMs = 1 }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.organizationID = owner.organizationID
        $0.name = "Invoices"
        $0.createdMs = 2
        $0.kind = .git
        $0.settings.baseBranch = "main"
    }
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.name = "Billing"
        $0.branch = "feature/summary"
        $0.state = .ready
        $0.createdMs = 3
    }
    let snapshot = BNHostSnapshot.with { $0.organizations = [owner]; $0.projects = [project] }
    try await withFixApp(snapshot: snapshot, answer: { _ in nil }) { app, dock in
        // AppWindow attaches the feed before Review receives its first Git snapshot.
        dock.controller.feed.attach(app)
        let mac = "rec-box"
        let setup = app.getStarted
        try await a35Until("the owner project is available") { app.hosts[mac]?.work.projects == [project] }
        setup.send(.choose(machineID: mac))
        setup.send(.open(.project))
        try await a35Until("first workspace remains available") { setup.firstWorkspace != nil }
        #expect(setup.model.facts.projectBranch == nil && setup.model.facts.projectChanges == nil)
        let original = try #require(app.hosts[mac])
        var current = original
        current.work.workspaces = [workspace]
        app.hosts[mac] = current
        setup.refresh()
        #expect(setup.firstWorkspace == nil)
        #expect(setup.model.facts.projectBranch == workspace.branch)
        #expect(setup.model.facts.projectChanges == nil)
        app.work.show(workspaceID: workspace.workspaceID, onHost: mac)
        dock.rootView.layoutSubtreeIfNeeded()
        var git = BNGitState.with { $0.branch = workspace.branch; $0.linesAdded = 7; $0.linesRemoved = 2 }
        app.review.receive(.state(workspaceID: workspace.workspaceID, git), from: mac)
        setup.refresh()
        #expect(setup.model.facts.projectChanges == "+7 −2")
        let image = try Snapshotter.png(of: setup.view, size: NSSize(width: 420, height: 680), scale: 1)
        #expect(!image.isEmpty)
        git.branch = "old"
        app.review.receive(.state(workspaceID: workspace.workspaceID, git), from: mac)
        setup.refresh()
        #expect(setup.model.facts.projectChanges == nil)

        @MainActor func hidden(_ edit: (inout AppModel.Host) -> Void) {
            var changed = current
            edit(&changed)
            app.hosts[mac] = changed
            setup.refresh()
            #expect(setup.model.facts.projectBranch == nil && setup.model.facts.projectChanges == nil)
        }
        hidden { $0.work.workspaces.append(workspace) }
        hidden { $0.work.workspaces[0].branch = "feature\u{202e}bad" }
        hidden { $0.work.workspaces[0].state = .moving }
        hidden { $0.connectionState = .disconnected }
        hidden { $0.welcomeHostID = "replaced" }
        app.hosts[mac] = original
    }
}
