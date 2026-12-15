import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func a4338Turn(_ sequence: UInt64, _ start: UInt64, _ end: UInt64,
                       _ status: BNTurnStatus, reported: UInt64? = nil) -> BNRecordedTurn {
    .with {
        $0.startedSeq = sequence
        $0.startedMs = start
        $0.outcome.seq = sequence + 1
        $0.outcome.completedMs = end
        $0.outcome.status = status
        if let reported { $0.outcome.durationMs = reported }
    }
}

@Test func a4338_onlyTheDrawingClipsAndReportedZeroStaysDistinctFromAbsent() throws {
    let now = a959NowMs + 60_000
    let span = UInt64(DashboardMetrics.laneSpan * 1000)
    let turns = [
        a4338Turn(1, now - 3 * span, now - 2 * span, .failed),
        a4338Turn(3, now - 2 * span, now - span / 2, .interrupted),
        a4338Turn(5, now - span / 4, now, .completed, reported: 0),
        a4338Turn(7, now, now, .maxTurns, reported: 900),
    ]
    let marks = try #require(OverviewTurnInterval.visible(turns, now: a959Now, offset: 60))
    try #require(marks.map(\.id) == [3, 5, 7])
    #expect(marks[0].left == 0 && marks[0].right == 0.5)
    #expect(marks[0].start == a959Now.addingTimeInterval(-2 * DashboardMetrics.laneSpan))
    #expect(marks[0].end == a959Now.addingTimeInterval(-DashboardMetrics.laneSpan / 2))
    #expect(marks[0].elapsed == span + span / 2 && marks[0].reported == nil)
    #expect(marks[1].left == 0.75 && marks[1].right == 1 && marks[1].reported == 0)
    #expect(marks[2].left == 1 && marks[2].right == 1 && marks[2].elapsed == 0)
    let utc = try #require(TimeZone(secondsFromGMT: 0))
    let labels = marks.map { $0.detail(zone: utc, locale: Locale(identifier: "en_US")) }
    #expect(labels[0].contains("Stopped") && !labels[0].contains("Reported"))
    #expect(labels[1].contains("including waits") && labels[1].contains("Reported 0 ms"))
    #expect(labels[2].contains("turn limit") && labels[2].contains("Reported 900 ms"))
    #expect(OverviewTurnInterval.visible([], now: a959Now, offset: 0)?.isEmpty == true)
    #expect(OverviewTurnInterval.visible(turns, now: a959Now, offset: 59) == nil)
    #expect(OverviewTurnInterval.visible(turns, now: a959Now, offset: .infinity) == nil)
    #expect(OverviewTurnInterval.visible(turns, now: a959Now, offset: .nan) == nil)
}

@MainActor @Test func a4338_onlyTheSameLeadInTheSameUncoveredVisitCanAsk() async throws {
    try await a4324Overview { app, board, lead, child, _ in
        let model = board.model
        let agent = try #require(model.shownLeads.first { $0.id == lead })
        let rows = OverviewTurnTarget.targets(model.state.all, in: model)
        #expect(rows[child] == nil)
        let target = try #require(rows[lead])
        try await a35Until("the live lead") { target.current(agent, in: model) != nil }
        let host = try #require(app.hosts[agent.hostID])
        let history = OverviewTurnHistory()
        @MainActor func blocked() {
            #expect(target.current(agent, in: model) == nil)
            history.toggle(target, agent: agent, revision: history.revision, in: model)
            #expect(history.target == nil)
        }
        for change: (inout AppModel.Host) -> Void in [
            { $0.state.epoch = nil }, { $0.verifiedClockOffset = nil }, { $0.clockOffset += 1 },
            { $0.work.chats[0].lastSeq += 1 }, { $0.work.chats[0].nativeSessionID = "another" },
            { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].moveID = BastionID.make() },
            { $0.welcomeHostID = "another" },
        ] {
            var next = host
            change(&next)
            app.hosts[agent.hostID] = next
            blocked()
            app.hosts[agent.hostID] = host
        }
        history.setBackground(true)
        history.toggle(target, agent: agent, revision: history.revision, in: model)
        #expect(history.target == nil)
        history.setBackground(false)
        model.isFixture = true
        blocked()
        model.isFixture = false
        model.noteNeedsYouWindow(visible: false)
        blocked()
        model.noteNeedsYouWindow(visible: true)
        let palette = try #require(model.owner?.palette)
        palette.open(">Talk", animated: false)
        blocked()
        palette.close()
        model.filter = .running
        model.filter = .all
        blocked()
    }
}

