import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a4524_narrowComparisonDropsTheSummaryOnDisconnectWithoutReading() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    var work = WorkState()
    work.agents = AgentSamples.agents
    let hosts = ["Home", "Studio"].map {
        WorkHost(chip: HostChip(id: $0, name: $0, shortName: $0, colorHex: "#224466"), work: work)
    }
    let online = Shared(true)
    let source = DashboardToolsSource(
        hosts: { hosts }, statuses: { id in
            var statuses = AgentSamples.statuses
            if id == "Studio" { statuses["claude"]?.found = false }
            return statuses
        }, servers: { _ in [] }, allowed: { _ in .local }, calls: { [] },
        readTools: { _, _ in Issue.record("Unexpected request"); return nil },
        openSettings: { _ in Issue.record("Unexpected route") }, openServers: { _ in Issue.record("Unexpected route") },
        isReady: { $0 == "Home" || online.value })
    let defaults = MemoryDefaults()
    let model = DashboardModel(style: StyleModel(defaults: defaults), defaults: defaults)
    let view = NSHostingView(rootView: DashboardToolsComparison(source: source, look: model.look, width: 320))
    view.sizingOptions = []
    let window = host(view, size: NSSize(width: 320, height: 900))
    defer { window.close() }
    @MainActor func setup() -> String? {
        view.layoutSubtreeIfNeeded()
        var nodes = [view as AnyObject]
        var seen = Set<ObjectIdentifier>()
        while let node = nodes.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == "dashboard.tools.setup" {
                let value: (() -> Any?)? = node.accessibilityValue
                if let text = value?() as? String, !text.isEmpty { return text }
                return node.accessibilityLabel?()
            }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
    try await a923Until("The existing checks identify a missing agent on Studio") {
        setup()?.contains("Missing · Claude Code") == true
    }
    let toggle = try #require(find(view, "dashboard.tools.differences") as? ProjectsSwitchButton)
    try #require(toggle.accessibilityPerformPress())
    try await a923Until("Filtering keeps the same direction") {
        toggle.isOn && setup()?.contains("Studio compared with Home") == true
    }
    online.change { $0 = false }
    source.refreshChecks()
    try await a923Until("The comparison disappears when Studio disconnects") { setup() == nil }
}
