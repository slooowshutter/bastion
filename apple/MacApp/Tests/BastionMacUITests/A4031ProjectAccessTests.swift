import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4031Project: Sendable {
    let calls = Shared<[String]>([])
    let id = BastionID.make()
    let owner = BastionID.make()
    let other = BastionID.make()
    var key: AgentsProject.ID { .init(hostID: "rec-box", projectID: id) }
    var selected: OrganizationRef { .init(hostID: key.hostID, organizationID: owner) }
    var previous: OrganizationRef { .init(hostID: key.hostID, organizationID: other) }

    var snapshot: BNHostSnapshot {
        .with { state in
            state.organizations = [
                .with { $0.organizationID = other; $0.name = "Personal"; $0.createdMs = 1 },
                .with { $0.organizationID = owner; $0.name = "Studio"; $0.createdMs = 2 },
            ]
            state.projects = [.with {
                $0.projectID = id; $0.organizationID = owner; $0.name = "Calendar"; $0.kind = .git; $0.createdMs = 3
            }]
            state.mcpServers = [.with {
                $0.serverID = BastionID.make(); $0.name = "docs"; $0.enabled = true
                $0.transport = .http; $0.auth = .oauth; $0.state = .ready
            }]
        }
    }

    @MainActor func run(_ body: @MainActor (AppModel, DashboardController, DashboardHub) async throws -> Void) async throws {
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .beginMcpLogin, .finishMcpLogin, .setToolState, .removeMcpServer, .upsertMcpServer,
                 .reconnectMcpServer, .updateOrganization, .updateProject, .listChatTools:
                calls.change { $0.append("unexpected command") }
            default: break
            }
            return nil
        }) { app, dock in
            try await a35Until("the live project") { app.work.hosts().first?.work.projects.first?.projectID == id }
            let board = try #require(dock.controller.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { .notion }
            let source = DashboardToolsSource.app(app)
            DashboardToolsSource.register(source, for: model)
            let hub = try #require(source.hub)
            hub.settingsApp = { [weak app] in app }
            hub.openSettingsRow = { _, _ in Issue.record("Unexpected Settings navigation") }
            app.openLoginPage = { _ in Issue.record("Unexpected login") }
            NeedsYouWork.register(NeedsYouWork(model: model, source: .app(app)), for: model)
            app.work.send(OrganizationSettingsAction.choose(previous))
            dock.controller.home.show(page: .overview)
            board.view.frame = NSRect(x: 0, y: 0, width: 900, height: 1100)
            board.view.layoutSubtreeIfNeeded()
            try await body(app, board, hub)
            #expect(calls.value.isEmpty)
        }
    }
}

@MainActor private func a4031Link(_ view: NSView) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes: [AnyObject] = [view]
    var seen = [ObjectIdentifier: AnyObject]()
    while let node = nodes.popLast() {
        guard seen.updateValue(node, forKey: ObjectIdentifier(node)) == nil else { continue }
        if node.accessibilityIdentifier?() == "home.project.tools.access" { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4031_reviewOpensOnlyAccountToolsAndChoosesTheDisplayedOrganizationFirst() async throws {
    let fixture = A4031Project()
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let application: NSObject = NSApplication.shared
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    try await fixture.run { app, board, hub in
        let settings = SettingsModel(style: board.model.style)
        var opened = [OrganizationRef]()
        hub.openSettingsRow = { [weak app] page, row in
            if let ref = app?.work.settingsOrganization { opened.append(ref) }
            settings.show(page: page, row: row)
        }
        board.model.titleProject = fixture.key
        for width: CGFloat in [900, 360] {
            board.view.frame = NSRect(x: 0, y: 0, width: width, height: 1280)
            try await a35Until("organization access link") { a4031Link(board.view) != nil && !board.model.needsYou.cover.covered }
            #expect(a4031Link(board.view)?.accessibilityLabel?()?.contains("Studio on Box") == true)
            #expect(app.work.settingsOrganization == fixture.previous && opened.isEmpty)
            Attachment.record(try Snapshotter.png(of: board.view, size: board.view.frame.size), named: "a4031-access-\(Int(width)).png")
        }
        try #require(a4031Link(board.view)?.accessibilityPerformPress?() == true)
        try await a35Until("correct picker before opening") { opened == [fixture.selected] }
        #expect(settings.page == .account && settings.flash == OrganizationSettingsID.tools)
        #expect(board.model.page == .overview && app.work.settingsOrganization == fixture.selected)
    }
}

@MainActor @Test func a4031_staleOrObscuredAccessNeverChangesThePickerOrNavigates() async throws {
    let fixture = A4031Project()
    try await fixture.run { app, board, hub in
        let model = board.model
        let visit = UUID()
        let id = fixture.key.hostID
        hub.watchProject(fixture.key, visit: visit)
        let rows = HomeProjectSummary.make(hosts: app.work.hosts(), machines: [], rows: [])
        let item = try #require(rows.first)
        let review = try #require(hub.reviewAccess(item, visit: visit))
        let original = try #require(app.hosts[id])
        let index = try #require(original.work.organizations.firstIndex { $0.organizationID == fixture.owner })
        let order = app.order
        defer { app.hosts[id] = original; app.order = order }
        @MainActor func blocked() {
            review()
            #expect(app.work.settingsOrganization == fixture.previous)
        }
        model.needsYou.windowHidden = true
        blocked()
        model.needsYou.windowHidden = false
        hub.settingsApp = { nil }
        blocked()
        hub.settingsApp = { [weak app] in app }
        app.order.append(id)
        blocked()
        app.order = order
        app.hosts[id]?.connectionState = .disconnected
        blocked()
        app.hosts[id] = original
        app.hosts[id]?.work.projects[0].createdMs += 1
        blocked()
        app.hosts[id] = original
        app.hosts[id]?.work.organizations[index].createdMs += 1
        blocked()
        app.hosts[id] = original
        app.hosts[id]?.work.organizations.append(original.work.organizations[index])
        blocked()
        app.hosts[id] = original
        model.titleProject = .init(hostID: id, projectID: BastionID.make())
        blocked()
        model.titleProject = nil
        model.cameForward()
        blocked()
        hub.watchProject(nil, visit: visit)
        blocked()
    }
}
