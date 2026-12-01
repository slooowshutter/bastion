import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A36b. They cover what A36bLimitWaitTests.swift leaves
// open: a long text that wraps to a second line and grows `preferredHeight`.
// (Card A949: the setting view and its test at a narrow width went with the
// organization's sheet; the setting is a row of the Account page.)

@MainActor @Test func a36b_aLongTextWrapsAndGrowsByOneLine() throws {
    let width: CGFloat = 300
    var model = LimitWaitModel()
    model.text = "Account a is at its limit."
    model.otherAccounts = []
    let view = LimitWaitView(model: model)
    view.frame.size = NSSize(width: width, height: 10)
    let oneLine = view.preferredHeight
    // This text needs two lines at this width (card A921: longer, for the
    // web's notice text of 13, which was design 15's 13.5).
    model.text = "Account a is at its limit. It resets at 3:40 PM today."
    view.model = model
    let twoLines = view.preferredHeight
    #expect(twoLines - oneLine == Theme.Chat.noticeLineHeight, "\(oneLine) -> \(twoLines)")
}
