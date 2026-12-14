import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A3825Source: Sendable {
    enum Reply { case full, partial, missing, empty }
    let reply = Shared<Reply>(.full)
    let reads = Shared<[BNReadBranchCommits]>([])
    let usage = Shared(0)
    let first = BastionID.make()
    let second = BastionID.make()
    let project = BastionID.make()
    let created: UInt64 = 1_794_493_390_000

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization
                $0.name = "Planner"; $0.kind = .git; $0.createdMs = created - 10_000
                $0.settings.baseBranch = "main"
            }]
            state.workspaces = [first, second].map { id in
                .with {
                    $0.projectID = project; $0.workspaceID = id; $0.state = .ready
                    $0.name = id == first ? "Schedule" : "Details"
                    $0.branch = "caf\u{e9}"; $0.createdMs = created
                }
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        if case .usageQuery(let query) = command.body, query.groupBy.contains(.turn) {
            usage.change { $0 += 1 }
            return .usageReport(.init())
        }
        guard case .readBranchCommits(let request) = command.body else { return nil }
        reads.change { $0.append(request) }
        let mode = reply.value
        if mode == .missing { return a35Error(.failedPrecondition, "Private error") }
        var branch = BNBranchCommits()
        branch.target = request
        branch.base = String(repeating: "a", count: 40)
        branch.head = String(repeating: "b", count: 40)
        branch.remoteBase = mode == .full
        branch.cut = mode == .partial
        if mode != .empty {
            branch.commits = [branch.head, String(repeating: "c", count: 40)].map { sha in
                .with {
                    $0.sha = sha; $0.committedMs = created - 86_400_000
                    $0.subject = sha == branch.head ? "Fix Monday dates" : "Handle leap years"
                    $0.files = 3; $0.linesAdded = 8; $0.linesRemoved = 2
                }
            }
        }
        return .branchCommits(branch)
    }

    @MainActor func run(_ test: @MainActor (AppModel, DockAppHost, WorkspaceFeedPanel) async throws -> Void) async throws {
        try await withFixApp(snapshot: snapshot, answer: { answer($0) }) { app, host in
            try await a35Until("the planner project") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in true })
            app.work.show(workspaceID: first, onHost: "rec-box")
            panel.layout = .timeline
            panel.open()
            host.rootView.layoutSubtreeIfNeeded()
            try await a35Until("the checked Feed source") { panel.commits.display?.check != nil && panel.figures.display?.check != nil }
            #expect(reads.value.isEmpty && usage.value == 0)
            try await test(app, host, panel)
        }
    }
}

@MainActor private func a3825Node(_ root: NSView, _ id: String) -> AnyObject? {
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

@MainActor @Test func a3825_explicitBranchReadAndTwoDatedCodeEventsOpenCurrentChangesOnly() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    let source = A3825Source()
    try await source.run { app, host, panel in
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        view.frame = NSRect(x: 0, y: 0, width: 720, height: 980)
        var actions = [DrawerKind]()
        app.review.openDrawer = { actions.append($0) }
        let id = "feed.commits.check"
        try await a35Until("the visible action") { a3825Node(view, id) != nil }
        let stale = try #require(panel.commits.display?.check)
        try #require(a3825Node(view, id)?.accessibilityPerformPress?() == true)
        stale()
        try await a35Until("verified daily commits") { a3825Node(view, "feed.commits.day") != nil }
        let request = try #require(source.reads.value.first)
        #expect(request.workspaceID == source.first && request.projectID == source.project)
        #expect(request.workspaceCreatedMs == source.created && request.baseBranch == "main")
        #expect(request.branch == "caf\u{e9}")
        let report = try #require(panel.commits.display?.report)
        let feed = try #require(panel.feed?.including(report))
        let rows = feed.history.filter(\.commit)
        #expect(rows.count == 2 && Set(rows.map(\.id)).count == 2)
        #expect(rows.map(\.title) == ["Fix Monday dates", "Handle leap years"])
        #expect(rows.first?.detail.contains("bbbbbbb · 3 files  +8 −2") == true)
        #expect(rows.allSatisfy { $0.chatID == nil && $0.agent == nil && $0.ms < source.created })
        #expect(feed.days(.code).last?.events == rows)
        #expect(feed.groups(.all).first?.id == nil)
        #expect(feed.count(.agents) == 0 && feed.count(.checks) == 0)
        #expect(FeedCommitHeader.summary(report).contains("origin tracking base aaaaaaa"))
        try #require(a3825Node(view, "feed.changes.commit/1")?.accessibilityPerformPress?() == true)
        try await a35Until("Changes for this workspace") { actions == [.changes] }
        for width in [320, 720] {
            view.frame.size.width = CGFloat(width)
            Attachment.record(try Snapshotter.png(of: view, size: view.bounds.size, scale: 1), named: "a3825-\(width).png")
        }
        let old = try #require(panel.commits.display?.changes)
        panel.layout = .lanes
        try await a35Until("the same checked history in Lanes") {
            panel.commits.display?.report == report && panel.figures.display?.check != nil
        }
        old()
        #expect(actions == [.changes])
        #expect(source.usage.value == 0 && source.reads.value.count == 1)
        panel.figures.display?.check?()
        try await a35Until("an independent usage check") { panel.figures.display?.report != nil }
        #expect(source.usage.value == 1 && source.reads.value.count == 1 && panel.commits.display?.report == report)
    }
}

