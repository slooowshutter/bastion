import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A28b, beyond the acceptance tests in
// `A28bPullRequestViewsTests.swift`: the chip of a closed pull request, a
// prompt on its way with no step to show (card A28c), a long name of a
// check, and a long list of checks.

private typealias Look = Theme.Review

@MainActor
private func hosted(_ view: NSView, _ size: NSSize) {
    _ = host(view, size: size)
}

/// The chip of a closed pull request says so, and "Create PR" (design 15's
/// "Open PR", card A28c's action button) shows beside it: a closed pull
/// request leaves room for a new one. Card A921: the web's chip writes
/// "PR #7" in `soft`; the state's color is its glyph's
/// (`PullRequestBarView.color(for:)`).
@MainActor @Test func a28b_aClosedPullRequestIsMuteAndShowsOpenPR() throws {
    var model = PullRequestBarModel()
    model.pullRequest = PullRequestInfo(number: 7, url: "https://github.com/acme/fitfight/pull/7", state: .closed)
    model.action = .createPullRequest
    model.isEnabled = true
    let view = PullRequestBarView(model: model)
    hosted(view, NSSize(width: max(1, view.intrinsicContentSize.width), height: Look.barHeight))

    let chip = try #require(find(view, PullRequestBarID.chip) as? NSButton)
    let color = chip.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
    #expect(close(color, Theme.Color.soft) && chip.toolTip == "Pull request #7, closed", "the chip of a closed pull request says so")
    #expect(shownText(chip).contains("#7"))

    #expect(isShown(view, PullRequestBarID.action) && shownText(find(view, PullRequestBarID.action)).contains("Create PR"))
    let create = topFrame(try #require(find(view, PullRequestBarID.action)), in: view)
    let chipFrame = topFrame(chip, in: view)
    #expect(create.minX >= chipFrame.maxX, "Open PR shows beside the chip, not over it")
}

/// With no step to take, a prompt that is on its way shows no button
/// (card A28c: the button in place of "Push").
@MainActor @Test func a28b_aPushWithNothingToPushShowsNoButton() throws {
    var model = PullRequestBarModel()
    model.action = nil
    model.isSending = true
    let view = PullRequestBarView(model: model)
    hosted(view, NSSize(width: 1, height: Look.barHeight))

    #expect(!isShown(view, PullRequestBarID.action), "no step: no button, also while a prompt is on its way")
    #expect(find(view, PullRequestBarID.action)?.isHidden == true)
}

/// A name of a check that is too long is cut with "…"; the word of its
/// state at the right keeps its whole width. Card A921: a skipped check,
/// whose word the web shows (a passed one shows its mark alone).
@MainActor @Test func a28b_aLongCheckNameIsCutAndItsWordIsNot() throws {
    var model = ChecksDrawerModel()
    let long = String(repeating: "a very long check name ", count: 8)
    model.checks = [CheckInfo(name: long, state: .skipped, url: "https://example.com/1")]
    let view = ChecksDrawerView(model: model)
    hosted(view, drawerBodySize)

    let name = try #require(find(view, ChecksID.name(long)))
    let word = try #require(find(view, ChecksID.word(long)))
    #expect(isCut(view, ChecksID.name(long)), "the name is cut")
    #expect(!isCut(view, ChecksID.word(long)), "the word is not")
    #expect(text(view, ChecksID.word(long)) == "skipped")
    #expect(name.frame.width < fittedSize(try #require(name as? NSTextField)).width + 1, "the name is cut by the row")
    #expect(word.frame.width >= fittedSize(try #require(word as? NSTextField)).width - 0.5)
}

/// A long list of checks lives in a scroll view: it can be scrolled.
@MainActor @Test func a28b_aHundredChecksScroll() throws {
    var model = ChecksDrawerModel()
    model.checks = (0..<100).map { CheckInfo(name: "check \($0)", state: .passed, url: "https://example.com/\($0)") }
    let view = ChecksDrawerView(model: model)
    hosted(view, drawerBodySize)

    let scroll = try #require(find(view, ChecksID.row("check 0"))?.enclosingScrollView)
    #expect(scroll.hasVerticalScroller && scroll.scrollerStyle == .overlay)
    let documentHeight = try #require(scroll.documentView?.frame.height)
    #expect(documentHeight >= 100 * Look.checkRowHeight - 0.5, "every row has its room")

    let before = scroll.contentView.bounds.origin.y
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 1500))
    scroll.reflectScrolledClipView(scroll.contentView)
    #expect(scroll.contentView.bounds.origin.y > before, "the list scrolled")
}
