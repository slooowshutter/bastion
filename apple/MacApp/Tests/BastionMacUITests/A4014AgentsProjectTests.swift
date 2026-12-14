import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct ProjectPeer14: TransportDialer {
    let host: A949AppHost
    func dial() async throws -> any Transport { Peer(host: host, link: await host.accept()) }

    private struct Peer: Transport {
        let host: A949AppHost
        let link: Int
        func send(_ frame: Data) async throws { try await host.received(link, frame) }
        func receive() async throws -> Data? { await host.next(link) }
        func close() async { await host.cut(link) }
    }
}

private struct Catalog14 {
    let project = BastionID.make()
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let otherSpace = BastionID.make()
    let otherChat = BastionID.make()

    func snapshot(peer: Bool) -> BNHostSnapshot {
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.name = "Journal"
                $0.createdMs = 1_790_000_000_000; $0.kind = .git
            }]
            state.workspaces = [.with {
                $0.workspaceID = peer ? otherSpace : workspace; $0.projectID = project
                $0.name = peer ? "Drafts" : "Photos"; $0.branch = "captions"
                $0.createdMs = 1_790_000_010_000; $0.state = .ready
            }]
            state.chats = [.with {
                $0.workspaceID = peer ? otherSpace : workspace; $0.chatID = peer ? otherChat : chat
                $0.title = "Check captions"; $0.agent = "claude"; $0.state = .idle
                $0.createdMs = 1_790_000_020_000; $0.activeMs = $0.createdMs
            }]
        }
    }
}

@MainActor private struct Scene14 {
    let app: AppModel
    let dashboard: DashboardController
    let agent: DashboardAgent
    var model: DashboardModel { dashboard.model }
    var link: AgentsLink { AgentsLink.of(model) }
    var owner: DockWindowController? { model.owner }
    var action: AgentsProjectAction? { AgentsProjectAction(agent, in: model, link: link) }

    func node(_ id: String) -> AnyObject? {
        dashboard.view.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [dashboard.view]
        var seen = Set<ObjectIdentifier>()
        while let item = stack.popLast() {
            guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
            if item.accessibilityIdentifier?() == id { return item }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
}

@MainActor private func withAccess14(_ test: @MainActor () async throws -> Void) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }
    try await test()
}

@MainActor private func review14(_ layout: PageLayout, _ test: @MainActor (Scene14) async throws -> Void) async throws {
    try await withAccess14 { try await mounted14(layout, test) }
}

