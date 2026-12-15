import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private struct A3808Spaces {
    let first = BastionID.make()
    let second = BastionID.make()
    let reads = Shared(0)

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make()
        let project = BastionID.make()
        var value = BNHostSnapshot()
        value.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
        value.projects = [.with {
            $0.projectID = project
            $0.organizationID = organization
            $0.name = "Invoices"
            $0.kind = .git
            $0.createdMs = 1_794_493_380_000
        }]
        value.workspaces = [first, second].map { id in
            .with {
                $0.projectID = project
                $0.workspaceID = id
                $0.name = id == first ? "Billing" : "Shipping"
                $0.branch = "feature"
                $0.state = .ready
                $0.createdMs = 1_794_493_390_000
            }
        }
        return value
    }

    var git: BNGitState {
        var state = BNGitState()
        state.branch = "feature"
        state.linesAdded = 7
        state.linesRemoved = 2
        state.pullRequest.number = 12
        state.pullRequest.state = .open
        state.pullRequest.checksPassed = 3
        state.pullRequest.checksPending = 1
        state.pullRequest.checksFailed = 1
        state.pullRequest.checks = [.with { $0.name = "Internal workflow"; $0.state = .skipped }]
        return state
    }

    @MainActor func run(_ test: @MainActor (AppModel, DockAppHost, WorkspaceFeedPanel) async throws -> Void) async throws {
        try await withFixApp(snapshot: snapshot, answer: { command in
            switch command.body {
            case .readPullRequest, .refreshPullRequest, .listCheckpoints: reads.change { $0 += 1 }
            case .usageQuery(let query) where query.groupBy.contains(.turn): reads.change { $0 += 1 }
            default: break
            }
            return nil
        }) { app, host in
            try await a35Until("the live workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
            let panel = host.controller.feed
            panel.attach(app, visibility: { _ in true })
            app.work.show(workspaceID: first, onHost: "rec-box")
            panel.open()
            host.rootView.layoutSubtreeIfNeeded()
            try #require(panel.feed?.key.workspaceID == first)
            try #require(panel.review == nil)
            try await test(app, host, panel)
        }
    }

    @MainActor func publish(_ state: BNGitState, to app: AppModel) {
        app.review.receive(.state(workspaceID: first, state), from: "rec-box")
    }
}

@MainActor @Test func a3808_onlyCurrentMeasuredFactsAppearAndNeverBecomeHistoricalEvents() async throws {
    let spaces = A3808Spaces()
    try await spaces.run { app, _, panel in
        let history = panel.feed?.history
        var state = spaces.git
        spaces.publish(state, to: app)
        let first = try #require(panel.review)
        #expect(first.changes == "+7 −2")
        #expect(first.checks == "Open PR #12 · 3 of 5 passed · 1 failed · 1 pending")
        state.pullRequest.state = .draft
        spaces.publish(state, to: app)
        #expect(panel.review?.checks?.hasPrefix("Draft PR #12") == true)
        state.pullRequest.checksPassed = 0
        state.pullRequest.checksFailed = 0
        state.pullRequest.checksPending = 0
        spaces.publish(state, to: app)
        #expect(panel.review?.checks == "Draft PR #12")
        state.pullRequest.checks[0].state = .failed
        spaces.publish(state, to: app)
        #expect(panel.review?.checks == nil)
        state = spaces.git
        state.pullRequest.checksPending = .max
        spaces.publish(state, to: app)
        #expect(panel.review?.checks == nil)
        state = spaces.git
        state.prError = "Unavailable"
        spaces.publish(state, to: app)
        #expect(panel.review?.checks == nil && panel.review?.changes == first.changes)
        state.clearLinesRemoved()
        spaces.publish(state, to: app)
        #expect(panel.review == nil)
        state = spaces.git
        state.fetchError = "Unavailable"
        spaces.publish(state, to: app)
        #expect(panel.review == nil)
        state = spaces.git
        state.pullRequest.state = .closed
        spaces.publish(state, to: app)
        #expect(panel.review?.checks == nil)
        state.branch = "another"
        spaces.publish(state, to: app)
        #expect(panel.review == nil)
        #expect(panel.feed?.history == history)
        #expect(spaces.reads.value == 0)
    }
}

@MainActor @Test func a3808_controlsExpireWithTheGitStreamHostAndSelection() async throws {
    let spaces = A3808Spaces()
    try await spaces.run { app, host, panel in
        var actions = [DrawerKind]()
        app.review.openDrawer = { actions.append($0) }
        spaces.publish(spaces.git, to: app)
        let original = try #require(panel.review)
        panel.openReview(.changes, for: original)
        panel.openReview(.checks, for: original)
        panel.openReview(.files, for: original)
        #expect(actions == [.changes, .checks])
        host.workShell.setSheet(NSView())
        panel.openReview(.changes, for: original)
        host.workShell.setSheet(nil)
        app.review.receive(.ended(workspaceID: spaces.first, code: .failedPrecondition, message: "Closed"), from: "rec-box")
        #expect(panel.review == nil)
        panel.openReview(.checks, for: original)
        app.review.reconnected("rec-box")
        spaces.publish(spaces.git, to: app)
        let current = try #require(panel.review)
        panel.openReview(.changes, for: original)
        let box = try #require(app.hosts["rec-box"])
        app.hosts["rec-box"]?.welcomeHostID = "another-host"
        panel.openReview(.changes, for: current)
        app.hosts["rec-box"] = box
        app.hosts["rec-box"]?.state.epoch = nil
        panel.openReview(.checks, for: current)
        app.hosts["rec-box"] = box
        app.hosts["rec-box"]?.connectionState = .disconnected
        panel.openReview(.changes, for: current)
        app.hosts["rec-box"] = box
        app.work.show(workspaceID: spaces.second, onHost: "rec-box")
        panel.open()
        app.review.receive(.state(workspaceID: spaces.second, spaces.git), from: "rec-box")
        try #require(panel.review != nil)
        panel.openReview(.checks, for: current)
        #expect(actions == [.changes, .checks])
        #expect(app.work.selectedWorkspaceID == spaces.second)
    }
}

@MainActor @Test func a3808_currentStatusFitsNarrowAndWideFeedHeadersWithoutReads() async throws {
    let spaces = A3808Spaces()
    try await spaces.run { app, _, panel in
        spaces.publish(spaces.git, to: app)
        let feed = try #require(panel.feed)
        let review = try #require(panel.review)
        let original = Theme.style
        defer { Theme.style = original }
        for (theme, width) in [("notion", 320), ("graphite", 720)] {
            Theme.style = StyleTokens.of(theme)
            let links = FeedReviewLinks(review: review) { _ in Issue.record("Unexpected navigation") }
            let view = WorkspaceTimeline(feed: feed, show: { _ in }, openTest: { _ in }, live: false, review: links)
            let root = NSHostingView(rootView: view)
            let image = try Snapshotter.png(of: root, size: NSSize(width: width, height: 720), scale: 1)
            #expect(!image.isEmpty)
            Attachment.record(image, named: "a3808-\(theme).png")
        }
        #expect(spaces.reads.value == 0)
    }
}
