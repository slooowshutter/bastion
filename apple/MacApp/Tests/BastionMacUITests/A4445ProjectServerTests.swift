import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4445ProjectServerTests {
    private let project = AgentsProject.ID(hostID: "rec-box", projectID: BastionID.make())
    private let server = BNMcpServer.with {
        $0.serverID = BastionID.make()
        $0.name = "docs"
        $0.state = .ready
        $0.enabled = true
        $0.transport = .stdio
    }

    private func withProject(
        _ layout: PageLayout, _ check: @MainActor (AppModel, DashboardController, DashboardHub) async throws -> Void
    ) async throws {
        let org = BastionID.make()
        let snapshot = BNHostSnapshot.with { host in
            host.organizations = [.with { $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1 }]
            host.projects = [.with {
                $0.projectID = project.projectID
                $0.organizationID = org
                $0.name = "Calendar"
                $0.kind = .git
                $0.createdMs = 2
            }]
            host.mcpServers = [server]
        }
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .listChatTools, .checkAgent, .beginMcpLogin, .finishMcpLogin, .reconnectMcpServer,
                 .upsertMcpServer, .setMcpSecret, .removeMcpServer, .setToolState, .updateOrganization, .updateProject:
                Issue.record("Opening settings must not read or change tools")
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("The project's server inventory") {
                app.hosts[project.hostID]?.tools.servers == [server]
            }
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { layout }
            NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
            let source = DashboardToolsSource.app(app)
            DashboardToolsSource.register(source, for: model)
            let hub = try #require(source.hub)
            hub.settingsApp = { [weak app] in app }
            hub.openSettingsRow = { _, _ in Issue.record("Unexpected access review") }
            app.openLoginPage = { _ in Issue.record("Unexpected browser") }
            app.openSettings = { _ in Issue.record("Unexpected navigation") }
            dock.controller.window?.setContentSize(NSSize(width: 1100, height: 1300))
            if layout == .classic {
                board.open(page: .overview)
                model.showProjects()
            } else {
                dock.controller.home.show(page: .overview)
                model.titleProject = project
            }
            board.view.layoutSubtreeIfNeeded()
            try #require(board.view.window?.isVisible == false)
            let account = app.work.settingsOrganization
            try await check(app, board, hub)
            #expect(app.work.settingsOrganization == account && !app.loginRunning)
            #expect(app.serversPage == nil && app.serversQueue == nil && board.view.window?.isVisible == false)
        }
    }

    @Test(arguments: [PageLayout.classic, .notion])
    func a4445_addAnotherServerOpensOnlyThisMacInAgents(_ layout: PageLayout) async throws {
        let application: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: field) }

        try await withProject(layout) { app, board, _ in
            @MainActor func button(_ id: String) -> AnyObject? {
                board.view.layoutSubtreeIfNeeded()
                var nodes: [AnyObject] = [board.view]
                var seen = [ObjectIdentifier: AnyObject]()
                while let node = nodes.popLast() {
                    guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
                    if node.accessibilityIdentifier?() == id { return node }
                    nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            var pages = [SettingsPageID]()
            app.openSettings = { pages.append($0) }
            let add = "home.project.tools.add"
            try await a35Until("The populated server action") { button(add) != nil && !board.model.needsYou.cover.covered }
            #expect(button(add)?.accessibilityLabel?()?.contains("Add another server on Box…") == true)
            #expect(button("home.project.tools.setup") == nil)
            #expect(app.serversFocus == 0 && pages.isEmpty)
            try #require(button(add)?.accessibilityPerformPress?() == true)
            try await a35Until("The Agents page") { pages == [.agents] }
            #expect(app.chat.part5.agentsHost == project.hostID && app.serversFocus == 1)
            #expect(board.model.page == .overview && app.hosts[project.hostID]?.tools.servers == [server])
        }
    }

    @Test func a4445_addRequiresTheSameVisitProjectMacAndPopulatedInventory() async throws {
        try await withProject(.classic) { app, board, hub in
            let item = try #require(HomeProjectSummary.make(hosts: app.work.hosts(), machines: [], rows: []).first)
            let id = project.hostID
            let original = try #require(app.hosts[id])
            let owner = try #require(board.model.owner)
            let visit = UUID()
            hub.watchProject(project, visit: visit)
            let add = try #require(hub.addAnotherServer(item, visit: visit))
            #expect(hub.setupServers(item, visit: visit) == nil)
            let cover = NSView(frame: owner.root.bounds)
            owner.root.addSubview(cover)
            #expect(PageCover.isCovered(board.view, in: board.view.visibleRect))
            add()
            cover.removeFromSuperview()
            let replacement = BastionID.make()
            for change: (inout AppModel.Host) -> Void in [
                { $0.connectionState = .disconnected },
                { $0.record.firstHostID = replacement; $0.welcomeHostID = replacement },
                { $0.work.projects[0].createdMs += 1 },
                { $0.work.organizations[0].createdMs += 1 }
            ] {
                var host = original
                change(&host)
                app.hosts[id] = host
                add()
                app.hosts[id] = original
            }
            var changed = server
            changed.state = .needsLogin
            original.tools.apply(snapshot: .with { $0.mcpServers = [changed] })
            add()
            hub.refresh()
            add()
            let next = try #require(hub.addAnotherServer(item, visit: visit))
            original.tools.apply(snapshot: .init())
            hub.refresh()
            next()
            #expect(hub.addAnotherServer(item, visit: visit) == nil)
            #expect(hub.setupServers(item, visit: visit) != nil)
            original.tools.apply(snapshot: .with { $0.mcpServers = [server] })
            hub.refresh()
            add()
            let restored = try #require(hub.addAnotherServer(item, visit: visit))
            hub.watchProject(project, visit: UUID())
            restored()
            #expect(app.serversFocus == 0)
        }
    }
}
