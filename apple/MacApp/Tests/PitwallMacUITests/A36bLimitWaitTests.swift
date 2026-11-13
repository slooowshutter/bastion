import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A36b: the line of a chat that waits at a limit,
// and the setting of the organization. The rules are in the doc comments
// of `Chat/AccountViews.swift`.

private let boxWidth = Theme.Chat.composerMaxWidth

@MainActor @Test func a36b_theLineOfAChatAtALimit() throws {
    var model = LimitWaitModel()
    model.text = "Account a is at its limit. It resets at 3:40 PM."
    model.otherAccounts = ["b", "work"]
    let view = LimitWaitView(model: model)
    let seen = Seen<LimitWaitAction>()
    view.onAction = { seen.actions.append($0) }
    view.frame.size = NSSize(width: boxWidth, height: 10)
    let height = 2 + 20 + Theme.Chat.noticeLineHeight + 8 + Theme.Sheet.buttonHeight
    #expect(abs(view.preferredHeight - height) <= 0.5, "\(view.preferredHeight)")
    let window = host(view, size: NSSize(width: boxWidth, height: view.preferredHeight))
    _ = window
    #expect(text(view, LimitWaitID.text) == model.text && textColor(view, LimitWaitID.text) == Theme.Color.body)
    #expect(shownText(find(view, LimitWaitID.continueOn("b"))).contains("Continue on account b") && shownText(find(view, LimitWaitID.continueOn("work"))).contains("Continue on account work"))
    #expect(shownText(find(view, LimitWaitID.wait)).contains("Wait"))
    let first = topFrame(try #require(find(view, LimitWaitID.continueOn("b"))), in: view)
    let second = topFrame(try #require(find(view, LimitWaitID.continueOn("work"))), in: view)
    let wait = topFrame(try #require(find(view, LimitWaitID.wait)), in: view)
    #expect(abs(first.minX - (1 + Theme.Chat.queueRowPaddingX)) <= 1 && abs(second.minX - first.maxX - Theme.Sheet.buttonGap) <= 0.5 && abs(wait.minX - second.maxX - Theme.Sheet.buttonGap) <= 0.5)
    #expect(abs(first.height - Theme.Sheet.buttonHeight) <= 0.5 && abs(first.maxY - (view.preferredHeight - 11)) <= 1)
    #expect(strays(view).isEmpty && cutLabels(view).isEmpty, "\(strays(view))")

    #expect(press(view, LimitWaitID.continueOn("work")) && press(view, LimitWaitID.wait))
    #expect(seen.actions == [.continueOn(account: "work"), .wait] && view.model == model)

    let (page, size) = blackPage(view, size: NSSize(width: boxWidth, height: view.preferredHeight), inset: 12)
    let png = try shoot(page, size: size, as: "a36b-limit.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 12 + first.minX + 4, y: 12 + first.midY)), Theme.Color.text), "the first choice is the main button")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 12 + boxWidth - 30, y: 12 + 12)), Theme.Color.surface))

    // No other account: only "Wait". Not connected: nothing can be clicked.
    model.otherAccounts = []
    model.text = "Account a is at its limit. The time of its reset is not known."
    model.isEnabled = false
    view.model = model
    view.layoutSubtreeIfNeeded()
    #expect(findAll(view, prefix: "limit.continue.").filter { !$0.isHidden }.isEmpty && isShown(view, LimitWaitID.wait) && !isOn(view, LimitWaitID.wait))
    #expect(abs(view.preferredHeight - height) <= 0.5)
}

@MainActor @Test func a36b_manyAccountsWrapInANarrowPane() throws {
    var model = LimitWaitModel()
    model.text = "Account a is at its limit. It resets at Tue 3:40 PM."
    model.otherAccounts = ["b", "work", "client-x", "spare"]
    let view = LimitWaitView(model: model)
    view.frame.size = NSSize(width: 420, height: 10)
    let window = host(view, size: NSSize(width: 420, height: view.preferredHeight))
    _ = window
    #expect(view.preferredHeight >= 2 + 20 + Theme.Chat.noticeLineHeight + 8 + 2 * Theme.Sheet.buttonHeight + 6 - 0.5)
    #expect(strays(view).isEmpty, "\(strays(view))")
    #expect(isOn(view, LimitWaitID.continueOn("spare")) && isOn(view, LimitWaitID.wait))
}

@MainActor @Test func a36b_theSettingOfTheOrganization() throws {
    let view = AccountChangeSettingView(value: .automatic)
    let seen = Seen<AccountChangeSettingAction>()
    view.onAction = { seen.actions.append($0) }
    let size = NSSize(width: 512, height: AccountChangeSettingView.height)
    let window = host(view, size: size)
    _ = window
    #expect(text(view, AccountChangeSettingID.label) == "Change account at a limit")
    #expect(text(view, AccountChangeSettingID.help) == "At a limit, a chat goes on with the next account that has usage.")
    let items = choiceItems(menuOf(view, AccountChangeSettingID.menu))
    #expect(items.map(\.id) == ["automatic", "manual"] && items.map(\.item.title) == ["Automatic", "Manual"])
    #expect((find(view, AccountChangeSettingID.menu) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "automatic")
    let popup = topFrame(try #require(find(view, AccountChangeSettingID.menu)), in: view)
    #expect(abs(popup.maxX - size.width) <= 2.5 && abs(popup.width - 140) <= 0.5)
    #expect(cutLabels(view).isEmpty && strays(view).isEmpty)

    #expect(pickItem(menuOf(view, AccountChangeSettingID.menu), "automatic") && seen.actions.isEmpty)
    #expect(pickItem(menuOf(view, AccountChangeSettingID.menu), "manual") && seen.actions == [.choose(.manual)])
    #expect(view.value == .automatic && (find(view, AccountChangeSettingID.menu) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "automatic", "the owner sets the new value")
    view.value = .manual
    #expect(text(view, AccountChangeSettingID.help) == "At a limit, a chat waits until you choose.")
    #expect((find(view, AccountChangeSettingID.menu) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "manual")
    let (page, pageSize) = blackPage(view, size: size, inset: 12)
    try shoot(page, size: pageSize, as: "a36b-setting.png")
}