@MainActor @Test func a3825_switchesReplacementAndByteDifferentBranchesRetireBothActions() async throws {
    let source = A3825Source()
    try await source.run { app, _, panel in
        panel.commits.display?.check?()
        try await a35Until("first reading") { panel.commits.display?.report != nil }
        let displayed = try #require(panel.commits.display)
        var actions = [DrawerKind]()
        app.review.openDrawer = { actions.append($0) }
        let saved = try #require(app.hosts["rec-box"])
        // WorkStore breaks creation-time ties by ID, not snapshot position.
        let index = try #require(saved.work.workspaces.firstIndex { $0.workspaceID == source.first })
        let target = try #require(panel.commitTarget())
        app.hosts["rec-box"]?.work.workspaces[index].branch = "cafe\u{301}"
        #expect(panel.commitTarget() != target)
        displayed.changes?()
        displayed.check?()
        panel.follow()
        app.hosts["rec-box"] = saved
        panel.follow()
        try await a35Until("restored branch") { panel.commits.display?.check != nil }
        #expect(panel.commits.display?.report == nil)
        let before = try #require(panel.commits.display?.check)
        app.hosts["rec-box"]?.welcomeHostID = "another-host"
        before()
        panel.follow()
        #expect(panel.commits.display == nil)
        app.hosts["rec-box"] = saved
        panel.follow()
        try await a35Until("restored pairing") { panel.commits.display?.check != nil }
        panel.commits.display?.check?()
        app.work.show(workspaceID: source.second, onHost: "rec-box")
        panel.open()
        try await a35Until("a clean presentation") { panel.feed?.key.workspaceID == source.second && panel.commits.display?.check != nil }
        displayed.changes?()
        displayed.check?()
        #expect(panel.commits.display?.report == nil && actions.isEmpty)
        #expect(source.reads.value.count == 1)
    }
}

@MainActor @Test func a3825_partialAndFailedReadsNeverClaimAnEmptyOrCompleteHistory() async throws {
    let source = A3825Source()
    try await source.run { _, host, panel in
        source.reply.value = .partial
        panel.commits.display?.check?()
        try await a35Until("only a prefix") { panel.commits.display?.report?.cut == true }
        let prefix = try #require(panel.commits.display?.report)
        let summary = FeedCommitHeader.summary(prefix)
        #expect(summary.contains("2 commits shown") && summary.contains("Partial") && summary.contains("local base"))
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        #expect(a3825Node(view, "feed.commits.day") == nil)
        source.reply.value = .missing
        panel.commits.display?.check?()
        try await a35Until("the read failed") { panel.commits.display?.problem != nil }
        #expect(panel.commits.display?.report == nil && panel.commits.display?.problem?.contains("Private") == false)
        source.reply.value = .empty
        panel.commits.display?.check?()
        try await a35Until("verified empty") { panel.commits.display?.report?.commits.isEmpty == true }
        #expect(source.reads.value.count == 3 && source.usage.value == 0)
    }
}
