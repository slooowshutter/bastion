import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A28b: the pull request in the header and the
// Checks drawer. Card A28c (25 Nov 2026): one action button in place of
// "Create PR", "Push" and the push with force. The rules are in the doc
// comments of `Review/PullRequestViews.swift`.

private typealias Look = Theme.Review

/// The checks of `design/reference/v15-drawer-checks.png`.
private let referenceChecks: [CheckInfo] = [
    CheckInfo(name: "Typecheck", state: .passed, url: "https://github.com/acme/fitfight/actions/runs/1"),
    CheckInfo(name: "Web tests", state: .passed, url: "https://github.com/acme/fitfight/actions/runs/2"),
    CheckInfo(name: "Database tests", state: .passed, url: "https://github.com/acme/fitfight/actions/runs/3"),
    CheckInfo(name: "iOS simulator build", state: .pending, url: "https://github.com/acme/fitfight/actions/runs/4"),
    CheckInfo(name: "Bugbot review", state: .skipped, url: ""),
]

private let referencePR = PullRequestInfo(
    number: 412, url: "https://github.com/acme/fitfight/pull/412", state: .open, checks: referenceChecks, passed: 3, failed: 0, pending: 1)

@Test func a28b_onlyHttpsOpens() {
    #expect(isOpenableURL("https://github.com/acme/fitfight/pull/412"))
    for url in ["", "http://github.com/x", "file:///etc/passwd", "javascript:alert(1)", " https://github.com", "HTTPS://github.com", "https:/github.com", "vnc://host"] {
        #expect(!isOpenableURL(url), "\(url)")
    }
}

@MainActor
private final class BarBench {
    let view: PullRequestBarView
    let seen = Seen<PullRequestBarAction>()
    private var window: NSWindow?

