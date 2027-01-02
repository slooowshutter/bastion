import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test
func a1203_approve_all_needs_a_capable_host_and_explicit_confirmation() async throws {
    let agent = try #require(AgentSamples.agents.first { $0.agentID == "codex" })
    let capable = Shared(false)
    let writes = Shared<[BNSetApprovalMode]>([])
    var snapshot = BNHostSnapshot()
    snapshot.agents = [agent]
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .listApprovalModes: break
        case .setApprovalMode(let set): writes.change { $0.append(set) }
        default: return nil
        }
        var row = BNAgentApprovalMode()
        row.agent = agent.agentID
        row.mode = writes.value.last?.mode ?? .auto
        row.supportsApproveAll = capable.value
        var answer = BNApprovalModes()
        answer.modes = [row]
        return .approvalModes(answer)
    }) { app, _ in
        let feed = ApprovalModesFeed.of(app)
        feed.appeared()
        defer { feed.disappeared() }
        try await a35Until("original choices") { feed.facts.rows.first?.mode == .auto }
        var alerts = [NSAlert]()
        feed.confirm = { alert in
            alerts.append(alert)
            return false
        }
        feed.setMode(.approveAll, agentID: agent.agentID, hostID: "rec-box")
        #expect(alerts.isEmpty)
        #expect(writes.value.isEmpty)

        capable.value = true
        feed.disappeared()
        feed.appeared()
        try await a35Until("the third choice") { feed.facts.rows.first?.supportsApproveAll == true }
        #expect(ApprovalModeChoice.allChoices.map(\.label) == ["Auto", "Ask", "Approve all"])
        // SwiftUI publishes the controls when a screen reader is attached.
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }

        let suite = "bastion.test.approveAll.\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let style = StyleModel(defaults: try #require(UserDefaults(suiteName: suite)))
        let settings = SettingsWindowController(style: style, drawsLights: true)
        defer { settings.close() }
        settings.model.app = app
        settings.model.page = .approvals
        let root = try #require(settings.window?.contentView)
        @MainActor func button(_ label: String) -> AnyObject? {
            root.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [root]
            var visited = Set<ObjectIdentifier>()
            while let item = stack.popLast() {
                guard visited.insert(ObjectIdentifier(item)).inserted else { continue }
                let value: (() -> Any?)? = item.accessibilityValue
                if item.accessibilityLabel?() == label || value?() as? String == label { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("the Approve all control is accessible") { button("Approve all")?.isAccessibilityEnabled?() == true }
        try #require(button("Approve all")?.accessibilityPerformPress?() == true)
        try await a35Until("confirmation appeared") { !alerts.isEmpty }
        let alert = try #require(alerts.first)
        #expect(alert.messageText.contains(agent.name))
        #expect(alert.messageText.contains("Box"))
        #expect(alert.informativeText.contains("archive workspaces"))
        #expect(alert.buttons.map(\.title) == ["Cancel", "Approve all"])
        #expect(alert.buttons.first?.keyEquivalent == "\r")
        #expect(alert.buttons.last?.hasDestructiveAction == true)
        #expect(feed.facts.rows.first?.mode == .auto)
        #expect(writes.value.isEmpty)

        feed.confirm = { alert in
            alerts.append(alert)
            return true
        }
        try #require(button("Approve all")?.accessibilityPerformPress?() == true)
        try await a35Until("the host confirmed Approve all") {
            feed.facts.rows.first?.mode == .approveAll && feed.facts.rows.first?.isSending == false
        }
        #expect(feed.searchRows().contains { $0.label.contains("Approve all") })
        try await a35Until("Ask enabled") { button("Ask")?.isAccessibilityEnabled?() == true }
        if let shot = ProcessInfo.processInfo.environment["APPROVE_ALL_SCREENSHOT"] {
            try settings.picture().write(to: URL(fileURLWithPath: shot))
        }
        try #require(button("Ask")?.accessibilityPerformPress?() == true)
        try await a35Until("reverted to Ask") {
            feed.facts.rows.first?.mode == .ask && feed.facts.rows.first?.isSending == false
        }
        #expect(writes.value.map(\.mode) == [.approveAll, .ask])
        #expect(writes.value.map(\.agent) == [agent.agentID, agent.agentID])
        #expect(alerts.count == 2)
    }
}

@MainActor @Test
func a1203_grant_from_a_retired_connection_is_not_delivered() async throws {
    let delivered = Shared(false)
    try await withFixApp(answer: { request in
        if case .setApprovalMode = request.body { delivered.value = true }
        return nil
    }) { app, _ in
        let connection = try #require(app.work.connection("rec-box"))
        let current = await connection.chatActionGeneration
        let generation = try #require(current)
        var change = BNSetApprovalMode()
        change.agent = "codex"
        change.mode = .approveAll
        do {
            _ = try await connection.runApprovalModes(.setApprovalMode(change), generation: generation - 1)
            Issue.record("The connection accepted an earlier selection")
        } catch ConnectionError.stopped {
            #expect(!delivered.value)
        }
    }
}
