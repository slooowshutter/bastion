import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private func a3599Snapshot() -> BNHostSnapshot {
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
    }
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.name = "Store"
        $0.kind = .git
        $0.organizationID = owner.organizationID
    }
    let workspace = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.state = .ready
        $0.name = "Checkout"
        $0.branch = "checkout"
    }
    let now = UInt64(Date().timeIntervalSince1970 * 1000)
    func chat(_ title: String, activity: UInt64) -> BNChat {
        .with {
            $0.chatID = BastionID.make()
            $0.workspaceID = workspace.workspaceID
            $0.title = title
            $0.agent = "claude"
            $0.account = "Work"
            $0.state = .limitWait
            $0.createdMs = now - 7_200_000
            $0.activeMs = activity
            $0.lastSeq = 10
        }
    }
    var scheduled = chat("Receipt summary", activity: now - 3_600_000)
    scheduled.resetsAtMs = now + 3_600_000
    scheduled.continuesAtMs = now + 3_660_000
    var manual = chat("Payment screen with a long title that needs to wrap", activity: now - 600_000)
    manual.continueAtReset = "off"
    return .with {
        $0.organizations = [owner]
        $0.projects = [project]
        $0.workspaces = [workspace]
        $0.chats = [scheduled, manual]
    }
}

private func a3599Usage(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
    switch command.body {
    case .limitHistory: .limitSamples(BNLimitSamples())
    case .usageQuery: .usageReport(BNUsageReport())
    default: nil
    }
}

@MainActor private func a3599Open(_ app: AppModel, _ dock: DockAppHost) async throws -> (DashboardModel, DashboardUsage) {
    try await a35Until("both waiting chats") { app.work.hosts().first?.work.chats.count == 2 }
    dock.controller.attachDashboard()
    let model = try #require(dock.controller.dashboard?.model)
    model.registeredApp = { [weak app] in app }
    dock.controller.openDashboard(page: .usage)
    let usage = DashboardUsage.of(model)
    usage.show()
    try await a35Until("Usage has loaded") { !usage.data.isLoading }
    try #require(usage.waiting?.rows?.count == 2)
    return (model, usage)
}

@MainActor @Test func a3599_checkedOnAndOffOnlyAfterConfirmWithARealOrderAndNoOptimism() async throws {
    let snapshot = a3599Snapshot()
    let requests = Shared<[BNCheckedChatAction]>([])
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .checkedChatAction(let check) = command.body else { return a3599Usage(command) }
        requests.change { $0.append(check) }
        return .done(BNDone())
    }) { app, dock in
        let (_, usage) = try await a3599Open(app, dock)
        let waiting = try #require(usage.waiting)
        let rows = try #require(waiting.rows)
        let order = rows.map(\.policy.id)
        #expect(order == snapshot.chats.map(\.chatID))
        #expect(rows.map(\.policy.automatic) == [true, false])
        #expect(rows.allSatisfy { $0.policy.canChange && $0.machine == "Box" && $0.hostID == "rec-box" })
        #expect(waiting.summary == UsageWait.summary(rows.map(\.policy)))
        #expect(waiting.summary.contains("2 chats") && waiting.summary.contains("1 automatic restart"))
        let details = rows.map { $0.policy.detail(now: usage.data.now, timeZone: usage.data.timeZone, locale: Locale(identifier: "en_US")) }
        #expect(details[0].contains("Restart scheduled for"))
        #expect(details[1].contains("Reset time unknown") && details[1].contains("Waits for you"))
        for (index, row) in rows.enumerated() {
            let action = UsageWaitAction()
            @MainActor func current() -> UsageWaitAction.Target? { usage.currentWait(row, order: order) }
            try #require(await action.prepare(row, current: { current() }))
            action.cancel()
            await action.confirm(current: { current() })
            #expect(requests.value.count == index)
            try #require(await action.prepare(row, current: { current() }))
            await action.confirm(current: { current() })
            await action.confirm(current: { current() })
            #expect(requests.value.count == index + 1)
            let check = try #require(requests.value.last)
            #expect(check.expected == snapshot.chats[index])
            #expect(check.action == .continueAtReset(!row.policy.automatic))
            #expect(action.busy && usage.waiting == waiting)
            action.updated(nil)
            #expect(!action.busy && action.message == nil)
        }
        var empty = app.work.hosts()
        empty[0].work.chats.removeAll()
        app.work.hosts = { [empty] in empty }
        app.render()
        #expect(usage.waiting?.rows?.isEmpty == true)
        #expect(usage.waiting?.summary == UsageWait.summary([]))
        app.work.isConnected = { _ in false }
        app.render()
        #expect(usage.waiting == nil)
    }
}

