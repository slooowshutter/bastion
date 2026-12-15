import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3916Host: Sendable {
    enum Reply: Sendable { case recorded, empty, refused }
    let reply = Shared(Reply.recorded)
    let beforeReply = Shared<(@MainActor @Sendable () -> Void)?>(nil)
    let totals = Shared<[BNUsageQuery]>([])
    let histories = Shared<[BNReadRecentTools]>([])
    let workspace = BastionID.make()
    let thread = BastionID.make()
    let created: UInt64 = 1_798_000_000_000

    var snapshot: BNHostSnapshot {
        let project = BastionID.make()
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .folder
                $0.name = "Chief"; $0.chief = true; $0.createdMs = created - 10_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.title = "Chief"
                $0.state = .ready; $0.createdMs = created - 5_000
            }]
            state.chief = .with { $0.projectID = project; $0.workspaceID = workspace }
            state.chats = [.with {
                $0.chatID = thread; $0.workspaceID = workspace; $0.agent = "claude"
                $0.title = "Morning briefing"; $0.state = .idle; $0.nativeSessionID = "morning"
                $0.createdMs = created; $0.lastSeq = 10
            }]
        }
    }

    private func tool(_ seq: UInt64, _ status: BNToolStatus) -> BNAgentEvent {
        .with {
            $0.seq = seq; $0.itemID = "call"; $0.turnID = "turn"; $0.tsMs = created + seq * 100
            $0.itemCompleted.item = .with {
                $0.itemID = "call"; $0.kind = .toolCall; $0.toolKind = .read; $0.status = status
                if status == .running { $0.inputJson = #"{"password":"placeholder"}"# }
                if status == .completed { $0.output = "A summary" }
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .usageQuery(let query) where query.groupBy == [.workspace, .turn]:
            totals.change { $0.append(query) }
            let turn = BNUsageRow.with {
                $0.chatID = thread; $0.turnID = "turn"; $0.keys = [workspace, thread + "/turn"]
                $0.turns = 1; $0.tsMs = query.toMs - 1; $0.durationMs = 5_000; $0.costReportedUsd = 0.125
            }
            return .usageReport(.with { $0.rows = [turn] })
        case .readRecentTools(let request):
            histories.change { $0.append(request) }
            if let change = beforeReply.value {
                beforeReply.value = nil
                DispatchQueue.main.async { change() }
            }
            switch reply.value {
            case .refused: return a35Error(.failedPrecondition, "Private diagnostic")
            case .empty: return .recentTools(.with { $0.target = request; $0.firstSeq = 1 })
            case .recorded:
                return .recentTools(.with {
                    $0.target = request; $0.firstSeq = 3; $0.events = [tool(5, .running), tool(9, .completed)]
                })
            }
        default: return nil
        }
    }
}

@MainActor private struct A3916Scene {
    let source: A3916Host
    let app: AppModel
    let board: DashboardController
    var today: String { "dashboard.agents.chief.today.rec-box" }
    var summary: String { "dashboard.agents.chief.summary.rec-box" }
    var recent: String { "dashboard.agents.chief.calls." + source.thread }
    var output: String { "dashboard.agents.calls.output" }

    func node(_ id: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = Set<ObjectIdentifier>()
        while let node = pending.popLast() {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            if node.accessibilityIdentifier?() == id { return node }
            pending += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }

    func label(_ id: String) -> String {
        guard let item = node(id) else { return "" }
        let value: (() -> Any?)? = item.accessibilityValue
        return value?() as? String ?? item.accessibilityLabel?() ?? ""
    }

    func press(_ id: String) throws {
        try #require(node(id)?.accessibilityPerformPress?() == true)
    }
}

@MainActor private func a3916Scene(_ test: @MainActor (A3916Scene) async throws -> Void) async throws {
    let kit: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: before), with: key) }

    let source = A3916Host()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("the live Chief thread") { app.hosts["rec-box"]?.work.chiefThreads.first?.chatID == source.thread }
        let board = try #require(dock.controller.dashboard)
        board.model.registeredApp = { [weak app] in app }
        board.model.timeZone = .gmt
        board.model.clock = { Date(timeIntervalSince1970: 1_800_000_000) }
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .agents, alone: true)
        board.model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        AgentsLink.of(board.model).selectChief()
        let scene = A3916Scene(source: source, app: app, board: board)
        try await a35Until("the explicit Chief checks") {
            scene.node(scene.today)?.isAccessibilityEnabled?() == true && scene.node(scene.recent)?.isAccessibilityEnabled?() == true
        }
        #expect(source.histories.value.isEmpty && source.totals.value.isEmpty)
        try await test(scene)
    }
}

