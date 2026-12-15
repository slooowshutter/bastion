import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3594Snapshot() -> BNHostSnapshot {
    func account(_ kind: String, _ name: String) -> BNAgentAccount {
        .with { $0.accountID = BastionID.make(); $0.agent = kind; $0.name = name }
    }
    func owner(_ name: String, _ accounts: [BNAgentAccount], manual: Bool = false) -> BNOrganization {
        .with {
            $0.organizationID = BastionID.make()
            $0.name = name
            $0.createdMs = 321
            $0.accounts = accounts
            if manual { $0.accountChange = "manual" }
        }
    }
    return .with {
        $0.organizations = [
            owner("Studio", [account("claude", "Early"), account("codex", "Work"), account("claude", "Later"), account("codex", "Reserve")]),
            owner("Single account", [account("claude", "Standard")]),
            owner("Development and documentation team", [account("codex", "North"), account("codex", "South")], manual: true),
        ]
        $0.organizations[1].createdMs = 322
        $0.organizations[2].createdMs = 323
    }
}

private func a3594Usage(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: .limitSamples(BNLimitSamples())
    case .usageQuery: .usageReport(BNUsageReport())
    default: nil
    }
}

@MainActor private func a3594Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, DashboardUsage) {
    try await a35Until("organizations") { app.work.hosts().first?.work.organizations.count == 3 }
    dock.controller.attachDashboard()
    let model = try #require(dock.controller.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    dock.controller.openDashboard(page: .usage)
    let page = DashboardUsage.of(model)
    page.show()
    try await a35Until("Usage accounts") { !page.data.isLoading }
    try #require(page.switching.count == 2)
    return (model, page)
}

@MainActor @Test func a3594_confirmOnlyTheExactVisibleMacAndOrderThenWaitForTheHost() async throws {
    let snapshot = a3594Snapshot()
    let calls = Shared<[BNSetAccountChange]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .setAccountChange(let change) = command.body else { return a3594Usage(command) }
        calls.change { $0.append(change) }
        var saved = snapshot.organizations[0]
        saved.accountChange = change.accountChange
        return .organization(saved)
    }) { app, dock in
        let (model, page) = try await a3594Open(app, dock)
        let target = try #require(page.switching.first)
        let owner = snapshot.organizations[0]
        #expect(target.hostID == "rec-box" && target.machine == "Box")
        #expect(target.policy.automatic)
        #expect(target.policy.orders == ["Claude Code · Early → Later", "Codex · Work → Reserve"])
        #expect(page.switching.last?.policy.automatic == false)
        let action = AccountSwitchAction()
        @MainActor func current() -> AccountSwitchAction.Target? { page.currentSwitches().first }
        try #require(await action.prepare(target, current: { current() }))
        action.cancel()
        await action.confirm(current: { current() })
        let original = app.work.hosts
        var updated = original()
        updated[0].work.organizations[0].accounts.swapAt(0, 2)
        try #require(await action.prepare(target, current: { current() }))
        app.work.hosts = { [updated] in updated }
        await action.confirm(current: { current() })
        app.work.hosts = original
        try #require(await action.prepare(target, current: { current() }))
        model.page = .agents
        await action.confirm(current: { current() })
        #expect(calls.value.isEmpty)
        model.page = .usage
        try #require(await action.prepare(target, current: { current() }))
        await action.confirm(current: { current() })
        await action.confirm(current: { current() })
        let sent = try #require(calls.value.first)
        #expect(calls.value.count == 1 && sent.organizationID == owner.organizationID && sent.organizationName == owner.name)
        #expect(sent.createdMs == owner.createdMs && sent.expectedAccounts == owner.accounts)
        #expect(sent.expectedAccountChange.isEmpty && sent.accountChange == "manual")
        #expect(action.busy && action.message != nil && page.switching.first?.policy.automatic == true)
        var refreshed = original()
        refreshed[0].work.organizations[0].accountChange = "manual"
        app.work.hosts = { [refreshed] in refreshed }
        app.render()
        #expect(page.switching.first?.policy.automatic == false)
        action.updated(current())
        #expect(!action.busy && action.message == nil)
    }
}