    init(_ model: PullRequestBarModel) {
        view = PullRequestBarView(model: model)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: NSSize(width: max(1, view.intrinsicContentSize.width), height: Look.barHeight))
    }

    func set(_ change: (inout PullRequestBarModel) -> Void) {
        var model = view.model
        change(&model)
        view.model = model
        view.frame.size = NSSize(width: max(1, view.intrinsicContentSize.width), height: Look.barHeight)
        view.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a28b_theChipOfThePullRequest() throws {
    var model = PullRequestBarModel()
    model.pullRequest = referencePR
    let bench = BarBench(model)
    let view = bench.view
    #expect(shownText(find(view, PullRequestBarID.chip)).contains("#412") && isOn(view, PullRequestBarID.chip))
    #expect(find(view, PullRequestBarID.chip)?.toolTip == "Pull request #412, open")
    #expect(!isShown(view, PullRequestBarID.action) && !isShown(view, PullRequestBarID.error))
    let chip = try #require(find(view, PullRequestBarID.chip)).frame
    // Card A921: the web's quiet chip, "PR #412" after the glyph of its state.
    #expect(abs(chip.height - Look.barHeight) <= 0.5 && abs(view.intrinsicContentSize.width - chip.width) <= 0.5 && abs(view.intrinsicContentSize.height - Look.barHeight) <= 0.5)
    let label = ("PR #412" as NSString).size(withAttributes: [.font: Theme.Font.ui(Look.barSize)]).width
    #expect(abs(chip.width - (label + Look.barGlyph + Look.barGap + 2 * Look.quietPaddingX)) <= 2.5, "\(chip)")
    #expect(press(view, PullRequestBarID.chip) && bench.seen.actions == [.openURL("https://github.com/acme/fitfight/pull/412")])

    #expect(PullRequestBarView.color(for: .open) == Theme.Color.add && PullRequestBarView.color(for: .draft) == Theme.Color.soft)
    #expect(PullRequestBarView.color(for: .merged) == Theme.Color.blue && PullRequestBarView.color(for: .closed) == Theme.Color.mute)

    // A URL that is not https is never opened.
    bench.set { $0.pullRequest?.url = "http://github.com/acme/fitfight/pull/412" }
    #expect(isShown(view, PullRequestBarID.chip) && !isOn(view, PullRequestBarID.chip))
    bench.set { $0.pullRequest?.state = .draft }
    #expect(find(view, PullRequestBarID.chip)?.toolTip == "Pull request #412, draft")
}

/// Card A28c. The one action button: drawn as the web's "Create PR" beside
/// the chip, its label and glyph by its step, its tooltip as given; off
/// for "Merge" while a check runs and while its prompt is on its way.
@MainActor @Test func a28b_theActionButton() throws {
    var model = PullRequestBarModel()
    model.action = .createPullRequest
    model.isEnabled = true
    model.tooltip = "Open a pull request of this branch into main with gh."
    let bench = BarBench(model)
    let view = bench.view
    #expect(!isShown(view, PullRequestBarID.chip))
    #expect(shownText(find(view, PullRequestBarID.action)) == "Create PR" && isOn(view, PullRequestBarID.action))
    #expect(find(view, PullRequestBarID.action)?.toolTip == "Open a pull request of this branch into main with gh.")
    let button = try #require(find(view, PullRequestBarID.action)).frame
    #expect(button.minX <= 0.5 && abs(view.intrinsicContentSize.width - button.maxX) <= 0.5 && abs(button.height - Look.barHeight) <= 0.5)
    // The web's "Create PR": its glyph, its words, `barPaddingX` at each side.
    let label = ("Create PR" as NSString).size(withAttributes: [.font: Theme.Font.ui(Look.barSize)]).width
    #expect(abs(button.width - (label + Look.barGlyph + Look.barGap + 2 * Look.barPaddingX)) <= 2.5, "\(button)")
    #expect(press(view, PullRequestBarID.action) && bench.seen.actions == [.run(.createPullRequest)] && view.model == model)

    // Beside the chip of an open pull request, `barSpacing` apart.
    bench.set {
        $0.pullRequest = referencePR
        $0.action = .merge
        $0.tooltip = "Merge pull request #412 with gh pr merge 412 --squash."
    }
    let chip = try #require(find(view, PullRequestBarID.chip)).frame
    let merge = try #require(find(view, PullRequestBarID.action)).frame
    #expect(abs(merge.minX - chip.maxX - Look.barSpacing) <= 0.5 && abs(view.intrinsicContentSize.width - merge.maxX) <= 0.5)
    #expect(abs(merge.midY - chip.midY) <= 0.5 && abs(merge.height - chip.height) <= 0.5, "one line: \(chip) \(merge)")
    #expect(shownText(find(view, PullRequestBarID.action)) == "Merge")

    // Off: "Merge" while a check runs. Its words in `mute`, and a click sends nothing.
    bench.set {
        $0.isEnabled = false
        $0.tooltip = WorkspaceAction.checksRunning
    }
    let off = try #require(find(view, PullRequestBarID.action) as? NSButton)
    #expect(!isOn(view, PullRequestBarID.action) && off.toolTip == "Checks are still running")
    #expect(close(off.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.mute))
    #expect(!press(view, PullRequestBarID.action) && bench.seen.actions.count == 1)
    // Off too while its prompt is on its way, whatever `isEnabled` says.
    bench.set {
        $0.isEnabled = true
        $0.isSending = true
    }
    #expect(!isOn(view, PullRequestBarID.action) && shownText(find(view, PullRequestBarID.action)) == "Merge")
    bench.set { $0.isSending = false }
    #expect(isOn(view, PullRequestBarID.action))
    let on = try #require(find(view, PullRequestBarID.action) as? NSButton)
    #expect(close(on.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.text))

    // Each step has its label.
    for action in WorkspaceAction.allCases {
        bench.set { $0.action = action }
        #expect(shownText(find(view, PullRequestBarID.action)) == action.label, "\(action)")
    }

    bench.set {
        $0.error = "GitHub did not answer"
        $0.action = .fixChecks
    }
    #expect(isShown(view, PullRequestBarID.error) && find(view, PullRequestBarID.error)?.toolTip == "GitHub did not answer")
    let (page, size) = blackPage(view, size: NSSize(width: view.intrinsicContentSize.width, height: Look.barHeight), inset: 12)
    let png = try shoot(page, size: size, as: "a28b-bar.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.05)

    // No step: no button. Nothing to show: no width.
    bench.set { $0.action = nil }
    #expect(!isShown(view, PullRequestBarID.action) && isShown(view, PullRequestBarID.chip))
    bench.set { $0 = PullRequestBarModel() }
    #expect(view.intrinsicContentSize.width == 0 && findAll(view, prefix: "prbar.").allSatisfy { $0.isHidden })
}

@Test func a28b_theModelOfTheChecks() {
    let model = ChecksDrawerModel.make(pullRequest: referencePR, error: "")
    #expect(model.checks == referenceChecks && model.meta == "3 of 4 passed" && model.note.isEmpty && model.emptyText.isEmpty)
    let none = ChecksDrawerModel.make(pullRequest: nil, error: "")
    #expect(none.checks.isEmpty && none.meta.isEmpty && none.emptyText == "This branch has no pull request.")
    let bare = ChecksDrawerModel.make(pullRequest: PullRequestInfo(number: 1, url: "https://github.com/a/b/pull/1", state: .open), error: "gh failed")
    #expect(bare.meta == "no checks" && bare.emptyText == "This pull request has no check." && bare.note == "gh failed")
    #expect(CheckInfo.State.pending.word == "running" && CheckInfo.State.cancelled.word == "cancelled")
}

@MainActor @Test func a28b_theChecksOfTheReference() throws {
    let model = ChecksDrawerModel.make(pullRequest: referencePR, error: "")
    let view = ChecksDrawerView(model: model)
    let seen = Seen<ChecksDrawerAction>()
    view.onAction = { seen.actions.append($0) }
    let window = host(view, size: drawerBodySize)
    _ = window

    for (index, check) in referenceChecks.enumerated() {
        let row = topFrame(try #require(find(view, ChecksID.row(check.name))), in: view)
        #expect(abs(row.minY - CGFloat(index) * Look.checkRowHeight) <= 0.5 && abs(row.height - Look.checkRowHeight) <= 0.5, "\(check.name) \(row)")
        #expect(abs(row.minX - Look.listInset) <= 0.5 && abs(row.width - (drawerBodySize.width - 2 * Look.listInset)) <= 0.5)
        #expect(text(view, ChecksID.name(check.name)) == check.name && text(view, ChecksID.word(check.name)) == check.state.word)
        #expect(textColor(view, ChecksID.word(check.name)) == Look.mute)
        // Card A921: the web says a passed or failed check by its mark alone.
        #expect(isShown(view, ChecksID.word(check.name)) == (check.state != .passed && check.state != .failed))
    }
    #expect(textColor(view, ChecksID.name("Typecheck")) == Theme.Color.text && textColor(view, ChecksID.name("Bugbot review")) == Look.mute)
    let name = topFrame(try #require(find(view, ChecksID.name("Typecheck"))), in: view)
    #expect(abs(name.minX - (Look.listInset + Look.rowPaddingX + Look.checkSlot + Look.checkGap)) <= 2.5, "\(name)")
    let word = topFrame(try #require(find(view, ChecksID.word("iOS simulator build"))), in: view)
    #expect(abs(word.maxX - (drawerBodySize.width - Look.listInset - Look.rowPaddingX)) <= 2.5)
    #expect(!isShown(view, ChecksID.empty) && !isShown(view, ChecksID.note))
    #expect(cutLabels(view).isEmpty, "\(cutLabels(view))")

    #expect(press(view, ChecksID.row("Web tests")) && seen.actions == [.openURL("https://github.com/acme/fitfight/actions/runs/2")])
    #expect(!isOn(view, ChecksID.row("Bugbot review")), "a check with no page cannot be clicked")

    let (page, size) = drawerPage(title: "Checks", meta: model.meta, body: view)
    try shoot(page, size: size, as: "a28b-checks.png")

    var failed = model
    failed.checks = [CheckInfo(name: "Lint", state: .failed, url: "https://example.com/1"), CheckInfo(name: "Deploy", state: .cancelled, url: "http://example.com/2")]
    failed.note = "GitHub did not answer"
    view.model = failed
    view.layoutSubtreeIfNeeded()
    #expect(text(view, ChecksID.word("Lint")) == "failed" && text(view, ChecksID.word("Deploy")) == "cancelled" && textColor(view, ChecksID.name("Deploy")) == Look.mute)
    #expect(!isOn(view, ChecksID.row("Deploy")) && find(view, ChecksID.row("Typecheck")) == nil)
    #expect(text(view, ChecksID.note) == "GitHub did not answer" && textColor(view, ChecksID.note) == Theme.Color.amber)
    let note = topFrame(try #require(find(view, ChecksID.note)), in: view)
    #expect(abs(note.maxY - drawerBodySize.height) <= 0.5)

    view.model = ChecksDrawerModel.make(pullRequest: nil, error: "")
    view.layoutSubtreeIfNeeded()
    #expect(isShown(view, ChecksID.empty) && text(view, ChecksID.empty) == "This branch has no pull request." && findAll(view, prefix: "checks.row.").isEmpty)
}
