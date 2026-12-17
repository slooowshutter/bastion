import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4610Scene {
    let first = BastionID.make()
    let second = BastionID.make()
    let target = BastionID.make()
    let current = BastionID.make()
    let visible = Shared(true)

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make()
        let project = BastionID.make()
        let start: UInt64 = 1_794_493_380_000
        var source = BNHostSnapshot()
        source.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        source.projects = [.with {
            $0.projectID = project
            $0.organizationID = organization
            $0.name = "Billing"
            $0.kind = .folder
            $0.createdMs = start
        }]
        source.workspaces = [first, second].map { id in
            .with {
                $0.projectID = project
                $0.workspaceID = id
                $0.name = id == first ? "Invoices" : "Receipts"
                $0.state = .ready
                $0.createdMs = start + 1
            }
        }
        source.chats = [target, current].map { id in
            .with {
                $0.workspaceID = first
                $0.chatID = id
                $0.title = id == target ? "Review" : "Discuss"
                $0.agent = "codex"
                $0.createdMs = start + 2
                $0.activeMs = start + 3
            }
        }
        return source
    }

    @MainActor func run(
        _ test: @MainActor (AppModel, DockAppHost, WorkspaceFeedPanel, DashboardAgent) async throws -> Void
    ) async throws {
        let reads = Shared(0)
        try await withFixApp(snapshot: snapshot, answer: { command in
            if case .usageQuery(let query) = command.body, query.groupBy == [.workspace, .turn] { reads.change { $0 += 1 } }
            if case .readBranchCommits = command.body { reads.change { $0 += 1 } }
            return nil
        }) { app, host in
            try await a35Until("The two chats are available") { app.hosts["rec-box"]?.work.chats.count == 2 }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in visible.value })
            app.chat.show(current, inWorkspace: first)
            app.work.show(workspaceID: first, onHost: "rec-box")
            panel.layout = .timeline
            panel.open()
            host.rootView.layoutSubtreeIfNeeded()
            try await a35Until("The paired Feed is visible") { panel.figures.display?.check != nil }
            try #require(app.chat.shown?.chatID == current)
            let agent = try #require(panel.feed?.history.first(where: { $0.chatID == target })?.agent)
            try await test(app, host, panel, agent)
            #expect(reads.value == 0)
        }
    }
}

@MainActor private func a4610Button(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4610_ordinaryStartAndActivityButtonsOpenTheDisplayedTab() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    for row in ["start", "activity"] {
        let scene = A4610Scene()
        try await scene.run { app, host, _, agent in
            let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
            view.frame = NSRect(x: 0, y: 0, width: 720, height: 1_200)
            let id = "feed.open." + row + "/" + scene.target
            try await a35Until("The chat link is rendered") { a4610Button(view, id) != nil }
            try #require(a4610Button(view, id)?.accessibilityPerformPress?() == true)
            let tab = DockChatHost.panelID(scene.target)
            try await a35Until("The displayed chat tab is active") { host.dockView.model.group(holding: tab)?.active == tab }
            #expect(app.chat.shown == AgentsLink.shown(agent))
        }
    }
}

@MainActor @Test func a4610_duplicateAndRecycledChatIDsCannotRetargetARow() async throws {
    let scene = A4610Scene()
    try await scene.run { app, _, panel, agent in
        let rows = try #require(app.hosts["rec-box"]?.work.chats)
        let index = try #require(rows.firstIndex { $0.chatID == scene.target })
        let original = panel.chatAction()
        var duplicate = rows[index]
        duplicate.workspaceID = scene.second
        app.hosts["rec-box"]?.work.chats.append(duplicate)
        original(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        panel.follow()
        let ambiguous = panel.chatAction()
        app.hosts["rec-box"]?.work.chats = rows
        panel.follow()
        ambiguous(agent)
        #expect(app.chat.shown?.chatID == scene.current)

        let reused = panel.chatAction()
        app.hosts["rec-box"]?.work.chats[index].nativeSessionID = "replacement"
        reused(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        panel.follow()
        app.hosts["rec-box"]?.work.chats = rows
        panel.follow()
        reused(agent)
        #expect(app.chat.shown?.chatID == scene.current)

        let retained = panel.chatAction()
        app.hosts["rec-box"]?.work.chats[index].createdMs += 1
        retained(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        app.hosts["rec-box"]?.work.chats = rows
        panel.follow()
        panel.chatAction()(agent)
        #expect(app.chat.shown?.chatID == scene.target)
    }
}

@MainActor @Test func a4610_coverageAndHostReplacementBlockNavigation() async throws {
    let scene = A4610Scene()
    try await scene.run { app, host, panel, agent in
        let retained = panel.chatAction()
        host.workShell.setSheet(NSView())
        try #require(host.controller.root.hasSheet)
        retained(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        host.workShell.setSheet(nil)
        host.controller.palette.open(">Workspace", animated: false)
        try #require(host.controller.palette.isOpen)
        panel.chatAction()(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        host.controller.palette.close()

        let original = try #require(app.hosts["rec-box"])
        let replacement = try await a923Connect(A923Host())
        let paired = panel.chatAction()
        app.hosts["rec-box"]?.welcomeHostID = "another-machine"
        paired(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        app.hosts["rec-box"] = original
        app.hosts["rec-box"]?.connection = replacement
        paired(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        panel.follow()
        app.hosts["rec-box"] = original
        panel.follow()
        await replacement.stop()
        paired(agent)
        #expect(app.chat.shown?.chatID == scene.current)
    }
}

@MainActor @Test func a4610_hiddenAndReturnedVisitsRetireRetainedLinks() async throws {
    let scene = A4610Scene()
    try await scene.run { app, host, panel, agent in
        let visible = panel.chatAction()
        scene.visible.value = false
        panel.follow()
        visible(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        scene.visible.value = true
        panel.follow()
        visible(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        let first = panel.chatAction()
        app.work.show(workspaceID: scene.second, onHost: "rec-box")
        panel.open()
        try #require(panel.feed?.key.workspaceID == scene.second)
        app.chat.show(scene.current, inWorkspace: scene.first)
        app.work.show(workspaceID: scene.first, onHost: "rec-box")
        panel.open()
        host.rootView.layoutSubtreeIfNeeded()
        try await a35Until("The first Feed is active again") { panel.figures.display?.check != nil }
        try #require(app.chat.shown?.chatID == scene.current)
        first(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        let key = try #require(panel.feed?.key)
        let unfiltered = panel.chatAction()
        panel.selectActivity(.code, in: key)
        panel.selectActivity(.all, in: key)
        unfiltered(agent)
        #expect(app.chat.shown?.chatID == scene.current)
        panel.chatAction()(agent)
        #expect(app.chat.shown?.chatID == scene.target)
    }
}

@MainActor @Test func a4610_standaloneFixtureStillOpensTheChat() throws {
    let owner = try Fixture.dockWindow(style: StyleModel(defaults: MemoryDefaults()))
    defer { owner.close() }
    owner.feed.open()
    let agent = try #require(owner.feed.feed?.history.compactMap(\.agent).first)
    owner.feed.chatAction()(agent)
    let tab = DockChatHost.panelID(agent.id)
    #expect(owner.dock.model.group(holding: tab)?.active == tab)
    #expect(owner.chat?.shown == AgentsLink.shown(agent))
}
