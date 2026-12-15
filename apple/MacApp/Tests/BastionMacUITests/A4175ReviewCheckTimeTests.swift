import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func a4175Status() -> BNGitState {
    var git = Fixture.reviewSample().git
    git.pullRequest.checks = [
        .with {
            $0.name = "Build"
            $0.state = .pending
            $0.url = "https://example.test/build"
        },
        .with {
            $0.name = "Lint"
            $0.state = .passed
            $0.url = "https://example.test/lint"
        },
        .with {
            $0.name = "Tests"
            $0.state = .failed
        },
    ]
    git.pullRequest.checksPending = 1
    git.pullRequest.checksPassed = 1
    git.pullRequest.checksFailed = 1
    git.checkTimings = [
        .with { $0.startedAt = "2026-03-01T10:00:00Z" },
        .with {
            $0.startedAt = "2026-03-01T10:00:00Z"
            $0.completedAt = "2026-03-01T10:00:41Z"
        },
        .with {
            $0.startedAt = "2026-03-01T10:00:10Z"
            $0.completedAt = "2026-03-01T10:00:38Z"
        },
    ]
    return git
}

@MainActor private func a4175Show(_ git: BNGitState, in dock: FixtureDock) throws -> ChecksDrawerView {
    dock.review.receive(.state(workspaceID: Fixture.chatWorkspaceID, git), from: Fixture.workHostID)
    dock.review.render()
    dock.root.layoutSubtreeIfNeeded()
    let tab = try #require(dock.view.panel(DockReviewHost.panelID(.checks))?.view as? DockReviewView)
    return try #require(tab.body as? ChecksDrawerView)
}

@MainActor @Test func a4175_renderUsesTheCurrentCheckAndTheReviewClock() throws {
    let dock = try FixtureDock.chat(drawer: .checks)
    var opened: [String] = []
    dock.review.openURL = { opened.append($0.absoluteString) }
    let now = try Date("2026-03-01T10:01:12Z", strategy: .iso8601)
    dock.review.now = { now }
    var git = a4175Status()
    let view = try a4175Show(git, in: dock)
    #expect(view.model.meta == "1 of 3 passed")
    let cases = [("Build", "running", "running, 1m 12s", "Running, 1m 12s"),
                 ("Lint", "passed", "41s", "Passed, 41s"), ("Tests", "failed", "28s", "Failed, 28s")]
    for (name, state, word, status) in cases {
        let row = try #require(find(view, ChecksID.row(name)))
        #expect(row.accessibilityLabel() == "\(name), \(status)")
        #expect(row.toolTip == status)
        #expect(find(view, ChecksID.mark(name))?.accessibilityLabel() == state)
        #expect(text(view, ChecksID.word(name)) == word)
        #expect(isShown(view, ChecksID.word(name)))
    }
    dock.review.now = { now.addingTimeInterval(1) }
    dock.review.render()
    dock.root.layoutSubtreeIfNeeded()
    #expect(text(view, ChecksID.word("Build")) == "running, 1m 13s")
    #expect(text(view, ChecksID.word("Lint")) == "41s")

    git.pullRequest.checks.swapAt(0, 1)
    git.checkTimings.swapAt(0, 1)
    let moved = try a4175Show(git, in: dock)
    #expect(moved.model.checks.map(\.name) == ["Lint", "Build", "Tests"])
    #expect(text(moved, ChecksID.word("Build")) == "running, 1m 13s")
    #expect(text(moved, ChecksID.word("Lint")) == "41s")
    #expect(opened.isEmpty)
    #expect(!press(moved, ChecksID.row("Tests")))
    #expect(press(moved, ChecksID.row("Lint")))
    #expect(opened == ["https://example.test/lint"])
}

@MainActor @Test func a4175_noCarriedTimesAcrossStaleEmptyAndOlderResults() throws {
    let dock = try FixtureDock.chat(drawer: .checks)
    dock.review.openURL = { _ in Issue.record("Rendering opened a URL") }
    let now = try Date("2026-03-01T10:01:12Z", strategy: .iso8601)
    dock.review.now = { now }
    let current = a4175Status()
    let view = try a4175Show(current, in: dock)
    #expect(isShown(view, ChecksID.word("Lint")))

    let changes: [(inout BNGitState) -> Void] = [
        { $0.prError = "GitHub did not answer" },
        { $0.branch = "other" },
        { $0.checkTimings.removeLast() },
        { $0.checkTimings = [] },
    ]
    for change in changes {
        var older = current
        change(&older)
        let stale = try a4175Show(older, in: dock)
        #expect(text(stale, ChecksID.word("Build")) == "running")
        #expect(!isShown(stale, ChecksID.word("Lint")))
        #expect(!isShown(stale, ChecksID.word("Tests")))
        #expect(find(stale, ChecksID.row("Lint"))?.accessibilityLabel() == "Lint, Passed")
        #expect(stale.model.note == older.prError)
    }

    var empty = current
    empty.pullRequest.checks = []
    empty.pullRequest.checksPassed = 0
    empty.pullRequest.checksFailed = 0
    empty.pullRequest.checksPending = 0
    empty.checkTimings = []
    let blank = try a4175Show(empty, in: dock)
    #expect(text(blank, ChecksID.empty) == "This pull request has no check.")
    #expect(findAll(blank, prefix: "checks.row.").isEmpty)

    let restored = try a4175Show(current, in: dock)
    #expect(text(restored, ChecksID.word("Lint")) == "41s")
    dock.review.receive(.ended(workspaceID: Fixture.chatWorkspaceID, code: .failedPrecondition, message: "Closed"),
                        from: Fixture.workHostID)
    dock.review.render()
    dock.root.layoutSubtreeIfNeeded()
    #expect(!isShown(restored, ChecksID.word("Lint")))
    #expect(text(restored, ChecksID.word("Build")) == "running")
}

@MainActor @Test func a4175_quietTimeStaysToTheRightOfTheNameInACompactDrawer() throws {
    let dock = try FixtureDock.chat(drawer: .checks)
    var git = a4175Status()
    let name = "Build and verify the entire desktop application"
    git.pullRequest.checks[0].name = name
    let now = try Date("2026-03-01T10:01:12Z", strategy: .iso8601)
    dock.review.now = { now }
    let model = try a4175Show(git, in: dock).model
    let view = ChecksDrawerView(model: model)
    let window = host(view, size: NSSize(width: drawerBodySize.width / 2, height: drawerBodySize.height))
    defer { window.close() }
    #expect(!window.isVisible)
    let title = try #require(find(view, ChecksID.name(name)))
    let time = try #require(find(view, ChecksID.word(name)) as? NSTextField)
    #expect(time.cell?.attributedStringValue.string == "Running, 1m 12s")
    #expect(isCut(view, ChecksID.name(name)))
    #expect(!isCut(view, ChecksID.word(name)))
    #expect(title.frame.maxX <= time.frame.minX)
}
