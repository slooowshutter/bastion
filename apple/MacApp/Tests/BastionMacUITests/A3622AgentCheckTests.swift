import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

@MainActor private final class A3622Fixture {
    var hosts = [A3622Fixture.mac("a", "Home"), A3622Fixture.mac("b", "Studio"), A3622Fixture.mac("c", "Away")]
    var offline: Set<String> = ["c"]
    var statuses = ["a": AgentSamples.statuses, "b": AgentSamples.statuses]
    var reads = 0

    lazy var source = DashboardToolsSource(
        hosts: { [weak self] in self?.hosts ?? [] },
        statuses: { [weak self] id in self?.statuses[id] ?? [:] },
        servers: { _ in [] }, allowed: { _ in .local }, calls: { [] },
        readTools: { [weak self] _, _ in self?.reads += 1; return nil },
        openSettings: { _ in Issue.record("Unexpected route") },
        openServers: { _ in Issue.record("Unexpected route") },
        isReady: { [weak self] id in self?.offline.contains(id) == false })

    static func mac(_ id: String, _ name: String) -> WorkHost {
        var work = WorkState()
        work.agents = AgentSamples.agents
        return WorkHost(chip: HostChip(id: id, name: name, shortName: name, colorHex: "#224466"), work: work)
    }

    var rows: [DashboardCheckRow] {
        let macs = DashboardCheckMac.connected(in: source)
        guard macs.count == 2 else { return [] }
        return DashboardCheckRow.rows(macs[0], macs[1])
    }
}

@MainActor @Test func a3622_sameKindsIgnoreRegistryOrderNamesAndUnrelatedCustomEntries() throws {
    let fixture = A3622Fixture()
    fixture.hosts[0].work.agents[0].name = "Studio"
    fixture.hosts[1].work.agents.reverse()
    #expect(fixture.rows.map(\.name) == ["Claude Code", "Codex", "OpenCode"])
    #expect(fixture.rows.allSatisfy { $0.result == .same })
    fixture.statuses["b"]?["codex"]?.login = .loggedIn
    fixture.statuses["a"]?["claude"]?.version = "2.1.9"
    let changes = fixture.rows.filter { $0.result == .different }
    #expect(changes.map(\.id) == ["claude", "codex"])
    #expect(changes.last?.first.text == "0.153.4 · Not logged in")
    #expect(changes.last?.second.text == "0.153.4 · Logged in")
    #expect(fixture.reads == 0)
}

@MainActor @Test func a3622_missingAndUnmatchedChecksCannotClaimAgreement() {
    let fixture = A3622Fixture()
    fixture.hosts[1].work.agents.removeAll { $0.agentID == "claude" }
    fixture.statuses["b"]?["codex"] = nil
    fixture.statuses["b"]?["opencode"]?.found = false
    #expect(fixture.rows.map(\.second) == [.unregistered, .unchecked, .missing])
    #expect(fixture.rows.map(\.result) == [.incomplete, .incomplete, .different])
    fixture.hosts[0].work.agents = []
    fixture.hosts[1].work.agents = []
    #expect(fixture.rows.isEmpty)
}

@MainActor @Test func a3622_unverifiedAndAmbiguousEntriesWithholdUntrustedReports() throws {
    let fixture = A3622Fixture()
    let duplicate = try #require(fixture.hosts[0].work.agents.first)
    fixture.hosts[0].work.agents.append(duplicate)
    fixture.hosts[0].work.agents[1].kind = .acp
    fixture.statuses["a"]?["opencode"]?.agentID = "elsewhere"
    #expect(fixture.rows.map(\.first) == [.ambiguous, .unknown, .ambiguous])
    fixture.statuses["b"]?["claude"]?.version = "/private/metadata"
    fixture.statuses["b"]?["codex"]?.version = "1.0 preview"
    fixture.statuses["b"]?["codex"]?.account = "unverified"
    fixture.statuses["b"]?["codex"]?.loginHint = "private hint"
    fixture.statuses["b"]?["codex"]?.login = .unknown
    #expect(fixture.rows.first?.second.text == "Version unknown")
    #expect(fixture.rows[1].second.text == "Version unknown · Login unknown")
    fixture.statuses["b"]?["extra"] = AgentSamples.statuses["opencode"]
    #expect(fixture.rows.last?.second == .ambiguous)
    #expect(DashboardAgentCheck.safeVersion("2..3") == nil)
    #expect(DashboardAgentCheck.safeVersion(String(repeating: "5", count: Limits.eventNameMaxBytes + 1)) == nil)
}

