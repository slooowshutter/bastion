import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A36b. They cover what A36bLimitWaitTests.swift leaves
// open: a long text that wraps to a second line and grows `preferredHeight`,
// and the setting view at a width that is too narrow for its help.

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

@MainActor @Test func a36b_theSettingCutsItsHelpAt300() throws {
    let view = AccountChangeSettingView(value: .automatic)
    let window = host(view, size: NSSize(width: 300, height: AccountChangeSettingView.height))
    _ = window
    #expect(isCut(view, AccountChangeSettingID.help))
    #expect(!isCut(view, AccountChangeSettingID.label))
    #expect(text(view, AccountChangeSettingID.label) == "Change account at a limit")
}
