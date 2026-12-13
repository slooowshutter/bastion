import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private func a3553Bench() throws -> A2207Bench {
    let bench = try A2207Bench(A959States())
    bench.model.isFixture = true
    var hosts = Array(bench.hosts.hosts.prefix(2))
    try #require(hosts.count == 2)
    for index in hosts.indices {
        let name = index == 0 ? "North" : "South"
        hosts[index].chip.name = name
        var state = WorkState()
        state.organizations = [.with { $0.organizationID = "studio"; $0.name = "Studio" }]
        state.projects = [.with { $0.projectID = "p-app"; $0.kind = .git; $0.name = "App"; $0.organizationID = "studio" }]
        state.workspaces = [a959Workspace("space-\(index)", "\(name) workspace")]
        hosts[index].work = state
    }
    hosts[0].work.organizations.append(.with { $0.organizationID = "empty"; $0.name = "Empty" })
    hosts[0].work.projects += [
        .with { $0.projectID = "docs"; $0.name = "Docs"; $0.kind = .folder; $0.organizationID = "studio" },
        .with { $0.projectID = "floating"; $0.name = "Unassigned"; $0.kind = .git; $0.organizationID = "missing" },
        .with { $0.projectID = "chief"; $0.name = "Chief"; $0.chief = true; $0.organizationID = "studio" },
    ]
    bench.hosts.hosts = hosts
    return bench
}

@MainActor @Test func a3553_countsIncludeEmptyProjectsAndFoldersAndSeparateIdenticallyNamedMacsAndOwners() throws {
    let bench = try a3553Bench()
    var hosts = bench.hosts.hosts
    hosts[0].chip.name = "South"
    hosts[0].work.organizations[1].name = "Studio"
    let machines = [NeedsYouMachine(id: hosts[1].chip.id, name: "South", needsUpdate: false, reason: "Away")]
    let owners = HomeOrganization.make(hosts: hosts, machines: machines)
    #expect(owners.count == 3 && Set(owners.map(\.title)).count == 3)
    #expect(owners[0].id.organizationID == owners[2].id.organizationID && owners[0].id != owners[2].id)
    #expect(!owners[0].unavailable && owners[2].unavailable)
    let rows = HomeOverviewData.workspaces(hosts: hosts, agents: [], ports: { _, _ in [] })
    let projects = HomeProjectSummary.make(hosts: hosts, machines: machines, rows: rows)
    #expect(projects.count == 4)
    #expect(projects.filter { $0.organizationKey == owners[0].id }.map(\.kind) == ["Git repository", "Folder"])
    #expect(projects.filter { $0.organizationKey == owners[1].id }.isEmpty)
    #expect(projects.filter { $0.organizationKey == owners[2].id }.flatMap(\.rows).map(\.workspaceID) == ["space-1"])
    #expect(projects.filter { $0.organizationKey == nil }.map(\.project.name) == ["Unassigned"])
}

@MainActor @Test func a3553_ambiguousOrChangedRecordsCannotRetargetWorkspaceActions() throws {
    let bench = try a3553Bench()
    let store = bench.hosts
    let original = store.hosts
    let first = try #require(HomeProjectSummary.make(hosts: original, machines: [], rows: []).first)
    #expect(first.current(in: bench.work))
    store.hosts[0].work.projects[0].organizationID = "empty"
    #expect(!first.current(in: bench.work))
    store.hosts = original
    store.hosts[0].work.organizations.append(original[0].work.organizations[0])
    let unknown = HomeProjectSummary.make(hosts: store.hosts, machines: [], rows: [])
    #expect(unknown.first?.organizationKey == nil && unknown.first?.organization == "")
    #expect(!first.current(in: bench.work))
    store.hosts = original
    store.hosts[0].work.projects.append(original[0].work.projects[0])
    #expect(!first.current(in: bench.work))
    store.hosts = original + [original[0]]
    let owners = HomeOrganization.make(hosts: store.hosts, machines: [])
    #expect(owners.map(\.id.hostID) == [original[1].chip.id])
    let items = HomeProjectSummary.make(hosts: store.hosts, machines: [], rows: [])
    #expect(items.first?.ambiguous == true && items.first?.organizationKey == nil && items.first?.unavailable == true)
    #expect(!first.current(in: bench.work))
}

@MainActor private func a3553Nodes(_ root: NSView) -> [String: AnyObject] {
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

@MainActor @Test func a3553_realRailAndChipsFilterProjectsFollowTheTitleAndLeaveClassicAlone() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }

    for width: CGFloat in [420, 1080] {
        let bench = try a3553Bench()
        let tokens = bench.model.look.tokens
        let size = NSSize(width: width, height: 560)
        let page = HomeWorkspaceViews(model: bench.model, work: bench.work, presentation: .projects, width: width)
            .notionTokens(tokens)
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background(Color(tokens.work.color()))
        let root = NSHostingView(rootView: page)
        let window = host(root, size: size)
        defer { window.close() }

        @MainActor func press(_ label: String) throws {
            let item = try #require(a3553Nodes(root)[label], "Looking for \(label) among \(a3553Nodes(root).keys.sorted())")
            try #require(item.accessibilityPerformPress?() == true)
        }

        try await a35Until("the Studio organization button") { a3553Nodes(root)["Studio · North"] != nil }
        try press("Studio · North")
        try await a35Until("the two North projects") {
            let nodes = a3553Nodes(root)
            return nodes["App · North"] != nil && nodes["Docs · North"] != nil && nodes["App · South"] == nil
        }
        let png = try Snapshotter.png(of: root, size: size, scale: 1)
        Attachment.record(png, named: "a3553-projects-\(Int(width)).png")
        try press("Docs · North")
        try await a35Until("the empty folder project") { a3553Nodes(root)["No active workspaces in this project"] != nil }
        try press("Empty · North")
        try await a35Until("the empty organization") { a3553Nodes(root)["No projects in Empty · North yet."] != nil }
        try press("All organizations")
        try await a35Until("the project without a known owner") { a3553Nodes(root)["Unassigned · North"] != nil }
        try press("Studio · North")
        try await a35Until("scope restored") { a3553Nodes(root)["App · South"] == nil }

        let target = AgentsProject.ID(hostID: bench.hosts.hosts[1].chip.id, projectID: "p-app")
        bench.model.titleProject = target
        try await a35Until("a title request for the other Mac") {
            let nodes = a3553Nodes(root)
            return nodes["App · South"] != nil && nodes["App · North"] == nil && nodes.keys.contains { $0.contains("South workspace") }
        }
        let workspace = try #require(a3553Nodes(root).keys.first { $0.contains("South workspace") && $0.contains("App") })
        try press(workspace)
        #expect(bench.spy.workspaces == ["space-1"])
        bench.model.titleProject = target
        bench.hosts.hosts[1].work.projects = []
        bench.model.objectWillChange.send()
        try await a35Until("a removed title target") { a3553Nodes(root)["This project is no longer available."] != nil }
        #expect(bench.spy.workspaces == ["space-1"])
        bench.model.layout = { .classic }
        bench.model.objectWillChange.send()
        try await a35Until("Classic direct project choices only") {
            let nodes = a3553Nodes(root)
            return nodes["All organizations"] == nil && nodes["App · North"] != nil
        }
    }
}
