import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3987Usage: Sendable {
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let end: UInt64 = 1_800_000_000_000
    let reports = Shared<[BNUsageQuery]>([])
    let previews = Shared<[BNReadTurnPreview]>([])

    var state: BNHostSnapshot {
        let project = BastionID.make(), owner = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = owner; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = owner; $0.name = "Library"
                $0.kind = .git; $0.createdMs = end - 120_000_000
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Catalog"
                $0.state = .ready; $0.createdMs = end - 110_000_000
            }]
            state.chats = [.with {
                $0.chatID = chat; $0.workspaceID = workspace; $0.title = "Index the books"
                $0.agent = "claude"; $0.createdMs = end - 100_000_000; $0.state = .idle; $0.lastSeq = 9
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .limitHistory: return .limitSamples(.init())
        case .usageQuery(let query) where query.groupBy == [.workspace]:
            return .usageReport(.with { $0.rows = [.with {
                $0.keys = [workspace]; $0.turns = 2; $0.costReportedUsd = 5
                $0.inputNew.value = 25; $0.inputNew.reported = 2
            }] })
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            reports.change { $0.append(query) }
            let rows: [BNUsageRow] = ["first", "last"].map { id in
                .with {
                    $0.chatID = chat; $0.turnID = id; $0.turns = 1
                    $0.tsMs = end - (id == "first" ? 120_000 : 60_000)
                    $0.keys = [workspace, chat + "/" + id, id == "first" ? "completed" : "failed", "missing", "missing"]
                }
            }
            return .usageReport(.with { $0.rows = rows })
        case .usageQuery: return .usageReport(.init())
        case .readTurnPreview(let target):
            previews.change { $0.append(target) }
            return .turnPreview(.with {
                $0.target = target; $0.prompt = "Build the index."
                $0.response = "Indexing began."
                if target.turnID == "last" { $0.failure = "The catalog is locked." }
            })
        default: return nil
        }
    }
}

@MainActor @Test func a3987_workspaceResultOpensTheLatestErrorWithoutLoadingStepDetails() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let kit: NSObject = NSApplication.shared
    let previous = kit.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = kit.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = kit.perform(set, with: NSNumber(value: previous), with: key) }

    let sample = A3987Usage()
    try await withFixApp(snapshot: sample.state, answer: { sample.answer($0) }) { app, dock in
        try await a35Until("the catalog chat") { app.work.hosts().first?.work.chats.first?.chatID == sample.chat }
        app.usage.now = { Date(timeIntervalSince1970: Double(sample.end) / 1000) }
        app.usage.timeZone = .gmt
        app.chat.setDraft("Keep my draft", of: sample.chat)
        dock.controller.attachDashboard()
        let board = try #require(dock.controller.dashboard)
        let model = board.model
        model.registeredApp = { [weak app] in app }
        model.clock = app.usage.now
        model.timeZone = .gmt
        dock.controller.window?.setContentSize(NSSize(width: 1512, height: 1900))
        dock.controller.openDashboard(page: .usage, alone: true)
        model.refresh()
        dock.rootView.layoutSubtreeIfNeeded()
        let usage = DashboardUsage.of(model)
        usage.show()

        @MainActor func node(_ id: String) -> AnyObject? {
            board.view.layoutSubtreeIfNeeded()
            var pending: [AnyObject] = [board.view]
            var seen = Set<ObjectIdentifier>()
            while let element = pending.popLast() {
                guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
                if element.accessibilityIdentifier?() == id { return element }
                pending += ((element.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }

        @MainActor func press(_ id: String) async throws {
            try await a35Until(id) { node(id) != nil }
            try #require(node(id)?.accessibilityPerformPress?() == true)
        }

        let latest = "usage.turns.result." + sample.chat
        let detail = "usage.turns.result.detail"
        let turns = "usage.turns.read." + sample.chat
        let preview = "agent.turns.preview"
        try await a35Until("the verified period") { !usage.data.isLoading && usage.workspaceRequest != nil }
        try await press("usage.workspace.explore")
        try await press("usage.workspace.toggle." + sample.workspace)
        try await a35Until("a direct result disclosure") { node(latest) != nil && node(turns) != nil }
        #expect(sample.reports.value.isEmpty && sample.previews.value.isEmpty)
        let before = app.chat.followedChats
        try await press(latest)
        try await a35Until("the latest task result") { node(detail) != nil }
        let result = try #require(node(detail))
        let value: (() -> Any?)? = result.accessibilityValue
        let words = (value?() as? String ?? "") + (result.accessibilityLabel?() ?? "")
        #expect(words.contains("Error") && words.contains("The catalog is locked."))
        #expect(!words.contains("Indexing began.") && !words.contains("Build the index."))
        #expect(node(preview) == nil)
        #expect(sample.reports.value.count == 1 && sample.previews.value.count == 1)
        let target = try #require(sample.previews.value.first)
        #expect(target.workspaceID == sample.workspace && target.chatID == sample.chat)
        #expect(target.turnID == "last" && target.outcome == .failed && target.usageMs == sample.end - 60_000)

        try await press(latest)
        try await a35Until("collapse clears the private result") { node(detail) == nil }
        try await press(turns)
        try await a35Until("step text awaits an explicit request") { node(preview) != nil }
        #expect(node(detail) == nil && node(preview + ".response") == nil && sample.previews.value.count == 1)
        try await press(latest)
        try await a35Until("the result replaces the chart") { node(detail) != nil && node(preview) == nil }
        try await press("usage.workspace.toggle." + sample.workspace)
        try await a35Until("collapse retires the task") { node(detail) == nil && node(latest) == nil }
        #expect(sample.previews.value == [target, target])
        #expect(app.chat.followedChats == before && app.chat.draft(of: sample.chat) == "Keep my draft")
    }
}
