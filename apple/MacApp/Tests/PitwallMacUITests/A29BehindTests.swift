import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A29: "Behind <base> by <n>" and "Rebase". The
// rules are in the doc comments of `Review/BehindView.swift`.

private typealias Look = Theme.Review

@MainActor @Test func a29_behindAndTheRebaseButton() throws {
    let model = BehindModel(base: "origin/main", behind: 3)
    let view = BehindView(model: model)
    let seen = Seen<BehindAction>()
    view.onAction = { seen.actions.append($0) }
    let size = view.intrinsicContentSize
    let window = host(view, size: size)
    _ = window
    #expect(abs(size.height - Look.chipHeight) <= 0.5 && size.width > 100)
    #expect(text(view, BehindID.text) == "Behind origin/main by 3" && textColor(view, BehindID.text) == Theme.Color.amber)
    #expect((find(view, BehindID.text) as? NSTextField)?.font == Theme.Font.ui(Look.headerSize))
    #expect(shownText(find(view, BehindID.rebase)).contains("Rebase") && isOn(view, BehindID.rebase))
    let label = try #require(find(view, BehindID.text)).frame
    let button = try #require(find(view, BehindID.rebase)).frame
    #expect(label.minX <= 0.5 && abs(button.minX - label.maxX - Look.chipGap) <= 0.5 && abs(button.maxX - size.width) <= 0.5)
    #expect(abs(button.height - Look.chipHeight) <= 0.5 && abs(label.midY - button.midY) <= 1)
    let title = ("Rebase" as NSString).size(withAttributes: [.font: Theme.Font.ui(Look.chipSize, .medium)]).width
    #expect(abs(button.width - (title + 2 * Look.chipPaddingX)) <= 2.5)
    #expect(cutLabels(view).isEmpty)

    #expect(press(view, BehindID.rebase))
    #expect(
        seen.actions == [
            .rebase(
                prompt:
                    "Rebase this branch on origin/main. Fetch first. Resolve every conflict so that the work of both sides stays, then run the tests and tell me what changed. Do not push."
            )
        ])
    #expect(view.model == model, "the view changes nothing")

    let (page, pageSize) = blackPage(view, size: size, inset: 12)
    let png = try shoot(page, size: pageSize, as: "a29-behind.png")
    #expect(inkShare(of: png, background: Theme.Color.bg) > 0.05)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 12 + button.minX + 3, y: 12 + size.height / 2)), Theme.Color.raised))
}

@MainActor @Test func a29_nothingBehindShowsNothing() {
    let view = BehindView(model: BehindModel(base: "origin/main", behind: 0))
    #expect(view.intrinsicContentSize.width == 0)
    #expect(!isShown(view, BehindID.text) && !isShown(view, BehindID.rebase))

    view.model = BehindModel(base: "main", behind: 12, isEnabled: false)
    view.frame.size = view.intrinsicContentSize
    view.layoutSubtreeIfNeeded()
    #expect(text(view, BehindID.text) == "Behind main by 12" && isShown(view, BehindID.rebase) && !isOn(view, BehindID.rebase))
    #expect(view.intrinsicContentSize.width > 0)
    view.model = BehindModel()
    #expect(view.intrinsicContentSize.width == 0 && !isShown(view, BehindID.text))
}
