import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3843Source: Sendable {
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let other = BastionID.make()
    let end: UInt64 = 1_799_000_000_000
    let reports = Shared(0)
    let cut = Shared(false)
    let details = Shared<[BNUsageQuery]>([])
    let calls = Shared<[BNUsageQuery]>([])
    let previews = Shared<[BNReadTurnPreview]>([])

    var snapshot: BNHostSnapshot {
        let owner = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = owner; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = owner; $0.kind = .folder
                $0.name = "Schedule"; $0.createdMs = end - 120_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Calendar"
                $0.state = .ready; $0.createdMs = end - 110_000
            }]
            state.chats = [chat, other].map { id in
                .with {
                    $0.chatID = id; $0.workspaceID = workspace; $0.agent = "codex"
                    $0.title = id == chat ? "Monday" : "Friday"; $0.createdMs = end - 100_000
                    $0.activeMs = end
                }
            }
        }
    }

    private func turn(_ name: String) -> BNUsageRow {
        .with {
            $0.chatID = chat; $0.turnID = name; $0.tsMs = end; $0.turns = 1
            $0.keys = [workspace, chat + "/" + name]
            $0.durationMs = 321; $0.costReportedUsd = 3
            $0.output.value = 52; $0.output.reported = 1
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .usageQuery(let query) where query.groupBy == [.workspace, .turn]:
            reports.change { $0 += 1 }
            return .usageReport(.with { $0.rows = [turn("first"), turn("second")] })
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            details.change { $0.append(query) }
            var value = turn("second")
            value.keys += ["completed", "reported", "reported"]
            return .usageReport(.with { $0.rows = [value]; $0.cut = cut.value })
        case .usageQuery(let query) where query.groupBy.contains(.toolItem):
            calls.change { $0.append(query) }
            return .usageReport(.init())
        case .readTurnPreview(let target):
            previews.change { $0.append(target) }
            return .turnPreview(.with { $0.target = target; $0.prompt = "Check dates"; $0.response = "Done" })
        default: return nil
        }
    }

    @MainActor func run(
        _ layout: WorkspaceFeed.Layout,
        _ test: @MainActor (AppModel, WorkspaceFeedPanel, NSView) async throws -> Void
    ) async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
        try await withFixApp(snapshot: snapshot, answer: { answer($0) }) { app, host in
            try await a35Until("the live calendar") { app.hosts["rec-box"]?.work.chats.count == 2 }
            app.chat.now = { Date(timeIntervalSince1970: Double(end) / 1000 + 60) }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in true })
            app.chat.show(other, inWorkspace: workspace)
            app.work.show(workspaceID: workspace, onHost: "rec-box")
            panel.open()
            panel.layout = layout
            host.rootView.layoutSubtreeIfNeeded()
            let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
            view.frame = NSRect(x: 0, y: 0, width: 340, height: 1900)
            try await a35Until("Check usage") { panel.figures.display?.check != nil }
            panel.figures.display?.check?()
            if layout == .log {
                try await a35Until("measured turn") { a3843Node(view, "feed.turn.toggle.1") != nil }
                try #require(a3843Node(view, "feed.turn.toggle.1")?.accessibilityPerformPress?() == true)
            }
            try await a35Until("the exact turn inspection") { a3843Node(view, "feed.turn.inspect.1") != nil }
            #expect(reports.value == 1 && details.value.isEmpty && calls.value.isEmpty && previews.value.isEmpty)
            try await test(app, panel, view)
        }
    }
}

