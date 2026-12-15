import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3615Snapshot() -> BNHostSnapshot {
    func account(_ kind: String, _ name: String) -> BNAgentAccount {
        .with { $0.accountID = BastionID.make(); $0.agent = kind; $0.name = name }
    }
    return .with { snapshot in
        snapshot.organizations = [
            .with {
                $0.organizationID = BastionID.make()
                $0.name = "Studio"
                $0.accounts = [account("claude", "Early"), account("codex", "Early"), account("claude", "Later")]
            },
            .with {
                $0.organizationID = BastionID.make()
                $0.name = "Other"
                $0.accounts = [account("claude", "Primary"), account("claude", "Reserve")]
            },
        ]
    }
}

private func a3615Reading(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: .limitSamples(BNLimitSamples())
    case .usageQuery: .usageReport(BNUsageReport())
    default: nil
    }
}

@MainActor private func a3615Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, DashboardUsage) {
    try await a35Until("the Studio account list") { app.work.hosts().first?.work.organizations.count == 2 }
    dock.controller.attachDashboard()
    let model = try #require(dock.controller.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    dock.controller.openDashboard(page: .usage)
    let page = DashboardUsage.of(model)
    page.show()
    try await a35Until("the usage page without readings") { !page.data.isLoading && page.preference(for: "Later") != nil }
    return (model, page)
}

@MainActor @Test func a3615_realButtonsNameTheMacAndOwnerAndOnlyTheStreamMovesTheMark() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let appKit: NSObject = NSApplication.shared
    let enabled = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: enabled), with: key) }
    let snapshot = a3615Snapshot()
    let writes = Shared<[BNCommand.OneOf_Body]>([])
    let owner = snapshot.organizations[0]
    let choice = try #require(ClaudePreference("Later", in: snapshot.organizations))
    let expected = try #require(ClaudePreference.preferred(choice.request, in: owner))
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .preferClaudeAccount(let request):
            writes.change { $0.append(.preferClaudeAccount(request)) }
            return .organization(expected)
        case .updateOrganization(let request):
            writes.change { $0.append(.updateOrganization(request)) }
            return .done(BNDone())
        default: return a3615Reading(command)
        }
    }) { app, dock in
        let (model, page) = try await a3615Open(app, dock)
        let view = NSHostingView(rootView: DashboardUsagePage(model: model).background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: 336, height: 980)
        let window = host(view, size: size)
        defer { window.close() }
        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let element = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "usage-account-" + id { return element }
                nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("first choice without reported limits") { node("Early.priority.first") != nil }
        #expect(node("Later.priority.choose")?.accessibilityLabel?() == "Use Later in Studio on Box for new Claude chats")
        try #require(node("Later.priority.choose")?.accessibilityPerformPress?() == true)
        try await a35Until("the inline confirmation") { node("Later.priority.confirm") != nil }
        #expect(page.orderChange.prepared && page.chosen?.policy == choice)
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3615-confirm.png")
        let wide = NSSize(width: 940, height: 980)
        window.setContentSize(wide)
        try await a35Until("the pending choice stays on its card at two columns") {
            node("Later.priority.confirm") != nil && node("Reserve.priority.choose")?.isAccessibilityEnabled?() == false
        }
        Attachment.record(try Snapshotter.png(of: view, size: wide, scale: 1), named: "a3615-columns.png")
        try #require(node("Later.priority.cancel")?.accessibilityPerformPress?() == true)
        try await a35Until("cancel restores the button") { node("Later.priority.choose") != nil }
        #expect(writes.value.isEmpty)
        try #require(node("Later.priority.choose")?.accessibilityPerformPress?() == true)
        try await a35Until("a fresh confirmation") { node("Later.priority.confirm") != nil }
        try #require(node("Later.priority.confirm")?.accessibilityPerformPress?() == true)
        try await a35Until("the reply before the host event") { page.orderChange.message != nil }
        #expect(page.orderChange.busy && node("Early.priority.first") != nil)
        #expect(writes.value == [.preferClaudeAccount(choice.request)])
        var updated = app.work.hosts()
        let index = try #require(updated[0].work.organizations.firstIndex { $0.organizationID == owner.organizationID })
        updated[0].work.organizations[index] = expected
        app.work.hosts = { [updated] in updated }
        app.render()
        try await a35Until("the current order") { node("Later.priority.first") != nil && node("Early.priority.choose") != nil }
        #expect(!page.orderChange.busy && page.chosen == nil)
        #expect(page.preference(for: "Primary")?.policy.first == true)
    }
}

@MainActor @Test func a3615_rechecksTheVisibleHostBeforeSendingAndRefusesRetargetedOrBusyChoices() async throws {
    let calls = Shared(0)
    try await withFixApp(snapshot: a3615Snapshot(), answer: { command in
        switch command.body {
        case .preferClaudeAccount, .updateOrganization:
            calls.change { $0 += 1 }
            return a35Error(.failedPrecondition, "Order changed")
        default: return a3615Reading(command)
        }
    }) { app, dock in
        let (model, page) = try await a3615Open(app, dock)
        let first = try #require(page.preference(for: "Early"))
        let choice = try #require(page.preference(for: "Later"))
        let other = try #require(page.preference(for: "Reserve"))
        await page.choose(first)
        #expect(!page.orderChange.prepared)
        await page.choose(choice)
        await page.choose(other)
        #expect(page.chosen == choice && page.orderChange.prepared)
        model.page = .agents
        await page.confirm(choice)
        model.page = .usage
        page.refreshSwitching()
        let original = app.work.hosts
        await page.choose(choice)
        try #require(page.orderChange.prepared)
        var reordered = original()
        let index = try #require(reordered[0].work.organizations.firstIndex { $0.name == "Studio" })
        reordered[0].work.organizations[index].accounts.swapAt(0, 2)
        app.work.hosts = { [reordered] in reordered }
        await page.confirm(choice)
        app.work.hosts = original
        await page.choose(choice)
        try #require(page.orderChange.prepared)
        let connected = app.work.isConnected
        app.work.isConnected = { _ in false }
        await page.confirm(choice)
        app.work.isConnected = connected
        var duplicate = original()
        duplicate[0].work.organizations[index].accounts[0].name = "later"
        app.work.hosts = { [duplicate] in duplicate }
        #expect(page.preference(for: "Later") == nil)
        app.work.hosts = { original() + original() }
        #expect(page.preference(for: "Later") == nil)
        app.work.hosts = original
        #expect(calls.value == 0)
        page.refreshSwitching()
        await page.choose(choice)
        await page.confirm(choice)
        await page.confirm(choice)
        #expect(calls.value == 1 && page.orderChange.message?.contains("Couldn’t confirm") == true)
        #expect(!page.orderChange.busy && page.preference(for: "Early") == first)
        try await withA35(answer: a3615Reading) { legacy in
            app.work.connection = { _ in legacy.connection }
            app.usage.host = { ("rec-box", legacy.connection) }
            page.show()
            let unsupported = try #require(page.preference(for: "Later"))
            await page.choose(unsupported)
            #expect(!page.orderChange.prepared && page.orderChange.message?.contains("up-to-date Mac") == true)
            let changes = await legacy.commands { body -> Bool? in
                switch body {
                case .preferClaudeAccount, .updateOrganization: return true
                default: return nil
                }
            }
            #expect(changes.isEmpty)
        }
    }
}
