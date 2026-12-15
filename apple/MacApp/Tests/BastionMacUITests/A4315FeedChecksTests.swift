import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4315Workspace: Sendable {
    let first = BastionID.make()
    let second = BastionID.make()
    let reads = Shared(0)

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.createdMs = 1_794_493_380_000
                $0.name = "Journal"; $0.kind = .git; $0.settings.baseBranch = "main"; $0.icon.lookedMs = a959NowMs
            }]
            state.workspaces = [first, second].map { id in
                .with {
                    $0.projectID = project; $0.workspaceID = id; $0.state = .ready
                    $0.name = id == first ? "Billing" : "Shipping"; $0.branch = "feature"; $0.createdMs = 1_794_493_390_000
                }
            }
        }
    }

    var git: BNGitState {
        var state = BNGitState()
        state.branch = "feature"
        state.pullRequest.number = 12
        state.pullRequest.state = .open
        state.pullRequest.checksPassed = 1
        state.pullRequest.checksPending = 1
        state.pullRequest.checksFailed = 1
        state.pullRequest.checks = [
            .with { $0.name = "Build"; $0.state = .pending },
            .with { $0.name = "Lint"; $0.state = .passed; $0.url = "https://example.test/workflow" },
            .with { $0.name = "Tests"; $0.state = .failed }
        ]
        state.checkTimings = [
            .with { $0.startedAt = "2026-03-01T10:00:00Z" },
            .with { $0.startedAt = "2026-03-01T10:00:00Z"; $0.completedAt = "2026-03-01T10:00:41Z" },
            .with { $0.startedAt = "2026-03-01T10:00:10Z"; $0.completedAt = "2026-03-01T10:00:38Z" }
        ]
        return state
    }

    @MainActor func run(_ test: @MainActor (AppModel, DockAppHost, WorkspaceFeedPanel) async throws -> Void) async throws {
        let instant = try Date("2026-03-01T10:01:12Z", strategy: .iso8601)
        try await withFixApp(snapshot: snapshot, answer: { request in
            switch request.body {
            case .readPullRequest, .refreshPullRequest, .readBranchCommits, .listCheckpoints, .usageQuery:
                reads.change { $0 += 1 }
            default: break
            }
            return nil
        }) { app, host in
            try await a35Until("the in-memory Mac") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in true })
            app.review.now = { instant }
            app.review.openURL = { _ in Issue.record("A Feed check opened a browser") }
            app.work.show(workspaceID: first, onHost: "rec-box")
            panel.open()
            host.rootView.layoutSubtreeIfNeeded()
            try #require(panel.feed?.key.workspaceID == first && host.controller.window?.isVisible == false)
            app.review.receive(.state(workspaceID: first, git), from: "rec-box")
            try await test(app, host, panel)
            #expect(host.controller.window?.isVisible == false && host.controller.window?.isKeyWindow == false)
        }
    }
}

@Test func a4315_malformedOrUntimedChecksNeverBorrowAnotherChecksDuration() throws {
    let now = try Date("2026-03-01T10:01:12Z", strategy: .iso8601)
    var state = A4315Workspace().git
    state.pullRequest.checks[0].name = "Bad\nname"
    #expect(FeedReview.checkRows(state, now: now) == [.init(name: "Lint", status: "Passed, 41s"), .init(name: "Tests", status: "Failed, 28s")])
    state.pullRequest.checks[0].name = "Lint"
    #expect(FeedReview.checkRows(state, now: now).map(\.name) == ["Tests"])
    state.pullRequest.checks[0].name = "https://example.test"
    state.pullRequest.checks[1].state = .unspecified
    state.pullRequest.checks[2].name = "Tests\u{202e}"
    #expect(FeedReview.checkRows(state, now: now).isEmpty)
    state = A4315Workspace().git
    state.checkTimings.removeLast()
    #expect(FeedReview.checkRows(state, now: now).map(\.status) == ["Pending", "Passed", "Failed"])
    state.checkTimings = []
    state.pullRequest.checks += [.with { $0.name = "Upload"; $0.state = .skipped }, .with { $0.name = "Web"; $0.state = .cancelled }]
    #expect(FeedReview.checkRows(state, now: now).map(\.status) == ["Pending", "Passed", "Failed", "Skipped", "Cancelled"])
}

