import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4623Mac: Sendable {
    let space = BastionID.make(), lead = BastionID.make(), child = BastionID.make()
    let grandchild = BastionID.make(), other = BastionID.make()
    let reads = Shared<[BNUsageQuery]>([])
    let beforeReply = Shared<(@MainActor @Sendable () -> Void)?>(nil)
    let missing = Shared(false)
    let cut = Shared(false)

    var snapshot: BNHostSnapshot {
        let project = BastionID.make()
        var snapshot = BNHostSnapshot()
        snapshot.projects = [.with { $0.projectID = project; $0.kind = .git; $0.name = "Study"; $0.createdMs = 1 }]
        snapshot.workspaces = [a959Workspace(space, "Notes")]
        snapshot.workspaces[0].projectID = project
        snapshot.chats = [lead, child, grandchild, other].map { id in
            var chat = a959Chat(id, space, state: .running, minutesAgo: 1)
            chat.parentChatID = id == child ? lead : id == grandchild ? child : ""
            chat.createdMs = a959NowMs - 86_400_000
            chat.turnStartedMs = a959NowMs - 30_000
            chat.lastSeq = 9
            return chat
        }
        return snapshot
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        guard case .usageQuery(let query) = command.body else { return nil }
        guard query.groupBy.contains(.turnStatus) else { return .usageReport(.init()) }
        reads.change { $0.append(query) }
        if let change = beforeReply.value { DispatchQueue.main.async { change() } }
        var report = BNUsageReport()
        report.cut = cut.value
        report.rows = [lead, child, grandchild].map { id in
            let unpriced = id == grandchild && missing.value
            return .with {
                $0.chatID = id
                $0.turnID = "prior"
                $0.turns = 1
                $0.keys = [space, id + "/prior", "completed", unpriced ? "missing" : "reported", "reported"]
                $0.tsMs = a959NowMs - 60_000
                $0.durationMs = 10_000
                $0.costReportedUsd = id == lead ? 0.25 : id == child ? 0.50 : 0
            }
        }
        return .usageReport(report)
    }
}

@MainActor private struct A4623Page {
    let mac: A4623Mac
    let app: AppModel
    let board: DashboardController
    var model: DashboardModel { board.model }
    var button: AnyObject? { node("check." + mac.lead) }

