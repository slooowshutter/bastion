import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3560Bench() throws -> A2207Bench {
    let bench = try A2207Bench(A959States())
    bench.model.isFixture = true
    var hosts = Array(bench.hosts.hosts.prefix(2))
    try #require(hosts.count == 2)
    for index in hosts.indices {
        let machine = index == 0 ? "North" : "South"
        hosts[index].chip.name = machine
        var state = WorkState()
        state.organizations = [.with { owner in
            owner.name = "Studio"
            owner.organizationID = "studio"
            owner.accounts = [
                .with { $0.accountID = "work"; $0.agent = "codex"; $0.name = "\(machine) design" },
                .with { $0.accountID = "hidden"; $0.agent = "claude"; $0.name = "/private/hidden" },
            ]
            owner.gitLoginID = "login"
        }]
        state.gitLogins = [.with { $0.gitLoginID = "login"; $0.name = "\(machine) team" }]
        state.projects = [.with {
            $0.projectID = "p-app"; $0.name = "App"; $0.kind = .git; $0.organizationID = "studio"
            $0.originURL = "git@github.com:\(machine)/App.git"
        }]
        state.workspaces = [a959Workspace("live-\(index)", "\(machine) workspace"), a959Workspace("archive", "Archive", state: .archived)]
        hosts[index].work = state
    }
    hosts[0].work.organizations.append(.with { $0.organizationID = "empty"; $0.name = "Library" })
    hosts[0].work.projects += [
        .with {
            $0.projectID = "docs"; $0.kind = .folder; $0.name = "Docs"; $0.organizationID = "studio"
            $0.originURL = "https://github.com/hidden/folder"
        },
        .with {
            $0.projectID = "server"; $0.kind = .git; $0.name = "Server"; $0.organizationID = "studio"
            $0.originURL = "https://github.com/north/server?hidden"
        },
        .with { $0.projectID = "chief"; $0.name = "Chief"; $0.chief = true; $0.organizationID = "studio" },
    ]
    bench.hosts.hosts = hosts
    return bench
}

@MainActor @Test func a3560_hostQualifiedRepositoryAndAccountLabelsNeverIncludeOriginsPathsOrAmbiguousAssignments() throws {
    let bench = try a3560Bench()
    var hosts = bench.hosts.hosts
    let owners = HomeOrganization.make(hosts: hosts, machines: [])
    #expect(owners.map(\.accounts) == [["Codex · North design", "GitHub · North team"], [], ["Codex · South design", "GitHub · South team"]])
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] })
    let projects = HomeProjectSummary.make(hosts: hosts, machines: [], rows: rows + rows)
    #expect(projects.map(\.repository) == ["North/App", nil, nil, "South/App"])
    #expect(projects.map { $0.rows.map(\.name) } == [["North workspace"], [], [], ["South workspace"]])
    #expect(!String(reflecting: owners).contains("hidden"))
    #expect(!String(reflecting: projects).contains("hidden"))
    #expect(!String(reflecting: projects).contains("github.com"))
    let north = try #require(projects.first)
    bench.hosts.hosts[0].work.projects[0].originURL = "https://github.com/another/app"
    #expect(!north.current(in: bench.work))

    let away = [NeedsYouMachine(id: hosts[1].chip.id, name: "South", needsUpdate: false, reason: "Away")]
    hosts[0].work.organizations[1].accounts = hosts[0].work.organizations[0].accounts
    hosts[0].work.gitLogins += hosts[0].work.gitLogins
    hosts[0].work.workspaces += hosts[0].work.workspaces
    let uncertain = HomeOrganization.make(hosts: hosts, machines: away)
    #expect(uncertain.flatMap(\.accounts).isEmpty)
    let stale = HomeProjectSummary.make(hosts: hosts, machines: away, rows: rows)
    #expect(stale.first?.rows.isEmpty == true && stale.last?.unavailable == true)
    hosts[0].work.projects += hosts[0].work.projects
    let duplicates = HomeProjectSummary.make(hosts: hosts, machines: [], rows: rows)
    #expect(duplicates.first?.repository == nil && duplicates.first?.organizationKey == nil)
}