@MainActor private func mounted14(_ layout: PageLayout, _ test: @MainActor (Scene14) async throws -> Void) async throws {
    let catalog = Catalog14()
    let sent = Shared<[BNCommand]>([])
    try await withFixApp(snapshot: catalog.snapshot(peer: false), answer: { command in
        sent.change { $0.append(command) }
        return nil
    }) { app, dock in
        let peer = ProjectPeer14(host: A949AppHost(snapshot: catalog.snapshot(peer: true)))
        app.dialer = { _ in peer }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = "mirror"; record.name = "Studio Mac"; record.shortName = "studio"
        record.firstHostID = "host-home"
        try await app.addHost(record)
        try await a35Until("the same project name and ID on both Macs") {
            app.work.hosts().count(where: { $0.work.projects.first?.projectID == catalog.project }) == 2
        }
        dock.controller.attachDashboard()
        let dashboard = try #require(dock.controller.dashboard)
        let model = dashboard.model
        model.registeredApp = { [weak app] in app }
        model.layout = { layout }
        model.openChat = { _ in Issue.record("Opening a project changed the chat") }
        model.needsYou.send = { _, _, done in Issue.record("A project link sent an answer"); done(nil) }
        app.chat.show(catalog.otherChat, inWorkspace: catalog.otherSpace)
        app.work.show(workspaceID: catalog.otherSpace, onHost: record.id)
        app.chat.follow()
        app.chat.setDraft("Existing words", of: catalog.otherChat)
        let selected = try #require(app.work.selected)
        let shown = try #require(app.chat.shown)
        dock.controller.window?.setContentSize(NSSize(width: layout == .classic ? 1512 : 1120, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: layout == .classic)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let agent = try #require(AgentsData.agent(catalog.chat, in: model.state))
        let scene = Scene14(app: app, dashboard: dashboard, agent: agent)
        let project = try #require(agent.project)
        #expect(project.id.hostID == "rec-box" && project.id.projectID == selected.workspace.projectID)
        #expect(shown.hostID == "mirror" && shown.chatID == catalog.otherChat)
        scene.link.focus(project.id)
        try #require(scene.link.pin(agent, in: model.state))
        try await a923Until("verified project in the agent monitor") {
            dock.rootView.layoutSubtreeIfNeeded()
            return scene.node(AgentsID.monitor + ".project")?.accessibilityLabel?() == "Open project Journal on Box in Home"
        }
        let sidebar = (dock.controller.workShell?.view.list as? WorkPanelView)?.sidebar
        let originalFilter = sidebar?.projectID
        let watches = app.chat.followedChats
        try await test(scene)
        #expect(app.work.selected == selected && app.chat.shown == shown)
        #expect(app.chat.draft(of: catalog.otherChat) == "Existing words")
        #expect(scene.link.projectID == project.id && sidebar?.projectID == originalFilter)
        #expect(app.chat.followedChats == watches)
        for command in sent.value + (await peer.host.commands) {
            switch command.body {
            case .sendPrompt, .answerApproval, .createChat, .openProject:
                Issue.record("A project link sent a command")
            default: break
            }
        }
    }
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a4014_openTheReviewedProjectOnItsOwnMacAndKeepTheSelectedWorkspace(_ layout: PageLayout) async throws {
    try await review14(layout) { scene in
        let before = try #require(scene.action)
        let visit = scene.link.accessVisit
        let project = try #require(scene.agent.project)
        #expect(!before.open(visible: false))
        let element = try #require(scene.node(AgentsID.monitor + ".project"))
        try #require(element.accessibilityPerformPress?() == true)
        try await a923Until("Home has the exact selected project") {
            scene.owner?.home.isOn == true && scene.model.page == .overview && scene.node("home.projects") != nil
        }
        #expect(scene.model.titleProject == project.id)
        #expect(!scene.link.arming.isArmed && scene.link.accessVisit != visit)
        #expect(!before.open(visible: true))
        let view = scene.dashboard.view
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a4014-\(layout.rawValue).png")
    }
}

@MainActor @Test func a4014_coverReplacedMacLostProjectAndOldVisitsCannotNavigate() async throws {
    try await review14(.classic) { scene in
        let action = try #require(scene.action)
        let id = scene.agent.hostID
        let host = try #require(scene.app.hosts[id])
        let owner = try #require(scene.owner)
        let cover = NSView(frame: owner.root.bounds)
        owner.root.addSubview(cover)
        #expect(!action.open(visible: true))
        cover.removeFromSuperview()
        scene.link.accessCover?.look()
        var chief = scene.agent
        chief.isChief = true
        #expect(AgentsProjectAction(chief, in: scene.model, link: scene.link) == nil)
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.projects.removeAll() },
            { $0.work.projects.append(host.work.projects[0]) },
            { $0.work.projects[0].chief = true },
            { $0.work.projects[0].createdMs += 1 },
            { $0.work.projects[0].name = "Other" },
            { $0.work.chats[0].createdMs += 1 },
            { $0.work.workspaces[0].moveID = BastionID.make() },
            { $0.record.firstHostID = BastionID.make() }
        ] {
            var changed = host
            change(&changed)
            scene.app.hosts[id] = changed
            #expect(!action.open(visible: true))
            scene.app.hosts[id] = host
        }
        let original = try #require(scene.agent.project)
        scene.link.focus(nil)
        scene.link.focus(original.id)
        try #require(scene.link.pin(scene.agent, in: scene.model.state))
        #expect(!action.open(visible: true))
        #expect(scene.model.page == .agents && scene.model.titleProject == nil)
    }
}

@MainActor @Test(arguments: [PageLayout.classic, .notion])
func a4014_unverifiedProjectIsOnlyTextAndTheFollowedRequestStaysArmed(_ layout: PageLayout) async throws {
    try await withAccess14 {
        try await a3725Scene { scene in
            scene.model.layout = { layout }
            scene.model.refresh()
            let agent = try scene.agent
            let request = try scene.current()
            try await a923Until("a readable project and armed request") {
                scene.control("project") != nil && scene.link.isArmed(request, of: agent)
            }
            #expect(AgentsProjectAction(agent, in: scene.model, link: scene.link) == nil)
            #expect(scene.control("project")?.accessibilityPerformPress?() != true)
            #expect(scene.link.isArmed(request, of: agent))
            #expect(scene.model.page == .agents && scene.model.titleProject == nil)
            #expect(await scene.wire.host.commands.isEmpty)
        }
    }
}
