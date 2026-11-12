import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A36a: the account picker of the composer and
// the confirmation of a change. The rules are in the doc comments of
// `Chat/ComposerView.swift` ("The account picker") and `Chat/AccountViews.swift`.

private typealias Look = Theme.Sheet

private var composerModel: ComposerModel {
    var model = ComposerModel()
    model.modelID = "opus"
    model.effort = "xhigh"
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    model.account = "a"
    model.accounts = ["a", "b"]
    return model
}

@MainActor @Test func a36a_theAccountPickerOfTheComposer() throws {
    // The words of the picker come first: with them not built, the test stops here.
    #expect(ChatAccounts.label("a") == "Account a")
    let composer = ComposerView(model: composerModel)
    let seen = Seen<ComposerAction>()
    composer.onAction = { seen.actions.append($0) }
    let width = Theme.Metric.referenceSize.width
    let window = host(composer, size: NSSize(width: width, height: composer.preferredHeight))
    _ = window
    #expect(isOn(composer, ComposerID.account) && shownText(find(composer, ComposerID.account)).contains("Account a"))
    let items = choiceItems(menuOf(composer, ComposerID.account))
    #expect(items.map(\.id) == ["a", "b"] && items.map(\.item.title) == ["Account a", "Account b"] && items.map(\.item.state) == [.on, .off])

    // After the effort picker, before the attach button.
    let effort = topFrame(try #require(find(composer, ComposerID.effort)), in: composer)
    let account = topFrame(try #require(find(composer, ComposerID.account)), in: composer)
    let attach = topFrame(try #require(find(composer, ComposerID.attach)), in: composer)
    #expect(abs(account.minX - effort.maxX - Theme.Chat.controlGap) <= 0.5 && abs(attach.minX - account.maxX - Theme.Chat.controlGap) <= 0.5 && abs(account.height - Theme.Chat.pillHeight) <= 0.5)
    #expect(cutLabels(composer).isEmpty && strays(composer).isEmpty, "\(cutLabels(composer)) \(strays(composer))")

    #expect(pickItem(menuOf(composer, ComposerID.account), "a") && seen.actions.isEmpty, "the account that the chat has")
    #expect(pickItem(menuOf(composer, ComposerID.account), "b") && seen.actions == [.pickAccount("b")])
    #expect(shownText(find(composer, ComposerID.account)).contains("Account a"), "the view shows the new account only from a new model")

    let page = NSView()
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.bg.cgColor
    page.addSubview(composer)
    try shoot(page, size: NSSize(width: width, height: composer.preferredHeight), as: "a36a-composer.png")

    var one = composerModel
    one.accounts = ["a"]
    composer.model = one
    composer.layoutSubtreeIfNeeded()
    #expect(!isShown(composer, ComposerID.account))
    let attachAlone = topFrame(try #require(find(composer, ComposerID.attach)), in: composer)
    #expect(abs(attachAlone.minX - effort.maxX - Theme.Chat.controlGap) <= 0.5, "with one account the row is the row of part 3")
    var off = composerModel
    off.isEnabled = false
    composer.model = off
    composer.layoutSubtreeIfNeeded()
    #expect(isShown(composer, ComposerID.account) && !isOn(composer, ComposerID.account))
}

@MainActor @Test func a36a_theConfirmationNamesTheCosts() throws {
    var model = AccountChangeModel()
    model.from = "a"
    model.to = "b"
    let sheet = AccountChangeSheet(model: model)
    let seen = Seen<AccountChangeAction>()
    sheet.onAction = { seen.actions.append($0) }
    let size = AccountChangeSheet.size
    let window = host(sheet, size: size)
    _ = window
    #expect(text(sheet, AccountChangeID.heading) == "Change the account of this chat?")
    #expect(text(sheet, AccountChangeID.text) == "Continue this chat on account b? It leaves account a at the end of the turn that runs, or now when none runs.")
    #expect(shownText(sheet).contains("What it costs:"))
    for (index, cost) in ChatAccounts.costs.enumerated() {
        #expect(text(sheet, AccountChangeID.cost(index)) == "• \(cost)", "\(index)")
    }
    #expect(ChatAccounts.costs.count == 3 && !isShown(sheet, AccountChangeID.problem))
    #expect(shownText(find(sheet, AccountChangeID.confirm)).contains("Continue on account b") && isOn(sheet, AccountChangeID.confirm) && isOn(sheet, AccountChangeID.cancel))
    let confirm = topFrame(try #require(find(sheet, AccountChangeID.confirm)), in: sheet)
    let cancel = topFrame(try #require(find(sheet, AccountChangeID.cancel)), in: sheet)
    #expect(abs(confirm.maxX - (size.width - Look.padding)) <= 0.5 && abs(confirm.maxY - (size.height - Look.padding)) <= 0.5 && abs(cancel.maxX - (confirm.minX - Look.buttonGap)) <= 0.5)
    let lastCost = topFrame(try #require(find(sheet, AccountChangeID.cost(2))), in: sheet)
    #expect(lastCost.maxY < confirm.minY && lastCost.maxX <= size.width - Look.padding + 0.5)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")
    let png = try shoot(sheet, size: size, as: "a36a-confirm.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: confirm.minX + 4, y: confirm.midY)), Theme.Color.text))

    #expect(press(sheet, AccountChangeID.confirm) && press(sheet, AccountChangeID.cancel) && seen.actions == [.confirm(account: "b"), .cancel])
    model.isChanging = true
    model.error = "no account of this name"
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(shownText(find(sheet, AccountChangeID.confirm)).contains("Changing…") && !isOn(sheet, AccountChangeID.confirm) && isOn(sheet, AccountChangeID.cancel))
    #expect(text(sheet, AccountChangeID.problem) == "no account of this name" && textColor(sheet, AccountChangeID.problem) == Theme.Color.del)
}
