import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct LogFacts03: Sendable {
    let workspace = BastionID.make()
    let chat = BastionID.make()
    let other = BastionID.make()
    let usage = Shared(0)
    let commits = Shared(0)
    let inspections = Shared<[BNUsageQuery]>([])

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.kind = .git
                $0.name = "Calendar"; $0.settings.baseBranch = "main"; $0.createdMs = a959NowMs - 120_000
            }]
            state.workspaces = [.with {
                $0.workspaceID = workspace; $0.projectID = project; $0.state = .ready
                $0.name = "Days"; $0.branch = "dates"; $0.createdMs = a959NowMs - 110_000
            }]
            state.chats = [chat, other].map { id in
                .with {
                    $0.workspaceID = workspace; $0.chatID = id; $0.agent = "codex"
                    $0.title = id == chat ? "Check Monday" : "Friday"
                    $0.createdMs = a959NowMs - 100_000; $0.activeMs = a959NowMs
                }
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        func turn(_ id: String) -> BNUsageRow {
            .with {
                $0.chatID = chat; $0.turnID = id; $0.tsMs = a959NowMs; $0.turns = 1
                $0.keys = [workspace, chat + "/" + id]
                if id == "measured" { $0.durationMs = 321; $0.costReportedUsd = 0.001 }
            }
        }
        switch command.body {
        case .readBranchCommits(let target):
            commits.change { $0 += 1 }
            return .branchCommits(.with { branch in
                branch.target = target
                branch.base = String(repeating: "a", count: 40)
                branch.head = String(repeating: "b", count: 40)
                branch.commits = [branch.head, String(repeating: "c", count: 40)].map { sha in
                    .with {
                        $0.sha = sha; $0.subject = "Noon"; $0.committedMs = a959NowMs
                        $0.files = 1; $0.linesAdded = 4; $0.linesRemoved = 2
                    }
                }
            })
        case .usageQuery(let query) where query.groupBy == [.workspace, .turn]:
            usage.change { $0 += 1 }
            return .usageReport(.with { $0.rows = [turn("measured"), turn("missing")] })
        case .usageQuery(let query) where query.groupBy.contains(.turnStatus):
            inspections.change { $0.append(query) }
            var row = turn("measured")
            row.keys += ["completed", "reported", "reported"]
            return .usageReport(.with { $0.rows = [row] })
        default: return nil
        }
    }
}

@MainActor @Test func a4603_unknownEventNeverAcquiresFiguresFromWords() {
    let event = WorkspaceFeed.Event(id: "commit/0", ms: 0, filter: .code, symbol: "checkmark",
                                    title: "Release", detail: "abcdef0 · $10")
    let fields = FeedLogFields(event, commits: nil)
    #expect(event.date == nil && event.laneClock(.current) == "Time unknown")
    #expect(fields.detail == event.detail && fields.figure == nil)
}

@MainActor @Test func a4603_columnsUseVerifiedRecordsAndKeepDisclosureAndChangesScoped() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }

    let source = LogFacts03()
    try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, dock in
        try await a35Until("both calendar chats") { app.hosts["rec-box"]?.work.chats.count == 2 }
        app.chat.now = { Date(timeIntervalSince1970: Double(a959NowMs) / 1000 + 60) }
        let panel = dock.controller.feed
        panel.attach(app, visibility: { _ in true })
        app.chat.show(source.other, inWorkspace: source.workspace)
        app.work.show(workspaceID: source.workspace, onHost: "rec-box")
        panel.open()
        panel.layout = .log
        dock.rootView.layoutSubtreeIfNeeded()
        let view = try #require(dock.dockView.panel(WorkspaceFeedPanel.id)?.view)
        view.frame = NSRect(x: 0, y: 0, width: 320, height: 1900)
        @MainActor func node(_ id: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes = [view as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let item = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == id { return item }
                nodes += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("both explicit reads") { panel.figures.display?.check != nil && panel.commits.current?.check != nil }
        #expect(source.usage.value == 0 && source.commits.value == 0)
        panel.figures.display?.check?()
        panel.commits.current?.check?()
        let toggle = "feed.turn.toggle.0"
        let changes = "feed.changes.commit/0"
        try await a35Until("a cost and commit in Log") { node(toggle) != nil && node(changes) != nil }
        let initial = try #require(panel.feed)
        let history = try #require(panel.commits.current?.report)
        let feed = panel.figures.includingRecords(in: initial).including(history)
        let rows = feed.history.filter(\.commit)
        let identifiers = rows.compactMap { FeedLogFields($0, commits: history).figure }
        #expect(identifiers == ["bbbbbbb", "ccccccc"])
        var first = try #require(rows.first)
        #expect(FeedLogFields(first, commits: history).detail == "1 file  +4 −2")
        #expect(FeedLogFields(first, commits: nil).figure == nil)
        first.fact = .commit(index: 1, sha: history.head)
        #expect(FeedLogFields(first, commits: history).figure == nil)
        let measured = try #require(feed.history.first { $0.turn?.id == 0 })
        let fields = FeedLogFields(measured, commits: history)
        #expect(fields.figure == WorkspaceSpend.dollars(0.001))
        #expect(fields.detail.contains("321 ms") && !fields.detail.contains("$"))
        var replaced = measured
        replaced.chatID = source.other
        #expect(FeedLogFields(replaced, commits: history).figure == nil)
        let missing = try #require(feed.history.first { $0.turn?.id == 1 })
        let absent = FeedLogFields(missing, commits: history)
        #expect(absent.figure == nil && absent.detail.contains("unavailable"))

        let staleChanges = try #require(panel.commits.current?.changes)
        var actions: [DrawerKind] = []
        app.review.openDrawer = { actions.append($0) }
        for width in [320, 820] {
            view.frame.size.width = CGFloat(width)
            let button = try #require(node(changes))
            #expect(button.accessibilityLabel?() == "Open current workspace changes, Noon")
            let frame = try #require(button.accessibilityFrame?())
            #expect(frame.width > view.bounds.width / 2 && frame.width <= view.bounds.width)
            #expect(node(toggle)?.accessibilityLabel?()?.contains("Check Monday") == true)
        }
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("only the measured row expands") { node("feed.turn.inspect.0") != nil }
        #expect(node("feed.turn.detail.1") == nil && source.inspections.value.isEmpty)
        try #require(node("feed.turn.inspect.0")?.accessibilityPerformPress?() == true)
        try await a35Until("measured turn inspection") { node("agent.turns.detail") != nil }
        #expect(source.inspections.value.count == 1)
        #expect(source.inspections.value.first?.filter.last?.values == [source.chat + "/measured"])
        panel.layout = .timeline
        try await a35Until("layout change retires the Log") { node(toggle) == nil && panel.commits.current?.report != nil }
        staleChanges()
        #expect(actions.isEmpty)
        #expect(source.inspections.value.count == 1 && source.usage.value == 1 && source.commits.value == 1)
    }
}
