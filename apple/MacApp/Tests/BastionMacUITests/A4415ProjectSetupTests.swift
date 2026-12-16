import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4415ProjectSetupTests {
    private let project = AgentsProject.ID(hostID: "rec-box", projectID: BastionID.make())

    private func withProject(
        _ layout: PageLayout, _ run: @MainActor (AppModel, DashboardController, DashboardHub) async throws -> Void
    ) async throws {
        let organization = BastionID.make()
        let snapshot = BNHostSnapshot.with { host in
            host.organizations = [.with {
                $0.organizationID = organization
                $0.name = "Studio"
                $0.createdMs = 1
            }]
            host.projects = [.with {
                $0.projectID = project.projectID
                $0.organizationID = organization
                $0.name = "Calendar"
                $0.kind = .git
                $0.createdMs = 2
            }]
        }
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .listChatTools, .checkAgent, .beginMcpLogin, .finishMcpLogin, .reconnectMcpServer,
                 .upsertMcpServer, .setMcpSecret, .removeMcpServer, .setToolState, .updateOrganization, .updateProject:
                Issue.record("Unexpected tool read or change")
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("the project snapshot") {
                app.hosts[project.hostID]?.work.projects.first?.projectID == project.projectID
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
            app.openSettings = { _ in Issue.record("Unexpected Settings navigation") }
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
            try await run(app, board, hub)
            #expect(dock.controller.window?.isVisible == false)
            #expect(!app.loginRunning && app.serversPage == nil && app.serversQueue == nil)
        }
    }

    @Test(arguments: [PageLayout.classic, .notion])
    func a4415_emptyProjectOpensAgentsAtTheVerifiedMacOnce(_ layout: PageLayout) async throws {
        let application: NSObject = NSApplication.shared
        let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: field)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: field) }

        try await withProject(layout) { app, board, _ in
            @MainActor func button() -> AnyObject? {
                board.view.layoutSubtreeIfNeeded()
                var nodes: [AnyObject] = [board.view]
                var seen = [ObjectIdentifier: AnyObject]()
                while let node = nodes.popLast() {
                    guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
                    if node.accessibilityIdentifier?() == "home.project.tools.setup" { return node }
                    nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
                }
                return nil
            }
            var pages = [SettingsPageID]()
            app.openSettings = { pages.append($0) }
            let organization = app.work.settingsOrganization
            try await a35Until("the empty server action") { button() != nil && !board.model.needsYou.cover.covered }
            #expect(button()?.accessibilityLabel?()?.contains("Set up MCP servers on Box…") == true)
            #expect(app.serversFocus == 0 && pages.isEmpty)
            try #require(button()?.accessibilityPerformPress?() == true)
            try await a35Until("the Agents page") { pages == [.agents] }
            #expect(app.chat.part5.agentsHost == project.hostID && app.serversFocus == 1)
            #expect(app.work.settingsOrganization == organization && board.model.page == .overview)
        }
    }

    @Test func a4415_staleEmptyReportCannotOpenSettings() async throws {
        try await withProject(.classic) { app, board, hub in
            let item = try #require(HomeProjectSummary.make(hosts: app.work.hosts(), machines: [], rows: []).first)
            let id = project.hostID
            let original = try #require(app.hosts[id])
            let owner = try #require(board.model.owner)
            let visit = UUID()
            hub.watchProject(project, visit: visit)
            let setup = try #require(hub.setupServers(item, visit: visit))
            let cover = NSView(frame: owner.root.bounds)
            owner.root.addSubview(cover)
            #expect(PageCover.isCovered(board.view, in: board.view.visibleRect))
            setup()
            cover.removeFromSuperview()
            let replacement = BastionID.make()
            for change: (inout AppModel.Host) -> Void in [
                { $0.connectionState = .disconnected },
                { $0.record.firstHostID = replacement; $0.welcomeHostID = replacement },
                { $0.work.projects[0].createdMs += 1 },
                { $0.work.organizations[0].createdMs += 1 },
                { $0.work.projects.append(original.work.projects[0]) }
            ] {
                var changed = original
                change(&changed)
                app.hosts[id] = changed
                setup()
                app.hosts[id] = original
            }
            app.order.append(id)
            setup()
            app.order.removeLast()
            let lookup = try #require(NeedsYouWork.of(board.model))
            NeedsYouWork.register(NeedsYouWork(model: board.model, source: .app(app)), for: board.model)
            setup()
            NeedsYouWork.register(lookup, for: board.model)
            hub.settingsApp = { nil }
            setup()
            hub.settingsApp = { [weak app] in app }
            app.hosts[id]?.tools.apply(snapshot: .with {
                $0.mcpServers = [.with { $0.serverID = BastionID.make(); $0.name = "docs"; $0.state = .ready }]
            })
            setup()
            hub.refresh()
            #expect(hub.setupServers(item, visit: visit) == nil)
            // The original and the fixture host share their ToolsStore.
            original.tools.apply(snapshot: .init())
            hub.refresh()
            setup()
            let next = try #require(hub.setupServers(item, visit: visit))
            hub.watchProject(project, visit: UUID())
            next()
            #expect(app.serversFocus == 0)
        }
    }
}
