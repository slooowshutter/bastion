import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4359_narrowTableRegroupsTheSameWorkspacesAndOpensTheChosenMachine() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let prior = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: prior), with: key) }

    let bench = try A2207Bench(A959States())
    let hosts = bench.hosts
    let alpha = try #require(hosts.hosts[0].work.workspaces.first { $0.workspaceID == "w-alpha" })
    hosts.hosts[0].work.workspaces.removeAll { $0.workspaceID != "w-alpha" && $0.workspaceID != "w-beta" }
    hosts.hosts[1].work.workspaces = [alpha]
    hosts.hosts[1].work.progress = ["w-alpha": .with { $0.workspaceID = "w-alpha"; $0.stage = .merged }]
    let projects = AgentsProject.ordered(hosts.hosts)
    try #require(projects.count == 2 && projects[0].name == projects[1].name)
    let first = projects[0], second = projects[1]
    #expect(first.title != second.title)
    let target = NeedsYouStageRow.key(second.id.hostID, alpha.workspaceID)
    let opened = Shared<[String]>([])
    var source = bench.work.source
    source.openWorkspace = { record, id in opened.change { $0.append(NeedsYouStageRow.key(record, id)) } }
    let work = NeedsYouWork(model: nil, source: source)
    let selection = HomeWorkspaceSelection()
    let page = HomeWorkspaceViews(model: bench.model, work: work, presentation: .table, width: 360, selection: selection)
        .notionTokens(bench.model.look.tokens)
    let root = NSHostingView(rootView: page)
    let window = host(root, size: NSSize(width: 360, height: 600))
    defer { window.close() }

    func elements(_ identifier: String) -> [AnyObject] {
        root.layoutSubtreeIfNeeded()
        var nodes: [AnyObject] = [root], result: [AnyObject] = []
        var seen = Set<ObjectIdentifier>()
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == identifier { result.append(node) }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return result
    }
    func headings(_ expected: Set<String>) async throws {
        try await a923Until("the table groups \(expected)") {
            let rows = elements("home.table.heading")
            let titles = rows.map { row in
                if let label = row.accessibilityLabel?(), !label.isEmpty { return label }
                let value: (() -> Any?)? = row.accessibilityValue
                return value?() as? String ?? ""
            }
            return rows.count == expected.count && Set(titles) == expected
        }
    }
    try await headings(["In review, 2 workspaces", "Done, 1 workspace"])
    selection.filter.group = .project
    try await headings(["\(first.title), 2 workspaces", "\(second.title), 1 workspace"])
    selection.filter.group = .machine
    try await headings(["\(first.machine), 2 workspaces", "\(second.machine), 1 workspace"])
    selection.filter.query = "Alpha"
    try await headings(["\(first.machine), 1 workspace", "\(second.machine), 1 workspace"])
    selection.filter.query = "no-such-workspace"
    try await a923Until("empty results") { !elements("home.filter.all").isEmpty }
    #expect(elements("home.table.heading").isEmpty && elements("home.table." + target).isEmpty)
    selection.filter.clear()
    try await headings(["\(first.machine), 2 workspaces", "\(second.machine), 1 workspace"])
    let row = try #require(elements("home.table." + target).first)
    #expect(opened.value.isEmpty)
    try #require(row.accessibilityPerformPress?() == true)
    try await a923Until("workspace opened") { !opened.value.isEmpty }
    #expect(opened.value == [target] && !window.isVisible)
}
