import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4273Visit(
    _ check: @MainActor (AppModel, DockWindowController, WorkState) throws -> Void
) async throws {
    let calls = Shared(0)
    try await withFixApp(answer: { request in
        switch request.body {
        case .readPullRequest, .refreshPullRequest, .preparePullMerge, .confirmPullMerge, .mergePullRequest,
             .createPullRequest, .pushBranch, .sendPrompt, .readBranchCommits:
            calls.change { $0 += 1 }
        default: break
        }
        return nil
    }) { app, host in
        let owner = host.controller
        let window = try #require(owner.window)
        try #require(!window.isVisible && !window.isKeyWindow)
        owner.feed.attach(app)
        let board = try #require(owner.dashboard)
        board.model.registeredApp = { [weak app] in app }
        try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.state.epoch != nil }
        let organization = BastionID.make(), project = BastionID.make(), login = BastionID.make()
        var state = WorkState()
        state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio"; $0.gitLoginID = login }]
        state.gitLogins = [.with { $0.gitLoginID = login; $0.state = .loggedIn; $0.account = "studio" }]
        state.projects = [.with {
            $0.projectID = project; $0.organizationID = organization; $0.name = "Alpine"
            $0.kind = .git; $0.createdMs = 1; $0.originURL = "https://github.com/studio/alpine.git"
            $0.settings.baseBranch = "main"
        }]
        for (index, stage) in [BNWorkspaceStage.readyToMerge, .readyForPr, .inReview, .building, .merged].enumerated() {
            let id = BastionID.make()
            var space = a959Workspace(id, "Summit \(index)")
            space.branch = "feature/caf\u{e9}-\(index)"
            space.projectID = project
            state.workspaces.append(space)
            var progress = a1712Progress(id, stage, .you, next: "Verify")
            progress.left = ["agent_done", "committed", "questions", "pr_open", "merge"].map { step in
                .with {
                    $0.id = step
                    $0.state = .done
                    if step == "pr_open" || step == "merge" {
                        if stage != .readyForPr { $0.url = "https://github.com/studio/alpine/pull/12" }
                        if stage == .readyForPr || step == "merge" { $0.state = .notDone }
                    }
                }
            }
            state.progress[id] = progress
        }
        app.hosts["rec-box"]?.work = state
        owner.home.show(page: .overview)
        defer { owner.palette.close() }
        try check(app, owner, state)
        #expect(!window.isVisible && !window.isKeyWindow && window.attachedSheet == nil)
        #expect(calls.value == 0)
    }
}

@MainActor @Test func a4273_findAllThreeVerifiedStagesAndOpenOnlyTheSelectedWorkspace() async throws {
    try await a4273Visit { app, owner, state in
        let bar = owner.palette
        let recent = bar.recentCommands
        bar.open(">", animated: false)
        let initial = bar.items.map(\.key)
        #expect(!initial.contains { $0.hasPrefix("shipping:") })
        bar.setText(">   ")
        #expect(bar.items.map(\.key) == initial)
        bar.setText(">summit alpine box")
        try #require(bar.items.count == 3)
        #expect(Set(bar.items.map(\.label)) == ["Review merge for Summit 0", "Review Create PR for Summit 1", "Review PR for Summit 2"])
        #expect(bar.items.allSatisfy { $0.aside == .text("Box") && !$0.detailHits.isEmpty && !$0.hits.isEmpty })
        #expect(owner.home.isOn && bar.recentCommands == recent)
        let candidate = try #require(bar.items.firstIndex { $0.label == "Review Create PR for Summit 1" })
        bar.move(candidate)
        let row = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
        #expect(row.accessibilityLabel()?.contains("Alpine · feature/caf\u{e9}-1, Box") == true)
        try #require(row.accessibilityPerformPress())
        #expect(!bar.isOpen && !owner.home.isOn)
        #expect(app.work.selected?.hostID == "rec-box" && app.work.selected?.workspace == state.workspaces[1])
        #expect(!row.accessibilityPerformPress() && bar.recentCommands == recent)
    }
}

@MainActor @Test func a4273_missingOrAmbiguousFactsDoNotOfferShipping() async throws {
    try await a4273Visit { app, owner, state in
        let bar = owner.palette
        let id = state.workspaces[0].workspaceID
        let edits: [(inout WorkState) -> Void] = [
            { $0.gitLogins = [] }, { $0.gitLogins.append(state.gitLogins[0]) },
            { $0.organizations[0].gitLoginID = "" }, { $0.projects[0].chief = true },
            { $0.workspaces[0].archivedMs = 10 }, { $0.workspaces[0].moveID = "move" },
            { $0.workspaces[0].branch = "broken ref" }, { $0.workspaces.append(state.workspaces[0]) },
            { $0.projects.append(state.projects[0]) }, { $0.organizations.append(state.organizations[0]) },
            { $0.progress[id]?.left.removeAll() }, { $0.progress[id]?.workspaceID = state.workspaces[1].workspaceID }
        ]
        for edit in edits {
            var changed = state
            edit(&changed)
            app.hosts["rec-box"]?.work = changed
            bar.open(">merge summit", animated: false)
            #expect(!bar.items.contains { $0.key.hasPrefix("shipping:") })
        }
        #expect(owner.home.isOn)
    }
}

@MainActor @Test func a4273_revalidateTheCommandVisitConnectionAndExactBranchBeforeLeavingHome() async throws {
    try await a4273Visit { app, owner, state in
        let bar = owner.palette
        let host = try #require(app.hosts["rec-box"])
        bar.open(">merge summit", animated: false)
        let item = try #require(bar.items.first { $0.key.hasPrefix("shipping:") })
        try #require(item.contentAvailable?() == true)
        for edit: (inout AppModel.Host) -> Void in [
            { $0.work.workspaces[0].branch = "feature/cafe\u{301}-0" },
            { $0.work.workspaces[0].createdMs += 1 },
            { $0.work.projects[0].createdMs += 1 },
            { $0.work.gitLogins[0].account = "replaced" },
            { $0.state.epoch = 2 }, { $0.connectionState = .disconnected }
        ] {
            var changed = host
            edit(&changed)
            app.hosts["rec-box"] = changed
            #expect(item.contentAvailable?() == false)
            item.run()
            #expect(bar.isOpen && owner.home.isOn)
            app.hosts["rec-box"] = host
        }
        let cover = NSView(frame: owner.root.bounds)
        owner.root.addSubview(cover)
        item.run()
        cover.removeFromSuperview()
        #expect(bar.isOpen)
        owner.window?.makeFirstResponder(nil)
        item.run()
        #expect(bar.isOpen)
        bar.open(">merge summit", animated: false)
        item.run()
        #expect(bar.isOpen && owner.home.isOn)
        bar.runSelected()
        #expect(!bar.isOpen && app.work.selected?.workspace == state.workspaces[0])
    }
}
