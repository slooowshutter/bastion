import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A36a, for the parts that the acceptance tests do not
// reach: the items of the account picker and the width of the confirm
// button. The rules are in `Chat/ComposerView.swift` ("The account picker")
// and `Chat/AccountViews.swift`.

@MainActor @Test func a36a_threeAccountsGiveThreeItems() throws {
    var model = ComposerModel()
    model.modelID = "opus"
    model.account = "b"
    model.accounts = ["a", "b", "c"]
    let composer = ComposerView(model: model)
    let window = host(composer, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight))
    _ = window

    let items = choiceItems(menuOf(composer, ComposerID.account))
    #expect(items.map(\.id) == ["a", "b", "c"])
    #expect(items.map(\.item.title) == ["Account a", "Account b", "Account c"])
    #expect(items.filter { $0.item.state == .on }.map(\.id) == ["b"])
}

@MainActor @Test func a36a_anAccountThatIsNotInTheListShowsItsLabel() throws {
    var model = ComposerModel()
    model.account = "z"
    model.accounts = ["a", "b"]
    let composer = ComposerView(model: model)
    let window = host(composer, size: NSSize(width: Theme.Metric.referenceSize.width, height: composer.preferredHeight))
    _ = window

    #expect(shownText(find(composer, ComposerID.account)).contains("Account z"))
    let items = choiceItems(menuOf(composer, ComposerID.account))
    #expect(items.count == 2 && items.allSatisfy { $0.item.state == .off })
}

@MainActor @Test func a36a_aLongAccountNameDoesNotCutTheConfirmButton() throws {
    var model = AccountChangeModel()
    model.from = "a"
    model.to = "a-very-long-account-name-that-needs-a-wide-button"
    let sheet = AccountChangeSheet(model: model)
    let window = host(sheet, size: AccountChangeSheet.size)
    _ = window

    let confirm = try #require(find(sheet, AccountChangeID.confirm) as? NSButton)
    let needed = confirm.attributedTitle.size().width + 2 * Theme.Sheet.buttonPaddingX
    #expect(confirm.frame.width >= needed - 1, "the title is cut: \(confirm.frame.width) < \(needed)")
    #expect(shownText(confirm).contains("Continue on account a-very-long"))
}
