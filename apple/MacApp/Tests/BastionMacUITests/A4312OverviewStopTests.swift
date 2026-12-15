import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4312Overview(
    _ test: @MainActor (AppModel, DashboardController, DashboardAgent, DashboardAgent, String) async throws -> Void
) async throws {
    try await withFixApp { app, dock in
        let host = "rec-box", space = BastionID.make()
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git; $0.icon.lookedMs = a959NowMs
        }]
        work.workspaces = [a959Workspace(space, "Research")]
        func record(_ status: BNTurnStatus, parent: String = "") -> BNChat {
            var chat = a959Chat(BastionID.make(), space, state: .idle, minutesAgo: 1)
            chat.parentChatID = parent
            chat.lastSeq = 10
            chat.lastTurn.status = status
            chat.lastTurn.seq = 8
            chat.lastTurn.completedMs = chat.activeMs
            return chat
        }
        let lead = record(.interrupted), child = record(.interrupted, parent: lead.chatID), other = record(.completed)
        work.chats = [lead, child, other]
        app.hosts[host]?.work = work
        let watches = app.chat.followedChats
        let panes = Set(app.chat.slots.keys)
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        model.clock = { a959Now }
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        try #require(board.isInFront && board.view.window?.isVisible == false)
        let parent = try #require(model.shownLeads.first { $0.id == lead.chatID })
        let helper = try #require(parent.children.first { $0.id == child.chatID })
        try #require(model.openLead?.id == parent.id)
        try await test(app, board, parent, helper, other.chatID)
        #expect(app.chat.followedChats == watches && Set(app.chat.slots.keys) == panes)
        #expect(dock.controller.window?.isVisible == false && dock.controller.window?.isKeyWindow == false)
    }
}

@MainActor @Test func a4312_onlyTheOpenFamilyShowsVerifiedStopsAndNeverChangesItsCounts() async throws {
    try await a4312Overview { app, board, lead, child, other in
        let model = board.model
        let visit = model.overviewVisit
        let dots = app.chat.railDots()
        let rows = model.state.all
        @MainActor func stops() -> Set<String> { DashboardLastTurn.stoppedOnOverview(in: model, visit: visit) }
        #expect(stops() == [lead.id, child.id])
        #expect(model.count(.failed) == 0 && model.waitingCount == 0)
        #expect(OverviewLaneMoment(agent: lead, offset: 0, result: lead.lastTurn)?.title == "Last change")
        #expect(model.state.all == rows && app.chat.railDots() == dots)
        model.chosenLead = other
        #expect(stops() == [lead.id])
        model.chosenLead = lead.id
        #expect(stops().contains(child.id))
        model.needsYou.windowHidden = true
        #expect(stops().isEmpty)
        model.needsYou.windowHidden = false
        model.showProjects()
        #expect(stops().isEmpty)
        model.leaveProjects()
        #expect(stops().isEmpty)
        #expect(DashboardLastTurn.stoppedOnOverview(in: model, visit: model.overviewVisit) == [lead.id, child.id])
        model.filter = .needsYou
        #expect(DashboardLastTurn.stoppedOnOverview(in: model, visit: model.overviewVisit).isEmpty)
        model.filter = .all
        model.layout = { .notion }
        #expect(DashboardLastTurn.stoppedOnOverview(in: model, visit: model.overviewVisit).isEmpty)
    }
}

@MainActor @Test func a4312_replacingAReportOrWaitingOnAnApprovalRetiresTheBadge() async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }
    try await a4312Overview { app, board, lead, child, _ in
        let model = board.model
        @MainActor func label() -> String? {
            board.view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let next = stack.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == "dashboard.lead." + lead.id { return next.accessibilityLabel?() }
                stack += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a923Until("the stopped lead in Overview") { label() == lead.name + ", Stopped" }
        let host = try #require(app.hosts[lead.hostID])
        app.hosts[lead.hostID]?.work.chats[1].pendingApprovals = 1
        #expect(DashboardLastTurn.stoppedOnOverview(in: model, visit: model.overviewVisit) == [lead.id])
        app.hosts[lead.hostID] = host
        app.hosts[lead.hostID]?.work.chats[0].lastTurn.status = .completed
        #expect(DashboardLastTurn.stoppedOnOverview(in: model, visit: model.overviewVisit) == [child.id])
        model.refresh()
        try await a923Until("the current lead without the old stop") { label() == lead.name + ", " + lead.status.word }
        app.hosts[lead.hostID]?.work.chats.append(host.work.chats[1])
        #expect(DashboardLastTurn.stoppedOnOverview(in: model, visit: model.overviewVisit).isEmpty)
    }
}