@MainActor private func a3843Node(_ view: NSView, _ id: String) -> AnyObject? {
    view.layoutSubtreeIfNeeded()
    var nodes = [view as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let element = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
        if element.accessibilityIdentifier?() == id { return element }
        nodes += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test(arguments: [WorkspaceFeed.Layout.log, .cards, .byChat])
func a3843_tiedTurnsUseExactInspectionAndExplicitCallsAndPreview(_ layout: WorkspaceFeed.Layout) async throws {
    let source = A3843Source()
    try await source.run(layout) { app, _, view in
        @MainActor func node(_ id: String) -> AnyObject? { a3843Node(view, id) }
        let inspect = "feed.turn.inspect.1"
        try #require(node(inspect)?.accessibilityPerformPress?() == true)
        try await a35Until("selected turn chart") { node("agent.turns.detail") != nil && node("agent.turns.preview") != nil }
        #expect(source.details.value.count == 1 && source.calls.value.isEmpty && source.previews.value.isEmpty)
        let query = try #require(source.details.value.first)
        #expect(query.filter.map(\.values) == [[source.workspace], [source.chat], [source.chat + "/second"]])
        #expect(query.fromMs == source.end - 100_000)
        #expect((node("feed.usage.workspaceDay") == nil) == (layout == .byChat))
        Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3843-\(layout.preferenceID).png")
        try #require(node("agent.turns.calls")?.accessibilityPerformPress?() == true)
        try await a35Until("the selected turn has no calls") { node("agent.turns.calls.empty") != nil }
        #expect(source.calls.value.first?.filter.last?.values == ["second"])
        #expect(source.previews.value.isEmpty)
        try #require(node("agent.turns.preview")?.accessibilityPerformPress?() == true)
        try await a35Until("prompt and response") { node("agent.turns.preview.response") != nil }
        #expect(source.previews.value.first?.turnID == "second" && source.previews.value.first?.chatID == source.chat)
        #expect(source.previews.value.count == 1 && source.calls.value.count == 1 && app.chat.shown?.chatID == source.other)
        try #require(node(inspect)?.accessibilityPerformPress?() == true)
        try await a35Until("all private text dismissed") { node("agent.turns.detail") == nil && node("agent.turns.preview.prompt") == nil }
        try #require(node("feed.open.recorded/1")?.accessibilityPerformPress?() == true)
        try await a35Until("the original Open chat action") { app.chat.shown?.chatID == source.chat }
    }
}

@MainActor @Test func a3843_unavailableDoesNotGuessAndAReplacedReportRejectsQueuedActions() async throws {
    let source = A3843Source()
    try await source.run(.cards) { app, panel, view in
        let inspect = "feed.turn.inspect.1"
        @MainActor func node(_ id: String) -> AnyObject? { a3843Node(view, id) }
        source.cut.change { $0 = true }
        try #require(node(inspect)?.accessibilityPerformPress?() == true)
        try await a35Until("a cut report cannot be inspected") { node("feed.turn.unavailable.1") != nil }
        #expect(node("agent.turns.detail") == nil && node("agent.turns.preview") == nil)
        source.cut.change { $0 = false }
        let older = try #require(panel.figures.display)
        let feed = try #require(panel.feed)
        let event = try #require(panel.figures.includingRecords(in: feed).history.first { $0.turn?.id == 1 })
        let staleOpen = try #require(older.chatAction(for: event))
        older.check?()
        try await a35Until("refreshed identical rows") {
            panel.figures.display?.revision != older.revision && source.reports.value == 2 &&
            node(inspect) != nil && node("feed.turn.unavailable.1") == nil
        }
        staleOpen()
        #expect(app.chat.shown?.chatID == source.other)
        try #require(node(inspect)?.accessibilityPerformPress?() == true)
        panel.figures.display?.check?()
        try await a35Until("queued inspection retired") { source.reports.value == 3 && node(inspect) != nil }
        #expect(source.details.value.count == 1 && node("agent.turns.detail") == nil)
        try #require(node(inspect)?.accessibilityPerformPress?() == true)
        try await a35Until("a fresh verified turn") { node("agent.turns.preview") != nil }
        try #require(node("agent.turns.preview")?.accessibilityPerformPress?() == true)
        panel.layout = .log
        try await a35Until("the previous layout was retired") {
            node("feed.turn.toggle.1") != nil && node("agent.turns.preview") == nil
        }
        #expect(source.previews.value.isEmpty && source.details.value.count == 2)
        try #require(node("feed.turn.toggle.1")?.accessibilityPerformPress?() == true)
        try await a35Until("verified chat") { node(inspect) != nil }
        try #require(node(inspect)?.accessibilityPerformPress?() == true)
        let index = try #require(app.hosts["rec-box"]?.work.chats.firstIndex(where: { $0.chatID == source.chat }))
        app.hosts["rec-box"]?.work.chats[index].createdMs += 1
        app.render()
        try await a35Until("old chat actions closed") { node(inspect) == nil }
        #expect(node("feed.open.recorded/1") == nil && app.chat.shown?.chatID == source.other)
        #expect(source.details.value.count == 2 && source.previews.value.isEmpty)
    }
}