@MainActor @Test func a3622_chooseEitherSideAndRecoverAfterTheHostDisappears() throws {
    let fixture = A3622Fixture()
    fixture.hosts[1].chip.name = "home"
    fixture.hosts[2].chip.name = "/private/path"
    fixture.offline = []
    let macs = DashboardCheckMac.connected(in: fixture.source)
    #expect(macs.map(\.name) == ["1 · Home", "2 · home", "3 · Mac"])
    let pair = try #require(DashboardCheckPair(macs, previous: nil))
    let swapped = pair.selecting("b", first: true)
    #expect(swapped.first == "b" && swapped.second == "a")
    #expect(swapped.selecting("b", first: false) == pair)
    let moved = swapped.selecting("c", first: false)
    #expect(moved.first == "b" && moved.second == "c")
    fixture.offline = ["b"]
    let online = DashboardCheckMac.connected(in: fixture.source)
    let remaining = try #require(DashboardCheckPair(online, previous: moved))
    #expect(remaining.first == "a" && remaining.second == "c")
    fixture.hosts.append(A3622Fixture.mac("a", "Another"))
    #expect(DashboardCheckPair(DashboardCheckMac.connected(in: fixture.source), previous: moved) == nil)
}

@MainActor private func a3622Nodes(in view: NSView) -> [String: AnyObject] {
    view.layoutSubtreeIfNeeded()
    var result: [String: AnyObject] = [:]
    var pending = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = pending.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        let value: (() -> Any?)? = node.accessibilityValue
        if let label = node.accessibilityLabel?() { result[label] = node }
        if let text = value?() as? String { result[text] = node }
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return result
}

@MainActor @Test func a3622_toolsPageFiltersReportsWithoutChangingTheChosenMacOrReading() async throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for layout in [PageLayout.classic, .notion] {
        try await a2206Layout(layout) {
            let fixture = A3622Fixture()
            let source = fixture.source
            source.chosenHost = "b"
            let defaults = MemoryDefaults()
            let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
            DashboardToolsSource.register(source, for: model)
            model.page = .tools
            let view = NSHostingView(rootView: DashboardToolsPage(model: model))
            view.sizingOptions = []
            let width: CGFloat = layout == .classic ? 360 : 1190
            let window = host(view, size: NSSize(width: width, height: 1100))
            defer { window.close() }
            try await a923Until("the comparison controls") {
                view.layoutSubtreeIfNeeded()
                return find(view, "dashboard.tools.differences") != nil
            }
            let nodes = a3622Nodes(in: view)
            #expect(nodes["First Mac"] != nil && nodes["Second Mac"] != nil)
            #expect(nodes.keys.contains { $0.hasPrefix("Codex, Same, Home,") && $0.contains("Studio") })
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3622-\(layout.rawValue).png")
            let toggle = try #require(find(view, "dashboard.tools.differences") as? ProjectsSwitchButton)
            #expect(toggle.accessibilityLabel() == "Only differences" && !toggle.isOn)
            try #require(toggle.accessibilityPerformPress())
            try await a923Until("all last checks agree") {
                a3622Nodes(in: view)["No differences in the reported checks."] != nil && toggle.isOn
            }
            fixture.statuses["a"]?["codex"] = nil
            fixture.statuses["a"]?["claude"]?.version = "private metadata"
            source.refreshChecks()
            try await a923Until("the incomplete checks stay visible") {
                let shown = a3622Nodes(in: view).keys
                return shown.contains { $0.hasPrefix("Codex, Incomplete, Home, Not checked") }
                    && shown.contains { $0.hasPrefix("Claude Code, Incomplete, Home, Version unknown") }
                    && !shown.contains { $0.contains("private metadata") || $0.hasPrefix("OpenCode, Same") }
            }
            fixture.offline.insert("a")
            source.refreshChecks()
            try await a923Until("the comparison closes when a Mac leaves") {
                let shown = a3622Nodes(in: view)
                return find(view, "dashboard.tools.differences") == nil && shown["Connect two Macs to compare their last reported agent checks."] != nil
            }
            #expect(source.chosenHost == "b" && fixture.reads == 0)
        }
    }
}