@MainActor @Test func a3560_reviewKeepsPrefixSemanticsWhileOnlyExactOwnerAndNameAreShown() {
    #expect(HomeGitHubMark.image?.isValid == true)
    for prefix in ["https://github.com/", "git@github.com:", "ssh://git@github.com/"] {
        #expect(ReviewController.isGitHub(prefix))
        #expect(ReviewController.isGitHub(prefix + "owner/repo?extra"))
        #expect(GitHubOrigin.repository(prefix + "owner/repo?extra") == nil)
        #expect(GitHubOrigin.repository(prefix + "owner/repo.git") == "owner/repo")
    }
    #expect(!ReviewController.isGitHub("https://github.com.invalid/owner/repo"))
}

@MainActor private func a3560Nodes(_ root: NSView) -> [String: AnyObject] {
    root.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [root]
    var nodes: [String: AnyObject] = [:]
    while let node = pending.popLast() {
        let value: (() -> Any?)? = node.accessibilityValue
        if let label = node.accessibilityLabel?() { nodes[label] = node }
        if let text = value?() as? String { nodes[text] = node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nodes
}

@MainActor @Test func a3560_realOrganizationRowsShowAssociationsAndNavigateOnlyWithinTheSelectedMac() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let application: NSObject = NSApplication.shared
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = application.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    for width: CGFloat in [420, 1080] {
        let bench = try a3560Bench()
        let tokens = bench.model.look.tokens
        let size = NSSize(width: width, height: 640)
        let page = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: .projects, width: width)
            .notionTokens(tokens)
            .frame(width: width, height: size.height, alignment: .topLeading)
            .background(Color(tokens.work.color()))
        let root = NSHostingView(rootView: page)
        let window = host(root, size: size)
        defer { window.close() }

        @MainActor func press(_ label: String) throws {
            let item = try #require(a3560Nodes(root)[label], "Looking for \(label) among \(a3560Nodes(root).keys.sorted())")
            try #require(item.accessibilityPerformPress?() == true)
        }

        try await a35Until("the Studio organization") { a3560Nodes(root)["Studio · North"] != nil }
        try press("Studio · North")
        try await a35Until("the North repository header") {
            a3560Nodes(root)["North · 2 repositories · 1 folder · 1 active workspace"] != nil
        }
        let nodes = a3560Nodes(root)
        #expect(nodes["Assigned accounts · Codex · North design, GitHub · North team"] != nil)
        #expect(nodes["GitHub, North/App, 1 workspace · North workspace"] != nil)
        #expect(nodes["Folder, No active workspaces"] != nil && nodes["Git repository, No active workspaces"] != nil)
        #expect(!nodes.keys.contains { $0.contains("hidden") || $0.contains("South design") || $0.contains("github.com") })
        Attachment.record(try Snapshotter.png(of: root, size: size, scale: 1), named: "a3560-repositories-\(Int(width)).png")
        try press("Server · North")
        try await a35Until("an empty repository") { a3560Nodes(root)["No active workspaces in this project"] != nil }
        try press("Library · North")
        try await a35Until("instructions to add a first repository") {
            a3560Nodes(root).keys.contains { $0.contains("Clone from GitHub") && $0.contains("Library") }
        }
        try press("Studio · South")
        try await a35Until("the other machine's workspace") {
            a3560Nodes(root).keys.contains { $0.hasPrefix("App, South workspace, South,") }
        }
        let other = a3560Nodes(root)
        #expect(other["GitHub, South/App, 1 workspace · South workspace"] != nil)
        #expect(!other.keys.contains { $0.contains("North/App") || $0.contains("North design") })
        let action = try #require(other.keys.first { $0.hasPrefix("App, South workspace, South,") })
        try press(action)
        #expect(bench.spy.workspaces == ["live-1"])
    }
}