@MainActor @Test func a4315_onlyTheLiveFeedAndPullCanDisplayCheckDetails() async throws {
    let scene = A4315Workspace()
    try await scene.run { app, _, panel in
        let reads = scene.reads.value
        let history = panel.feed?.history
        let original = try #require(panel.review)
        #expect(panel.currentChecks(for: original)?.map(\.status) == ["Running, 1m 12s", "Passed, 41s", "Failed, 28s"])
        var next = scene.git
        next.checkTimings[1].completedAt = "2026-03-01T10:00:42Z"
        app.review.receive(.state(workspaceID: scene.first, next), from: "rec-box")
        let current = try #require(panel.review)
        #expect(original.checks == current.checks && original.revision != current.revision)
        #expect(panel.currentChecks(for: original) == nil)
        #expect(panel.currentChecks(for: current)?.first(where: { $0.name == "Lint" })?.status == "Passed, 42s")
        let host = try #require(app.hosts["rec-box"])
        app.hosts["rec-box"]?.state.epoch = nil
        #expect(panel.currentChecks(for: current) == nil)
        app.hosts["rec-box"] = host
        next.prError = "Unavailable"
        app.review.receive(.state(workspaceID: scene.first, next), from: "rec-box")
        #expect(panel.currentChecks(for: current) == nil && panel.review?.checks == nil)
        next = scene.git
        next.branch = "replacement"
        app.review.receive(.state(workspaceID: scene.first, next), from: "rec-box")
        #expect(panel.review == nil && panel.feed?.history == history)
        #expect(scene.reads.value == reads)
        app.work.show(workspaceID: scene.second, onHost: "rec-box")
        panel.open()
        app.review.receive(.state(workspaceID: scene.second, scene.git), from: "rec-box")
        let replacement = try #require(panel.review)
        #expect(panel.currentChecks(for: original) == nil && panel.currentChecks(for: replacement)?.count == 3)
    }
}

@MainActor @Test func a4315_expandOnlyTheDisplayedChecksAndRetireOnReplacementWithoutARead() async throws {
    let application: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = application.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = application.perform(set, with: NSNumber(value: before), with: key) }
    let scene = A4315Workspace()
    try await scene.run { app, host, panel in
        let view = try #require(host.dockView.panel(WorkspaceFeedPanel.id)?.view)
        view.frame = NSRect(x: 0, y: 0, width: 340, height: 1400)
        var actions: [DrawerKind] = []
        app.review.openDrawer = { actions.append($0) }
        @MainActor func node(_ value: String) -> AnyObject? {
            view.layoutSubtreeIfNeeded()
            var nodes = [view as AnyObject]
            var seen = Set<ObjectIdentifier>()
            while let next = nodes.popLast() {
                guard seen.insert(ObjectIdentifier(next)).inserted else { continue }
                if next.accessibilityIdentifier?() == value || next.accessibilityLabel?() == value { return next }
                nodes += ((next.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        let toggle = "feed.checks.details"
        try await a35Until("the checks disclosure") { node(toggle) != nil }
        let reads = scene.reads.value
        #expect(node("Lint, Passed, 41s") == nil)
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("a named measured check") { node("Lint, Passed, 41s") != nil }
        #expect(actions.isEmpty && scene.reads.value == reads)
        var next = scene.git
        next.pullRequest.checks[1].name = "Package"
        app.review.receive(.state(workspaceID: scene.first, next), from: "rec-box")
        try await a35Until("the old expansion closed") {
            node(toggle) != nil && node("Lint, Passed, 41s") == nil && node("Package, Passed, 41s") == nil
        }
        try #require(node(toggle)?.accessibilityPerformPress?() == true)
        try await a35Until("the new check") { node("Package, Passed, 41s") != nil }
        #expect(actions.isEmpty && scene.reads.value == reads)
        try #require(node("feed.checks")?.accessibilityPerformPress?() == true)
        #expect(actions == [.checks])
    }
}
