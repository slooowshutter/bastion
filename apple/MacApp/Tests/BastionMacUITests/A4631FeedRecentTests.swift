import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4631Source: Sendable {
    enum Mode { case full, cut, failed, empty }

    let first = BastionID.make()
    let second = BastionID.make()
    let project = BastionID.make()
    let organization = BastionID.make()
    let created: UInt64 = 1_794_493_390_000
    let visible = Shared(true)
    let reads = Shared<[BNReadWorkspaceActivity]>([])
    let otherReads = Shared(0)
    let mode = Shared(Mode.full)

    var observed: UInt64 { created + 86_400_000 }

    var snapshot: BNHostSnapshot {
        .with { state in
            state.organizations = [.with {
                $0.organizationID = organization
                $0.name = "Studio"
                $0.createdMs = created - 2
            }]
            state.projects = [.with {
                $0.projectID = project
                $0.organizationID = organization
                $0.name = "Planner"
                $0.kind = .git
                $0.createdMs = created - 1
                $0.settings.baseBranch = "main"
            }]
            state.workspaces = [first, second].map { id in
                .with {
                    $0.projectID = project
                    $0.workspaceID = id
                    $0.state = .ready
                    $0.name = id == first ? "Schedule" : "Details"
                    $0.branch = "caf\u{e9}"
                    $0.createdMs = created
                }
            }
            state.workspaceProgress = [.with {
                $0.workspaceID = first
                $0.stage = .building
                $0.linesAdded = 7
                $0.updatedMs = observed
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .readBranchCommits:
            otherReads.change { $0 += 1 }
        case .usageQuery(let query) where query.groupBy.contains(.turn):
            otherReads.change { $0 += 1 }
        case .readWorkspaceActivity(let request):
            reads.change { $0.append(request) }
            let reply = mode.value
            if reply == .failed { return a35Error(.failedPrecondition, "Private error") }
            return .workspaceActivity(.with { report in
                report.target = request
                report.cut = reply == .cut
                guard reply != .empty else { return }
                let kinds: [BNWorkspaceActivityKind] = [.stageChanged, .pushed, .openedRequest, .checkPassed]
                report.entries = kinds.map { kind in
                    .with {
                        $0.kind = kind
                        $0.atMs = observed
                        $0.eventID = BastionID.make()
                        if kind == .stageChanged {
                            $0.previous = .idea
                            $0.current = .building
                        }
                        if kind == .openedRequest { $0.requestNumber = 21 }
                        if kind == .checkPassed { $0.head = String(repeating: "a", count: 40) }
                    }
                }
            })
        default: break
        }
        return nil
    }

    @MainActor func run(_ test: @MainActor (AppModel, DockAppHost, WorkspaceFeedPanel) async throws -> Void) async throws {
        try await withFixApp(snapshot: snapshot, answer: { answer($0) }) { app, host in
            try await a35Until("both workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in visible.value })
            app.work.show(workspaceID: first, onHost: "rec-box")
            panel.layout = .timeline
            panel.open()
            host.rootView.layoutSubtreeIfNeeded()
            try await a35Until("eligible Feed") { panel.recent.current?.check != nil }
            #expect(reads.value.isEmpty)
            try await test(app, host, panel)
            #expect(otherReads.value == 0)
        }
    }
}

@MainActor private func a4631Node(_ root: NSView, _ id: String) -> AnyObject? {
    root.layoutSubtreeIfNeeded()
    var nodes = [root as AnyObject]
    var seen = Set<ObjectIdentifier>()
    while let node = nodes.popLast() {
        guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
        if node.accessibilityIdentifier?() == id { return node }
        nodes += ((node.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    return nil
}

@MainActor @Test func a4631_oneExplicitReadDatedRowsAndAccessibleHistoryInEveryLayout() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    let source = A4631Source()
    try await source.run { _, host, panel in
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        view.frame = NSRect(x: 0, y: 0, width: 720, height: 1600)
        let button = "feed.recent.check"
        try await a35Until("visible activity button") { a4631Node(view, button) != nil }
        #expect(source.reads.value.isEmpty)
        let stale = try #require(panel.recent.current?.check)
        try #require(a4631Node(view, button)?.accessibilityPerformPress?() == true)
        try await a35Until("verified activity") { panel.recent.current?.report != nil }
        stale()
        let request = try #require(source.reads.value.first)
        #expect(request.target.workspaceID == source.first && request.target.projectID == source.project)
        #expect(request.organizationID == source.organization && request.projectCreatedMs == source.created - 1)
        let report = try #require(panel.recent.current?.report)
        let original = try #require(panel.feed)
        let feed = original.withRecent(report)
        #expect(feed.withRecent(report) == feed)
        #expect(feed.count(.code) == 3 && feed.count(.checks) == 2 && feed.count(.all) == 5)
        #expect(feed.lineChanges == "+7" && feed.history.allSatisfy { $0.id != "progress" })
        let rows = feed.history.filter(\.observed)
        #expect(rows.map(\.title) == ["Workspace stage changed", "Branch pushed", "Opened pull request #21", "Local check passed"])
        #expect(rows.first?.detail == "Idea → Building" && rows.last?.detail == "On the Mac · aaaaaaa")
        #expect(rows.allSatisfy { $0.chatID == nil && $0.agent == nil && $0.turn == nil && !$0.commit })
        #expect(feed.groups(.all).count == 1 && feed.groups(.all).first?.id == nil)
        let day = try #require(feed.days(.all).first)
        let date = Date(timeIntervalSince1970: Double(source.observed) / 1000)
        #expect(day.id == Calendar.current.startOfDay(for: date))
        #expect(day.events == rows && feed.laneDays().first?.events == rows)
        let story = FeedDayReport(day: day, calendar: .current, history: nil).story
        #expect(story?.contains("1 successful local check") == true && story?.contains("1 stage change") == true)
        let row = try #require(rows.first)
        for layout in WorkspaceFeed.Layout.allCases {
            panel.layout = layout
            view.frame.size.width = layout == .log ? 320 : 720
            try await a35Until("recent row in \(layout)") {
                panel.recent.current?.report == report && a4631Node(view, button) != nil &&
                a4631Node(view, "feed.recent.summary") != nil && a4631Node(view, "feed.recent." + row.id) != nil
            }
        }
        #expect(source.reads.value == [request])
    }
}

@MainActor @Test func a4631_partialFailedAndEmptyChecksRetirePriorResults() async throws {
    let source = A4631Source()
    try await source.run { _, _, panel in
        source.mode.value = .cut
        panel.recent.current?.check?()
        try await a35Until("partial results") { panel.recent.current?.report?.cut == true }
        let partial = try #require(panel.recent.current?.report)
        #expect(FeedActivityHeader.summary(partial).contains("omitted"))
        source.mode.value = .failed
        panel.recent.current?.check?()
        #expect(panel.recent.current?.busy == true && panel.recent.current?.report == nil)
        try await a35Until("unavailable results") { panel.recent.current?.problem != nil }
        #expect(panel.recent.current?.report == nil && panel.recent.current?.problem?.contains("Private") == false)
        source.mode.value = .empty
        panel.recent.current?.check?()
        try await a35Until("empty results") { panel.recent.current?.report?.entries.isEmpty == true }
        let empty = try #require(panel.recent.current?.report)
        let summary = FeedActivityHeader.summary(empty)
        #expect(summary.contains("since the host started") && summary.contains("incomplete"))
        #expect(source.reads.value.count == 3)
    }
}

@MainActor @Test func a4631_coveredHiddenAndReplacedTargetsRetireReadAndButton() async throws {
    let source = A4631Source()
    try await source.run { app, host, panel in
        let old = try #require(panel.recent.current?.check)
        host.workShell.setSheet(NSView())
        old()
        panel.follow()
        #expect(panel.recent.current == nil)
        host.workShell.setSheet(nil)
        panel.follow()
        try await a35Until("uncovered Feed") { panel.recent.current?.check != nil }
        old()
        let read = try #require(panel.recent.current?.check)
        read()
        try await a35Until("recent report") { panel.recent.current?.report != nil }
        let visible = try #require(panel.recent.current?.check)
        source.visible.value = false
        visible()
        panel.follow()
        #expect(panel.recent.current == nil)
        source.visible.value = true
        panel.follow()
        try await a35Until("restored Feed") { panel.recent.current?.check != nil }
        visible()
        #expect(panel.recent.current?.report == nil)

        panel.recent.current?.check?()
        #expect(panel.recent.current?.busy == true)
        panel.layout = .log
        try await a35Until("interrupted check") { panel.recent.current?.check != nil }
        #expect(panel.recent.current?.report == nil && source.reads.value.count == 1)

        let saved = try #require(app.hosts["rec-box"])
        let index = try #require(saved.work.workspaces.firstIndex { $0.workspaceID == source.first })
        let changes: [@MainActor () -> Void] = [
            { app.hosts["rec-box"]?.welcomeHostID = "another-host" },
            { app.hosts["rec-box"]?.toolSnapshotGeneration = nil },
            { app.hosts["rec-box"]?.work.workspaces[index].branch = "cafe\u{301}" },
            { app.hosts["rec-box"]?.work.organizations[0].createdMs = source.created },
            { app.hosts["rec-box"]?.work.projects[0].originURL = "https://example.invalid/other" }
        ]
        for change in changes {
            let check = try #require(panel.recent.current?.check)
            change()
            check()
            #expect(panel.recent.current == nil)
            panel.follow()
            app.hosts["rec-box"] = saved
            panel.follow()
            try await a35Until("restored source") { panel.recent.current?.check != nil }
            check()
            #expect(panel.recent.current?.report == nil && panel.recent.current?.busy == false)
        }
        panel.recent.current?.check?()
        #expect(panel.recent.current?.busy == true)
        app.work.show(workspaceID: source.second, onHost: "rec-box")
        panel.open()
        try await a35Until("second workspace") {
            panel.feed?.key.workspaceID == source.second && panel.recent.current?.check != nil
        }
        #expect(panel.recent.current?.report == nil && source.reads.value.count == 1)
    }
}
