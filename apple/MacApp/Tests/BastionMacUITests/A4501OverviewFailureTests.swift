import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct A4501Screen {
    let model: DashboardModel
    let chatID: String
    let calls: Shared<[BNCheckedChatAction]>
    var review: String { "dashboard.needs.\(chatID).failure" }
    var retry: String { "dashboard.needs.rec-box.\(chatID).retry" }
    var agent: DashboardAgent {
        get throws { try #require(model.state.all.first { $0.id == chatID }) }
    }

    func nodes(_ id: String) -> [AnyObject] {
        guard let view = model.owner?.dashboard?.view else { return [] }
        view.layoutSubtreeIfNeeded()
        var stack: [AnyObject] = [view]
        var found: [AnyObject] = []
        var seen = [ObjectIdentifier: AnyObject]()
        while let item = stack.popLast() {
            guard seen.updateValue(item, forKey: ObjectIdentifier(item)) == nil else { continue }
            if item.accessibilityIdentifier?() == id { found.append(item) }
            stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return found
    }

    func expanded(_ expected: Bool) async throws {
        try await a923Until("failure review \(expected ? "expanded" : "collapsed")") {
            guard let item = nodes(review).first else { return false }
            let value: (() -> Any?)? = item.accessibilityValue
            return value?() as? String == (expected ? "Expanded" : "Collapsed")
        }
    }

    func waitForSingleControl(_ id: String) async throws {
        try await a923Until("one enabled \(id)") {
            let matches = nodes(id)
            return matches.count == 1 && matches.first?.isAccessibilityEnabled?() == true
        }
    }

    func press(_ id: String) async throws {
        try await waitForSingleControl(id)
        try #require(nodes(id).first?.accessibilityPerformPress?() == true)
    }
}

@MainActor private func a4501Scene(
    child: Bool = false, start: Bool = false,
    test: @MainActor (A4501Screen, AppModel, ChatState) async throws -> Void
) async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let wasOn = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: wasOn), with: key) }

    let calls = Shared<[BNCheckedChatAction]>([])
    try await withFixApp(answer: { request in
        guard case .checkedChatAction(let action) = request.body else { return nil }
        calls.change { $0.append(action) }
        return .done(.init())
    }) { app, dock in
        try await a35Until("the host stream") { app.hosts["rec-box"]?.state.epoch != nil }
        let workspace = BastionID.make()
        var work = WorkState()
        work.projects = [.with { $0.projectID = "p-app"; $0.name = "Study"; $0.createdMs = 1; $0.kind = .git }]
        work.workspaces = [a959Workspace(workspace, "Research")]
        var record = a959Chat(BastionID.make(), workspace, state: .exited, minutesAgo: 1)
        record.lastSeq = 10
        record.account = "a"
        record.title = "Check results"
        var held = ChatState()
        held.lastSeq = record.lastSeq
        if start {
            record.queued = 1
            held.queue = [ChatQueuedPrompt(id: "first", blocks: [], cut: false, state: .accepted)]
            held.entries = [ChatEntry(id: "notice", turnID: "", tsMs: record.activeMs, body: .notice(.with {
                $0.level = .error; $0.action = "retry"; $0.text = "Private start detail"
            }))]
        } else {
            record.lastTurn.status = .failed
            record.lastTurn.seq = 8
            record.lastTurn.completedMs = record.activeMs
            if child {
                var lead = a959Chat("lead", workspace, state: .idle, minutesAgo: 3)
                lead.title = "Research"
                work.chats.append(lead)
                record.parentChatID = lead.chatID
            } else {
                record.failureSetAside = false
            }
            var turn = ChatTurn()
            turn.completed = .with { $0.status = .failed; $0.errorCategory = "process_exit"; $0.errorMessage = "Private turn detail" }
            held.entries = [ChatEntry(id: "turn-one", turnID: "one", tsMs: record.activeMs, body: .turn(turn))]
        }
        held.chat = record
        let id = record.chatID
        work.chats.append(record)
        app.hosts["rec-box"]?.work = work
        app.hosts["rec-box"]?.verifiedClockOffset = 0
        if !child { app.chat.sampleState = { [held] in $0 == id ? held : nil } }
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.layout = { .classic }
        model.registeredApp = { [weak app] in app }
        if child { model.chosenLead = "lead" }
        model.openChat = { _ in Issue.record("The disclosure opened a chat") }
        dock.controller.window?.setContentSize(NSSize(width: child ? 840 : 1450, height: 1470))
        dock.controller.home.show(page: .overview)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        try await test(A4501Screen(model: model, chatID: id, calls: calls), app, held)
        #expect(dock.controller.window?.isVisible != true)
    }
}

