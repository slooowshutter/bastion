import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private let a4297Host = "rec-box"

@MainActor private func a4297Scene(
    _ check: @MainActor (AppModel, DockWindowController, WorkState) throws -> Void
) async throws {
    let calls = Shared(0)
    try await withFixApp(answer: { request in
        switch request.body {
        case .readPullRequest, .refreshPullRequest, .preparePullMerge, .confirmPullMerge, .mergePullRequest,
             .createPullRequest, .pushBranch, .sendPrompt, .createChat, .readBranchCommits:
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
        board.model.clock = { a959Now }
        try await a35Until("the in-memory Mac") { app.hosts[a4297Host]?.state.epoch != nil }
        var state = WorkState()
        let project = BastionID.make(), org = BastionID.make(), login = BastionID.make()
        state.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.gitLoginID = login }]
        state.gitLogins = [.with { $0.gitLoginID = login; $0.state = .loggedIn; $0.account = "studio" }]
        state.projects = [.with {
            $0.projectID = project; $0.organizationID = org; $0.name = "Alpine"; $0.icon.lookedMs = a959NowMs
            $0.kind = .git; $0.createdMs = 1; $0.originURL = "https://github.com/studio/alpine.git"
            $0.settings.baseBranch = "main"
        }]
        for name in ["Base", "Peak", "Camp", "Map", "Pass"] {
            var space = a959Workspace(BastionID.make(), name)
            space.projectID = project
            space.branch = "feature/" + name.lowercased()
            state.workspaces.append(space)
        }
        func add(_ index: Int, _ title: String, _ minutes: UInt64) {
            var chat = a959Chat(BastionID.make(), state.workspaces[index].workspaceID, state: .idle, minutesAgo: minutes)
            chat.title = title
            state.chats.append(chat)
        }
        add(0, "In front", 0)
        add(0, "Older", 7)
        add(0, "Newer", 5)
        add(1, "Solo route", 0)
        // The host is one minute ahead. The latest valid chat is thirty seconds old.
        state.chats[3].activeMs += 30_000
        add(2, "Old plan", 6)
        add(2, "Last plan", 1)
        add(3, "Snow", 2)
        add(4, "Beyond limit", 3)
        let id = state.workspaces[3].workspaceID
        var progress = a1712Progress(id, .readyForPr, .you, next: "Verify")
        progress.left = ["agent_done", "committed", "questions", "pr_open", "merge"].map { step in
            .with { $0.id = step; $0.state = step == "pr_open" || step == "merge" ? .notDone : .done }
        }
        state.progress[id] = progress
        app.hosts[a4297Host]?.work = state
        app.hosts[a4297Host]?.clockOffset = 60
        defer { owner.palette.close() }
        try check(app, owner, state)
        #expect(!window.isVisible && !window.isKeyWindow && window.attachedSheet == nil)
        #expect(calls.value == 0)
    }
}

@MainActor private func a4297Pick(_ bar: PaletteController) throws {
    bar.open(">suggested and recent", animated: false)
    try #require(bar.items.first?.key == "palette.suggested")
    bar.runSelected()
    try #require(!bar.step.isRoot && bar.text.isEmpty)
}

