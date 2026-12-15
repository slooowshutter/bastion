import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3669Work() -> WorkState {
    var work = WorkState()
    work.agents = AgentSamples.agents
    work.projects = ["Bastion", "FitFight"].map { name in
        var project = BNProject()
        project.name = name
        project.kind = .git
        project.projectID = "p-\(name.lowercased())"
        return project
    }
    return work
}

@MainActor @Test func a3669_onlyTitlesOrPostFirstLinesOnTheCurrentHostCanSuggest() throws {
    let hosts = A1802Hosts()
    hosts.works["home"] = a3669Work()
    let post = a1802Post(#"{"data":{"id":"234","text":"FitFight for teams\nBastion can wait"}}"#, savedMinutesAgo: 3, seq: 1)
    let (page, x) = try a1802Read(hosts, posts: [post], ideas: [
        a1802Idea("i-1", "Teams in FitFight", minutesAgo: 1),
        a1802Idea("i-2", "League and gym", minutesAgo: 2, body: "FitFight"),
    ])
    let model = try #require(hosts.model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    asks.defaults.set("p-bastion", forKey: DashboardAsks.projectKey("work"))
    let idea = try #require(page.rows.first)
    let alias = try #require(page.rows.last)
    let row = try #require(x.rows.first)
    hosts.sent = []
    let draft = asks.draft(for: .idea(idea))
    #expect(draft.projectID == "p-fitfight" && draft.suggestedProject == nil)
    #expect(asks.draft(for: .idea(alias)).projectID == "p-bastion")
    #expect(asks.draft(for: .post(row)).projectID == "p-fitfight")
    var changed = hosts.commands
    let connection = ObjectIdentifier(hosts)
    changed.connectionID = { _ in connection }
    DashboardCommands.register(changed, for: model)
    asks.start(draft)
    #expect(hosts.sent.isEmpty)
    DashboardCommands.register(hosts.commands, for: model)
    hosts.works["home"]?.projects.removeLast()
    asks.start(draft)
    #expect(hosts.sent.isEmpty)
    #expect(asks.draft(for: .idea(idea)).projectID == "p-bastion")
    hosts.works["home"] = a3669Work()
    hosts.ready.remove("home")
    asks.start(draft)
    #expect(hosts.sent.isEmpty)
    #expect(asks.draft(for: .idea(idea)).projectID == "p-bastion")
}

@MainActor @Test func a3669_useNamedProjectLeavesTheAgentAndWaitsForExplicitStart() async throws {
    let hosts = A1802Hosts()
    hosts.works["home"] = a3669Work()
    let (page, _) = try a1802Read(hosts, posts: [], ideas: [a1802Idea("i-1", "Teams in FitFight", minutesAgo: 1)])
    let model = try #require(hosts.model)
    let asks = DashboardAsks.of(model)
    asks.defaults = MemoryDefaults()
    asks.defaults.set("p-bastion", forKey: DashboardAsks.projectKey("home"))
    asks.defaults.set("codex", forKey: DashboardAsks.agentKey("home"))
    let idea = try #require(page.rows.first)
    let draft = asks.draft(for: .idea(idea))
    #expect(draft.projectID == "p-bastion" && draft.suggestedProject?.projectID == "p-fitfight")
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let old = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: old), with: key) }
    hosts.sent = []
    let root = NSHostingView(rootView: DashboardBuildSheet(look: model.look, draft: draft, hostName: "Home Mac") { asks.start($0) })
    let window = host(root, size: root.fittingSize)
    defer { window.close() }
    @MainActor func button(_ id: String) -> AnyObject? {
        root.layoutSubtreeIfNeeded()
        var queue: [AnyObject] = [root]
        var visited = Set<ObjectIdentifier>()
        while let node = queue.popLast() {
            guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            queue += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    let image = try Snapshotter.png(of: root, size: root.frame.size, scale: 1)
    Attachment.record(image, named: "a3669-use-project.png")
    try await a35Until("Use FitFight") { button("build.useProject") != nil }
    try #require(button("build.useProject")?.accessibilityPerformPress?() == true)
    try await a35Until("Confirmation remains open") { button("build.useProject") == nil && button("build.start") != nil }
    #expect(hosts.sent.isEmpty)
    try #require(button("build.start")?.accessibilityPerformPress?() == true)
    try await a35Until("One explicit start") { hosts.sent.count == 1 }
    let starts = hosts.commands { if case .startBuild(let start) = $0 { start } else { nil } }
    let sent = try #require(starts.first)
    #expect(sent.hostID == "home" && sent.value.projectID == "p-fitfight")
    #expect(sent.value.agent == "codex" && sent.value.ideaID == "i-1" && sent.value.askID == draft.askID)
}