    func node(_ suffix: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let next = pending.popLast() {
            guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
            if next.accessibilityIdentifier?() == "overview.branch." + suffix { return next }
            pending += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func amount(_ id: String) -> String {
        guard let next = node("total." + id) else { return "" }
        let value: (() -> Any?)? = next.accessibilityValue
        return value?() as? String ?? next.accessibilityLabel?() ?? ""
    }

    func press(twice: Bool = false) async throws {
        try await a35Until("a visible branch control") { button?.isAccessibilityEnabled?() == true }
        let control = try #require(button)
        try #require(control.accessibilityPerformPress?() == true)
        if twice { _ = control.accessibilityPerformPress?() }
    }
}

@MainActor private func a4623Page(_ test: @MainActor (A4623Page) async throws -> Void) async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    let mac = A4623Mac()
    try await withFixApp(snapshot: mac.snapshot, answer: { mac.answer($0) }) { app, dock in
        try await a35Until("the verified branch") { app.hosts["rec-box"]?.work.chats.count == 4 }
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = { a959Now }
        model.timeZone = .gmt
        model.layout = { .classic }
        model.openChat = { _ in Issue.record("The branch check opened a chat") }
        app.hosts["rec-box"]?.clockOffset = 0
        dock.controller.window?.setContentSize(NSSize(width: DashboardMetrics.treeFrom, height: 1800))
        dock.controller.openDashboard(page: .overview, alone: true)
        model.chosenLead = mac.lead
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let page = A4623Page(mac: mac, app: app, board: board)
        try await a35Until("the open lead's branch action") { page.button?.isAccessibilityEnabled?() == true }
        #expect(mac.reads.value.isEmpty && page.node("check." + mac.other) == nil)
        let watches = app.chat.followedChats
        try await test(page)
        #expect(app.chat.followedChats == watches)
        #expect(board.view.window?.isVisible == false && board.view.window?.isKeyWindow == false)
    }
}

@MainActor @Test func a4623_oneDailyCheckFeedsBothNestedCardsIncludingRecordedZero() async throws {
    try await a4623Page { page in
        let mac = page.mac
        try await page.press(twice: true)
        try await a35Until("lead, child and child’s child") {
            page.amount(mac.lead).contains("$0.75") && page.amount(mac.child).contains("$0.50")
                && page.amount(mac.grandchild).contains("$0.00")
        }
        let query = try #require(mac.reads.value.first)
        #expect(query.fromMs == DashboardUsage.startOfDay(a959Now, timeZone: .gmt) && query.toMs == a959NowMs)
        #expect(query.filter.map(\.values) == [[mac.space], [mac.lead, mac.child, mac.grandchild]])
        #expect(page.amount(mac.lead).contains("3 reported turns today") && page.amount(mac.child).contains("2 reported turns today"))
        #expect(mac.reads.value.count == 1 && page.amount(mac.other).isEmpty)

        try await page.press()
        try await a35Until("hidden family totals") { page.amount(mac.lead).isEmpty }
        mac.missing.value = true
        try await page.press()
        try await a35Until("missing price on every affected branch") {
            page.amount(mac.lead).contains("Cost not reported") && page.amount(mac.child).contains("Cost not reported")
        }
        try await page.press()
        try await a35Until("hidden partial prices") { page.amount(mac.child).isEmpty }
        mac.cut.value = true
        try await page.press()
        try await a35Until("truncated report refused") { page.node("unavailable") != nil }
        #expect(page.amount(mac.lead).isEmpty && mac.reads.value.count == 3)
    }
}

@MainActor @Test func a4623_coveredChangedOrReplacedFamiliesLoseTheirTotals() async throws {
    try await a4623Page { page in
        let model = page.model, mac = page.mac
        let host = try #require(page.app.hosts["rec-box"])
        let child = try #require(host.work.chats.firstIndex { $0.chatID == mac.child })
        let shown = try #require(OverviewBranchTarget(in: model))
        try await a35Until("the current branch") { shown.current(in: model) }
        for change: (inout AppModel.Host) -> Void in [
            { $0.state.epoch = nil }, { $0.connectionState = .disconnected }, { $0.welcomeHostID = "another" },
            { $0.work.workspaces[0].branch += "-changed" }, { $0.work.projects[0].createdMs += 1 },
            { $0.work.chats[child].turnStartedMs += 1 }, { $0.work.chats[child].nativeSessionID = "another" },
            { $0.work.chats[child].parentChatID = "" }, { $0.work.chats.remove(at: child) },
        ] {
            var changed = host
            change(&changed)
            page.app.hosts["rec-box"] = changed
            #expect(!shown.current(in: model))
            page.app.hosts["rec-box"] = host
        }
        try await page.press()
        try await a35Until("today’s report") { !page.amount(mac.lead).isEmpty }
        let content = try #require(page.board.view.window?.contentView)
        let cover = NSView(frame: content.bounds)
        content.addSubview(cover)
        defer { cover.removeFromSuperview() }
        model.needsYou.cover.look()
        try await a35Until("covered cards retired") { page.amount(mac.lead).isEmpty }
        cover.removeFromSuperview()
        model.needsYou.cover.look()
        try await page.press()
        try await a35Until("rechecked today") { !page.amount(mac.child).isEmpty }
        page.app.hosts["rec-box"]?.work.chats[child].lastSeq += 1
        page.app.work.objectWillChange.send()
        page.app.hosts["rec-box"] = host
        page.app.work.objectWillChange.send()
        try await a35Until("a replaced child clears the family") { page.amount(mac.lead).isEmpty }
        try await page.press()
        try await a35Until("same day only") { !page.amount(mac.lead).isEmpty }
        model.clock = { a959Now.addingTimeInterval(86_400) }
        model.refresh()
        try await a35Until("a new date no longer shows yesterday’s report") { page.amount(mac.lead).isEmpty }
        #expect(mac.reads.value.count == 3)
    }
}

@MainActor @Test func a4623_filterRoundTripBeforeReplyCannotPopulateTheNextVisit() async throws {
    try await a4623Page { page in
        let original = page.model.overviewVisit
        page.mac.beforeReply.value = { [weak model = page.model] in
            model?.filter = .running
            model?.filter = .all
        }
        try await page.press()
        try await a35Until("the next visit requires another click") {
            let label = page.button?.accessibilityLabel?() ?? ""
            return page.model.overviewVisit != original && label.contains("Check")
        }
        #expect(page.amount(page.mac.lead).isEmpty && page.mac.reads.value.count == 1)
    }
}
