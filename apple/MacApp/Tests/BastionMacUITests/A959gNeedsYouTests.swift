import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A959g, the rule A964d gave the Agents page: a card of "Needs you"
// takes a click only once its request box and its buttons have been wholly in the
// visible part of their scroll view, still, for its delay. A card below the fold
// is not armed; scrolled into view it arms after the delay; a move in view starts
// it again; the narrow and the wide layouts; a tab too short for the request and
// its buttons answers it in the chat. On the scripted hosts of A959NeedsYouTests,
// never on the screen.

/// The card of "Tie-break"'s request drawn in front, as it is, with its parts seen.
@MainActor
private func a959gDrawn(_ window: FixtureDock, _ dashboard: DashboardController, _ chatID: String) async throws -> String {
    let item = try a959Item(dashboard, chatID)
    dashboard.model.pickNeedsYou(item.id)
    let key = try #require(item.frontKey)
    try await waitUntil("\(chatID) is drawn with its parts", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        let model = dashboard.model
        return model.needsYou.shownSince[key] != nil && model.needsYou.seen[key]?.count == 2 && model.needsYou.viewport != .zero
    }
    return key
}

@MainActor @Test func a959g_aCardBelowTheFoldIsNotArmedAndScrolledIntoViewItArmsAfterItsDelay() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let sends = a959CountSends(model)
    // Narrow: the card under the seven rows of the list, its buttons below the fold.
    #expect(dashboard.view.bounds.width < NeedsYouMetrics.splitFrom)
    let key = try await a959gDrawn(window, dashboard, "c-ask")
    #expect(!model.needsYou.inView.contains(key))
    // However long it waits there, it takes no click, and says why.
    box.advance(5)
    #expect(!model.needsYouArmed(key))
    #expect(model.needsYouWaitNote(key) == "Scroll so all of the request shows.")
    let drawn = try a959Item(dashboard, "c-ask")
    #expect(!model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 0)
    // Scrolled into view: not at once, then after its delay.
    try await a959ScrollIntoView(window, dashboard, key)
    #expect(!model.needsYouArmed(key))
    #expect(model.needsYouWaitNote(key) == "Ready in a moment.")
    #expect(!model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))
    #expect(model.needsYouWaitNote(key) == nil)
    #expect(model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 1)
}

@MainActor @Test func a959g_aMoveInViewOrOutOfItStartsTheDelayAgain() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    #expect(model.needsYouArmed(key))
    let scroll = try a959ScrollView(dashboard)
    let clip = scroll.contentView
    // A scroll of a few points, the card still wholly in view: it moved under the pointer.
    let start = clip.bounds.origin.y
    clip.scroll(to: NSPoint(x: 0, y: max(0, start - 12)))
    scroll.reflectScrolledClipView(clip)
    try await waitUntil("off after the move", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return !model.needsYouArmed(key)
    }
    #expect(model.needsYou.inView.contains(key))
    box.advance(1)
    #expect(model.needsYouArmed(key))
    // Scrolled out of view: off, and it says why.
    clip.scroll(to: NSPoint(x: 0, y: 0))
    scroll.reflectScrolledClipView(clip)
    try await waitUntil("out of view", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return !model.needsYou.inView.contains(key)
    }
    #expect(!model.needsYouArmed(key))
    #expect(model.needsYouWaitNote(key) == "Scroll so all of the request shows.")
}

@MainActor @Test func a959g_wideTheCardBesideTheListIsInViewAndArmsAfterItsDelay() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let group = try #require(window.view.model.group(holding: DashboardController.panelID)).id
    window.view.change { $0.maximize(group) }
    try await waitUntil("wide", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom
    }
    // Beside the list, at the top of its pane: in view with no scroll.
    let key = try await a959gDrawn(window, dashboard, "c-ask")
    try await waitUntil("in view", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return model.needsYou.inView.contains(key)
    }
    #expect(!model.needsYouArmed(key))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))
}

@MainActor @Test func a959g_aTabTooShortForTheRequestAndItsButtonsAnswersItInTheChat() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let sends = a959CountSends(model)
    // A request of fifteen lines: in a tab this short, its box and its buttons cannot be seen together (card A959h:
    // in the full tab they can, as the end of this test shows).
    let lines = (1...15).map { "echo \($0)" }.joined(separator: "\\n")
    box.states["c-ask"]?.approvals = [ChatApproval(itemID: "tool-req-a", request: a959Request("req-a", input: #"{"command":""# + lines + #""}"#))]
    model.refresh()
    let nsWindow = try #require(window.dock.window)
    let size = try #require(nsWindow.contentView?.frame.size)
    nsWindow.setContentSize(NSSize(width: size.width, height: 400))
    window.root.frame.size.height = 400
    let key = try await a959gDrawn(window, dashboard, "c-ask")
    do {
        try await waitUntil("too tall for the tab", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return model.needsYou.tooTall.contains(key)
        }
    } catch {
        let parts = model.needsYou.seen[key].map { "\($0)" } ?? "none"
        Issue.record(Comment(rawValue: "viewport \(model.needsYou.viewport) parts \(parts)"))
        throw error
    }
    // Its buttons give way to the chat, and no click of an answer goes from here.
    #expect(!model.needsYouArmed(key))
    #expect(model.needsYouWaitNote(key) == nil)
    box.advance(5)
    let drawn = try a959Item(dashboard, "c-ask")
    #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
    #expect(sends.count == 0)
    // Card A959h. The tab grows again: the buttons are back; in view, they wait their delay, then take the click.
    nsWindow.setContentSize(size)
    window.root.frame.size.height = size.height
    try await waitUntil("short enough again", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return !model.needsYou.tooTall.contains(key) && model.needsYou.seen[key]?.count == 2
    }
    try await a959ScrollIntoView(window, dashboard, key)
    #expect(!model.needsYouArmed(key))
    box.advance(NeedsYouModel.armDelay)
    #expect(model.perform(try a959Button(drawn, "Allow").action, for: drawn))
    #expect(sends.count == 1)
}