@MainActor @Test func a4338_explicitReadOnlySelectionDismissalAndLateRepliesOnAHiddenMac() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }

    let workspace = BastionID.make(), id = BastionID.make()
    var snapshot = BNHostSnapshot()
    snapshot.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.kind = .git; $0.createdMs = 1 }]
    snapshot.workspaces = [a959Workspace(workspace, "Notes")]
    snapshot.chats = [a959Chat(id, workspace, state: .idle, minutesAgo: 1)]
    snapshot.chats[0].lastSeq = 10
    let reads = Shared<[BNReadRecentTurns]>([])
    let beforeReply = Shared<(@MainActor @Sendable () -> Void)?>(nil)
    try await withFixApp(snapshot: snapshot, answer: { command in
        guard case .readRecentTurns(let target) = command.body else { return nil }
        reads.change { $0.append(target) }
        if let change = beforeReply.value { DispatchQueue.main.async { change() } }
        if reads.value.count == 2 { return a35Error(.invalidArgument, "Private diagnostic") }
        if reads.value.count == 3 { return .recentTurns(.with { $0.target = target; $0.firstSeq = 1 }) }
        return .recentTurns(.with {
            $0.target = target
            $0.firstSeq = 3
            $0.turns = [
                a4338Turn(4, a959NowMs - 900_000, a959NowMs - 600_000, .failed),
                a4338Turn(8, a959NowMs - 300_000, a959NowMs - 60_000, .completed, reported: 0),
            ]
        })
    }) { app, dock in
        try await a35Until("the recorded workspace") { app.hosts["rec-box"]?.work.chats.first?.chatID == id }
        app.hosts["rec-box"]?.clockOffset = 60
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { a959Now }
        model.layout = { .classic }
        model.openChat = { _ in Issue.record("History opened a chat") }
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .overview, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let watches = app.chat.followedChats, slots = Set(app.chat.slots.keys)

        @MainActor func node(_ suffix: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let next = pending.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == "overview.history." + suffix { return next }
                pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        @MainActor func label(_ suffix: String) -> String {
            guard let item = node(suffix) else { return "" }
            let value: (() -> Any?)? = item.accessibilityValue
            return value?() as? String ?? item.accessibilityLabel?() ?? ""
        }
        @MainActor func press() throws {
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }
        try await a35Until("a visible history button") { node(id)?.isAccessibilityEnabled?() == true }
        #expect(reads.value.isEmpty)
        try press()
        try await a35Until("the latest measured turn") { label("detail").contains("Reported 0 ms") }
        let request = try #require(reads.value.first)
        #expect(request.chatID == id && request.workspaceID == workspace && request.throughSeq == 10)
        #expect(request.chatCreatedMs == snapshot.chats[0].createdMs && node("earlier") != nil)
        try #require(node("turn.4")?.accessibilityPerformPress?() == true)
        try await a35Until("the earlier failed turn") { label("detail").contains("Failed") }
        #expect(!label("detail").contains("Reported") && label("detail").contains("5m 0s"))
        try #require(node("chevron.right")?.accessibilityPerformPress?() == true)
        try await a35Until("step to the later turn") { label("detail").contains("Reported 0 ms") }
        try press()
        try await a35Until("closed history") { node("detail") == nil }
        #expect(reads.value.count == 1)
        try press()
        try await a35Until("a fixed error") { label("unavailable") == "This Mac could not verify recent recorded turns." }
        try press()
        try await a35Until("dismissed error") { node("unavailable") == nil }
        try press()
        try await a35Until("an empty page") { node("empty") != nil && node("earlier") == nil }
        let live = try #require(app.hosts["rec-box"])
        app.hosts["rec-box"]?.work.chats[0].lastSeq += 1
        app.work.objectWillChange.send()
        app.hosts["rec-box"] = live
        app.work.objectWillChange.send()
        try await a35Until("no automatic retry after cursor replacement") { node("empty") == nil }
        #expect(reads.value.count == 3)
        let old = model.overviewVisit
        beforeReply.value = { [weak model] in
            model?.filter = .running
            model?.filter = .all
        }
        try press()
        try await a35Until("an old reply dropped after changing visits") {
            model.overviewVisit != old && node("loading") == nil && label(id).contains("Show")
        }
        #expect(node("detail") == nil && node("earlier") == nil && reads.value.count == 4)
        #expect(app.chat.followedChats == watches && Set(app.chat.slots.keys) == slots)
        #expect(board.view.window?.isVisible == false && board.view.window?.isKeyWindow == false)
    }
}
