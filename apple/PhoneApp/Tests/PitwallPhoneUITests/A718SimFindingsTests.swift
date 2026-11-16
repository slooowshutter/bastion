import Foundation
import SwiftTerm
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A718: what the Simulator showed, as far as a test on macOS reaches it.

/// In the Simulator, the keyboard hid the bottom of the chat, so the list
/// was not "at the bottom" and the message that the owner had just sent
/// stayed out of view. His own new message is followed wherever he was;
/// anything else still follows only at the bottom.
@Test func a718_theOwnersOwnMessageIsAlwaysFollowed() {
    var scroll = ChatScroll()
    for id in ["a", "b", "c"] { scroll.appeared(id) }
    scroll.disappeared("c")
    let reading = scroll.atBottom(newest: "c")
    #expect(reading == false)
    #expect(ChatScroll.follow(atBottom: reading, newestChanged: true, ownerSent: true), "his own message comes into view")
    #expect(ChatScroll.follow(atBottom: reading, newestChanged: true, ownerSent: false) == false, "rule 2 holds for the rest")
    #expect(ChatScroll.follow(atBottom: true, newestChanged: true, ownerSent: false), "rule 1 holds")
}

/// Round two of A718 (the lead): "Allow" when the input holds `command`, or
/// `command` and a string `description`, and nothing else; every other
/// condition of 7.2 stays.
@MainActor @Test func a718_allowWithACommandAndItsDescription() {
    let both = a710_request(input: #"{"command":"echo pitwall-p7","description":"Print a line"}"#)
    #expect(PhoneNotificationText.category(of: both) == .approval)
    #expect(PhoneNotificationText.approvalBody(both) == ("Bash: echo pitwall-p7", true), "the body shows the command, not the description")
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"command":"ls"}"#)) == .approval)
    for json in [
        #"{"command":"ls","description":"x","timeout":5}"#, #"{"command":"ls","description":7}"#,
        #"{"command":"ls","run_in_background":true}"#, #"{"description":"ls"}"#,
    ] {
        #expect(PhoneNotificationText.category(of: a710_request(input: json)) == .denyOnly, "\(json)")
    }
    // The other conditions still hold with a description.
    #expect(PhoneNotificationText.category(of: a710_request(input: "{\"command\":\"echo ok\u{200B}; rm -rf ~\",\"description\":\"x\"}")) == .denyOnly)
    #expect(PhoneNotificationText.category(of: a710_request(input: #"{"command":"ls","description":"x"}"#, cut: true)) == .denyOnly)
    #expect(
        PhoneNotificationText.category(of: a710_request(input: #"{"command":"ls","description":"x"}"#, options: [], choices: [("y", .allowOnce), ("n", .deny)]))
            == .denyOnly)
}

/// Round two of A718: a phone that never posted is asked for the permission
/// once, when the workspaces show after a pairing of this run that ended
/// well; never before a pairing, and a phone paired before still asks at its
/// first post.
@MainActor @Test func a718_permissionIsAskedAfterTheFirstPairing() async throws {
    let center = A710Center()
    center.state = .notAsked
    let setup = try await A710Setup.make(center: center)
    // A start of a phone paired before: the workspaces show, nothing asks.
    await setup.notifier.workspacesShown()
    #expect(center.asks == 0, "never asked without a pairing of this run")
    // The pairing ends well (through the actions of the root), then the workspaces show.
    let actions = PhoneRoot.pairingActions(of: setup.model, onPaired: { setup.notifier.paired() })
    actions.paired(setup.record)
    await setup.notifier.workspacesShown()
    #expect(center.asks == 1, "asked once after the pairing")
    #expect(setup.notifier.notificationsOff == false)
    // Once only: neither another show nor the first post asks again.
    actions.paired(setup.record)
    await setup.notifier.workspacesShown()
    _ = await setup.notifier.post(PhoneLocalNotification(identifier: "c:n", threadID: "c", title: "t", body: "b", category: nil, userInfo: [:]))
    #expect(center.asks == 1)
    #expect(center.posted.count == 1)
    await setup.end()
}

/// The first post still asks on a phone that was paired before.
@MainActor @Test func a718_firstPostStillAsksWithNoPairing() async throws {
    let center = A710Center()
    center.state = .notAsked
    let setup = try await A710Setup.make(center: center)
    _ = await setup.notifier.post(PhoneLocalNotification(identifier: "c:n", threadID: "c", title: "t", body: "b", category: nil, userInfo: [:]))
    #expect(center.asks == 1)
    await setup.end()
}

/// Round two of A718: a tab switch with the keyboard up left the list at the
/// place of the chat before. Another chat goes to its newest and stays there
/// while it settles, until the owner scrolls; no row of the chat before
/// counts as in view.
@Test func a718_anotherChatGoesToItsNewest() {
    var scroll = ChatScroll()
    for id in ["a", "b"] { scroll.appeared(id) }
    #expect(scroll.goesToNewest == false)
    scroll.chatChanged(ownerScrollIsSeen: true)
    #expect(scroll.goesToNewest)
    #expect(scroll.atBottom(newest: "b"), "the rows of the chat before do not count")
    scroll.appeared("x")
    #expect(scroll.goesToNewest, "it keeps going to the newest while rows come")
    scroll.ownerScrolled()
    #expect(scroll.goesToNewest == false, "the owner's own scroll ends it")
}

/// Round three of A718: the caret blinks only while the terminal takes
/// keys; a reset (a new stream) keeps it steady when it takes none.
@MainActor @Test func a718_caretBlinksOnlyWhileTheTerminalTakesKeys() {
    let surface = PhoneLiveTerminal()
    #expect(surface.caretStyle == .steadyBlock, "a terminal that only shows")
    surface.setTakesKeys(true)
    #expect(surface.caretStyle == .blinkBlock)
    surface.setTakesKeys(false)
    surface.reset(cols: 40, rows: 10)
    #expect(surface.caretStyle == .steadyBlock, "a reset keeps it steady")
    surface.setTakesKeys(true)
    surface.reset(cols: 40, rows: 10)
    #expect(surface.caretStyle == .blinkBlock, "and blinking while it takes keys")
}

/// What VoiceOver and a Simulator test read of a terminal: its size, then its text.
@MainActor @Test func a718_terminalSaysItsSizeAndText() {
    let surface = PhoneLiveTerminal()
    surface.reset(cols: 40, rows: 10)
    surface.feed(Data("hi there\r\n".utf8))
    #expect(surface.spoken.hasPrefix("40 columns, 10 rows. "))
    #expect(surface.spoken.contains("hi there"))
}

/// Round three of A718: where the system does not tell when the owner
/// scrolls (iOS 17), a change of chat sets nothing, so an owner who reads
/// older events is never pulled to the bottom by a new event (rule 2).
@Test func a718_onIOS17AChatChangeLeavesRuleTwo() {
    var scroll = ChatScroll()
    for id in ["a", "b", "c"] { scroll.appeared(id) }
    scroll.chatChanged(ownerScrollIsSeen: false)
    #expect(scroll.goesToNewest == false)
    scroll.disappeared("c")
    let reading = scroll.goesToNewest || scroll.atBottom(newest: "c")
    #expect(ChatScroll.follow(atBottom: reading, newestChanged: true, ownerSent: false) == false, "no pull to the bottom")
    #expect(ChatScroll.follow(atBottom: reading, newestChanged: true, ownerSent: true), "his own message still comes into view")
}

/// Round three of A718: "Allow" on a notification is for the tool `Bash` only.
@MainActor @Test func a718_allowIsForBashOnly() {
    #expect(PhoneNotificationText.category(of: a710_request(tool: "Bash", input: #"{"command":"ls","description":"x"}"#)) == .approval)
    for tool in ["Shell", "bash", "mcp__x__run", "Bash "] {
        #expect(PhoneNotificationText.category(of: a710_request(tool: tool, input: #"{"command":"ls"}"#)) == .denyOnly, "\(tool)")
        #expect(PhoneNotificationText.category(of: a710_request(tool: tool, input: #"{"command":"ls","description":"x"}"#)) == .denyOnly, "\(tool)")
    }
}