@MainActor @Test func a3916_oneMacOneWorkspaceAndOneExplicitRecordedHistoryWithMaskedContent() async throws {
    try await a3916Scene { scene in
        let host = scene.source, chat = scene.app.chat
        let shown = chat.shown, followed = chat.followedChats, slots = Set(chat.slots.keys)
        try scene.press(scene.today)
        try await a35Until("recorded summary") { scene.label(scene.summary).contains("1 recorded turn") }
        let summary = scene.label(scene.summary)
        #expect(summary.contains("Agent time") && summary.contains("Reported cost"))
        let query = try #require(host.totals.value.first)
        #expect(query.filter.count == 1 && query.filter.first?.key == .workspace && query.filter.first?.values == [host.workspace])
        #expect(query.toMs == 1_800_000_000_000)
        try scene.press(scene.recent)
        try await a35Until("recorded tools") { scene.label(scene.output) == "A summary" }
        let request = try #require(host.histories.value.first)
        #expect(request.chatID == host.thread && request.workspaceID == host.workspace)
        #expect(request.chatCreatedMs == host.created && request.throughSeq == 10)
        #expect(scene.label("dashboard.agents.calls.input") == "Sensitive content hidden.")
        #expect(scene.label(scene.summary) == summary)
        try scene.press("dashboard.agents.calls.back")
        try await a35Until("recorded calls dismissed") { scene.node(scene.output) == nil && scene.node(scene.recent) != nil }
        scene.board.model.clock = { Date(timeIntervalSince1970: 1_800_100_000) }
        scene.board.model.refresh()
        try await a35Until("the next day clears the summary") { scene.node(scene.summary) == nil }
        #expect(host.histories.value.count == 1 && host.totals.value.count == 1)
        #expect(chat.shown == shown && chat.followedChats == followed && Set(chat.slots.keys) == slots)
    }
}

@MainActor @Test func a3916_lateCursorCannotPublishAndFailuresEmptyAndMovementRetireCleanly() async throws {
    try await a3916Scene { scene in
        let host = scene.source
        host.reply.value = .refused
        try scene.press(scene.recent)
        let failure = "dashboard.agents.chief.failure"
        try await a35Until("a safe refusal") { scene.node(failure) != nil }
        #expect(scene.label(failure) == "This Mac could not verify recent calls.")
        host.reply.value = .empty
        try scene.press(scene.recent)
        try await a35Until("explicit retry") { scene.node("dashboard.agents.chief.empty") != nil }
        let window = try #require(scene.board.presentationWindow)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window)
        try await a35Until("movement clears history") { scene.node(scene.recent)?.isAccessibilityEnabled?() == true }
        host.reply.value = .recorded
        host.beforeReply.value = {
            scene.app.hosts["rec-box"]?.work.chats[0].lastSeq += 1
            scene.board.model.refresh()
        }
        try scene.press(scene.recent)
        try await a35Until("the newer cursor") {
            scene.app.hosts["rec-box"]?.work.chats[0].lastSeq == 11 && scene.node(scene.recent)?.isAccessibilityEnabled?() == true
        }
        #expect(scene.node(scene.output) == nil && host.histories.value.count == 3)
        try scene.press(scene.recent)
        try await a35Until("a new, verified history") { scene.label(scene.output) == "A summary" }
        #expect(host.histories.value.last?.throughSeq == 11)
        scene.app.hosts["rec-box"]?.welcomeHostID = "different"
        scene.board.model.refresh()
        try await a35Until("a re-pairing retires the report") { scene.node(scene.output) == nil && scene.node(scene.recent) == nil }
        #expect(host.histories.value.count == 4 && host.totals.value.isEmpty)
    }
}
