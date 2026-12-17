import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4539Overview(
    _ test: @MainActor (AppModel, DashboardController, String, String) async throws -> Void
) async throws {
    let requests = Shared(0)
    try await withFixApp(answer: { request in
        switch request.body {
        case .readRecentTurns, .readRecentTools, .checkedChatAction, .sendPrompt: requests.change { $0 += 1 }
        default: break
        }
        return nil
    }) { app, dock in
        let host = "rec-box", workspace = BastionID.make()
        try await a35Until("the in-memory Mac") { app.hosts[host]?.state.epoch != nil }
        var work = WorkState()
        work.projects = [.with {
            $0.projectID = "p-app"; $0.name = "Study"; $0.kind = .git; $0.createdMs = 1; $0.icon.lookedMs = a959NowMs
        }]
        work.workspaces = [a959Workspace(workspace, "Research")]
        // Equal completion times and sequence numbers must still open different rows.
        func failed() -> BNChat {
            var row = a959Chat(BastionID.make(), workspace, state: .exited, minutesAgo: 1)
            row.title = "Check results"
            row.lastSeq = 10
            row.lastTurn.status = .failed
            row.lastTurn.seq = 8
            row.lastTurn.completedMs = a959NowMs - 540_000
            row.failureSetAside = false
            return row
        }
        let first = failed(), second = failed()
        work.chats = [first, second]
        app.hosts[host]?.work = work
        app.hosts[host]?.verifiedClockOffset = 60
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.layout = { .classic }
        model.clock = { a959Now }
        model.openChat = { _ in Issue.record("Review opened a chat") }
        dock.controller.window?.setContentSize(NSSize(width: 940, height: 760))
        dock.controller.home.show(page: .overview)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let watched = app.chat.followedChats, panes = Set(app.chat.slots.keys)
        try await test(app, board, first.chatID, second.chatID)
        #expect(requests.value == 0)
        #expect(app.chat.followedChats == watched && Set(app.chat.slots.keys) == panes)
        #expect(dock.controller.window?.isVisible != true)
    }
}

@MainActor @Test func a4539_eachFailureMarkRevealsOnlyItsOwnExistingDisclosure() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let wasOn = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: wasOn), with: key) }

    try await a4539Overview { app, board, first, second in
        let model = board.model
        let selection = model.chosenLead
        @MainActor func node(_ id: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var stack: [AnyObject] = [board.view]
            var seen = [ObjectIdentifier: AnyObject]()
            var match: AnyObject?
            while let item = stack.popLast() {
                guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
                if item.accessibilityIdentifier?() == id {
                    guard match == nil else { return nil }
                    match = item
                }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return match
        }
        @MainActor func disclosure(_ id: String) -> String? {
            guard let button = node("dashboard.needs.\(id).failure") else { return nil }
            let value: (() -> Any?)? = button.accessibilityValue
            return value?() as? String
        }
        try await a923Until("two timeline review controls") {
            node("overview.failure." + first) != nil && node("overview.failure." + second) != nil
        }
        let scroll = try a959ScrollView(board)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        for (id, other) in [(first, second), (second, first)] {
            let mark = try #require(node("overview.failure." + id))
            let time = model.clock(of: a959Now.addingTimeInterval(-600))
            #expect(mark.accessibilityLabel?()?.contains("Failed at \(time)") == true)
            #expect(node("dash-open-agent-timeline-" + id) != nil && node("overview.history." + id) != nil)
            try #require(mark.accessibilityPerformPress?() == true)
            try await a923Until("the selected inbox row opens") {
                disclosure(id) == "Expanded" && disclosure(other) == "Collapsed" && scroll.contentView.bounds.minY > 0
            }
            #expect(model.chosenLead == selection && model.page == .overview)
        }
        try #require(node("dashboard.needs.\(second).failure")?.accessibilityPerformPress?() == true)
        try await a923Until("the same inbox control closes it") { disclosure(second) == "Collapsed" }
        app.hosts["rec-box"]?.verifiedClockOffset = nil
        model.refresh()
        try await a923Until("last change has no failure action") {
            node("overview.failure." + second) == nil && node("dash-open-agent-timeline-" + second) != nil
        }
    }
}

@MainActor @Test func a4539_reviewRechecksTheOriginalEventClockMacAndVisibleVisit() async throws {
    try await a4539Overview { app, board, first, second in
        let model = board.model
        let row = try #require(model.inbox.first { $0.id == first })
        let other = try #require(model.inbox.first { $0.id == second })
        let moment = try #require(model.overviewMoments[first])
        try await a923Until("the live failure row") {
            moment.failure(for: row, in: model)?.current(row, in: model) == true
        }
        let failure = try #require(moment.failure(for: row, in: model))
        @MainActor func valid(_ visible: Bool = true) -> Bool {
            moment.canReveal(failure, for: row, in: model, lane: 180, visible: visible)
        }
        try #require(valid())
        #expect(!valid(false))
        #expect(moment.failure(for: other, in: model) == nil)
        #expect(OverviewLaneMoment(agent: row)?.failure(for: row, in: model) == nil)
        let host = try #require(app.hosts[row.hostID])
        for change: (inout AppModel.Host) -> Void in [
            { $0.verifiedClockOffset = nil }, { $0.verifiedClockOffset = 61 },
            { $0.work.chats[0].lastTurn.seq += 1 }, { $0.work.chats[0].lastTurn.completedMs += 1 },
            { $0.work.chats[0].failureSetAside = true }, { $0.work.chats[0].nativeSessionID = "replacement" },
            { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].moveID = BastionID.make() },
            { $0.state.epoch = nil }, { $0.welcomeHostID = "replacement" },
            { $0.work.chats.append(host.work.chats[0]) },
        ] {
            var changed = host
            change(&changed)
            app.hosts[row.hostID] = changed
            #expect(!valid())
            app.hosts[row.hostID] = host
        }
        try #require(valid())
        model.needsYou.projectID = .init(hostID: row.hostID, projectID: "elsewhere")
        #expect(!valid())
        model.needsYou.projectID = nil
        #expect(!valid())
        let current = try #require(moment.failure(for: row, in: model))
        try #require(moment.canReveal(current, for: row, in: model, lane: 180, visible: true))
        model.filter = .running
        model.filter = .all
        #expect(!moment.canReveal(current, for: row, in: model, lane: 180, visible: true))
        let returned = try #require(moment.failure(for: row, in: model))
        model.noteNeedsYouWindow(visible: false)
        #expect(!moment.canReveal(returned, for: row, in: model, lane: 180, visible: true))
        model.noteNeedsYouWindow(visible: true)
        model.clock = { a959Now.addingTimeInterval(DashboardMetrics.laneSpan) }
        model.refresh()
        let expired = try #require(moment.failure(for: row, in: model))
        #expect(!moment.canReveal(expired, for: row, in: model, lane: 180, visible: true))
    }
}