@MainActor @Test func a4501_turnReviewKeepsTheSingleCheckedActionAndRetiresOnChange() async throws {
    try await a4501Scene { screen, app, held in
        let model = screen.model
        try await screen.expanded(false)
        let agent = try screen.agent
        let review = try #require(OverviewFailure(agent, in: model))
        #expect(review.reason == "The agent exited before finishing.")
        #expect(review.time == model.clock(of: Date(timeIntervalSince1970: Double(held.chat.activeMs) / 1000)))
        try await screen.press(screen.review)
        try await screen.expanded(true)
        #expect(screen.nodes("dashboard.agents.setAside").isEmpty && screen.nodes(screen.retry).isEmpty)
        #expect(screen.calls.value.isEmpty && model.waitingCount == 0)
        model.filter = .failed
        model.filter = .all
        try await screen.expanded(false)
        #expect(!review.current(agent, in: model))
        try await screen.press(screen.review)
        try await screen.expanded(true)
        let refreshed = try #require(OverviewFailure(agent, in: model))
        app.chat.sampleState = { _ in nil }
        app.hosts["rec-box"]?.work.chats[0].lastTurn.seq += 1
        #expect(!refreshed.current(agent, in: model))
        model.refresh()
        try await screen.expanded(false)
        let replacement = try screen.agent
        #expect(OverviewFailure(replacement, in: model)?.reason == "The last turn failed.")
        try await screen.press(screen.review)
        try await screen.expanded(true)
        try await screen.waitForSingleControl("dashboard.agents.setAside")
        #expect(screen.nodes(screen.retry).isEmpty)
        #expect(screen.calls.value.isEmpty)
    }
}

@MainActor @Test func a4501_reviewingAStartNeverRetriesItsQueuedPrompt() async throws {
    try await a4501Scene(start: true) { screen, app, held in
        try await screen.expanded(false)
        let agent = try screen.agent
        let review = try #require(OverviewFailure(agent, in: screen.model))
        try await screen.press(screen.review)
        try await screen.expanded(true)
        #expect(review.reason == "The agent couldn’t start. Your message is still queued.")
        #expect(screen.nodes(screen.retry).count == 1 && screen.nodes("dashboard.agents.setAside").isEmpty)
        #expect(screen.calls.value.isEmpty)
        var changed = held
        changed.queue = [ChatQueuedPrompt(id: "second", blocks: [], cut: false, state: .accepted)]
        app.chat.sampleState = { [changed] in $0 == screen.chatID ? changed : nil }
        #expect(!review.current(agent, in: screen.model))
        screen.model.refresh()
        try await screen.expanded(false)
        try await screen.press(screen.retry)
        try await a923Until("single explicit retry") { screen.calls.value.count == 1 }
        #expect(screen.calls.value.first?.retry.chatID == screen.chatID)
    }
}

@MainActor @Test func a4501_failedChildRevealsTheSameInboxRowWithoutDismissalOrRetry() async throws {
    try await a4501Scene(child: true) { screen, app, _ in
        try await screen.expanded(false)
        let child = try screen.agent
        let review = try #require(OverviewFailure(child, in: screen.model))
        #expect(review.reason == "The last turn failed.")
        try await screen.press("dashboard.sub.failure." + screen.chatID)
        try await screen.expanded(true)
        #expect(screen.nodes(screen.review).count == 1)
        #expect(screen.nodes(screen.retry).isEmpty && screen.nodes("dashboard.agents.setAside").isEmpty)
        try await screen.press(screen.review)
        try await screen.expanded(false)
        app.hosts["rec-box"]?.work.chats[0].createdMs += 1
        #expect(!review.current(child, in: screen.model))
        #expect(screen.calls.value.isEmpty && screen.model.chosenLead == "lead")
    }
}
