import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private struct A4057Host: Sendable {
    let snapshot: BNHostSnapshot
    let requests = Shared<[BNSetResetDefault]>([])
    let unexpected = Shared(false)
    let reads = Shared(0)

    init() {
        let studio = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Studio"
            $0.createdMs = 321
            $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
        }
        let other = BNOrganization.with {
            $0.organizationID = BastionID.make()
            $0.name = "Development and documentation team"
            $0.createdMs = 322
            $0.continueAtReset = "off"
        }
        let project = BNProject.with {
            $0.projectID = BastionID.make()
            $0.name = "Store"
            $0.kind = .git
            $0.organizationID = studio.organizationID
        }
        let workspace = BNWorkspace.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = project.projectID
            $0.state = .ready
            $0.name = "Review"
            $0.branch = "review"
        }
        let chat = BNChat.with {
            $0.chatID = BastionID.make()
            $0.workspaceID = workspace.workspaceID
            $0.title = "Summary"
            $0.agent = "claude"
            $0.account = "Work"
            $0.state = .limitWait
            $0.activeMs = 1_799_999_700_000
            $0.lastSeq = 10
            $0.continueAtReset = "on"
        }
        snapshot = .with {
            $0.organizations = [studio, other]
            $0.projects = [project]
            $0.workspaces = [workspace]
            $0.chats = [chat]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory:
            reads.change { $0 += 1 }
            return .limitSamples(BNLimitSamples())
        case .usageQuery:
            reads.change { $0 += 1 }
            return .usageReport(BNUsageReport())
        case .setResetDefault(let change):
            requests.change { $0.append(change) }
            var owner = snapshot.organizations[0]
            owner.continueAtReset = change.continueAtReset
            return .organization(owner)
        case .updateOrganization, .setAccountChange, .updateChat, .retryChat, .checkedChatAction:
            unexpected.change { $0 = true }
            return .done(BNDone())
        default: return nil
        }
    }

    @MainActor func open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, DashboardUsage) {
        try await a35Until("the host snapshot") { app.hosts["rec-box"]?.work.organizations.count == 2 }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let page = DashboardUsage.of(model)
        page.show()
        try await a35Until("verified defaults") { !page.data.isLoading && page.resetDefaults.count == 2 }
        return (model, page)
    }
}

@MainActor @Test func a4057_narrowUsageShowsOnlyVerifiedDefaultsWithoutRequiringAccountSwitching() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let selector = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(selector, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(selector, with: NSNumber(value: before), with: key) }

    let hostData = A4057Host()
    try await withFixApp(snapshot: hostData.snapshot, answer: hostData.answer) { app, dock in
        let (model, page) = try await hostData.open(app, dock)
        let view = NSHostingView(rootView: DashboardUsagePage(model: model))
        let size = NSSize(width: 362, height: 1500)
        let window = host(view, size: size)
        defer { window.close() }

        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var seen = Set<ObjectIdentifier>()
            while let next = pending.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == id { return next }
                pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        let owners = hostData.snapshot.organizations
        let studio = "usage-reset-default-" + owners[0].organizationID
        let other = "usage-reset-default-" + owners[1].organizationID
        try await a35Until("both defaults on the Usage page") {
            !page.data.isLoading && node(studio) != nil && node(other) != nil
        }
        #expect(node(studio)?.accessibilityLabel?() == "Automatically restart after a limit for Studio on Box")
        #expect(node("usage-order") == nil && node("usage-waiting") != nil)
        #expect(page.resetDefaults.first { $0.policy.id == owners[1].organizationID }?.policy.automatic == false)
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a4057-defaults.png")

        app.hosts["rec-box"]?.work.organizations = [owners[1]]
        app.render()
        try await a35Until("the removed organization disappears") { node(studio) == nil && node(other) != nil }
        var duplicate = owners[0]
        duplicate.name = owners[1].name.uppercased()
        app.hosts["rec-box"]?.work.organizations = [duplicate, owners[1]]
        app.render()
        try await a35Until("ambiguous organizations cannot be changed") { node("usage-reset-defaults") == nil }
        #expect(page.resetDefaults.isEmpty && hostData.requests.value.isEmpty && !hostData.unexpected.value)
    }
}

@MainActor @Test func a4057_defaultRequiresLiveConsentAndNeverOverwritesAnIndividualWait() async throws {
    let host = A4057Host()
    try await withFixApp(snapshot: host.snapshot, answer: host.answer) { app, dock in
        let (model, page) = try await host.open(app, dock)
        let owner = host.snapshot.organizations[0]
        let index = try #require(app.hosts["rec-box"]?.work.organizations.firstIndex { $0.organizationID == owner.organizationID })
        @MainActor func current() -> UsageChange<ResetDefault>.Target? { page.currentResetDefault(owner.organizationID) }
        let target = try #require(current())
        let change = UsageChange<ResetDefault>()
        #expect(target.policy.automatic && target.policy.owner == owner)
        try #require(await change.prepare(target, current: { current() }))
        change.cancel()
        await change.confirm(current: { current() })
        try #require(await change.prepare(target, current: { current() }))
        app.hosts["rec-box"]?.work.organizations[index].continueAtReset = "on"
        await change.confirm(current: { current() })
        app.hosts["rec-box"]?.work.organizations[index] = owner
        try #require(await change.prepare(target, current: { current() }))
        let original = app.work.hosts
        app.work.hosts = { original() + original() }
        await change.confirm(current: { current() })
        app.work.hosts = original
        #expect(host.requests.value.isEmpty && !change.prepared)

        let reads = host.reads.value
        try #require(await change.prepare(target, current: { current() }))
        await change.confirm(current: { current() })
        await change.confirm(current: { current() })
        let sent = try #require(host.requests.value.first)
        #expect(host.requests.value.count == 1 && sent.organizationID == owner.organizationID)
        #expect(sent.organizationName == owner.name && sent.createdMs == owner.createdMs)
        #expect(sent.expectedContinueAtReset.isEmpty && sent.continueAtReset == "off")
        #expect(change.busy && change.confirmed == nil && current() == target)
        app.hosts["rec-box"]?.work.organizations[index].continueAtReset = "off"
        app.render()
        change.updated(current())
        try await a35Until("only the fresh stream can confirm the default") { change.confirmed?.policy.automatic == false }
        #expect(!change.busy && change.message == nil)
        #expect(page.resetDefaults.first { $0.policy.id == owner.organizationID }?.policy.automatic == false)
        #expect(page.waiting?.rows?.first?.policy.automatic == true)
        #expect(app.hosts["rec-box"]?.work.chats == host.snapshot.chats)
        #expect(!host.unexpected.value && host.reads.value == reads)

        let updated = try #require(current())
        try #require(await change.prepare(updated, current: { current() }))
        model.page = .agents
        await change.confirm(current: { current() })
        model.page = .usage
        #expect(!change.prepared && host.requests.value.count == 1)
    }
}