@MainActor @Test func a3599_reorderedChatsChangesToTheWaitAndAReplacedMacInvalidateApproval() async throws {
    let sent = Shared(0)
    try await withFixApp(snapshot: a3599Snapshot(), answer: { command in
        guard case .checkedChatAction = command.body else { return a3599Usage(command) }
        sent.change { $0 += 1 }
        return a35Error(.failedPrecondition, "The wait ended")
    }) { app, dock in
        let (model, usage) = try await a3599Open(app, dock)
        let rows = try #require(usage.waiting?.rows)
        let row = try #require(rows.first)
        let order = rows.map(\.policy.id)
        let original = app.work.hosts
        let action = UsageWaitAction()
        @MainActor func current() -> UsageWaitAction.Target? { usage.currentWait(row, order: order) }
        let live = try #require(original().first?.work.chats)
        let selected = try #require(live.firstIndex { $0.chatID == row.policy.id })
        let other = try #require(live.firstIndex { $0.chatID != row.policy.id })
        for index in [selected, other] {
            try #require(await action.prepare(row, current: { current() }))
            var changed = original()
            if index == selected { changed[0].work.chats[index].lastSeq += 1 }
            else { changed[0].work.chats[index].activeMs = live[selected].activeMs - 1 }
            app.work.hosts = { [changed] in changed }
            #expect(current() == nil)
            await action.confirm(current: { current() })
            app.work.hosts = original
        }
        try #require(await action.prepare(row, current: { current() }))
        model.noteNeedsYouWindow(visible: false)
        await action.confirm(current: { current() })
        model.noteNeedsYouWindow(visible: true)
        try await withA35(answer: a3599Usage) { replacement in
            let old = app.work.connection
            try #require(await action.prepare(row, current: { current() }))
            app.work.connection = { _ in replacement.connection }
            await action.confirm(current: { current() })
            app.work.connection = old
        }
        #expect(sent.value == 0)
        try #require(await action.prepare(row, current: { current() }))
        await action.confirm(current: { current() })
        #expect(sent.value == 1 && !action.busy)
        #expect(action.message != nil && usage.waiting?.rows == rows)
    }
}

@MainActor @Test func a3599_narrowWaitingRowsExposeTimingAndTheCorrectRestartControls() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let appKit: NSObject = NSApplication.shared
    let before = appKit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = appKit.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    var snapshot = a3599Snapshot()
    snapshot.chats[1].pendingApprovals = 1
    try await withFixApp(snapshot: snapshot, answer: a3599Usage) { app, dock in
        let (model, usage) = try await a3599Open(app, dock)
        let waiting = try #require(usage.waiting)
        let rows = try #require(waiting.rows)
        let view = NSHostingView(rootView: DashboardUsageWait(usage: usage, waiting: waiting, look: model.look)
            .environment(\.locale, Locale(identifier: "en_US"))
            .frame(width: 286)
            .background(Color(model.look.tokens.work.color())))
        let size = NSSize(width: 286, height: ceil(view.fittingSize.height))
        let window = host(view, size: size)
        defer { window.close() }
        var nodes: [AnyObject] = [view]
        var visited = Set<ObjectIdentifier>()
        var labels: [String: String] = [:]
        var enabled: [String: Bool] = [:]
        var texts: [String] = []
        while let node = nodes.popLast() {
            guard visited.insert(ObjectIdentifier(node)).inserted else { continue }
            if let name = node.accessibilityLabel?() {
                texts.append(name)
                if let id = node.accessibilityIdentifier?() {
                    labels[id] = name
                    enabled[id] = node.isAccessibilityEnabled?()
                }
            }
            let value: (() -> Any?)? = node.accessibilityValue
            if let text = value?() as? String { texts.append(text) }
            nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        #expect(rows.map(\.policy.canChange) == [true, false])
        for row in rows {
            let chat = row.policy
            let label = try #require(labels["usage-wait-switch-\(chat.id)"])
            #expect(enabled["usage-wait-switch-\(chat.id)"] == chat.canChange)
            #expect(label.contains(chat.title) && label.contains(chat.workspace) && label.contains(row.machine))
            let detail = chat.detail(now: usage.data.now, timeZone: usage.data.timeZone, locale: Locale(identifier: "en_US"))
            #expect(texts.contains(detail))
        }
        Attachment.record(try Snapshotter.png(of: view, size: size, scale: 1), named: "a3599-waiting.png")
    }
}
