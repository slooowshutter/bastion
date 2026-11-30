import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A959h, A959g's follow-ups: a card at the foot of a page
// scrolled to its end arms without the page jumping (the note's line stays in
// the layout); a card is in view only once both its parts said where they are;
// an overlay over the page (the command bar) and the window becoming key give
// each card its delay anew, through the Agents page's `PageCover` (card A964g). On the
// scripted hosts of A959NeedsYouTests, never on the screen.

@MainActor @Test func a959h_aCardAtTheFootOfAPageScrolledToItsEndArmsWithoutTheJump() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    // Narrow: the card is last on the page; the owner scrolls to its end.
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    let scroll = try a959ScrollView(dashboard)
    let clip = scroll.contentView
    let end = max(0, (scroll.documentView?.frame.height ?? 0) - clip.bounds.height)
    clip.scroll(to: NSPoint(x: 0, y: end))
    scroll.reflectScrolledClipView(clip)
    try await waitUntil("at the end, in view", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return clip.bounds.origin.y >= end - 0.5 && model.needsYou.inView.contains(key)
    }
    // Its delay starts there (as for a card that just came), and its note shows.
    model.restartNeedsYouDelays()
    try await waitUntil("its note drawn", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return model.needsYou.notes[key] == "Ready in a moment."
    }
    let height = try #require(scroll.documentView?.frame.height)
    let place = try #require(model.needsYou.watched[key])
    // Its delay passes: the note goes, and nothing moves.
    box.advance(NeedsYouModel.armDelay)
    model.objectWillChange.send()
    try await waitUntil("drawn armed, with no note", seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return model.needsYou.notes[key] == nil
    }
    #expect(scroll.documentView?.frame.height == height, "the page keeps its height")
    #expect(model.needsYou.watched[key] == place, "the card did not move")
    #expect(model.needsYouArmed(key), "armed once, not started again")
}

@MainActor @Test func a959h_aCardIsInViewOnlyOnceBothItsPartsSaidWhereTheyAre() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    let token = try #require(model.needsYou.shown[key]?.token)
    let viewport = model.needsYou.viewport
    // The card drawn anew (a new token): its buttons alone say where they are, well in view.
    let anew = UUID()
    model.noteNeedsYouShown(key, card: try #require(ask.frontCard), token: anew)
    model.noteNeedsYouSeen(key, part: .buttons, frame: CGRect(x: 10, y: 10, width: 100, height: 30), token: anew)
    #expect(!model.needsYou.inView.contains(key), "one part is not the card")
    // Its request box too: now it is in view.
    model.noteNeedsYouSeen(key, part: .request, frame: CGRect(x: 10, y: 50, width: 100, height: min(200, viewport.height - 80)), token: anew)
    #expect(model.needsYou.inView.contains(key))
    _ = token
    _ = window
}

/// A mouse or key event of `window` at `point` (in the window), never sent: given to the cover as its monitor would.
@MainActor
private func a959hEvent(_ type: NSEvent.EventType, _ window: NSWindow, at point: CGPoint = .zero) throws -> NSEvent {
    if type == .keyUp {
        return try #require(
            NSEvent.keyEvent(
                with: .keyUp, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "a",
                charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
    }
    return try #require(
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1))
}

@MainActor @Test func a959h_anOverlayOverThePageAndTheWindowBecomingKeyGiveEachCardItsDelayAnew() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let sends = a959CountSends(model)
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    let nsWindow = try #require(window.dock.window)
    let cover = model.needsYou.cover
    func pages(_ view: NSView) -> [NeedsYouCoverView] { (view as? NeedsYouCoverView).map { [$0] } ?? view.subviews.flatMap(pages) }
    let page = try #require(pages(dashboard.view).first)
    #expect(model.needsYouArmed(key) && !cover.covered)
    // The command bar opens over the page (a view the palette adds to the dock's root, laid out there): the card takes
    // no click while it is open.
    let root = window.root
    let overlay = NSView(frame: .zero)
    root.addSubview(overlay)
    let over = page.convert(page.bounds, to: root).insetBy(dx: min(40, page.bounds.width / 4), dy: 60)
    overlay.frame = over
    try await waitUntil("covered", seconds: 30) {
        root.layoutSubtreeIfNeeded()
        return cover.covered
    }
    #expect(!model.needsYouArmed(key))
    let drawn = try a959Item(dashboard, "c-ask")
    #expect(!model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    // The first click of a double click lands on a row of the bar, and the bar goes after it: the second click answers
    // nothing.
    cover.handle(try a959hEvent(.leftMouseDown, nsWindow, at: root.convert(CGPoint(x: over.midX, y: over.midY), to: nil)))
    overlay.removeFromSuperview()
    cover.handle(try a959hEvent(.keyUp, nsWindow))
    try await waitUntil("uncovered", seconds: 30) { !cover.covered }
    #expect(!model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 0)
    // After its delay, it takes the click.
    box.advance(NeedsYouModel.armDelay)
    #expect(model.needsYouArmed(key))
    // The window becomes key: the delay starts again.
    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: nsWindow)
    try await waitUntil("off once the window became key", seconds: 30) { !model.needsYouArmed(key) }
    box.advance(NeedsYouModel.armDelay)
    #expect(model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 1)
}
