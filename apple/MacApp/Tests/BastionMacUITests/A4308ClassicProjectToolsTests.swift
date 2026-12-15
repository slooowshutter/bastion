import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4308Projects: Sendable {
    let owner = BastionID.make()
    let previous = BastionID.make()
    let project = BastionID.make()
    var key: AgentsProject.ID { .init(hostID: "rec-box", projectID: project) }
    var selected: OrganizationRef { .init(hostID: key.hostID, organizationID: owner) }
    var original: OrganizationRef { .init(hostID: key.hostID, organizationID: previous) }

    @MainActor func run(_ test: @MainActor (AppModel, DashboardController, DashboardHub) async throws -> Void) async throws {
        let snapshot = BNHostSnapshot.with {
            $0.organizations = [
                .with { $0.organizationID = previous; $0.name = "Personal"; $0.createdMs = 1 },
                .with { $0.organizationID = owner; $0.name = "Studio"; $0.createdMs = 2 }
            ]
            $0.projects = [.with {
                $0.projectID = project; $0.name = "Calendar"; $0.organizationID = owner; $0.kind = .git; $0.createdMs = 3
            }]
            $0.mcpServers = [.with {
                $0.serverID = BastionID.make()
                $0.name = "docs"
                $0.enabled = true
                $0.transport = .http
                $0.auth = .oauth
                $0.url = "https://docs.example.invalid/mcp"
                $0.state = .needsLogin
                $0.error = "The login expired. Log in again."
            }]
        }
        try await withFixApp(snapshot: snapshot, answer: { request in
            switch request.body {
            case .beginMcpLogin, .finishMcpLogin, .setToolState, .removeMcpServer, .upsertMcpServer,
                 .reconnectMcpServer, .updateOrganization, .updateProject:
                Issue.record("Unexpected tool or project change")
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("the live project") { app.work.hosts().first?.work.projects.first?.projectID == project }
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { .classic }
            let source = DashboardToolsSource.app(app)
            DashboardToolsSource.register(source, for: model)
            let hub = try #require(source.hub)
            hub.settingsApp = { [weak app] in app }
            hub.openSettingsRow = { _, _ in Issue.record("Unexpected access review") }
            app.openLoginPage = { _ in Issue.record("Unexpected browser") }
            NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
            app.work.send(OrganizationSettingsAction.choose(original))
            board.open(page: .overview)
            board.view.layoutSubtreeIfNeeded()
            try #require(board.isInFront && board.view.window?.isVisible == false)
            try await test(app, board, hub)
            #expect(dock.controller.window?.isVisible == false)
        }
    }
}

@MainActor @Test func a4308_classicProjectsAndTitleExposeOnlyTheVerifiedReviewRoutes() async throws {
    let application: NSObject = NSApplication.shared
    let field = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: field)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: field)
    defer { _ = application.perform(set, with: NSNumber(value: prior), with: field) }
    let scene = A4308Projects()
    try await scene.run { app, board, hub in
        let model = board.model
        @MainActor func button(_ name: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [board.view]
            var seen = [ObjectIdentifier: AnyObject]()
            while let element = nodes.popLast() {
                guard seen.updateValue(element, forKey: ObjectIdentifier(element)) == nil else { continue }
                if element.accessibilityIdentifier?() == "home.project.tools." + name { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        #expect(button("access") == nil && button("review.docs") == nil)
        model.showProjects()
        try await a35Until("Classic project tools") {
            button("review.docs") != nil && button("access") != nil && !model.needsYou.cover.covered
        }
        #expect(model.titleProject == nil && app.work.settingsOrganization == scene.original)
        #expect(button("review.docs")?.accessibilityLabel?()?.contains("Sign in again via Tools") == true)
        #expect(button("access")?.accessibilityLabel?()?.contains("Studio on Box") == true)
        var reviewed = [OrganizationRef]()
        hub.openSettingsRow = { [weak app] page, row in
            #expect(page == .account && row == OrganizationSettingsID.tools)
            if let ref = app?.work.settingsOrganization { reviewed.append(ref) }
        }
        try #require(button("access")?.accessibilityPerformPress?() == true)
        try await a35Until("Studio selected for review") { reviewed == [scene.selected] }
        model.leaveProjects()
        try await a35Until("Classic overview has no tool actions") { button("review.docs") == nil && button("access") == nil }
        model.titleProject = scene.key
        try await a35Until("tools on title selection") { button("review.docs") != nil && !model.needsYou.cover.covered }
        try #require(button("review.docs")?.accessibilityPerformPress?() == true)
        try await a35Until("exact server on the right Mac") {
            board.view.layoutSubtreeIfNeeded()
            return model.page == .tools && hub.highlighted(on: scene.key.hostID) == "docs"
        }
        #expect(reviewed == [scene.selected])
    }
}

@MainActor @Test func a4308_hiddenAndRetiredClassicVisitsCannotNavigateOrChangeThePicker() async throws {
    let scene = A4308Projects()
    try await scene.run { app, board, hub in
        let model = board.model
        let item = try #require(HomeProjectSummary.make(hosts: app.work.hosts(), machines: [], rows: []).first)
        let visit = UUID()
        hub.watchProject(scene.key, visit: visit)
        #expect(hub.report(scene.key, visit: visit) == nil)
        #expect(hub.reviewAccess(item, visit: visit) == nil)
        model.showProjects()
        hub.watchProject(scene.key, visit: visit)
        let login = try #require(hub.report(scene.key, visit: visit)?.first?.review)
        let access = try #require(hub.reviewAccess(item, visit: visit))
        @MainActor func blocked() {
            access()
            login()
            #expect(model.page == .overview && app.work.settingsOrganization == scene.original)
        }
        model.needsYou.windowHidden = true
        blocked()
        model.needsYou.windowHidden = false
        model.leaveProjects()
        blocked()
        model.showProjects()
        blocked()
        hub.refresh()
        try #require(hub.report(scene.key, visit: visit)?.first?.review != nil)
        blocked()
        let current = try #require(hub.report(scene.key, visit: visit)?.first?.review)
        model.titleProject = .init(hostID: scene.key.hostID, projectID: BastionID.make())
        model.titleProject = scene.key
        current()
        #expect(model.page == .overview && app.work.settingsOrganization == scene.original)
        hub.watchProject(nil, visit: visit)
    }
}
