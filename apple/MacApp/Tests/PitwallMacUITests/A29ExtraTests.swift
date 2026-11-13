import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A29: the pure texts, the off button, and the width
// that grows with `behind`. CONTRACTS-6.md section 6.

@Test func a29_theBaseIsWrittenAsItIs() {
    #expect(Rebase.prompt(base: "origin/release-1.2").hasPrefix("Rebase this branch on origin/release-1.2. Fetch first."))
    #expect(!Rebase.prompt(base: "origin/release-1.2").contains("<base>"))
    #expect(Rebase.behindText(base: "origin/release-1.2", behind: 4) == "Behind origin/release-1.2 by 4")
}

@MainActor @Test func a29_theButtonOffIsMute() throws {
    let view = BehindView(model: BehindModel(base: "origin/main", behind: 2, isEnabled: false))
    view.frame.size = view.intrinsicContentSize
    view.layoutSubtreeIfNeeded()
    let button = try #require(find(view, BehindID.rebase) as? NSButton)
    #expect(!button.isEnabled && !isOn(view, BehindID.rebase))
    let color = try #require(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
    #expect(close(color, Theme.Color.mute))
}

@MainActor @Test func a29_theWidthGrowsWithBehind() {
    let small = BehindView(model: BehindModel(base: "origin/main", behind: 3))
    let big = BehindView(model: BehindModel(base: "origin/main", behind: 300))
    #expect(big.intrinsicContentSize.width > small.intrinsicContentSize.width)
    #expect(big.intrinsicContentSize.height == small.intrinsicContentSize.height)
}
