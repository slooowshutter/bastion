import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor func a4324Overview(
    _ test: @MainActor (AppModel, DashboardController, String, String, String) async throws -> Void
) async throws {
    try await withFixApp { app, dock in
        let host = "rec-box", space = BastionID.make()
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git; $0.icon.lookedMs = a959NowMs
        }]
        work.workspaces = [a959Workspace(space, "Research")]
        func running(_ start: UInt64, parent: String = "") -> BNChat {
            var chat = a959Chat(BastionID.make(), space, state: .running, minutesAgo: 1)
            chat.parentChatID = parent
            chat.lastSeq = 2
            chat.turnStartedMs = start
            return chat
        }
        let lead = running(a959NowMs - 120_000)
        let child = running(a959NowMs - 90_000, parent: lead.chatID)
        let other = a959Chat(BastionID.make(), space, state: .idle, minutesAgo: 1)
        work.chats = [lead, child, other]
        app.hosts[host]?.work = work
        app.hosts[host]?.clockOffset = 60
        let watched = app.chat.followedChats
        let panes = Set(app.chat.slots.keys)
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        model.clock = { a959Now }
        model.openChat = { _ in Issue.record("Reading a turn opened a chat") }
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        try #require(board.isInFront && board.view.window?.isVisible == false)
        try #require(model.openLead?.id == lead.chatID)
        try await test(app, board, lead.chatID, child.chatID, other.chatID)
        #expect(app.chat.followedChats == watched && Set(app.chat.slots.keys) == panes)
        #expect(dock.controller.window?.isVisible == false && dock.controller.window?.isKeyWindow == false)
    }
}

@MainActor @Test func a4324_onlyTheOpenFamilySharesTheVerifiedClock() async throws {
    try await a4324Overview { app, board, lead, child, other in
        let model = board.model
        @MainActor func current() -> [String: DashboardRunningTurn] { DashboardRunningTurn.onOverview(in: model) }
        #expect(current()[lead]?.elapsed == "3m 0s")
        #expect(current()[child]?.elapsed == "2m 30s")
        model.chosenLead = other
        #expect(Set(current().keys) == [lead])
        model.chosenLead = lead
        let original = try #require(app.hosts["rec-box"])
        for change: (inout AppModel.Host) -> Void in [
            { $0.work.chats[0].clearTurnStartedMs() },
            { $0.work.chats[0].turnStartedMs = a959NowMs },
            { $0.work.chats[0].nativeSessionID = "replacement" },
            { $0.work.chats[0].pendingApprovals = 1 },
        ] {
            var host = original
            change(&host)
            app.hosts["rec-box"] = host
            #expect(Set(current().keys) == [child])
        }
        app.hosts["rec-box"] = original
        app.hosts["rec-box"]?.verifiedClockOffset = nil
        #expect(current().isEmpty)
        app.hosts["rec-box"] = original
        app.hosts["rec-box"]?.work.workspaces[0].moveID = BastionID.make()
        #expect(current().isEmpty)
        app.hosts["rec-box"] = original
        model.needsYou.windowHidden = true
        #expect(current().isEmpty)
        model.needsYou.windowHidden = false
        model.filter = .needsYou
        #expect(current().isEmpty)
        model.filter = .all
        #expect(Set(current().keys) == [lead, child])
    }
}

@MainActor @Test func a4324_turnAndLastChangeStayDistinctOnClassicCards() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }
    try await a4324Overview { _, board, lead, child, other in
        board.view.window?.setContentSize(NSSize(width: DashboardMetrics.treeFrom, height: DashboardMetrics.column))
        @MainActor func label(_ id: String) -> String? {
            board.view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let next = stack.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == id { return next.accessibilityLabel?() }
                stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("two different turn times and the original activity") {
            label("dashboard.elapsed." + lead) == "Turn started 3m 0s ago · Includes waits"
                && label("dashboard.elapsed." + child) == "Turn started 2m 30s ago · Includes waits"
                && label("dashboard.activity." + lead) == "Last change 1m ago"
        }
        board.model.clock = { a959Now.addingTimeInterval(60) }
        board.model.chosenLead = other
        board.model.refresh()
        try await a923Until("the updated clock and the folded child") {
            label("dashboard.elapsed." + lead) == "Turn started 4m 0s ago · Includes waits"
                && label("dashboard.elapsed." + child) == nil
                && label("dashboard.activity." + lead) == "Last change 2m ago"
        }
    }
}
