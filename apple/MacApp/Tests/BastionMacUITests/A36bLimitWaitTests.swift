import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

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

/// Card A949: the setting is a row of the Account page, which takes the organization's value and sends a pick
/// of the other one.
@MainActor @Test func a36b_theSettingOfTheOrganization() async throws {
    var organization = a949Work()
    organization.accountChange = ""
    let rig = A949Rig(organizations: [organization])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    let root = try window.root
    #expect(AccountRow.accountChange.label == "Change account at a limit")
    #expect(AccountRow.accountChange.description == "Automatic: a chat at a limit goes on with the next account that has room. Manual: it waits until you choose.")
    #expect(try a949Titles(root, OrganizationSettingsID.accountChange) == ["Automatic\tNext account", "Manual\tYou choose"])
    #expect(try a949Ticked(root, OrganizationSettingsID.accountChange) == "Automatic\tNext account", "empty is automatic")

    // A pick of the value that shows sends nothing; the other one is sent.
    #expect(try a949Choose(root, OrganizationSettingsID.accountChange, "Automatic") && rig.actions.isEmpty)
    #expect(try a949Choose(root, OrganizationSettingsID.accountChange, "Manual"))
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let update = try #require(await A949Rig.updates(host).first)
    #expect(update.organization.accountChange == "manual")
    // The host's value shows.
    rig.apply(update)
    window.layout()
    #expect(try a949Ticked(window.root, OrganizationSettingsID.accountChange) == "Manual\tYou choose")
    try window.shot("a36b-setting-graphite.png", at: OrganizationSettingsID.accountChange)
    await rig.stop()
}

/// To-do 23: "Automatically restart after a limit" is a switch of the Account page, on for an empty value, which sends "off".
@MainActor @Test func t23_continueAfterAResetIsASwitchOfTheOrganization() async throws {
    var organization = a949Work()
    organization.continueAtReset = ""
    let rig = A949Rig(organizations: [organization])
    let host = try await rig.connect()
    let window = try A949Window(source: rig.source)
    defer { window.finish() }
    #expect(AccountRow.continueAtReset.label == "Automatically restart after a limit")
    let button = try #require(find(try window.root, OrganizationSettingsID.continueAtReset) as? ProjectsSwitchButton)
    #expect(button.isOn && button.isEnabled, "empty is on")
    button.performClick(nil)
    try await waitUntil("update_organization", seconds: 30) { await A949Rig.updates(host).count == 1 }
    let update = try #require(await A949Rig.updates(host).first)
    #expect(update.organization.continueAtReset == "off")
    // The switch shows the host's value.
    rig.apply(update)
    _ = try window.shot("t23-continue-after-reset-graphite.png", at: OrganizationSettingsID.continueAtReset)
    #expect(!button.isOn)
    await rig.stop()
}

/// To-do 23: the switch "Automatically restart at 3:41 PM" sits at the right of the buttons; in a narrow pane it takes a
/// row of its own, and nothing is cut or overlaps.
@MainActor @Test func t23_theCardSaysWhenTheChatGoesOnAndHasItsSwitch() throws {
    var model = LimitWaitModel()
    model.text = "Account a is at its limit. It resets at 3:40 PM."
    model.otherAccounts = ["b"]
    model.goesOn = true
    model.goOnText = "Automatically restart at 3:41 PM"
    for (width, ownRow) in [(boxWidth, false), (340, true)] {
        let view = LimitWaitView(model: model)
        let seen = Seen<LimitWaitAction>()
        view.onAction = { seen.actions.append($0) }
        view.frame.size = NSSize(width: width, height: 10)
        let window = host(view, size: NSSize(width: width, height: view.preferredHeight))
        _ = window
        #expect(text(view, LimitWaitID.text) == model.text)
        #expect(strays(view).isEmpty && cutLabels(view).isEmpty, "\(width): \(cutLabels(view))")
        let toggle = try #require(find(view, LimitWaitID.goOn) as? ProjectsSwitchButton)
        let label = try #require(find(view, LimitWaitID.goOnLabel) as? NSTextField)
        #expect(label.stringValue == "Automatically restart at 3:41 PM")
        let wait = topFrame(try #require(find(view, LimitWaitID.wait)), in: view)
        let switchFrame = topFrame(toggle, in: view)
        #expect(toggle.isOn && toggle.isEnabled)
        #expect(abs(switchFrame.maxX - (width - 1 - Theme.Chat.queueRowPaddingX)) <= 1, "at the right")
        #expect(topFrame(label, in: view).maxX <= switchFrame.minX && (switchFrame.minY > wait.maxY) == ownRow, "\(width)")
        #expect(!topFrame(label, in: view).intersects(wait))
        toggle.performClick(nil)
        #expect(seen.actions == [.goOn(false)])
        let (page, size) = blackPage(view, size: NSSize(width: width, height: view.preferredHeight), inset: 12)
        _ = try shoot(page, size: size, as: "t23-limit-\(Int(width)).png")
    }
    // Off, and not connected: the switch shows off and cannot be pressed.
    model.goesOn = false
    model.isEnabled = false
    let view = LimitWaitView(model: model)
    view.frame.size = NSSize(width: boxWidth, height: 10)
    let window = host(view, size: NSSize(width: boxWidth, height: view.preferredHeight))
    _ = window
    let toggle = try #require(find(view, LimitWaitID.goOn) as? ProjectsSwitchButton)
    #expect(!toggle.isOn && !toggle.isEnabled)
}
