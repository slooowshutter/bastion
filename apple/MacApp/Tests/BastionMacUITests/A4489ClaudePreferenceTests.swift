import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4489Wire: TransportDialer, Transport {
    let host: FixHost
    let held = Shared<Data?>(nil)

    func dial() async throws -> any Transport { self }
    func close() async { await host.cut() }
    func receive() async throws -> Data? { await host.next() }
    func send(_ frame: Data) async throws {
        if case .message(let message) = try FrameCodec.decodeFromClient(frame),
           case .command(let command) = message.body, case .preferClaudeAccount = command.body {
            held.value = frame
        } else {
            await host.received(frame)
        }
    }
}

@MainActor @Test(arguments: ["event first", "reply first", "hidden", "refused"])
func a4489_macUsageOnlyConfirmsTheVisibleChoiceAfterBothSignals(_ scenario: String) async throws {
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.accounts = ["Primary", "Backup"].map { name in
            .with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = name }
        }
    }
    let snapshot = BNHostSnapshot.with { $0.organizations = [owner] }
    let choice = try #require(ClaudePreference("Backup", in: [owner]))
    let expected = try #require(ClaudePreference.preferred(choice.request, in: owner))
    let wire = A4489Wire(host: FixHost(snapshot: snapshot) { command in
        switch command.body {
        case .limitHistory: .limitSamples(BNLimitSamples())
        case .usageQuery: .usageReport(BNUsageReport())
        case .preferClaudeAccount: scenario == "refused" ? a35Error(.failedPrecondition, "Changed") : .organization(expected)
        default: nil
        }
    })
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    await client.start()
    defer { Task { await client.stop() } }
    try await a35Until("account connection ready") { await client.chatActionGeneration != nil }
    try await withFixApp(snapshot: snapshot) { app, dock in
        try await a35Until("organization loaded") { app.work.hosts().first?.work.organizations == [owner] }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        app.work.connection = { _ in client }
        app.usage.host = { ("rec-box", client) }
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("visible choice") { usage.preference(for: "Backup") != nil }
        let target = try #require(usage.preference(for: "Backup"))
        await usage.choose(target)
        try #require(usage.orderChange.prepared)
        let sending = Task { await usage.confirm(target) }
        try await a35Until("priority request sent") { wire.held.value != nil }
        let frame = try #require(wire.held.value)
        if scenario == "reply first" || scenario == "refused" {
            await wire.host.received(frame)
            await sending.value
            #expect(usage.orderChange.confirmed == nil && usage.orderChange.message != nil)
            #expect(usage.orderChange.busy == (scenario == "reply first"))
        }
        var hosts = app.work.hosts()
        hosts[0].work.organizations = [expected]
        app.work.hosts = { [hosts] in hosts }
        usage.refreshSwitching()
        #expect(usage.chosen == nil)
        if scenario == "event first" || scenario == "hidden" {
            #expect(usage.orderChange.confirmed == nil && usage.orderChange.busy)
            if scenario == "hidden" { model.page = .agents; usage.refreshSwitching(); model.page = .usage }
            await wire.host.received(frame)
            await sending.value
        }
        if scenario == "hidden" || scenario == "refused" {
            #expect(usage.orderChange.target == nil && usage.orderChange.confirmed == nil)
            return
        }
        let latest = try #require(usage.preference(for: "Backup"))
        try await a35Until("confirmed in live order") { usage.orderChange.confirmed == latest }
        #expect(!usage.orderChange.busy && usage.orderChange.message == nil)
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let kit: NSObject = NSApplication.shared
        let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: previous), with: key) }
        let row = DashboardClaudePreference(usage: usage, target: latest, look: model.look, allowance: nil)
        let view = NSHostingView(rootView: row.padding())
        let window = host(view, size: NSSize(width: 300, height: 200))
        defer { window.close() }
        @MainActor func hasNotice() -> Bool {
            view.layoutSubtreeIfNeeded()
            var nodes: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let node = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
                if node.accessibilityIdentifier?() == "usage-account-Backup.priority.confirmed" {
                    let value: (() -> Any?)? = node.accessibilityValue
                    let text = (value?() as? String) ?? node.accessibilityLabel?()
                    return text == latest.policy.success(on: "Box")
                }
                nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return false
        }
        try await a35Until("accessible account notice") { hasNotice() }
        let first = try #require(usage.preference(for: "Primary"))
        await usage.choose(first)
        #expect(usage.orderChange.prepared && usage.orderChange.confirmed == nil)
        try await a35Until("new selection retires notice") { !hasNotice() }
        usage.clearPreference()
        #expect(usage.orderChange.target == nil)
    }
}
