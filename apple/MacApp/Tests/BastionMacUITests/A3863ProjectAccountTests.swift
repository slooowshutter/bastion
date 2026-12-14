import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private struct A3863Project {
    let owner = BastionID.make()
    let project = BastionID.make()

    var snapshot: BNHostSnapshot {
        .with { state in
            state.organizations = [.with {
                $0.organizationID = owner
                $0.name = "Studio"
                $0.accounts = [
                    .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Red" },
                    .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Green" },
                    .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Blue" },
                ]
            }]
            state.projects = [.with {
                $0.projectID = project
                $0.name = "Notes"
                $0.organizationID = owner
                $0.createdMs = 101
                $0.kind = .git
            }]
        }
    }

    @MainActor func host(_ name: String) -> WorkHost {
        var state = WorkState()
        let input = snapshot
        state.organizations = input.organizations
        state.projects = input.projects
        var live = a959Workspace(BastionID.make(), "Review")
        live.projectID = project
        var archived = a959Workspace(BastionID.make(), "Done", state: .archived)
        archived.projectID = project
        state.workspaces = [live, archived]
        return WorkHost(chip: .init(id: name, name: name, shortName: name, colorHex: "#224466"), work: state)
    }
}

private func a3863Machine(_ name: String) -> NeedsYouMachine {
    .init(id: name, name: name, needsUpdate: false, reason: "")
}

@MainActor @Test func a3863_firstClaudeFollowsTheProjectsOwnMacAndLiveOrder() throws {
    let fixture = A3863Project()
    var hosts = [fixture.host("North"), fixture.host("South")]
    hosts[1].work.organizations[0].accounts.swapAt(1, 2)
    let machines = [a3863Machine("North"), a3863Machine("South")]
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] })
    let items = HomeProjectSummary.make(hosts: hosts, machines: machines, rows: rows + rows)
    #expect(items.map(\.activeCount) == ["1 active workspace", "1 active workspace"])
    #expect(items.map { $0.firstClaude(hosts: hosts, machines: machines) } == ["Green", "Blue"])
    hosts[0].work.organizations[0].accounts.swapAt(1, 2)
    let north = try #require(items.first)
    #expect(north.firstClaude(hosts: hosts, machines: machines) == "Blue")
    hosts[0].work.projects[0].createdMs += 1
    #expect(north.firstClaude(hosts: hosts, machines: machines) == nil)
}

@MainActor @Test func a3863_ambiguousOrInvalidSourcesNeverPromoteAnotherAccount() throws {
    let source = A3863Project().host("North")
    let available = a3863Machine("North")
    let item = try #require(HomeProjectSummary.make(hosts: [source], machines: [available], rows: []).first)
    let away = NeedsYouMachine(id: "North", name: "North", needsUpdate: false, reason: "Offline")
    #expect(item.firstClaude(hosts: [source], machines: []) == nil)
    #expect(item.firstClaude(hosts: [source], machines: [away]) == nil)
    #expect(item.firstClaude(hosts: [source], machines: [available, available]) == nil)
    #expect(item.firstClaude(hosts: [source, source], machines: [available]) == nil)
    var changed = source
    changed.work.projects += source.work.projects
    #expect(item.firstClaude(hosts: [changed], machines: [available]) == nil)
    changed = source
    changed.work.organizations += source.work.organizations
    #expect(item.firstClaude(hosts: [changed], machines: [available]) == nil)
    for name in ["", " Blue", "blue", "••••", "/private/folder", "[redacted]", "secret", "Green\n"] {
        changed = source
        changed.work.organizations[0].accounts[1].name = name
        #expect(item.firstClaude(hosts: [changed], machines: [available]) == nil)
    }
    changed = source
    changed.work.organizations[0].accounts[1].accountID = "unknown"
    #expect(item.firstClaude(hosts: [changed], machines: [available]) == nil)
    changed = source
    changed.work.organizations[0].accounts[1].agent = "unsupported"
    #expect(item.firstClaude(hosts: [changed], machines: [available]) == nil)
    changed = source
    changed.work.organizations[0].accounts.removeAll { $0.agent == AgentKinds.claude.id }
    #expect(item.firstClaude(hosts: [changed], machines: [available]) == nil)
}

@MainActor @Test func a3863_projectDetailUsesOnlyTheConnectedMacAndCurrentSnapshot() async throws {
    let fixture = A3863Project()
    try await withFixApp(snapshot: fixture.snapshot) { app, dock in
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        model.layout = { .notion }
        dock.controller.home.show(page: .overview)
        let work = NeedsYouWork(model: model, source: .app(app))
        try await a35Until("the live project") {
            app.work.hosts().first?.work.projects.first?.projectID == fixture.project
        }
        let hosts = work.source.hosts()
        let machines = work.source.machines()
        let item = try #require(HomeProjectSummary.make(hosts: hosts, machines: machines, rows: []).first)
        #expect(item.firstClaude(in: model, work: work) == "Green")
        for width: CGFloat in [360, 1080] {
            let page = HomeWorkspaceViews(model: model, work: work, presentation: .projects, width: width)
                .notionTokens(model.look.tokens)
                .frame(width: width, height: 680, alignment: .topLeading)
                .background(Color(model.look.tokens.work.color()))
            let view = NSHostingView(rootView: page)
            let shot = try Snapshotter.png(of: view, size: NSSize(width: width, height: 680), scale: 1)
            Attachment.record(shot, named: "a3863-account-\(Int(width)).png")
        }
        let connected = app.work.isConnected
        defer { app.work.isConnected = connected }
        app.work.isConnected = { _ in false }
        #expect(item.firstClaude(in: model, work: work) == nil)
        app.work.isConnected = connected
        var old = hosts
        old[0].work.organizations[0].accounts.swapAt(1, 2)
        var stale = work.source
        stale.hosts = { [old] in old }
        let obsolete = NeedsYouWork(model: model, source: stale)
        #expect(item.firstClaude(in: model, work: obsolete) == nil)
    }
}
