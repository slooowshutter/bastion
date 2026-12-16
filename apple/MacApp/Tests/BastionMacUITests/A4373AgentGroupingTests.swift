import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4373_groupByAgentUsesTheDisplayedMarkAndKeepsFilteredOrder() throws {
    let bench = try A2207Bench(A959States())
    var host = bench.hosts.hosts[0]
    let marks: [AgentDot] = [.idle, .unread, .working, .needsYou, .error, .working]
    host.work.workspaces = marks.indices.map { a959Workspace("group-\($0)", "Same name") }
    let rows = zip(host.work.workspaces, marks).map { space, mark in
        HomeWorkspace(hostID: host.chip.id, hostName: host.chip.name, workspaceID: space.workspaceID,
                      name: space.name, projectID: space.projectID, project: "Project", touchedMs: nil,
                      progress: nil, mark: mark, ports: [])
    }
    var filter = HomeWorkspaceFilter(group: .agent)
    func layout() -> HomeWorkspaceLayout {
        HomeWorkspaceLayout(hosts: [host], workspaces: rows, filter: filter,
                            nowMs: bench.model.nowMs, timeZone: bench.model.timeZone)
    }
    let columns = layout().columns
    #expect(columns.map(\.title) == ["Needs you", "Running", "Failed", "Done", "Idle"])
    #expect(columns.flatMap(\.rows) == [rows[3], rows[2], rows[5], rows[4], rows[1], rows[0]])
    filter.query = "working"
    #expect(layout().columns.map(\.id) == [.agent(.working)])
    #expect(layout().rows == [rows[2], rows[5]])
    #expect(HomeSavedView(.table, filter) == nil)
    filter.machine = "missing"
    #expect(layout().columns.isEmpty)
    filter.clear()
    let saved = try #require(HomeSavedView(.table, filter))
    #expect(saved.record == ["layout": "Table", "group": "Agent"])
    #expect(HomeSavedView(record: saved.record) == saved)
    #expect(HomeWorkspaceFilter().group == .stage)
}

@MainActor @Test func a4373_sameWorkspaceNamesRegroupAndOpenOnTheSelectedMac() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: prior), with: key) }

    let bench = try A2207Bench(A959States())
    let hosts = bench.hosts
    hosts.hosts[0].work.workspaces = [a959Workspace("twin", "Twins", state: .failed)]
    hosts.hosts[1].work.workspaces = [a959Workspace("twin", "Twins")]
    let target = NeedsYouStageRow.key(hosts.hosts[1].chip.id, "twin")
    let opened = Shared<[String]>([])
    var source = bench.work.source
    source.openWorkspace = { record, id in opened.change { $0.append(NeedsYouStageRow.key(record, id)) } }
    let work = NeedsYouWork(model: nil, source: source)
    let selection = HomeWorkspaceSelection()
    selection.filter.group = .agent
    let page = HomeWorkspaceViews(model: bench.model, work: work, presentation: .table, width: 360, selection: selection)
        .notionTokens(bench.model.look.tokens)
    let root = NSHostingView(rootView: page)
    let window = host(root, size: NSSize(width: 360, height: 600))
    defer { window.close() }

    func elements(_ id: String) -> [AnyObject] {
        root.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [root], result: [AnyObject] = []
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { result.append(node) }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return result
    }
    func titles() -> Set<String> {
        Set(elements("home.table.heading").map { element in
            if let label = element.accessibilityLabel?(), !label.isEmpty { return label }
            let value: (() -> Any?)? = element.accessibilityValue
            return value?() as? String ?? ""
        })
    }
    try await a923Until("two agent groups") { titles() == ["Failed, 1 workspace", "Idle, 1 workspace"] }
    hosts.hosts[0].work.workspaces[0].state = .ready
    selection.filter.query = "Twins"
    try await a923Until("both workspaces under Idle") { titles() == ["Idle, 2 workspaces"] }
    let row = try #require(elements("home.table." + target).first)
    try #require(row.accessibilityPerformPress?() == true)
    try await a923Until("the second Mac opened") { !opened.value.isEmpty }
    #expect(opened.value == [target] && !window.isVisible)
}
