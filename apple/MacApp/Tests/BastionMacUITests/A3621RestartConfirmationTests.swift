import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor @Test func a3621_onlyTheStillVisibleWaitGetsAReadableConfirmationAfterItsEvent() async throws {
    let owner = BNOrganization.with { $0.organizationID = BastionID.make(); $0.name = "Studio" }
    let project = BNProject.with { $0.projectID = BastionID.make(); $0.organizationID = owner.organizationID }
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.state = .ready
        $0.name = "Landing"
    }
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = space.workspaceID
        $0.agent = "claude"
        $0.title = "Check standings before submitting the release"
        $0.lastSeq = 2
        $0.state = .limitWait
        $0.continueAtReset = "off"
    }
    let snapshot = BNHostSnapshot.with {
        $0.organizations = [owner]
        $0.projects = [project]
        $0.workspaces = [space]
        $0.chats = [chat]
    }
    let sent = Shared<[BNCheckedChatAction]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        switch command.body {
        case .limitHistory: return .limitSamples(BNLimitSamples())
        case .usageQuery: return .usageReport(BNUsageReport())
        case .checkedChatAction(let check):
            sent.change { $0.append(check) }
            return .done(BNDone())
        default: return nil
        }
    }) { app, dock in
        try await a35Until("the pending chat") { app.work.hosts().first?.work.chats.first?.chatID == chat.chatID }
        dock.controller.attachDashboard()
        let model = try #require(dock.controller.dashboard?.model)
        model.registeredApp = { [weak app] in app }
        dock.controller.openDashboard(page: .usage)
        let usage = DashboardUsage.of(model)
        usage.show()
        try await a35Until("the waiting row") { usage.waiting?.rows?.count == 1 }
        let action = UsageWaitAction()
        @MainActor func current() -> UsageWaitAction.Target? { usage.wait(id: chat.chatID, order: [chat.chatID]) }
        let original = try #require(current())
        try #require(await action.prepare(original) { current() })
        await action.confirm { current() }
        #expect(action.confirmed == nil && action.busy)
        #expect(sent.value.count == 1 && sent.value.first?.action == .continueAtReset(true))
        var hosts = app.work.hosts()
        hosts[0].work.chats[0].continueAtReset = "on"
        app.work.hosts = { [hosts] in hosts }
        app.render()
        let latest = try #require(current())
        #expect(usage.wait(id: chat.chatID, order: []) == nil)
        action.updated(latest)
        try await a35Until("the host confirmed the explicit preference") { action.confirmed == latest }
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let kit: NSObject = NSApplication.shared
        let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
        defer { _ = kit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: previous), with: key) }
        let row = DashboardUsageSwitch(
            target: latest, look: model.look, title: latest.policy.title,
            switchLabel: latest.policy.action, identifier: "wait", enabled: latest.policy.canChange,
            resolve: { current() },
            notice: { latest.policy.restartNotice(now: Date(), timeZone: .gmt, locale: .current) }, action: action
        ) { EmptyView() }
        let size = NSSize(width: 292, height: 240)
        let view = NSHostingView(rootView: row.padding().background(Color(model.look.tokens.work.color())))
        let window = host(view, size: size)
        defer { window.close() }
        @MainActor func confirmation() -> String? {
            view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [view]
            var visited = Set<ObjectIdentifier>()
            while let element = pending.popLast() {
                guard visited.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == "wait.confirmed" {
                    let value: (() -> Any?)? = element.accessibilityValue
                    return (value?() as? String) ?? element.accessibilityLabel?()
                }
                pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("a named, accessible unscheduled confirmation") {
            confirmation()?.contains(chat.title) == true && confirmation()?.contains("No restart is scheduled") == true
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3621-confirmed.png")
        model.noteNeedsYouWindow(visible: false)
        action.updated(current())
        try await a35Until("the hidden destination clears feedback") { confirmation() == nil }
        #expect(action.confirmed == nil)
    }
}