@MainActor @Test func a4297_otherChatsThenLatestOfThreeOtherWorkspacesAndOnlyStaticHistory() async throws {
    try await a4297Scene { app, owner, state in
        let bar = owner.palette
        app.work.show(workspaceID: state.workspaces[0].workspaceID, onHost: a4297Host)
        owner.root.layoutSubtreeIfNeeded()
        try #require(app.chat.shown?.chatID == state.chats[0].chatID)
        try a4297Pick(bar)
        #expect(bar.items.first?.group == "Suggested" && bar.items.first?.label == "Review Create PR for Map")
        let recent = bar.items.filter { $0.group == "Recent" }
        #expect(recent.map(\.label) == ["Newer", "Older", "Peak", "Camp", "Map"])
        #expect(recent.map(\.detail) == ["Base", "Base", "Solo route", "Last plan", "Snow"])
        bar.setText("last plan")
        try #require(bar.items.count == 1 && bar.items.first?.label == "Camp")
        let row = try #require(bar.card?.list.accessibilitySelectedRows()?.first as? NSAccessibilityElement)
        try #require(row.accessibilityPerformPress())
        #expect(!bar.isOpen && app.work.selectedWorkspaceID == state.workspaces[2].workspaceID)
        #expect(app.chat.shown?.chatID == state.chats[5].chatID)
        #expect(bar.recentCommands == ["palette.suggested"])
        #expect(!row.accessibilityPerformPress())
        bar.open(">", animated: false)
        #expect(bar.items.first?.group == "Recently used" && bar.items.first?.key == "palette.suggested")
        #expect(!bar.items.contains { $0.group == "Recent" || $0.group == "Suggested" })
    }
}

@MainActor @Test func a4297_stepLifetimeAndSingleChatAccessDoNotChangeNormalSearchOrBypassReview() async throws {
    try await a4297Scene { app, owner, state in
        let bar = owner.palette
        bar.open("Solo route", animated: false)
        #expect(!bar.items.contains { $0.glyph == .content(.chat) })
        try a4297Pick(bar)
        let review = try #require(bar.items.first { $0.group == "Suggested" })
        let solo = try #require(bar.items.first { $0.detail == "Solo route" })
        bar.back()
        review.run()
        #expect(bar.step.isRoot && bar.text == ">" && app.work.selected == nil)
        try a4297Pick(bar)
        bar.setText("solo")
        solo.run()
        #expect(bar.isOpen && app.work.selected == nil)
        bar.setText("create pr")
        try #require(bar.items.count == 1 && bar.items.first?.group == "Suggested")
        let login = state.gitLogins
        app.hosts[a4297Host]?.work.gitLogins = []
        bar.runSelected()
        #expect(bar.isOpen && app.work.selected == nil)
        app.hosts[a4297Host]?.work.gitLogins = login
        bar.update()
        bar.runSelected()
        #expect(!bar.isOpen && app.work.selectedWorkspaceID == state.workspaces[3].workspaceID)
        #expect(bar.recentCommands == ["palette.suggested"])
    }
}

@MainActor @Test func a4297_invalidTimesDuplicateTargetsAndReconnectionsRetireTheOriginalPick() async throws {
    try await a4297Scene { app, owner, state in
        let bar = owner.palette
        let original = try #require(app.hosts[a4297Host])
        let epoch = try #require(original.state.epoch)
        try a4297Pick(bar)
        bar.setText("solo route")
        try #require(bar.items.count == 1)
        let row = try #require(bar.items.first)
        try #require(row.contentAvailable?() == true)
        for edit: (inout AppModel.Host) -> Void in [
            { $0.work.workspaces.append(state.workspaces[1]) }, { $0.work.chats.append(state.chats[3]) },
            { $0.work.workspaces[1].archivedMs = 1 }, { $0.work.workspaces[1].moveID = "started" },
            { $0.clockOffset = 0 }, { $0.verifiedClockOffset = nil }, { $0.state.epoch = epoch &+ 1 },
            { $0.connectionState = .disconnected }
        ] {
            var changed = original
            edit(&changed)
            app.hosts[a4297Host] = changed
            #expect(row.contentAvailable?() == false)
            row.run()
            #expect(bar.isOpen && app.work.selected == nil)
            app.hosts[a4297Host] = original
        }
        app.hosts[a4297Host]?.work.workspaces.append(state.workspaces[1])
        bar.update()
        #expect(bar.items.isEmpty)
        app.hosts[a4297Host] = original
        bar.update()
        try #require(bar.items.count == 1)
        bar.runSelected()
        #expect(!bar.isOpen && app.chat.shown?.chatID == state.chats[3].chatID)
    }
}
