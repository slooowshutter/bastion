import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A28b: the pull request in the header, the push
// with force, and the Checks drawer. The rules are in the doc comments of
// `Review/PullRequestViews.swift`.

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
    model.canCreate = true
    let bench = BarBench(model)
    let view = bench.view
    #expect(shownText(find(view, PullRequestBarID.chip)).contains("#412") && isOn(view, PullRequestBarID.chip))
    #expect(find(view, PullRequestBarID.chip)?.toolTip == "Pull request #412, open")
    #expect(!isShown(view, PullRequestBarID.create) && !isShown(view, PullRequestBarID.push) && !isShown(view, PullRequestBarID.error))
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

@MainActor @Test func a28b_openPRAndPush() throws {
    var model = PullRequestBarModel()
    model.canCreate = true
    model.unpushed = 2
    let bench = BarBench(model)
    let view = bench.view
    #expect(!isShown(view, PullRequestBarID.chip))
    #expect(shownText(find(view, PullRequestBarID.create)).contains("Create PR") && shownText(find(view, PullRequestBarID.push)).contains("Push"))
    #expect(find(view, PullRequestBarID.push)?.toolTip == "2 commits are not on origin")
    let create = try #require(find(view, PullRequestBarID.create)).frame
    let push = try #require(find(view, PullRequestBarID.push)).frame
    #expect(abs(push.minX - create.maxX - Look.barSpacing) <= 0.5 && abs(view.intrinsicContentSize.width - push.maxX) <= 0.5 && create.minX <= 0.5)
    #expect(press(view, PullRequestBarID.create) && press(view, PullRequestBarID.push))
    #expect(bench.seen.actions == [.createPullRequest, .push] && view.model == model)

    bench.set { $0.isPushing = true }
    #expect(shownText(find(view, PullRequestBarID.push)).contains("Pushing…") && !isOn(view, PullRequestBarID.push))
    bench.set {
        $0.isPushing = false
        $0.unpushed = 1
    }
    #expect(find(view, PullRequestBarID.push)?.toolTip == "1 commit is not on origin")

    // A merged pull request leaves room for a new one. An open one does not.
    bench.set {
        $0.pullRequest = PullRequestInfo(number: 400, url: "https://github.com/acme/fitfight/pull/400", state: .merged)
        $0.unpushed = 0
    }
    #expect(isShown(view, PullRequestBarID.chip) && isShown(view, PullRequestBarID.create) && !isShown(view, PullRequestBarID.push))
    bench.set { $0.canCreate = false }
    #expect(!isShown(view, PullRequestBarID.create))

    bench.set {
        $0.error = "GitHub did not answer"
        $0.pullRequest = referencePR
    }
    #expect(isShown(view, PullRequestBarID.error) && find(view, PullRequestBarID.error)?.toolTip == "GitHub did not answer")
    let (page, size) = blackPage(view, size: NSSize(width: view.intrinsicContentSize.width, height: Look.barHeight), inset: 12)
    let png = try shoot(page, size: size, as: "a28b-bar.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.05)

    // Nothing to show: no width.
    bench.set { $0 = PullRequestBarModel() }
    #expect(view.intrinsicContentSize.width == 0 && findAll(view, prefix: "prbar.").allSatisfy { $0.isHidden })
}

@MainActor @Test func a28b_thePushWithForceAsksFirst() throws {
    var model = ForcePushModel()
    model.branch = "bern/standings-tie-break"
    let sheet = ForcePushSheet(model: model)
    let seen = Seen<ForcePushAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: ForcePushSheet.size)
    _ = window
    #expect(text(sheet, ForcePushID.heading) == "Push with force?" && text(sheet, ForcePushID.text) == ForcePushSheet.warning)
    #expect(ForcePushSheet.warning.contains("replaces them with the commits of this branch"))
    #expect(text(sheet, ForcePushID.branch) == "bern/standings-tie-break" && !isShown(sheet, ForcePushID.problem))
    #expect(shownText(find(sheet, ForcePushID.push)).contains("Push with force") && isOn(sheet, ForcePushID.push) && isOn(sheet, ForcePushID.cancel))
    let size = ForcePushSheet.size
    let push = topFrame(try #require(find(sheet, ForcePushID.push)), in: sheet)
    let cancel = topFrame(try #require(find(sheet, ForcePushID.cancel)), in: sheet)
    #expect(abs(push.maxX - (size.width - Theme.Sheet.padding)) <= 0.5 && abs(push.maxY - (size.height - Theme.Sheet.padding)) <= 0.5)
    #expect(abs(cancel.maxX - (push.minX - Theme.Sheet.buttonGap)) <= 0.5)
    // The warning wraps inside the sheet and is not cut.
    let warning = topFrame(try #require(find(sheet, ForcePushID.text)), in: sheet)
    #expect(warning.height > 2 * Theme.Sheet.textLineHeight - 2 && warning.maxX <= size.width - Theme.Sheet.padding + 0.5 && warning.maxY < push.minY)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")
    let png = try shoot(sheet, size: size, as: "a28b-force.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: push.minX + 4, y: push.midY)), Theme.Color.del), "the button that destroys")

    #expect(press(sheet, ForcePushID.push) && press(sheet, ForcePushID.cancel) && seen.actions == [.forcePush, .cancel])
    model.isPushing = true
    model.error = "origin refused the push"
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(shownText(find(sheet, ForcePushID.push)).contains("Pushing…") && !isOn(sheet, ForcePushID.push) && isOn(sheet, ForcePushID.cancel))
    #expect(text(sheet, ForcePushID.problem) == "origin refused the push" && textColor(sheet, ForcePushID.problem) == Theme.Color.del)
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