@MainActor @Test func a3594_ambiguousOrOfflineMacCannotSendAndRefusalDoesNotChangeTheOrder() async throws {
    let sent = Shared(0)
    try await withFixApp(snapshot: a3594Snapshot(), answer: { command in
        if case .setAccountChange = command.body {
            sent.change { $0 += 1 }
            return a35Error(.failedPrecondition, "Order changed")
        }
        return a3594Usage(command)
    }) { app, dock in
        let (_, page) = try await a3594Open(app, dock)
        let original = app.work.hosts
        let target = try #require(page.switching.last)
        var other = try #require(original().first)
        other.chip.id = "other"
        other.work.organizations[0].name = "Another machine"
        app.work.hosts = { [other] in original() + [other] }
        #expect(!page.currentSwitches().contains { $0.policy.owner.name == "Another machine" })
        app.work.hosts = { original() + original() }
        #expect(page.currentSwitches().isEmpty)
        app.work.hosts = original
        let ready = app.work.isConnected
        app.work.isConnected = { _ in false }
        #expect(page.currentSwitches().isEmpty)
        app.work.isConnected = ready
        let action = AccountSwitchAction()
        try #require(await action.prepare(target, current: { page.currentSwitches().last }))
        await action.confirm(current: { page.currentSwitches().last })
        #expect(action.message?.contains("Couldn’t confirm") == true && !action.busy)
        #expect(sent.value == 1 && page.switching.last == target)
    }
}

@MainActor private func a3594Nodes(_ view: NSView) -> [AnyObject] {
    view.layoutSubtreeIfNeeded()
    var pending: [AnyObject] = [view]
    var visited = Set<ObjectIdentifier>()
    var result: [AnyObject] = []
    while let node = pending.popLast() {
        guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
        result.append(node)
        pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return result
}

@MainActor @Test func a3594_realNarrowSwitchAdvisesOnAnOlderMacWithoutSendingOrReplaying() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let appKit: NSObject = NSApplication.shared
    let before = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    try await withA35(answer: a3594Usage) { legacy in
        try await withFixApp(snapshot: a3594Snapshot(), answer: a3594Usage) { app, dock in
            let (model, page) = try await a3594Open(app, dock)
            let medium = NSSize(width: 900, height: 900)
            let dashboard = NSHostingView(rootView: DashboardUsagePage(model: model))
            let wide = host(dashboard, size: medium)
            defer { wide.close() }
            try await a35Until("the order card beside the third account") {
                a3594Nodes(dashboard).contains { $0.accessibilityIdentifier?() == "usage-order" }
            }
            Attachment.record(try Snapshotter.png(of: dashboard, size: medium, scale: 1), named: "a3594-medium.png")
            app.work.connection = { _ in legacy.connection }
            app.usage.host = { ("rec-box", legacy.connection) }
            page.show()
            let target = try #require(page.switching.first)
            try #require(await target.connection.connectionVersion == 1)
            let size = NSSize(width: 286, height: 620)
            let view = NSHostingView(rootView: DashboardAccountSwitch(usage: page, look: model.look)
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(Color(model.look.tokens.work.color())))
            let window = host(view, size: size)
            defer { window.close() }
            let switches = a3594Nodes(view).filter { ($0.accessibilityIdentifier?() ?? "").hasPrefix("usage-order-switch-") }
            try #require(switches.count == 2)
            let control = try #require(switches.first { $0.accessibilityIdentifier?() == "usage-order-switch-\(target.policy.id)" })
            #expect(control.accessibilityLabel?() == "Switch accounts at the limit for Studio on Box")
            try #require(control.accessibilityPerformPress?() == true)
            try await a35Until("the update advice") {
                a3594Nodes(view).contains { node in
                    let value: (() -> Any?)? = node.accessibilityValue
                    return (node.accessibilityLabel?() ?? "").contains("up-to-date Mac")
                        || ((value?() as? String) ?? "").contains("up-to-date Mac")
                }
            }
            #expect(page.switching.first == target)
            let changes: [BNSetAccountChange] = await legacy.commands { if case .setAccountChange(let change) = $0 { change } else { nil } }
            #expect(changes.isEmpty)
            Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3594-narrow.png")
        }
    }
}
